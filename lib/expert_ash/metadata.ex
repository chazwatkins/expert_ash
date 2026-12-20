defmodule ExpertAsh.Metadata do
  @moduledoc false

  @extensions Enum.flat_map([:ash, :reactor], fn app ->
                ExpertSpark.Metadata.discover(Application.app_dir(app, "ebin"))
              end)

  def extensions, do: @extensions

  def document do
    doc = @extensions |> ExpertSpark.Metadata.document() |> ash_options()

    interfaces =
      for module <- [
            Ash.Resource.Dsl.CodeInterface.Define,
            Ash.Resource.Dsl.CodeInterface.DefineCalculation,
            Ash.Domain.Dsl.Resources.Resource.Define,
            Ash.Domain.Dsl.Resources.Resource.DefineCalculation
          ],
          {name, arity} <- module.__info__(:macros),
          do: %{mfa: {module, name, arity}, argument: 0, scope: :interface}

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

    contexts = [
      %{mfa: {Ash.Policy.Check.Builtins, :action, 1}, argument: 0, scope: :interface_actions}
      | contexts
    ]

    facets = %{
      completion: [{ExpertAsh, :complete, 1}],
      hover: [{ExpertAsh, :hover, 1}],
      definition: [{ExpertAsh, :definition, 1}]
    }

    scopes =
      Map.new([:accepted | Enum.map(contexts, & &1.scope)], fn name ->
        {name, %{entries: [], data: [expert: %{facets: facets}]}}
      end)

    interface = %{entries: [], data: [expert: %{facets: %{resolve: [{ExpertAsh, :resolve, 1}]}}]}
    scopes = Map.put(scopes, :interface, interface)
    %{contexts: interfaces ++ contexts ++ doc.contexts, scopes: Map.merge(doc.scopes, scopes)}
  end

  # Spark knows the option type, but only Ash knows which resource supplies its names.
  defp ash_options(doc) do
    for {module, key, scope} <- [
          {Ash.Resource.Dsl.CodeInterface.Define, :action, :interface_actions},
          {Ash.Domain.Dsl.Resources.Resource.Define, :action, :interface_actions},
          {Ash.Resource.Dsl.Actions.Create, :accept, :accepted},
          {Ash.Resource.Dsl.Actions.Update, :accept, :accepted},
          {Ash.Resource.Dsl.Actions.Destroy, :accept, :accepted}
        ],
        reduce: doc do
      doc ->
        context = %{mfa: {Module.concat(module, Options), key, 1}, argument: 0, scope: scope}

        doc =
          update_in(doc.scopes[inspect(module)].entries, fn entries ->
            Enum.map(entries, fn
              %{name: ^key} = entry -> Map.put(entry, :value_scope, scope)
              entry -> entry
            end)
          end)

        contexts = Enum.reject(doc.contexts, &(&1.mfa == context.mfa and &1[:argument] == 0))
        %{doc | contexts: [context | contexts]}
    end
  end
end
