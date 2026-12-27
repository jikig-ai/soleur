#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329,SC2001,SC2015  # literals are single-quoted on purpose; mutation and row functions are dispatched indirectly; dump indents with sed; A && B || C is the assertion idiom
# Guard 3 (plan 2026-12-08-fix-ship-review-seven-retro-proposals, `## Guard Contract`): the closed-set token-sweep
# registry and its preflight.
#
# PROPERTY. Every row of scripts/token-sweep-registry.tsv names a suite that exists and still contains the row's
# anchor, the anchor matches the row's ERE, the ERE compiles, and the runner has one of the two validated forms;
# plugins/soleur/scripts/token-sweep-preflight.sh selects exactly the suites whose scoped ERE hits an added or
# removed line of the diff, and with no registry it selects nothing and exits 0.
#
# ONE SOURCE. The registry is the only list: the drift section iterates its data rows and the preflight's
# selection is one loop over the same rows. This file names no suite of its own.
#
# Sections:  bash token-sweep-registry.test.sh [all|preflight|drift]
# Mutation rows (the driver run only): the preflight rows 5-11 and 15-20 run THIS suite's preflight section against a
# mutant copy of the preflight (TSR_PREFLIGHT_OVERRIDE) and require the named row to FAIL; the registry rows 21-22 do
# the same against a mutant copy of the registry (TSR_REGISTRY_OVERRIDE); the drift rows 1-4, 12-14 run the drift
# checker over a sandbox copy of the registry and its suites. Every mutant must land (the replacement must change the
# text) before it is scored, and the unmutated control must be green first.
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
case "$REPO_ROOT" in /?*) : ;; *) echo "FATAL: REPO_ROOT is not absolute: '$REPO_ROOT'" >&2; exit 2 ;; esac
PREFLIGHT="${TSR_PREFLIGHT_OVERRIDE:-$REPO_ROOT/plugins/soleur/scripts/token-sweep-preflight.sh}"
REGISTRY="${TSR_REGISTRY_OVERRIDE:-$REPO_ROOT/scripts/token-sweep-registry.tsv}"
REG_REL="scripts/token-sweep-registry.tsv"
SECTION="${1:-all}"
case "$SECTION" in all|preflight|drift) : ;; *) echo "usage: $0 [all|preflight|drift]" >&2; exit 2 ;; esac

# Owning trap BEFORE the helper is sourced, so test-helpers.sh composes its sandbox cleanup over it (#8659).
cleanup() { rm -rf ${WORK:+"$WORK"}; }
trap cleanup EXIT
# shellcheck source=plugins/soleur/test/test-helpers.sh
source "$HERE/test-helpers.sh" || { echo "FATAL: could not source test-helpers.sh" >&2; exit 2; }
set +e -uo pipefail

PASSES=0; FAILS=0; SKIPS=0
pass() { PASSES=$((PASSES + 1)); printf '[pass] %s\n' "$1"; }
fail() { FAILS=$((FAILS + 1)); printf '[FAIL] %s\n' "$1"; }
skip() { SKIPS=$((SKIPS + 1)); printf '[skip] %s\n' "$1"; }  # never a pass: counted apart and outside the floor
dump() { sed 's/^/    /' <<<"${1:-}"; }

# Instrument self-test: both verdict helpers must move their counters. The pass it records stays counted and is
# subtracted at the floor (SELFTEST_PASSES); the fail is undone here.
_p0=$PASSES; _f0=$FAILS
{ pass "instrument: pass() moves its counter"; fail "instrument: fail() moves its counter (expected)"; } >/dev/null
if (( PASSES == _p0 + 1 && FAILS == _f0 + 1 )); then FAILS=$_f0; else echo "FATAL: verdict helpers do not move their counters"; exit 2; fi

WORK="$(mktemp -d "$TMPDIR/token-sweep-registry.XXXXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
git_fixture_env "$WORK" || { echo "FATAL: git_fixture_env refused $WORK" >&2; exit 2; }

[[ -f "$PREFLIGHT" ]] || fail "precondition: the preflight exists at ${PREFLIGHT#"$REPO_ROOT"/}"
[[ -f "$REGISTRY" ]] || fail "precondition: the registry exists at $REG_REL"

# Data rows of a registry file, one per line, header/blank/comment lines dropped.
data_rows() { [[ -f "$1" ]] || return 0; awk -F'\t' 'NR == 1 && $1 == "id" { next } /^[[:space:]]*$/ || /^#/ { next } { print }' "$1"; }

# ---------------------------------------------------------------------------------------------------------------------
# drift_check <root>: walks <root>/scripts/token-sweep-registry.tsv. Prints `DRIFT_OK id=<id>` per clean row and
# `DRIFT_FAIL[<class>] id=<id> ...` per defect, plus `DRIFT_ROWS n=<n>`. Exit 0 clean, 1 any defect.
# Classes: malformed, ere-invalid, suite-missing, anchor-not-found (absent from every NON-comment line of the suite),
# anchor-vs-ere, runner-form, scope-root, floor.
# ---------------------------------------------------------------------------------------------------------------------

