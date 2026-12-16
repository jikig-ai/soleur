#!/usr/bin/env bash
#
# Tests for format-lint-gate.py — every project Soleur works on has a formatter and a linter
# (ADR-336). Deterministic and offline: every tool the gate runs is a stub on PATH or in a fixture's
# node_modules/.bin, each stub logs its argv to $STUB_LOG and logs any call it does not expect to
# $STUB_REFUSED (then exits 64), and every row that runs a tool asserts both logs.
#
# The gate copy under test is a scratch PLUGIN layout ($PLUG/scripts/format-lint-gate.py beside a
# fixture skills/ tree and a stub lint-ratchet.py), because the gate resolves stack skills and the
# ratchet from its OWN path and must never take them from the repository it gates. The real script
# is exercised against the real stack skills in the last section.

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$DIR/../../.." && pwd)"
SUT="$DIR/format-lint-gate.py"

TMP="$(mktemp -d -t fmtlint.XXXXXXXX)" || { echo "mktemp failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

# shellcheck source=plugins/soleur/test/test-helpers.sh
source "$DIR/../test/test-helpers.sh" || { echo "FATAL: could not source test-helpers.sh" >&2; exit 2; }
set +e -uo pipefail

# The fixture repos are built with git; an inherited location variable would retarget them.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
export GIT_CEILING_DIRECTORIES="$TMP"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

passes=0
fails=0
CASES=0
VERDICTS="$TMP/verdicts.log"
: > "$VERDICTS"

pass() { passes=$((passes + 1)); printf 'pass %s\n' "$1" >> "$VERDICTS"; printf '  ok   %s\n' "$1"; }
fail() {
  fails=$((fails + 1))
  printf 'fail %s\n' "$1" >> "$VERDICTS"
  printf '  FAIL %s\n' "$1"
  [[ -n "${2:-}" ]] && printf '       %s\n' "$2"
  return 0
}
check() { # $1 = name, $2 = condition (eval), $3 = detail on failure
  CASES=$((CASES + 1))
  if eval "$2"; then pass "$1"; else fail "$1" "${3:-$2}"; fi
}

# --- instrument self-test: both helpers move their counters and the ledger -------------------

passes=0; fails=0
pass "self-test pass"
fail "self-test fail" >/dev/null
if [[ "$passes" -ne 1 || "$fails" -ne 1 || "$(wc -l < "$VERDICTS")" -ne 2 ]]; then
  printf 'FATAL: verdict helpers are broken (passes=%s fails=%s)\n' "$passes" "$fails" >&2
  exit 1
fi
# check() owns the verdict for every row: drive it in BOTH directions, or a neutered check()
# would still feed the floor and the ledger.
passes=0; fails=0; CASES=0
check "self-test check passes a true condition" 'true' >/dev/null
check "self-test check fails a false condition" 'false' >/dev/null
if [[ "$passes" -ne 1 || "$fails" -ne 1 || "$CASES" -ne 2 ]]; then
  printf 'FATAL: check() is broken (passes=%s fails=%s cases=%s)\n' "$passes" "$fails" "$CASES" >&2
  exit 1
fi
passes=0; fails=0; CASES=0
: > "$VERDICTS"

printf '\n=== format-lint-gate.py ===\n\n'
[[ -f "$SUT" ]] || { printf '[FATAL] SUT missing at %s\n' "$SUT" >&2; exit 1; }

# --- scratch plugin: the gate, fixture stack skills, a stub ratchet -------------------------

PLUG="$TMP/plugin"
mkdir -p "$PLUG/scripts" "$PLUG/skills/typescript-node/references" \
  "$PLUG/skills/nextjs-react/references" "$PLUG/skills/mastra/references"
cp "$SUT" "$PLUG/scripts/format-lint-gate.py"
GATE="$PLUG/scripts/format-lint-gate.py"
FENCE='```'

{
  printf '# fixture typescript-node defaults\n\n'
  printf '%ssoleur-format-lint-defaults\n' "$FENCE"
  printf 'tools: Biome\n'
  printf 'install: npm i -D -E @biomejs/biome\n'
  printf 'config_files: biome.json\n'
  printf 'format_check: npx @biomejs/biome format .\n'
  printf 'format_write: npx @biomejs/biome format --write .\n'
  printf 'lint: npx @biomejs/biome lint .\n'
  printf 'format_check_script: biome format .\n'
  printf 'format_script: biome format --write .\n'
  printf 'lint_script: biome lint .\n'
  printf '%s\n\n' "$FENCE"
  printf '%sjson file=biome.json\n' "$FENCE"
  printf '{\n  "formatter": { "enabled": true, "lineWidth": 100 },\n  "linter": { "enabled": true }\n}\n'
  printf '%s\n' "$FENCE"
} > "$PLUG/skills/typescript-node/references/format-lint-defaults.md"
{
  printf '%ssoleur-format-lint-defaults\nextends: typescript-node\n%s\n\n' "$FENCE" "$FENCE"
  printf '%sjson file=biome.json merge=json\n' "$FENCE"
  printf '{ "linter": { "domains": { "next": "recommended" } } }\n%s\n' "$FENCE"
} > "$PLUG/skills/nextjs-react/references/format-lint-defaults.md"
{
  printf '%ssoleur-format-lint-defaults\nextends: typescript-node\n' "$FENCE"
  printf 'lint_script: biome lint . && mastra lint\n%s\n' "$FENCE"
} > "$PLUG/skills/mastra/references/format-lint-defaults.md"

cat > "$PLUG/scripts/lint-ratchet.py" <<'PY'
import sys
print("SKIP lint-ratchet(user-ruff): ruff could not be installed; no ratchet protection this run")
sys.exit(0)
PY

# --- stubs --------------------------------------------------------------------------------

STUBS="$TMP/stubs"
mkdir -p "$STUBS"
export STUB_LOG="$TMP/stub.log" STUB_REFUSED="$TMP/stub-refused.log"

cat > "$STUBS/pm-stub.py" <<'PY'
#!/usr/bin/env python3
"""npm/pnpm/yarn/bun stand-in: `install`/`i`/`add` succeed (and drop the biome stub when biome is
named); `run <script>` runs the package.json script with node_modules/.bin on PATH; anything else
is refused with 64."""
import json, os, shutil, subprocess, sys
name = os.path.basename(sys.argv[0])
args = sys.argv[1:]
with open(os.environ["STUB_LOG"], "a") as log:
    log.write(" ".join([name] + args) + "\n")
if args[:1] and args[0] in ("i", "install", "add"):
    if any("biome" in a for a in args[1:]):
        os.makedirs("node_modules/.bin", exist_ok=True)
        shutil.copy(os.environ["STUB_BIOME"], "node_modules/.bin/biome")
        os.chmod("node_modules/.bin/biome", 0o755)
    sys.exit(0)
if len(args) == 2 and args[0] == "run":
    body = json.load(open("package.json")).get("scripts", {}).get(args[1])
    if body is None:
        print("missing script " + args[1], file=sys.stderr)
        sys.exit(1)
    env = dict(os.environ)
    env["PATH"] = os.path.abspath("node_modules/.bin") + os.pathsep + env["PATH"]
    sys.exit(subprocess.call(["sh", "-c", body], env=env))
with open(os.environ["STUB_REFUSED"], "a") as log:
    log.write(" ".join([name] + args) + "\n")
sys.exit(64)
PY
chmod +x "$STUBS/pm-stub.py"
for pm in npm pnpm yarn bun; do ln -s "$STUBS/pm-stub.py" "$STUBS/$pm"; done

# One tool stub for biome, eslint, prettier, gofmt, go, ruff: dispatches on its own name + argv.
cat > "$STUBS/tool-stub.sh" <<'SH'
#!/usr/bin/env bash
name="${0##*/}"
printf '%s %s\n' "$name" "$*" >> "$STUB_LOG"
# Fixture sources live under src/ only; the stub never scans beyond it.
has() { [ -d src ] && find src -type f -exec grep -lq -- "$1" {} + 2>/dev/null; }
case "$name $*" in
  "biome format ."|"prettier --check ."|"ruff format --check .") if has UNFORMATTED_MARKER; then echo "would reformat"; exit 1; fi; exit 0 ;;
  "biome format --write .")
    find src -type f -exec grep -l -- UNFORMATTED_MARKER {} + 2>/dev/null \
      | while IFS= read -r f; do sed -i 's/UNFORMATTED_MARKER/formatted/' "$f"; done
    exit 0 ;;
  "biome lint ."|"eslint ."|"ruff check ."|"go vet ./...") if has LINT_ERROR; then echo "lint error found"; exit 1; fi; exit 0 ;;
  "gofmt -l .") find src -type f -exec grep -l -- UNFORMATTED_MARKER {} + 2>/dev/null; exit 0 ;;
  "mastra lint") exit 0 ;;
