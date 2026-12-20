defmodule ExpertAsh.MixProject do
  use Mix.Project

  def project do
    [
      app: :expert_ash,
      version: "0.1.0",
      elixir: "~> 1.17",
      elixirc_paths:
        if(Mix.env() == :test,
          do: ["lib", "test/support", "test/expert_spark/support"],
          else: ["lib"]
        ),
      deps: [
        {:ash, "~> 3.42", runtime: false},
        {:spark, "~> 2.7 and >= 2.7.6", runtime: false},
        {:igniter, "~> 0.6 and >= 0.6.29", optional: true, runtime: false}
      ]
    ]
  end
end
