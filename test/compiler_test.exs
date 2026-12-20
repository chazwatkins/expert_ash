defmodule ExpertAsh.CompilerTest do
  use ExUnit.Case

  alias Mix.Tasks.Compile.ExpertAsh, as: Compiler

  setup do
    previous = System.get_env("EXPERT_PARENT_NODE")

    on_exit(fn ->
      if previous,
        do: System.put_env("EXPERT_PARENT_NODE", previous),
        else: System.delete_env("EXPERT_PARENT_NODE")
    end)

    :ok
  end

  @tag :tmp_dir
  test "discovers active extensions, merges patches and removes stale metadata", %{tmp_dir: tmp} do
    Mix.Project.in_project(:sample, tmp, [build_path: Path.join(tmp, "build")], fn _ ->
      dir = Mix.Project.compile_path()
      File.mkdir_p!(dir)
      File.cp!(:code.which(ExpertAsh.Post), Path.join(dir, "Elixir.ExpertAsh.Post.beam"))
      assert {:noop, []} = Compiler.run([])

      resource = Path.join(dir, "Elixir.ExpertAsh.Audited.beam")
      File.cp!(:code.which(ExpertAsh.Audited), resource)
      beam = Path.join(dir, "Elixir.ExpertAsh.Generated.Sample.beam")

      System.delete_env("EXPERT_PARENT_NODE")
      assert {:noop, []} = Compiler.run([])
      refute File.exists?(beam)

      System.put_env("EXPERT_PARENT_NODE", "expert@localhost")
      assert {:ok, []} = Compiler.run([])
      assert {:noop, []} = Compiler.run([])

      assert {:ok, {_, [attributes: attrs]}} =
               :beam_lib.chunks(String.to_charlist(beam), [:attributes])

      assert [{:elixir_semantic_metadata_v1, doc}] = attrs[:elixir_semantic_metadata]
      assert Enum.uniq_by(doc.contexts, &Map.delete(&1, :scope)) == doc.contexts

      for %{mfa: {module, name, arity}, scope: scope} <- doc.contexts do
        assert Map.has_key?(doc.scopes, scope)
        assert Code.ensure_loaded?(module) and macro_exported?(module, name, arity)
      end

      alias ExpertAsh.CustomMacros
      assert [%{mfa: {CustomMacros.Rules, :rules, 1}}] = doc.scopes[CustomMacros.Audit].entries

      assert Enum.any?(
               doc.scopes[CustomMacros.Rules].entries,
               &(&1.mfa == {CustomMacros.Audit.Rules.Rule, :rule, 2})
             )

      assert [%{name: :enabled?, doc: "Enable the rule.", value_scope: values}] =
               doc.scopes["ExpertAsh.CustomMacros.Audit.Rules.Rule"].entries

      assert Enum.map(doc.scopes[values].entries, & &1.value) == [true, false]

      # Both resources share attributes/1. Only Audited imports the custom macro.
      scope = doc.scopes[Ash.Resource.Dsl.Attributes]
      assert scope.entries == []

      assert Enum.map(scope.data[:patches], & &1.mfa) |> Enum.sort() ==
               [
                 {CustomMacros.Attributes.CustomAttribute, :custom_attribute, 1},
                 {CustomMacros.Attributes.CustomAttribute, :custom_attribute, 2}
               ]

      [{handler, fun, 1}] = scope.data[:expert].facets.completion
      request = %{semantic: %{scope: Ash.Resource.Dsl.Attributes}, hint: "cus", imports: []}
      assert apply(handler, fun, [request]) == []
      imports = Enum.map(scope.data[:patches], & &1.mfa)
      assert [%{label: "custom_attribute"}] = apply(handler, fun, [%{request | imports: imports}])

      File.rm!(resource)
      assert {:ok, []} = Compiler.run([])
      refute File.exists?(beam)

      File.cp!(:code.which(ExpertAsh.Post), beam)
      assert_raise Mix.Error, ~r/already exists/, fn -> Compiler.run([]) end
      assert File.read!(beam) == File.read!(:code.which(ExpertAsh.Post))
    end)
  end
end
