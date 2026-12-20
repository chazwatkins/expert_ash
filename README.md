# ExpertAsh

ExpertAsh teaches the [Expert](https://github.com/expert-lsp/expert) Elixir language server about Ash's generated DSL macros, resource fields, actions and code interfaces. It reads Spark schemas from the installed Ash dependency at compile time and inspects compiled resources at editor request time.

**Experimental:** requires Expert with [semantic metadata support](https://github.com/expert-lsp/expert/pull/931). The extension follows the same BEAM metadata protocol as [ExpertPhoenix](https://github.com/doorgan/expert_phoenix).

## Installation

In a project using Ash 3.42 or later in the 3.x series, add this entry to `deps/0` in `mix.exs`:

```elixir
{:expert_ash, github: "chazwatkins/expert_ash", only: [:dev, :test], runtime: false}
```

ExpertAsh discovers Spark extensions in the compiled Ash and Reactor packages, including resources, domains, typed structs, policies and Reactor steps. **For third-party and local Spark extensions**, add this entry to the list returned by `project/0` in the application that defines the resources:

```elixir
compilers: Mix.compilers() ++ if(Mix.env() in [:dev, :test], do: [:expert_ash], else: [])
```

If you already have a compiler list, append the conditional list to it. Run `mix deps.get`, then restart Expert. No changes to resources or domains are required.

Expert currently builds projects in `:test`, even when you develop in `:dev`. Its engine sets `EXPERT_PARENT_NODE`. Without that signal, the compiler skips the project scan and writes no metadata, so ordinary `mix compile` and `mix test` runs leave the application build untouched by ExpertAsh.

The compiler finds local `Spark.Dsl.Extension` definitions and reads the extension lists recorded by compiled DSL consumers, including non-Ash DSLs. It writes their semantic metadata to a generated BEAM in the application's build directory. This lets Expert discover extensions such as AshPostgres and AshStateMachine without ExpertAsh depending on them. An installed dependency needs a compiled consumer in the application. Recompile after changing extensions. Removing the last additional extension removes the generated metadata.

## Try it

With `Post` aliased to a compiled resource, `|` marks the cursor:

| Code | Suggestions |
| --- | --- |
| `attributes do …` | Attribute macros and their options |
| `actions do …` | Action macros, then nested arguments, changes and options |
| `accept [:ti\|]` | Writable attributes in the current resource |
| `define :recent_posts, action: :re\|` | Actions on the resource, including inside a domain's `resource` block |
| `Post \|> Ash.Query.for_read(:re\|)` | Read actions only |
| `Ash.Changeset.for_create(Post, :su\|)` | Create actions only |
| `Ash.Changeset.for_create(Post, :submit, %{ti\|})` | Public arguments and accepted attributes, excluding keys already supplied |
| `Post \|> Ash.Query.for_read(:published) \|> Ash.Query.get_argument(:to\|)` | Arguments of the selected action |
| `define :list_posts, action: :published, args: [:to\|]` | Inputs of the compiled code interface's action |
| `define_calculation :get_headline, calculation: :he\|` | Calculations on the resource |
| `Ash.calculate!(Post, :he\|)` | Calculations only |
| `expr(author.na\|)` | Related fields inside a compiled resource |
| `Ash.Query.filter(Post, ti\|)` | Bare field names |
| `Ash.Query.filter(Post, author.manager.na\|)` | Fields on the related manager resource |
| `Ash.Query.sort(Post, [:ti\|])` | Sortable fields |
| `Ash.Changeset.manage_relationship(Ash.Changeset.new(%Post{}), :au\|, input)` | Relationships |
| `policy action(:re\|) do …` | Actions on the current resource |
| `postgres do … custom_indexes do …` | Index macros and options from AshPostgres |
| `state_machine do … transitions do …` | Transition macros and options from AshStateMachine |
| `Ash.Query.select(Post, [:ti\|])` | Attribute atoms |
| `Ash.Query.load(Post, :au\|)` | Fields, including relationships and calculations |
| `Ash.Query.load(Post, author: [manager: [:na\|]])` | Fields on the manager resource |

Hover over a field, action or argument for its description. Aggregates show their kind and inferred result type when available. Go to definition uses Spark's source annotation when present. On the name in `define` or `define_calculation`, ExpertAsh resolves the generated function at its full exported arity.

Action inputs require a literal action name. Nested keyword loads work with qualified or aliased `Ash.load/2`, `Ash.load!/2`, `Ash.Query.load/2` and `Ash.Changeset.load/2` calls, including pipelines. ExpertAsh follows literal relationship keys and stops at an unknown relationship.

Spark schemas supply nested sections, recursive entities, imported helpers and nested keyword options. For example, inside a Reactor `group`, Expert can suggest another `group` or a step. It offers patched steps only when the cursor imports their macros. Recompile after adding or removing an extension: Spark uses the last successful compilation to resolve imports.

Expert follows nested keyword keys to their permitted values, including booleans, literals, enumerations and ranges of up to 64 choices. It skips hidden options and does not run custom validators to guess values. Package-specific semantics beyond the schema need dedicated handlers. ExpertAsh does not infer resources from arbitrary variables or change compiler diagnostics.

## Development

Run `mix deps.get`, `mix format --check-formatted` and `mix test`. Tests read the persisted BEAM metadata and exercise the handlers against a compiled Ash resource and domain.

`lib/expert_spark/` and `test/expert_spark/` depend only on Spark and Elixir's tooling. They handle discovery, schema traversal, positional and keyword completions, and generated metadata. Run `mix test test/expert_spark` to exercise a standalone DSL. Keep resource lookups, code interfaces and other Ash semantics in `ExpertAsh` and `ExpertAsh.Metadata`. The `:expert_ash` Mix task supplies the generated module name and the extensions already indexed by the dependency.
