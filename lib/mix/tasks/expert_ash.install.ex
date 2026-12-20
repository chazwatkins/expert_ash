if Code.ensure_loaded?(Igniter) do
  defmodule Mix.Tasks.ExpertAsh.Install do
    @shortdoc "Configures ExpertAsh for development and test"
    @moduledoc @shortdoc
    use Igniter.Mix.Task

    @impl true
    def info(_argv, _source) do
      %Igniter.Mix.Task.Info{only: [:dev, :test], dep_opts: [runtime: false]}
    end

    @impl true
    def igniter(igniter) do
      igniter
      |> Igniter.Project.MixProject.update(:project, [:compilers], &append_compiler/1)
      |> Igniter.add_notice("""
      Restart Expert to index your Ash resources and Spark extensions.
      Use a build with semantic metadata support (https://github.com/expert-lsp/expert/pull/931).
      In VS Code, set expert.server.releasePathOverride to the absolute path of start_expert.
      """)
    end

    defp append_compiler(zipper) do
      existing = if zipper, do: zipper.node, else: quote(do: Mix.compilers())

      if Enum.member?(Macro.prewalker(existing), :expert_ash) do
        {:ok, zipper}
      else
        code =
          quote do
            unquote(existing) ++ if(Mix.env() in [:dev, :test], do: [:expert_ash], else: [])
          end

        {:ok, {:code, code}}
      end
    end
  end
end