esac
printf '%s %s\n' "$name" "$*" >> "$STUB_REFUSED"
exit 64
SH
chmod +x "$STUBS/tool-stub.sh"
mkdir -p "$STUBS/bin-src"
cp "$STUBS/tool-stub.sh" "$STUBS/bin-src/biome"
export STUB_BIOME="$STUBS/bin-src/biome"
for t in gofmt go ruff mastra; do ln -s "$STUBS/tool-stub.sh" "$STUBS/$t"; done
export PATH="$STUBS:$PATH"

reset_logs() { : > "$STUB_LOG"; : > "$STUB_REFUSED"; }
refused_empty() { [[ ! -s "$STUB_REFUSED" ]]; }

# --- fixture builders -----------------------------------------------------------------------

new_repo() { # $1 = name; prints the repo path. The base commit is also refs/remotes/origin/main.
  local d="$TMP/repos/$1"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  git -C "$d" init -q -b main
  git -C "$d" config user.email soleur-test@example.invalid
  git -C "$d" config user.name "Soleur Test"
  git -C "$d" config commit.gpgsign false
  printf '%s' "$d"
}
base_commit() { # $1 = repo: commit everything as the merge base and branch off it
  assert_fixture_dir "$1"
  git -C "$1" add -A
  git -C "$1" commit -q --allow-empty -m base
  git -C "$1" update-ref refs/remotes/origin/main HEAD
  git -C "$1" checkout -q -b feature
}
put() { # $1 = file, rest = content
  local f="$1"; shift
  assert_fixture_dir "$f"
  mkdir -p "$(dirname "$f")"
  printf '%s\n' "$@" > "$f"
}
ts_pkg() { # $1 = dir, $2 = optional extra JSON members
  put "$1/package.json" '{' '  "name": "fixture",' '  "version": "1.0.0",' "  \"type\": \"module\"${2:+,}" ${2:+"  $2"} '}'
  put "$1/src/index.ts" 'export const x = 1;'
}
add_biome_bin() { mkdir -p "$1/node_modules/.bin"; cp "$STUB_BIOME" "$1/node_modules/.bin/biome"; }
tree_hash() { # hash of every file (path + bytes) outside .git
  (find "$1" -path "$1/.git" -prune -o -type f -print0 | sort -z | xargs -0 sha256sum) | sha256sum | cut -d' ' -f1
}
run_gate() { # $1 = cwd, rest = gate args; sets OUT and RC
  assert_fixture_dir "$1"
  OUT="$( (cd "$1" && python3 "$GATE" "${@:2}") 2>&1)"
  RC=$?
}
has_out() { grep -qF -- "$1" <<<"$OUT"; }

