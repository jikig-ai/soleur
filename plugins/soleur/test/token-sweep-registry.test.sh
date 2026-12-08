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
# Mutation rows (the driver run only): the preflight rows 5-11 run THIS suite's preflight section against a mutant
# copy of the preflight (TSR_PREFLIGHT_OVERRIDE) and require the named row to FAIL; the drift rows 1-4 and 12 run
# the drift checker over a sandbox copy of the registry and its suites. Every mutant must land (the replacement
# must change the text) before it is scored, and the unmutated control must be green first.
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
case "$REPO_ROOT" in /?*) : ;; *) echo "FATAL: REPO_ROOT is not absolute: '$REPO_ROOT'" >&2; exit 2 ;; esac
PREFLIGHT="${TSR_PREFLIGHT_OVERRIDE:-$REPO_ROOT/plugins/soleur/scripts/token-sweep-preflight.sh}"
REGISTRY="$REPO_ROOT/scripts/token-sweep-registry.tsv"
REG_REL="scripts/token-sweep-registry.tsv"
SECTION="${1:-all}"
case "$SECTION" in all|preflight|drift) : ;; *) echo "usage: $0 [all|preflight|drift]" >&2; exit 2 ;; esac

# Owning trap BEFORE the helper is sourced, so test-helpers.sh composes its sandbox cleanup over it (#8659).
cleanup() { rm -rf ${WORK:+"$WORK"}; }
trap cleanup EXIT
# shellcheck source=plugins/soleur/test/test-helpers.sh
source "$HERE/test-helpers.sh" || { echo "FATAL: could not source test-helpers.sh" >&2; exit 2; }
set +e -uo pipefail

PASSES=0; FAILS=0
pass() { PASSES=$((PASSES + 1)); printf '[pass] %s\n' "$1"; }
fail() { FAILS=$((FAILS + 1)); printf '[FAIL] %s\n' "$1"; }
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
# Classes: malformed, ere-invalid, suite-missing, anchor-not-found, anchor-vs-ere, runner-form, floor.
# ---------------------------------------------------------------------------------------------------------------------
drift_check() {
  local root="$1" reg="$1/$REG_REL" n=0 bad=0 id ere scope suite anchor runner extra row_bad want rc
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
    elif ! grep -qF -- "$anchor" "$root/$suite"; then
      echo "DRIFT_FAIL[anchor-not-found] id=$id anchor [$anchor] is not in $suite; $hint"; row_bad=1
    fi
    printf '%s' "$anchor" | grep -qE -- "$ere" 2>/dev/null \
      || { echo "DRIFT_FAIL[anchor-vs-ere] id=$id anchor [$anchor] does not match ere [$ere]; $hint"; row_bad=1; }
    want="bash $suite"
    if [[ "$suite" == apps/web-platform/* ]]; then want="cd apps/web-platform && ./node_modules/.bin/vitest run ${suite#apps/web-platform/}"; fi
    [[ "$runner" == "$want" ]] \
      || { echo "DRIFT_FAIL[runner-form] id=$id runner [$runner] is not the validated form [$want]; $hint"; row_bad=1; }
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
mk_repo() {  # <dir> [noreg]
  local d="$1" id ere scope suite anchor runner
  assert_fixture_dir "$d"
  mkdir -p "$d" || return 1
  G "$d" init -q -b main || return 1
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
     && grep -qxF "TOKEN_SWEEP suite=$ANCH token=w4-plugin-root hits=1 run=cd apps/web-platform && ./node_modules/.bin/vitest run test/plugin-root-anchoring.test.ts" <<<"$PF_OUT"; then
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
  if (( PF_RC == 0 )) && [[ "$(last_line)" == "TOKEN_SWEEP selected=0" ]]; then pass "P-binary: a binary hunk adds 0 lines (selected=0)"
  else fail "P-binary: want selected=0; got rc=$PF_RC"; dump "$PF_OUT"; fi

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

  # P-replay: the real 2c2e7e2d03 (--commit), when this clone has it.
  if git -C "$REPO_ROOT" cat-file -e '2c2e7e2d03^{commit}' 2>/dev/null; then
    run_pf "$REPO_ROOT" --commit 2c2e7e2d03
    if (( PF_RC == 0 )) && [[ "$(suites_of)" == "$ANCH $SBO " ]] && [[ "$(last_line)" == "TOKEN_SWEEP selected=2" ]]; then pass "P-replay: the real 2c2e7e2d03 selects plugin-root-anchoring and ship-battery-owed"
    else fail "P-replay: want [$ANCH $SBO] selected=2; got rc=$PF_RC suites=[$(suites_of)]"; dump "$PF_OUT"; fi
  else
    pass "P-replay: SKIP (counted) — 2c2e7e2d03 is not in this clone"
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
    if grep -qx "DRIFT_OK id=$id" <<<"$out"; then pass "D-row $id: suite exists, anchor present and matched by the ERE, runner validated"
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
  drift_row() {
    local row="$1" cls="$2" desc="$3" fn="$4" d="$MUT/drift-$1" out rc
    mk_drift_root "$d" || { fail "G3-$row: sandbox build failed"; return; }
    local before; before="$(cat "$d/$REG_REL" "$d"/plugins/soleur/test/arm-check-sites.test.sh 2>/dev/null | cksum)"
    "$fn" "$d" || { fail "G3-$row: the mutation did not apply"; return; }
    [[ "$(cat "$d/$REG_REL" "$d"/plugins/soleur/test/arm-check-sites.test.sh 2>/dev/null | cksum)" != "$before" ]] \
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
fi

# Anti-vacuity floor, reported without the helpers it backstops. SELFTEST_PASSES is the instrument self-test's pass.
# 16 preflight + 6 drift (D-real, 4 D-row, D-hint) + control + 12 mutation rows + the row-2 preflight half = 36.
# A section run or a run against a mutant executes fewer rows and ends here by design: mutation rows score on the
# named [FAIL] label, never on this exit code.
SELFTEST_PASSES=1
TOTAL=$((PASSES + FAILS - SELFTEST_PASSES))
FLOOR=36
if (( TOTAL < FLOOR )); then
  printf '[FATAL] only %d assertions ran (floor %d) — the suite is not exercising what it claims\n' "$TOTAL" "$FLOOR"
  exit 1
fi
echo ""
echo "=== token-sweep-registry: $((PASSES - SELFTEST_PASSES)) passed, $FAILS failed ==="
(( FAILS == 0 )) || exit 1
exit 0
