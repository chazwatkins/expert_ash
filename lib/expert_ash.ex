defmodule ExpertAsh do
  @moduledoc "Semantic metadata and Expert handlers for Ash resources and domains."

  alias Ash.Resource.Info
  alias ExpertAsh.Metadata

  Module.register_attribute(__MODULE__, :elixir_semantic_metadata,
    accumulate: true,
    persist: true
  )

  @document ExpertAsh.Metadata.document()
  @elixir_semantic_metadata {:elixir_semantic_metadata_v1, @document}
  @elixir_semantic_metadata {:elixir_semantic_metadata_v1, ExpertAsh.Metadata.nested_loads()}
  @patches ExpertSpark.Patches.entries(@document)

  def complete_patch(request), do: ExpertSpark.Patches.complete(@patches, request)

  def resolve(%{identifier: id} = request) when is_binary(id) do
    host = existing_module([request.module])
    {definitions, default_namespace} = interfaces(host, request)

    with %{name: name} = definition <- Enum.find(definitions, &(Atom.to_string(&1.name) == id)),
         namespace = Map.get(definition, :namespace) || default_namespace,
         module = if(namespace, do: Module.concat(host, namespace), else: host),
         true <- Code.ensure_loaded?(module),
         # Default arguments generate several exports. The full arity owns the docs.
         {^name, arity} <-
           Enum.max(for({^name, _} = export <- module.__info__(:functions), do: export), fn ->
             nil
           end) do
      %{entity: %{kind: :function, module: module, name: name, arity: arity}}
    else
      _ -> nil
    end
  end

  def resolve(_), do: nil

  defp interfaces(host, request) do
    cond do
      Info.resource?(host) ->
        {Info.interfaces(host) ++ Info.calculation_interfaces(host),
         Info.code_interface_namespace(host)}

      Spark.Dsl.is?(host, Ash.Domain) ->
        module = resource(request)

        case Enum.find(Ash.Domain.Info.resource_references(host), &(&1.resource == module)) do
          nil -> {[], nil}
          ref -> {ref.definitions, ref.namespace}
        end

      true ->
        {[], nil}
    end
  end

  def complete(%{context: :string}), do: []

  def complete(request), do: suggestions(request, entities(request))

  defp suggestions(_, []), do: []

  defp suggestions(%{semantic: %{scope: scope}, hint: hint, position: cursor} = request, entities) do
    before = line_prefix(request)
    typed = if String.ends_with?(before, ":" <> hint), do: ":" <> hint, else: hint
    start = %{cursor | character: cursor.character - length(String.to_charlist(typed))}

    for entity <- entities, String.starts_with?(Atom.to_string(entity.name), hint) do
      %{
        label: label(entity.name, scope),
        kind: if(action?(scope), do: :function, else: :field),
        detail: detail(entity, request),
        documentation: Map.get(entity, :description) || "",
        range: %{start: start, end: cursor}
      }
    end
  end

  defp label(name, :expression), do: Atom.to_string(name)
  defp label(name, :inputs), do: Macro.inspect_atom(:key, name) <> " "
  defp label(name, _), do: inspect(name)

  def hover(request) do
    if entity = find(request) do
      title = "`#{inspect(entity.name)}` · #{detail(entity, request)}"
      Enum.join([title, Map.get(entity, :description)] |> Enum.reject(&is_nil/1), "\n\n")
    end
  end

  def definition(request) do
    with entity when not is_nil(entity) <- find(request),
         anno when not is_nil(anno) <- Spark.Dsl.Entity.anno(entity),
         line when line > 0 <- :erl_anno.line(anno) do
      file =
        case :erl_anno.file(anno) do
          :undefined -> resource(request).module_info(:compile)[:source]
          path -> path
        end

      column =
        case :erl_anno.column(anno) do
          :undefined -> 1
          column -> column
        end

      start = %{line: line, character: column}

      [
        %{
          path: Path.expand(to_string(file)),
          range: %{start: start, end: %{start | character: column + 1}}
        }
      ]
    else
      _ -> []
    end
  end

  defp find(%{identifier: id} = request) when is_binary(id),
    do: Enum.find(entities(request), &(Atom.to_string(&1.name) == id))

  defp find(_), do: nil

  defp line_prefix(%{source: source, position: cursor}) do
    source
    |> String.split("\n")
    |> Enum.at(cursor.line - 1, "")
    |> String.to_charlist()
    |> Enum.take(cursor.character - 1)
    |> List.to_string()
  end

  defp entities(%{semantic: %{scope: scope}} = request) do
    module = resource(request)

    if module && Info.resource?(module) do
      case scope do
        kind when kind in [:accepted, :writable] ->
          Enum.filter(Info.attributes(module), & &1.writable?)

        :attributes ->
          Info.attributes(module)

        :relationships ->
          Info.relationships(module)

        kind when kind in [:calculations, :interface_calculations] ->
          Info.calculations(module)

        :inputs ->
          inputs(module, request)

        :interface_args ->
          interface_args(module, request)

        :arguments ->
          arguments(module, hd(request.call.args), request)

        :aggregates ->
          Info.aggregates(module)

        :sortable ->
          Enum.filter(Info.fields(module), &Info.sortable?(module, &1.name))

        :changeset_actions ->
          Enum.filter(Info.actions(module), &(&1.type in [:create, :update, :destroy]))

        kind when kind in [:actions, :interface_actions] ->
          Info.actions(module)

        kind when kind in [:fields, :nested_load] ->
          Info.fields(module)

        :expression ->
          Enum.reject(Info.fields(module), &(Map.get(&1, :filterable?) == false))

        type ->
          Enum.filter(Info.actions(module), &(&1.type == type))
      end
    else
      []
    end
  end

  defp inputs(module, %{call: %{args: [_, action, params]}, semantic: %{target: {mod, fun, _}}}) do
    with entries when is_list(entries) <- input_keys(literal(params)),
         %{} = action <- action_for(module, mod, fun, action) do
      used = for {key, _} <- entries, do: literal(key)
      Enum.reject(public_inputs(module, action), &(&1.name in used))
    else
      _ -> []
    end
  end

  defp interface_args(module, request) do
    with {:define, _, [name | _]} <- Enum.find(request.ancestors, &match?({:define, _, _}, &1)),
         {definitions, _} = interfaces(existing_module([request.module]), request),
         %{action: action} <- Enum.find(definitions, &(&1.name == literal(name))) do
      public_inputs(module, Info.action(module, action))
    else
      _ -> []
    end
  end

  defp public_inputs(module, action) do
    accepted = Map.get(action, :accept) || []
    attributes = Enum.filter(Info.attributes(module), &(&1.name in accepted))
    Enum.uniq_by(Enum.filter(action.arguments, & &1.public?) ++ attributes, & &1.name)
  end

  defp input_keys({:__cursor__, _, _}), do: []
  defp input_keys({:%{}, _, entries}), do: input_keys(entries)

  defp input_keys(entries) when is_list(entries) do
    if match?({:__cursor__, _, _}, List.last(entries)), do: entries
  end

  defp input_keys(_), do: nil

  defp arguments(module, {:|>, _, [source, {form, meta, args}]}, request) when is_list(args),
    do: arguments(module, {form, meta, [source | args]}, request)

  defp arguments(module, {{:., _, [owner, fun]}, _, [_, name | _]}, request) do
    case action_for(module, source_module(owner, request), fun, name) do
      nil -> []
      action -> action.arguments
    end
  end

  defp arguments(_, _, _), do: []

  defp action_for(module, owner, fun, name) do
    with type when not is_nil(type) <- Metadata.constructor(owner, fun),
         name when is_atom(name) <- literal(name),
         %{type: actual} = action <- Info.action(module, name),
         true <-
           actual == type or
             (type == :changeset_actions and actual in [:create, :update, :destroy]) do
      action
    else
      _ -> nil
    end
  end

  defp literal({:__block__, _, [value]}), do: value
  defp literal(value), do: value

  defp action?(scope),
    do:
      scope in [
        :read,
        :create,
        :update,
        :destroy,
        :action,
        :interface_actions,
        :actions,
        :changeset_actions
      ]

  defp detail(%Ash.Resource.Aggregate{} = aggregate, request) do
    title = "Ash #{aggregate.kind} aggregate"

    case Info.aggregate_type(resource(request), aggregate) do
      {:ok, type} -> title <> " · " <> inspect(type)
      _ -> title
    end
  end

  defp detail(%Ash.Resource.Calculation{type: type}, _), do: "Ash calculation · #{inspect(type)}"

  defp detail(%Ash.Resource.Actions.Argument{type: type}, _),
    do: "Ash argument · #{inspect(type)}"

  defp detail(entity, %{semantic: %{scope: scope}}) do
    cond do
      action?(scope) -> "Ash #{entity.type} action"
      Map.has_key?(entity, :destination) -> "#{entity.type} → #{inspect(entity.destination)}"
      true -> "Ash field · #{inspect(entity.type)}"
    end
  end

  defp resource(%{semantic: %{scope: scope}} = request)
       when scope in [
              :accepted,
              :interface_actions,
              :interface_calculations,
              :interface_args,
              :interface
            ] do
    case Enum.find(request.ancestors, &match?({:resource, _, [_, _]}, &1)) do
      {:resource, _, [source, _]} -> source_module(source, request)
      nil -> existing_module([request.module])
    end
  end

  defp resource(%{semantic: %{scope: :nested_load}} = request) do
    nested_load(request.ancestors, [], request)
  end

  defp resource(%{call: %{args: [source | _]}, semantic: %{scope: :expression}} = request) do
    module =
      case request.semantic[:target] do
        {Ash.Expr, :expr, 1} -> existing_module([request.module])
        _ -> source_module(source, request)
      end

    if Info.resource?(module) do
      case Code.Fragment.cursor_context(line_prefix(request)) do
        {:dot, parent, _} -> related(module, parent)
        _ -> module
      end
    end
  end

  defp resource(%{call: %{args: [source | _]}} = request), do: source_module(source, request)
  defp resource(_), do: nil

  defp nested_load([{:__cursor__, _, _} | rest], path, req), do: nested_load(rest, path, req)
  defp nested_load([{:__block__, _, _} | rest], path, req), do: nested_load(rest, path, req)
  defp nested_load([list | rest], path, req) when is_list(list), do: nested_load(rest, path, req)

  defp nested_load([{key, _} | rest], path, req) do
    if is_atom(literal(key)), do: nested_load(rest, [literal(key) | path], req)
  end

  defp nested_load([{{:., _, [owner, name]}, _, args} = call | rest], [_ | _] = path, req)
       when name in [:load, :load!] do
    args =
      case rest do
        [{:|>, _, [left, ^call]} | _] -> [left | args]
        _ -> args
      end

    with [source, _] <- args,
         {mod, fun}
         when {mod, fun} in [
                {Ash, :load},
                {Ash, :load!},
                {Ash.Query, :load},
                {Ash.Changeset, :load}
              ] <- {source_module(owner, req), name},
         module = source_module(source, req),
         true <- Info.resource?(module) do
      Info.related(module, path)
    else
      _ -> nil
    end
  end

  defp nested_load(_, _, _), do: nil

  defp related(module, {:var, name}), do: Info.related(module, to_string(name))

  defp related(module, {:dot, parent, name}) do
    if owner = related(module, parent), do: Info.related(owner, to_string(name))
  end

  defp related(_, _), do: nil

  defp source_module({:__aliases__, _, [first | rest]}, request) when is_atom(first),
    do: existing_module([Map.get(request.aliases, [first], first) | rest])

  defp source_module({:__MODULE__, _, _}, request), do: existing_module([request.module])
  defp source_module({:%, _, [module, _]}, request), do: source_module(module, request)
  defp source_module({:|>, _, [source, _]}, request), do: source_module(source, request)

  defp source_module({{:., _, [owner, name]}, _, [source | _]}, request) do
    module = source_module(owner, request)

    if Metadata.constructor(module, name) ||
         (module in [Ash.Query, Ash.Changeset] and name == :new) do
      source_module(source, request)
    end
  end

  defp source_module(_, _), do: nil

  defp existing_module(parts) do
    if Enum.all?(parts, &(is_binary(&1) or is_atom(&1))), do: Module.safe_concat(parts)
  rescue
    ArgumentError -> nil
  end
end