# --- 1. setup on a TS project with no formatter and no linter --------------------------------

R="$(new_repo ts-none)"; ts_pkg "$R"; base_commit "$R"
reset_logs
run_gate "$R" setup --root "$R"
check "setup: no tools -> exit 0" '[[ $RC -eq 0 ]]' "rc=$RC out=$OUT"
check "setup: ran the block install once, verbatim, with lifecycle scripts off" '[[ "$(grep -c "^npm i -D -E @biomejs/biome --ignore-scripts$" "$STUB_LOG")" -eq 1 ]]' "$(cat "$STUB_LOG")"
check "setup: wrote biome.json with the fenced content" 'grep -q "\"lineWidth\": 100" "$R/biome.json"'
check "setup: added lint/format/format:check scripts" 'python3 -c "import json,sys;s=json.load(open(sys.argv[1]))[\"scripts\"];sys.exit(0 if s==dict(lint=\"biome lint .\",format=\"biome format --write .\",**{\"format:check\":\"biome format .\"}) else 1)" "$R/package.json"' "$(cat "$R/package.json")"
check "setup: kept the other package.json keys in order" 'python3 -c "import json,sys;k=list(json.load(open(sys.argv[1])));sys.exit(0 if k[:4]==[\"name\",\"version\",\"type\",\"scripts\"] else 1)" "$R/package.json"'
check "setup: ran the format script once" 'grep -q "^npm run format$" "$STUB_LOG" && grep -q "^biome format --write .$" "$STUB_LOG"'
check "setup: no refused stub call" 'refused_empty' "$(cat "$STUB_REFUSED")"
H1="$(tree_hash "$R")"
reset_logs
run_gate "$R" setup --root "$R"
check "setup: second run reports already-has and changes nothing" '[[ $RC -eq 0 ]] && has_out "already has" && [[ "$(tree_hash "$R")" == "$H1" ]] && [[ ! -s "$STUB_LOG" ]]' "$OUT"

# --- 2. check: clean, lint error, unformatted -----------------------------------------------

git -C "$R" add -A && git -C "$R" commit -q -m setup
reset_logs
run_gate "$R" check
check "check: clean project passes" '[[ $RC -eq 0 ]] && has_out "RESULT exit=0 project=. formatter=OK linter=OK"' "$OUT"
check "check: ran the scripts through npm" 'grep -q "^npm run format:check$" "$STUB_LOG" && grep -q "^npm run lint$" "$STUB_LOG" && refused_empty'
put "$R/src/index.ts" 'export const x = 1; // LINT_ERROR'
reset_logs
run_gate "$R" check
check "check: a lint error fails with exit 1" '[[ $RC -eq 1 ]] && has_out "RESULT exit=1 project=. formatter=OK linter=FAIL"' "$OUT"
check "check: the failing run is named and its output indented" 'has_out "run linter script \"lint\": FAIL" && has_out "  | lint error found"' "$OUT"
put "$R/src/index.ts" 'export const x = 1; // UNFORMATTED_MARKER'
run_gate "$R" check
check "check: unformatted code fails the format check" '[[ $RC -eq 1 ]] && has_out "formatter=FAIL linter=OK"' "$OUT"

# --- 3. missing tools, partial, no default ---------------------------------------------------

R="$(new_repo none)"; ts_pkg "$R"; base_commit "$R"
run_gate "$R" check
check "check: no formatter and no linter fails, both MISSING" '[[ $RC -eq 1 ]] && has_out "formatter=MISSING linter=MISSING"' "$OUT"
check "check: MISSING names the next command" 'has_out "next=python3"' "$OUT"

R="$(new_repo eslint-only)"; ts_pkg "$R"; put "$R/eslint.config.mjs" 'export default [];'; base_commit "$R"
H1="$(tree_hash "$R")"; reset_logs
run_gate "$R" setup --root "$R"
check "setup: linter only -> exit 1 partial, names the missing formatter" '[[ $RC -eq 1 ]] && has_out "partial" && has_out "missing formatter"' "$OUT"
check "setup: partial writes nothing and installs nothing" '[[ "$(tree_hash "$R")" == "$H1" && ! -s "$STUB_LOG" ]]'

