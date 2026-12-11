#!/usr/bin/env bash
# Follow-through verification for #13771 (ADR-343 Wave 1.4, Epic #13780):
# hybrid post-quantum SSH KEX preference across bastion, git-data, web hosts,
# git-auth, and CI SSH bridges.
#
# NOTIFY-ONLY CLOSURE CONTRACT (ADR-343 C1):
# This probe NEVER exits 0 or 1. It verifies post-SOLEUR_FT_EARLIEST completion
# on main of:
#   1. web-platform-release.yml (deploy job success, independent >= earliest)
#   2. apply-web-platform-infra.yml bastion-host-replace (apply + boot verify)
#   3. apply-web-platform-infra.yml web-host-replace for web-2 (apply + anchored
#      "replace applied: web-2." step log)
#   4. apply-web-platform-infra.yml git-data-host-replace (apply + boot poll +
#      rotated git-data pin redeploy)
#   5. jump-dial-probe.yml with created_at > max(web2_completed_at, gitdata_completed_at)
#      proving SOLEUR_JUMP_DIAL v=1 verdict=PASS and hybrid PQ kex= on jump, web-2,
#      and git-data.
#
# Exit codes (per scripts/sweep-followthroughs.sh):
#   2  = NOT YET           One or more prerequisite runs (release, bastion/web-2/git-data
#                          replaces, or post-replace jump-dial-probe) have not yet completed.
#   3  = CANNOT ESTABLISH  SOLEUR_FT_EARLIEST unset/malformed (AP-027), missing GH_TOKEN,
#                          API/timeout/budget failure, pagination truncation, missing or
#                          unparseable timestamps, or malformed/non-PASS probe log.
#   5  = ACTION REQUIRED   Either:
#                          - VERIFIED_READY_FOR_LEDGER_FLIP (all stages + hybrid PQ KEX green)
#                          - SSH_PQ_KEX_REGRESSION (hostkey=ok with classical/non-PQ kex=)
#   78 = refused to run under xtrace with a live credential set (#7797).
#
# Directive:
#   <!-- soleur:followthrough script=scripts/followthroughs/ssh-pq-kex-13771.sh earliest=<YYYY-MM-DDTHH:MM:SSZ> secrets=GH_TOKEN -->
#
# RETIREMENT: when VERIFIED_READY_FOR_LEDGER_FLIP triggers the follow-up PR promoting
# conn[9], conn[11], and conn[12] in scripts/encryption-posture-ledger.json to hybrid-sntrup
# (keeping conn[14]/conn[15] at classical-exception with bastion_kex_proof recorded and
# tracking_issue retargeted to #12867 until J-b wire-verifies holder=bastion), delete this
# script, its .test.sh, its test registrations, remove the follow-through label from the
# tracker issue, and close the tracker.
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

