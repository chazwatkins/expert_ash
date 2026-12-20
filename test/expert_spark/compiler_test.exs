defmodule ExpertSpark.CompilerTest do
  use ExUnit.Case

  alias ExpertSpark.{Build, Compiler, Generated, PipelineExtension}
  alias ExpertSpark.PipelineExtension.Pipeline.Stage

  test "a removed extension does not prevent indexing the remaining DSLs" do
    assert ExpertSpark.Metadata.document([ExpertSpark.Removed, PipelineExtension]) ==
             ExpertSpark.Metadata.document([PipelineExtension])
  end

  @tag :tmp_dir
  test "a local extension and a compiled consumer produce identical metadata", %{tmp_dir: tmp} do
    previous = System.get_env("EXPERT_PARENT_NODE")
    System.put_env("EXPERT_PARENT_NODE", "expert@localhost")

    on_exit(fn ->
      if previous,
        do: System.put_env("EXPERT_PARENT_NODE", previous),
        else: System.delete_env("EXPERT_PARENT_NODE")
    end)

    Mix.Project.in_project(:pipeline, tmp, [build_path: Path.join(tmp, "build")], fn _ ->
      dir = Mix.Project.compile_path()
      File.mkdir_p!(dir)
      local = Path.join(dir, "#{PipelineExtension}.beam")
      File.cp!(:code.which(PipelineExtension), local)
      assert {:ok, []} = Compiler.run(Generated, [])

      File.rm!(local)
      File.cp!(:code.which(Build), Path.join(dir, "#{Build}.beam"))
      assert {:noop, []} = Compiler.run(Generated, [])

      beam = Path.join(dir, "#{Generated}.beam")
      {:ok, {_, [attributes: attrs]}} = :beam_lib.chunks(String.to_charlist(beam), [:attributes])
      [{:elixir_semantic_metadata_v1, doc}] = attrs[:elixir_semantic_metadata]

      for arity <- [1, 2] do
        context =
          Enum.find(doc.contexts, &(&1.mfa == {Stage, :stage, arity} and &1[:argument] == 0))

        assert Enum.map(doc.scopes[context.scope].entries, & &1.value) == [:sync, :async]
      end

      assert [%{name: :outputs, value_scope: scope}] = doc.scopes[inspect(Stage)].entries
      assert Enum.map(doc.scopes[scope].entries, & &1.value) == [:all, :log, :file]
      assert %{mfa: {Stage.Options, :outputs, 1}, argument: 0, scope: scope} in doc.contexts
      assert {:ok, []} = Compiler.run(Generated, [PipelineExtension])
      refute File.exists?(beam)
    end)
  end
end
