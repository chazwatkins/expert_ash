defmodule ExpertSpark.MetadataTest do
  use ExUnit.Case, async: true

  alias ExpertSpark.{Grafts, Leaves, Metadata, Orchard, TreeExtension}
  alias TreeExtension.Tree.Nodes.Branch
  alias Grafts.Tree.Nodes.Graft
  alias Leaves.Tree.Nodes.Leaf

  @tag :tmp_dir
  test "discovery preserves first occurrence across batches and skips broken BEAMs", %{
    tmp_dir: dir
  } do
    File.cp!(:code.which(TreeExtension), Path.join(dir, "Elixir.A.beam"))
    File.write!(Path.join(dir, "Elixir.B.beam"), "incomplete")

    for i <- 1..50 do
      File.cp!(:code.which(ExpertSpark.Build), Path.join(dir, "Elixir.Consumer#{i}.beam"))
    end

    File.cp!(:code.which(Leaves), Path.join(dir, "Elixir.Z.beam"))
    assert Metadata.discover(dir) == [TreeExtension, ExpertSpark.PipelineExtension, Leaves]
  end

  @tag :tmp_dir
  test "patches follow the consumer's extension set and the current imports", %{tmp_dir: dir} do
    for module <- [ExpertSpark.PlainTree, Leaves, Grafts] do
      File.cp!(:code.which(module), Path.join(dir, "#{module}.beam"))
    end

    plain = Metadata.project_document(dir, [], __MODULE__)
    refute Map.has_key?(plain.scopes, Graft)
    refute Map.has_key?(plain.scopes, Leaf)

    File.cp!(:code.which(Orchard), Path.join(dir, "#{Orchard}.beam"))
    doc = Metadata.project_document(dir, [], __MODULE__)
    patches = ExpertSpark.Patches.entries(doc)

    req = %{
      semantic: %{scope: Graft},
      imports: [{Leaf, :leaf, 1}, {Graft, :graft, 2}],
      hint: "le"
    }

    assert [%{label: "leaf"}] = ExpertSpark.Patches.complete(patches, req)
    assert [] = ExpertSpark.Patches.complete(patches, %{req | imports: []})
    assert [] = ExpertSpark.Patches.complete(patches, Map.put(req, :context, :string))
    assert [] = ExpertSpark.Patches.complete(patches, %{req | semantic: %{scope: Leaf}})

    File.rm!(Path.join(dir, "#{Orchard}.beam"))
    assert Metadata.project_document(dir, [], __MODULE__) == plain
  end

  test "recursive scopes link to the same constructors without expanding forever" do
    doc = Metadata.document(Spark.extensions(Orchard))

    for owner <- [TreeExtension.Nodes, Branch, Graft] do
      calls = Enum.map(doc.scopes[owner].entries, & &1.mfa)
      assert {Branch, :branch, 2} in calls
      assert {Graft, :graft, 2} in calls
      assert {Leaf, :leaf, 1} in calls
      assert Enum.uniq(calls) == calls
    end

    assert doc.scopes[Leaf].entries == []
    refute Enum.any?(doc.scopes[Branch].entries, &match?({_, :internal, _}, &1.mfa))
  end

  test "patches extend existing recursive blocks without repeating their original entries" do
    doc = Metadata.document([TreeExtension, Leaves, Grafts], [TreeExtension, Grafts])

    for owner <- [TreeExtension.Nodes, Branch, Graft] do
      assert Enum.map(doc.scopes[owner].entries, & &1.mfa) |> Enum.sort() ==
               [{Leaf, :leaf, 1}, {Leaf, :leaf, 2}]
    end

    refute Map.has_key?(doc.scopes, inspect(Branch))
  end

  test "nested keywords share their value scopes with option calls" do
    doc = Metadata.document([TreeExtension])
    assert [%{name: :config, value_scope: config}] = doc.scopes[inspect(Branch)].entries
    assert %{mfa: {Branch.Options, :config, 1}, argument: 0, scope: config} in doc.contexts

    assert [
             %{name: :retry, doc: "Attempts", value_scope: retry},
             %{name: :output, value_scope: output},
             %{name: :port} = port
           ] = doc.scopes[config].entries

    refute Map.has_key?(port, :value_scope)
    assert Enum.map(doc.scopes[retry].entries, & &1.value) == [1, 2, 3]
    assert [%{value: :off}, %{name: :format, value_scope: format}] = doc.scopes[output].entries
    assert Enum.map(doc.scopes[format].entries, & &1.value) == [:csv, :json, :text]
  end
end