# Structural never-0/never-1 EXIT trap preserving {2,3,5,78} + guarded TMPD cleanup.
TMPD=""
# shellcheck disable=SC2329
cleanup_and_guard() {
  local rc=$?
  case "${TMPD:-}" in
    ""|/|//|/.|*/../*|*/..) ;;
    /*) [[ -d "$TMPD" ]] && rm -rf -- "$TMPD" 2>/dev/null || true ;;
  esac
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
  GH_HOST GH_ENTERPRISE_TOKEN GITHUB_TOKEN HOSTALIASES LOCALDOMAIN RES_OPTIONS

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

for _tool in "$GH" date jq awk python3 timeout; do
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
  python3 -c '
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

BASTION_APPLY_STEP="Terraform apply (bastion replace)"
BASTION_VERIFY_STEP="Verify the bastion boot (power off on anything but ready; never a pre-apply server)"
WEB2_APPLY_STEP="Terraform apply (web-host replace)"
GITDATA_APPLY_STEP="Terraform apply (git-data-host -replace) — post-apply backstop"
GITDATA_POLL_STEP="Poll for the git-data boot-completion signal (replace)"
GITDATA_PIN_STEP="Load the rotated git-data pin (same-version redeploy)"
PROBE_STEP="Dial every hop through the generated config"

# ── Stage 1: web-platform-release.yml (independent check >= SOLEUR_FT_EARLIEST) ──
rel_json="$(run_gh api "repos/${REPO}/actions/workflows/${RELEASE_WF}/runs?branch=main&status=completed&created=%3E%3D${EARLIEST_DATE}&per_page=${PAGE_CAP}")" || {
  echo "CANNOT ESTABLISH: failed to read ${RELEASE_WF} workflow runs." >&2
  exit 3
}
rel_rows="$(printf '%s' "$rel_json" | jq -r --arg repo "$REPO" '
  if (.workflow_runs | type) != "array" or (.total_count | type) != "number" then error("bad runs")
  elif .total_count > (.workflow_runs | length) then error("truncated")
  else
    .workflow_runs[]
    | select(.head_branch == "main"
             and (.head_repository.full_name // "") == $repo
             and .status == "completed"
             and (.event == "push" or .event == "workflow_dispatch" or .event == "workflow_run"))
    | "\(.id)\t\(.run_started_at // "")"
  end
' 2>/dev/null)" || {
  echo "CANNOT ESTABLISH: ${RELEASE_WF} runs JSON malformed or truncated." >&2
  exit 3
}

RELEASE_RUN_ID=""
RELEASE_STARTED_EPOCH=0
RELEASE_STARTED_AT=""

while IFS=$'\t' read -r rid rstarted; do
  [[ -n "$rid" ]] || continue
  if ! [[ "$rid" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: non-numeric release run id." >&2
    exit 3
  fi
  rstarted_ep="$(ts_to_epoch "$rstarted")" || rstarted_ep=""
  if [[ -z "$rstarted_ep" || ! "$rstarted_ep" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: missing or unparseable run_started_at on ${RELEASE_WF} run ${rid}." >&2
    exit 3
  fi
  (( rstarted_ep >= EARLIEST_EPOCH )) || continue

  rjobs_json="$(run_gh api "repos/${REPO}/actions/runs/${rid}/jobs?per_page=${PAGE_CAP}")" || {
    echo "CANNOT ESTABLISH: failed to read jobs for ${RELEASE_WF} run ${rid}." >&2
    exit 3
  }
  deploy_ok="$(printf '%s' "$rjobs_json" | jq -r '
    if (.jobs | type) != "array" or (.total_count | type) != "number" then error("bad jobs")
    elif .total_count > (.jobs | length) then error("truncated")
    else
      ([ .jobs[] | select(.name == "deploy" and (.conclusion // "") == "success") ] | length)
    end
  ' 2>/dev/null)" || {
    echo "CANNOT ESTABLISH: jobs JSON malformed or truncated for ${RELEASE_WF} run ${rid}." >&2
    exit 3
  }
  if [[ "$deploy_ok" =~ ^[1-9][0-9]*$ ]]; then
    if (( rstarted_ep > RELEASE_STARTED_EPOCH )); then
      RELEASE_STARTED_EPOCH="$rstarted_ep"
      RELEASE_STARTED_AT="$(norm_iso_z "$rstarted")"
      RELEASE_RUN_ID="$rid"
    fi
  fi
done <<<"$rel_rows"

# ── Stages 2, 3, 4: apply-web-platform-infra.yml cattle replaces (workflow_dispatch >= earliest) ──
infra_json="$(run_gh api "repos/${REPO}/actions/workflows/${INFRA_WF}/runs?event=workflow_dispatch&branch=main&status=completed&created=%3E%3D${EARLIEST_DATE}&per_page=${PAGE_CAP}")" || {
  echo "CANNOT ESTABLISH: failed to read ${INFRA_WF} workflow runs." >&2
  exit 3
}
infra_rows="$(printf '%s' "$infra_json" | jq -r --arg repo "$REPO" '
  if (.workflow_runs | type) != "array" or (.total_count | type) != "number" then error("bad runs")
  elif .total_count > (.workflow_runs | length) then error("truncated")
  else
    .workflow_runs[]
    | select(.head_branch == "main"
             and (.head_repository.full_name // "") == $repo
             and .status == "completed"
             and .event == "workflow_dispatch")
    | "\(.id)\t\(.run_started_at // "")"
  end
' 2>/dev/null)" || {
  echo "CANNOT ESTABLISH: ${INFRA_WF} runs JSON malformed or truncated." >&2
  exit 3
}

BASTION_RUN_ID=""
BASTION_COMPLETED_EPOCH=0
BASTION_COMPLETED_AT=""

WEB2_RUN_ID=""
WEB2_COMPLETED_EPOCH=0
WEB2_COMPLETED_AT=""

GITDATA_RUN_ID=""
GITDATA_COMPLETED_EPOCH=0
GITDATA_COMPLETED_AT=""

while IFS=$'\t' read -r rid rstarted; do
  [[ -n "$rid" ]] || continue
  if ! [[ "$rid" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: non-numeric infra run id." >&2
    exit 3
  fi
  rstarted_ep="$(ts_to_epoch "$rstarted")" || rstarted_ep=""
  if [[ -z "$rstarted_ep" || ! "$rstarted_ep" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: missing or unparseable run_started_at on ${INFRA_WF} run ${rid}." >&2
    exit 3
  fi
  (( rstarted_ep >= EARLIEST_EPOCH )) || continue

  ijobs_json="$(run_gh api "repos/${REPO}/actions/runs/${rid}/jobs?per_page=${PAGE_CAP}")" || {
    echo "CANNOT ESTABLISH: failed to read jobs for ${INFRA_WF} run ${rid}." >&2
    exit 3
  }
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
        wlog="$(run_gh api --allow-escape-sequences "repos/${REPO}/actions/jobs/${jid}/steps/${sno}/logs")" || {
          echo "CANNOT ESTABLISH: failed to read step log for web_host_replace job ${jid} step ${sno} (run ${rid})." >&2
          exit 3
        }
        is_web2="$(python3 -c '
import re, sys
raw = sys.stdin.read().replace("\r", "").replace("\ufeff", "")
found = 0
for line in raw.split("\n"):
    m = re.match(r"^([0-9TZ:.-]+) (.*)$", line)
    if not m:
        continue
    body = m.group(2)
    if not body or body.startswith("\x1b") or body.startswith("##["):
        continue
    if re.match(r"^replace applied: web-2\.", body):
        found = 1
        break
print(found)
' <<<"$wlog")" || {
          echo "CANNOT ESTABLISH: failed to parse web_host_replace step log for job ${jid} (run ${rid})." >&2
          exit 3
        }
        if [[ "$is_web2" == "1" ]]; then
          comp_ep="$(ts_to_epoch "$jcomp")" || comp_ep=""
          if [[ -z "$comp_ep" || ! "$comp_ep" =~ ^[0-9]+$ ]]; then
            echo "CANNOT ESTABLISH: missing or unparseable completed_at on web_host_replace job ${jid} (run ${rid})." >&2
            exit 3
          fi
          if (( comp_ep >= EARLIEST_EPOCH && comp_ep > WEB2_COMPLETED_EPOCH )); then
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

if [[ -z "$RELEASE_RUN_ID" ]]; then
  printf 'NOT YET: awaiting %s deploy (>= %s).\n' "$RELEASE_WF" "$EARLIEST"
  exit 2
fi
if [[ -z "$BASTION_RUN_ID" ]]; then
  printf 'NOT YET: awaiting %s bastion-host-replace (>= %s; release_run=%s).\n' "$INFRA_WF" "$EARLIEST" "$RELEASE_RUN_ID"
  exit 2
fi
if (( WEB2_COMPLETED_EPOCH == 0 )); then
  printf 'NOT YET: awaiting %s web-host-replace web-2 (>= %s; release_run=%s bastion_run=%s).\n' \
    "$INFRA_WF" "$EARLIEST" "$RELEASE_RUN_ID" "$BASTION_RUN_ID"
  exit 2
fi
if (( GITDATA_COMPLETED_EPOCH == 0 )); then
  printf 'NOT YET: awaiting %s git-data-host-replace (>= %s; release_run=%s bastion_run=%s web2_run=%s).\n' \
    "$INFRA_WF" "$EARLIEST" "$RELEASE_RUN_ID" "$BASTION_RUN_ID" "$WEB2_RUN_ID"
  exit 2
fi

if (( WEB2_COMPLETED_EPOCH >= GITDATA_COMPLETED_EPOCH )); then
  MAX_REPLACE_EPOCH="$WEB2_COMPLETED_EPOCH"
  MAX_REPLACE_TS="$WEB2_COMPLETED_AT"
else
  MAX_REPLACE_EPOCH="$GITDATA_COMPLETED_EPOCH"
  MAX_REPLACE_TS="$GITDATA_COMPLETED_AT"
fi

# ── Stage 5: jump-dial-probe.yml (created_at > max(web2_completed_at, gitdata_completed_at)) ──
probe_json="$(run_gh api "repos/${REPO}/actions/workflows/${PROBE_WF}/runs?event=workflow_dispatch&branch=main&status=completed&created=%3E%3D${EARLIEST_DATE}&per_page=${PAGE_CAP}")" || {
  echo "CANNOT ESTABLISH: failed to read ${PROBE_WF} workflow runs." >&2
  exit 3
}
probe_rows="$(printf '%s' "$probe_json" | jq -r --arg repo "$REPO" '
  if (.workflow_runs | type) != "array" or (.total_count | type) != "number" then error("bad runs")
  elif .total_count > (.workflow_runs | length) then error("truncated")
  else
    .workflow_runs[]
    | select(.head_branch == "main"
             and (.head_repository.full_name // "") == $repo
             and .status == "completed"
             and .event == "workflow_dispatch")
    | "\(.id)\t\(.created_at // "")\t\(.run_started_at // "")"
  end
' 2>/dev/null)" || {
  echo "CANNOT ESTABLISH: ${PROBE_WF} runs JSON malformed or truncated." >&2
  exit 3
}

BEST_PROBE_RUN_ID=""
BEST_PROBE_JID=""
BEST_PROBE_STEP_NO=""
BEST_PROBE_CREATED_EPOCH=0
BEST_PROBE_CREATED_AT=""

while IFS=$'\t' read -r prid pcreated pstarted; do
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

  pjobs_json="$(run_gh api "repos/${REPO}/actions/runs/${prid}/jobs?per_page=${PAGE_CAP}")" || {
    echo "CANNOT ESTABLISH: failed to read jobs for ${PROBE_WF} run ${prid}." >&2
    exit 3
  }
  pjob_row="$(printf '%s' "$pjobs_json" | jq -r --arg sname "$PROBE_STEP" '
    if (.jobs | type) != "array" or (.total_count | type) != "number" then error("bad jobs")
    elif .total_count > (.jobs | length) then error("truncated")
    else
      [ .jobs[] | select(.name == "probe" and (.status // "") == "completed") ] as $pj
      | if ($pj | length) == 0 then
          "NONE"
        elif ($pj | length) != 1 then
          error("ambiguous probe jobs")
        elif ($pj[0].conclusion // "") != "success" then
          "NONE"
        else
          $pj[0] as $j
          | [ $j.steps[]? | select((.name // "") == $sname) ] as $st
          | if ($st | length) != 1 then
              error("ambiguous probe step")
            elif ($st[0].conclusion // "") != "success" then
              "NONE"
            else
              "\($j.id)\t\($st[0].number)"
            end
        end
    end
  ' 2>/dev/null)" || {
    echo "CANNOT ESTABLISH: probe jobs/steps malformed, truncated, or ambiguous for run ${prid}." >&2
    exit 3
  }
  [[ "$pjob_row" == "NONE" || -z "$pjob_row" ]] && continue
  IFS=$'\t' read -r pjid psno <<<"$pjob_row"
  if ! [[ "$pjid" =~ ^[0-9]+$ && "$psno" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: non-numeric probe job or step id for run ${prid}." >&2
    exit 3
  fi
  if (( pcreated_ep > BEST_PROBE_CREATED_EPOCH )) || { (( pcreated_ep == BEST_PROBE_CREATED_EPOCH )) && (( prid > ${BEST_PROBE_RUN_ID:-0} )); }; then
    BEST_PROBE_CREATED_EPOCH="$pcreated_ep"
    BEST_PROBE_CREATED_AT="$(norm_iso_z "$pcreated")"
    BEST_PROBE_RUN_ID="$prid"
    BEST_PROBE_JID="$pjid"
    BEST_PROBE_STEP_NO="$psno"
  fi
done <<<"$probe_rows"

if [[ -z "$BEST_PROBE_RUN_ID" ]]; then
  printf 'NOT YET: awaiting %s (created_at > %s; release_run=%s bastion_run=%s web2_run=%s gitdata_run=%s).\n' \
    "$PROBE_WF" "$MAX_REPLACE_TS" "$RELEASE_RUN_ID" "$BASTION_RUN_ID" "$WEB2_RUN_ID" "$GITDATA_RUN_ID"
  exit 2
fi

probe_log="$(run_gh api --allow-escape-sequences "repos/${REPO}/actions/jobs/${BEST_PROBE_JID}/steps/${BEST_PROBE_STEP_NO}/logs")" || {
  echo "CANNOT ESTABLISH: failed to read step log for ${PROBE_WF} job ${BEST_PROBE_JID} step ${BEST_PROBE_STEP_NO} (run ${BEST_PROBE_RUN_ID})." >&2
  exit 3
}

grade_out="$(python3 -c '
import re, sys

raw = sys.stdin.read().replace("\r", "").replace("\ufeff", "")

TARGET_RE = re.compile(
    r"^SOLEUR_JUMP_DIAL v=1 "
    r"holder=(bastion|web-[0-9]+) "
    r"target=(jump|web-[0-9]+|git-data) "
    r"banner=(n/a|ok|absent|skipped) "
    r"hostkey=(ok|mismatch|unreachable|kex_closed|jump_refused|skipped) "
    r"kex=([A-Za-z0-9@._-]{1,64})\Z",
    re.ASCII,
)
SUMMARY_RE = re.compile(
    r"^SOLEUR_JUMP_DIAL v=1 "
    r"holder=(bastion|web-[0-9]+) "
    r"verdict=(PASS|FAIL) "
    r"targets=([0-9]+) "
    r"ok=([0-9]+)\Z",
    re.ASCII,
)
PQ_KEX = {
    "sntrup761x25519-sha512",
    "sntrup761x25519-sha512@openssh.com",
    "mlkem768x25519-sha256",
}
REQUIRED_TARGETS = ("jump", "web-2", "git-data")

targets = {}
summaries = []

for line in raw.split("\n"):
    m_ts = re.match(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?Z (.*)$", line)
    content = m_ts.group(1) if m_ts else line
    if not content:
        continue
    if content.startswith("\x1b") or content.startswith("##["):
        continue
    mt = TARGET_RE.match(content)
    if mt:
        holder, target, banner, hostkey, kex = mt.groups()
        if target in targets:
            sys.exit(2)
        targets[target] = (holder, banner, hostkey, kex)
        continue
    ms = SUMMARY_RE.match(content)
    if ms:
        summaries.append(ms.groups())
        continue
    if content.startswith("SOLEUR_JUMP_DIAL "):
        sys.exit(2)

if len(summaries) != 1:
    sys.exit(2)

s_holder, s_verdict, s_targets_str, s_ok_str = summaries[0]
s_targets = int(s_targets_str)
s_ok = int(s_ok_str)
if s_verdict != "PASS" or s_targets < 3 or s_ok != s_targets or len(targets) != s_targets:
    sys.exit(2)

for req in REQUIRED_TARGETS:
    if req not in targets:
        sys.exit(2)

ordered_targets = list(REQUIRED_TARGETS) + sorted(t for t in targets if t not in REQUIRED_TARGETS)
regressions = []
kex_pairs = []

for t in ordered_targets:
    holder, banner, hostkey, kex = targets[t]
    if holder != s_holder or hostkey != "ok":
        sys.exit(2)
    if t != "jump" and banner != "ok":
        sys.exit(2)
    kex_pairs.append(f"{t}={kex}")
    if kex not in PQ_KEX:
        regressions.append(f"{t}={kex}")

if regressions:
    print("REGRESSION\t" + s_holder + "\t" + ",".join(regressions) + "\t" + ",".join(kex_pairs))
else:
    print("READY\t" + s_holder + "\t" + ",".join(kex_pairs))
' <<<"$probe_log")" || {
  echo "CANNOT ESTABLISH: ${PROBE_WF} step log malformed, incomplete, or non-PASS for run ${BEST_PROBE_RUN_ID}." >&2
  exit 3
}

IFS=$'\t' read -r verdict holder detail1 detail2 <<<"$grade_out"

case "$verdict" in
  REGRESSION)
    printf 'ACTION REQUIRED: SSH_PQ_KEX_REGRESSION — post-replace %s reported non-PQ kex on hostkey=ok target(s): %s (holder=%s all=%s probe_created_at=%s probe_run=https://github.com/%s/actions/runs/%s web2_run=%s gitdata_run=%s). Inspect 01-hardening.conf and cf-tunnel-ssh-bridge before flipping the ledger.\n' \
      "$PROBE_WF" "$detail1" "$holder" "$detail2" "$BEST_PROBE_CREATED_AT" "$REPO" "$BEST_PROBE_RUN_ID" "$WEB2_RUN_ID" "$GITDATA_RUN_ID"
    exit 5
    ;;
  READY)
    printf 'ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP — post-replace %s verified verdict=PASS with hybrid PQ KEX on all targets (holder=%s %s probe_created_at=%s probe_run=https://github.com/%s/actions/runs/%s release_run=%s@%s bastion_run=%s@%s web2_run=%s@%s gitdata_run=%s@%s). CTO ruling per-row ledger boundaries (ADR-343 C1): conn[9]/conn[11]/conn[12] eligible for hybrid-sntrup flip (keep disclosed_as=not-publicly-claimed and conn[10]=vendor-blocked); conn[14]/conn[15] remain classical-exception with bastion_kex_proof evidence recorded and tracking_issue retargeted to #12867 until J-b flips local.jump_holder to bastion and live jump-dial-probe.yml wire-verifies holder=bastion.\n' \
      "$PROBE_WF" "$holder" "$detail1" "$BEST_PROBE_CREATED_AT" "$REPO" "$BEST_PROBE_RUN_ID" \
      "$RELEASE_RUN_ID" "$RELEASE_STARTED_AT" \
      "$BASTION_RUN_ID" "$BASTION_COMPLETED_AT" \
      "$WEB2_RUN_ID" "$WEB2_COMPLETED_AT" \
      "$GITDATA_RUN_ID" "$GITDATA_COMPLETED_AT"
    exit 5
    ;;
  *)
    echo "CANNOT ESTABLISH: unexpected probe grading state for run ${BEST_PROBE_RUN_ID}." >&2
    exit 3
    ;;
esac
