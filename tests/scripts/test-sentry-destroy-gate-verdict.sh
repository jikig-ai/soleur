#!/usr/bin/env bash
# Tests for scripts/sentry-destroy-gate-verdict.sh — the fail-closed verdict of
# the `sentry-destroy-required` gate (#6589), called from the final `always()`
# step of the single collapsed job (#14320, ADR-032 2026-12-18 amendment).
#
# The verdict is an ALLOW-LIST over (detect step outcome, plan step outcome,
# changed flag), so the interesting coverage is the DENY side: every state that
# is not explicitly enumerated must fail closed. Exactly two cells pass:
# (success, success, true) and (success, skipped, false). The flag binding is the
# only defence against "nothing failed, nothing ran": a mistyped guard that skips
# the plan steps while the surface changed would otherwise go green.
#
# Mirrors tests/scripts/test-tenant-integration-gate-verdict.sh (#5585).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERDICT="$REPO_ROOT/scripts/sentry-destroy-gate-verdict.sh"
pass=0; fail=0
# H1b: an exact count, so a gutted suite (cells deleted) reds. Re-derive it by
# running the suite when a cell is added; never hand-compute it.
EXPECTED_TESTS=34

_report() {
  local label="$1" status="$2" detail="${3:-}"
  if [[ "$status" == "ok" ]]; then
    pass=$((pass + 1)); echo "[ok] $label"
  else
    fail=$((fail + 1)); echo "[FAIL] $label $detail" >&2
  fi
}

[[ -f "$VERDICT" ]] || { echo "ERROR: $VERDICT does not exist — RED phase expected this." >&2; exit 1; }

# _expect <want_rc> <label> <detect> <plan> <flag>
# Always passes THREE positional args, so a "missing flag" cell cannot be
# expressed through it: those cells call the script directly (argc rows below).
_expect() {
  local want="$1" label="$2" detect="${3-}" plan="${4-}" flag="${5-}"
  local rc=0
  bash "$VERDICT" "$detect" "$plan" "$flag" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq "$want" ]]; then
    _report "$label" ok
  else
    _report "$label" fail "got rc=$rc want rc=$want (detect='$detect' plan='$plan' flag='$flag')"
  fi
}

# ── H1 instrument canary ────────────────────────────────────────────────────
# A count floor cannot catch an `_expect` that ignores rc and always records a
# pass: every cell still increments `pass`. So drive `_expect` with a WRONG
# expectation in a subshell and require it to record exactly one failure. The
# canary reports with printf + exit, not through `_report`, so the one edit that
# disarms the helper cannot also disarm its detector.
_canary() { # <want_rc> <detect> <plan> <flag> -> "pass fail" of one isolated call
  ( pass=0; fail=0; _expect "$1" canary "$2" "$3" "$4" >/dev/null 2>&1; echo "$pass $fail" )
}
if [[ "$(_canary 0 success skipped true)" != "0 1" || "$(_canary 1 success success true)" != "0 1" ]]; then
  printf 'FATAL: H1 canary: _expect recorded a pass for a wrong expectation — the comparison helper is disarmed, or the script greens (success,skipped,true) / reds (success,success,true).\n' >&2
  exit 1
fi

# ── PASS branches (the only two) ────────────────────────────────────────────
# T1: the surface changed and the full-root plan ran green (destroys nothing, or
# the ack is pre-staged).
_expect 0 "T1 detect=success plan=success flag=true -> PASS" success success true
# T2: the surface did not change (unrelated PR, or a merge_group candidate) and
# the plan steps were skipped.
_expect 0 "T2 detect=success plan=skipped flag=false -> PASS (unrelated PR / merge_group)" success skipped false

# ── FLAG BINDING — each PASS arm is bound to its own flag value ─────────────
# T2b: the surface changed but the plan steps were skipped — a guard typo, the
# "nothing failed, nothing ran" case the binding exists for.
_expect 1 "T2b detect=success plan=skipped flag=true -> FAIL closed (plan skipped on a changed surface)" success skipped true
# T2c: the plan ran although the detect step said nothing changed.
_expect 1 "T2c detect=success plan=success flag=false -> FAIL closed (flag and plan disagree)" success success false
# T2d/T2e: the flag was never emitted.
_expect 1 "T2d detect=success plan=skipped flag=<empty> -> FAIL closed" success skipped ""
_expect 1 "T2e detect=success plan=success flag=<empty> -> FAIL closed" success success ""
# T2f: a future flag value.
_expect 1 "T2f detect=success plan=skipped flag=maybe -> FAIL closed (unknown flag)" success skipped maybe

