defmodule ExpertAsh.InstallTest do
  use ExUnit.Case
  import Igniter.Test
  alias Mix.Tasks.ExpertAsh.Install

  test "installs a non-runtime dependency and appends the compiler only in dev and test" do
    info = Install.info([], "igniter.install")
    assert info.only == [:dev, :test]
    assert info.dep_opts == [runtime: false]

    project = test_project() |> Install.igniter() |> apply_igniter!()

    assert compilers(project, :dev) == Mix.compilers() ++ [:expert_ash]
    assert compilers(project, :test) == Mix.compilers() ++ [:expert_ash]
    assert compilers(project, :prod) == Mix.compilers()

    project |> Install.igniter() |> assert_unchanged()
  end

  test "preserves custom compilers and their order" do
    mix = """
    defmodule Example.MixProject do
      use Mix.Project
      def project, do: [app: :example, compilers: [:phoenix_live_view] ++ Mix.compilers()]
    end
    """

    project = test_project(files: %{"mix.exs" => mix}) |> Install.igniter() |> apply_igniter!()
    assert compilers(project, :test) == [:phoenix_live_view] ++ Mix.compilers() ++ [:expert_ash]
    assert compilers(project, :prod) == [:phoenix_live_view] ++ Mix.compilers()
    project |> Install.igniter() |> assert_unchanged()
  end

  defp compilers(project, env) do
    ast = Code.string_to_quoted!(project.assigns.test_files["mix.exs"])
    {:compilers, expression} = Enum.find(Macro.prewalker(ast), &match?({:compilers, _}, &1))

    expression =
      Macro.prewalk(expression, fn
        {{:., _, [{:__aliases__, _, [:Mix]}, :env]}, _, []} -> env
        node -> node
      end)

    {compilers, _} = Code.eval_quoted(expression)
    compilers
  end
end
