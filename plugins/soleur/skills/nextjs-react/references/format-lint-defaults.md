# Formatter and linter defaults: machine-readable form

This file is what `plugins/soleur/scripts/format-lint-gate.py setup` installs on a Next.js or React
project that has neither a formatter nor a linter (ADR-336). It extends the TypeScript/Node.js
defaults ([typescript-node](../../typescript-node/references/format-lint-defaults.md)) and adds
only what the `## Formatter and linter defaults` section of [the skill](../SKILL.md) adds: Biome's
`next` and `react` rule domains, turned on explicitly. The commands are unchanged.

```soleur-format-lint-defaults
extends: typescript-node
```

The block below is deep-merged onto the extended `biome.json`.

```json file=biome.json merge=json
{
  "linter": {
    "domains": {
      "next": "recommended",
      "react": "recommended"
    }
  }
}
```
