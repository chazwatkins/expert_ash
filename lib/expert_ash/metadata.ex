defmodule ExpertAsh.Metadata do
  @moduledoc false

  @extensions Enum.flat_map([:ash, :reactor], fn app ->
                ExpertSpark.Metadata.discover(Application.app_dir(app, "ebin"))
              end)

  def extensions, do: @extensions

  @constructors [
    {Ash.Query, :for_read, :read},
    {Ash.Changeset, :for_create, :create},
    {Ash.Changeset, :for_update, :update},
    {Ash.Changeset, :for_destroy, :destroy},
    {Ash.Changeset, :for_action, :changeset_actions},
    {Ash.ActionInput, :for_action, :action}
  ]

  def constructor(module, name) do
    Enum.find_value(@constructors, fn {mod, fun, scope} ->
      if module == mod and name == fun, do: scope
    end)
  end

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

    arguments =
      for mod <- [Ash.Query, Ash.Changeset, Ash.ActionInput],
          name <- [:get_argument, :fetch_argument, :set_argument],
          do: {mod, name, :arguments}

    contexts =
      for {module, name, scope} <-
            @constructors ++
              arguments ++
              [
                {Ash, :load, :fields},
                {Ash, :load!, :fields},
                {Ash, :calculate, :calculations},
                {Ash, :calculate!, :calculations},
                {Ash.Query, :load_calculation_as, :calculations},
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

    params =
      for {module, name, _} <- @constructors,
          {^name, arity} when arity >= 3 <- module.__info__(:functions),
          do: %{mfa: {module, name, arity}, argument: 2, scope: :inputs}

    contexts = [
      %{mfa: {Ash.Policy.Check.Builtins, :action, 1}, argument: 0, scope: :interface_actions},
      %{mfa: {Ash.Expr, :expr, 1}, argument: 0, scope: :expression},
      %{mfa: {Ash.Expr, :expr, 1}, block: :do, scope: :expression}
      | params ++ contexts
    ]

    scopes =
      Map.new(
        [:accepted, :interface_calculations, :interface_args | Enum.map(contexts, & &1.scope)],
        fn name ->
          {name, resource_scope()}
        end
      )

    interface = %{entries: [], data: [expert: %{facets: %{resolve: [{ExpertAsh, :resolve, 1}]}}]}
    scopes = Map.put(scopes, :interface, interface)
    %{contexts: interfaces ++ contexts ++ doc.contexts, scopes: Map.merge(doc.scopes, scopes)}
  end

  # Expert drops call scopes inside keyword values without a static value_scope.
  # Keep the language lookup separate so ordinary edits don't fetch the entire DSL.
  def nested_loads do
    %{
      contexts:
        for(id <- ["elixir", "elixir-script"], do: %{language_id: id, scope: :nested_load}),
      scopes: %{nested_load: resource_scope()}
    }
  end

  defp resource_scope do
    facets = %{
      completion: [{ExpertAsh, :complete, 1}],
      hover: [{ExpertAsh, :hover, 1}],
      definition: [{ExpertAsh, :definition, 1}]
    }

    %{entries: [], data: [expert: %{facets: facets}]}
  end

  # Spark knows the option type, but only Ash knows which resource supplies its names.
  defp ash_options(doc) do
    for {module, key, scope} <- [
          {Ash.Resource.Dsl.CodeInterface.Define, :action, :interface_actions},
          {Ash.Domain.Dsl.Resources.Resource.Define, :action, :interface_actions},
          {Ash.Resource.Dsl.CodeInterface.Define, :args, :interface_args},
          {Ash.Domain.Dsl.Resources.Resource.Define, :args, :interface_args},
          {Ash.Resource.Dsl.CodeInterface.DefineCalculation, :calculation,
           :interface_calculations},
          {Ash.Domain.Dsl.Resources.Resource.DefineCalculation, :calculation,
           :interface_calculations},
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
