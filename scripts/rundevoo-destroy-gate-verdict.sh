#!/usr/bin/env bash
# rundevoo-destroy-gate-verdict.sh — fail-closed verdict for the
# `rundevoo-destroy-required` gate (#12971). Mirrors
# scripts/sentry-destroy-gate-verdict.sh (#6589). Since #14320 the gate is ONE
# job (ADR-032 2026-12-18 amendment): a detect step (`id: filter`), flag-guarded
# plan steps ending in `id: gate`, and a final `if: always()` step that calls
# this script.
#
# Usage: rundevoo-destroy-gate-verdict.sh <detect_outcome> <plan_outcome> <changed_flag>
#   where the first two args are GitHub Actions `steps.<id>.outcome` values
#   (success | failure | cancelled | skipped | "") of the detect step and the
#   last plan step, and the third is steps.filter.outputs.rundevoo
#   ('true' | 'false' | "").
#
# Exit 0 (gate SUCCESS) for EXACTLY two cells:
#   - (success, success, true):  the PR touches infra/rundevoo-run/** (or the
#     gate's own files) and the full-root plan ran green (destroys nothing, or a
#     pre-staged [ack-destroy]).
#   - (success, skipped, false): the surface did not change (an unrelated PR, or
#     a merge_group candidate whose authoritative plan already ran pre-queue).
#     A ::notice:: and a step-summary line say the plan did not run.
# Exit 1 (gate FAILURE) for everything else. This is an ALLOW-LIST: any
# unenumerated state — a failed/cancelled/skipped/empty detect, a
# failed/cancelled/empty plan, an empty, missing or unknown flag, a flag that
# disagrees with the plan outcome, or a future GitHub-added outcome string —
# fails closed.
#
# WHY THE FLAG BINDING. In one job the native conclusion already reds on any
# failed or cancelled step. What it cannot see is "nothing failed, nothing ran":
# a mistyped guard expression or detect output that skips the plan steps while
# the surface changed. (success, skipped, true) is exactly that, and it fails.
#
# WHY AN ALLOW-LIST AND NOT `!= 'failure'`. A deny-list greens on `cancelled`
# and on the empty string — the outcome of a step that never resolved. This
# gate's entire purpose is to refuse a destroy nobody acknowledged; a gate that
# greens when it did not run is worse than no gate, because it launders
# "unknown" into "approved".
#
# Runs under `env -i PATH HOME GITHUB_STEP_SUMMARY` in the workflow (the plan
# steps export the zone token and R2 keys to $GITHUB_ENV), so it reads nothing
# but its arguments and GITHUB_STEP_SUMMARY, and treats an empty
# GITHUB_STEP_SUMMARY as unset. Unit-tested by
# tests/scripts/test-rundevoo-destroy-gate-verdict.sh.
set -uo pipefail

detect="${1:-}"
plan="${2:-}"
flag="${3:-}"

if [[ "$detect" == "success" && "$plan" == "success" && "$flag" == "true" ]]; then
  echo "rundevoo-destroy gate: PASS (detect=$detect, plan=$plan, flag=$flag)"
  exit 0
fi

if [[ "$detect" == "success" && "$plan" == "skipped" && "$flag" == "false" ]]; then
  echo "rundevoo-destroy gate: PASS (detect=$detect, plan=$plan, flag=$flag)"
  skipped_msg="rundevoo-destroy-required PASSED on the SKIPPED arm: the full-root plan did NOT run against this tree (the detect step emitted rundevoo=false — no rundevoo-surface path in the diff, or a merge_group candidate). The green asserts nothing about destroys on this tree."
  echo "::notice::$skipped_msg"
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    printf '%s\n' "- :warning: $skipped_msg" >>"$GITHUB_STEP_SUMMARY"
  fi
  exit 0
fi

echo "::error::rundevoo-destroy gate FAILED closed (detect=${detect:-<empty>}, plan=${plan:-<empty>}, flag=${flag:-<empty>}). The required check passes only when the detect step succeeds AND either flag=true with the plan steps success, or flag=false with the plan steps skipped. flag=true with plan=skipped means the plan steps were skipped on a changed surface (check the step guards). A destroy that nobody acknowledged must never reach main: an unacked delete would orphan live rundevoo.run records." >&2
exit 1
