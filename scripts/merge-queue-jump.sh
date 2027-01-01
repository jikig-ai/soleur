#!/usr/bin/env bash
# merge-queue-jump.sh (#11678) — move an urgent PR to the head of the merge queue
# via GraphQL `enqueuePullRequest(jump: true)`, the deliberate middle tier between
# waiting serially and `gh pr merge --admin` (which bypasses every required check).
# See runbook: knowledge-base/engineering/operations/runbooks/merge-queue-jump.md.
#
# Behaviour contract (from the plan — do not loosen without CLO sign-off):
#   * --reason "<text>" is REQUIRED: it is the deliberate-act record and doubles
#     as the attribution comment body posted on the PR after a successful jump.
#   * Non-TTY invocation REQUIRES --yes; without it the script refuses (scripts in
#     this repo run headless from skills/agents — `read` on no stdin must never
#     silently proceed).
#   * expectedHeadOid is pinned to the PR's CURRENT headRefOid, re-read AFTER
#     confirmation and immediately before the mutation: a push in the
#     probe→confirm gap re-checks required checks on the moved head and pins
#     expectedHeadOid to it; a push after the re-probe stale-head rejects.
#   * A PR whose queue entry vanished because it MERGED exits 0, not error.
#   * Never-armed PRs are refused with a named reason; already-queued PRs
#     (isInMergeQueue == true) are refused upfront and post-confirm because
#     enqueuePullRequest(jump: true) rejects them (dequeue first per runbook);
#     armed-but-unqueued PRs with green required checks on HEAD jump straight
#     to the front of the queue.
#   * No dequeuePullRequest branch: a dequeue emits a removal event concurrent
#     watchers read as a real dequeue; the manual recipe lives in the runbook.
#
# Exit codes: 0 jumped (or already merged); 1 every refusal/failure;
#             3 the mutation succeeded but the attribution comment failed —
#               the jump IS live; record it by hand (see runbook).
#
# Auth: the operator's own `gh` auth (needs contents:write+pull-requests:write,
# i.e. the default `gh auth login` scopes — the same authority the web UI's
# "Jump the queue" toggle needs). Not a PAT issue — this is an interactive
# operator act, not workflow automation; if a workflow ever calls this, mint
# the soleur-infra App token per ADR-241/ADR-285, never GITHUB_TOKEN.

set -euo pipefail

die()  { echo "merge-queue-jump: $*" >&2; exit 1; }
note() { echo "merge-queue-jump: $*"; }

sanitize_err() {
  printf '%s' "${1:-}" \
    | LC_ALL=C tr '\n' ' ' \
    | LC_ALL=C tr -d '\000-\037\177' \
    | LC_ALL=C sed -e $'s/\xc2[\x80-\x9f]//g' -e $'s/\xe2\x80\xa8//g' -e $'s/\xe2\x80\xa9//g' \
    | LC_ALL=C cut -c1-300
}

