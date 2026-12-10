#!/usr/bin/env bash
# Follow-through verification for #13770 (ADR-343 Wave 1.3): web-2 cloudflared
# PostQuantumStrict (TUNNEL_POST_QUANTUM=true) live FeaturePostQuantum verification.
#
# NOTIFY-ONLY CLOSURE CONTRACT (ADR-343 C1):
# This probe NEVER exits 0 or 1. It waits for a completed non-plan_only
# `web_host_replace` of `web-2` (reaching `fresh_boot_ready`) after
# SOLEUR_FT_EARLIEST, then inspects main-branch `scheduled-inngest-health.yml`
# `connector_census` runs whose job `started_at` is strictly greater than
# `replace_ready_ts`.
#
# Exit codes (per scripts/sweep-followthroughs.sh):
#   2  = NOT YET           No completed post-earliest web-2 web_host_replace yet,
#                          or no post-replace connector_census job yet.
#   3  = CANNOT ESTABLISH  SOLEUR_FT_EARLIEST unset/malformed (AP-027), missing
#                          GH_TOKEN, API/pagination truncation, malformed/ambiguous
#                          step log, or single transient unreadable/non-ok census.
#   5  = ACTION REQUIRED   One of:
#                          - VERIFIED_READY_FOR_LEDGER_FLIP
#                          - PQC_REGRESSION
#                          - PQC_FEATURES_ABSENT_IN_CF_API (>=2 consecutive unreadable)
#   78 = refused to run under xtrace with a live credential set (#7797).
#
# Directive:
#   <!-- soleur:followthrough script=scripts/followthroughs/cloudflared-pq-tunnel-13770.sh earliest=<YYYY-MM-DDTHH:MM:SSZ> secrets=GH_TOKEN -->
#
# RETIREMENT: once VERIFIED_READY_FOR_LEDGER_FLIP triggers the ledger-flip PR
# promoting "web-2 cloudflared connector -> Cloudflare edge" to min_tls_version 1.3
# + pqc_kex hybrid-mlkem, delete this script, its .test.sh, its test registrations,
# remove the follow-through label from the tracker issue, and close the tracker.
set -uo pipefail

