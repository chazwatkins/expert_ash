defmodule ExpertSpark.Metadata do
  @moduledoc false

  alias Spark.Dsl.Extension
  alias Spark.Dsl.Patch.AddEntity

  # Dependencies are compiled but their applications need not be loaded yet.
  def discover(directory) do
    directory |> extension_sets() |> List.flatten() |> Enum.uniq()
  end

  defp extension_sets(directory) do
    beams = Path.wildcard(Path.join(directory, "Elixir.*.beam"))

    # Keep file order for deterministic metadata, but amortize task startup across a batch.
    case Enum.chunk_every(beams, 16) do
      [] ->
        []

      [batch] ->
        scan(batch)

      batches ->
        batches
        |> Task.async_stream(&scan/1, max_concurrency: 4, timeout: :infinity)
        |> Enum.flat_map(fn {:ok, sets} -> sets end)
        |> Enum.uniq()
    end
  end

  # OTP 27 added raw reads that avoid serializing workers through the file server.
  if function_exported?(:file, :read_file, 2) do
    defp read_beam(path), do: :file.read_file(path, [:raw])
  else
    defp read_beam(path), do: File.read(path)
  end

  defp scan(beams) do
    for beam <- beams,
        {:ok, binary} <- [read_beam(beam)],
        {:ok, {module, [attributes: attrs]}} <- [:beam_lib.chunks(binary, [:attributes])],
        set = extensions(module, attrs),
        set != [],
        uniq: true,
        do: set
  end

  defp extensions(module, attrs) do
    defined = if Extension in Keyword.get(attrs, :behaviour, []), do: [module], else: []
    used = if attrs[:spark_is], do: Keyword.get(attrs, :extensions, []), else: []
    Enum.uniq(defined ++ used) |> Enum.sort()
  end

  # Patch paths are relative to a consumer's DSL. Unrelated DSLs can use the same path.
  def project_document(directory, builtins, handler) do
    sets = extension_sets(directory)

    doc =
      for extensions <- sets, reduce: %{contexts: [], scopes: %{}} do
        doc ->
          next = document(extensions, builtins)

          scopes =
            Map.merge(doc.scopes, next.scopes, fn _, left, right ->
              %{entries: Enum.uniq(left.entries ++ right.entries)}
            end)

          %{contexts: Enum.uniq(doc.contexts ++ next.contexts), scopes: scopes}
      end

    ExpertSpark.Patches.bind(doc, Enum.uniq(List.flatten(sets)), handler)
  end

  # A project's document supplements the dependency's built-in contexts. A patch
  # can contribute entries to a built-in section without copying its other entries.
  def document(extensions, builtins \\ []) do
    # A stale consumer can still reference an extension removed from the code path.
    extensions = extensions |> Enum.uniq() |> Enum.filter(&Code.ensure_loaded?/1)

    patches =
      for ext <- extensions,
          %AddEntity{} = patch <- ext.dsl_patches(),
          do: {ext, patch, ext in builtins}

    has_patches? = Enum.any?(patches, fn {_, _, base?} -> not base? end)

    doc =
      for ext <- extensions,
          ext not in builtins or has_patches?,
          section <- ext.sections(),
          reduce: %{contexts: [], scopes: %{}} do
        doc -> section(doc, ext, [], section, patches, ext in builtins)
      end

    %{doc | contexts: Enum.uniq(doc.contexts)}
  end

  defp section(doc, ext, path, section, patches, base?) do
    prefix = ext.module_prefix()
    module = Extension.section_mod_name(prefix, path, section)
    owner = if path == [], do: ext, else: module
    path = path ++ [section.name]

    own =
      for entity <- section.entities,
          do: {Extension.entity_mod_name(prefix, [], path, entity), entity, base?}

    added =
      for {patcher, %AddEntity{section_path: ^path, entity: entity}, built_in?} <- patches,
          section.patchable? or Enum.any?(section.entities, &(&1.target == entity.target)),
          do:
            {Extension.entity_mod_name(patcher.module_prefix(), [], path, entity), entity,
             built_in? and base?}

    pairs = if base? and Enum.all?(added, &elem(&1, 2)), do: [], else: own ++ added
    recursive = Enum.filter(pairs, fn {_, entity, _} -> entity.recursive_as end)

    {doc, entries} =
      if base? do
        {doc, []}
      else
        nested =
          for child <- section.sections do
            target = {Extension.section_mod_name(prefix, path, child), child.name, 1}
            macro_entry(target, child.describe)
          end

        {doc, opts, _} = options(doc, module, section)
        {doc, nested ++ opts ++ imports(section)}
      end

    {doc, calls} = entities(doc, pairs, recursive)
    # Top-level sections import their macros directly, with no enclosing call.
    doc =
      if (base? and calls == []) or (section.top_level? and length(path) == 1) do
        doc
      else
        block(doc, {owner, section.name, 1}, module, entries ++ calls)
      end

    Enum.reduce(section.sections, doc, &section(&2, ext, path, &1, patches, base?))
  end

  defp entities(doc, pairs, recursive) do
    Enum.reduce(pairs, {doc, []}, fn {module, entity, base?}, {doc, entries} ->
      children =
        for {_, children} <- entity.entities,
            child <- children,
            do: {Extension.entity_mod_name(module, [], [], child), child, base?}

      # Link to existing scopes instead of recursively rebuilding a cyclic schema.
      links =
        for {mod, candidate, existing?} <- recursive,
            not (existing? and base?),
            entity.entities[candidate.recursive_as] == [] or
              (entity.recursive_as == candidate.recursive_as and
                 Keyword.has_key?(entity.entities, candidate.recursive_as)),
            {name, arity} <- mod.__info__(:macros),
            do: macro_entry({mod, name, arity}, candidate.describe)

      {doc, nested} = entities(doc, children, recursive)
      required = Spark.Dsl.Entity.required_arg_names(entity)

      if base? do
        doc =
          for {name, arity} <- module.__info__(:macros),
              links != [],
              arity > length(required),
              reduce: doc do
            doc -> block(doc, {module, name, arity}, module, links)
          end

        {doc, entries}
      else
        {doc, opts, keys} = options(doc, module, entity)
        body = nested ++ links ++ opts ++ imports(entity)
        args = Spark.Dsl.Entity.arg_names(entity)

        for {name, arity} <- module.__info__(:macros), reduce: {doc, entries} do
          {doc, entries} ->
            target = {module, name, arity}

            doc =
              if arity > length(required) do
                doc
                |> block(target, module, body)
                |> argument(target, arity - 1, inspect(module))
                |> put_scope(inspect(module), keys)
              else
                doc
              end

            # Short forms can take a keyword list in place of an optional argument.
            positional = if arity > length(args), do: args, else: required

            doc =
              for {arg, index} <- Enum.with_index(positional), reduce: doc do
                doc ->
                  {doc, scope} = option_scope(doc, [entity.schema[arg]], [module, arg])
                  if scope, do: argument(doc, target, index, scope), else: doc
              end

            {doc, [macro_entry(target, entity.describe) | entries]}
        end
      end
    end)
  end

  defp options(doc, module, parent) do
    options = Module.concat(module, Options)
    macros = if Code.ensure_loaded?(options), do: options.__info__(:macros), else: []

    for {name, 1} <- macros,
        name not in Map.get(parent, :hide, []),
        parent.schema[name][:doc] != false,
        reduce: {doc, [], []} do
      {doc, calls, keys} ->
        config = parent.schema[name]
        target = {options, name, 1}
        call = macro_entry(target, config[:doc])
        key = %{kind: :keyword, name: name, doc: call.doc}
        {doc, scope} = option_scope(doc, [config], [module, name])

        if scope do
          {argument(doc, target, 0, scope), [call | calls],
           [Map.put(key, :value_scope, scope) | keys]}
        else
          {doc, [call | calls], [key | keys]}
        end
    end
  end

  defp imports(parent) do
    for module <- parent.imports,
        Code.ensure_loaded?(module),
        function_exported?(module, :__info__, 1),
        {kind, exports} <- [
          function: module.__info__(:functions),
          macro: module.__info__(:macros)
        ],
        {name, arity} <- exports,
        name not in [:__struct__, :__using__] do
      %{kind: kind, mfa: {module, name, arity}, doc: {module, kind, name, arity}}
    end
  end

  defp choices(:boolean), do: [true, false]
  defp choices({:literal, value}), do: [value]
  defp choices({:or, types}), do: Enum.flat_map(types, &choices/1)
  defp choices({kind, type}) when kind in [:list, :wrap_list], do: choices(type)
  defp choices({kind, values}) when kind in [:in, :one_of] and is_list(values), do: values

  defp choices({kind, %Range{} = range}) when kind in [:in, :one_of] do
    # Large numeric ranges are constraints, not useful completion lists.
    if Range.size(range) <= 64, do: Enum.to_list(range), else: []
  end

  defp choices(_), do: []

  defp schemas({kind, keys})
       when kind in [:keyword_list, :non_empty_keyword_list, :map] and is_list(keys), do: keys

  defp schemas({kind, type}) when kind in [:list, :wrap_list], do: schemas(type)
  defp schemas({kind, types}) when kind in [:or, :and], do: Enum.flat_map(types, &schemas/1)
  defp schemas(_), do: []

  defp option_scope(doc, configs, path) do
    values =
      for config <- configs,
          value <- choices(config[:type]),
          is_atom(value) or is_binary(value) or is_number(value),
          uniq: true,
          do: value

    # Different branches of a union can declare the same key with different values.
    keys =
      for config <- configs,
          {name, opts} <- schemas(config[:type]) ++ List.wrap(config[:keys]),
          name != :* and opts[:doc] != false,
          do: {name, opts}

    {keywords, doc} =
      keys
      |> Keyword.keys()
      |> Enum.uniq()
      |> Enum.map_reduce(doc, fn name, doc ->
        options = Keyword.get_values(keys, name)
        {doc, scope} = option_scope(doc, options, [name | path])
        entry = %{kind: :keyword, name: name, doc: Enum.find_value(options, "", & &1[:doc])}
        {if(scope, do: Map.put(entry, :value_scope, scope), else: entry), doc}
      end)

    case {values, keywords} do
      {[], []} ->
        {doc, nil}

      _ ->
        id =
          if keywords == [],
            do: "values:" <> inspect(values, limit: :infinity, printable_limit: :infinity),
            else: "keys:" <> inspect(path, limit: :infinity)

        entries = Enum.map(values, &%{kind: :literal, value: &1}) ++ keywords
        {put_scope(doc, id, entries), id}
    end
  end

  defp macro_entry(mfa, doc), do: %{kind: :macro, mfa: mfa, doc: doc || ""}

  defp argument(doc, target, index, scope) do
    context = %{mfa: target, argument: index, scope: scope}
    %{doc | contexts: [context | doc.contexts]}
  end

  defp block(doc, target, module, entries) do
    context = %{mfa: target, block: :do, scope: module}

    put_scope(
      %{doc | contexts: [context | doc.contexts]},
      module,
      Enum.uniq_by(entries, & &1.mfa)
    )
  end

  defp put_scope(doc, name, entries) do
    %{doc | scopes: Map.put(doc.scopes, name, %{entries: entries})}
  end
end