extract_graphql_err() {
  local raw="${1:-}" msg=""
  msg="$(jq -r '
    if type == "object" and ((.errors // null) | type == "array") then
      [.errors[] | select(type == "object") | .message | select(type == "string" and length > 0)] | join("; ")
    else "" end
  ' <<<"$raw" 2>/dev/null)" || msg=""
  if [[ -z "$msg" ]]; then
    msg="$(jq -R -s -r '
      split("\n")
      | map(fromjson? | select(type == "object" and ((.errors // null) | type == "array")) | .errors[] | select(type == "object") | .message | select(type == "string" and length > 0))
      | join("; ")
    ' <<<"$raw" 2>/dev/null)" || msg=""
  fi
  if [[ -z "$msg" ]]; then
    msg="$raw"
  fi
  sanitize_err "$msg"
}

REQ_CHECKS_CACHE_BASE=""
REQ_CHECKS_CACHE_JSON=""

check_required_checks_green() {
  local base="$1" sha="$2"
  local enc="" rc=0 rules_raw="" runs_raw="" runs_proj="" status_raw="[]" err=""
  local req_json="" req_count=0 bad_json="" bad_list=""

  if [[ "$base" == "$REQ_CHECKS_CACHE_BASE" && -n "$REQ_CHECKS_CACHE_JSON" ]]; then
    req_json="$REQ_CHECKS_CACHE_JSON"
  else
    enc="$(jq -rn --arg b "$base" '$b|@uri')"
    rules_raw="$(timeout 60 gh api --paginate --slurp "repos/$OWNER/$NAME/rules/branches/$enc" 2>&1)" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      err="$(sanitize_err "$rules_raw")"
      die "reading required status checks for $base failed${err:+: $err}"
    fi
    if ! jq -e '
      type == "array"
      and all(.[]; type == "array" and all(.[]; type == "object" and (
        if .type == "required_status_checks" then
          (.parameters | type) == "object"
          and (.parameters.required_status_checks | type) == "array"
          and all(.parameters.required_status_checks[]; type == "object" and (.context | type) == "string")
        else true end
      )))
    ' <<<"$rules_raw" >/dev/null 2>&1; then
      err="$(sanitize_err "$rules_raw")"
      die "unparseable ruleset response for $base${err:+: $err}"
    fi

    rc=0
    req_json="$(jq -c '[.[] | .[] | select(.type == "required_status_checks") | .parameters.required_status_checks[] | {context, integration_id: (.integration_id // null)}] | unique_by([.context, .integration_id])' <<<"$rules_raw" 2>&1)" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      err="$(sanitize_err "$req_json")"
      die "extracting required status checks failed${err:+: $err}"
    fi
    req_count="$(jq 'length' <<<"$req_json")"
    if [[ "$req_count" -eq 0 ]]; then
      die "required status checks set for $base is empty or unreadable — refusing to jump"
    fi
    REQ_CHECKS_CACHE_BASE="$base"
    REQ_CHECKS_CACHE_JSON="$req_json"
  fi

  rc=0
  runs_raw="$(timeout 60 gh api --paginate --slurp "repos/$OWNER/$NAME/commits/$sha/check-runs?per_page=100&filter=all" 2>&1)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    err="$(sanitize_err "$runs_raw")"
    die "reading check runs for ${sha:0:10} failed${err:+: $err}"
  fi
  rc=0
  runs_proj="$(jq -c --arg sha "$sha" '
    if (type == "array" and all(.[]; type == "object" and (.check_runs | type) == "array")) then
      [ .[] | .check_runs[] | select(type == "object" and .head_sha == $sha)
        | {id, name, head_sha, status, conclusion, app: {id: .app.id}, check_suite: {id: .check_suite.id}} ]
    else
      error("invalid check-runs shape")
    end
  ' <<<"$runs_raw" 2>&1)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    err="$(sanitize_err "$runs_raw")"
    die "unparseable check-runs response for ${sha:0:10}${err:+: $err}"
  fi

  if jq -e --argjson req "$req_json" '
    . as $runs
    | any($req[]; .integration_id == null and (.context as $ctx | all($runs[]; .name != $ctx)))
  ' <<<"$runs_proj" >/dev/null 2>&1; then
    rc=0
    status_raw="$(timeout 60 gh api --paginate --slurp "repos/$OWNER/$NAME/commits/$sha/status?per_page=100" 2>&1)" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      err="$(sanitize_err "$status_raw")"
      die "reading commit status for ${sha:0:10} failed${err:+: $err}"
    fi
    if ! jq -e 'type == "array" and all(.[]; type == "object" and (.statuses | type) == "array")' <<<"$status_raw" >/dev/null 2>&1; then
      err="$(sanitize_err "$status_raw")"
      die "unparseable commit status response for ${sha:0:10}${err:+: $err}"
    fi
  fi

  rc=0
  bad_json="$(printf '%s\n%s\n' "$runs_proj" "$status_raw" | jq -cs --argjson req "$req_json" '
    .[0] as $runs
    | (.[1] | [ .[] | .statuses[] ]) as $statuses
    | ($runs | group_by([.name, .app.id, .check_suite.id]) | map(max_by(.id | tonumber))) as $latest
    | [ $req[] as $q
        | [ $runs[] | select(.name == $q.context and ($q.integration_id == null or .app.id == $q.integration_id)) ] as $c
        | if ($c | length) > 0 then
            ($c | max_by(.id | tonumber)) as $l
            | if $l.status == "completed" then
                if $l.conclusion == "success" then {k: "GREEN", n: $q.context}
                elif ($l.conclusion == "skipped" or $l.conclusion == "neutral") then
                  ([ $latest[] | select(.check_suite.id != null and .check_suite.id == $l.check_suite.id and .id != $l.id) ]) as $sib
                  | if $l.check_suite.id == null then {k: "FAILED", n: $q.context}
                    elif any($sib[]; .status == "completed"
                             and ((.conclusion // "") as $x | ["success","skipped","neutral"] | index($x) | not))
                    then {k: "FAILED", n: $q.context}
                    elif any($sib[]; .status != "completed")
                    then {k: "PENDING", n: $q.context}
                    else {k: "GREEN", n: $q.context} end
                else {k: "FAILED", n: $q.context} end
              elif (["queued","in_progress","waiting","requested","pending"] | index($l.status)) then
                {k: "PENDING", n: $q.context}
              else {k: "FAILED", n: $q.context} end
          elif $q.integration_id == null then
            ([ $statuses[] | select(.context == $q.context) ]) as $s
            | if ($s | length) == 0 then {k: "ABSENT", n: $q.context}
              else
                ($s | max_by([(.updated_at // ""), ((.id // 0) | tonumber)])) as $ls
                | if $ls.state == "success" then {k: "GREEN", n: $q.context}
                  elif $ls.state == "pending" then {k: "PENDING", n: $q.context}
                  else {k: "FAILED", n: $q.context} end
              end
          else {k: "ABSENT", n: $q.context} end
      ]
    | [ .[] | select(.k != "GREEN") | "\(.n): \(.k)" ]
  ' 2>&1)" || rc=$?
  if [[ "$rc" -ne 0 ]] || ! jq -e 'type == "array" and all(.[]; type == "string")' <<<"$bad_json" >/dev/null 2>&1; then
    err="$(sanitize_err "$bad_json")"
    die "classifying required checks for ${sha:0:10} failed${err:+: $err}"
  fi
  if jq -e 'length > 0' <<<"$bad_json" >/dev/null 2>&1; then
    bad_list="$(sanitize_err "$(jq -r 'join(", ")' <<<"$bad_json")")"
    die "required checks not green on HEAD ${sha:0:10}: $bad_list"
  fi
  return 0
}

usage() {
  cat <<'EOF'
Usage: merge-queue-jump.sh <pr-number> --reason "<why this is urgent>" [--yes]

Jumps PR <pr-number> to the head of the main merge queue (GraphQL
enqueuePullRequest jump:true). The jump rebuilds every in-progress queue
entry — use only for the runbook's urgency bar (prod-down / security /
data-loss). Attribution: --reason is posted on the PR naming the actor.

  --reason TEXT   required; the one-line justification recorded on the PR
  --yes           required when stdin is not a TTY; skip the type-confirm
  -h, --help      this text
EOF
}

PR=""; REASON=""; YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --reason)  [[ $# -ge 2 ]] || die "--reason needs a value"; REASON="$2"; shift 2 ;;
    --yes)     YES=1; shift ;;
    *)         if [[ -z "$PR" && "$1" =~ ^[0-9]+$ ]]; then PR="$1"; shift; else die "unrecognized argument: $1"; fi ;;
  esac
done

[[ "$PR" =~ ^[0-9]+$ ]] || die "usage: merge-queue-jump.sh <pr-number> --reason \"...\" [--yes]"
# A reason that is empty or all whitespace is not a reason.
[[ "$REASON" =~ [^[:space:]] ]] || die "--reason is required — it is the deliberate-act record posted on the PR"
if [[ ! -t 0 && "$YES" -ne 1 ]]; then
  die "non-interactive stdin requires --yes (deliberate-act gate refuses a bare read on no TTY)"
fi

command -v gh >/dev/null 2>&1 || die "gh not found"
command -v jq >/dev/null 2>&1 || die "jq not found"

REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null)" \
  || die "could not resolve owner/name via gh repo view"
[[ "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "unexpected repo shape"
OWNER="${REPO%%/*}"; NAME="${REPO##*/}"

PROBE='query($o:String!,$n:String!,$pr:Int!){
  repository(owner:$o,name:$n){
    mergeQueue(branch:"main"){ entries(first:1){ totalCount } }
    pullRequest(number:$pr){
      id state merged isInMergeQueue headRefOid baseRefName
      autoMergeRequest{ enabledAt }
    }
  }
}'

PROBE_JSON=""
probe() {
  local label="$1" rc=0 raw="" err="" parsed=""
  raw="$(timeout 60 gh api graphql -f o="$OWNER" -f n="$NAME" -F pr="$PR" -f query="$PROBE" 2>&1)" || rc=$?
  if [[ "$rc" -ne 0 ]] || jq -e 'type == "object" and ((.errors // []) | type == "array") and ((.errors // []) | length > 0)' <<<"$raw" >/dev/null 2>&1; then
    err="$(extract_graphql_err "$raw")"
    if [[ -n "$err" ]]; then
      die "$label: $err"
    fi
    die "$label — check gh auth scopes (contents+pull-requests write)"
  fi
  if ! jq -e 'type == "object" and (.data | type) == "object" and (.data.repository | type) == "object"' <<<"$raw" >/dev/null 2>&1; then
    err="$(sanitize_err "$raw")"
    die "$label: invalid GraphQL response${err:+: $err}"
  fi
  rc=0
  parsed="$(jq -ce '{n:(.data.repository.mergeQueue.entries.totalCount),id:.data.repository.pullRequest.id,state:.data.repository.pullRequest.state,merged:.data.repository.pullRequest.merged,inq:.data.repository.pullRequest.isInMergeQueue,head:.data.repository.pullRequest.headRefOid,base:.data.repository.pullRequest.baseRefName,armed:(.data.repository.pullRequest.autoMergeRequest!=null)}' <<<"$raw" 2>&1)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    err="$(sanitize_err "$parsed")"
    die "$label: invalid GraphQL payload${err:+: $err}"
  fi
  PROBE_JSON="$parsed"
}

probe "probe failed"
FIRST="$PROBE_JSON"
first_fields="$(jq -r '[.id, .state, .merged, .inq, .armed, .n, .head, .base, "END"] | map(if . == null then "null" else tostring | gsub("[\r\n]"; " ") end) | .[]' <<<"$FIRST")"
{
  IFS= read -r prid
  IFS= read -r state
  IFS= read -r merged
  IFS= read -r inq
  IFS= read -r armed
  IFS= read -r depth
  IFS= read -r head1
  IFS= read -r base1
} <<<"$first_fields"

[[ "$prid" != "null" && -n "$prid" ]] || die "PR #$PR not found in $REPO"
[[ "$merged" == "true" ]] && { note "PR #$PR is already merged — nothing to jump."; exit 0; }
[[ "$prid" =~ ^[A-Za-z0-9_=+-]+$ ]] || die "unexpected pullRequest id shape for PR #$PR"
[[ "$state" == "OPEN" ]] || die "PR #$PR is $(sanitize_err "$state") — only open PRs can join the queue"
if [[ "$armed" != "true" && "$inq" != "true" ]]; then
  die "PR #$PR is not in the merge queue and has no auto-merge armed: arm it first through plugins/soleur/skills/review/references/review-evidence-comment.md#arm-check"
fi
if [[ "$inq" == "true" ]]; then
  die "PR #$PR is already in the merge queue; GraphQL enqueuePullRequest(jump: true) rejects already-queued PRs — dequeue first per the merge-queue-jump runbook (#manual-dequeue--re-enqueue-only-if-the-mutation-is-rejected)"
fi
[[ "$depth" =~ ^[0-9]+$ ]] || die "queue depth read failed"
[[ "$base1" == "main" ]] || die "PR #$PR does not target main — the jump path is the main merge queue"
[[ "$head1" =~ ^[0-9a-f]{40}$ ]] || die "could not pin headRefOid — refusing to jump an unpinned head"
check_required_checks_green "$base1" "$head1"

note "PR #$PR in $REPO state=$state inQueue=$inq armed=$armed; $depth entr$( [[ "$depth" == 1 ]] && echo y || echo ies ) in flight — a jump rebuilds ALL of them."

if [[ "$YES" -ne 1 ]]; then
  read -r -p "merge-queue-jump: type 'jump' to confirm: " ans || die "aborted (EOF on stdin)"
  [[ "$ans" == "jump" ]] || die "aborted — '$ans' is not 'jump'"
fi

# Re-read AFTER confirmation, immediately before the mutation: a push in the
# probe→confirm gap re-checks required checks on the moved head and pins
# expectedHeadOid to it; any push after this re-probe stale-head rejects.
probe "re-probe failed"
SECOND="$PROBE_JSON"
second_fields="$(jq -r '[.id, .state, .merged, .inq, .armed, .head, .base, "END"] | map(if . == null then "null" else tostring | gsub("[\r\n]"; " ") end) | .[]' <<<"$SECOND")"
{
  IFS= read -r prid2
  IFS= read -r state2
  IFS= read -r merged2
  IFS= read -r inq2
  IFS= read -r armed2
  IFS= read -r head
  IFS= read -r base2
} <<<"$second_fields"
[[ "$merged2" == "true" ]] && { note "PR #$PR merged during confirmation — nothing to jump."; exit 0; }
[[ "$prid2" != "null" && "$prid2" == "$prid" ]] || die "PR #$PR identity changed during confirmation — refusing to jump"
[[ "$state2" == "OPEN" ]] || die "PR #$PR is $(sanitize_err "$state2") after confirmation — refusing to jump"
[[ "$armed2" == "true" || "$inq2" == "true" ]] || die "PR #$PR lost auto-merge during confirmation — refusing to jump"
if [[ "$inq2" == "true" ]]; then
  die "PR #$PR entered the merge queue during confirmation; GraphQL enqueuePullRequest(jump: true) rejects already-queued PRs — dequeue first per the merge-queue-jump runbook (#manual-dequeue--re-enqueue-only-if-the-mutation-is-rejected)"
fi
[[ "$base2" == "main" ]] || die "PR #$PR changed target branch during confirmation — refusing to jump"
[[ "$head" =~ ^[0-9a-f]{40}$ ]] || die "could not pin expectedHeadOid — refusing to jump an unpinned head"
if [[ "$head" != "$head1" ]]; then
  check_required_checks_green "$base2" "$head"
fi

note "jumping PR #$PR at head ${head:0:10}…"
MUT='mutation($pr:ID!,$oid:GitObjectID!){
  enqueuePullRequest(input:{pullRequestId:$pr,expectedHeadOid:$oid,jump:true}){
    mergeQueueEntry{ position state } clientMutationId } }'

mut_rc=0
mut_raw="$(timeout 60 gh api graphql -f pr="$prid" -f oid="$head" -f query="$MUT" 2>&1)" || mut_rc=$?
if [[ "$mut_rc" -ne 0 ]] || jq -e 'type == "object" and ((.errors // []) | type == "array") and ((.errors // []) | length > 0)' <<<"$mut_raw" >/dev/null 2>&1; then
  mut_err="$(extract_graphql_err "$mut_raw")"
  if [[ -n "$mut_err" ]]; then
    die "enqueuePullRequest(jump:true) rejected: $mut_err"
  fi
  die "enqueuePullRequest(jump:true) rejected — permission, stale head, or queue state changed; see runbook"
fi
pos_rc=0
newpos="$(jq -r '.data.enqueuePullRequest.mergeQueueEntry.position // empty' <<<"$mut_raw" 2>/dev/null)" || pos_rc=$?
if [[ "$pos_rc" -ne 0 || ! "$newpos" =~ ^[0-9]+$ ]]; then
  die "enqueuePullRequest returned a non-entry payload (position='$(sanitize_err "${newpos:-}")') — the jump did not land"
fi

ACTOR="$(gh api user --jq .login 2>/dev/null || echo "unknown")"
if ! gh pr comment "$PR" -R "$REPO" --body "merge-queue jump requested by \`$ACTOR\` — $REASON" >/dev/null 2>&1 || [[ "$ACTOR" == "unknown" ]]; then
  echo "merge-queue-jump: JUMPED but attribution incomplete — record '$(git config user.name 2>/dev/null || echo operator): $REASON' on PR #$PR manually" >&2
  exit 3
fi
note "jumped PR #$PR (position $newpos); attribution posted as $ACTOR."