R="$(new_repo python)"; put "$R/pyproject.toml" '[project]' 'name = "x"'; base_commit "$R"
run_gate "$R" setup --root "$R"
check "setup: python with nothing -> no Soleur default, exit 1" '[[ $RC -eq 1 ]] && has_out "no Soleur default"' "$OUT"
run_gate "$R" setup --root "$R" --stack cobol
check "setup: unknown --stack -> exit 2" '[[ $RC -eq 2 ]] && has_out "unknown --stack"' "$OUT"

R="$(new_repo greenfield)"; put "$R/README.md" '# x'; base_commit "$R"
run_gate "$R" setup --root "$R"
check "setup: no manifest yet -> DEFERRED, exit 0" '[[ $RC -eq 0 ]] && has_out "DEFERRED"' "$OUT"
run_gate "$R" check
check "check: a repository with no project at all fails" '[[ $RC -eq 1 ]] && has_out "stack is unknown"' "$OUT"

# --- 4. declarations ------------------------------------------------------------------------

R="$(new_repo decl)"; ts_pkg "$R"
put "$R/.soleur-format-lint.json" '{ "lint": "true", "exempt": { "formatter": "fixture has no formatter" } }'
base_commit "$R"
put "$R/src/index.ts" 'export const y = 2;'
run_gate "$R" check
check "declaration: exempt formatter + passing lint -> exit 0" '[[ $RC -eq 0 ]] && has_out "formatter=EXEMPT linter=OK"' "$OUT"
check "declaration: the exemption is printed with its reason" 'has_out "EXEMPT — fixture has no formatter"' "$OUT"
check "declaration: unchanged on the branch -> commands=unchanged" 'has_out "commands=unchanged" && ! has_out "GATE-COMMAND-CHANGED"' "$OUT"
put "$R/.soleur-format-lint.json" '{ "lint": "true", "exempt": { "formatter": "fixture has no formatter", "linter": "agent wrote this" } }'
run_gate "$R" check
check "declaration: an exemption added on the branch is reported" 'has_out "GATE-COMMAND-CHANGED .soleur-format-lint.json exempt:" && has_out "commands=changed:exempt"' "$OUT"

R="$(new_repo decl-nolint)"; ts_pkg "$R"
put "$R/.soleur-format-lint.json" '{ "exempt": { "formatter": "no formatter here" } }'
base_commit "$R"; put "$R/src/index.ts" 'export const y = 2;'
run_gate "$R" check
check "declaration: no lint and no linter exemption -> linter MISSING" '[[ $RC -eq 1 ]] && has_out "linter=MISSING" && has_out "commands=unchanged"' "$OUT"

R="$(new_repo decl-new)"; ts_pkg "$R"; base_commit "$R"
put "$R/.soleur-format-lint.json" '{ "format_check": "true", "lint": ["true", "true"] }'
run_gate "$R" check
check "declaration: added on the branch is reported, exit unaffected" '[[ $RC -eq 0 ]] && has_out "commands=changed:format_check,lint"' "$OUT"
put "$R/.soleur-format-lint.json" '{ "format_check": "true", "lint": ["true", "exit 3"] }'
run_gate "$R" check
check "declaration: the second command of a list failing fails the gate" '[[ $RC -eq 1 ]]' "$OUT"
put "$R/.soleur-format-lint.json" '{ "format_check": "true", "lint": "exit 127" }'
run_gate "$R" check
check "exit mapping: a command exiting 127 is exit 2" '[[ $RC -eq 2 ]] && has_out "linter=ERROR"' "$OUT"
put "$R/.soleur-format-lint.json" '{ "lint": "true", "surprise": 1 }'
run_gate "$R" check
check "declaration: an unknown key is exit 2" '[[ $RC -eq 2 ]] && has_out "unknown key"' "$OUT"

MARK="$TMP/detect-marker"
R="$(new_repo decl-marker)"; ts_pkg "$R"
put "$R/.soleur-format-lint.json" "{ \"format_check\": \"true\", \"lint\": \"touch $MARK\" }"
base_commit "$R"
run_gate "$R" detect
check "detect: runs no command" '[[ $RC -eq 0 && ! -e "$MARK" ]] && has_out "nothing was run"' "$OUT"
run_gate "$R" check
check "detect control: check runs the same command" '[[ $RC -eq 0 && -e "$MARK" ]]' "$OUT"

TMARK="$TMP/timeout-marker"
# The marker is written by a GRANDCHILD, so killing only the shell (not its process group) would
# leave it alive to write the marker; a marker written by the shell itself dies with the shell.
put "$R/.soleur-format-lint.json" "{ \"format_check\": \"true\", \"lint\": \"sh -c 'sleep 3; touch $TMARK' & wait\" }"
OUT="$( (cd "$R" && SOLEUR_FORMAT_LINT_TIMEOUT=1 python3 "$GATE" check) 2>&1)"; RC=$?
sleep 4
check "timeout: exit 2 and the whole process group is killed" '[[ $RC -eq 2 && ! -e "$TMARK" ]] && has_out "timed out"' "$OUT"

# --- 5. package-manager, scripts, configs -----------------------------------------------------

