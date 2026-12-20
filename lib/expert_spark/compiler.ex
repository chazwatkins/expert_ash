defmodule ExpertSpark.Compiler do
  @moduledoc false

  alias ExpertSpark.Metadata

  def run(module, builtins) do
    if Mix.env() in [:dev, :test] and System.get_env("EXPERT_PARENT_NODE") not in [nil, ""] do
      generate(module, builtins)
    else
      {:noop, []}
    end
  end

  defp generate(module, builtins) do
    path = Path.join(Mix.Project.compile_path(), "#{module}.beam")

    document = Metadata.project_document(Mix.Project.compile_path(), builtins, module)
    metadata = {:elixir_semantic_metadata_v1, document}
    previous = attributes(path)

    cond do
      previous[:elixir_semantic_metadata] == [metadata] or
          (previous == [] and document.contexts == []) ->
        {:noop, []}

      previous != [] and previous[:expert_spark_generated] != [true] ->
        Mix.raise("Cannot write Spark metadata: #{inspect(module)} already exists")

      true ->
        if previous != [] do
          File.rm!(path)
          :code.delete(module)
          :code.soft_purge(module)
        end

        if document.contexts != [], do: write_metadata(module, path, metadata)
        {:ok, []}
    end
  end

  defp write_metadata(module, path, {_, document} = metadata) do
    patches = ExpertSpark.Patches.entries(document)

    body =
      quote do
        @moduledoc false
        Module.register_attribute(__MODULE__, :expert_spark_generated, persist: true)
        @expert_spark_generated true
        Module.register_attribute(__MODULE__, :elixir_semantic_metadata,
          accumulate: true,
          persist: true
        )

        @elixir_semantic_metadata unquote(Macro.escape(metadata))

        def complete_patch(request) do
          ExpertSpark.Patches.complete(unquote(Macro.escape(patches)), request)
        end
      end

    {:module, ^module, binary, _} =
      Module.create(module, body, file: Path.expand("mix.exs"), line: 1)

    File.write!(path, binary)
  end

  defp attributes(path) do
    case :beam_lib.chunks(String.to_charlist(path), [:attributes]) do
      {:ok, {_, [attributes: attrs]}} -> attrs
      {:error, :beam_lib, _} -> []
    end
  end
end
