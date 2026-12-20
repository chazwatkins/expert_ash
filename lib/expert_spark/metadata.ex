defmodule ExpertSpark.Metadata do
  @moduledoc false

  alias Spark.Dsl.Extension
  alias Spark.Dsl.Patch.AddEntity

  # Dependencies are compiled but their applications need not be loaded yet.
  def discover(directory) do
    for beam <- Path.wildcard(Path.join(directory, "Elixir.*.beam")),
        {:ok, {module, [attributes: attrs]}} <- [
          :beam_lib.chunks(String.to_charlist(beam), [:attributes])
        ],
        extension <- extensions(module, attrs),
        uniq: true,
        do: extension
  end

  defp extensions(module, attrs) do
    defined = if Extension in Keyword.get(attrs, :behaviour, []), do: [module], else: []
    used = if attrs[:spark_is], do: Keyword.get(attrs, :extensions, []), else: []
    defined ++ used
  end

  # A project's document supplements the dependency's built-in contexts. A patch
  # can contribute entries to a built-in section without copying its other entries.
  def document(extensions, builtins \\ []) do
    # A stale consumer can still reference an extension removed from the code path.
    extensions = extensions |> Enum.uniq() |> Enum.filter(&Code.ensure_loaded?/1)
    extra = extensions -- builtins
    patches = for ext <- extra, %AddEntity{} = patch <- ext.dsl_patches(), do: {ext, patch}

    doc =
      for ext <- extensions,
          ext in extra or patches != [],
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

    added =
      for {patcher, %AddEntity{section_path: ^path, entity: entity}} <- patches,
          section.patchable? or Enum.any?(section.entities, &(&1.target == entity.target)),
          do: {Extension.entity_mod_name(patcher.module_prefix(), [], path, entity), entity}

    {doc, entries} =
      if base? do
        {doc, []}
      else
        own =
          for entity <- section.entities,
              do: {Extension.entity_mod_name(prefix, [], path, entity), entity}

        nested =
          for child <- section.sections do
            target = {Extension.section_mod_name(prefix, path, child), child.name, 1}
            macro_entry(target, child.describe)
          end

        {doc, opts, _} = options(doc, module, section)
        {doc, calls} = entities(doc, own)
        {doc, nested ++ calls ++ opts ++ imports(section)}
      end

    {doc, patched} = entities(doc, added)
    # Top-level sections import their macros directly, with no enclosing call.
    doc =
      if (base? and added == []) or (section.top_level? and length(path) == 1) do
        doc
      else
        block(doc, {owner, section.name, 1}, module, entries ++ patched)
      end

    Enum.reduce(section.sections, doc, &section(&2, ext, path, &1, patches, base?))
  end

  defp entities(doc, pairs) do
    Enum.reduce(pairs, {doc, []}, fn {module, entity}, {doc, entries} ->
      children =
        for {_, children} <- entity.entities,
            child <- children,
            do: {Extension.entity_mod_name(module, [], [], child), child}

      {doc, nested} = entities(doc, children)
      {doc, opts, keys} = options(doc, module, entity)
      body = nested ++ opts ++ imports(entity)

      required = Spark.Dsl.Entity.required_arg_names(entity)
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
                {doc, scope} = option_scope(doc, entity.schema[arg][:type])
                if scope, do: argument(doc, target, index, scope), else: doc
            end

          {doc, [macro_entry(target, entity.describe) | entries]}
      end
    end)
  end

  defp options(doc, module, parent) do
    options = Module.concat(module, Options)
    macros = if Code.ensure_loaded?(options), do: options.__info__(:macros), else: []

    for {name, 1} <- macros, reduce: {doc, [], []} do
      {doc, calls, keys} ->
        config = parent.schema[name]
        target = {options, name, 1}
        call = macro_entry(target, config[:doc])
        key = %{kind: :keyword, name: name, doc: call.doc}
        {doc, scope} = option_scope(doc, config[:type])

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
  defp choices(_), do: []

  defp option_scope(doc, type) do
    values =
      for value <- choices(type),
          is_atom(value) or is_binary(value) or is_number(value),
          uniq: true,
          do: value

    if values == [] do
      {doc, nil}
    else
      id = "values:" <> inspect(values, limit: :infinity, printable_limit: :infinity)
      {put_scope(doc, id, Enum.map(values, &%{kind: :literal, value: &1})), id}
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
