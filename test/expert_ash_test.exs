defmodule ExpertAshTest do
  use ExUnit.Case, async: true

  alias ExpertAsh.{Blog, Post}

  setup_all do
    {:ok, {ExpertAsh, [attributes: attrs]}} =
      :beam_lib.chunks(:code.which(ExpertAsh), [:attributes])

    [{:elixir_semantic_metadata_v1, doc}, {:elixir_semantic_metadata_v1, loads}] =
      attrs[:elixir_semantic_metadata]

    %{doc: doc, loads: loads}
  end

  test "all contexts and injected macros exist in the installed Ash version", %{doc: doc} do
    assert Enum.uniq_by(doc.contexts, &Map.delete(&1, :scope)) == doc.contexts

    for %{mfa: {module, name, arity}, scope: scope} <- doc.contexts do
      assert Map.has_key?(doc.scopes, scope)
      assert Code.ensure_loaded?(module)
      assert macro_exported?(module, name, arity) or function_exported?(module, name, arity)
    end

    for {_, scope} <- doc.scopes do
      assert Enum.uniq_by(scope.entries, &Map.take(&1, [:kind, :mfa, :name, :value])) ==
               scope.entries

      for entry <- scope.entries, entry.kind != :literal do
        assert is_binary(entry.doc) or
                 match?({_, kind, _, _} when kind in [:function, :macro], entry.doc)

        if entry[:value_scope], do: assert(Map.has_key?(doc.scopes, entry.value_scope))

        if entry.kind == :macro do
          {module, name, arity} = entry.mfa
          assert Code.ensure_loaded?(module) and macro_exported?(module, name, arity)
        end
      end
    end
  end

  test "the dependency includes typed struct fields without a project compiler", %{doc: doc} do
    typed_struct = scope(doc, {Ash.TypedStruct.Dsl, :typed_struct, 1}, :do)

    assert Enum.any?(
             typed_struct.entries,
             &(&1.mfa == {Ash.TypedStruct.Dsl.TypedStruct.Field, :field, 3})
           )

    assert Ash.TypedStruct.Dsl in ExpertAsh.Metadata.extensions()
  end

  test "policies include imported checks and options on short and long forms", %{doc: doc} do
    policies = scope(doc, {Ash.Policy.Authorizer, :policies, 1}, :do)
    assert Enum.any?(policies.entries, &(&1.mfa == {Ash.Policy.Check.Builtins, :action, 1}))

    for arity <- [1, 2] do
      policy = {Ash.Policy.Authorizer.Policies.Policy, :policy, arity}

      assert Enum.any?(
               scope(doc, policy, :do).entries,
               &match?(%{mfa: {_, :authorize_if, _}}, &1)
             )

      key = Enum.find(scope(doc, policy, arity - 1).entries, &(&1.name == :access_type))

      assert Enum.map(doc.scopes[key.value_scope].entries, & &1.value) == [
               :strict,
               :filter,
               :runtime
             ]
    end
  end

  test "Reactor patches have option contexts without a fictitious top-level macro", %{doc: doc} do
    refute Enum.any?(doc.contexts, &(&1.mfa == {Reactor.Dsl, :reactor, 1}))
    assert scope(doc, {Ash.Reactor.Reactor.Read, :read, 4}, :do).entries != []
    assert scope(doc, {Ash.Notifier.PubSub, :pub_sub, 1}, :do).entries != []

    group = Reactor.Dsl.Reactor.Group
    block = scope(doc, {group, :group, 2}, :do)
    assert Enum.any?(block.entries, &(&1.mfa == {group, :group, 2}))
    refute Enum.any?(block.entries, &match?({_, :input, _}, &1.mfa))
    [{handler, fun, 1}] = block.data[:expert].facets.completion
    req = %{semantic: %{scope: group}, hint: "rea", imports: []}
    assert apply(handler, fun, [req]) == []
    imports = [{Ash.Reactor.Reactor.Read, :read, 4}]
    assert [%{label: "read"}] = apply(handler, fun, [%{req | imports: imports}])
  end

  test "actions expose create, its nested argument and accept options", %{doc: doc} do
    actions = scope(doc, {Ash.Resource.Dsl, :actions, 1}, :do)
    create = {Ash.Resource.Dsl.Actions.Create, :create, 2}
    assert Enum.any?(actions.entries, &(&1.mfa == create and &1.doc != ""))
    block = scope(doc, create, :do)
    assert Enum.any?(block.entries, &match?(%{mfa: {_, :argument, 3}}, &1))
    assert Enum.any?(block.entries, &match?(%{mfa: {_, :accept, 1}}, &1))
    options = scope(doc, create, 1)
    assert Enum.any?(options.entries, &match?(%{name: :accept, value_scope: :accepted}, &1))
  end

  test "code interfaces resolve to real exports with default arguments", %{doc: doc} do
    for {host, macro, id, name} <- [
          {Post, Ash.Resource.Dsl.CodeInterface.Define, "list_posts", :list_posts},
          {Blog, Ash.Domain.Dsl.Resources.Resource.Define, "publish", :publish}
        ] do
      interface = scope(doc, {macro, :define, 2}, 0)
      [{handler, fun, 1}] = interface.data[:expert].facets.resolve
      req = %{request(:interface) | module: inspect(host), identifier: id}

      assert %{entity: %{kind: :function, module: ^host, name: ^name, arity: 2}} =
               apply(handler, fun, [req])

      assert function_exported?(host, name, 2)
      assert ExpertAsh.resolve(%{req | identifier: "__info__"}) == nil
    end
  end

  test "domain define action values point to the aliased resource", %{doc: doc} do
    options = scope(doc, {Ash.Domain.Dsl.Resources.Resource.Define, :define, 2}, 1)
    assert %{value_scope: :interface_actions} = Enum.find(options.entries, &(&1.name == :action))
    req = %{request(:interface_actions) | module: inspect(Blog), identifier: "published"}
    assert ExpertAsh.hover(req) =~ "Published posts."
    assert_location(req, "read :published")
  end

  test "action completion filters by type and replaces the leading colon", %{doc: doc} do
    read = scope(doc, {Ash.Query, :for_read, 3}, 1)
    [{handler, fun, 1}] = read.data[:expert].facets.completion
    req = %{request(:read) | source: "π :pu", hint: "pu", position: %{line: 1, character: 6}}

    assert [%{label: ":published", range: %{start: %{character: 3}, end: %{character: 6}}}] =
             apply(handler, fun, [req])

    assert [%{label: ":submit"}] = ExpertAsh.complete(request(:create))

    assert [%{label: ":revise"}] =
             ExpertAsh.complete(%{request(:update) | call: %{args: [quote(do: %Article{})]}})
  end

  test "filter expressions use bare names and accept excludes read-only fields" do
    req = %{
      request(:expression)
      | hint: "ti",
        source: "ti",
        position: %{line: 1, character: 3},
        identifier: "title"
    }

    assert [%{label: "title"}] = ExpertAsh.complete(req)
    assert ExpertAsh.hover(req) =~ "Ash.Type.String"
    assert_location(req, "attribute :title")
    accepted = %{request(:accepted) | module: inspect(Post), ancestors: []}
    labels = Enum.map(ExpertAsh.complete(accepted), & &1.label)
    assert ":title" in labels
    refute ":token" in labels
  end

  test "filter paths resolve fields on the destination, including hover and definition" do
    req = %{
      request(:expression)
      | source: "author.manager.full_name",
        hint: "fu",
        identifier: "full_name",
        position: %{line: 1, character: 18}
    }

    assert [%{label: "full_name", range: %{start: %{character: 16}}}] = ExpertAsh.complete(req)
    assert ExpertAsh.hover(req) =~ "Author's name."
    assert_location(req, "attribute(:full_name")
    assert ExpertAsh.complete(%{req | source: "author.unknown.ti", hint: "ti"}) == []
  end

  test "sorts, changesets and introspection limit suggestions to valid fields", %{doc: doc} do
    for {target, source, expected, excluded} <- [
          {{Ash.Query, :sort, 2}, quote(do: Ash.Query.new(Article)), ":title", ":token"},
          {{Ash.Changeset, :manage_relationship, 4}, quote(do: Ash.Changeset.new(%Article{})),
           ":author", ":title"},
          {{Ash.Changeset, :for_action, 3}, quote(do: Article), ":submit", ":published"},
          {{Ash.Resource.Info, :calculation, 2}, quote(do: Article), ":headline", ":title"}
        ] do
      context = Enum.find(doc.contexts, &(&1.mfa == target and &1.argument == 1))
      req = %{request(context.scope) | call: %{args: [source]}}
      labels = Enum.map(ExpertAsh.complete(req), & &1.label)
      assert expected in labels
      refute excluded in labels
    end
  end

  test "action input keys exclude private arguments, other actions and existing keys", %{doc: doc} do
    cursor = {:__cursor__, [], []}

    input = fn target, action, params ->
      assert scope(doc, target, 2) == doc.scopes.inputs

      %{
        request(:inputs)
        | semantic: %{scope: :inputs, target: target},
          call: %{args: [quote(do: Article), {:__block__, [], [action]}, params]},
          identifier: "topic"
      }
    end

    read = {Ash.Query, :for_read, 3}
    create = {Ash.Changeset, :for_create, 4}
    req = input.(read, :published, {:%{}, [], [cursor]})

    assert [%{label: "topic: ", detail: "Ash argument · Ash.Type.String"}] =
             ExpertAsh.complete(req)

    assert ExpertAsh.hover(req) =~ "Topic to match."
    assert_location(req, "argument(:topic")
    assert ExpertAsh.complete(input.(read, :submit, cursor)) == []
    assert ExpertAsh.complete(input.(read, :unknown, cursor)) == []
    assert ExpertAsh.complete(input.(read, :published, {:%{}, [], [topic: cursor]})) == []

    assert [%{label: "notify: "}, %{label: "title: "}] =
             ExpertAsh.complete(input.(create, :submit, cursor))

    assert [%{label: "notify: "}] =
             ExpertAsh.complete(input.(create, :submit, [{:title, 1}, cursor]))
  end

  test "argument access follows explicit constructors and pipelines" do
    for source <- [
          quote(do: Ash.Query.for_read(Article, :published)),
          quote(do: Article |> Ash.Query.for_read(:published))
        ] do
      req = %{request(:arguments) | call: %{args: [source]}, hint: "to", identifier: "topic"}
      assert [%{label: ":topic"}] = ExpertAsh.complete(req)
      assert_location(req, "argument(:topic")
    end

    req = %{
      request(:arguments)
      | call: %{args: [quote(do: Article |> Other.for_read(:published))]}
    }

    assert ExpertAsh.complete(req) == []
  end

  test "nested loads follow only Ash relationship paths", %{loads: loads} do
    assert %{language_id: "elixir", scope: :nested_load} in loads.contexts
    [{handler, fun, 1}] = loads.scopes.nested_load.data[:expert].facets.completion

    req = fn ast ->
      path = Macro.path(ast, &match?({:__cursor__, _, _}, &1))
      %{request(:nested_load) | ancestors: path, hint: "fu", identifier: "full_name"}
    end

    load = req.(quote(do: Article |> Ash.Query.load(author: [manager: [__cursor__()]])))
    assert [%{label: ":full_name"}] = apply(handler, fun, [load])
    assert ExpertAsh.hover(load) =~ "Author's name."
    assert_location(load, "attribute(:full_name")

    for ast <- [
          quote(do: Other.load(Article, author: __cursor__())),
          quote(do: Ash.Query.load(Article, unknown: __cursor__())),
          quote(do: Ash.load!(%Article{}, :title, author: __cursor__()))
        ] do
      assert ExpertAsh.complete(req.(ast)) == []
    end
  end

  test "calculation and action interfaces navigate to compiled declarations", %{doc: doc} do
    args = %{
      request(:interface_args)
      | module: inspect(Blog),
        identifier: "notify",
        ancestors: [quote(do: define(:publish, args: [])) | request(:interface_args).ancestors]
    }

    assert_location(args, "argument(:notify")
    options = Ash.Resource.Dsl.CodeInterface.DefineCalculation.Options
    assert scope(doc, {options, :calculation, 1}, 0) == doc.scopes.interface_calculations
    req = %{request(:interface_calculations) | identifier: "headline"}
    assert ExpertAsh.hover(req) =~ "Ash calculation · Ash.Type.String"
    assert_location(req, "calculate(:headline")

    assert %{entity: %{module: Post, name: :get_headline, arity: 2}} =
             ExpertAsh.resolve(%{
               request(:interface)
               | module: inspect(Post),
                 identifier: "get_headline"
             })
  end

  test "resource expressions expose typed aggregates and calculations", %{doc: doc} do
    target = {Ash.Expr, :expr, 1}
    assert scope(doc, target, 0) == doc.scopes.expression

    req = %{
      request(:expression)
      | semantic: %{scope: :expression, target: target},
        module: inspect(Post),
        call: %{args: [quote(do: value)]},
        hint: "author_c",
        identifier: "author_count"
    }

    assert [%{label: "author_count", detail: "Ash count aggregate · Ash.Type.Integer"}] =
             ExpertAsh.complete(req)

    assert ExpertAsh.hover(req) =~ "Number of authors."
    assert_location(req, "count(:author_count")
    assert_location(%{req | identifier: "headline"}, "calculate(:headline")
    assert ExpertAsh.complete(%{req | module: inspect(Blog)}) == []
  end

  test "unknown resources and dynamic inputs leave normal completion alone" do
    for source <- [quote(do: Missing.Resource), quote(do: query), quote(do: String)] do
      req = %{request(:fields) | call: %{args: [source]}, identifier: "title"}
      assert ExpertAsh.complete(req) == []
      assert ExpertAsh.hover(req) == nil
      assert ExpertAsh.definition(req) == []
    end
  end

  defp scope(doc, target, position) do
    context =
      Enum.find(doc.contexts, &(&1.mfa == target and (&1[:block] || &1[:argument]) == position))

    Map.fetch!(doc.scopes, context.scope)
  end

  defp request(scope) do
    %{
      aliases: %{[:Article] => Post},
      ancestors: [quote(do: resource(Article, do: nil))],
      module: nil,
      call: %{args: [quote(do: Article)]},
      semantic: %{scope: scope},
      source: "",
      hint: "",
      identifier: nil,
      position: %{line: 1, character: 1}
    }
  end

  defp assert_location(request, expected) do
    assert [%{path: path, range: %{start: %{line: line}}}] = ExpertAsh.definition(request)
    assert path == Path.expand("support/post.ex", __DIR__)
    assert Enum.at(File.stream!(path), line - 1) =~ expected
  end
end