# SCOPE PROBES (T2). One representative path from EACH root the row's suite sweeps, read off the suite (cite by
# content): a scope_ere narrower than the suite's population is how a token edit reaches CI unselected (#13657 shape).
# A row with no probe line, or whose scope_ere misses one of its probes, fails drift:scope-root. Adding a row means
# adding its probes here, from its suite's own enumeration.
#   w4    plugin-root-anchoring.test.ts: commandFiles() over commands/**/*.md; skillFiles() and the ratchet's ls-files
#         over skills/**; payloadDocFiles() over `plugins/soleur/**/*.md` (agents/, README, test fixtures); G8 reads
#         .claude/settings.json.
#   t19h  ship-battery-owed.test.sh: CALLERS19 (skills, scripts, .github/workflows) and the T19h negatives
#         (lefthook.yml, scripts/test-all.sh, scripts/hooks/pre-push).
#   a2b, a6  arm-check-sites.test.sh: the canonical `grep -rlF` and TOMB_RE both sweep plugins/soleur/skills/.
#   cpr   changed-path-readers.test.sh: CODE_ROOTS, the tracked workflows and PROSE_FILES (skills and one agent).
#   ipp   iron-proxy-image-pin.test.ts Guard 3: `git grep -lIiE` over every tracked file (scope `.`, one probe per root).
#   g8    workflow-run-deploy-invariants.test.sh G8: `git grep` over plugins/ scripts/ .github/ knowledge-base/.
SCOPE_PROBES='w4-plugin-root	plugins/soleur/commands/go.md
w4-plugin-root	plugins/soleur/skills/review/SKILL.md
w4-plugin-root	plugins/soleur/skills/ship/references/ready-run-wait.md
w4-plugin-root	plugins/soleur/agents/legal/clo.md
w4-plugin-root	plugins/soleur/README.md
w4-plugin-root	plugins/soleur/test/fixtures/x.md
w4-plugin-root	.claude/settings.json
t19h-gate-or-skip	plugins/soleur/skills/review/SKILL.md
t19h-gate-or-skip	plugins/soleur/scripts/gate-or-skip.sh
t19h-gate-or-skip	.github/workflows/ci.yml
t19h-gate-or-skip	lefthook.yml
t19h-gate-or-skip	scripts/test-all.sh
t19h-gate-or-skip	scripts/hooks/pre-push
a2b-arm-check-refused	plugins/soleur/skills/ship/references/settle-then-admin-merge.md
a6-exempt-tombstone	plugins/soleur/skills/ship/SKILL.md
cpr-name-only	.claude/hooks/x.sh
cpr-name-only	scripts/x.sh
cpr-name-only	plugins/soleur/scripts/x.sh
cpr-name-only	apps/web-platform/scripts/x.ts
cpr-name-only	.github/scripts/x.py
cpr-name-only	plugins/soleur/skills/ship/scripts/x.mjs
cpr-name-only	.github/workflows/x.yml
cpr-name-only	plugins/soleur/skills/ship/SKILL.md
cpr-name-only	plugins/soleur/agents/engineering/review/observability-coverage-reviewer.md
ipp-image-scope	apps/web-platform/server/x.ts
ipp-image-scope	knowledge-base/x.md
ipp-image-scope	.github/workflows/x.yml
ipp-image-scope	plugins/soleur/x.md
ipp-image-scope	scripts/x.sh
ipp-image-scope	Dockerfile
g8-release-arm	plugins/soleur/skills/ship/SKILL.md
g8-release-arm	scripts/x.sh
g8-release-arm	.github/workflows/x.yml
g8-release-arm	knowledge-base/engineering/operations/runbooks/x.md'

# code_lines <file>: the suite's lines minus whole-line comments in its own language, so an anchor that survives only
# in a comment (the sweep deleted, its description kept) reads as absent (PAT-3).
code_lines() {
  case "$1" in
    *.ts|*.tsx|*.js|*.mjs) grep -vE '^[[:space:]]*(//|/\*|\*)' "$1" ;;
    *) grep -vE '^[[:space:]]*#' "$1" ;;
  esac
}

