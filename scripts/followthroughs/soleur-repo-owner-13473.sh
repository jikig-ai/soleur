#!/usr/bin/env bash
# Follow-through probe for SOLEUR_REPO_OWNER Wave 1 cutover activation (Ref #13471, #13473, #13478).
#
# Why this exists (wg-pm-class-followthrough-for-operator-dogfood): PR-A3 (#13471) adds
# process.env.SOLEUR_REPO_OWNER reads across apps/web-platform/server/ defaulting to "jikig-ai"
# without writing SOLEUR_REPO_OWNER=soleur-ai into Doppler soleur/prd yet. The Doppler flip and
# container restart execute during Wave 1 cutover (#13473).
#
# NOTIFY-ONLY probe: scheduled-followthrough-sweeper.yml holds zero Doppler soleur/prd read
# credentials, so this probe cannot read live Doppler state or prove web-1/web-2 restarted on
# SOLEUR_REPO_OWNER=soleur-ai. It never exits 0 (would auto-close without Doppler proof) or 1
# (reads as FAIL / reopens). An EXIT trap remaps any unexpected exit status to 3.
#
# Exit semantics (scripts/sweep-followthroughs.sh):
#   2  = NOT YET           Wave 1 tracker #13473 is still OPEN and soleur-ai/soleur is not live
#   5  = ACTION REQUIRED   #13473 is CLOSED or soleur-ai/soleur is live — verify Doppler
#                          soleur/prd SOLEUR_REPO_OWNER=soleur-ai + web container restart,
#                          then close this tracker and remove its follow-through label
#   3  = CANNOT ESTABLISH  GH_TOKEN unset or GitHub read failed / returned unexpected shape
#   78 = REFUSED           xtrace enabled while GH_TOKEN is set (#7797)
#
# CREDENTIAL POSTURE: GH_TOKEN (ephemeral GITHUB_TOKEN declared via the tracker directive's
# secrets=GH_TOKEN) for read-only `gh issue view 13473` and `gh api repos/soleur-ai/soleur`.
# Zero Doppler credentials, zero Sentry credentials, zero git network calls.
#
# RETIREMENT: tracked under #13477 (post-soak retirement). Once SOLEUR_REPO_OWNER=soleur-ai is
# verified live on web-1/web-2, close the dedicated follow-through tracker AND remove its
# `follow-through` label, then delete this file and scripts/followthroughs/soleur-repo-owner-13473.test.sh,
# remove the run_suite line from scripts/test-all.sh, regenerate scripts/suite-shard-legs.tsv and
# scripts/suite-durations.tsv via `python3 scripts/regenerate-shard-manifest.py --incremental --write`,
# and re-census with `git grep soleur-repo-owner-13473`.

set -uo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797) — must sit directly below `set` (Rule A).
case "$-" in
  *x*)
    if [[ -n "${GH_TOKEN:+x}" ]]; then
      printf '[FATAL] refusing to run under xtrace: probe holds GH_TOKEN (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
target_err=""
# shellcheck disable=SC2329  # invoked via EXIT trap
_on_exit() {
  local rc=$?
  [[ -n "${target_err:-}" ]] && rm -f "$target_err"
  case "$rc" in
    2|3|5|78) ;;
    *) echo "CANNOT ESTABLISH: unexpected exit status $rc"; exit 3 ;;
  esac
}
trap _on_exit EXIT

cannot() {
  echo "CANNOT ESTABLISH: $1"
  exit 3
}

[[ -n "${GH_TOKEN:-}" ]] || cannot "GH_TOKEN is not set (declare secrets=GH_TOKEN in the directive)"

# Resolve active owner/repo from checkout origin (works before and after jikig-ai -> soleur-ai transfer).
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || cannot "could not resolve repo root"
HELPER_FILE="${REPO_ROOT}/apps/web-platform/server/github/soleur-repo-owner.ts"
[[ -r "$HELPER_FILE" ]] || cannot "apps/web-platform/server/github/soleur-repo-owner.ts is missing from checkout"

origin_url="$(git -C "$REPO_ROOT" remote get-url origin 2>/dev/null || true)"
origin_url="${origin_url%/}"
REPO="jikig-ai/soleur"
if [[ "$origin_url" =~ github\.com(:[0-9]+)?[:/]([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)$ ]]; then
  REPO="${BASH_REMATCH[2]%.git}"
fi

# Arm 1: Wave 1 cutover issue #13473 state.
issue_state=""
issue_rc=0
issue_state="$(timeout 30 gh issue view 13473 --repo "$REPO" --json state --jq '.state' 2>/dev/null)" || issue_rc=$?
(( issue_rc == 0 )) || cannot "failed to read #13473 state from ${REPO} (rc=${issue_rc})"
case "$issue_state" in
  OPEN|CLOSED) ;;
  *) cannot "unexpected #13473 state (want OPEN or CLOSED)" ;;
esac

# Arm 2: Is soleur-ai/soleur live yet? Distinguish 404 (not transferred) from auth/network errors.
target_err="$(mktemp)" || cannot "failed to allocate temp file"
target_rc=0
target_name="$(timeout 30 gh api repos/soleur-ai/soleur --jq '.full_name' 2>"$target_err")" || target_rc=$?
target_err_txt="$(cat "$target_err" 2>/dev/null || true)"

target_live=0
if (( target_rc == 0 )) && [[ "$target_name" == "soleur-ai/soleur" ]]; then
  target_live=1
elif (( target_rc != 0 )) && grep -qE 'HTTP 404\b' <<<"$target_err_txt"; then
  target_live=0
else
  cannot "failed to probe repos/soleur-ai/soleur (rc=${target_rc})"
fi

if [[ "$issue_state" == "CLOSED" ]] || (( target_live == 1 )); then
  echo "ACTION REQUIRED: Wave 1 cutover signal fired (#13473=${issue_state}, soleur-ai/soleur_live=${target_live})."
  echo "1. Confirm SOLEUR_REPO_OWNER=soleur-ai is set in Doppler soleur/prd."
  echo "2. Confirm web-1 and web-2 restarted so module-load REPO_OWNER/PROBE_ISSUE_OWNER picked up soleur-ai."
  echo "3. Verify post-cutover cron/probe runs target soleur-ai/soleur cleanly."
  echo "4. Close this dedicated follow-through tracker and remove its follow-through label (retire probe in #13477)."
  exit 5
fi

echo "NOT YET: Wave 1 cutover #13473 is still OPEN and soleur-ai/soleur is not live; SOLEUR_REPO_OWNER stays on default jikig-ai."
exit 2
