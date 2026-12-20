defmodule Mix.Tasks.Compile.ExpertAsh do
  @moduledoc "Generates Expert metadata for the Spark extensions used by this Mix application."
  use Mix.Task.Compiler

  @impl true
  def run(_args) do
    app = Mix.Project.config()[:app]
    module = Module.concat(ExpertAsh.Generated, Macro.camelize(to_string(app)))
    ExpertSpark.Compiler.run(module, ExpertAsh.Metadata.extensions())
  end
end
