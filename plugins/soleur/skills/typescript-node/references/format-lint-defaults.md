# Formatter and linter defaults: machine-readable form

This file is what `plugins/soleur/scripts/format-lint-gate.py setup` installs on a TypeScript or
Node.js project that has neither a formatter nor a linter (ADR-332). The choice and its reasons
are stated in the `## Formatter and linter defaults` section of [the skill](../SKILL.md); this file
restates only the commands and the config file, in a form the gate parses. Change both together:
`plugins/soleur/scripts/format-lint-gate.test.sh` fails when a command here is not stated in the
section.

```soleur-format-lint-defaults
tools: Biome
install: npm i -D -E @biomejs/biome
config_files: biome.json
format_check: npx --no-install biome format .
format_write: npx --no-install biome format --write .
lint: npx --no-install biome lint .
# package.json script bodies: the package's bin is `biome`, not the npx package spec.
format_check_script: biome format .
format_script: biome format --write .
lint_script: biome lint .
```

```json file=biome.json
{
  "$schema": "https://biomejs.dev/schemas/2.6.9/schema.json",
  "vcs": { "enabled": true, "clientKind": "git", "useIgnoreFile": true },
  "files": { "ignoreUnknown": false },
  "formatter": { "enabled": true, "indentStyle": "space", "indentWidth": 2, "lineWidth": 100 },
  "linter": {
    "enabled": true,
    "rules": {
      "preset": "recommended",
      "nursery": {
        "noFloatingPromises": "warn",
        "noMisusedPromises": "warn"
      }
    }
  },
  "assist": { "enabled": true, "actions": { "source": { "organizeImports": "on" } } }
}
```
