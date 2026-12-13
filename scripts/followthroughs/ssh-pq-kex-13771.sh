#!/usr/bin/env bash
# Follow-through verification for #13771 (ADR-343 Wave 1.4, Epic #13780;
# dedicated follow-through tracker #13989):
# hybrid post-quantum SSH KEX preference across bastion, git-data, web hosts,
# git-auth, and CI SSH bridges.
#
# NOTIFY-ONLY CLOSURE CONTRACT (ADR-343 C1):
# This probe NEVER exits 0 or 1. It verifies post-SOLEUR_FT_EARLIEST completion
# on main of:
#   1. web-platform-release.yml (deploy job with "Deploy via webhook" +
#      "Verify deploy health and version" success AND verify-peer-deploy job
#      success, independent >= earliest)
#   2. apply-web-platform-infra.yml bastion-host-replace (apply + boot verify)
#   3. apply-web-platform-infra.yml web-host-replace for web-2 (apply + anchored
#      "replace applied: web-2." step log)
#   4. apply-web-platform-infra.yml git-data-host-replace (apply + boot poll +
#      rotated git-data pin redeploy)
#   5. jump-dial-probe.yml with created_at > max(bastion_completed_at,
#      web2_completed_at, gitdata_completed_at) whose newest post-replace run
#      proves SOLEUR_JUMP_DIAL v=1 verdict=PASS and hybrid PQ kex= on jump,
#      web-2, and git-data (plus primary web host when holder=bastion).
#
# Exit codes (per scripts/sweep-followthroughs.sh):
#   2  = NOT YET           One or more prerequisite runs (release, bastion/web-2/git-data
#                          replaces, or newest post-replace jump-dial-probe) have not yet
#                          succeeded.
#   3  = CANNOT ESTABLISH  SOLEUR_FT_EARLIEST unset/malformed (AP-027), missing GH_TOKEN,
#                          API/timeout/budget failure, unresolved pagination truncation,
#                          missing/unparseable timestamps, or malformed/non-PASS probe log.
#   5  = ACTION REQUIRED   Either:
#                          - VERIFIED_READY_FOR_LEDGER_FLIP (all stages + hybrid PQ KEX green)
#                          - SSH_PQ_KEX_REGRESSION (hostkey=ok with classical/non-PQ kex=)
#   78 = refused to run under xtrace with a live credential set (#7797).
#
# Directive (on #13989):
#   <!-- soleur:followthrough script=scripts/followthroughs/ssh-pq-kex-13771.sh earliest=<YYYY-MM-DDTHH:MM:SSZ> secrets=GH_TOKEN -->
#
# RETIREMENT: when VERIFIED_READY_FOR_LEDGER_FLIP triggers the follow-up PR promoting
# conn[9], conn[11], and conn[12] in scripts/encryption-posture-ledger.json to hybrid-sntrup
# (keeping conn[14]/conn[15] at classical-exception with bastion_kex_proof recorded and
# tracking_issue retargeted to #12867 until J-b wire-verifies holder=bastion, or promoting
# conn[14]/conn[15] too if holder=bastion is already wire-verified), delete this script,
# its .test.sh, remove its entries from all 5 test-registry files:
#   - scripts/test-all.sh
#   - scripts/lib/test-affected-paths.sh
#   - scripts/suite-shard-legs.tsv
#   - scripts/suite-durations.tsv
#   - scripts/guard-vacuity-floor.test.sh
# and remove the ssh-pq-kex-13771.sh wire check (copy 5/5) and decrement MIN_CASES in
# scripts/lib/jump-holder.test.sh, then remove the follow-through label from #13989 and
# close #13989.
set -uo pipefail