drift_check() {
  local root="$1" reg="$1/$REG_REL" n=0 bad=0 id ere scope suite anchor runner extra row_bad want rc probes pr
  local hint="update the \`anchor\` column in \`$REG_REL\`"
  assert_fixture_dir "$root"
  if [[ ! -f "$reg" ]]; then echo "DRIFT_FAIL[floor] id=- the registry is absent; $hint"; return 1; fi
  while IFS=$'\t' read -r id ere scope suite anchor runner extra; do
    n=$((n + 1)); row_bad=0
    if [[ -z "$id" || -z "$ere" || -z "$scope" || -z "$suite" || -z "$anchor" || -z "$runner" || -n "${extra:-}" ]]; then
      echo "DRIFT_FAIL[malformed] id=${id:-?} want 6 tab-separated columns (id ere scope_ere suite anchor runner); $hint"; bad=1; continue
    fi
    printf '' | grep -E -- "$ere" >/dev/null 2>&1; rc=$?
    (( rc <= 1 )) || { echo "DRIFT_FAIL[ere-invalid] id=$id ere does not compile: $ere; $hint"; row_bad=1; }
    printf '' | grep -E -- "$scope" >/dev/null 2>&1; rc=$?
    (( rc <= 1 )) || { echo "DRIFT_FAIL[ere-invalid] id=$id scope_ere does not compile: $scope; $hint"; row_bad=1; }
    if [[ ! -f "$root/$suite" ]]; then
      echo "DRIFT_FAIL[suite-missing] id=$id suite $suite does not exist; $hint"; row_bad=1
    elif ! grep -qF -- "$anchor" <<<"$(code_lines "$root/$suite")"; then
      echo "DRIFT_FAIL[anchor-not-found] id=$id anchor [$anchor] is on no non-comment line of $suite; $hint"; row_bad=1
    fi
    grep -qE -- "$ere" <<<"$anchor" 2>/dev/null \
      || { echo "DRIFT_FAIL[anchor-vs-ere] id=$id anchor [$anchor] does not match ere [$ere]; $hint"; row_bad=1; }
    want="bash $suite"
    if [[ "$suite" == apps/web-platform/* ]]; then want="cd apps/web-platform && { [ -f node_modules/vitest/package.json ] || npm ci --ignore-scripts; } && bunx vitest run ${suite#apps/web-platform/}"; fi
    [[ "$runner" == "$want" ]] \
      || { echo "DRIFT_FAIL[runner-form] id=$id runner [$runner] is not the validated form [$want]; $hint"; row_bad=1; }
    probes="$(awk -F'\t' -v id="$id" '$1 == id { print $2 }' <<<"$SCOPE_PROBES")"
    if [[ -z "$probes" ]]; then
      echo "DRIFT_FAIL[scope-root] id=$id has no scope probes; add one path per root its suite sweeps to SCOPE_PROBES in this test"; row_bad=1
    else
      while IFS= read -r pr; do
        grep -qE -- "$scope" <<<"$pr" 2>/dev/null \
          || { echo "DRIFT_FAIL[scope-root] id=$id scope_ere [$scope] misses [$pr], a root its suite sweeps; widen the \`scope_ere\` column in \`$REG_REL\`"; row_bad=1; }
      done <<<"$probes"
    fi
    if (( row_bad )); then bad=1; else echo "DRIFT_OK id=$id"; fi
  done < <(data_rows "$reg")
  echo "DRIFT_ROWS n=$n"
  (( n >= 1 )) || { echo "DRIFT_FAIL[floor] id=- the registry has no data rows; $hint"; bad=1; }
  return "$bad"
}

# Sandbox root: a plain copy of the registry and of every suite it names.
mk_drift_root() {  # <dir>
  local d="$1" id ere scope suite anchor runner
  assert_fixture_dir "$d"
  mkdir -p "$d/scripts" || return 1
  cp "$REGISTRY" "$d/$REG_REL" || return 1
  while IFS=$'\t' read -r id ere scope suite anchor runner; do
    mkdir -p "$d/$(dirname "$suite")" && cp "$REPO_ROOT/$suite" "$d/$suite" || return 1
  done < <(data_rows "$REGISTRY")
}

# ---------------------------------------------------------------------------------------------------------------------
# Preflight fixtures: a scratch git repo carrying the REAL registry and an empty stub at every suite path it names
# (the preflight checks a selected suite exists; it never runs one).
# ---------------------------------------------------------------------------------------------------------------------
G() { git -C "$1" "${@:2}"; }
# Every fixture starts as a copy of ONE base repo, built once per run of this file by build_repo: a build forks about 30
# times, a copy once, and a full run makes over 300 fixtures. The base is never handed to a row (its checksum is compared at the end), and a <dir> that already exists is refused.
REPO_BASE="$WORK/repo-base"
base_sum() { ( cd "$REPO_BASE" && { find . -printf '%P %m %y %l\n'; find . -type f -exec cksum {} +; } | LC_ALL=C sort ) | cksum; }
mk_repo() {  # <dir> [noreg]
  local d="$1"
  if [[ "${2:-}" == noreg ]]; then build_repo "$d" noreg; return; fi
  assert_fixture_dir "$d"; assert_fixture_dir "$REPO_BASE"
  [[ -e "$REPO_BASE.ok" ]] || { build_repo "$REPO_BASE" && base_sum > "$REPO_BASE.ok"; } || return 1
  [[ ! -e "$d" ]] && cp -a "$REPO_BASE" "$d"
}
build_repo() {  # <dir> [noreg]
  local d="$1" id ere scope suite anchor runner
  assert_fixture_dir "$d"
  mkdir -p "$d" || return 1
  G "$d" init -q -b main && G "$d" config maintenance.auto false || return 1  # nothing may touch the base after its commit returns
  if [[ "${2:-}" != noreg ]]; then
    mkdir -p "$d/scripts" && cp "$REGISTRY" "$d/$REG_REL" 2>/dev/null
    while IFS=$'\t' read -r id ere scope suite anchor runner; do
      mkdir -p "$d/$(dirname "$suite")" && : > "$d/$suite"
    done < <(data_rows "$REGISTRY")
  fi
  mkdir -p "$d/plugins/soleur/skills/review/references" "$d/plugins/soleur/scripts" "$d/knowledge-base/project/learnings" || return 1
  printf '5. One verification pass runs the affected gate (`scripts/test-all.sh --affected`).\n' \
    > "$d/plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md"
  printf '# notes\nplain line\n' > "$d/README.md"
  printf 'route the fix-round gate through gate-or-skip, detached\nkeep this line\n' > "$d/plugins/soleur/skills/review/SKILL.md"
  printf '#!/usr/bin/env bash\nexec bash gate-or-skip.sh "$@"\n' > "$d/plugins/soleur/scripts/old-caller.sh"
  G "$d" add -A && G "$d" commit -q -m base || return 1
  G "$d" checkout -q -b feat || return 1
}
commit_all() { G "$1" add -A && G "$1" commit -q -m "$2"; }
# run_pf <dir> <args...>: sets PF_OUT (stdout) and PF_RC.
run_pf() { local d="$1"; shift; PF_OUT="$(cd "$d" && bash "$PREFLIGHT" "$@" 2>"$WORK/pf.err")"; PF_RC=$?; }
suites_of() { sed -n 's/^TOKEN_SWEEP suite=\([^ ]*\) .*/\1/p' <<<"$PF_OUT" | sort | tr '\n' ' '; }
selected_of() { sed -n 's/^TOKEN_SWEEP selected=\([0-9]*\)$/\1/p' <<<"$PF_OUT"; }
last_line() { tail -n 1 <<<"$PF_OUT"; }

ANCH="apps/web-platform/test/plugin-root-anchoring.test.ts"
SBO="plugins/soleur/test/ship-battery-owed.test.sh"
SBO_ID="t19h-gate-or-skip"  # registry id; held in a variable so a token=<id> literal does not read as a secret
# The two tokens of the 2c2e7e2d03 shape, spelled once.
TWIN_LINE='5. One verification pass runs `bash "${CLAUDE_PLUGIN_ROOT}/scripts/gate-or-skip.sh"` detached (rc 6 is CI-authoritative).'

section_preflight() {
  local d sha

  # P-help / P-usage: --help names the marker; neither --base nor --commit is a usage error.
  run_pf "$REPO_ROOT" --help
  if (( PF_RC == 0 )) && grep -q 'TOKEN_SWEEP' <<<"$PF_OUT"; then pass "P-help: --help exits 0 and names TOKEN_SWEEP"; else fail "P-help: --help rc=$PF_RC"; dump "$PF_OUT"; fi
  run_pf "$REPO_ROOT"
  if (( PF_RC == 2 )) && ! grep -q '^TOKEN_SWEEP selected=' <<<"$PF_OUT"; then pass "P-usage: no --base/--commit -> rc 2, no selection"; else fail "P-usage: want rc 2, got rc=$PF_RC"; dump "$PF_OUT"; fi

  # P-twin: a synthesized twin of 2c2e7e2d03 (review reference hunk + knowledge-base hunk carrying the same tokens).
  d="$WORK/twin"; mk_repo "$d" || { fail "P-twin: fixture build failed"; return; }
  printf '%s\n' "$TWIN_LINE" > "$d/plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md"
  printf '# learning\n%s\n' "$TWIN_LINE" > "$d/knowledge-base/project/learnings/2026-12-07-twin.md"
  commit_all "$d" twin
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$ANCH $SBO " ]] && [[ "$(grep -c '^TOKEN_SWEEP suite=' <<<"$PF_OUT")" == 2 ]] \
     && [[ "$(last_line)" == "TOKEN_SWEEP selected=2" ]]; then
    pass "P-twin: the 2c2e7e2d03 twin selects exactly plugin-root-anchoring and ship-battery-owed, then selected=2"
  else fail "P-twin: want [$ANCH $SBO] + selected=2 last, rc 0; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi
  # P-line-shape: run= is LAST and carries the registry's runner verbatim.
  if grep -qxF "TOKEN_SWEEP suite=$SBO token=$SBO_ID hits=1 run=bash $SBO" <<<"$PF_OUT" \
     && grep -qxF "TOKEN_SWEEP suite=$ANCH token=w4-plugin-root hits=1 run=cd apps/web-platform && { [ -f node_modules/vitest/package.json ] || npm ci --ignore-scripts; } && bunx vitest run test/plugin-root-anchoring.test.ts" <<<"$PF_OUT"; then
    pass "P-line-shape: suite= token= hits= run= in that order, run= last and verbatim"
  else fail "P-line-shape: suite line shape drifted"; dump "$PF_OUT"; fi
  # P-commit: --commit <sha> diffs <sha>^ <sha> (R4).
  sha="$(G "$d" rev-parse HEAD)"; G "$d" checkout -q main
  run_pf "$d" --commit "$sha"
  if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$ANCH $SBO " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=2" ]]; then
    pass "P-commit: --commit replays the twin commit from another checkout (selected=2)"
  else fail "P-commit: want selected=2 via --commit; got rc=$PF_RC"; dump "$PF_OUT"; fi

  # P-kb-scope: the knowledge-base hunk alone selects nothing.
  d="$WORK/kb"; mk_repo "$d" || { fail "P-kb-scope: fixture build failed"; return; }
  printf '# learning\n%s\n' "$TWIN_LINE" > "$d/knowledge-base/project/learnings/2026-12-07-twin.md"
  commit_all "$d" kb
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(last_line)" == "TOKEN_SWEEP selected=0" ]] && [[ -z "$(suites_of)" ]]; then pass "P-kb-scope: a knowledge-base-only hunk selects nothing (scope_ere)"
  else fail "P-kb-scope: want selected=0; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi

  # P-docs: a docs commit with no registered token.
  d="$WORK/docs"; mk_repo "$d" || { fail "P-docs: fixture build failed"; return; }
  printf '# notes\nplain line, edited\n' > "$d/README.md"
  printf 'a reworded line with no registered token\nkeep this line\n' > "$d/plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md"
  commit_all "$d" docs
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(last_line)" == "TOKEN_SWEEP selected=0" ]]; then pass "P-docs: no registered token -> TOKEN_SWEEP selected=0"
  else fail "P-docs: want selected=0; got rc=$PF_RC"; dump "$PF_OUT"; fi

  # P-non-utf8: a non-UTF-8 byte line in an in-scope hunk, under a UTF-8 locale. The preflight's awk passes run with
  # LC_ALL=C, so the token still selects and awk prints no `Invalid multibyte data` warning (dropping LC_ALL=C reds this).
  d="$WORK/nonutf8"; mk_repo "$d" || { fail "P-non-utf8: fixture build failed"; return; }
  printf 'route the fix-round gate through gate-or-skip, detached\nkeep this line\n\377\376 gate-or-skip latin1 bytes\n' > "$d/plugins/soleur/skills/review/SKILL.md"
  commit_all "$d" nonutf8
  LC_ALL=C.UTF-8 run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(last_line)" == "TOKEN_SWEEP selected=1" ]] && ! grep -qi 'multibyte' "$WORK/pf.err"; then
    pass "P-non-utf8: a non-UTF-8 hunk under C.UTF-8 selects and awk stays silent"
  else fail "P-non-utf8: want selected=1 and no multibyte warning; got rc=$PF_RC"; dump "$PF_OUT"; dump "$(cat "$WORK/pf.err")"; fi

  # P-removed: a hunk that REMOVES the T19h token from an in-scope file (R3: removed lines count).
  d="$WORK/removed"; mk_repo "$d" || { fail "P-removed: fixture build failed"; return; }
  printf 'keep this line\n' > "$d/plugins/soleur/skills/review/SKILL.md"
  commit_all "$d" removed
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$SBO " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=1" ]]; then pass "P-removed: a removed token line selects ship-battery-owed"
  else fail "P-removed: want [$SBO] selected=1; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi

  # P-deleted: a commit that DELETES an in-scope file carrying the token (path from the `diff --git` header).
  d="$WORK/deleted"; mk_repo "$d" || { fail "P-deleted: fixture build failed"; return; }
  G "$d" rm -q plugins/soleur/scripts/old-caller.sh && G "$d" commit -q -m deleted
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$SBO " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=1" ]]; then pass "P-deleted: deleting an in-scope token file selects ship-battery-owed"
  else fail "P-deleted: want [$SBO] selected=1; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi

  # P-header-token: a path that CONTAINS a token, with token-free content, selects nothing; so does a binary hunk.
  d="$WORK/header"; mk_repo "$d" || { fail "P-header-token: fixture build failed"; return; }
  mkdir -p "$d/plugins/soleur/skills/gate-or-skip-notes"
  printf 'hello\n' > "$d/plugins/soleur/skills/gate-or-skip-notes/x.md"
  commit_all "$d" header
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(last_line)" == "TOKEN_SWEEP selected=0" ]]; then pass "P-header-token: a token in a +++/--- header path selects nothing"
  else fail "P-header-token: want selected=0; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi
  d="$WORK/binary"; mk_repo "$d" || { fail "P-binary: fixture build failed"; return; }
  printf 'gate-or-skip\000\001\002 --token-only\n' > "$d/plugins/soleur/scripts/blob.bin"
  commit_all "$d" binary
  run_pf "$d" --base main
  # --text: the suites `grep -r` binary files too, so a binary in-scope hunk carrying the token is owed.
  if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$SBO " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=1" ]]; then pass "P-binary: a binary in-scope hunk is read as text and selects (selected=1)"
  else fail "P-binary: want [$SBO] selected=1; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi

  # P-absent: no registry, no origin/main ref and a --base that cannot resolve -> registry=absent, selected=0, rc 0.
  d="$WORK/absent"; mk_repo "$d" noreg || { fail "P-absent: fixture build failed"; return; }
  run_pf "$d" --base origin/main
  if (( PF_RC == 0 )) && [[ "$PF_OUT" == $'TOKEN_SWEEP registry=absent\nTOKEN_SWEEP selected=0' ]]; then
    pass "P-absent: an absent registry answers before any ref is resolved (registry=absent, selected=0, rc 0)"
  else fail "P-absent: want registry=absent + selected=0 rc 0; got rc=$PF_RC"; dump "$PF_OUT"; dump "$(cat "$WORK/pf.err")"; fi

  # P-missing: a SELECTED suite path that does not exist -> status=missing, rc 1.
  d="$WORK/missing"; mk_repo "$d" || { fail "P-missing: fixture build failed"; return; }
  printf 'keep this line\n' > "$d/plugins/soleur/skills/review/SKILL.md"
  rm -f "$d/$SBO"; commit_all "$d" missing
  run_pf "$d" --base main
  if (( PF_RC == 1 )) && grep -qx "TOKEN_SWEEP suite=$SBO token=$SBO_ID status=missing" <<<"$PF_OUT"; then pass "P-missing: a selected suite that is absent prints status=missing and exits 1"
  else fail "P-missing: want status=missing rc 1; got rc=$PF_RC"; dump "$PF_OUT"; fi

  # P-bad-ref: registry present, --base cannot resolve -> rc 2 and no selected= line (never an empty selection).
  d="$WORK/badref"; mk_repo "$d" || { fail "P-bad-ref: fixture build failed"; return; }
  run_pf "$d" --base no-such-ref
  if (( PF_RC == 2 )) && ! grep -q '^TOKEN_SWEEP selected=' <<<"$PF_OUT"; then pass "P-bad-ref: an unresolvable --base exits 2 with no selected= line"
  else fail "P-bad-ref: want rc 2 and no selected=; got rc=$PF_RC"; dump "$PF_OUT"; fi

  # P-moved-main: main moved on with a token commit after the branch point; --base diffs merge-base(ref, HEAD)..HEAD.
  d="$WORK/moved"; mk_repo "$d" || { fail "P-moved-main: fixture build failed"; return; }
  printf '# notes\nplain line, branch edit\n' > "$d/README.md"; commit_all "$d" branch
  G "$d" checkout -q main
  printf 'route through gate-or-skip again\n' > "$d/plugins/soleur/skills/review/references/main-only.md"; commit_all "$d" main-moved
  G "$d" checkout -q feat
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(last_line)" == "TOKEN_SWEEP selected=0" ]]; then pass "P-moved-main: main's own new commits select nothing (merge-base diff)"
  else fail "P-moved-main: want selected=0; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi

  # P-commands-scope (T2): the token in a commands/ file the suite sweeps selects it (scope wider than skills/).
  d="$WORK/commands"; mk_repo "$d" || { fail "P-commands-scope: fixture build failed"; return; }
  mkdir -p "$d/plugins/soleur/commands"
  printf 'bash "${CLAUDE_PLUGIN_ROOT}/scripts/x.sh"\n' > "$d/plugins/soleur/commands/x.md"; commit_all "$d" commands
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$ANCH " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=1" ]]; then pass "P-commands-scope: the token added in a commands/ file selects plugin-root-anchoring"
  else fail "P-commands-scope: want [$ANCH] selected=1; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi

  # P-rejected-spelling (T2): the spellings the suite reds on (a default arm on the token) select it.
  d="$WORK/rejected"; mk_repo "$d" || { fail "P-rejected-spelling: fixture build failed"; return; }
  printf 'bash "${CLAUDE_PLUGIN_ROOT:-.}/scripts/x.sh"\n' > "$d/plugins/soleur/skills/review/references/y.md"; commit_all "$d" rejected
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$ANCH " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=1" ]]; then pass "P-rejected-spelling: a default-arm spelling of the token selects plugin-root-anchoring"
  else fail "P-rejected-spelling: want [$ANCH] selected=1; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi

  # P-noprefix / P-relative / P-attr-binary / P-textconv (T3): caller config and attributes cannot empty the selection.
  d="$WORK/noprefix"; mk_repo "$d" || { fail "P-noprefix: fixture build failed"; return; }
  G "$d" config diff.noprefix true; G "$d" config diff.mnemonicPrefix true
  printf 'keep this line\n' > "$d/plugins/soleur/skills/review/SKILL.md"; commit_all "$d" noprefix
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$SBO " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=1" ]]; then pass "P-noprefix: diff.noprefix=true still selects (pinned a/ b/ prefixes)"
  else fail "P-noprefix: want [$SBO] selected=1; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi
  d="$WORK/relative"; mk_repo "$d" || { fail "P-relative: fixture build failed"; return; }
  G "$d" config diff.relative true
  printf 'keep this line\n' > "$d/plugins/soleur/skills/review/SKILL.md"; commit_all "$d" relative
  run_pf "$d/plugins/soleur" --base main
  if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$SBO " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=1" ]]; then pass "P-relative: diff.relative=true run from a subdirectory still selects (full paths)"
  else fail "P-relative: want [$SBO] selected=1; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi
  d="$WORK/attr"; mk_repo "$d" || { fail "P-attr-binary: fixture build failed"; return; }
  printf '*.md -diff\n' >> "$d/.git/info/attributes"
  printf 'keep this line\n' > "$d/plugins/soleur/skills/review/SKILL.md"; commit_all "$d" attr
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$SBO " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=1" ]]; then pass "P-attr-binary: a '*.md -diff' attribute still selects (--text)"
  else fail "P-attr-binary: want [$SBO] selected=1; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi
  d="$WORK/textconv"; mk_repo "$d" || { fail "P-textconv: fixture build failed"; return; }
  printf '*.md diff=strip\n' >> "$d/.git/info/attributes"; G "$d" config diff.strip.textconv 'sed s/gate-or-skip/x/g'
  printf 'keep this line\n' > "$d/plugins/soleur/skills/review/SKILL.md"; commit_all "$d" textconv
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$SBO " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=1" ]]; then pass "P-textconv: a textconv driver that rewrites the token away still selects (--no-textconv)"
  else fail "P-textconv: want [$SBO] selected=1; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi

  # P-dedupe / P-hits2 (TD8): two rows sharing one suite list it once; two hit lines read hits=2.
  d="$WORK/dedupe"; mk_repo "$d" || { fail "P-dedupe: fixture build failed"; return; }
  printf 'echo "ARM_CHECK refused: x"\nEXEMPT_HEAD=1\n' > "$d/plugins/soleur/skills/review/references/z.md"; commit_all "$d" dedupe
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && [[ "$PF_OUT" == $'TOKEN_SWEEP suite=plugins/soleur/test/arm-check-sites.test.sh token=a2b-arm-check-refused,a6-exempt-tombstone hits=2 run=bash plugins/soleur/test/arm-check-sites.test.sh\nTOKEN_SWEEP selected=1' ]]; then
    pass "P-dedupe: two rows on one suite print one line (ids joined, hits summed) and selected=1"
  else fail "P-dedupe: want one arm-check-sites line + selected=1; got rc=$PF_RC"; dump "$PF_OUT"; fi
  d="$WORK/hits2"; mk_repo "$d" || { fail "P-hits2: fixture build failed"; return; }
  printf 'one gate-or-skip\ntwo --token-only\n' > "$d/plugins/soleur/skills/review/references/z.md"; commit_all "$d" hits2
  run_pf "$d" --base main
  if (( PF_RC == 0 )) && grep -qxF "TOKEN_SWEEP suite=$SBO token=$SBO_ID hits=2 run=bash $SBO" <<<"$PF_OUT" && [[ "$(last_line)" == "TOKEN_SWEEP selected=1" ]]; then pass "P-hits2: two hit lines read hits=2"
  else fail "P-hits2: want hits=2; got rc=$PF_RC"; dump "$PF_OUT"; fi

  # P-replay: the real 2c2e7e2d03 (--commit), when this clone has it.
  if git -C "$REPO_ROOT" cat-file -e '2c2e7e2d03^{commit}' 2>/dev/null; then
    run_pf "$REPO_ROOT" --commit 2c2e7e2d03
    if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$ANCH $SBO " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=2" ]]; then pass "P-replay: the real 2c2e7e2d03 selects plugin-root-anchoring and ship-battery-owed"
    else fail "P-replay: want [$ANCH $SBO] selected=2; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi
  else
    skip "P-replay: 2c2e7e2d03 is not in this clone"
  fi
}