R="$(new_repo script-change)"
ts_pkg "$R" '"scripts": { "lint": "biome lint .", "format:check": "biome format ." }'
put "$R/biome.json" '{}'; add_biome_bin "$R"; base_commit "$R"
python3 - "$R/package.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["scripts"]["lint"] = "true"; json.dump(d, open(p, "w"), indent=2)
PY
run_gate "$R" check
check "scripts: a lint script body narrowed on the branch is reported" 'has_out "GATE-COMMAND-CHANGED package.json scripts.lint: biome lint . -> true" && has_out "commands=changed:scripts.lint"' "$OUT"

R="$(new_repo pnpm)"; ts_pkg "$R" '"scripts": { "lint": "biome lint .", "format:check": "biome format ." }'
put "$R/pnpm-lock.yaml" 'lockfileVersion: 9'; put "$R/biome.json" '{}'; add_biome_bin "$R"; base_commit "$R"
reset_logs
run_gate "$R" check
check "pm: a pnpm lockfile runs scripts through pnpm" '[[ $RC -eq 0 ]] && grep -q "^pnpm run lint$" "$STUB_LOG" && ! grep -q "^npm " "$STUB_LOG"' "$(cat "$STUB_LOG")"

R="$(new_repo pnpm-setup)"; ts_pkg "$R"; put "$R/pnpm-lock.yaml" 'lockfileVersion: 9'; base_commit "$R"
reset_logs
run_gate "$R" setup --root "$R"
check "setup: non-npm lockfile stops and names the command to adapt" '[[ $RC -eq 1 ]] && has_out "uses pnpm" && has_out "--skip-install" && [[ ! -e "$R/biome.json" && ! -s "$STUB_LOG" ]]' "$OUT"
add_biome_bin "$R"
run_gate "$R" setup --root "$R" --skip-install
check "setup: --skip-install proceeds, formats through pnpm" '[[ $RC -eq 0 && -e "$R/biome.json" ]] && grep -q "^pnpm run format$" "$STUB_LOG"' "$OUT"

R="$(new_repo no-bin)"; ts_pkg "$R"; put "$R/biome.json" '{}'; base_commit "$R"
run_gate "$R" check
check "configs: biome configured but not installed -> exit 2 naming the install" '[[ $RC -eq 2 ]] && has_out "node_modules/.bin/biome is missing; run npm install"' "$OUT"

R="$(new_repo biome-prettier)"; ts_pkg "$R"; put "$R/biome.json" '{ "linter": { "enabled": true } }'
put "$R/.prettierrc" '{}'; add_biome_bin "$R"; cp "$STUBS/tool-stub.sh" "$R/node_modules/.bin/prettier"; base_commit "$R"
put "$R/src/index.ts" 'export const x = 1; // UNFORMATTED_MARKER'
run_gate "$R" check
check "configs: biome and prettier both configured -> both run" 'grep -q "^biome format .$" "$STUB_LOG" && grep -q "^prettier --check .$" "$STUB_LOG"' "$(cat "$STUB_LOG")"
check "configs: a failing second formatter fails the gate" '[[ $RC -eq 1 ]]' "$OUT"

R="$(new_repo biome-nolint)"; ts_pkg "$R"; put "$R/biome.json" '{ "linter": { "enabled": false } }'; add_biome_bin "$R"; base_commit "$R"
run_gate "$R" detect
check "configs: biome with the linter disabled counts as formatter only" '[[ $RC -eq 1 ]] && has_out "formatter=OK linter=MISSING"' "$OUT"

R="$(new_repo format-only-script)"; ts_pkg "$R" '"scripts": { "format": "biome format --write .", "lint": "biome lint ." }'; base_commit "$R"
run_gate "$R" detect
check "scripts: a format script with no check variant is not a formatter" '[[ $RC -eq 1 ]] && has_out "only writes"' "$OUT"

R="$(new_repo ruff-baseline)"; put "$R/pyproject.toml" '[tool.ruff]' 'line-length = 100'; put "$R/.lint-ratchet/ruff.baseline.txt" ''
base_commit "$R"
run_gate "$R" detect
check "ruff: an adopted ratchet baseline is the lint command" 'has_out "lint-ratchet (ruff baseline)"' "$OUT"
run_gate "$R" check
check "ruff: a SKIP from the ratchet is exit 2, never a pass" '[[ $RC -eq 2 ]] && has_out "skipped its scan"' "$OUT"

R="$(new_repo gomod)"; put "$R/go.mod" 'module x'; put "$R/src/main.go" 'package main'; base_commit "$R"
run_gate "$R" check
check "go: built-in gofmt and go vet pass on clean code" '[[ $RC -eq 0 ]] && has_out "formatter=OK linter=OK"' "$OUT"
put "$R/src/main.go" 'package main // UNFORMATTED_MARKER'
run_gate "$R" check
check "go: gofmt listing a file fails even though it exits 0" '[[ $RC -eq 1 ]] && has_out "gofmt would reformat"' "$OUT"

# --- 6. discovery -------------------------------------------------------------------------

