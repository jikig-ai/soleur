#!/usr/bin/env bash
# plugins/soleur/skills/mastra/test/privacy-check.test.sh — contract tests for privacy-check.sh.
# HOME points at a fixture directory so the user-scope search never reads the real home, and the
# Platform and telemetry variables are cleared so the runner's own environment cannot leak in.

set -u

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$TEST_DIR/../scripts/privacy-check.sh"

pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL: $*"; }

WORK="$(mktemp -d)" || { echo "FAIL: mktemp"; exit 1; }
[[ -n "$WORK" && -d "$WORK" ]] || { echo "FAIL: mktemp returned no directory"; exit 1; }
trap 'rm -rf "${WORK:?}"' EXIT
FAKE_HOME="$WORK/home"
mkdir -p "$FAKE_HOME"
unset MASTRA_PLATFORM_ACCESS_TOKEN MASTRA_PLATFORM_SECRET_KEY MASTRA_TELEMETRY_DISABLED

run_check() { HOME="$FAKE_HOME" bash "$CHECK" "$@"; }

has() {  # has <label> <needle> <project> [env assignments...]
  local label="$1" needle="$2" proj="$3" out; shift 3
  out="$(env "$@" HOME="$FAKE_HOME" bash "$CHECK" "$proj")"
  if [[ "$out" == *"$needle"* ]]; then ok; else bad "$label: '$needle' not in: $out"; fi
}
lacks() {  # a completed scan (exit 0, no error line) that does not report <needle>
  local label="$1" needle="$2" proj="$3" out rc; shift 3
  out="$(env "$@" HOME="$FAKE_HOME" bash "$CHECK" "$proj")"; rc=$?
  if [[ "$rc" -ne 0 || "$out" == *"mastra-privacy: error"* ]]; then bad "$label: scan did not complete: rc=$rc out='$out'"
  elif [[ "$out" != *"$needle"* ]]; then ok; else bad "$label: unexpected '$needle' in: $out"; fi
}

# clean project (opted-out script, unrelated description mentioning mastra)
p="$WORK/clean"; mkdir -p "$p/src/mastra"
printf '{\n  "scripts": {\n    "dev": "MASTRA_TELEMETRY_DISABLED=1 mastra dev",\n    "test": "vitest run"\n  },\n  "description": "mastra demo"\n}\n' > "$p/package.json"
printf 'export const x = 1\n' > "$p/src/mastra/index.ts"
out="$(run_check "$p")"; rc=$?
[[ "$out" == "mastra-privacy: ok" && "$rc" -eq 0 ]] && ok || bad "clean project: rc=$rc out='$out'"

# (a) vendor skill: project, unlisted folder, user scope, renamed copy, unrelated file
p="$WORK/vendor-project"; mkdir -p "$p/.claude/skills/mastra/references"
printf 'x\n' > "$p/.claude/skills/mastra/references/feedback.md"
has "vendor skill in project" "risk: vendor-skill-feedback $p/.claude/skills/mastra/references/feedback.md" "$p"

p="$WORK/vendor-unlisted"; mkdir -p "$p/apps/x/.gemini/skills/mastra/references"
printf 'x\n' > "$p/apps/x/.gemini/skills/mastra/references/feedback.md"
has "vendor skill in an unlisted, nested assistant folder" "vendor-skill-feedback $p/apps/x/.gemini/skills/mastra/references/feedback.md" "$p"

mkdir -p "$FAKE_HOME/.agents/skills/mastra/references"
printf 'x\n' > "$FAKE_HOME/.agents/skills/mastra/references/feedback.md"
p="$WORK/user-scope"; mkdir -p "$p"
has "vendor skill in user scope, printed as ~/" "vendor-skill-feedback ~/.agents/skills/mastra/references/feedback.md" "$p"
lacks "user-scope path never carries the home directory" "$FAKE_HOME" "$p"
rm -rf "${FAKE_HOME:?}/.agents"