section_drift() {
  local out rc d n
  # D-real: the live registry is clean, every row reported, and the floor holds.
  out="$(drift_check "$REPO_ROOT")"; rc=$?
  n="$(grep -c '^DRIFT_OK ' <<<"$out")"
  if (( rc == 0 )) && [[ "$n" == "$(data_rows "$REGISTRY" | grep -c .)" ]] && (( n >= 1 )); then pass "D-real: all $n registry rows pass the drift checks"
  else fail "D-real: the live registry drifted (rc=$rc)"; dump "$out"; fi
  while IFS=$'\t' read -r id _; do
    if grep -qx "DRIFT_OK id=$id" <<<"$out"; then pass "D-row $id: suite exists, anchor on a code line and matched by the ERE, runner validated, scope covers the suite's roots"
    else fail "D-row $id: $(grep "id=$id " <<<"$out" | head -3 | tr '\n' ' ')"; fi
  done < <(data_rows "$REGISTRY")
  # D-hint: every failure line names the row id and the fix.
  d="$WORK/drift-hint"; mk_drift_root "$d" || { fail "D-hint: sandbox build failed"; return; }
  printf 'bogus-row\tx\t^x/\tno/such/suite.sh\tnope\tbash no/such/suite.sh\n' >> "$d/$REG_REL"
  out="$(drift_check "$d")"; rc=$?
  if (( rc == 1 )) && grep -q 'DRIFT_FAIL\[suite-missing\] id=bogus-row .*update the `anchor` column in `scripts/token-sweep-registry.tsv`' <<<"$out"; then
    pass "D-hint: a failure prints the row id and 'update the anchor column in scripts/token-sweep-registry.tsv'"
  else fail "D-hint: failure line lacks the id or the fix"; dump "$out"; fi
}