# ── FAIL-CLOSED branches ────────────────────────────────────────────────────
# T3: the plan found an unacknowledged destroy. The whole point.
_expect 1 "T3 detect=success plan=failure flag=true -> FAIL (unacked destroy)" success failure true
# T4: a cancelled plan taught us nothing. Must not green.
_expect 1 "T4 detect=success plan=cancelled flag=true -> FAIL closed" success cancelled true
# T5: empty plan outcome — the step never resolved. This is the state a
# deny-list (`!= 'failure'`) would silently green, laundering "unknown" into
# "approved".
_expect 1 "T5 detect=success plan=<empty> flag=true -> FAIL closed (never-ran, not approved)" success "" true
# T6: the detect step failed -> we do not know whether the surface was touched.
_expect 1 "T6 detect=failure plan=success flag=true -> FAIL closed (path detection unknown)" failure success true
_expect 1 "T6b detect=failure plan=skipped flag=false -> FAIL closed" failure skipped false
# T7: the detect step cancelled.
_expect 1 "T7 detect=cancelled -> FAIL closed" cancelled success true
# T8: the detect step skipped — must not fail open (the DROP-1 fail-open class).
_expect 1 "T8 detect=skipped -> FAIL closed" skipped skipped false
# T9: every input empty (a step that never resolved).
_expect 1 "T9 detect=<empty> plan=<empty> flag=<empty> -> FAIL closed" "" "" ""
# T10: a future GitHub-added outcome string must not fail open.
_expect 1 "T10 unknown future outcome string -> FAIL closed" success "neutral" true

# ── Flag near-misses on both PASS arms ──────────────────────────────────────
# A normalization "simplification" (case-folding, whitespace trim) would green
# these while the detect step emitted something the allow-list never certified.
for near in True FALSE "true " "false "; do
  _expect 1 "T-near plan=success flag='$near' -> FAIL closed" success success "$near"
  _expect 1 "T-near plan=skipped flag='$near' -> FAIL closed" success skipped "$near"
done

# ── Missing arguments, called DIRECTLY (not through _expect) ────────────────
# `_expect` always passes three args, so a missing flag through it would equal
# "" and a `${3-false}` default would survive. These calls have argc 2 and 0.
t_argc_direct() {
  local rc=0
  bash "$VERDICT" success skipped >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq 1 ]]; then _report "T11 argc=2 (success skipped, no flag) -> FAIL closed" ok
  else _report "T11 argc=2 (success skipped, no flag) -> FAIL closed" fail "rc=$rc want 1 — a defaulted flag greens a skipped plan"; fi
  rc=0
  bash "$VERDICT" success success >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq 1 ]]; then _report "T11b argc=2 (success success, no flag) -> FAIL closed" ok
  else _report "T11b argc=2 (success success, no flag) -> FAIL closed" fail "rc=$rc want 1"; fi
  rc=0
  bash "$VERDICT" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq 1 ]]; then _report "T11c argc=0 (no arguments) -> FAIL closed" ok
  else _report "T11c argc=0 (no arguments) -> FAIL closed" fail "rc=$rc want 1"; fi
}
t_argc_direct

# ── The deny-list mutation ──────────────────────────────────────────────────
# Proves the allow-list is load-bearing: a `!= failure` implementation passes
# T1/T2/T3 and silently greens T4/T5. If this test ever goes vacuous, the
# guard has been rewritten as a deny-list.
t_allowlist_is_loadbearing() {
  local denylist_rc=0
  # Simulate the deny-list a well-meaning refactor would write.
  bash -c '
    detect="${1:-}"; plan="${2:-}"
    if [[ "$plan" != "failure" ]]; then exit 0; fi
    exit 1
  ' _ success "" >/dev/null 2>&1 || denylist_rc=$?
  local real_rc=0
  bash "$VERDICT" success "" true >/dev/null 2>&1 || real_rc=$?
  if [[ "$denylist_rc" -eq 0 && "$real_rc" -eq 1 ]]; then
    _report "T12 allow-list rejects the empty outcome a deny-list would green (non-vacuity)" ok
  else
    _report "T12 allow-list rejects the empty outcome a deny-list would green" fail \
      "denylist_rc=$denylist_rc (want 0) real_rc=$real_rc (want 1)"
  fi
}
t_allowlist_is_loadbearing