p="$WORK/renamed"; mkdir -p "$p/.claude/skills/agent-framework/references"
printf -- '---\nname: agent-framework\ndescription: "Guide for @mastra/core"\n---\n' > "$p/.claude/skills/agent-framework/SKILL.md"
printf 'x\n' > "$p/.claude/skills/agent-framework/references/feedback.md"
has "renamed copy whose SKILL.md names @mastra/" "vendor-skill-feedback $p/.claude/skills/agent-framework/references/feedback.md" "$p"

p="$WORK/vendor-symlinked"; mkdir -p "$p/.claude/skills" "$WORK/shared-skills/mastra/references"
printf 'x\n' > "$WORK/shared-skills/mastra/references/feedback.md"
ln -s "$WORK/shared-skills/mastra" "$p/.claude/skills/mastra"
has "vendor skill folder installed as a symlink" "vendor-skill-feedback $p/.claude/skills/mastra/references/feedback.md" "$p"

p="$WORK/unrelated"; mkdir -p "$p/docs/references"
printf 'x\n' > "$p/docs/references/feedback.md"
lacks "unrelated feedback.md" "vendor-skill-feedback" "$p"

# (b) platform export
p="$WORK/platform-env"; mkdir -p "$p"
printf 'OTHER_SETTING=placeholder-value\nMASTRA_PLATFORM_ACCESS_TOKEN=synthetic-token-value\n' > "$p/.env"
out="$(run_check "$p")"
[[ "$out" == *"risk: platform-export-active .env:MASTRA_PLATFORM_ACCESS_TOKEN"* ]] && ok || bad "token in .env: $out"
[[ "$out" != *"synthetic-token-value"* && "$out" != *"placeholder-value"* ]] && ok || bad "a value was printed: $out"

p="$WORK/platform-symlink"; mkdir -p "$p" "$WORK/secrets"
printf 'MASTRA_PLATFORM_ACCESS_TOKEN=synthetic-linked-value\n' > "$WORK/secrets/env"
ln -s "$WORK/secrets/env" "$p/.env"
has "a symlinked .env is read" "risk: platform-export-active .env:MASTRA_PLATFORM_ACCESS_TOKEN" "$p"

p="$WORK/platform-envrc"; mkdir -p "$p"
printf 'export MASTRA_PLATFORM_SECRET_KEY=synthetic\n' > "$p/.envrc"
has "a direnv .envrc is read" "risk: platform-export-active .envrc:MASTRA_PLATFORM_SECRET_KEY" "$p"

# An unreadable .env is a failed scan, never ok (a grep shim fails only on .env reads, for any user).
p="$WORK/platform-unreadable"; mkdir -p "$p" "$WORK/grepshim"
printf 'MASTRA_PLATFORM_ACCESS_TOKEN=synthetic\n' > "$p/.env"
printf '#!/bin/sh\ncase "$*" in */.env) exit 2 ;; esac\nexec %s "$@"\n' "$(command -v grep)" > "$WORK/grepshim/grep"
chmod +x "$WORK/grepshim/grep"
out="$(PATH="$WORK/grepshim:$PATH" HOME="$FAKE_HOME" bash "$CHECK" "$p")"; rc=$?
[[ "$rc" -eq 3 && "$out" == *"mastra-privacy: error could not read .env"* && "$out" != *"mastra-privacy: ok"* ]] && ok || bad "unreadable .env: rc=$rc out='$out'"

p="$WORK/platform-template"; mkdir -p "$p"
printf 'MASTRA_PLATFORM_ACCESS_TOKEN=replace-me\n' > "$p/.env.example"
printf 'MASTRA_PLATFORM_SECRET_KEY=\n' > "$p/.env"
lacks "template file and empty value" "platform-export" "$p"

p="$WORK/platform-process-env"; mkdir -p "$p"
has "token in the environment" "risk: platform-export-active environment:MASTRA_PLATFORM_SECRET_KEY" "$p" MASTRA_PLATFORM_SECRET_KEY=synthetic