# (#7797) Refuse shell tracing while a live credential is bound.
case "$-" in
  *x*)
    if [ -n "${GH_ENTERPRISE_TOKEN:+x}${GH_TOKEN:+x}${GITHUB_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (see #7797).\n' >&2
      exit 78
    fi
    ;;
esac

# Structural never-0/never-1 backstop: any unplanned 0/1 exit becomes CANNOT ESTABLISH (3).
# shellcheck disable=SC2154
trap 'rc=$?; case "$rc" in 0|1) printf "CANNOT ESTABLISH: unplanned exit path (rc=%s)\n" "$rc" >&2; exit 3;; esac' EXIT

export LC_ALL=C
unset HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy \
  GODEBUG SSLKEYLOGFILE SSL_CERT_FILE SSL_CERT_DIR CURL_CA_BUNDLE CURL_HOME \
  GH_HOST GH_ENTERPRISE_TOKEN GITHUB_TOKEN HOSTALIASES LOCALDOMAIN RES_OPTIONS

REPO="${FT13770_REPO:-jikig-ai/soleur}"
if ! [[ "$REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
  echo "CANNOT ESTABLISH: invalid REPO format." >&2
  exit 3
fi

if [[ -z "${GH_TOKEN:-}" ]]; then
  echo "CANNOT ESTABLISH: GH_TOKEN is not injected (declare secrets=GH_TOKEN)." >&2
  exit 3
fi

GH="${FT13770_GH:-gh}"
GH_TIMEOUT="${FT13770_GH_TIMEOUT:-30}"
for _tool in "$GH" jq awk grep python3 timeout; do
  if ! command -v "$_tool" >/dev/null 2>&1; then
    echo "CANNOT ESTABLISH: required tool missing: $_tool" >&2
    exit 3
  fi
done

ts_to_epoch() {
  local t="$1"
  [[ "$t" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$ ]] || return 1
  python3 -c '
import datetime, sys
s = sys.argv[1]
if "." in s:
    s = s.split(".", 1)[0] + "Z"
dt = datetime.datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
print(int(dt.timestamp()))
' "$t" 2>/dev/null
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
  echo "CANNOT ESTABLISH: SOLEUR_FT_EARLIEST failed date parse." >&2
  exit 3
fi
EARLIEST_DATE="${EARLIEST:0:10}"

# emit_rows: drop ANSI-prefixed echoed source lines (#9905) and runner control lines,
# preserving embedded tabs in message content and requiring a valid ISO timestamp prefix.
emit_rows() {
  awk '{
    ts = $0
    if (ts !~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z /) next
    sub(/ .*/, "", ts)
    line = $0
    sub(/^[^ ]+ /, "", line)
    if (substr(line, 1, 1) == sprintf("%c", 27)) next
    if (substr(line, 1, 3) == "##[") next
    printf "%s\t%s\n", ts, line
  }'
}

INFRA_WF="apply-web-platform-infra.yml"
CENSUS_WF="scheduled-inngest-health.yml"
TRAIL_STEP="Surface fresh-host Sentry breadcrumb trail"
CENSUS_STEP="Census tunnel connectors (ADR-114 I1)"
PAGE_CAP=100
MAX_CENSUS_RUNS=24

# ── Step 1: Locate newest successful post-earliest web-2 web_host_replace reaching fresh_boot_ready ──
infra_json="$(timeout "$GH_TIMEOUT" "$GH" api "repos/${REPO}/actions/workflows/${INFRA_WF}/runs?event=workflow_dispatch&branch=main&status=completed&created=%3E%3D${EARLIEST_DATE}&per_page=${PAGE_CAP}" 2>/dev/null)" || {
  echo "CANNOT ESTABLISH: failed to read ${INFRA_WF} workflow runs." >&2
  exit 3
}
infra_ids="$(printf '%s' "$infra_json" | jq -r --arg repo "$REPO" --arg earliest "$EARLIEST" --argjson cap "$PAGE_CAP" '
  if (.workflow_runs | type) != "array" or (.total_count | type) != "number" then error("bad runs")
  elif (.total_count > (.workflow_runs | length)) or ((.workflow_runs | length) >= $cap) then error("truncated")
  else
    .workflow_runs[]
    | select(.head_branch == "main"
             and (.head_repository.full_name // "") == $repo
             and .status == "completed"
             and .event == "workflow_dispatch"
             and (.created_at // "") >= $earliest)
    | .id
  end
' 2>/dev/null)" || {
  echo "CANNOT ESTABLISH: ${INFRA_WF} runs JSON malformed or truncated at per_page=${PAGE_CAP}." >&2
  exit 3
}

REPLACE_READY_EPOCH=0
REPLACE_READY_TS=""
REPLACE_RUN_ID=""

for rid in $infra_ids; do
  if ! [[ "$rid" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: non-numeric infra run id." >&2
    exit 3
  fi
  jobs_json="$(timeout "$GH_TIMEOUT" "$GH" api "repos/${REPO}/actions/runs/${rid}/jobs?per_page=${PAGE_CAP}" 2>/dev/null)" || {
    echo "CANNOT ESTABLISH: failed to read jobs for infra run ${rid}." >&2
    exit 3
  }
  jobs_tsv="$(printf '%s' "$jobs_json" | jq -r '
    if (.jobs | type) != "array" or (.total_count | type) != "number" then error("bad jobs")
    elif .total_count > (.jobs | length) then error("jobs truncated")
    else
      .jobs[]
      | select(.name == "web_host_replace" and (.conclusion // "") == "success")
      | "\(.id)\t\(.conclusion)\t\(([.steps[]? | select((.name // "") | startswith("Surface fresh-host Sentry breadcrumb trail")) | .conclusion] | .[0] // "absent"))\t\(([.steps[]? | select((.name // "") | startswith("Surface fresh-host Sentry breadcrumb trail")) | .started_at] | .[0] // "-"))"
    end
  ' 2>/dev/null)" || {
    echo "CANNOT ESTABLISH: jobs page malformed or truncated for infra run ${rid}." >&2
    exit 3
  }
  while IFS=$'\t' read -r jid jcon jstep jstart; do
    [[ -n "$jid" ]] || continue
    if ! [[ "$jid" =~ ^[0-9]+$ ]]; then
      echo "CANNOT ESTABLISH: non-numeric infra job id in run ${rid}." >&2
      exit 3
    fi
    [[ "$jcon" == "success" ]] || continue
    # plan_only rehearsal skips the trail step by design; cancelled/non-success trail is not a verified cutover
    [[ "$jstep" == "skipped" ]] && continue
    if [[ "$jstep" != "success" ]]; then
      echo "CANNOT ESTABLISH: successful web_host_replace job ${jid} (run ${rid}) has trail step state ${jstep}." >&2
      exit 3
    fi
    log="$(timeout "$GH_TIMEOUT" "$GH" run view --repo "$REPO" --job "$jid" --log </dev/null 2>/dev/null)" || {
      echo "CANNOT ESTABLISH: failed to read log for infra job ${jid} (run ${rid})." >&2
      exit 3
    }
    log="${log//$'\r'/}"
    log="${log//$'\357\273\277'/}"
    trail="$(awk -F'\t' -v step="$TRAIL_STEP" '
      index($2, step) == 1 {
        line = $0
        sub(/^[^\t]*\t[^\t]*\t/, "", line)
        print line
      }' <<<"$log" | emit_rows)"
    if [[ -z "$trail" ]]; then
      if [[ "$jstart" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2} ]]; then
        ps_ep="$(ts_to_epoch "$jstart")" || ps_ep=""
        if [[ -n "$ps_ep" ]]; then
          ps_floor="$(python3 -c 'import datetime,sys; print(datetime.datetime.fromtimestamp(int(sys.argv[1])-2, tz=datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S"))' "$ps_ep" 2>/dev/null)" || ps_floor="${jstart:0:19}"
        else
          ps_floor="${jstart:0:19}"
        fi
        region="$(awk -v ps="$ps_floor" '
          { line = $0; sub(/^[^\t]*\t[^\t]*\t/, "", line); ts = substr(line, 1, 19) }
          line ~ /^[0-9][0-9TZ:.-]* ##\[group\]Run / { if (started) exit; if (ts >= ps) { started = 1; next } }
          started { print line }' <<<"$log")"
        if [[ -n "$region" ]]; then
          trail="$(emit_rows <<<"$region")"
        fi
      fi
    fi
    if [[ -z "$trail" ]]; then
      echo "CANNOT ESTABLISH: successful web_host_replace job ${jid} (run ${rid}) produced empty/unreadable trail log." >&2
      exit 3
    fi
    # Match anchored message bodies (column 2 after emit_rows "<ts>\t<msg>") so Sentry detail lines cannot spoof cutover
    has_web2="$(awk -F'\t' '{ m = $0; sub(/^[^\t]*\t/, "", m); if (m ~ /^web-host-replace web-2([^0-9]|$)/) { found=1; exit } } END { print found+0 }' <<<"$trail")"
    if [[ "$has_web2" == "1" ]]; then
      ready_ts="$(awk -F'\t' '{ m = $0; sub(/^[^\t]*\t/, "", m); if (m ~ /^(::notice::)?fresh-host boot reached fresh_boot_ready([^A-Za-z0-9_]|$)/) ts=$1 } END { print ts }' <<<"$trail")"
      if [[ -z "$ready_ts" ]]; then
        echo "CANNOT ESTABLISH: web-2 replace job ${jid} (run ${rid}) succeeded without fresh_boot_ready trail line." >&2
        exit 3
      fi
      ready_ep="$(ts_to_epoch "$ready_ts")" || ready_ep=""
      if [[ -z "$ready_ep" || ! "$ready_ep" =~ ^[0-9]+$ ]]; then
        echo "CANNOT ESTABLISH: web-2 replace job ${jid} (run ${rid}) emitted unparseable ready timestamp." >&2
        exit 3
      fi
      if (( ready_ep >= EARLIEST_EPOCH && ready_ep > REPLACE_READY_EPOCH )); then
        REPLACE_READY_EPOCH="$ready_ep"
        REPLACE_READY_TS="${ready_ts%%.*}"
        [[ "$REPLACE_READY_TS" == *Z ]] || REPLACE_READY_TS="${REPLACE_READY_TS}Z"
        REPLACE_RUN_ID="$rid"
      fi
    fi
  done <<<"$jobs_tsv"
done

if (( REPLACE_READY_EPOCH == 0 )); then
  printf 'NOT YET: awaiting web_host_replace on web-2 (fresh_boot_ready >= %s).\n' "$EARLIEST"
  exit 2
fi

REPLACE_READY_DATE="${REPLACE_READY_TS:0:10}"

# ── Step 2: Locate newest bounded main-branch scheduled-inngest-health runs since replace_ready_ts ──
census_json="$(timeout "$GH_TIMEOUT" "$GH" api "repos/${REPO}/actions/workflows/${CENSUS_WF}/runs?branch=main&status=completed&created=%3E%3D${REPLACE_READY_DATE}&per_page=${PAGE_CAP}" 2>/dev/null)" || {
  echo "CANNOT ESTABLISH: failed to read ${CENSUS_WF} workflow runs." >&2
  exit 3
}
census_ids="$(printf '%s' "$census_json" | jq -r --arg repo "$REPO" --argjson max_runs "$MAX_CENSUS_RUNS" '
  if (.workflow_runs | type) != "array" or (.total_count | type) != "number" then error("bad runs")
  elif (.total_count > 0 and (.workflow_runs | length) == 0) then error("empty page")
  else
    [ .workflow_runs[]
      | select(.head_branch == "main"
               and (.head_repository.full_name // "") == $repo
               and .status == "completed"
               and (.event == "schedule" or .event == "workflow_dispatch"))
    ] as $matched
    | if (.total_count > (.workflow_runs | length)) and (($matched | length) == 0) then
        error("truncated with zero matches")
      else
        ($matched | sort_by(.created_at) | .[-$max_runs:][].id)
      end
  end
' 2>/dev/null)" || {
  echo "CANNOT ESTABLISH: ${CENSUS_WF} runs JSON malformed or truncated." >&2
  exit 3
}

# ── Step 3: Resolve connector_census jobs strictly after replace_ready_ts, sort by started_at, and grade ──
CENSUS_TUPLES=""
for crid in $census_ids; do
  if ! [[ "$crid" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: non-numeric census run id." >&2
    exit 3
  fi
  cjobs_json="$(timeout "$GH_TIMEOUT" "$GH" api "repos/${REPO}/actions/runs/${crid}/jobs?per_page=${PAGE_CAP}" 2>/dev/null)" || {
    echo "CANNOT ESTABLISH: failed to read jobs for census run ${crid}." >&2
    exit 3
  }
  cjob_row="$(printf '%s' "$cjobs_json" | jq -r --arg sname "$CENSUS_STEP" '
    if (.jobs | type) != "array" or (.total_count | type) != "number" then error("bad jobs")
    elif .total_count > (.jobs | length) then error("jobs truncated")
    else
      [ .jobs[] | select(.name == "connector_census" and .status == "completed") ] as $cj
      | if ($cj | length) == 0 then
          "NONE"
        elif ($cj | length) != 1 then
          error("ambiguous connector_census jobs")
        elif (($cj[0].conclusion // "") == "skipped" or ($cj[0].conclusion // "") == "cancelled") then
          "NONE"
        else
          $cj[0] as $j
          | [ $j.steps[]? | select((.name // "") == $sname) ] as $st
          | if ($st | length) != 1 then
              error("ambiguous census step")
            elif (($st[0].conclusion // "") == "skipped" or ($st[0].conclusion // "") == "cancelled") then
              "NONE"
            elif ($j.started_at | type) != "string" or ($j.started_at | length) == 0 then
              error("missing started_at")
            else
              "\($j.id)\t\($j.started_at)\t\($st[0].number)"
            end
        end
    end
  ' 2>/dev/null)" || {
    echo "CANNOT ESTABLISH: census jobs/steps malformed, truncated, or ambiguous for run ${crid}." >&2
    exit 3
  }
  [[ "$cjob_row" == "NONE" || -z "$cjob_row" ]] && continue
  IFS=$'\t' read -r cjid cstart cstep_no <<<"$cjob_row"
  if ! [[ "$cjid" =~ ^[0-9]+$ && "$cstep_no" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: non-numeric census job/step id for run ${crid}." >&2
    exit 3
  fi
  cstart_ep="$(ts_to_epoch "$cstart")" || cstart_ep=""
  if [[ -z "$cstart_ep" || ! "$cstart_ep" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: unparseable census job started_at for run ${crid}." >&2
    exit 3
  fi
  # Strictly greater than replace_ready_ts (never completed_at)
  if (( cstart_ep <= REPLACE_READY_EPOCH )); then
    continue
  fi
  CENSUS_TUPLES+="${cstart_ep}"$'\t'"${crid}"$'\t'"${cjid}"$'\t'"${cstart}"$'\t'"${cstep_no}"$'\n'
done

if [[ -z "$CENSUS_TUPLES" ]]; then
  printf 'NOT YET: awaiting post-replace scheduled-inngest-health census (replace_ready_ts=%s run=https://github.com/%s/actions/runs/%s).\n' \
    "$REPLACE_READY_TS" "$REPO" "$REPLACE_RUN_ID"
  exit 2
fi

SORTED_TUPLES="$(printf '%s' "$CENSUS_TUPLES" | sort -t$'\t' -k1,1n -k2,2n)"

POST_RUNS=0
CONSEC_UNREADABLE=0
UNREADABLE_RUN_ID=""
STEADY_REGRESSION_RUN_ID=""
STEADY_REGRESSION_TS=""

LAST_RUN_ID=""
LAST_STARTED_AT=""
LAST_VERDICT=""
LAST_COUNT=""
LAST_VVERDICT=""
LAST_PQC_VERDICT=""
LAST_PQ_OK=""
LAST_PQ_MISS=""
LAST_PQ_UNREAD=""

while IFS=$'\t' read -r _cstart_ep crid cjid cstart cstep_no; do
  [[ -n "$crid" ]] || continue

  step_log="$(timeout "$GH_TIMEOUT" "$GH" api --allow-escape-sequences "repos/${REPO}/actions/jobs/${cjid}/steps/${cstep_no}/logs" 2>/dev/null)" || {
    echo "CANNOT ESTABLISH: failed to fetch step log for census job ${cjid} step ${cstep_no} (run ${crid})." >&2
    exit 3
  }

  parsed="$(python3 -c '
import re, sys

raw = sys.stdin.read()
raw = raw.replace("\r", "").replace("\ufeff", "")

MAIN_RE = re.compile(
    r"^SOLEUR_ORIGIN_HOST_CHURN "
    r"verdict=(ok|zero_connectors|multi_connector|census_unavailable) "
    r"count=(-?[0-9]+) "
    r"version_verdict=(versions_ok|below_floor|version_unreadable|version_floor_invalid) "
    r"below_floor_conns=(-?[0-9]+) "
    r"unreadable_conns=(-?[0-9]+) "
    r"pqc_verdict=(pq_strict|pq_not_advertised|pq_unreadable) "
    r"pq_connectors=(-?[0-9]+) "
    r"non_pq_connectors=(-?[0-9]+) "
    r"unreadable_pq_connectors=(-?[0-9]+) "
    r"tunnel=([0-9a-fA-F-]{8})\Z",
    re.ASCII,
)
EARLY_RE = re.compile(
    r"^SOLEUR_ORIGIN_HOST_CHURN "
    r"verdict=(census_unavailable) "
    r"count=(-1) "
    r"version_verdict=(version_unreadable) "
    r"pqc_verdict=(pq_unreadable) "
    r"reason=(doppler_read_failed|tunnel_id_unresolved)\Z",
    re.ASCII,
)

matches = []
for line in raw.split("\n"):
    # Strip optional leading ISO timestamp ("2026-12-10T15:20:20Z " or fractional)
    m_ts = re.match(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?Z (.*)$", line)
    content = m_ts.group(1) if m_ts else line
    if not content:
        continue
    # Drop ANSI-prefixed echoed source lines and runner control lines
    if content.startswith("\x1b") or content.startswith("##["):
        continue
    m1 = MAIN_RE.match(content)
    if m1:
        matches.append(("main", m1.group(1), m1.group(2), m1.group(3), m1.group(6), m1.group(7), m1.group(8), m1.group(9)))
        continue
    m2 = EARLY_RE.match(content)
    if m2:
        matches.append(("early", m2.group(1), m2.group(2), m2.group(3), m2.group(4), "-1", "-1", "-1"))
        continue
    if content.startswith("SOLEUR_ORIGIN_HOST_CHURN verdict="):
        print("MALFORMED")
        sys.exit(2)

if len(matches) != 1:
    print(f"CARDINALITY={len(matches)}")
    sys.exit(2)

_, v, c, vv, pv, pok, pm, pu = matches[0]
print(f"{v}\t{c}\t{vv}\t{pv}\t{pok}\t{pm}\t{pu}")
' <<<"$step_log")" || {
    echo "CANNOT ESTABLISH: census step log cardinality or grammar invalid for run ${crid}." >&2
    exit 3
  }

  IFS=$'\t' read -r v c vv pv pok pm pu <<<"$parsed"
  POST_RUNS=$((POST_RUNS + 1))

  # Only latch steady-state regression on single-connector runs (ignore transient multi_connector drain during cutover)
  if [[ "$v" == "ok" && "$c" == "1" && "$pv" == "pq_not_advertised" ]]; then
    STEADY_REGRESSION_RUN_ID="$crid"
    STEADY_REGRESSION_TS="$cstart"
  fi

  # Track trailing consecutive pq_unreadable runs (resets on any healthy/other run so historical blips do not poison recovery)
  if [[ "$v" == "ok" && "$c" == "1" && "$pv" == "pq_unreadable" && "$pu" =~ ^[0-9]+$ && "$pu" -ge 1 ]]; then
    CONSEC_UNREADABLE=$((CONSEC_UNREADABLE + 1))
    UNREADABLE_RUN_ID="$crid"
  else
    CONSEC_UNREADABLE=0
    UNREADABLE_RUN_ID=""
  fi

  LAST_RUN_ID="$crid"
  LAST_STARTED_AT="$cstart"
  LAST_VERDICT="$v"
  LAST_COUNT="$c"
  LAST_VVERDICT="$vv"
  LAST_PQC_VERDICT="$pv"
  LAST_PQ_OK="$pok"
  LAST_PQ_MISS="$pm"
  LAST_PQ_UNREAD="$pu"
done <<<"$SORTED_TUPLES"

if (( POST_RUNS == 0 )); then
  printf 'NOT YET: awaiting post-replace scheduled-inngest-health census (replace_ready_ts=%s run=https://github.com/%s/actions/runs/%s).\n' \
    "$REPLACE_READY_TS" "$REPO" "$REPLACE_RUN_ID"
  exit 2
fi

if [[ -n "$STEADY_REGRESSION_RUN_ID" || "$LAST_PQC_VERDICT" == "pq_not_advertised" ]]; then
  reg_id="${STEADY_REGRESSION_RUN_ID:-$LAST_RUN_ID}"
  reg_ts="${STEADY_REGRESSION_TS:-$LAST_STARTED_AT}"
  printf 'ACTION REQUIRED: PQC_REGRESSION — post-replace census reported pqc_verdict=pq_not_advertised (started_at=%s census_run=https://github.com/%s/actions/runs/%s replace_run=https://github.com/%s/actions/runs/%s). Inspect web-2 bootstrap/drop-in via fresh-host-boot-trail.sh or roll back via apply-web-platform-infra.yml web_host_replace.\n' \
    "$reg_ts" "$REPO" "$reg_id" "$REPO" "$REPLACE_RUN_ID"
  exit 5
fi

if (( CONSEC_UNREADABLE >= 2 )); then
  printf 'ACTION REQUIRED: PQC_FEATURES_ABSENT_IN_CF_API — %s consecutive trailing post-replace census runs reported verdict=ok count=1 pqc_verdict=pq_unreadable unreadable_pq_connectors>=1 (latest_run=https://github.com/%s/actions/runs/%s replace_run=https://github.com/%s/actions/runs/%s). Inspect Cloudflare /connections response schema in scheduled-inngest-health.yml connector_census before flipping the ledger.\n' \
    "$CONSEC_UNREADABLE" "$REPO" "$UNREADABLE_RUN_ID" "$REPO" "$REPLACE_RUN_ID"
  exit 5
fi

if [[ "$LAST_VERDICT" == "ok" && "$LAST_COUNT" == "1" && "$LAST_VVERDICT" == "versions_ok" \
   && "$LAST_PQC_VERDICT" == "pq_strict" \
   && "$LAST_PQ_OK" =~ ^[0-9]+$ && "$LAST_PQ_OK" -ge 1 \
   && "$LAST_PQ_MISS" == "0" && "$LAST_PQ_UNREAD" == "0" ]]; then
  printf 'ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP — web-2 post-replace census verified verdict=ok count=1 version_verdict=versions_ok pqc_verdict=pq_strict pq_connectors=%s (replace_ready_ts=%s replace_run=https://github.com/%s/actions/runs/%s census_started_at=%s census_run=https://github.com/%s/actions/runs/%s). Open the follow-up PR flipping web-2 cloudflared connector to min_tls_version 1.3 + pqc_kex hybrid-mlkem and retiring this probe.\n' \
    "$LAST_PQ_OK" "$REPLACE_READY_TS" "$REPO" "$REPLACE_RUN_ID" "$LAST_STARTED_AT" "$REPO" "$LAST_RUN_ID"
  exit 5
fi

printf 'CANNOT ESTABLISH: newest post-replace census non-terminal (verdict=%s count=%s version_verdict=%s pqc_verdict=%s census_run=https://github.com/%s/actions/runs/%s).\n' \
  "$LAST_VERDICT" "$LAST_COUNT" "$LAST_VVERDICT" "$LAST_PQC_VERDICT" "$REPO" "$LAST_RUN_ID"
exit 3