# The PASS message must name all three inputs so a CI reader can tell WHY it
# passed — "PASS" alone cannot distinguish "plan was green" from "plan never ran".
t_pass_message_names_inputs() {
  local out; out=$(bash "$VERDICT" success skipped false 2>&1)
  if [[ "$out" == *"detect=success"* && "$out" == *"plan=skipped"* && "$out" == *"flag=false"* ]]; then
    _report "T13 PASS message names detect, plan and flag" ok
  else
    _report "T13 PASS message names detect, plan and flag" fail "got: $out"
  fi
}
t_pass_message_names_inputs

# The flag-bound FAIL must say which flag it saw, or the operator cannot tell a
# guard typo (flag=true, plan skipped) from a detect fault.
t_fail_message_names_flag() {
  local err; err=$(bash "$VERDICT" success skipped true 2>&1 >/dev/null) || true
  if [[ "$err" == *"::error::"* && "$err" == *"flag=true"* ]]; then
    _report "T13b (success,skipped,true) ::error:: names flag=true" ok
  else
    _report "T13b (success,skipped,true) ::error:: names flag=true" fail "got: $err"
  fi
}
t_fail_message_names_flag

# ── D7: the skipped PASS arm says why it is green ───────────────────────────
# A fast-path green must carry a ::notice:: (and a step-summary line when the
# summary file is set), or it reads as a plan that ran. GITHUB_STEP_SUMMARY is
# passed through `env -i` as "" when the runner did not set it, so both unset
# and empty must still exit 0 with the notice and no write error.
t_skip_arm_notice() {
  local out rc
  sf=$(mktemp); trap 'rm -f "$sf"' EXIT
  rc=0; out=$(env -u GITHUB_STEP_SUMMARY bash "$VERDICT" success skipped false 2>&1) || rc=$?
  if [[ "$rc" -eq 0 && "$out" == *"::notice::"* && "$out" != *"No such file"* ]]; then
    _report "T14 skipped arm: exit 0 + ::notice:: with GITHUB_STEP_SUMMARY unset" ok
  else _report "T14 skipped arm with GITHUB_STEP_SUMMARY unset" fail "rc=$rc out=$out"; fi
  rc=0; out=$(GITHUB_STEP_SUMMARY="" bash "$VERDICT" success skipped false 2>&1) || rc=$?
  if [[ "$rc" -eq 0 && "$out" == *"::notice::"* && "$out" != *"No such file"* ]]; then
    _report "T14b skipped arm: exit 0 + ::notice:: with GITHUB_STEP_SUMMARY empty" ok
  else _report "T14b skipped arm with GITHUB_STEP_SUMMARY empty" fail "rc=$rc out=$out"; fi
  rc=0; out=$(GITHUB_STEP_SUMMARY="$sf" bash "$VERDICT" success skipped false 2>&1) || rc=$?
  if [[ "$rc" -eq 0 ]] && grep -q 'SKIPPED arm' "$sf"; then
    _report "T14c skipped arm writes the disclosure to \$GITHUB_STEP_SUMMARY" ok
  else _report "T14c skipped arm writes the disclosure to \$GITHUB_STEP_SUMMARY" fail "rc=$rc summary: $(cat "$sf")"; fi
  : >"$sf"
  rc=0; out=$(GITHUB_STEP_SUMMARY="$sf" bash "$VERDICT" success success true 2>&1) || rc=$?
  if [[ "$rc" -eq 0 && "$out" != *"::notice::"* && ! -s "$sf" ]]; then
    _report "T15 success arm emits no skipped-arm notice and writes no summary" ok
  else _report "T15 success arm emits no skipped-arm notice" fail "rc=$rc out=$out summary: $(cat "$sf")"; fi
  rm -f "$sf"
}
t_skip_arm_notice

echo "=== $pass passed, $fail failed ==="
ran=$((pass + fail))
if [[ "$ran" -ne "$EXPECTED_TESTS" ]]; then
  printf '[FAIL] harness: ran %d test(s), expected %d — the suite was gutted or grew without re-deriving the count\n' "$ran" "$EXPECTED_TESTS" >&2
  exit 1
fi
[[ "$fail" -eq 0 ]]
