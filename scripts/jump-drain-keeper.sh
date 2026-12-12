#!/usr/bin/env bash
# jump-drain-keeper.sh (#12867 J-b2, R13, ADR-327): keep the standby jump-drain PR (J-c / J-e) current on main
# while local.jump_holder == "bastion".
#
#   bash scripts/jump-drain-keeper.sh [--jc-pr <number>] [--repo <owner/repo>]
#
# Environment:
#   APP_GH_TOKEN    soleur-infra App installation token (contents:write, pull_requests:write) used for
#                   `gh pr update-branch` so PR checks trigger on the updated head.
#   ISSUE_GH_TOKEN  GITHUB_TOKEN (issues:write, pull-requests:read) used for PR reads and opening/updating
#                   the single deduplicated `action-required` issue on failure.
#   JDK_ROOT        (test seam, only when JDK_TEST=1) override repo root.
#
# Output (stdout):
#   SOLEUR_JUMP_DRAIN_KEEPER status=inert holder=<h>
#   SOLEUR_JUMP_DRAIN_KEEPER status=ok pr=<n> action=<updated|already_up_to_date>
#   SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=<conflict|empty_diff|red_checks|missing_pr|unreadable> pr=<n|none> detail=<...>
#
# Exit codes: 0 inert or ok; 1 failure (deduplicated action-required issue opened/updated); 2 usage.
set -uo pipefail
export LC_ALL=C

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
if [[ "${JDK_TEST:-}" == 1 && -n "${JDK_ROOT:-}" ]]; then
  ROOT="$JDK_ROOT"
fi

REPO="${GITHUB_REPOSITORY:-jikig-ai/soleur}"
JC_PR=""
DRAIN_TARGET='web-1'
DRAIN_BRANCH_RE='^feat-12867-jump-[ce]-drain$'
DEDUPE_MARKER='<!-- soleur:jump-drain-keeper -->'

while [[ $# -gt 0 ]]; do
  case "$1" in
    --jc-pr)
      [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]] || { echo "usage: $0 [--jc-pr <number>] [--repo <owner/repo>]" >&2; exit 2; }
      JC_PR="$2"; shift 2 ;;
    --repo)
      [[ $# -ge 2 && -n "$2" ]] || { echo "usage: $0 [--jc-pr <number>] [--repo <owner/repo>]" >&2; exit 2; }
      REPO="$2"; shift 2 ;;
    --help|-h)
      echo "usage: $0 [--jc-pr <number>] [--repo <owner/repo>]"
      exit 0 ;;
    *)
      echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

# shellcheck source=scripts/lib/jump-holder.sh
source "$ROOT/scripts/lib/jump-holder.sh" || {
  echo "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=unreadable pr=none detail=jump-holder-lib-missing"
  exit 1
}

HOLDER="$(jump_holder_committed "$ROOT" 2>/dev/null)" || {
  echo "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=unreadable pr=none detail=jump-holder-unreadable"
  exit 1
}

if [[ "$HOLDER" != "bastion" ]]; then
  echo "SOLEUR_JUMP_DRAIN_KEEPER status=inert holder=${HOLDER}"
  exit 0
fi

READ_TOKEN="${ISSUE_GH_TOKEN:-${GH_TOKEN:-}}"
WRITE_TOKEN="${APP_GH_TOKEN:-}"
RUN_URL="${KEEPER_RUN_URL:-unavailable}"