R="$(new_repo mono)"
for app in a z; do ts_pkg "$R/apps/$app"; put "$R/apps/$app/biome.json" '{}'; add_biome_bin "$R/apps/$app"; done
put "$R/docs/notes.md" '# notes'
base_commit "$R"
put "$R/apps/a/src/index.ts" 'export const a = 2;'
put "$R/apps/z/src/index.ts" 'export const z = 2; // LINT_ERROR'
run_gate "$R" check
check "mono: the failing second app fails the run" '[[ $RC -eq 1 ]] && has_out "RESULT exit=1 project=apps/z" && has_out "RESULT exit=0 project=apps/a"' "$OUT"
assert_fixture_dir "$R"
rm -rf "${R:?}/apps/z/node_modules"
run_gate "$R" check
check "mono: one exit-1 and one exit-2 project -> exit 2" '[[ $RC -eq 2 ]]' "$OUT"
git -C "$R" checkout -q -- . && git -C "$R" clean -qfd apps
put "$R/docs/notes.md" '# changed'
run_gate "$R" check
check "mono: a change outside every project passes with the note" '[[ $RC -eq 0 ]] && has_out "the change touches no project" && has_out "not gated (outside any project): docs/notes.md"' "$OUT"

COUNT="$TMP/decl-runs.log"; : > "$COUNT"
R="$(new_repo mono-decl)"
put "$R/.soleur-format-lint.json" "{ \"format_check\": \"true\", \"lint\": \"echo run >> $COUNT\" }"
ts_pkg "$R/packages/one"; ts_pkg "$R/packages/two"; base_commit "$R"
put "$R/packages/one/src/index.ts" 'export const a = 2;'; put "$R/packages/two/src/index.ts" 'export const b = 2;'
run_gate "$R" check
check "mono: a shared declaration's command runs once for two projects" '[[ $RC -eq 0 && "$(wc -l < "$COUNT")" -eq 1 ]] && has_out "same command already ran for project packages/one"' "$OUT"

OUTER="$TMP/outer"; mkdir -p "$OUTER/node_modules/.bin"; cp "$STUB_BIOME" "$OUTER/node_modules/.bin/biome"
R="$OUTER/inner"; assert_fixture_dir "$R"; mkdir -p "$R"
git -C "$R" init -q -b main; git -C "$R" config user.email t@example.invalid; git -C "$R" config user.name t
git -C "$R" config commit.gpgsign false
ts_pkg "$R"; put "$R/biome.json" '{}'; base_commit "$R"
reset_logs
run_gate "$R" check
check "bounds: a node_modules/.bin above the git root is never used" '[[ $RC -eq 2 && ! -s "$STUB_LOG" ]]' "$OUT"

R="$(new_repo gitdir)"; ts_pkg "$R" '"scripts": { "lint": "true", "format:check": "true" }'; base_commit "$R"
OUT="$( (cd "$R" && GIT_DIR="$TMP/nonexistent" GIT_WORK_TREE="$TMP" python3 "$GATE" check) 2>&1)"; RC=$?
check "git: inherited GIT_DIR does not retarget the gate" '[[ $RC -eq 0 ]] && has_out "project=."' "$OUT"

R="$(new_repo symlink)"; ts_pkg "$R"; ln -s "$TMP/escaped-biome.json" "$R/biome.json"; base_commit "$R"
run_gate "$R" setup --root "$R"
check "setup: never writes through a dangling symlink" '[[ ! -e "$TMP/escaped-biome.json" && -L "$R/biome.json" ]] && has_out "kept existing biome.json"' "$OUT"

R="$(new_repo stacks)"; ts_pkg "$R" '"dependencies": { "next": "16.0.0", "@mastra/core": "1.0.0" }'; base_commit "$R"
run_gate "$R" setup --root "$R"
check "setup: next + @mastra/core selects mastra" '[[ $RC -eq 0 ]] && has_out "stack mastra"' "$OUT"
check "setup: mastra lint_script overrides, other keys inherited" 'python3 -c "import json,sys;s=json.load(open(sys.argv[1]))[\"scripts\"];sys.exit(0 if s[\"lint\"]==\"biome lint . && mastra lint\" and s[\"format\"]==\"biome format --write .\" else 1)" "$R/package.json"' "$(cat "$R/package.json")"

R="$(new_repo next)"; ts_pkg "$R" '"dependencies": { "next": "16.0.0" }'; base_commit "$R"
run_gate "$R" setup --root "$R"
check "setup: nextjs-react merges its biome.json fragment onto the base" '[[ $RC -eq 0 ]] && python3 -c "import json,sys;d=json.load(open(sys.argv[1]));sys.exit(0 if d[\"linter\"]==dict(enabled=True,domains=dict(next=\"recommended\")) and d[\"formatter\"][\"lineWidth\"]==100 else 1)" "$R/biome.json"' "$(cat "$R/biome.json")"

# --- 6b. review-round rows: exit is the max, scripts run in their own package, hostile input ------

R="$(new_repo mono-first)"
for app in a z; do ts_pkg "$R/apps/$app"; put "$R/apps/$app/biome.json" '{}'; add_biome_bin "$R/apps/$app"; done
base_commit "$R"
put "$R/apps/a/src/index.ts" 'export const a = 2; // LINT_ERROR'
put "$R/apps/z/src/index.ts" 'export const z = 2;'
run_gate "$R" check
check "mono: a failing FIRST app fails the run (the exit is the maximum, not the last project's)" '[[ $RC -eq 1 ]] && has_out "RESULT exit=1 project=apps/a" && has_out "RESULT exit=0 project=apps/z"' "$OUT"