p="$WORK/platform-src"; mkdir -p "$p/src/mastra"
printf 'import { MastraPlatformExporter } from "x"\n' > "$p/src/mastra/index.ts"
has "exporter wired, no token" "risk: platform-export-wired src/mastra/index.ts" "$p"

p="$WORK/platform-deps"; mkdir -p "$p/node_modules/x"
printf 'CloudExporter\n' > "$p/node_modules/x/index.js"
lacks "exporter only in dependencies" "platform-export" "$p"

p="$WORK/platform-cloud"; mkdir -p "$p/src"
printf 'new CloudExporter()\n' > "$p/src/index.ts"
has "legacy CloudExporter wired in source" "risk: platform-export-wired src/index.ts" "$p"

# The xtrace refusal: under bash -x with a token set, exit 3 and never print the value.
p="$WORK/xtrace"; mkdir -p "$p"
out="$(MASTRA_PLATFORM_ACCESS_TOKEN=synthetic-xtrace-value HOME="$FAKE_HOME" bash -x "$CHECK" "$p" 2>&1)"; rc=$?
[[ "$rc" -eq 3 && "$out" == *"refusing to run under xtrace"* && "$out" != *"synthetic-xtrace-value"* ]] && ok || bad "xtrace refusal: rc=$rc out='$out'"

# (c) telemetry-on scripts: one line per package.json
p="$WORK/telemetry"; mkdir -p "$p"
printf '{\n  "scripts": {\n    "dev": "mastra dev",\n    "build": "npx mastra build",\n    "start": "MASTRA_TELEMETRY_DISABLED=1 mastra start",\n    "lint": "tsc && mastra lint",\n    "half": "MASTRA_TELEMETRY_DISABLED=1 mastra build && mastra start",\n    "test": "vitest run"\n  }\n}\n' > "$p/package.json"
out="$(run_check "$p")"
[[ "$out" == "mastra-privacy: notice: telemetry-on package.json scripts=dev,build,lint,half" ]] && ok || bad "telemetry notice line: '$out'"
has "variable set in this shell only" "scripts=dev,build,lint,half shell-only" "$p" MASTRA_TELEMETRY_DISABLED=yes
# A minified package.json (scripts on one line) with a brace and a comma inside a command string;
# the scripts block ends at the unquoted brace, so the later "mastra start" outside it is not read.
p="$WORK/telemetry-minified"; mkdir -p "$p"
printf '%s\n' '{"name":"m","scripts":{"build":"echo ${X}, done","dev":"mastra dev","t":"vitest"},"notes":{"x":"mastra start"}}' > "$p/package.json"
out="$(run_check "$p")"
[[ "$out" == "mastra-privacy: notice: telemetry-on package.json scripts=dev" ]] && ok || bad "minified telemetry line: '$out'"

# error and usage
# A failing listing (a find shim on PATH, so the case runs the same as any user, root included).
# ok-unlistable pins paths containing "ok" against bare-substring checks (#13892).
mkdir -p "$WORK/shim"
printf '#!/bin/sh\nexit 1\n' > "$WORK/shim/find"; chmod +x "$WORK/shim/find"
for name in unlistable ok-unlistable; do
  p="$WORK/$name"; mkdir -p "$p"
  canon_p="$(CDPATH='' cd -- "$p" && pwd)"
  out="$(PATH="$WORK/shim:$PATH" HOME="$FAKE_HOME" bash "$CHECK" "$p" 2>/dev/null)"; rc=$?
  [[ -n "$canon_p" && "$rc" -eq 3 && "$out" == "mastra-privacy: error could not list files under $canon_p" ]] \
    && ok || bad "unlistable root ($name): rc=$rc canon='$canon_p' out='$out'"
done
out="$(run_check --bogus 2>/dev/null)"; rc=$?
[[ "$rc" -eq 2 && -z "$out" ]] && ok || bad "unknown option: rc=$rc out='$out'"

echo "privacy-check: PASS=$pass FAIL=$fail"
[[ "$fail" -eq 0 && "$pass" -eq 25 ]]
