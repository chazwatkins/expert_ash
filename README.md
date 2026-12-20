# ExpertAsh

ExpertAsh teaches the [Expert](https://github.com/expert-lsp/expert) Elixir language server about Ash's generated DSL macros, resource fields, actions and code interfaces. It reads Spark schemas from the installed Ash dependency at compile time and inspects compiled resources at editor request time.

**Experimental:** requires Expert with [semantic metadata support](https://github.com/expert-lsp/expert/pull/931). The extension follows the same BEAM metadata protocol as [ExpertPhoenix](https://github.com/doorgan/expert_phoenix).

## Installation

In a project using Ash 3.42 or later in the 3.x series, add this entry to `deps/0` in `mix.exs`:

```elixir
{:expert_ash, github: "chazwatkins/expert_ash", only: :test, runtime: false}
```

Run `mix deps.get` and `MIX_ENV=test mix compile`, then restart Expert. Expert indexes the dependency in the test environment. No changes to resources or domains are required.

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
| `Ash.Query.filter(Post, ti\|)` | Bare field names |
| `Ash.Query.select(Post, [:ti\|])` | Attribute atoms |
| `Ash.Query.load(Post, :au\|)` | Fields, including relationships and calculations |

Hover over a field or action for its description. Go to definition uses Spark's source annotation when present. On the name in `define` or `define_calculation`, ExpertAsh resolves the generated function at its full exported arity.

The extension uses the last successful compilation. It cannot infer a resource from an arbitrary variable, follow nested relationship paths, or change Elixir compiler diagnostics. Static DSL metadata covers Ash's built-in resource and domain sections, not third-party extensions.

## Development

Run `mix deps.get`, `mix format --check-formatted` and `mix test`. Tests read the persisted BEAM metadata and exercise the handlers against a compiled Ash resource and domain.
