defmodule ExpertSpark.PipelineExtension do
  defmodule Stage do
    defstruct [:mode, :outputs, :__spark_metadata__]
  end

  @stage %Spark.Dsl.Entity{
    name: :stage,
    target: Stage,
    args: [:mode],
    schema: [
      mode: [type: {:in, [:sync, :async]}],
      outputs: [type: {:wrap_list, {:or, [{:literal, :all}, {:one_of, [:log, :file]}]}}]
    ]
  }

  use Spark.Dsl.Extension,
    sections: [%Spark.Dsl.Section{name: :pipeline, entities: [@stage]}]
end

defmodule ExpertSpark.Pipeline do
  use Spark.Dsl, default_extensions: [extensions: [ExpertSpark.PipelineExtension]]
end

defmodule ExpertSpark.Build do
  use ExpertSpark.Pipeline

  pipeline do
    stage(:sync, outputs: [:file])
  end
end
