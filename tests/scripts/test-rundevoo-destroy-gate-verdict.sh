#!/usr/bin/env bash
# Tests for scripts/rundevoo-destroy-gate-verdict.sh (#12971). Mirrors
# tests/scripts/test-sentry-destroy-gate-verdict.sh (#6589).
#
# The verdict is an ALLOW-LIST over (detect step outcome, plan step outcome,
# changed flag), called from the final `always()` step of the single collapsed
# `rundevoo-destroy-required` job (#14320, ADR-032 2026-12-18 amendment). Only
# (success, success, true) and (success, skipped, false) pass. The matrix below
# enumerates every outcome GitHub emits for steps.<id>.outcome
# (success | failure | cancelled | skipped | "") against both outcome slots, and
# four flag values against the third, so the cell coverage is total, not sampled.
# The oracle is a LITERAL set of the two PASS tuples, not a re-implemented
# predicate: a re-implementation would drift with the script it is testing.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERDICT="$REPO_ROOT/scripts/rundevoo-destroy-gate-verdict.sh"
pass=0; fail=0
# H1b: re-derived by running the suite (5x5x4 matrix + the named rows below).
EXPECTED_TESTS=121

_report() {
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); echo "[ok] $1"
  else fail=$((fail + 1)); echo "[FAIL] $1 $3" >&2; fi
}

if [[ ! -f "$VERDICT" ]]; then
  echo "ERROR: $VERDICT does not exist — RED phase expected this." >&2
  exit 1
fi

# _cell <want_rc> <label> <detect> <plan> <flag> — the one comparison every
# matrix row goes through, so the H1 canary below can exercise it.
_cell() {
  local want="$1" label="$2" rc=0
  bash "$VERDICT" "$3" "$4" "$5" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq "$want" ]]; then
    _report "$label -> $rc" ok
  else
    _report "$label" fail "rc=$rc want $want — the verdict must be allow-listed, not deny-listed"
  fi
}

# ── H1 instrument canary ────────────────────────────────────────────────────
# A count check cannot catch a `_cell` that ignores rc and always records a
# pass. Drive it with a WRONG expectation in a subshell; it must record exactly
# one failure. Reported with printf + exit, never through `_report`.
_canary() { ( pass=0; fail=0; _cell "$1" canary "$2" "$3" "$4" >/dev/null 2>&1; echo "$pass $fail" ); }
if [[ "$(_canary 0 success skipped true)" != "0 1" || "$(_canary 1 success success true)" != "0 1" ]]; then
  printf 'FATAL: H1 canary: _cell recorded a pass for a wrong expectation — the comparison is disarmed, or the script greens (success,skipped,true) / reds (success,success,true).\n' >&2
  exit 1
fi

results=(success failure cancelled skipped "")
flags=(true false "" maybe)
# The literal oracle: exactly these two tuples pass.
PASS_CELLS=$'success|success|true\nsuccess|skipped|false'

# T1..T100: the full 5x5x4 matrix.
i=0
for d in "${results[@]}"; do
  for p in "${results[@]}"; do
    for f in "${flags[@]}"; do
      i=$((i + 1))
      want=1
      if grep -qxF "$d|$p|$f" <<<"$PASS_CELLS"; then want=0; fi
      _cell "$want" "T$i detect='${d:-<empty>}' plan='${p:-<empty>}' flag='${f:-<empty>}'" "$d" "$p" "$f"
    done
  done
done

# PASS output names all three inputs (operator readability; a silent green is
# not auditable).
out=$(bash "$VERDICT" success skipped false)
if [[ "$out" == *"PASS"* && "$out" == *"detect=success"* && "$out" == *"plan=skipped"* && "$out" == *"flag=false"* ]]; then
  _report "T-msg PASS output names detect, plan and flag" ok
else
  _report "T-msg PASS output names detect, plan and flag" fail "got '$out'"
fi

# FAIL output goes to stderr as an ::error:: annotation (CI surfaces it).
err=$(bash "$VERDICT" success failure true 2>&1 >/dev/null || true)
if [[ "$err" == *"::error::"* && "$err" == *"FAILED closed"* ]]; then
  _report "T-err FAIL emits an ::error:: annotation naming fail-closed" ok