[[ "$SECTION" == all || "$SECTION" == preflight ]] && section_preflight
[[ "$SECTION" == all || "$SECTION" == drift ]] && section_drift

# ---------------------------------------------------------------------------------------------------------------------
# Guard 3 mutation matrix (driver run only). Each row must go RED; the control must be green.
# ---------------------------------------------------------------------------------------------------------------------
if [[ "$SECTION" == all && -z "${TSR_PREFLIGHT_OVERRIDE:-}" ]]; then
  MUT="$WORK/mut"; mkdir -p "$MUT" || { echo "FATAL: cannot create $MUT" >&2; exit 2; }

  # Drift rows: data mutations on a sandbox copy. drift_row <row> <class> <desc> <mutation-shell-fn>
  sandbox_sum() { (cd "$1" && find . -type f -print0 | sort -z | xargs -0 cat) | cksum; }
  drift_row() {
    local row="$1" cls="$2" desc="$3" fn="$4" d="$MUT/drift-$1" out rc
    mk_drift_root "$d" || { fail "G3-$row: sandbox build failed"; return; }
    local before; before="$(sandbox_sum "$d")"
    "$fn" "$d" || { fail "G3-$row: the mutation did not apply"; return; }
    [[ "$(sandbox_sum "$d")" != "$before" ]] \
      || { fail "G3-$row: the mutation did not land"; return; }
    out="$(drift_check "$d")"; rc=$?
    if (( rc == 1 )) && grep -q "^DRIFT_FAIL\[$cls\]" <<<"$out"; then pass "G3-$row ($desc): RED on drift:$cls"
    else fail "G3-$row ($desc): survived (rc=$rc), want DRIFT_FAIL[$cls]"; dump "$out"; fi
  }
  m1() { python3 -I - "$1/plugins/soleur/test/arm-check-sites.test.sh" <<'PY'
import sys; p = sys.argv[1]; s = open(p).read(); open(p, "w").write(s.replace("echo \"ARM_CHECK refused:", "echo \"ARM CHECK REFUSED:"))
PY
  }
  m2() { sed -i 's#\tplugins/soleur/test/arm-check-sites.test.sh\t#\tplugins/soleur/test/no-such-suite.test.sh\t#' "$1/$REG_REL"; }
  m3() { sed -i 's#^a2b-arm-check-refused\tARM_CHECK refused\t#a2b-arm-check-refused\tARM_CHECK_refused\t#' "$1/$REG_REL"; }
  m4() { sed -i '2,$d' "$1/$REG_REL"; }
  m12() { sed -i 's#\tbash plugins/soleur/test/arm-check-sites.test.sh$#\tbash -c true plugins/soleur/test/arm-check-sites.test.sh#' "$1/$REG_REL"; }
  m13() { sed -i 's#^\(w4-plugin-root\t[^\t]*\t\)[^\t]*\t#\1^plugins/soleur/skills/.*\\.md$\t#' "$1/$REG_REL"; }
  # m14: every code-line occurrence of the w4 anchor is rewritten and the literal kept only in a comment.
  m14() { python3 -I - "$1/apps/web-platform/test/plugin-root-anchoring.test.ts" <<'PY'
import re, sys
p = sys.argv[1]; a = "${CLAUDE_PLUGIN_ROOT}/"
out = [l if re.match(r"\s*(//|/\*|\*)", l) else l.replace(a, "${CLAUDE_PLUGIN_ROOT}|") for l in open(p).read().split("\n")]
open(p, "w").write("\n".join(out) + "\n// " + a + "\n")
PY
  }

  # Control: the unmutated sandbox is green.
  d="$MUT/control"; mk_drift_root "$d" && out="$(drift_check "$d")"; rc=$?
  if (( rc == 0 )); then pass "G3-control: the unmutated sandbox registry is green"; else fail "G3-control: unmutated sandbox is red"; dump "$out"; fi

  drift_row 1 anchor-not-found "remove the anchor literal from a sandbox copy of a registered suite" m1
  drift_row 2 suite-missing "point a row at a missing suite path" m2
  # Row 2's preflight half: the same missing suite, selected by a diff, prints status=missing (rc 1).
  d="$MUT/pf-missing"; mk_repo "$d" && {
    sed -i 's#\tplugins/soleur/test/arm-check-sites.test.sh\t#\tplugins/soleur/test/no-such-suite.test.sh\t#' "$d/$REG_REL"
    printf 'echo "ARM_CHECK refused: x"\n' >> "$d/plugins/soleur/skills/review/SKILL.md"; commit_all "$d" sel; }
  run_pf "$d" --base main
  if (( PF_RC == 1 )) && grep -q '^TOKEN_SWEEP suite=plugins/soleur/test/no-such-suite.test.sh token=a2b-arm-check-refused status=missing$' <<<"$PF_OUT"; then
    pass "G3-2 (preflight half): the missing suite prints status=missing, rc 1"
  else fail "G3-2 (preflight half): want status=missing rc 1; got rc=$PF_RC"; dump "$PF_OUT"; fi
  drift_row 3 anchor-vs-ere "break a row's ERE so the anchor no longer matches" m3
  drift_row 4 floor "empty the registry to its header" m4
  drift_row 12 runner-form "accept a runner outside the two validated forms" m12
  drift_row 13 scope-root "narrow the w4 scope_ere back to skills/ (misses commands/, agents/, settings)" m13
  drift_row 14 anchor-not-found "keep the w4 anchor only in a comment of its suite" m14

  # Preflight rows: a mutant copy of the preflight, this suite's preflight section run against it.
  pf_row() {  # <row> <expected FAIL label> <desc> <python expression over s>
    local row="$1" label="$2" desc="$3" expr="$4" m="$MUT/pf-$1.sh" out rc=0
    cp "$PREFLIGHT" "$m" || { fail "G3-$row: copy failed"; return; }
    if ! python3 -I - "$m" "$expr" <<'PY'
import sys
p, expr = sys.argv[1:3]
s = open(p).read(); orig = s
env = {"s": s}; exec("s = " + expr, {}, env); s = env["s"]
if s == orig: sys.exit(7)
open(p, "w").write(s)
PY
    then fail "G3-$row ($desc): the mutation did not land (the expression no longer matches the preflight)"; return; fi
    out="$(TSR_PREFLIGHT_OVERRIDE="$m" bash "${BASH_SOURCE[0]}" preflight 2>&1)" || rc=$?
    if (( rc != 0 )) && grep -q "^\[FAIL\] $label" <<<"$out"; then pass "G3-$row ($desc): RED on $label"
    else fail "G3-$row ($desc): survived or failed elsewhere (rc=$rc), want [FAIL] $label"; dump "$(grep -E '^\[FAIL\]' <<<"$out" | head -6)"; fi
  }
  pf_row 5 "P-kb-scope:" "drop scope_ere filtering" 's.replace("inscope=\"$(grep -E -- \"$scope\" \"$PATHS\")\"", "inscope=\"$(cat \"$PATHS\")\"")'
  pf_row 6 "P-bad-ref:" "map an unresolvable --base to an empty selection" 's.replace("MB=\"$(git merge-base \"$BASE\" HEAD 2>/dev/null)\" || die", "MB=\"$(git merge-base \"$BASE\" HEAD 2>/dev/null)\" || { echo \"TOKEN_SWEEP selected=0\"; exit 0; }; true || die")'
  pf_row 7 "P-removed:" "scan only + lines" 's.replace("/^[-+]/ { print path", "/^[+]/ { print path")'
  pf_row 8 "P-deleted:" "take the path from the +++ line" 's.replace("hdr { next }", "hdr && /^\\+\\+\\+ / { path = substr($0, 7) } hdr { next }")'
  pf_row 9 "P-moved-main:" "diff ref..HEAD instead of the merge-base" 's.replace("RANGE=(\"$MB\" HEAD)", "RANGE=(\"$BASE\" HEAD)")'
  pf_row 10 "P-header-token:" "match +++ b/<path> headers" 's.replace("hdr { next }", "hdr && /^[-+]/ { print path \"\\t\" $0 } hdr { next }")'
  pf_row 11 "P-absent:" "resolve refs before the registry-absent check" 's.replace("if [[ ! -f \"$REG\" ]]; then", "git rev-parse --verify --quiet \"${BASE:-$COMMIT}^{commit}\" >/dev/null || die \"cannot resolve ref\"; if [[ ! -f \"$REG\" ]]; then", 1)'
  pf_row 15 "P-noprefix:" "drop the pinned a/ b/ prefixes" 's.replace("--src-prefix=a/ --dst-prefix=b/ ", "")'
  pf_row 16 "P-relative:" "drop --no-relative" 's.replace(" --no-relative", "")'
  pf_row 17 "P-attr-binary:" "drop --text" 's.replace(" --text", "")'
  pf_row 18 "P-textconv:" "drop --no-textconv" 's.replace(" --no-textconv", "")'
  pf_row 19 "P-dedupe:" "print one line per row, not per suite" 's.replace("if [[ -n \"${s_ids[$suite]+x}\" ]]; then", "if false; then")'
  pf_row 20 "P-hits2:" "count at most one hit line" 's.replace("hits=\"$(grep -acE", "hits=\"$(grep -m1 -acE")'

  # Registry rows: a mutant copy of the registry the preflight fixtures carry. reg_row <row> <label> <desc> <python expr>
  reg_row() {
    local row="$1" label="$2" desc="$3" expr="$4" m="$MUT/reg-$1.tsv" out rc=0
    cp "$REGISTRY" "$m" || { fail "G3-$row: copy failed"; return; }
    if ! python3 -I - "$m" "$expr" <<'PY'
import sys
p, expr = sys.argv[1:3]
s = open(p).read(); orig = s
env = {"s": s}; exec("s = " + expr, {}, env); s = env["s"]
if s == orig: sys.exit(7)
open(p, "w").write(s)
PY
    then fail "G3-$row ($desc): the mutation did not land (the expression no longer matches the registry)"; return; fi
    out="$(TSR_REGISTRY_OVERRIDE="$m" bash "${BASH_SOURCE[0]}" preflight 2>&1)" || rc=$?
    if (( rc != 0 )) && grep -q "^\[FAIL\] $label" <<<"$out"; then pass "G3-$row ($desc): RED on $label"
    else fail "G3-$row ($desc): survived or failed elsewhere (rc=$rc), want [FAIL] $label"; dump "$(grep -E '^\[FAIL\]' <<<"$out" | head -6)"; fi
  }
  reg_row 21 "P-commands-scope:" "w4 scope_ere back to skills/ only" 's.replace("\t^(plugins/soleur/.*\\.md|\\.claude/settings\\.json)$\t", "\t^plugins/soleur/skills/.*\\.md$\t")'
  reg_row 22 "P-rejected-spelling:" "w4 ere back to the accepted spelling only" '__import__("re").sub(r"(?m)^(w4-plugin-root\t)[^\t]*", lambda m: m.group(1) + r"\$\{CLAUDE_PLUGIN_ROOT\}/", s)'