notify_failure() { # <reason> <pr-or-none> <detail>
  local reason="$1" pr="$2" detail="$3"
  local existing_num body
  body="$(cat <<EOF
${DEDUPE_MARKER}
Jump-drain keeper failure on \`main\` while \`local.jump_holder = "bastion"\` (Ref #12867, ADR-327 R13).

- **Reason:** \`${reason}\`
- **Drain PR:** ${pr}
- **Detail:** ${detail}
- **Workflow run:** ${RUN_URL}

Per ADR-327 R9/R13, no #12867 merge or F7 dispatch may proceed until the standby drain PR is open on \`main\`, its diff sets \`local.jump_holder\` back to \`${DRAIN_TARGET}\`, and its checks are green.
EOF
)"
  if [[ -n "$READ_TOKEN" ]]; then
    existing_num="$(GH_TOKEN="$READ_TOKEN" gh api "repos/${REPO}/issues?state=open&labels=action-required&per_page=100" \
      --jq '.[] | select(.pull_request == null) | select((.body // "") | contains("<!-- soleur:jump-drain-keeper -->")) | .number' 2>/dev/null | head -n 1 || true)"
    if [[ "$existing_num" =~ ^[0-9]+$ ]]; then
      GH_TOKEN="$READ_TOKEN" gh issue comment "$existing_num" --repo "$REPO" --body "$body" >/dev/null 2>&1 || true
    else
      GH_TOKEN="$READ_TOKEN" gh issue create --repo "$REPO" \
        --title "action-required: jump-drain PR keeper failed (${reason}) while bastion holds SSH jump" \
        --label "action-required,domain/engineering" \
        --body "$body" >/dev/null 2>&1 || true
    fi
  fi
  echo "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=${reason} pr=${pr} detail=${detail}"
  exit 1
}

if [[ -z "$READ_TOKEN" || -z "$WRITE_TOKEN" ]]; then
  notify_failure "unreadable" "${JC_PR:-none}" "missing-required-tokens"
fi

# 1. Locate the standby drain PR if not explicitly passed.
if [[ -z "$JC_PR" ]]; then
  PR_LIST="$(GH_TOKEN="$READ_TOKEN" gh pr list --repo "$REPO" --state open --limit 50 --json number,headRefName,baseRefName 2>/dev/null)" || \
    notify_failure "unreadable" "none" "pr-list-failed"
  JC_PR="$(jq -r --arg re "$DRAIN_BRANCH_RE" '[.[] | select(.headRefName | test($re))] | sort_by(.number) | last | .number // empty' <<< "$PR_LIST" 2>/dev/null || true)"
  [[ "$JC_PR" =~ ^[0-9]+$ ]] || notify_failure "missing_pr" "none" "no-open-jump-drain-pr"
fi

# 2. Inspect PR metadata: state, base branch, mergeability, status checks.
PR_JSON="$(GH_TOKEN="$READ_TOKEN" gh pr view "$JC_PR" --repo "$REPO" --json state,baseRefName,headRefName,mergeable,isDraft,statusCheckRollup 2>/dev/null)" || \
  notify_failure "unreadable" "$JC_PR" "pr-view-failed"

PR_STATE="$(jq -r '.state // empty' <<< "$PR_JSON")"
PR_BASE="$(jq -r '.baseRefName // empty' <<< "$PR_JSON")"
PR_MERGEABLE="$(jq -r '.mergeable // empty' <<< "$PR_JSON")"

if [[ "$PR_STATE" != "OPEN" ]]; then
  notify_failure "missing_pr" "$JC_PR" "pr-state-${PR_STATE:-unknown}"
fi

if [[ "$PR_BASE" != "main" ]]; then
  notify_failure "conflict" "$JC_PR" "base-is-${PR_BASE:-unknown}-not-main"
fi

# 3. Verify diff against main sets local.jump_holder back to web-1.
TUNNEL_PATCH="$(GH_TOKEN="$READ_TOKEN" gh api --paginate "repos/${REPO}/pulls/${JC_PR}/files?per_page=100" \
  --jq '.[] | select(.filename == "apps/web-platform/infra/tunnel.tf") | (.patch // "")' 2>/dev/null)" || \
  notify_failure "unreadable" "$JC_PR" "pr-files-unreadable"

if ! grep -qE "^\+  jump_holder[[:space:]]*=[[:space:]]*\"${DRAIN_TARGET}\"[[:space:]]*$" <<< "$TUNNEL_PATCH"; then
  notify_failure "empty_diff" "$JC_PR" "tunnel-tf-diff-does-not-set-${DRAIN_TARGET}"
fi

# 4. Check for red checks on the drain PR.
RED_CHECKS="$(jq -r '
  [(.statusCheckRollup // [])[]
   | select((.conclusion // .state // "") as $c
     | ($c == "FAILURE" or $c == "ERROR" or $c == "TIMED_OUT" or $c == "CANCELLED" or $c == "ACTION_REQUIRED" or $c == "STARTUP_FAILURE"))
   | (.name // .context // "unnamed")] | join(",")' <<< "$PR_JSON" 2>/dev/null || true)"

if [[ -n "$RED_CHECKS" ]]; then
  notify_failure "red_checks" "$JC_PR" "red:${RED_CHECKS}"
fi

if [[ "$PR_MERGEABLE" == "CONFLICTING" ]]; then
  notify_failure "conflict" "$JC_PR" "pr-mergeable-conflicting"
fi

# 5. Update the drain PR branch via the App token so PR checks trigger on the updated head.
UPD_OUT=""
UPD_RC=0
UPD_OUT="$(GH_TOKEN="$WRITE_TOKEN" gh pr update-branch "$JC_PR" --repo "$REPO" 2>&1)" || UPD_RC=$?
if [[ "$UPD_RC" -ne 0 ]]; then
  if grep -qiE 'already up[- ]to[- ]date|not behind' <<< "$UPD_OUT"; then
    echo "SOLEUR_JUMP_DRAIN_KEEPER status=ok pr=${JC_PR} action=already_up_to_date"
    exit 0
  fi
  notify_failure "conflict" "$JC_PR" "update-branch-rc-${UPD_RC}"
fi

echo "SOLEUR_JUMP_DRAIN_KEEPER status=ok pr=${JC_PR} action=updated"
exit 0
