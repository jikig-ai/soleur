#!/usr/bin/env bash
# vendor-pin-gate-verdict.sh — fail-closed verdict for the
# `vendor-pin-required` gate (#8203). Since #14320 the gate is ONE job
# (ADR-032 2026-12-18 amendment): a detect step (`id: filter`), the flag-guarded
# upstream-blob verification step (`id: gate`), and a final `if: always()` step
# that calls this script.
#
# Usage: vendor-pin-gate-verdict.sh <detect_outcome> <verify_outcome> <vendor_flag>
#   where the first two args are GitHub Actions `steps.<id>.outcome` values
#   (success | failure | cancelled | skipped | "") of the detect step and the
#   verification step, and the third is steps.filter.outputs.vendor
#   ('true' | 'false' | "").
#
# Exit 0 (gate SUCCESS) for EXACTLY two cells:
#   - (success, success, true):  vendored-surface diff (or a push/dispatch run),
#     every NOTICE upstream-blob-sha resolved upstream.
#   - (success, skipped, false): the detect step positively declared the
#     vendored surface untouched (an unrelated PR, or a merge_group candidate
#     whose authoritative run already passed pre-queue).
# Exit 1 (gate FAILURE) for everything else. This is an ALLOW-LIST: any
# unenumerated state — a failed/cancelled/skipped/empty detect (the DROP-1
# fail-open class), a failed/cancelled/empty verification, an empty, missing or
# unknown flag, a flag that disagrees with the verification outcome, or a
# future GitHub-added outcome string — fails closed.
#
# FLAG BINDING. Both pass arms are bound to the detect step's declared flag.
# verify=skipped with vendor='true' or vendor='' means the verification skipped
# while detection said the vendored surface WAS touched (or said nothing at
# all — a detect step that exits before writing $GITHUB_OUTPUT produces
# detect=success + empty flag + verify skipped = green on an unchecked vendored
# diff without this binding). verify=success with vendor!='true' means the guard
# and the flag disagree. Both fail closed.
#
# WHY AN ALLOW-LIST AND NOT `!= 'failure'`. A deny-list greens on `cancelled`
# and on the empty string — the outcome of a step that never resolved. This
# gate's entire purpose is to refuse a vendored-tree diff whose NOTICE pin was
# never verified against upstream; a gate that greens when it did not run is
# worse than no gate, because it launders "unknown" into "approved".
#
# Runs under `env -i PATH HOME GITHUB_STEP_SUMMARY` in the workflow, and treats
# an empty GITHUB_STEP_SUMMARY as unset. Unit-tested by
# tests/scripts/test-vendor-pin-gate-verdict.sh. Mirrors
# scripts/tenant-integration-gate-verdict.sh (#5585) and
# scripts/sentry-destroy-gate-verdict.sh (#6589).
set -uo pipefail

detect="${1:-}"
verify="${2:-}"
vendor_flag="${3:-}"

if [[ "$detect" == "success" && "$verify" == "success" && "$vendor_flag" == "true" ]]; then
  echo "vendor-pin gate: PASS (detect=$detect, verify=$verify, flag=$vendor_flag)"
  exit 0
fi

if [[ "$detect" == "success" && "$verify" == "skipped" && "$vendor_flag" == "false" ]]; then
  echo "vendor-pin gate: PASS (detect=$detect, verify=$verify, flag=$vendor_flag)"
  # The two PASS arms are NOT the same evidence, and the check reports the same
  # green for both. On the `skipped` arm nothing was verified against this tree
  # — the detect step emitted vendor=false, so the upstream-blob verification
  # never ran. Say so, in the annotation and in the job summary, rather than
  # letting a green check imply a verification that executed. (Widening the
  # detect anchors to everything is deliberately NOT the fix: a required check's
  # anchors must cover the verified surface, not the whole repo, or every PR
  # pays for an upstream-network verification it cannot fail.)
  skipped_msg="vendor-pin-required PASSED on the SKIPPED arm: the NOTICE upstream-blob verification did NOT execute against this tree (the detect step emitted vendor=false — no vendored-surface path in the diff, or a merge_group candidate). The green asserts nothing about upstream blob SHAs on this PR."
  echo "::notice::$skipped_msg"
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    printf '%s\n' "- :warning: $skipped_msg" >>"$GITHUB_STEP_SUMMARY"
  fi
  exit 0
fi

if [[ "$detect" == "success" && "$verify" == "skipped" ]]; then
  echo "::error::vendor-pin gate FAILED closed: the upstream-blob verification was SKIPPED but the detect step declared flag=${vendor_flag:-<empty>} (expected 'false'). A skipped verification without a positive 'no vendored surface' declaration asserts nothing about this tree — the gate cannot pass. flag=true with verify=skipped means the verification step's guard skipped it on a changed surface (check the step guard)." >&2
  exit 1
fi

# Cancellation arm (#7055, rewritten #14320) -- DIAGNOSTIC ONLY, the verdict
# is unchanged. The verification no longer holds a concurrency group, so an
# eviction cannot cancel it; what remains is a manual cancel, the superseded-run
# reaper (cancel-superseded-pr-runs.yml), or runner loss. It still FAILS
# CLOSED, because the detect step said this tree touches the vendored surface
# and the verification never completed against it -- greening that would be a
# fail-open on the #8181 path+commit+blob binding.
if [[ "$detect" == "success" && "$verify" == "cancelled" ]]; then
  echo "::error::vendor-pin gate FAILED closed: the upstream-blob verification was CANCELLED before it could report (detect=success, verify=cancelled, flag=${vendor_flag:-<empty>}). OBSERVED, not diagnosed -- this gate receives two step outcomes and cannot tell WHY the verification was cancelled: cancelled: manual cancel, superseded-run reaper, or runner loss. Check the run timeline to tell them apart. Either way nothing was verified against this tree, so the gate cannot pass. 'Re-run failed jobs' clears a one-off; if it recurs on every attempt, the run timeline is where to look." >&2
  exit 1
fi

echo "::error::vendor-pin gate FAILED closed (detect=${detect:-<empty>}, verify=${verify:-<empty>}, flag=${vendor_flag:-<empty>}). The required check passes only when the detect step succeeds AND either flag=true with the upstream-blob verification success, or flag=false with it skipped. Re-run the failed job, or inspect the vendor-pin-verify run for this ref to find which step went red." >&2
exit 1
