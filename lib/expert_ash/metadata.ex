defmodule ExpertAsh.Metadata do
  @moduledoc false

  alias Spark.Dsl.Extension

  def document do
    contexts =
      for {module, name, arities, scope} <- [
            {Ash.Query, :for_read, 2..4, :read},
            {Ash.Changeset, :for_create, 2..4, :create},
            {Ash.Changeset, :for_update, 2..4, :update},
            {Ash.Changeset, :for_destroy, 2..4, :destroy},
            {Ash.ActionInput, :for_action, 3..4, :action},
            {Ash.Query, :select, 2..3, :attributes},
            {Ash.Query, :deselect, [2], :attributes},
            {Ash.Query, :ensure_selected, [2], :attributes},
            {Ash.Query, :load, 2..3, :fields},
            {Ash.Query, :filter, [2], :expression}
          ],
          arity <- arities,
          do: %{mfa: {module, name, arity}, argument: 1, scope: scope}

    facets = %{
      completion: [{ExpertAsh, :complete, 1}],
      hover: [{ExpertAsh, :hover, 1}],
      definition: [{ExpertAsh, :definition, 1}]
    }

    scopes =
      Map.new([:interface_actions, :accepted | Enum.map(contexts, & &1.scope)], fn name ->
        {name, %{entries: [], data: [expert: %{facets: facets}]}}
      end)

    interface = %{entries: [], data: [expert: %{facets: %{resolve: [{ExpertAsh, :resolve, 1}]}}]}
    scopes = Map.put(scopes, :interface, interface)

    for dsl <- [Ash.Resource.Dsl, Ash.Domain.Dsl],
        section <- dsl.sections(),
        reduce: %{contexts: contexts, scopes: scopes} do
      doc ->
        prefix = Extension.section_mod_name(dsl.module_prefix(), [], section)
        block(doc, {dsl, section.name, 1}, prefix, section, section.entities)
    end
  end

  # Spark puts each entity and its options in separate generated modules.
  defp block(doc, mfa, prefix, parent, children) do
    options = Module.concat(prefix, Options)

    entries =
      if Code.ensure_loaded?(options) do
        for {name, 1} <- options.__info__(:macros) do
          macro_entry({options, name, 1}, parent.schema[name][:doc])
        end
      else
        []
      end

    entities =
      for child <- children do
        module = Extension.entity_mod_name(prefix, [], [], child)
        {child, module}
      end

    calls =
      for {child, module} <- entities,
          {name, arity} <- module.__info__(:macros),
          do: macro_entry({module, name, arity}, child.describe)

    doc = put_scope(doc, %{mfa: mfa, block: :do, scope: prefix}, Enum.uniq(calls ++ entries))

    doc =
      for %{mfa: {_, name, _} = target} <- entries,
          scope = value_scope(parent.name, name),
          scope != nil,
          reduce: doc do
        doc -> add_argument(doc, target, 0, scope)
      end

    Enum.reduce(entities, doc, fn {child, module}, doc ->
      nested = Enum.flat_map(child.entities, &elem(&1, 1))
      target = {module, child.name, length(child.args) + 1}
      doc = block(doc, target, module, child, nested)

      doc =
        if child.name in [:define, :define_calculation] do
          Enum.reduce(module.__info__(:macros), doc, fn {name, arity}, doc ->
            add_argument(doc, {module, name, arity}, 0, :interface)
          end)
        else
          doc
        end

      keys =
        for {name, config} <- child.schema, name not in child.args do
          key = %{kind: :keyword, name: name, doc: config[:doc] || ""}

          if scope = value_scope(child.name, name),
            do: Map.put(key, :value_scope, scope),
            else: key
        end

      put_scope(doc, %{mfa: target, argument: length(child.args), scope: inspect(module)}, keys)
    end)
  end

  defp value_scope(:define, :action), do: :interface_actions
  defp value_scope(_, :accept), do: :accepted
  defp value_scope(_, _), do: nil

  defp add_argument(doc, mfa, index, scope) do
    context = %{mfa: mfa, argument: index, scope: scope}
    %{doc | contexts: [context | doc.contexts]}
  end

  defp macro_entry(mfa, doc), do: %{kind: :macro, mfa: mfa, doc: doc || ""}

  defp put_scope(doc, context, entries) do
    %{
      doc
      | contexts: [context | doc.contexts],
        scopes: Map.put(doc.scopes, context.scope, %{entries: entries})
    }
  end
end
