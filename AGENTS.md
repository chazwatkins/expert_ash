# Ecosystem compatibility

- Keep permanent regression tests focused on Ash and small local Spark DSLs. Do not commit a third-party package matrix, consumer project or its dependencies.
- When changing discovery, metadata or Expert handlers, pick a current extension that exercises the changed behavior. For a reported package issue, use that package and version. Fetch it in a temporary Mix project outside this repository with ExpertAsh as a path dependency.
- Compile a resource or domain using the extension with the `:expert_ash` compiler enabled and `MIX_ENV=test EXPERT_PARENT_NODE=expert@localhost mix compile`. Check the generated metadata and exercise the affected features through Expert, including completion, hover and go-to-definition where applicable. Check that unrelated resources get no extension suggestions.
- Report the versions, results and gaps, then discard the temporary project. Capture regressions in the local fixtures.