else
  _report "T-err FAIL emits an ::error:: annotation" fail "got '$err'"
fi

# The flag-bound FAIL names the flag it saw (a guard typo vs a detect fault).
err=$(bash "$VERDICT" success skipped true 2>&1 >/dev/null || true)
if [[ "$err" == *"::error::"* && "$err" == *"flag=true"* ]]; then
  _report "T-flag (success,skipped,true) ::error:: names flag=true" ok
else
  _report "T-flag (success,skipped,true) ::error:: names flag=true" fail "got '$err'"
fi

# Near-miss inputs must NOT pass — a normalization "simplification"
# (case-folding, prefix match, whitespace trim) would green these while GitHub
# emitted something the allow-list never certified.
for near in "Success" "success " " success"; do
  i=$((i + 1))
  _cell 1 "T$i near-miss detect='${near}' plan='success' flag='true'" "$near" success true
done
for near in True FALSE "true " "false "; do
  i=$((i + 1)); _cell 1 "T$i near-miss flag='$near' plan='success'" success success "$near"
  i=$((i + 1)); _cell 1 "T$i near-miss flag='$near' plan='skipped'" success skipped "$near"
done

# Missing arguments, called DIRECTLY: `_cell` always passes three args, so
# argc 2 and argc 0 are only reachable here. A `${3-false}` default would green
# the argc-2 skipped row.
for argv in "success skipped" "success success" ""; do
  rc=0
  # shellcheck disable=SC2086  # word-splitting the argv string IS the point
  bash "$VERDICT" $argv >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq 1 ]]; then _report "T-argc '${argv:-<none>}' -> FAIL closed" ok
  else _report "T-argc '${argv:-<none>}' -> FAIL closed" fail "rc=$rc want 1"; fi
done

# D7: the skipped PASS arm says why it is green, with GITHUB_STEP_SUMMARY
# unset, empty (what `env -i` passes when the runner did not set it) and set.
sf=$(mktemp); trap 'rm -f "$sf"' EXIT
rc=0; out=$(env -u GITHUB_STEP_SUMMARY bash "$VERDICT" success skipped false 2>&1) || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"::notice::"* && "$out" != *"No such file"* ]]; then
  _report "T-d7 skipped arm: exit 0 + ::notice:: with GITHUB_STEP_SUMMARY unset" ok
else _report "T-d7 skipped arm with GITHUB_STEP_SUMMARY unset" fail "rc=$rc out=$out"; fi
rc=0; out=$(GITHUB_STEP_SUMMARY="" bash "$VERDICT" success skipped false 2>&1) || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"::notice::"* && "$out" != *"No such file"* ]]; then
  _report "T-d7b skipped arm: exit 0 + ::notice:: with GITHUB_STEP_SUMMARY empty" ok
else _report "T-d7b skipped arm with GITHUB_STEP_SUMMARY empty" fail "rc=$rc out=$out"; fi
rc=0; out=$(GITHUB_STEP_SUMMARY="$sf" bash "$VERDICT" success skipped false 2>&1) || rc=$?
if [[ "$rc" -eq 0 ]] && grep -q 'SKIPPED arm' "$sf"; then
  _report "T-d7c skipped arm writes the disclosure to \$GITHUB_STEP_SUMMARY" ok
else _report "T-d7c skipped arm writes the disclosure to \$GITHUB_STEP_SUMMARY" fail "rc=$rc summary: $(cat "$sf")"; fi
: >"$sf"
rc=0; out=$(GITHUB_STEP_SUMMARY="$sf" bash "$VERDICT" success success true 2>&1) || rc=$?
if [[ "$rc" -eq 0 && "$out" != *"::notice::"* && ! -s "$sf" ]]; then
  _report "T-d7d success arm emits no skipped-arm notice and writes no summary" ok
else _report "T-d7d success arm emits no skipped-arm notice" fail "rc=$rc out=$out"; fi

echo "=== $pass passed, $fail failed ==="
ran=$((pass + fail))
if [[ "$ran" -ne "$EXPECTED_TESTS" ]]; then
  echo "[FAIL] harness: ran $ran test(s), expected $EXPECTED_TESTS" >&2
  exit 1
fi
[[ "$fail" -eq 0 ]]
