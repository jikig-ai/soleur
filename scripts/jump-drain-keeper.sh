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
#   SOLEUR_JUMP_DRAIN_KEEPER status=awaiting_initial_rebase holder=bastion prev_holder=<h>
#   SOLEUR_JUMP_DRAIN_KEEPER status=ok pr=<n> action=<updated|already_up_to_date>
#   SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=<conflict|empty_diff|red_checks|missing_pr|unreadable> pr=<n|none> detail=<...>
#
# Exit codes: 0 inert/awaiting_initial_rebase/ok; 1 failure (deduplicated action-required issue opened/updated);
# 2 usage; 78 xtrace refused with live token set (#7797).
set -uo pipefail
case "$-" in
  *x*)
    if [ -n "${APP_GH_TOKEN:+x}${GH_TOKEN:+x}${ISSUE_GH_TOKEN:+x}${READ_TOKEN:+x}${WRITE_TOKEN:+x}" ]; then
      printf '[FATAL] jump-drain-keeper: refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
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

if [[ ! "$REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
  echo "jump-drain-keeper: invalid --repo value (expected owner/repo)" >&2
  exit 2
fi
REPO_OWNER="${REPO%%/*}"
REPO_NAME="${REPO#*/}"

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

# On the initial flip push to main (HEAD switched from non-bastion -> bastion), J-c has not yet been rebuilt onto the
# squash via CTO R3 `git rebase --onto`; defer cleanly so we do not open a spurious action-required issue or merge-empty
# J-c's diff before the post-flip rebuild completes. Subsequent pushes and manual workflow_dispatch run the full check.
if [[ "${GITHUB_EVENT_NAME:-}" == "push" ]]; then
  PREV_DIR="$(mktemp -d /tmp/jdk-prev.XXXXXXXX)"
  trap 'rm -rf "${PREV_DIR:?}"' EXIT
  mkdir -p "$PREV_DIR/apps/web-platform/infra"
  if git -C "$ROOT" show HEAD~1:apps/web-platform/infra/tunnel.tf > "$PREV_DIR/apps/web-platform/infra/tunnel.tf" 2>/dev/null; then
    PREV_HOLDER="$(jump_holder_committed "$PREV_DIR" 2>/dev/null || true)"
    if [[ -n "$PREV_HOLDER" && "$PREV_HOLDER" != "bastion" ]]; then
      echo "SOLEUR_JUMP_DRAIN_KEEPER status=awaiting_initial_rebase holder=bastion prev_holder=${PREV_HOLDER}"
      exit 0
    fi
  fi
fi

READ_TOKEN="${ISSUE_GH_TOKEN:-${GH_TOKEN:-}}"
WRITE_TOKEN="${APP_GH_TOKEN:-}"
RUN_URL="${KEEPER_RUN_URL:-unavailable}"

# Sanitize untrusted tokens (PR branch names, check names, API error messages) so neither GitHub Actions
# workflow commands (`::...`) nor Markdown/newline injections can escape into stdout or the issue body.
sanitize_token() {
  printf '%s' "$1" \
    | tr '\r\n\t' '   ' \
    | sed -E 's/[^A-Za-z0-9 ._\/@+=,-]/_/g; s/ +/ /g; s/^ //; s/ $//' \
    | cut -c1-240
}

notify_failure() { # <reason> <pr-or-none> <detail>
  local reason pr detail existing_num body lookup_rc=0 esc_err=""
  reason="$(sanitize_token "$1")"
  pr="$(sanitize_token "$2")"
  detail="$(sanitize_token "$3")"
  body="$(cat <<EOF
${DEDUPE_MARKER}
Jump-drain keeper failure on \`main\` while \`local.jump_holder = "bastion"\` (Ref #12867, ADR-327 R13).

- **Reason:** \`${reason}\`
- **Drain PR:** \`${pr}\`
- **Detail:** \`${detail}\`
- **Workflow run:** ${RUN_URL}

Per ADR-327 R9/R13, no #12867 merge or F7 dispatch may proceed until the standby drain PR is open on \`main\`, its diff sets \`local.jump_holder\` back to \`${DRAIN_TARGET}\`, and its checks are green.
EOF
)"
  if [[ -n "$READ_TOKEN" ]]; then
    existing_num="$(GH_TOKEN="$READ_TOKEN" gh api --paginate "repos/${REPO}/issues?state=open&labels=action-required&per_page=100" \
      --jq '.[] | select(.pull_request == null) | select((.user.login == "github-actions[bot]" and .user.type == "Bot") or (.author_association | IN("OWNER", "MEMBER", "COLLABORATOR"))) | select((.body // "") | contains("<!-- soleur:jump-drain-keeper -->")) | .number' 2>&1)" || lookup_rc=$?
    if [[ "$lookup_rc" -ne 0 ]]; then
      echo "::error::jump_drain_keeper_escalation_failed lookup_rc=${lookup_rc} detail=$(sanitize_token "$existing_num")" >&2
    else
      existing_num="$(head -n 1 <<< "$existing_num")"
      if [[ "$existing_num" =~ ^[0-9]+$ ]]; then
        if ! esc_err="$(GH_TOKEN="$READ_TOKEN" gh issue comment "$existing_num" --repo "$REPO" --body "$body" 2>&1)"; then
          echo "::error::jump_drain_keeper_escalation_failed action=comment issue=${existing_num} detail=$(sanitize_token "$esc_err")" >&2
        fi
      else
        if ! esc_err="$(GH_TOKEN="$READ_TOKEN" gh issue create --repo "$REPO" \
          --title "action-required: jump-drain PR keeper failed (${reason}) while bastion holds SSH jump" \
          --label "action-required,domain/engineering" \
          --body "$body" 2>&1)"; then
          echo "::error::jump_drain_keeper_escalation_failed action=create detail=$(sanitize_token "$esc_err")" >&2
        fi
      fi
    fi
  else
    echo "::error::jump_drain_keeper_escalation_failed reason=no_read_token" >&2
  fi
  echo "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=${reason} pr=${pr} detail=${detail}"
  exit 1
}

if [[ -z "$READ_TOKEN" || -z "$WRITE_TOKEN" ]]; then
  notify_failure "unreadable" "${JC_PR:-none}" "missing-required-tokens"
fi

# 1. Locate the single same-repo standby drain PR on main if not explicitly passed.
if [[ -z "$JC_PR" ]]; then
  PR_LIST="$(GH_TOKEN="$READ_TOKEN" gh pr list --repo "$REPO" --state open --base main --limit 100 \
    --json number,headRefName,baseRefName,isCrossRepository,headRepository,headRepositoryOwner 2>/dev/null)" || \
    notify_failure "unreadable" "none" "pr-list-failed"
  MATCHED_PRS="$(jq -r --arg re "$DRAIN_BRANCH_RE" --arg owner "$REPO_OWNER" --arg name "$REPO_NAME" '
    [.[]
     | select(.isCrossRepository == false
       and .baseRefName == "main"
       and (.headRepositoryOwner.login // "") == $owner
       and (.headRepository.name // "") == $name
       and (.headRefName | test($re)))]
    | sort_by(.number)
    | map(.number) | @tsv' <<< "$PR_LIST" 2>/dev/null)" || \
    notify_failure "unreadable" "none" "pr-list-parse-failed"
  read -r -a MATCH_ARR <<< "$MATCHED_PRS"
  if [[ "${#MATCH_ARR[@]}" -eq 0 || -z "${MATCH_ARR[0]:-}" ]]; then
    notify_failure "missing_pr" "none" "no-open-jump-drain-pr"
  elif [[ "${#MATCH_ARR[@]}" -gt 1 ]]; then
    notify_failure "conflict" "none" "multiple-open-jump-drain-prs-${MATCHED_PRS//$'\t'/,}"
  fi
  JC_PR="${MATCH_ARR[0]}"
fi

# 2. Inspect PR metadata: same-repo ownership, branch name, state, draft, base branch, mergeability, status checks.
PR_JSON="$(GH_TOKEN="$READ_TOKEN" gh pr view "$JC_PR" --repo "$REPO" \
  --json state,baseRefName,headRefName,mergeable,isDraft,isCrossRepository,headRepository,headRepositoryOwner,statusCheckRollup 2>/dev/null)" || \
  notify_failure "unreadable" "$JC_PR" "pr-view-failed"

PR_STATE="$(jq -r '.state // empty' <<< "$PR_JSON" 2>/dev/null)" || notify_failure "unreadable" "$JC_PR" "pr-view-parse-failed"
PR_BASE="$(jq -r '.baseRefName // empty' <<< "$PR_JSON" 2>/dev/null)" || notify_failure "unreadable" "$JC_PR" "pr-view-parse-failed"
PR_HEAD="$(jq -r '.headRefName // empty' <<< "$PR_JSON" 2>/dev/null)" || notify_failure "unreadable" "$JC_PR" "pr-view-parse-failed"
PR_MERGEABLE="$(jq -r '.mergeable // empty' <<< "$PR_JSON" 2>/dev/null)" || notify_failure "unreadable" "$JC_PR" "pr-view-parse-failed"
PR_DRAFT="$(jq -r 'if has("isDraft") then (.isDraft | tostring) else "missing" end' <<< "$PR_JSON" 2>/dev/null)" || notify_failure "unreadable" "$JC_PR" "pr-view-parse-failed"
PR_CROSS="$(jq -r 'if has("isCrossRepository") then (.isCrossRepository | tostring) else "missing" end' <<< "$PR_JSON" 2>/dev/null)" || notify_failure "unreadable" "$JC_PR" "pr-view-parse-failed"
PR_HEAD_OWNER="$(jq -r '.headRepositoryOwner.login // empty' <<< "$PR_JSON" 2>/dev/null)" || notify_failure "unreadable" "$JC_PR" "pr-view-parse-failed"
PR_HEAD_REPO="$(jq -r '.headRepository.name // empty' <<< "$PR_JSON" 2>/dev/null)" || notify_failure "unreadable" "$JC_PR" "pr-view-parse-failed"

if [[ "$PR_STATE" != "OPEN" ]]; then
  notify_failure "missing_pr" "$JC_PR" "pr-state-${PR_STATE:-unknown}"
fi

if [[ "$PR_CROSS" != "false" || "$PR_HEAD_OWNER" != "$REPO_OWNER" || "$PR_HEAD_REPO" != "$REPO_NAME" ]]; then
  notify_failure "conflict" "$JC_PR" "untrusted-cross-repo-pr"
fi

if [[ ! "$PR_HEAD" =~ $DRAIN_BRANCH_RE ]]; then
  notify_failure "conflict" "$JC_PR" "unexpected-head-branch-${PR_HEAD:-unknown}"
fi

if [[ "$PR_BASE" != "main" ]]; then
  notify_failure "conflict" "$JC_PR" "base-is-${PR_BASE:-unknown}-not-main"
fi

if [[ "$PR_DRAFT" != "false" ]]; then
  notify_failure "red_checks" "$JC_PR" "pr-is-draft"
fi

# 3. Verify diff against main sets local.jump_holder back to web-1 (handles renames via previous_filename).
TUNNEL_PATCH="$(GH_TOKEN="$READ_TOKEN" gh api --paginate "repos/${REPO}/pulls/${JC_PR}/files?per_page=100" \
  --jq '.[] | select([.filename, (.previous_filename // empty)] | index("apps/web-platform/infra/tunnel.tf")) | (.patch // "")' 2>/dev/null)" || \
  notify_failure "unreadable" "$JC_PR" "pr-files-unreadable"

if ! grep -qE "^\+  jump_holder[[:space:]]*=[[:space:]]*\"${DRAIN_TARGET}\"[[:space:]]*$" <<< "$TUNNEL_PATCH"; then
  notify_failure "empty_diff" "$JC_PR" "tunnel-tf-diff-does-not-set-${DRAIN_TARGET}"
fi

# 4. Authoritative CI head verdict (plugins/soleur/scripts/ci-head-verdict.sh) plus fail-closed check-rollup allowlist
# (SUCCESS/NEUTRAL/SKIPPED completed, or in-flight status; empty rollup or any other conclusion including
# FAILURE/ERROR/TIMED_OUT/CANCELLED/ACTION_REQUIRED/STALE fails).
VERDICT_SCRIPT="$ROOT/plugins/soleur/scripts/ci-head-verdict.sh"
if [[ ! -r "$VERDICT_SCRIPT" ]]; then
  notify_failure "unreadable" "$JC_PR" "ci-head-verdict-missing"
fi
VERDICT_RC=0
VERDICT_LINE="$(GH_TOKEN="$READ_TOKEN" bash "$VERDICT_SCRIPT" verdict "$JC_PR" --repo "$REPO" 2>/dev/null | tail -n 1)" || VERDICT_RC=$?
VERDICT_STATE="$(sed -n 's/^SOLEUR_CI_HEAD_VERDICT state=\([^ ]*\) .*/\1/p' <<< "$VERDICT_LINE")"
VERDICT_REASON="$(sed -n 's/^SOLEUR_CI_HEAD_VERDICT .* reason=\([^ ]*\).*/\1/p' <<< "$VERDICT_LINE")"
if [[ "$VERDICT_RC" -ne 0 || -z "$VERDICT_STATE" ]]; then
  notify_failure "unreadable" "$JC_PR" "ci-verdict-rc-${VERDICT_RC}-${VERDICT_REASON:-unparseable}"
fi
case "$VERDICT_STATE" in
  full-decided|pending-full|n/a) ;;
  *)
    notify_failure "red_checks" "$JC_PR" "ci-verdict-${VERDICT_STATE}-${VERDICT_REASON:-unknown}"
    ;;
esac

CHECK_COUNT="$(jq -r '(.statusCheckRollup // []) | length' <<< "$PR_JSON" 2>/dev/null)" || \
  notify_failure "unreadable" "$JC_PR" "status-checks-unreadable"
if [[ ! "$CHECK_COUNT" =~ ^[0-9]+$ || "$CHECK_COUNT" -eq 0 ]]; then
  notify_failure "red_checks" "$JC_PR" "no-checks-reported"
fi

RED_CHECKS="$(jq -r '
  [(.statusCheckRollup // [])[]
   | (.conclusion // "" | ascii_upcase) as $con
   | (.status // .state // "" | ascii_upcase) as $st
   | select(
       if $con != "" then ($con | IN("SUCCESS", "NEUTRAL", "SKIPPED") | not)
       else ($st | IN("SUCCESS", "IN_PROGRESS", "QUEUED", "PENDING", "EXPECTED", "WAITING", "REQUESTED") | not)
       end
     )
   | (.name // .context // "unnamed")] | join(",")' <<< "$PR_JSON" 2>/dev/null)" || \
  notify_failure "unreadable" "$JC_PR" "status-checks-unreadable"

if [[ -n "$RED_CHECKS" ]]; then
  notify_failure "red_checks" "$JC_PR" "red-${RED_CHECKS}"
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
  notify_failure "conflict" "$JC_PR" "update-branch-rc-${UPD_RC}-$(sanitize_token "$UPD_OUT")"
fi

echo "SOLEUR_JUMP_DRAIN_KEEPER status=ok pr=${JC_PR} action=updated"
exit 0
