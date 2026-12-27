#!/usr/bin/env bash
set -euo pipefail

[[ -n "${CODEX_THREAD_ID:-}" || -n "${PLUGIN_ROOT:-}" ]] || exit 0
hook_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
skills_root="$hook_root"
# A versionless local marketplace entry installs under <market>/<name>/local.
# Only publish the sibling's location. Keep the instructions inside the hook
# package so they are covered by the same approval as this script.
if [[ -f "$hook_root/.codex-plugin/plugin.json" ]] &&
  jq -e '.name == "soleur-hooks"' "$hook_root/.codex-plugin/plugin.json" >/dev/null; then
  skills_root="${hook_root%/*/*}/soleur/local"
  if [[ "$hook_root" != */soleur-codex/soleur-hooks/local ||
        -L "${skills_root%/*}" || -L "$skills_root" || ! -f "$skills_root/codex/skills/go/SKILL.md" ]]; then
    jq -n '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext:
      "Soleur hooks could not locate the skills package. Check codex plugin add soleur@soleur-codex before using Soleur."}}'
    exit 0
  fi
fi
jq -n --arg root "$skills_root" --arg hooks "$hook_root" \
  --rawfile instructions "$hook_root/codex/INSTRUCTIONS.md" \
  '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext:
    ("Soleur plugin root: " + $root + "\nSoleur hooks root: " + $hooks + "\n" + $instructions)}}'