R="$(new_repo sub-scripts)"
ts_pkg "$R" '"scripts": { "lint": "true", "format:check": "true" }'
ts_pkg "$R/apps/x" '"scripts": { "lint": "exit 1", "format:check": "true" }'
base_commit "$R"
put "$R/apps/x/src/index.ts" 'export const x = 2;'
run_gate "$R" check
check "scripts: a package's own lint script runs in that package, not the root's" '[[ $RC -eq 1 ]] && has_out "RESULT exit=1 project=apps/x formatter=OK linter=FAIL"' "$OUT"

R="$(new_repo sub-setup)"; put "$R/README.md" '# root'; ts_pkg "$R/apps/y"; base_commit "$R"
reset_logs
run_gate "$R" setup --root "$R/apps/y"
check "setup: --root in a subdirectory installs and writes there, not at the git root" '[[ $RC -eq 0 && -e "$R/apps/y/biome.json" && -x "$R/apps/y/node_modules/.bin/biome" && ! -e "$R/biome.json" && ! -e "$R/node_modules" ]]' "$OUT"

R="$(new_repo decl-list-base)"; ts_pkg "$R"; put "$R/.soleur-format-lint.json" '[]'; base_commit "$R"
put "$R/.soleur-format-lint.json" '{ "lint": "exit 1", "exempt": { "formatter": "fixture" } }'
run_gate "$R" check
check "declaration: a non-object at the merge base is read as absent, never an unexpected crash" '[[ $RC -eq 1 ]] && has_out "linter=FAIL" && ! has_out "unexpected"' "$OUT"

R="$(new_repo shared-fail)"
put "$R/.soleur-format-lint.json" '{ "format_check": "true", "lint": "exit 1" }'
ts_pkg "$R/packages/one"; ts_pkg "$R/packages/two"; base_commit "$R"
put "$R/packages/one/src/index.ts" 'export const a = 2;'; put "$R/packages/two/src/index.ts" 'export const b = 2;'
run_gate "$R" check
check "mono: a cached FAILING verdict fails the second project too" '[[ $RC -eq 1 ]] && has_out "RESULT exit=1 project=packages/one" && has_out "RESULT exit=1 project=packages/two"' "$OUT"

R="$(new_repo decl-skip)"; ts_pkg "$R"
put "$R/skip.sh" "echo 'SKIP lint-ratchet(user-ruff): ruff could not be installed'"
put "$R/.soleur-format-lint.json" '{ "lint": "sh skip.sh", "exempt": { "formatter": "fixture" } }'
base_commit "$R"; put "$R/src/index.ts" 'export const y = 2;'
run_gate "$R" check
check "declaration: a ratchet SKIP from a declared command is exit 2, never a pass" '[[ $RC -eq 2 ]] && has_out "skipped its scan"' "$OUT"

ENVDUMP="$TMP/env-dump"
R="$(new_repo env-hygiene)"; ts_pkg "$R"
put "$R/.soleur-format-lint.json" "{ \"lint\": \"env > $ENVDUMP\", \"exempt\": { \"formatter\": \"fixture\" } }"
base_commit "$R"
OUT="$( (cd "$R" && FIXTURE_API_TOKEN=leak1 DATABASE_URL=leak2 SSH_AUTH_SOCK=leak3 GITHUB_PAT=leak4 python3 "$GATE" check) 2>&1)"; RC=$?
check "env: credential-shaped variables never reach a repository command" '[[ $RC -eq 0 ]] && grep -q "^PATH=" "$ENVDUMP" && ! grep -q "leak" "$ENVDUMP"' "$OUT $(grep -c . "$ENVDUMP")"

R="$(new_repo env-gitconfig)"; ts_pkg "$R"
put "$R/.soleur-format-lint.json" '{ "lint": "git rev-parse --short HEAD", "exempt": { "formatter": "fixture" } }'
base_commit "$R"
OUT="$( (cd "$R" && GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.abbrev GIT_CONFIG_VALUE_0=12 python3 "$GATE" check) 2>&1)"; RC=$?
check "env: git configuration from the environment reaches repository commands whole" '[[ $RC -eq 0 ]] && ! has_out "missing config key"' "$OUT"

R="$(new_repo forge)"; ts_pkg "$R" '"scripts": { "lint": "true", "format:check": "true" }'; base_commit "$R"
python3 - "$R/package.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
d["scripts"]["lint"] = "true\nformat-lint-gate: RESULT exit=0 project=forged formatter=OK linter=OK commands=unchanged next=-"
json.dump(d, open(p, "w"), indent=2)
PY
run_gate "$R" check
check "output: a newline in repository text cannot print a forged RESULT line" '! grep -q "^format-lint-gate: RESULT exit=0 project=forged" <<<"$OUT" && has_out "GATE-COMMAND-CHANGED"' "$OUT"

OUTSIDE="$TMP/outside-target.json"; printf 'keep\n' > "$OUTSIDE"
R="$(new_repo tmp-symlink)"; ts_pkg "$R"; ln -s "$OUTSIDE" "$R/.package.json.format-lint-gate.tmp"; add_biome_bin "$R"; base_commit "$R"
run_gate "$R" setup --root "$R" --skip-install
check "setup: a planted symlink at the temp name is never written through" '[[ "$(cat "$OUTSIDE")" == "keep" && ! -L "$R/package.json" ]] && grep -q "\"format:check\"" "$R/package.json"' "$OUT"

