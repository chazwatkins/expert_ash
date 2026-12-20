defmodule ExpertAsh.Metadata do
  @moduledoc false

  @extensions Enum.flat_map([:ash, :reactor], fn app ->
                ExpertSpark.Metadata.discover(Application.app_dir(app, "ebin"))
              end)

  def extensions, do: @extensions

  def document do
    doc =
      @extensions
      |> ExpertSpark.Metadata.document()
      |> ExpertSpark.Patches.bind(@extensions, ExpertAsh)
      |> ash_options()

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
      for {module, name, scope} <- [
            {Ash.Query, :for_read, :read},
            {Ash.Changeset, :for_create, :create},
            {Ash.Changeset, :for_update, :update},
            {Ash.Changeset, :for_destroy, :destroy},
            {Ash.Changeset, :for_action, :changeset_actions},
            {Ash.ActionInput, :for_action, :action},
            {Ash.Query, :select, :attributes},
            {Ash.Query, :deselect, :attributes},
            {Ash.Query, :ensure_selected, :attributes},
            {Ash.Query, :load, :fields},
            {Ash.Query, :filter, :expression},
            {Ash.Query, :sort, :sortable},
            {Ash.Query, :distinct, :sortable},
            {Ash.Query, :distinct_sort, :sortable},
            {Ash.Changeset, :select, :attributes},
            {Ash.Changeset, :load, :fields},
            {Ash.Changeset, :get_attribute, :attributes},
            {Ash.Changeset, :change_attribute, :writable},
            {Ash.Changeset, :force_change_attribute, :attributes},
            {Ash.Changeset, :manage_relationship, :relationships},
            {Ash.Resource.Info, :action, :actions},
            {Ash.Resource.Info, :field, :fields},
            {Ash.Resource.Info, :relationship, :relationships},
            {Ash.Resource.Info, :attribute, :attributes},
            {Ash.Resource.Info, :calculation, :calculations},
            {Ash.Resource.Info, :aggregate, :aggregates}
          ],
          {^name, arity} when arity >= 2 <-
            module.__info__(:functions) ++ module.__info__(:macros),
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
