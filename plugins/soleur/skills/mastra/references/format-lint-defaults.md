# Formatter and linter defaults: machine-readable form

This file is what `plugins/soleur/scripts/format-lint-gate.py setup` installs on a Mastra project
that has neither a formatter nor a linter (ADR-336). It extends the TypeScript/Node.js defaults
([typescript-node](../../typescript-node/references/format-lint-defaults.md)) and adds only what
the `## Formatter and linter defaults` section of [the skill](../SKILL.md) adds: the lint command
also runs Mastra's structural lint. The base `biome.json` reads `.gitignore`
(`vcs.useIgnoreFile`), so `.mastra/` stays out of formatting and linting once `.gitignore` lists
it, as that section requires.

```soleur-format-lint-defaults
extends: typescript-node
lint: npx --no-install biome lint . && MASTRA_TELEMETRY_DISABLED=1 npx mastra lint
lint_script: biome lint . && MASTRA_TELEMETRY_DISABLED=1 mastra lint
```
