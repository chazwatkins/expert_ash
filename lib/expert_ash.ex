defmodule ExpertAsh do
  @moduledoc "Semantic metadata and Expert handlers for Ash resources and domains."

  alias Ash.Resource.Info

  Module.register_attribute(__MODULE__, :elixir_semantic_metadata,
    accumulate: true,
    persist: true
  )

  @document ExpertAsh.Metadata.document()
  @elixir_semantic_metadata {:elixir_semantic_metadata_v1, @document}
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

  def complete(%{semantic: %{scope: scope}, hint: hint, position: cursor} = request) do
    before = line_prefix(request)
    typed = if String.ends_with?(before, ":" <> hint), do: ":" <> hint, else: hint
    start = %{cursor | character: cursor.character - length(String.to_charlist(typed))}

    for entity <- entities(request), String.starts_with?(Atom.to_string(entity.name), hint) do
      %{
        label:
          if(scope == :expression, do: Atom.to_string(entity.name), else: inspect(entity.name)),
        kind: if(action?(scope), do: :function, else: :field),
        detail: detail(entity, scope),
        documentation: Map.get(entity, :description) || "",
        range: %{start: start, end: cursor}
      }
    end
  end

  def hover(request) do
    if entity = find(request) do
      title = "`#{inspect(entity.name)}` · #{detail(entity, request.semantic.scope)}"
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

    if Info.resource?(module) do
      case scope do
        kind when kind in [:accepted, :writable] ->
          Enum.filter(Info.attributes(module), & &1.writable?)

        :attributes ->
          Info.attributes(module)

        :relationships ->
          Info.relationships(module)

        :calculations ->
          Info.calculations(module)

        :aggregates ->
          Info.aggregates(module)

        :sortable ->
          Enum.filter(Info.fields(module), &Info.sortable?(module, &1.name))

        :changeset_actions ->
          Enum.filter(Info.actions(module), &(&1.type in [:create, :update, :destroy]))

        kind when kind in [:actions, :interface_actions] ->
          Info.actions(module)

        :fields ->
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

  defp detail(entity, scope) do
    cond do
      action?(scope) -> "Ash #{entity.type} action"
      Map.has_key?(entity, :destination) -> "#{entity.type} → #{inspect(entity.destination)}"
      true -> "Ash field · #{inspect(entity.type)}"
    end
  end

  defp resource(%{semantic: %{scope: scope}} = request)
       when scope in [:accepted, :interface_actions, :interface] do
    case Enum.find(request.ancestors, &match?({:resource, _, [_, _]}, &1)) do
      {:resource, _, [source, _]} -> source_module(source, request)
      nil -> existing_module([request.module])
    end
  end

  defp resource(%{call: %{args: [source | _]}, semantic: %{scope: :expression}} = request) do
    module = source_module(source, request)

    if Info.resource?(module) do
      case Code.Fragment.cursor_context(line_prefix(request)) do
        {:dot, parent, _} -> related(module, parent)
        _ -> module
      end
    end
  end

  defp resource(%{call: %{args: [source | _]}} = request), do: source_module(source, request)
  defp resource(_), do: nil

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
    case source_module(owner, request) do
      Ash.Query when name in [:new, :for_read] ->
        source_module(source, request)

      Ash.Changeset when name in [:new, :for_create, :for_update, :for_destroy, :for_action] ->
        source_module(source, request)

      _ ->
        nil
    end
  end

  defp source_module(_, _), do: nil

  defp existing_module(parts) do
    if Enum.all?(parts, &(is_binary(&1) or is_atom(&1))), do: Module.safe_concat(parts)
  rescue
    ArgumentError -> nil
  end
end