# (#7797) Refuse shell tracing while a live credential is bound (MUST be first, before trap).
case "$-" in
  *x*)
    if [ -n "${GH_TOKEN:+x}${GH_ENTERPRISE_TOKEN:+x}${GITHUB_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (see #7797).\n' >&2
      exit 78
    fi
    ;;
esac

# Structural never-0/never-1 EXIT trap preserving {2,3,5,78}.
# shellcheck disable=SC2329
cleanup_and_guard() {
  local rc=$?
  if [ "$rc" -eq 0 ] || [ "$rc" -eq 1 ]; then
    printf 'CANNOT ESTABLISH: unplanned exit path (rc=%s)\n' "$rc" >&2
    exit 3
  fi
  exit "$rc"
}
trap cleanup_and_guard EXIT

export LC_ALL=C
unset HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy \
  GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR CURL_CA_BUNDLE CURL_HOME \
  GH_CONFIG_DIR GH_HOST GH_ENTERPRISE_TOKEN GITHUB_TOKEN HOSTALIASES LOCALDOMAIN RES_OPTIONS

REPO="${FT13771_REPO:-jikig-ai/soleur}"
if ! [[ "$REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
  echo "CANNOT ESTABLISH: invalid REPO format." >&2
  exit 3
fi

if [[ -z "${GH_TOKEN:-}" ]]; then
  echo "CANNOT ESTABLISH: GH_TOKEN is not injected (declare secrets=GH_TOKEN)." >&2
  exit 3
fi

GH="${FT13771_GH:-gh}"
GH_TIMEOUT="${FT13771_GH_TIMEOUT:-30}"
BUDGET="${FT13771_BUDGET:-240}"
if ! [[ "$GH_TIMEOUT" =~ ^[1-9][0-9]*$ && "$BUDGET" =~ ^[1-9][0-9]*$ ]]; then
  echo "CANNOT ESTABLISH: invalid timeout or budget setting." >&2
  exit 3
fi

for _tool in "$GH" date jq python3 timeout; do
  if ! command -v "$_tool" >/dev/null 2>&1; then
    echo "CANNOT ESTABLISH: required tool missing: $_tool" >&2
    exit 3
  fi
done

ts_to_epoch() {
  local t="$1"
  [[ "$t" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$ ]] || return 2
  local ep=""
  if ep="$(date -u -d "$t" +%s 2>/dev/null)" && [[ "$ep" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$ep"
    return 0
  fi
  # Portable fallback only if GNU date -d is unavailable (not invalid calendar date on GNU date).
  if date -u -d "2026-01-01T00:00:00Z" +%s >/dev/null 2>&1; then
    return 2
  fi
  python3 -I -c '
import datetime, sys
s = sys.argv[1]
if "." in s:
    s = s.split(".", 1)[0] + "Z"
try:
    dt = datetime.datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
except ValueError:
    sys.exit(2)
print(int(dt.timestamp()))
' "$t" 2>/dev/null
}

commit_ts_to_epoch() {
  local t="$1"
  [[ "$t" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$ ]] || return 2
  local ep=""
  if ep="$(date -u -d "$t" +%s 2>/dev/null)" && [[ "$ep" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$ep"
    return 0
  fi
  if date -u -d "2026-01-01T00:00:00Z" +%s >/dev/null 2>&1; then
    return 2
  fi
  python3 -I -c '
import datetime, sys
s = sys.argv[1]
if s.endswith("Z"):
    s = s[:-1] + "+00:00"
try:
    dt = datetime.datetime.fromisoformat(s)
except ValueError:
    sys.exit(2)
if dt.tzinfo is None:
    sys.exit(2)
print(int(dt.timestamp()))
' "$t" 2>/dev/null
}

norm_iso_z() {
  local t="${1%%.*}"
  [[ "$t" == *Z ]] || t="${t}Z"
  printf '%s' "$t"
}

# AP-027 fail-closed evidence gate: SOLEUR_FT_EARLIEST must be exact UTC ISO-8601.
EARLIEST_SHAPE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
EARLIEST="${SOLEUR_FT_EARLIEST:-}"
if [[ -z "$EARLIEST" ]]; then
  echo "CANNOT ESTABLISH: SOLEUR_FT_EARLIEST is unset or empty (AP-027)." >&2
  exit 3
fi
if ! [[ "$EARLIEST" =~ $EARLIEST_SHAPE ]]; then
  echo "CANNOT ESTABLISH: SOLEUR_FT_EARLIEST does not match YYYY-MM-DDTHH:MM:SSZ (AP-027)." >&2
  exit 3
fi
EARLIEST_EPOCH="$(ts_to_epoch "$EARLIEST")" || EARLIEST_EPOCH=""
if [[ -z "$EARLIEST_EPOCH" || ! "$EARLIEST_EPOCH" =~ ^[0-9]+$ ]]; then
  echo "CANNOT ESTABLISH: SOLEUR_FT_EARLIEST failed UTC calendar parse (AP-027)." >&2
  exit 3
fi
EARLIEST_DATE="${EARLIEST:0:10}"

SECONDS=0
run_gh() {
  local rem=$(( BUDGET - SECONDS ))
  if (( rem <= 0 )); then
    echo "CANNOT ESTABLISH: overall ${BUDGET}s API budget exhausted." >&2
    exit 3
  fi
  local t="$GH_TIMEOUT"
  if (( rem < t )); then t="$rem"; fi
  timeout "$t" "$GH" "$@" </dev/null 2>/dev/null
}

RELEASE_WF="web-platform-release.yml"
INFRA_WF="apply-web-platform-infra.yml"
PROBE_WF="jump-dial-probe.yml"
PAGE_CAP=100
MAX_RELEASE_JOBS=25

RELEASE_WEBHOOK_STEP="Deploy via webhook"
RELEASE_HEALTH_STEP="Verify deploy health and version"
BASTION_APPLY_STEP="Terraform apply (bastion replace)"
BASTION_VERIFY_STEP="Verify the bastion boot (power off on anything but ready; never a pre-apply server)"
WEB2_APPLY_STEP="Terraform apply (web-host replace)"
GITDATA_APPLY_STEP="Terraform apply (git-data-host -replace) — post-apply backstop"
GITDATA_POLL_STEP="Poll for the git-data boot-completion signal (replace)"
GITDATA_PIN_STEP="Load the rotated git-data pin (same-version redeploy)"
PROBE_STEP="Dial every hop through the generated config"

FETCH_RUNS_ROWS=""
FETCH_RUNS_TRUNCATED=0

# Fetch completed runs on main for a workflow, sorted newest-first, setting
# FETCH_RUNS_ROWS (pipe-delimited: id, created_at, run_started_at, head_commit.timestamp, event, conclusion)
# and FETCH_RUNS_TRUNCATED (0|1).
fetch_completed_runs() {
  local wf="$1" ev_mode="$2" sort_mode="$3"
  local url="repos/${REPO}/actions/workflows/${wf}/runs?branch=main&status=completed&created=%3E%3D${EARLIEST_DATE}&per_page=${PAGE_CAP}"
  if [[ "$ev_mode" == "workflow_dispatch" ]]; then
    url="repos/${REPO}/actions/workflows/${wf}/runs?event=workflow_dispatch&branch=main&status=completed&created=%3E%3D${EARLIEST_DATE}&per_page=${PAGE_CAP}"
  fi

  local raw_json="" rc=0
  raw_json="$(run_gh api "$url")" || rc=$?
  if (( rc != 0 )); then
    echo "CANNOT ESTABLISH: failed to read ${wf} workflow runs (rc=${rc})." >&2
    exit 3
  fi

  local parsed=""
  parsed="$(printf '%s' "$raw_json" | jq -r --arg repo "$REPO" --arg ev "$ev_mode" --arg sm "$sort_mode" '
    if (.workflow_runs | type) != "array" or (.total_count | type) != "number" then error("bad runs")
    else
      ("TRUNC\t" + (if .total_count > (.workflow_runs | length) then "1" else "0" end)),
      (
        [
          .workflow_runs[]
          | select(.head_branch == "main"
                   and (.head_repository.full_name // "") == $repo
                   and .status == "completed"
                   and (if $ev == "workflow_dispatch"
                        then .event == "workflow_dispatch"
                        else (.event == "workflow_run" or .event == "workflow_dispatch")
                        end))
        ]
        | sort_by(if $sm == "created"
                  then [(.created_at // ""), (.id // 0)]
                  else [(.run_started_at // .created_at // ""), (.id // 0)]
                  end)
        | reverse
        | .[]
        | "\(.id)|\(.created_at // "")|\(.run_started_at // "")|\(.head_commit.timestamp // "")|\(.event // "")|\(.conclusion // "")"
      )
    end
  ' 2>/dev/null)" || {
    echo "CANNOT ESTABLISH: ${wf} runs JSON malformed." >&2
    exit 3
  }

  local header=""
  IFS= read -r header <<<"$parsed"
  if [[ "$header" == $'TRUNC\t1' ]]; then
    FETCH_RUNS_TRUNCATED=1
  elif [[ "$header" == $'TRUNC\t0' ]]; then
    FETCH_RUNS_TRUNCATED=0
  else
    echo "CANNOT ESTABLISH: ${wf} runs parser missing truncation header." >&2
    exit 3
  fi
  if [[ "$parsed" == *$'\n'* ]]; then
    FETCH_RUNS_ROWS="${parsed#*$'\n'}"
  else
    FETCH_RUNS_ROWS=""
  fi
}

RELEASE_RUN_ID=""
RELEASE_STARTED_AT=""

BASTION_RUN_ID=""
BASTION_COMPLETED_EPOCH=0
BASTION_COMPLETED_AT=""

WEB2_RUN_ID=""
WEB2_COMPLETED_EPOCH=0
WEB2_COMPLETED_AT=""

GITDATA_RUN_ID=""
GITDATA_COMPLETED_EPOCH=0
GITDATA_COMPLETED_AT=""

emit_not_yet() {
  local msg="$1" probe_state="${2:-pending}"
  local s_rel="pending" s_bas="pending" s_w2="pending" s_gd="pending"
  [[ -n "$RELEASE_RUN_ID" ]] && s_rel="ok"
  [[ -n "$BASTION_RUN_ID" ]] && s_bas="ok"
  (( WEB2_COMPLETED_EPOCH > 0 )) && s_w2="ok"
  (( GITDATA_COMPLETED_EPOCH > 0 )) && s_gd="ok"
  printf 'NOT YET: %s [release=%s bastion=%s web2=%s gitdata=%s probe=%s]\n' \
    "$msg" "$s_rel" "$s_bas" "$s_w2" "$s_gd" "$probe_state"
  exit 2
}

# ── Stage 1: web-platform-release.yml (independent check >= SOLEUR_FT_EARLIEST) ──
fetch_completed_runs "$RELEASE_WF" "release" "started"
rel_rows="$FETCH_RUNS_ROWS"
rel_truncated="$FETCH_RUNS_TRUNCATED"

rel_jobs_checked=0
while IFS='|' read -r rid rcreated rstarted rhc_ts revent rconc; do
  [[ -n "$rid" ]] || continue
  if ! [[ "$rid" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: non-numeric release run id." >&2
    exit 3
  fi
  rcreated_ep="$(ts_to_epoch "$rcreated")" || rcreated_ep=""
  rstarted_ep="$(ts_to_epoch "$rstarted")" || rstarted_ep=""
  if [[ -z "$rcreated_ep" || ! "$rcreated_ep" =~ ^[0-9]+$ || -z "$rstarted_ep" || ! "$rstarted_ep" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: missing or unparseable timestamp on ${RELEASE_WF} run ${rid}." >&2
    exit 3
  fi
  [[ "$rconc" == "success" ]] || continue
  (( rcreated_ep >= EARLIEST_EPOCH && rstarted_ep >= EARLIEST_EPOCH )) || continue
  if [[ "$revent" == "workflow_run" && -n "$rhc_ts" ]]; then
    rhc_ep="$(commit_ts_to_epoch "$rhc_ts")" || rhc_ep=""
    if [[ -z "$rhc_ep" || ! "$rhc_ep" =~ ^[0-9]+$ ]]; then
      echo "CANNOT ESTABLISH: unparseable head_commit.timestamp on ${RELEASE_WF} run ${rid}." >&2
      exit 3
    fi
    (( rhc_ep >= EARLIEST_EPOCH )) || continue
  fi

  if (( rel_jobs_checked >= MAX_RELEASE_JOBS )); then
    rel_truncated=1
    break
  fi
  rel_jobs_checked=$((rel_jobs_checked + 1))

  rc=0
  rjobs_json="$(run_gh api "repos/${REPO}/actions/runs/${rid}/jobs?per_page=${PAGE_CAP}")" || rc=$?
  if (( rc != 0 )); then
    echo "CANNOT ESTABLISH: failed to read jobs for ${RELEASE_WF} run ${rid} (rc=${rc})." >&2
    exit 3
  fi
  deploy_ok="$(printf '%s' "$rjobs_json" | jq -r \
    --arg s_wh "$RELEASE_WEBHOOK_STEP" \
    --arg s_hl "$RELEASE_HEALTH_STEP" '
    if (.jobs | type) != "array" or (.total_count | type) != "number" then error("bad jobs")
    elif .total_count > (.jobs | length) then error("truncated")
    else
      ([ .jobs[]
         | select(.name == "deploy" and (.conclusion // "") == "success")
         | select(([.steps[]? | select((.name // "") == $s_wh and (.conclusion // "") == "success")] | length) >= 1
                  and ([.steps[]? | select((.name // "") == $s_hl and (.conclusion // "") == "success")] | length) >= 1)
       ] | length) as $dep
      | ([ .jobs[] | select(.name == "verify-peer-deploy" and (.conclusion // "") == "success") ] | length) as $peer
      | if $dep >= 1 and $peer >= 1 then 1 else 0 end
    end
  ' 2>/dev/null)" || {
    echo "CANNOT ESTABLISH: jobs JSON malformed or truncated for ${RELEASE_WF} run ${rid}." >&2
    exit 3
  }
  if [[ "$deploy_ok" == "1" ]]; then
    RELEASE_STARTED_AT="$(norm_iso_z "$rstarted")"
    RELEASE_RUN_ID="$rid"
    break
  fi
done <<<"$rel_rows"

if [[ -z "$RELEASE_RUN_ID" && "$rel_truncated" -eq 1 ]]; then
  echo "CANNOT ESTABLISH: ${RELEASE_WF} runs truncated without qualifying deploy on page 1." >&2
  exit 3
fi

# ── Stages 2, 3, 4: apply-web-platform-infra.yml cattle replaces (workflow_dispatch >= earliest) ──
fetch_completed_runs "$INFRA_WF" "workflow_dispatch" "started"
infra_rows="$FETCH_RUNS_ROWS"
infra_truncated="$FETCH_RUNS_TRUNCATED"

while IFS='|' read -r rid rcreated rstarted _rhc _rev _rconc; do
  [[ -n "$rid" ]] || continue
  if ! [[ "$rid" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: non-numeric infra run id." >&2
    exit 3
  fi
  rcreated_ep="$(ts_to_epoch "$rcreated")" || rcreated_ep=""
  rstarted_ep="$(ts_to_epoch "$rstarted")" || rstarted_ep=""
  if [[ -z "$rcreated_ep" || ! "$rcreated_ep" =~ ^[0-9]+$ || -z "$rstarted_ep" || ! "$rstarted_ep" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: missing or unparseable timestamp on ${INFRA_WF} run ${rid}." >&2
    exit 3
  fi
  (( rcreated_ep >= EARLIEST_EPOCH && rstarted_ep >= EARLIEST_EPOCH )) || continue

  rc=0
  ijobs_json="$(run_gh api "repos/${REPO}/actions/runs/${rid}/jobs?per_page=${PAGE_CAP}")" || rc=$?
  if (( rc != 0 )); then
    echo "CANNOT ESTABLISH: failed to read jobs for ${INFRA_WF} run ${rid} (rc=${rc})." >&2
    exit 3
  fi
  ijob_events="$(printf '%s' "$ijobs_json" | jq -r \
    --arg b_apply "$BASTION_APPLY_STEP" \
    --arg b_verify "$BASTION_VERIFY_STEP" \
    --arg w_apply "$WEB2_APPLY_STEP" \
    --arg g_apply "$GITDATA_APPLY_STEP" \
    --arg g_poll "$GITDATA_POLL_STEP" \
    --arg g_pin "$GITDATA_PIN_STEP" '
    if (.jobs | type) != "array" or (.total_count | type) != "number" then error("bad jobs")
    elif .total_count > (.jobs | length) then error("truncated")
    else
      .jobs[]
      | select((.conclusion // "") == "success")
      | if (.name == "bastion_host_replace / bastion_host_replace" or .name == "bastion_host_replace") then
          ([.steps[]? | select((.name // "") == $b_apply and (.conclusion // "") == "success")] | length) as $ba
          | ([.steps[]? | select((.name // "") == $b_verify and (.conclusion // "") == "success")] | length) as $bv
          | if $ba >= 1 and $bv >= 1 then
              "bastion\t\(.id)\t0\t\(.completed_at // "")"
            else empty end
        elif .name == "web_host_replace" then
          ([.steps[]? | select((.name // "") == $w_apply and (.conclusion // "") == "success") | .number]) as $ws
          | if ($ws | length) == 1 then
              "web2_cand\t\(.id)\t\($ws[0])\t\(.completed_at // "")"
            elif ($ws | length) > 1 then error("ambiguous web_host_replace apply step")
            else empty end
        elif .name == "git_data_host_replace" then
          ([.steps[]? | select((.name // "") == $g_apply and (.conclusion // "") == "success")] | length) as $ga
          | ([.steps[]? | select((.name // "") == $g_poll and (.conclusion // "") == "success")] | length) as $gp
          | ([.steps[]? | select((.name // "") == $g_pin and (.conclusion // "") == "success")] | length) as $gl
          | if $ga >= 1 and $gp >= 1 and $gl >= 1 then
              "gitdata\t\(.id)\t0\t\(.completed_at // "")"
            else empty end
        else empty end
    end
  ' 2>/dev/null)" || {
    echo "CANNOT ESTABLISH: jobs JSON malformed or truncated for ${INFRA_WF} run ${rid}." >&2
    exit 3
  }

  while IFS=$'\t' read -r kind jid sno jcomp; do
    [[ -n "$kind" ]] || continue
    if ! [[ "$jid" =~ ^[0-9]+$ && "$sno" =~ ^[0-9]+$ ]]; then
      echo "CANNOT ESTABLISH: non-numeric job or step id in ${INFRA_WF} run ${rid}." >&2
      exit 3
    fi
    case "$kind" in
      bastion)
        comp_ep="$(ts_to_epoch "$jcomp")" || comp_ep=""
        if [[ -z "$comp_ep" || ! "$comp_ep" =~ ^[0-9]+$ ]]; then
          echo "CANNOT ESTABLISH: missing or unparseable completed_at on bastion_host_replace job ${jid} (run ${rid})." >&2
          exit 3
        fi
        if (( comp_ep >= EARLIEST_EPOCH && comp_ep > BASTION_COMPLETED_EPOCH )); then
          BASTION_COMPLETED_EPOCH="$comp_ep"
          BASTION_COMPLETED_AT="$(norm_iso_z "$jcomp")"
          BASTION_RUN_ID="$rid"
        fi
        ;;
      web2_cand)
        comp_ep="$(ts_to_epoch "$jcomp")" || comp_ep=""
        if [[ -z "$comp_ep" || ! "$comp_ep" =~ ^[0-9]+$ ]]; then
          echo "CANNOT ESTABLISH: missing or unparseable completed_at on web_host_replace job ${jid} (run ${rid})." >&2
          exit 3
        fi
        if (( comp_ep >= EARLIEST_EPOCH && comp_ep > WEB2_COMPLETED_EPOCH )); then
          rc=0
          wlog="$(run_gh api --allow-escape-sequences "repos/${REPO}/actions/jobs/${jid}/steps/${sno}/logs")" || rc=$?
          if (( rc != 0 )); then
            echo "CANNOT ESTABLISH: failed to read step log for web_host_replace job ${jid} step ${sno} (run ${rid}) (rc=${rc})." >&2
            exit 3
          fi
          is_web2="$(python3 -I -c '
import re, sys
raw = sys.stdin.read().replace("\r", "").replace("\ufeff", "")
ts_re = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?Z (.*)$")
found = 0
for line in raw.split("\n"):
    m = ts_re.match(line)
    if not m:
        continue
    if re.match(r"^replace applied: web-2\.", m.group(1)):
        found = 1
        break
print(found)
' <<<"$wlog")" || {
            echo "CANNOT ESTABLISH: failed to parse web_host_replace step log for job ${jid} (run ${rid})." >&2
            exit 3
          }
          if [[ "$is_web2" == "1" ]]; then
            WEB2_COMPLETED_EPOCH="$comp_ep"
            WEB2_COMPLETED_AT="$(norm_iso_z "$jcomp")"
            WEB2_RUN_ID="$rid"
          fi
        fi
        ;;
      gitdata)
        comp_ep="$(ts_to_epoch "$jcomp")" || comp_ep=""
        if [[ -z "$comp_ep" || ! "$comp_ep" =~ ^[0-9]+$ ]]; then
          echo "CANNOT ESTABLISH: missing or unparseable completed_at on git_data_host_replace job ${jid} (run ${rid})." >&2
          exit 3
        fi
        if (( comp_ep >= EARLIEST_EPOCH && comp_ep > GITDATA_COMPLETED_EPOCH )); then
          GITDATA_COMPLETED_EPOCH="$comp_ep"
          GITDATA_COMPLETED_AT="$(norm_iso_z "$jcomp")"
          GITDATA_RUN_ID="$rid"
        fi
        ;;
    esac
  done <<<"$ijob_events"
done <<<"$infra_rows"

if (( infra_truncated == 1 )) && { [[ -z "$BASTION_RUN_ID" ]] || (( WEB2_COMPLETED_EPOCH == 0 )) || (( GITDATA_COMPLETED_EPOCH == 0 )); }; then
  echo "CANNOT ESTABLISH: ${INFRA_WF} runs truncated without all required replaces on page 1." >&2
  exit 3
fi

if [[ -z "$RELEASE_RUN_ID" ]]; then
  emit_not_yet "awaiting ${RELEASE_WF} deploy (>= ${EARLIEST})." "pending"
fi
if [[ -z "$BASTION_RUN_ID" ]]; then
  emit_not_yet "awaiting ${INFRA_WF} bastion-host-replace (>= ${EARLIEST}; release_run=${RELEASE_RUN_ID})." "pending"
fi
if (( WEB2_COMPLETED_EPOCH == 0 )); then
  emit_not_yet "awaiting ${INFRA_WF} web-host-replace web-2 (>= ${EARLIEST}; release_run=${RELEASE_RUN_ID} bastion_run=${BASTION_RUN_ID})." "pending"
fi
if (( GITDATA_COMPLETED_EPOCH == 0 )); then
  emit_not_yet "awaiting ${INFRA_WF} git-data-host-replace (>= ${EARLIEST}; release_run=${RELEASE_RUN_ID} bastion_run=${BASTION_RUN_ID} web2_run=${WEB2_RUN_ID})." "pending"
fi

MAX_REPLACE_EPOCH="$BASTION_COMPLETED_EPOCH"
MAX_REPLACE_TS="$BASTION_COMPLETED_AT"
if (( WEB2_COMPLETED_EPOCH > MAX_REPLACE_EPOCH )); then
  MAX_REPLACE_EPOCH="$WEB2_COMPLETED_EPOCH"
  MAX_REPLACE_TS="$WEB2_COMPLETED_AT"
fi
if (( GITDATA_COMPLETED_EPOCH > MAX_REPLACE_EPOCH )); then
  MAX_REPLACE_EPOCH="$GITDATA_COMPLETED_EPOCH"
  MAX_REPLACE_TS="$GITDATA_COMPLETED_AT"
fi

# ── Stage 5: jump-dial-probe.yml (newest post-replace run must succeed & grade PASS) ──
fetch_completed_runs "$PROBE_WF" "workflow_dispatch" "created"
probe_rows="$FETCH_RUNS_ROWS"
probe_truncated="$FETCH_RUNS_TRUNCATED"

NEWEST_PROBE_RUN_ID=""
NEWEST_PROBE_CREATED_EPOCH=0
NEWEST_PROBE_CREATED_AT=""

while IFS='|' read -r prid pcreated pstarted _phc _pev _pconc; do
  [[ -n "$prid" ]] || continue
  if ! [[ "$prid" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: non-numeric probe run id." >&2
    exit 3
  fi
  pcreated_ep="$(ts_to_epoch "$pcreated")" || pcreated_ep=""
  pstarted_ep="$(ts_to_epoch "$pstarted")" || pstarted_ep=""
  if [[ -z "$pcreated_ep" || ! "$pcreated_ep" =~ ^[0-9]+$ || -z "$pstarted_ep" || ! "$pstarted_ep" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: missing or unparseable timestamp on ${PROBE_WF} run ${prid}." >&2
    exit 3
  fi
  (( pstarted_ep >= EARLIEST_EPOCH )) || continue
  (( pcreated_ep > MAX_REPLACE_EPOCH )) || continue
  if (( pcreated_ep > NEWEST_PROBE_CREATED_EPOCH )) || { (( pcreated_ep == NEWEST_PROBE_CREATED_EPOCH )) && (( prid > ${NEWEST_PROBE_RUN_ID:-0} )); }; then
    NEWEST_PROBE_CREATED_EPOCH="$pcreated_ep"
    NEWEST_PROBE_CREATED_AT="$(norm_iso_z "$pcreated")"
    NEWEST_PROBE_RUN_ID="$prid"
  fi
done <<<"$probe_rows"

if [[ -z "$NEWEST_PROBE_RUN_ID" ]]; then
  if (( probe_truncated == 1 )); then
    echo "CANNOT ESTABLISH: ${PROBE_WF} runs truncated without post-replace run on page 1." >&2
    exit 3
  fi
  emit_not_yet "awaiting ${PROBE_WF} (created_at > ${MAX_REPLACE_TS}; release_run=${RELEASE_RUN_ID} bastion_run=${BASTION_RUN_ID} web2_run=${WEB2_RUN_ID} gitdata_run=${GITDATA_RUN_ID})." "pending"
fi

rc=0
pjobs_json="$(run_gh api "repos/${REPO}/actions/runs/${NEWEST_PROBE_RUN_ID}/jobs?per_page=${PAGE_CAP}")" || rc=$?
if (( rc != 0 )); then
  echo "CANNOT ESTABLISH: failed to read jobs for ${PROBE_WF} run ${NEWEST_PROBE_RUN_ID} (rc=${rc})." >&2
  exit 3
fi
pjob_row="$(printf '%s' "$pjobs_json" | jq -r --arg sname "$PROBE_STEP" '
  if (.jobs | type) != "array" or (.total_count | type) != "number" then error("bad jobs")
  elif .total_count > (.jobs | length) then error("truncated")
  else
    [ .jobs[] | select(.name == "probe" and (.status // "") == "completed") ] as $pj
    | if ($pj | length) == 0 then
        "FAILED"
      elif ($pj | length) != 1 then
        error("ambiguous probe jobs")
      elif ($pj[0].conclusion // "") != "success" then
        "FAILED"
      else
        $pj[0] as $j
        | [ $j.steps[]? | select((.name // "") == $sname) ] as $st
        | if ($st | length) != 1 then
            error("ambiguous probe step")
          elif ($st[0].conclusion // "") != "success" then
            "FAILED"
          else
            "\($j.id)\t\($st[0].number)"
          end
      end
  end
' 2>/dev/null)" || {
  echo "CANNOT ESTABLISH: probe jobs/steps malformed, truncated, or ambiguous for run ${NEWEST_PROBE_RUN_ID}." >&2
  exit 3
}

if [[ "$pjob_row" == "FAILED" || -z "$pjob_row" ]]; then
  emit_not_yet "newest post-replace ${PROBE_WF} run ${NEWEST_PROBE_RUN_ID} did not succeed; awaiting green probe (last_failed_probe_run=${NEWEST_PROBE_RUN_ID} created_at=${NEWEST_PROBE_CREATED_AT})." "failed"
fi

IFS=$'\t' read -r BEST_PROBE_JID BEST_PROBE_STEP_NO <<<"$pjob_row"
if ! [[ "$BEST_PROBE_JID" =~ ^[0-9]+$ && "$BEST_PROBE_STEP_NO" =~ ^[0-9]+$ ]]; then
  echo "CANNOT ESTABLISH: non-numeric probe job or step id for run ${NEWEST_PROBE_RUN_ID}." >&2
  exit 3
fi

rc=0
probe_log="$(run_gh api --allow-escape-sequences "repos/${REPO}/actions/jobs/${BEST_PROBE_JID}/steps/${BEST_PROBE_STEP_NO}/logs")" || rc=$?
if (( rc != 0 )); then
  echo "CANNOT ESTABLISH: failed to read step log for ${PROBE_WF} job ${BEST_PROBE_JID} step ${BEST_PROBE_STEP_NO} (run ${NEWEST_PROBE_RUN_ID}) (rc=${rc})." >&2
  exit 3
fi

grade_out="$(python3 -I -c '
import re, sys

def grade():
    raw = sys.stdin.read().replace("\r", "").replace("\ufeff", "")

    ts_re = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?Z (.*)$")
    target_re = re.compile(
        r"^SOLEUR_JUMP_DIAL v=1 "
        r"holder=(bastion|web-[0-9]+) "
        r"target=(jump|web-[0-9]+|git-data) "
        r"banner=(n/a|ok|absent|skipped) "
        r"(?!hostkey=(?:ok|skipped) kex=\S+ cause=)"
        r"hostkey=(ok|mismatch|unreachable|kex_closed|jump_refused|skipped) "
        r"kex=([A-Za-z0-9][A-Za-z0-9._-]*(?:@[A-Za-z0-9][A-Za-z0-9._-]*)?)"
        r"(?: cause=[A-Za-z0-9 .:@\x27()=/_+-]{1,160})?\Z",
        re.ASCII,
    )
    summary_re = re.compile(
        r"^SOLEUR_JUMP_DIAL v=1 "
        r"holder=(bastion|web-[0-9]+) "
        r"verdict=(PASS|FAIL) "
        r"targets=([0-9]+) "
        r"ok=([0-9]+)\Z",
        re.ASCII,
    )
    pq_kex = {
        "sntrup761x25519-sha512",
        "sntrup761x25519-sha512@openssh.com",
        "mlkem768x25519-sha256",
    }
    required_targets = ("jump", "web-2", "git-data")
    primary_web = "web-" + "1"

    def emit_err(reason):
        print("ERR\t" + reason)
        return

    targets = {}
    summaries = []

    for line in raw.split("\n"):
        m_ts = ts_re.match(line)
        if not m_ts:
            continue
        content = m_ts.group(1)
        mt = target_re.match(content)
        if mt:
            holder, target, banner, hostkey, kex = mt.groups()
            if len(kex) > 64:
                return emit_err("kex_too_long")
            if target in targets:
                return emit_err("duplicate_target")
            targets[target] = (holder, banner, hostkey, kex)
            continue
        ms = summary_re.match(content)
        if ms:
            summaries.append(ms.groups())
            continue
        if content.startswith("SOLEUR_JUMP_DIAL "):
            return emit_err("malformed_marker_line")

    if len(summaries) != 1:
        return emit_err("summary_count_mismatch")

    s_holder, s_verdict, s_targets_str, s_ok_str = summaries[0]
    s_targets = int(s_targets_str)
    s_ok = int(s_ok_str)
    if s_verdict != "PASS" or s_targets < 3 or s_ok != s_targets or len(targets) != s_targets:
        return emit_err("non_pass_or_count_mismatch")

    for req in required_targets:
        if req not in targets:
            return emit_err("missing_required_target")
    if s_holder == "bastion" and primary_web not in targets:
        return emit_err("missing_required_target")

    ordered_targets = list(required_targets) + sorted(t for t in targets if t not in required_targets)
    regressions = []
    kex_pairs = []

    for t in ordered_targets:
        holder, banner, hostkey, kex = targets[t]
        if holder != s_holder:
            return emit_err("holder_mismatch")
        if hostkey != "ok":
            return emit_err("hostkey_not_ok")
        if t == "jump":
            if banner != "n/a":
                return emit_err("jump_banner_not_na")
        elif banner != "ok":
            return emit_err("banner_not_ok")
        kex_pairs.append(f"{t}={kex}")
        if kex not in pq_kex:
            regressions.append(f"{t}={kex}")

    if regressions:
        print("REGRESSION\t" + s_holder + "\t" + ",".join(regressions) + "\t" + ",".join(kex_pairs))
    else:
        print("READY\t" + s_holder + "\t" + ",".join(kex_pairs))

grade()
' <<<"$probe_log")" || {
  echo "CANNOT ESTABLISH: ${PROBE_WF} step log grader failed for run ${NEWEST_PROBE_RUN_ID}." >&2
  exit 3
}

IFS=$'\t' read -r verdict holder detail1 detail2 <<<"$grade_out"

case "$verdict" in
  ERR)
    reason="$holder"
    if ! [[ "$reason" =~ ^[a-z0-9_]+$ ]]; then
      reason="unknown_reason"
    fi
    echo "CANNOT ESTABLISH: ${PROBE_WF} step log malformed, incomplete, or non-PASS for run ${NEWEST_PROBE_RUN_ID} (reason=${reason})." >&2
    exit 3
    ;;
  REGRESSION)
    printf 'ACTION REQUIRED: SSH_PQ_KEX_REGRESSION — post-replace %s reported non-PQ kex on hostkey=ok target(s): %s (holder=%s all=%s probe_created_at=%s probe_run=https://github.com/%s/actions/runs/%s bastion_run=%s web2_run=%s gitdata_run=%s). Inspect 01-hardening.conf and cf-tunnel-ssh-bridge before flipping the ledger.\n' \
      "$PROBE_WF" "$detail1" "$holder" "$detail2" "$NEWEST_PROBE_CREATED_AT" "$REPO" "$NEWEST_PROBE_RUN_ID" "$BASTION_RUN_ID" "$WEB2_RUN_ID" "$GITDATA_RUN_ID"
    exit 5
    ;;
  READY)
    if [[ "$holder" == "bastion" ]]; then
      ledger_guidance="CTO ruling per-row ledger boundaries (ADR-343 C1): holder=bastion wire-verified — conn[9]/conn[11]/conn[12] and conn[14]/conn[15] are eligible for hybrid-sntrup flip (keep disclosed_as=not-publicly-claimed and conn[10]=vendor-blocked)."
    else
      ledger_guidance="CTO ruling per-row ledger boundaries (ADR-343 C1): conn[9]/conn[11]/conn[12] eligible for hybrid-sntrup flip (keep disclosed_as=not-publicly-claimed and conn[10]=vendor-blocked); conn[14]/conn[15] remain classical-exception with bastion_kex_proof evidence recorded and tracking_issue retargeted to #12867 until J-b flips local.jump_holder to bastion and live jump-dial-probe.yml wire-verifies holder=bastion."
    fi
    printf 'ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP — post-replace %s verified verdict=PASS with hybrid PQ KEX on all targets (holder=%s %s probe_created_at=%s probe_run=https://github.com/%s/actions/runs/%s release_run=%s@%s bastion_run=%s@%s web2_run=%s@%s gitdata_run=%s@%s). %s\n' \
      "$PROBE_WF" "$holder" "$detail1" "$NEWEST_PROBE_CREATED_AT" "$REPO" "$NEWEST_PROBE_RUN_ID" \
      "$RELEASE_RUN_ID" "$RELEASE_STARTED_AT" \
      "$BASTION_RUN_ID" "$BASTION_COMPLETED_AT" \
      "$WEB2_RUN_ID" "$WEB2_COMPLETED_AT" \
      "$GITDATA_RUN_ID" "$GITDATA_COMPLETED_AT" \
      "$ledger_guidance"
    exit 5
    ;;
  *)
    echo "CANNOT ESTABLISH: unexpected probe grading state for run ${NEWEST_PROBE_RUN_ID}." >&2
    exit 3
    ;;
esac