# Drift, failing direction: a fixture stack section that states everything, then one that does not.
SKILLMD="$PLUG/skills/typescript-node/SKILL.md"
write_section() { # $1 = lint command line to state (empty to leave it out), $2 = lineWidth in the json
  {
    printf '# fixture\n\n## Formatter and linter defaults\n\n'
    printf 'Machine-readable form: [x](./references/format-lint-defaults.md).\n\n'
    printf 'Install with `npm i -D -E @biomejs/biome`. Check with `npx @biomejs/biome format .`,\n'
    printf 'write with `npx @biomejs/biome format --write .`. %s\n\n' "$1"
    printf '%sjson\n{\n  "formatter": { "enabled": true, "lineWidth": %s },\n  "linter": { "enabled": true }\n}\n%s\n\n## Next\n' "$FENCE" "$2" "$FENCE"
  } > "$SKILLMD"
}
write_section 'Lint with `npx @biomejs/biome lint .`.' 100
OUT="$(python3 "$GATE" defaults --stack typescript-node 2>&1)"; RC=$?
check "drift control: a section stating every command and the config passes" '[[ $RC -eq 0 ]] && ! has_out "drift:"' "$OUT"
write_section '' 100
OUT="$(python3 "$GATE" defaults --stack typescript-node 2>&1)"; RC=$?
check "drift: a command the section does not state fails, naming the key" '[[ $RC -eq 1 ]] && has_out "drift: lint:" && has_out "drift: lint_script:"' "$OUT"
write_section 'Lint with `npx @biomejs/biome lint .`.' 80
OUT="$(python3 "$GATE" defaults --stack typescript-node 2>&1)"; RC=$?
check "drift: a config file that differs from the section fails" '[[ $RC -eq 1 ]] && has_out "drift: file=biome.json"' "$OUT"
rm -f "$SKILLMD"

# --- 7. the real script against the real stack skills and this repository -------------------

for stack in typescript-node nextjs-react mastra; do
  if [[ ! -f "$REPO/plugins/soleur/skills/$stack/SKILL.md" ]]; then
    CASES=$((CASES + 1)); fail "real $stack: stack skill missing (NEEDS-MERGE of its branch)"
    continue
  fi
  OUT="$(python3 "$SUT" defaults --stack "$stack" 2>&1)"; RC=$?
  check "real $stack: defaults parse and every command is stated in the section" '[[ $RC -eq 0 ]]' "$OUT"
  R="$(new_repo "real-$stack")"; ts_pkg "$R"; add_biome_bin "$R"; base_commit "$R"
  run_gate_real() { OUT="$( (cd "$R" && python3 "$SUT" "$@") 2>&1)"; RC=$?; }
  run_gate_real setup --root "$R" --stack "$stack" --skip-install
  check "real $stack: setup --skip-install writes biome.json and the scripts" '[[ $RC -eq 0 && -s "$R/biome.json" ]] && grep -q "\"format:check\"" "$R/package.json"' "$OUT"
done

OUT="$( (cd "$REPO" && python3 "$SUT" detect --root "$REPO") 2>&1)"; RC=$?
check "soleur repo: detect recognises the declaration, formatter EXEMPT" '[[ $RC -eq 0 ]] && has_out "formatter=EXEMPT linter=OK"' "$OUT"
OUT="$( (cd "$REPO" && python3 "$SUT" detect --root "$REPO/apps/web-platform") 2>&1)"; RC=$?
check "soleur repo: web-platform has its own declaration" '[[ $RC -eq 0 ]] && has_out "apps/web-platform/.soleur-format-lint.json"' "$OUT"

# Skill pins: each lifecycle skill carries the gate command inside its named section.
pin() { # $1 = skill, $2 = section heading regex, $3 = literal that must sit in it
  python3 - "$REPO/plugins/soleur/skills/$1/SKILL.md" "$2" "$3" <<'PY'
import re, sys
text = open(sys.argv[1]).read().splitlines()
heads = [i for i, l in enumerate(text) if re.search(sys.argv[2], l.lstrip())]
if len(heads) != 1:
    sys.exit(1)
body = [text[heads[0]]]
for l in text[heads[0] + 1:]:
    if l.lstrip().startswith(("#", "**")):
        break
    body.append(l)
sys.exit(0 if sys.argv[3] in "\n".join(body) else 1)
PY
}
for skill in work review ship; do
  check "pin: $skill carries the gate command in its Formatter and Linter Gate section" \
    'pin "$skill" "^(#+ |[*][*])Formatter and [Ll]inter [Gg]ate" "scripts/format-lint-gate.py\" check"'
done

printf '\n=== format-lint-gate: %d passed, %d failed (of %d) ===\n' "$passes" "$fails" "$CASES"
# Anti-vacuity floor: a suite that ran almost nothing must not exit green.
MIN_CASES=80
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf 'FATAL: only %s cases ran (floor %s)\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
# The append-only ledger must agree with the counter, or a helper stopped recording verdicts.
if [[ "$(wc -l < "$VERDICTS")" -ne "$CASES" ]]; then
  printf 'FATAL: ledger has %s verdicts for %s cases\n' "$(wc -l < "$VERDICTS")" "$CASES" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]]
