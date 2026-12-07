#!/usr/bin/env bash
# inngest-gate-witness-classify.sh — token→action classifier for the #8080
# satisfiability witness arm in .github/workflows/scheduled-inngest-health.yml.
#
# WHY EXTRACTED. The verdict→action table must be drivable RED
# (apps/web-platform/infra/inngest-gate-witness-classify.test.sh): an inline
# `case` in a workflow `run:` block is untestable — the same idiom as
# scripts/inngest-dedicated-host-classify.sh.
#
# USAGE:
#   inngest-gate-witness-classify.sh <token> [cutover_flag]   → prints satisfy | refusal | suppressed
#   inngest-gate-witness-classify.sh --file-refusal <action> <streak>
#                                                             → prints true | false (#13660)
#   inngest-gate-witness-classify.sh --selftest               → prints "inngest-gate-witness-classify selftest: ok"
#
# <token> is the stdout verdict of `inngest_execute_registry_gate`
# (tests/scripts/lib/inngest-host-dark-gate.sh): `dark` or a refusal token.
# <cutover_flag> is the newest available INNGEST_CUTOVER_FLIP value — the
# gate's emit file `flag=`/`hb_flag=` field when present, else the newest
# probe row's `cutover_flag=`, else `unknown`.
#
# TABLE (CTO ruling 2026-11-01):
#   armed-class flag ({armed,flipping,flushed,done} via the lib's own
#     `_erg_flag_class` partition) OR token `flag_armed` → `suppressed`
#     (a cutover is in flight or done — the refusal is expected; the streak
#     is HELD, not incremented and not reset. `done` suppresses permanently:
#     self-retirement; a rollback re-arms the witness automatically).
#   `dark`                                             → `satisfy`  (streak := 0)
#   any refusal token, `host_serving` included         → `refusal`  (streak += 1)
#   ANY UNKNOWN TOKEN                                  → `refusal`  (fail-closed:
#     an unmappable verdict is a broken instrument, never a silent pass).
#
# Suppression is evaluated BEFORE the token table so an armed flag holds even
# a contradictory dark token (unreachable in practice — the gate refuses
# flag_armed before it can emit dark — but the rule reads cleanly).
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# INNGEST_HOST_DARK_GATE_LIB is the test-sandbox override, mirroring
# INNGEST_PROBE_ROW_LIB in the gate lib itself.
_IGW_LIB="${INNGEST_HOST_DARK_GATE_LIB:-$REPO_ROOT/tests/scripts/lib/inngest-host-dark-gate.sh}"
# shellcheck source=tests/scripts/lib/inngest-host-dark-gate.sh
source "$_IGW_LIB" 2>/dev/null || true

# #13660 (CTO rulings F6/R3): the refusal-FILING threshold. The witness step used to test
# `steps.witness.outputs.streak >= 8` inside the workflow `if:`, where it could not be unit-tested
# (the repo's gha-expr.py evaluator has no relational operators) and where it shared one `||` chain
# with the streak-STORAGE failures, so a storage failure filed under the refusal title. The decision
# boundary now lives here, where an off-by-one or string-vs-number bug reddens a table row.
IGW_REFUSAL_FILE_STREAK=8

# $1 = witness action, $2 = new streak. Prints exactly `true` or `false`, never a token: the filer
# tests `== 'true'`. A non-decimal streak is `false` (nothing measured, nothing to file).
inngest_gate_witness_file_refusal() {
  local action="${1:-}" streak="${2:-}"
  if [[ "$action" == "refusal" && "$streak" =~ ^[0-9]{1,9}$ ]] && (( 10#$streak >= IGW_REFUSAL_FILE_STREAK )); then
    echo "true"
  else
    echo "false"
  fi
}

# $1 = gate verdict token, $2 = newest cutover flag (may be empty/unknown)
inngest_gate_witness_classify() {
  local token="${1:-}" flag="${2:-}"
  if declare -F _erg_flag_class >/dev/null 2>&1; then
    [[ "$(_erg_flag_class "$flag")" == "armed" ]] && { echo "suppressed"; return 0; }
  else
    # The lib did not load: the flag partition cannot be evaluated, so nothing
    # may suppress — fail closed to refusal (a broken instrument files, never
    # reads as satisfy).
    echo "refusal"; return 0
  fi
  case "$token" in
    dark)             echo "satisfy" ;;
    flag_armed)       echo "suppressed" ;;
    # The lib's refusal vocabulary, spelled out token-by-token so the suite's
    # `_ihdg_verdict` census pins an arm for every literal the lib can emit —
    # an added lib token lands UNLISTED and the census reddens.
    # #12742 (CTO ruling 2026-11-17): `stale_schema` stays `refusal` DELIBERATELY. The witness
    # measures execute-gate satisfiability, not host darkness — and during the schema-10
    # merge→owner-replace window the gate IS unsatisfiable by design. Mapping the token to
    # alive/not-dark (`suppressed`/`satisfy`) would forgive a STUCK replace past the
    # 2026-12-10 ledger limit (ledger row 6; the 2026-11-20 one is superseded). The accepted
    # cost of keeping that alarm armed: once the refusal streak reaches 8 (~2h of 15-minute
    # runs) scheduled-inngest-health.yml files one deduped action-required issue, then comments
    # on that open issue on EVERY further refusing run until the replace clears the streak.
    unreadable|silent|wrong_host|stale_row|stale_schema|host_serving|flag_unreadable|fsm_unreadable|fsm_silent)
                      echo "refusal" ;;
    *)                echo "refusal" ;;
  esac
}

case "${1:-}" in
  --selftest)
    ok=1
    [[ "$(inngest_gate_witness_classify dark aborted)" == "satisfy" ]] || ok=0
    [[ "$(inngest_gate_witness_classify stale_row rolled-back)" == "refusal" ]] || ok=0
    [[ "$(inngest_gate_witness_classify stale_row armed)" == "suppressed" ]] || ok=0
    [[ "$(inngest_gate_witness_classify flag_armed rolled-back)" == "suppressed" ]] || ok=0
    [[ "$(inngest_gate_witness_classify not_a_token aborted)" == "refusal" ]] || ok=0
    [[ "$(inngest_gate_witness_file_refusal refusal 8)" == "true" ]] || ok=0
    [[ "$(inngest_gate_witness_file_refusal refusal 7)" == "false" ]] || ok=0
    [[ "$(inngest_gate_witness_file_refusal suppressed 12)" == "false" ]] || ok=0
    [[ "$(inngest_gate_witness_file_refusal refusal '')" == "false" ]] || ok=0
    # The output is a boolean, never a token (a token would silence the `== 'true'` filer).
    for _a in refusal suppressed satisfy x; do
      for _s in 0 8 9 '' x; do
        [[ "$(inngest_gate_witness_file_refusal "$_a" "$_s")" =~ ^(true|false)$ ]] || ok=0
      done
    done
    if [[ "$ok" -eq 1 ]]; then
      echo "inngest-gate-witness-classify selftest: ok"
      exit 0
    fi
    echo "inngest-gate-witness-classify selftest: FAILED" >&2
    exit 1
    ;;
  # Dispatched BEFORE the `*)` token arm: there, `--file-refusal` would be classified as an
  # unknown token and print `refusal`, and the `== 'true'` filer would never fire.
  --file-refusal)
    inngest_gate_witness_file_refusal "${2:-}" "${3:-}"
    ;;
  "")
    echo "usage: $0 <token> [cutover_flag] | --file-refusal <action> <streak> | --selftest" >&2
    exit 2
    ;;
  *)
    inngest_gate_witness_classify "$1" "${2:-}"
    ;;
esac