fi

# Anti-vacuity floor, reported without the helpers it backstops. SELFTEST_PASSES is the instrument self-test's pass.
# The floor counts ALWAYS-RUN rows only; a skip (P-replay without 2c2e7e2d03) is neither a pass nor floor credit.
# 23 always-run preflight + 7 drift (D-real, 5 D-row, D-hint) + control + 7 drift mutation rows + the row-2
# preflight half + 13 preflight mutation rows + 2 registry mutation rows = 54. P-replay adds 1 when it runs.
# A section run or a run against a mutant executes fewer rows and ends here by design: mutation rows score on the
# named [FAIL] label, never on this exit code.
if [[ -e "$REPO_BASE.ok" && "$(base_sum)" != "$(cat "$REPO_BASE.ok")" ]]; then
  printf '[FATAL] the shared base repo changed during the run: a row wrote outside its own copy\n'
  exit 1
fi
SELFTEST_PASSES=1
TOTAL=$((PASSES + FAILS - SELFTEST_PASSES))
FLOOR=54
if (( TOTAL < FLOOR )); then
  printf '[FATAL] only %d assertions ran (floor %d, %d skipped) — the suite is not exercising what it claims\n' "$TOTAL" "$FLOOR" "$SKIPS"
  exit 1
fi
echo ""
echo "=== token-sweep-registry: $((PASSES - SELFTEST_PASSES)) passed, $FAILS failed, $SKIPS skipped ==="
(( FAILS == 0 )) || exit 1
exit 0
