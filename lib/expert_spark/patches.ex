defmodule ExpertSpark.Patches do
  @moduledoc false

  alias Spark.Dsl.Extension
  alias Spark.Dsl.Patch.AddEntity

  # Expert unions static entries for the same macro across every consumer. Only
  # the cursor imports tell us which optional constructors are actually present.
  def bind(doc, extensions, handler) do
    modules =
      for ext <- extensions,
          Code.ensure_loaded?(ext),
          %AddEntity{section_path: path, entity: entity} <- ext.dsl_patches(),
          into: MapSet.new(),
          do: Extension.entity_mod_name(ext.module_prefix(), [], path, entity)

    scopes =
      Map.new(doc.scopes, fn {id, scope} ->
        {patched, static} =
          Enum.split_with(scope.entries, fn
            %{mfa: {mod, _, _}} -> MapSet.member?(modules, mod)
            _ -> false
          end)

        if patched == [] do
          {id, scope}
        else
          data = [
            expert: %{facets: %{completion: [{handler, :complete_patch, 1}]}},
            patches: patched
          ]

          {id, %{entries: static, data: data}}
        end
      end)

    %{doc | scopes: scopes}
  end

  def entries(document) do
    for {id, scope} <- document.scopes,
        entries = scope[:data][:patches],
        into: %{},
        do: {id, entries}
  end

  def complete(_, %{context: :string}), do: []

  def complete(patches, %{semantic: %{scope: scope}, imports: imports, hint: hint}) do
    for %{mfa: {_, name, _} = mfa, doc: doc} <- Map.get(patches, scope, []),
        mfa in imports,
        label = Atom.to_string(name),
        String.starts_with?(label, hint),
        uniq: true,
        do: %{label: label, kind: :function, documentation: doc}
  end
end
