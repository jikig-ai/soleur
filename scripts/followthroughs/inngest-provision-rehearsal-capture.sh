#!/usr/bin/env bash
#
# (#9175) Capture provision-rehearsal evidence for a THROWAWAY inngest host.
#
# WHAT THIS DECIDES. Whether `inngest-provision-rehearsal-evidence.env` gets written — the
# artifact the operator attaches to #9175 proving the forced race rehearsed correctly:
# NIC-absent birth failed provisioning in the EXPECTED arm, the phase-B NIC attach healed it
# (bootstrap-done), and a post-reboot boot did NOT re-run provisioning (the latch held).
#
# THREE-STATE CONTRACT (same as git-data-rung2-evidence-capture.sh):
#   0 = PASS      — every assertion for the requested mode positive.
#   1 = FAIL      — a required marker is absent while the instrument is verifiably live.
#   2 = TRANSIENT — nothing is known yet, or the instrument itself could not be trusted.
#
# THE HARD PART IS SILENCE. A Better Stack query returning zero rows for a brand-new host is
# AMBIGUOUS — dark boot, wrong credentials, or instrument outage all look the same. The
# ANCHOR resolves it: one query for ANY row from this source in the window (not keyed on the
# rehearsal host — an anchor that is a strict prerequisite of the thing it anchors is not an
# anchor). If the source is live and this host said nothing, the silence is about the host
# (FAIL-adjacent verdicts); if the source is dead, TRANSIENT.
#
# WHAT THIS DOES NOT CLAIM: it reads the Better Stack channel only. Sentry cross-checks are
# out of scope for this rehearsal (the rung2 consult exists for that shape); the phone-home
# channel is the one the provision unit writes every marker to, so a dead Better Stack shows
# TRANSIENT rather than a wrong FAIL.
#
# Usage (under doppler so the Better Stack credentials are injected):
#   doppler run -p soleur -c prd_terraform -- \
#     scripts/followthroughs/inngest-provision-rehearsal-capture.sh \
#       --host-name soleur-inngest-rehearsal-<run-id> --mode phase-a \
#       --evidence-url https://github.com/jikig-ai/soleur/actions/runs/<run-id> \
#       [--out <path>] [--since <ISO>] [--window '2 HOUR']
set -uo pipefail

# REFUSE TO RUN UNDER xtrace WITH A LIVE CREDENTIAL BOUND (#7797 precedent). This script binds
# the warehouse read credential via the query transport; a traced run would log it.
case "$-" in
  *x*)
    if [ -n "${BETTERSTACK_QUERY_PASSWORD:+x}${BETTERSTACK_LOGS_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

# A TERMINAL SENTINEL, PRINTED ON EVERY EXIT PATH. The workflow wraps this script in
# `doppler run`, which exits 1 on ITS OWN failures — the same code this script uses for
# FAIL. Without a sentinel the wrapper cannot tell "the rehearsal failed" from "the capture
# never ran a line".
trap 'printf "INNGEST_PROVISION_CAPTURE_VERDICT=%s\n" "$?"' EXIT

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# Env override is the TEST SEAM, and the only one: the suite stubs the query transport rather
# than the decision function, so every arm exercises the real branching.
QUERY="${BETTERSTACK_QUERY_SH:-${REPO_ROOT}/scripts/betterstack-query.sh}"

HOST_NAME=""
EVIDENCE_URL=""
MODE=""
OUT=""
WINDOW="2 HOUR"
SINCE=""
REBOOT_SINCE=""
# The ">= 2 attempts" property is a CONSTANT of the rehearsal requirement (the plan names it —
# the retry loop must demonstrably retry NIC-less), not an operator knob; it stays a named
# constant so the want lines below read it rather than a magic 2.
MIN_ATTEMPTS=2

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host-name)     HOST_NAME="${2:-}"; shift 2 || shift ;;
    --evidence-url)  EVIDENCE_URL="${2:-}"; shift 2 || shift ;;
    --mode)          MODE="${2:-}"; shift 2 || shift ;;
    --out)           OUT="${2:-}"; shift 2 || shift ;;
    --window)        WINDOW="${2:-}"; shift 2 || shift ;;
    --since)         SINCE="${2:-}"; shift 2 || shift ;;
    # post-reboot only: the ISO timestamp recorded immediately BEFORE the reboot action —
    # the latch claim is "no provision rows after this boundary".
    --reboot-since)  REBOOT_SINCE="${2:-}"; shift 2 || shift ;;
    --) shift ;;
    *) echo "unknown argument: $1" >&2; exit 64 ;;
  esac
done

# assert_fixture_dir guards the evidence path before a writer roots at the caller's CWD.
# Byte-identical to the canonical definition in plugins/soleur/test/test-helpers.sh, whose
# equality fixture-dir-operand-assert asserts across every tracked copy; do not reword it.
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

case "$MODE" in
  phase-a|phase-b|post-reboot) ;;
  *) echo "usage: inngest-provision-rehearsal-capture.sh --host-name soleur-inngest-rehearsal-<run-id> --mode <phase-a|phase-b|post-reboot> --evidence-url <url> [--out <path>] [--since ISO] [--reboot-since ISO] [--window '<n> UNIT']" >&2; exit 64 ;;
esac
if [[ -z "$HOST_NAME" ]]; then
  echo "usage: --host-name is required" >&2; exit 64
fi
[[ -n "$OUT" ]] || OUT="${REPO_ROOT}/apps/web-platform/infra/inngest-provision-rehearsal-evidence.env"

# THE HOST NAME IS INTERPOLATED INTO SQL, so it is validated rather than trusted — AND it is
# constrained to rehearsal hosts. This script's caller may project matched rows into a public
# Actions log on a public repo, so an unconstrained reader is one flag away from exporting
# production boot telemetry. `soleur-inngest` (the PRODUCTION scheduler) satisfies a bare
# charset check perfectly; the trailing hyphen after `rehearsal-` is load-bearing for the
# same reason it is in the orphan sweep: `soleur-inngest` is a prefix of the rehearsal names.
# NO OVERRIDE FLAG — reading production boot telemetry is a different tool.
if [[ ! "$HOST_NAME" =~ ^soleur-inngest-rehearsal-[A-Za-z0-9._-]+$ ]]; then
  echo "refusing: --host-name must match ^soleur-inngest-rehearsal-[A-Za-z0-9._-]+$ — it is interpolated into the Better Stack SQL, AND this route may only read rehearsal hosts (never the production soleur-inngest). Got: ${HOST_NAME}" >&2
  exit 64
fi

# THE RUN COUPLING: --evidence-url must name the same run the host name encodes — the pair
# binds a measured rehearsal to the run whose log proves it (#8010 Guard-4 precedent).
# End-anchored and whitespace-free so a crafted CLI URL cannot inject extra lines into OUT.
if [[ ! "$EVIDENCE_URL" =~ ^https://github\.com/jikig-ai/soleur/actions/runs/[0-9]+(/[^[:space:]]*)?$ ]]; then
  echo "refusing: --evidence-url must be an Actions run URL for this repository (https://github.com/jikig-ai/soleur/actions/runs/<id>). Got: ${EVIDENCE_URL}" >&2
  exit 64
fi
_url_run_id="${EVIDENCE_URL#https://github.com/jikig-ai/soleur/actions/runs/}"
_url_run_id="${_url_run_id%%/*}"
_url_run_id="${_url_run_id%%\?*}"
_host_run_id="${HOST_NAME#soleur-inngest-rehearsal-}"
if [[ "$_host_run_id" != "$_url_run_id" ]]; then
  echo "refusing: --host-name and --evidence-url name DIFFERENT runs (host suffix '${_host_run_id}', url run id '${_url_run_id}')." >&2
  exit 64
fi

# --window and --since reach the WHERE clause, so they get the same treatment as --host-name.
if [[ ! "$WINDOW" =~ ^[0-9]+[[:space:]]+(MINUTE|HOUR|DAY|WEEK|MONTH)$ ]]; then
  echo "refusing: --window must be '<n> MINUTE|HOUR|DAY|WEEK|MONTH' (it is interpolated into the Better Stack SQL). Got: ${WINDOW}" >&2
  exit 64
fi
# FLOOR: inngest-server-probe.timer emits SOLEUR_SYSTEMD_JOURNALD_CONTROL hourly
# (OnUnitActiveSec=1h + AccuracySec=1min), so a --window under 61 minutes can end below
# the worst emit gap on manual --window-only (no --since) captures. The workflow's default
# '2 HOUR' clears this; refuse smaller.
_win_n="${WINDOW%%[[:space:]]*}"
_win_unit="${WINDOW##*[[:space:]]}"
case "$_win_unit" in
  MINUTE) _win_min=$(( 10#${_win_n} )) ;;
  HOUR)   _win_min=$(( 10#${_win_n} * 60 )) ;;
  DAY)    _win_min=$(( 10#${_win_n} * 1440 )) ;;
  WEEK)   _win_min=$(( 10#${_win_n} * 10080 )) ;;
  MONTH)  _win_min=$(( 10#${_win_n} * 43200 )) ;;
esac
# 61 not 60: AccuracySec=1min jitter means the worst emit gap is ~61 minutes, so
# an exactly-1-hour window can still slip between emits.
if (( _win_min < 61 )); then
  echo "refusing: --window '${WINDOW}' is under the control row's worst emit gap (~61m: hourly timer plus AccuracySec jitter) — a --window-only control read cannot be satisfied below that." >&2
  exit 64
fi
_ISO_TS_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$'
for _ts_flag in since reboot-since; do
  case "$_ts_flag" in
    since)        _ts_val="$SINCE" ;;
    reboot-since) _ts_val="$REBOOT_SINCE" ;;
  esac
  if [[ -n "$_ts_val" && ! "$_ts_val" =~ $_ISO_TS_RE ]]; then
    echo "refusing: --${_ts_flag} must be YYYY-MM-DDTHH:MM:SS (UTC, no zone suffix). Got: ${_ts_val}" >&2
    exit 64
  fi
done
if [[ "$MODE" == post-reboot && -z "$REBOOT_SINCE" ]]; then
  echo "refusing: --mode post-reboot requires --reboot-since (the timestamp recorded before the reboot action — without it 'no rows after the boundary' has no boundary)." >&2
  exit 64
fi
if ! [[ "$MIN_ATTEMPTS" =~ ^[0-9]+$ ]] || (( MIN_ATTEMPTS < 1 )); then
  echo "refusing: --min-attempts must be a positive integer. Got: ${MIN_ATTEMPTS}" >&2
  exit 64
fi

[[ -r "$QUERY" ]] || { echo "TRANSIENT: query transport ${QUERY} not found." >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "TRANSIENT: jq is required for the field-true systemd-path control count." >&2; exit 2; }

# ── Query helpers ────────────────────────────────────────────────────────────
# Mode-1 raw SQL against the source union (hot window + s3 archive). The host-name substring
# filter covers BOTH row shapes this host emits: phone-home JSON rows carry
# "host":"<hostname>" in the raw payload, and vector-shipped journald rows embed the
# hostname in the syslog header.
BS_SRC="(SELECT dt, raw FROM remote(\$BS_TABLE) UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)"

# bs_query <sql> — runs the transport; rc on failure is propagated by callers.
bs_query() {
  local out
  out="$(bash "$QUERY" "$1")" || return 1
  # An HTTP-200 ClickHouse exception is NOT an empty result set — curl -f passes it and the
  # body parses to zero rows, which the callers would read as "the host said nothing". Treat
  # exception-shaped bodies as transport faults so they read TRANSIENT, never a verdict.
  if grep -qE 'DB::Exception|Code: [0-9]+\.|"exception"' < <(printf '%s' "$out"); then
    printf '%s' "$out" >&2; return 1
  fi
  printf '%s' "$out"
}

# WHERE arm shared by every host-scoped query. SINCE pins to this run's window start when
# given (a re-run ATTEMPT reuses the run id, so an unpinned read could surface the previous
# attempt's rows); otherwise the --window bound applies.
host_where() {
  if [[ -n "$SINCE" ]]; then
    # 'UTC' pins the session timezone — a naive datetime parses in the ClickHouse session
    # TZ, and a shifted bound would re-admit a previous life's rows on a same-run-id re-run.
    # parseDateTime64BestEffort(s, precision, tz) — arg 2 is PRECISION, not the zone
    # ('UTC' there is Code 43 ILLEGAL_TYPE_OF_ARGUMENT, proven live against Better Stack).
    printf "dt > parseDateTime64BestEffort('%s', 3, 'UTC') AND" "$SINCE"
  else
    printf "dt > now() - INTERVAL %s AND" "$WINDOW"
  fi
}

echo "capture: mode=${MODE} host=${HOST_NAME} window=${WINDOW}${SINCE:+ since=${SINCE}}"

# ── ANCHOR: is this source answering at all? ─────────────────────────────────
# NOT keyed on this host (see header). A zero-row answer means the instrument is dead, not
# the host — TRANSIENT, never FAIL.
ANCHOR_SQL="SELECT count() AS n FROM ${BS_SRC} WHERE $(host_where) raw != '' LIMIT 1 FORMAT JSONEachRow"
# NOT 2>/dev/null: a suppressed transport error is an undiagnosable TRANSIENT loop —
# the first real run polled an ILLEGAL_TYPE_OF_ARGUMENT for 20 minutes and the only
# diagnostic was 'anchor query failed'. Exceptions go to stderr where the run log sees them.
ANCHOR_ROWS="$(bs_query "$ANCHOR_SQL")" || {
  echo "TRANSIENT: the anchor query itself failed — the instrument cannot be trusted right now." >&2
  exit 2
}
ANCHOR_N="$(printf '%s' "$ANCHOR_ROWS" | jq -r 'try (.n | tonumber) catch 0' 2>/dev/null | head -1)"
if [[ ! "$ANCHOR_N" =~ ^[0-9]+$ ]] || (( ANCHOR_N == 0 )); then
  echo "TRANSIENT: zero rows from the source in the window — the instrument is silent, not the host." >&2
  exit 2
fi
echo "  anchor: source is answering (${ANCHOR_N} rows in window)"

# ── Host rows ────────────────────────────────────────────────────────────────
HOST_SQL="SELECT dt, raw FROM ${BS_SRC} WHERE $(host_where) position(raw, '\"host\":\"${HOST_NAME}\"') > 0 ORDER BY dt DESC LIMIT 2000 FORMAT JSONEachRow"
HOST_ROWS="$(bs_query "$HOST_SQL")" || {
  echo "TRANSIENT: the host-row query failed after a live anchor — transport fault." >&2
  exit 2
}

# Needles match the `stage=<name>` FIELD SHAPE, not the bare marker: an exit row's
# `why=$last_stage` echoes the previous stage verbatim, and a substring grep would count an
# early death's `why=provision-attempt-start` as a start. Every marker this script counts is
# phone-home emitted, so `stage=` is present in both the message text and the JSON field.
count_stage() { # <stage-name-or-prefix> — count rows carrying this host's name AND the stage
  printf '%s\n' "$HOST_ROWS" | grep -cF -- "stage=$1" 2>/dev/null || true
}
count_done() { # stage=bootstrap-done WITHOUT -DEGRADED (a degraded success writes NO latch)
  printf '%s\n' "$HOST_ROWS" | grep -cE 'stage=bootstrap-done([^-]|$)' 2>/dev/null || true
}

# IID DISCOVERY + JOIN. Every provision-family marker carries iid=<cloud-init instance-id>
# in its detail (`provision-unit-armed` is emitted once per host life and carries it first).
# Once the iid is resolved, provision-family counts are joined on it — on a same-run-id
# re-run the window bound alone cannot exclude a previous life's rows when a bound lands
# inside it, and the iid is the per-boot discriminator. private_nic_* markers carry `boot=`,
# not `iid=`, and stay host+window scoped. When IID is empty or the shared `unknown`
# fallback, the join silently degrades to host+window — noted in the row below so a verdict
# read knows which binding it got.
IID="$(printf '%s\n' "$HOST_ROWS" | grep -oE 'iid=[A-Za-z0-9._-]+' | head -1 | sed 's/^iid=//')"
IID="${IID:-}"
IID_JOINED=0
if [[ -n "$IID" && "$IID" != "unknown" && "$IID" != "$HOST_NAME" ]]; then
  IID_JOINED=1
  echo "  iid resolved: ${IID} (provision-family counts are iid-joined)"
elif [[ -n "$IID" ]]; then
  echo "  iid resolved to the shared fallback (${IID}) — counts are host+window scoped, NOT iid-joined"
else
  echo "  iid: no iid= field found yet (no armed/attempt rows)"
fi
count_iid() { # <stage-substr> — provision-family count, iid-joined when the join resolved
  if [[ "$IID_JOINED" -eq 1 ]]; then
    printf '%s\n' "$HOST_ROWS" | grep -F -- "stage=$1" | grep -cF "iid=${IID}" 2>/dev/null || true
  else
    count_stage "$1"
  fi
}

# VERDICT SEMANTICS, matched to the poll loop that calls this: FAIL is for a VIOLATION — a
# marker exists that the property forbids — which no further polling can heal. An ABSENT
# required marker is TRANSIENT, not FAIL: the marker may simply not have been emitted yet,
# and the workflow's own poll deadline is what converts "never arrived" into job failure.
# A capture that reported FAIL for "not yet" would burn a paid host on a timing accident.
violated=0   # a forbidden row exists -> FAIL
missing=""   # a required row is absent   -> TRANSIENT (poll again)
note() { printf '  %s\n' "$1"; }
ok()   { note "PASS: $1"; }
viol() { note "VIOLATION: $1"; violated=1; }
want() { note "WAIT: $1"; missing="${missing}$1; "; }

# FORBIDDEN IN EVERY MODE (#9939 + #9962): a `Failed to start <unit>*` journal row for any of
# the conditioned units is the false-failure shape the ConditionPathExists= conditions remove,
# and this channel must never carry it — the LUKS trio's #9939 conditions now cover the flip
# pair, the provision unit, the heartbeat and vector/server units, so the needle covers the
# `inngest`, `vector` and `soleur-inngest` unit-name prefixes (journald text is unit-name-first;
# a bare `inngest` prefix would be blind to `Failed to start vector.service` and
# `Failed to start soleur-inngest-provision.service` — review P2). A real start failure of any
# named unit is a verdict either way — including the designed-loud transients (heartbeat ping
# failure, probe failure), whose rows now fail the capture where the luks-only needle passed
# them silently: a rehearsal with a failing inngest unit is a failed rehearsal.
# The needle is the systemd journal TEXT, not a stage= field: these rows are journald/systemd
# rows, not phone-home markers. Counted against the mode's own row set —
# HOST_ROWS for phase-a/phase-b (this run's window), POST_ROWS for post-reboot (post-boundary).
# Journald rows carry no iid=, so the count is host+window scoped by design: the workflow's
# always-on --since bound is what excludes a prior life's storm rows on a re-capture. This is
# DETECTION, not prevention — the unit conditions are the preventive layer; the observed
# storm's rows demonstrably shipped to this source (run 38031062344) — the delivery path
# is now pinned and documented (#9963, ADR-286): Source 1's PRIORITY 3-4 OR-arm admits the
# SYSLOG_IDENTIFIER=systemd rows, and systemd_path_check below attests it stays live in
# phase-b and post-reboot (where inngest-server-probe and vector.service exist).
# SYSTEMD-ROW SCOPED, not needle-text alone: the phrase also rides inside unrelated log
# bodies — the inngest-server control API ships GitHub webhook payloads, and issue #9939's
# own title IS the needle text (measured 2026-10-10: 10 false matches attributed to
# host_name=soleur-inngest-prd, ident=doppler, _COMM=inngest). A real failure row carries
# "SYSLOG_IDENTIFIER":"systemd" (measured on the run-38031062344 storm rows, which also
# carry UNIT=/JOB_RESULT=failed) or the journald console form systemd[N]:. grep -c consumes
# all input, so no SIGPIPE.
count_inngest_failed() {  # note: intentionally TEXT-level (the sibling control went
    # field-true under review) — a forged doppler row can only manufacture false
    # VIOLATIONS here, the honest loud direction; upgrading it is not in this PR's
    # blast radius. The systemd path itself is field-bound by systemd_path_check.
  # The {0,N} gaps tolerate the JSONEachRow-serialized escape (\" is a wire char) as well as
  # the unescaped ":"/= forms; a doppler/inngest row carries a non-systemd identifier, no
  # UNIT=<unit> field, and no systemd[N]: console prefix, so it cannot match. The
  # UNIT arm covers a wire shape that drops SYSLOG_IDENTIFIER but keeps the journald
  # job-done fields (measured storm rows carry both). The `[="]` anchor is load-bearing:
  # `UNIT.{0,12}inngest` would also match `"_SYSTEMD_UNIT":"inngest-server.service"` — the
  # doppler-tagged FP row — while a journald `UNIT` field is always `"UNIT":` or `UNIT=`.
  # The BOOT_STAGE exclusion is the embedded-journalctl guard (review P2): post-boot-health
  # rows carry `journalctl -u ... -n` output verbatim in jl=, which can embed a PRIOR life's
  # `systemd[N]: Failed to start` text into a current-life row — a real systemd failure row
  # never carries the SOLEUR_INNGEST_BOOT_STAGE marker. Two residuals remain: (1) a
  # non-systemd, non-BOOT_STAGE row embedding journal-shaped text could still trip both
  # filters — errs toward VIOLATION, which is the honest direction for an evidence artifact;
  # (2) the SAME exclusion drops a real current-life failure whose only shipped copy is
  # embedded journal text inside a BOOT_STAGE row — errs toward silence in exactly the
  # dark-journald state `bootstrap-failure-journal` exists for. That loss is bounded: a
  # genuinely failed unit emits no `bootstrap-done`, so the mode markers still gate the
  # verdict to TRANSIENT rather than false-PASS.
  printf '%s\n' "$1" |
    grep -v 'SOLEUR_INNGEST_BOOT_STAGE' |
    grep -E 'Failed to start (inngest|vector|soleur-inngest)' |
    grep -cE 'SYSLOG_IDENTIFIER.{0,8}systemd|[="]UNIT.{0,12}(inngest|vector|soleur-inngest)|systemd\[[0-9]+\]' 2>/dev/null || true
}
inngest_failed_check() { # <row-set> [violation-only|phase-b-exempt-provision] — viol on any `Failed to start <tracked-unit>*` row
  local rows="$1" mode="${2:-}" n_inngest_failed n_prov_exempt=0 tagged prov_exempt_jq
  case "$mode" in
    ""|violation-only|phase-b-exempt-provision) ;;
    *) echo "refusing: unknown inngest_failed_check mode: ${mode}" >&2; exit 64 ;;
  esac
  if [[ "$mode" == "phase-b-exempt-provision" ]]; then
    # (#14638, CTO Item 2 + Item 2-r2 Option 2A-r2): Phase-B Vector startup backfills Phase-A
    # journald rows with ingest-time dt > phase-b-since.txt (and an in-flight pre-convergence
    # retry can also finish after phase-b-since.txt). Exempt ONLY rows whose outer/inner JSON
    # and raw-line invariants prove a single genuine SYSLOG_IDENTIFIER=="systemd" /
    # UNIT=="soleur-inngest-provision.service" retry with no \uXXXX, sibling, Unicode/NEL, or
    # duplicate-key smuggling. Single-pass jq -Rr partition emits "E" (exempt) or "K:"+.
    # (keep); both jq and LC_ALL=C sed exit codes fail closed to TRANSIENT (exit 2) in the
    # main shell.
    # shellcheck disable=SC2016
    prov_exempt_jq='
      def outer_obj: (try (fromjson | objects) catch null) // null;
      def inner_obj($o): (try ($o.raw | strings | fromjson | objects) catch null) // null;
      def is_prov_retry:
        (contains("SOLEUR_INNGEST_BOOT_STAGE") | not)
        and (test("\\\\u[0-9A-Fa-f]{4}") | not)
        and test("Failed to start soleur-inngest-provision\\.service")
        and (([scan("Failed to start[[:space:]]")] | length) == 1)
        and (([scan("\\\\\"UNIT\\\\\"")] | length) <= 1)
        and (([scan("\\\\\"SYSLOG_IDENTIFIER\\\\\"")] | length) <= 1)
        and (([scan("\\\\\"JOB_RESULT\\\\\"")] | length) <= 1)
        and (([scan("(^|[{,])[[:space:]]*\"raw\"[[:space:]]*:")] | length) == 1)
        and (outer_obj as $o | if $o == null or (($o | keys) != ["dt","raw"]) then false else
          inner_obj($o) as $r | if $r == null then false else
            ($r.SYSLOG_IDENTIFIER == "systemd")
            and ($r.UNIT == "soleur-inngest-provision.service")
            and ((($r | has("JOB_RESULT")) | not) or $r.JOB_RESULT == "failed")
            and (($r.message | type) == "string")
            and (($r | del(.message) | tojson | test("Failed to start[[:space:]]")) | not)
            and (($r.message | test("[\\x{00}-\\x{1f}\\x{7f}\\x{85}\\x{2028}\\x{2029}]")) | not)
            and ($r.message | test("\\AFailed to start soleur-inngest-provision\\.service(\\.| - [^\\x{00}-\\x{1f}\\x{7f}\\x{85}\\x{2028}\\x{2029}]*)?\\z"))
          end
        end);
      if is_prov_retry then "E" else "K:" + . end
    '
    if ! tagged="$(printf '%s\n' "$rows" | jq -Rr -- "$prov_exempt_jq")"; then
      echo "TRANSIENT: phase-b provision-retry partition failed (jq error)." >&2
      exit 2
    fi
    if ! rows="$(printf '%s\n' "$tagged" | LC_ALL=C sed -n 's/^K://p')"; then
      echo "TRANSIENT: phase-b provision-retry strip failed (sed error)." >&2
      exit 2
    fi
    n_prov_exempt="$(printf '%s\n' "$tagged" | grep -cxF 'E' || true)"
    if (( n_prov_exempt > 0 )); then
      note "info: exempted ${n_prov_exempt} Phase-B 'Failed to start soleur-inngest-provision.service' retry row(s) (expected forced-race Phase-A backfill / pre-convergence retries; other tracked units and post-reboot stay strict, #14638)"
    fi
  fi
  n_inngest_failed="$(count_inngest_failed "$rows")"
  if (( n_inngest_failed > 0 )); then
    viol "${n_inngest_failed} 'Failed to start (inngest|vector|soleur-inngest)*' journal row(s) — a tracked unit failed to start (pre-staging ordering noise or a genuine start failure; both are verdicts, #9939+#9962)"
  elif [[ "$mode" == "violation-only" ]]; then
    note "info: zero 'Failed to start' rows observed (systemd-path control check deferred to phase-b/post-reboot; inngest-server-probe + vector.service install during phase-b bootstrap)"
  else
    ok "zero 'Failed to start' journal rows for tracked units"
  fi
}

# FORBIDDEN IN EVERY MODE (#9786): the first-boot LUKS stage's unpointed-arm refusal. A rehearsal host
# renders a `rehearsal_*` Doppler config with NO pointer and a raw volume, which is exactly the one state
# in which the template may luksFormat. `stage=unpointed_raw_refused` on this host means the allowlist
# and the rehearsal config disagree (a renamed config prefix), i.e. the rehearsal no longer exercises the
# format arm it exists to rehearse, and no further polling heals it. The stage name is set before the
# guard so the luks_err row and the inngest-luks-FAILED phone-home both carry it.
unpointed_refused_check() { # <row-set> — viol on any stage=unpointed_raw_refused row
  local n_refused
  # ANCHORED on the row shape, never the bare token: #9786's own title/body and any webhook payload that quotes
  # the stage name would otherwise read as a violation (the same false-positive class #9939 narrowed
  # luks_failed_check for). The two real shapes both end the stage in `rc=`: the luks_emit row, and the
  # inngest-luks-FAILED phone-home that carries `stage=<name> rc=<n>` in its detail.
  n_refused="$(printf '%s\n' "$1" | grep -cE '(SOLEUR_INNGEST_LUKS_STAGE stage=|inngest-luks-FAILED.{0,80}stage=)unpointed_raw_refused rc=' 2>/dev/null || true)"
  (( n_refused > 0 )) \
    && viol "${n_refused} stage=unpointed_raw_refused row(s) — the unpointed LUKS arm refused to format on a rehearsal host (the allowlist and the rehearsal Doppler config disagree, #9786)" \
    || ok "zero stage=unpointed_raw_refused rows"
}

# POSITIVE CONTROL FOR THE systemd-TAGGED PATH (#9963). The `ok` above — "zero 'Failed to
# start' journal rows" — is only as good as the channel that would carry such a row: a
# silently dead SYSLOG_IDENTIFIER=systemd delivery path reads as a green zero on every
# phase-b and post-reboot capture. The control row is emitted by inngest-server-probe.service
# (installed by inngest-bootstrap.sh PROBESCRIPTEOF and shipped by vector.service VECTOREOF
# during phase-b) as `logger -t systemd -p err "SOLEUR_SYSTEMD_JOURNALD_CONTROL ..."` and
# rides the SAME inngest_journald PRIORITY 3-4 admission arm a real failure row does, so its
# presence in the mode's bounded window proves the discriminated path is live. The stage set
# mirrors count_inngest_failed's exclusions — marker grep + BOOT_STAGE filter — but the
# decisive stage is own-field extraction, not a text fragment: a doppler/inngest row
# quoting the marker text, the field pair, or this recipe verbatim cannot satisfy it
# because jq reads the row's OWN SYSLOG_IDENTIFIER (the measured contamination class:
# control-API webhook payloads ship issue titles verbatim). Field-true, not
# payload-scoped: the message text may differ arbitrarily; only marker + own-field
# tag bind.
count_systemd_path_control() { # <row-set> — control rows carried on the systemd tag
  # FIELD-TRUE binding, not a text anchor: each candidate row's own SYSLOG_IDENTIFIER
  # field is compared inside jq (`select(.SYSLOG_IDENTIFIER == "systemd") | "1"`) so JSON
  # `\n` escapes cannot split across lines into a spurious `systemd` line before grep. A
  # doppler/webhook payload row can quote the marker, the field pair, and even this repo's
  # own recipe verbatim — its OWN field is still `doppler` (the measured contamination class,
  # and the security-review P2 the text-level anchor could not close). Non-JSON raws
  # (BOOT_STAGE phone-home lines, plain markers) fail the inner fromjson and drop out; the
  # explicit BOOT_STAGE grep stays as documented defense for embedded journalctl excerpts.
  printf '%s\n' "$1" |
    grep -F 'SOLEUR_SYSTEMD_JOURNALD_CONTROL' |
    grep -v 'SOLEUR_INNGEST_BOOT_STAGE' |
    jq -Rr 'try (fromjson | .raw | fromjson | select(.SYSLOG_IDENTIFIER == "systemd") | "1") // empty' 2>/dev/null |
    grep -cxF '1' || true
}
systemd_path_check() { # <row-set> — want while the systemd path is unproven in this window
  local n_control
  n_control="$(count_systemd_path_control "$1")"
  (( n_control >= 1 )) \
    && ok "systemd-path control row observed (SOLEUR_SYSTEMD_JOURNALD_CONTROL on SYSLOG_IDENTIFIER=systemd, n=${n_control}) — the systemd-tagged delivery path is proven live" \
    || want "systemd-path control row absent (SOLEUR_SYSTEMD_JOURNALD_CONTROL tagged SYSLOG_IDENTIFIER=systemd, n=${n_control}) — a zero 'Failed to start' count rides an unproven channel until it lands"
}

if [[ -z "$IID" && -z "$(printf '%s' "$HOST_ROWS" | tr -d '[:space:]')" ]]; then
  # Zero host rows with a live anchor is "dark so far", not "dark forever".
  echo "TRANSIENT (${MODE}): the source is answering but this host has emitted nothing yet — keep polling; the poll deadline owns the terminal verdict." >&2
  exit 2
fi

case "$MODE" in
  phase-a)
    # THE FORCED RACE'S EXPECTED-FAILURE FACE. Required, all for this host:
    #   provision-unit-armed            — the unit was armed on this boot
    #   >= MIN_ATTEMPTS provision-attempt-start — the retry loop actually retried
    #   >= 1 private_nic_timeout OR provision-nic-ABSENT — the NIC-absent failure was OBSERVED
    #   zero bootstrap-done             — nothing provisioned while the NIC was absent
    n_armed="$(count_iid provision-unit-armed)"
    n_nic_fail=$(( $(count_stage private_nic_timeout) + $(count_iid provision-nic-ABSENT) ))
    n_done="$(if [[ "$IID_JOINED" -eq 1 ]]; then printf '%s\n' "$HOST_ROWS" | grep -E 'stage=bootstrap-done([^-]|$)' | grep -cF "iid=${IID}" 2>/dev/null || true; else count_done; fi)"
    (( n_done > 0 )) && viol "bootstrap-done emitted while the NIC was absent (n=${n_done}) — the provision path RAN WITHOUT the private net; this is the property under test, broken" || ok "no bootstrap-done while the NIC was absent"
    (( n_armed >= 1 ))           && ok "provision-unit-armed emitted for this host" || want "provision-unit-armed (n=${n_armed})"
    # Distinct attempt numbers, not row count: the UNION ALL legs can both return the same
    # row, so a single attempt landing in hot+archive would otherwise satisfy "retried".
    n_start_distinct="$(printf '%s\n' "$HOST_ROWS" | grep -oE 'stage=provision-attempt-start.{0,40}attempt=[0-9]+' | sort -u | wc -l | tr -d ' ')"
    (( n_start_distinct >= MIN_ATTEMPTS )) && ok "distinct provision-attempt-start attempts ${n_start_distinct} >= ${MIN_ATTEMPTS} (the retry loop retried NIC-less)" || want "distinct provision-attempt-start attempts ${n_start_distinct} >= ${MIN_ATTEMPTS} (the retry loop retried NIC-less)"
    (( n_nic_fail >= 1 ))        && ok "NIC-absent failure observed (private_nic_timeout/provision-nic-ABSENT n=${n_nic_fail})" || want "NIC-absent failure observed (private_nic_timeout/provision-nic-ABSENT n=${n_nic_fail})"
    # NO systemd_path_check in phase-a (ADR-286 / #13777): neither inngest-server-probe.*
    # (inngest-bootstrap.sh PROBESCRIPTEOF) nor vector.service (inngest-bootstrap.sh VECTOREOF)
    # exists on disk until phase-b runs inngest-bootstrap.sh after NIC attach; all phase-a
    # markers ride direct-HTTP inngest-boot-phone-home.sh. Per ADR-286 Decision §2, run
    # inngest_failed_check() in violation-only mode here — never emit PASS: zero 'Failed to
    # start' on an unshipped journald channel; phase-b and post-reboot enforce
    # systemd_path_check(). Phase-A journald rows backfilled when Vector starts in phase-b
    # are disambiguated inside inngest_failed_check() under phase-b-exempt-provision (#14638).
    inngest_failed_check "$HOST_ROWS" violation-only
    unpointed_refused_check "$HOST_ROWS"
    KEY=REHEARSAL_PHASE_A_OBSERVED
    ;;
  phase-b)
    # THE HEALED FACE is bootstrap-done ALONE — it is strictly stronger than
    # `private_nic_ok`: it can only be emitted after nic_present, zot login, the pull, the
    # isolation self-check and the bootstrap itself. `private_nic_ok` is NOT required
    # because it is unreachable in the happy path — soleur-inngest-nic-wait (its only
    # emitter) runs only when nic_present FAILS at attempt start, and after the Phase-B
    # attach converges the very next attempt sees the IP already configured and skips the
    # wait entirely (architecture-review finding: the marker lands only on the coin-flip
    # where the attach completes inside an in-flight 150 s wait window — a timing hope the
    # plan rejects). Failed attempts inside the window are likewise EXPECTED (the unit
    # retries), so exit rows are reported, not required-zero.
    n_ok="$(count_stage private_nic_ok)"
    n_done="$(if [[ "$IID_JOINED" -eq 1 ]]; then printf '%s\n' "$HOST_ROWS" | grep -E 'stage=bootstrap-done([^-]|$)' | grep -cF "iid=${IID}" 2>/dev/null || true; else count_done; fi)"
    n_exit="$(count_iid provision-attempt-exit-)"
    (( n_done >= 1 )) && ok "bootstrap-done emitted for this host (implies nic_present + zot + isolation + bootstrap all ran)" || want "bootstrap-done emitted for this host (n=${n_done})"
    note "info: ${n_exit} provision-attempt-exit-* row(s) in window (retries before convergence are expected); private_nic_ok n=${n_ok} (informational — emitted only when the wait actually ran)"
    # Bound to --since-scoped HOST_ROWS (same-run-id re-run isolation): inngest-bootstrap.sh
    # starts inngest-server-probe.service and vector.service strictly after phase-b-since.txt
    # and before bootstrap-done, so both the control row's journald .timestamp and Better
    # Stack ingest_time land strictly > phase-b-since.txt (and pre-since rows from a prior
    # attempt are excluded). Evaluates BEFORE inngest_failed_check() so WAIT dominates
    # zero-failed on a dark channel. inngest_failed_check() runs with
    # phase-b-exempt-provision (#14638) to exempt genuine forced-race
    # soleur-inngest-provision.service retries while keeping every other tracked unit and
    # post-reboot strict.
    systemd_path_check "$HOST_ROWS"
    inngest_failed_check "$HOST_ROWS" phase-b-exempt-provision
    unpointed_refused_check "$HOST_ROWS"
    KEY=REHEARSAL_PHASE_B_RECOVERY
    ;;
  post-reboot)
    # THE LATCH FACE: after the reboot boundary, the per-boot token-restage anchor MUST re-emit
    # ON THE PHONE-HOME CHANNEL (stage=bs-token-restaged — the direct-curl emitter every
    # provision marker also rides), and ZERO provision markers may appear. Anchoring on the
    # logger'd `SOLEUR_INNGEST_BS_TOKEN_RESTAGED` line instead would vouch via VECTOR — a
    # different channel than the silence being asserted — and a host whose latch failed while
    # its phone-home path was dead would read restage=1 + provision=0: a false PASS on the
    # property this leg exists to prove. The boundary timestamp is recorded BEFORE the API
    # call and `dt` is ingest-time, so a delayed pre-boundary row can read post-boundary —
    # that direction errs conservative (false FAIL, never false PASS).
    POST_ROWS="$(bs_query "SELECT dt, raw FROM ${BS_SRC} WHERE dt > parseDateTime64BestEffort('${REBOOT_SINCE}', 3, 'UTC') AND position(raw, '\"host\":\"${HOST_NAME}\"') > 0 ORDER BY dt DESC LIMIT 2000 FORMAT JSONEachRow")" \
      || { echo "TRANSIENT: the post-reboot query failed after a live anchor." >&2; exit 2; }
    n_restage="$(printf '%s\n' "$POST_ROWS" | grep -cE 'stage=bs-token-restaged' 2>/dev/null || true)"
    n_provision="$(printf '%s\n' "$POST_ROWS" | grep -cE 'provision-attempt-start|provision-attempt-exit|bootstrap-done|provision-unit-armed' 2>/dev/null || true)"
    (( n_provision > 0 )) && viol "${n_provision} provision marker(s) AFTER the reboot boundary — the latch did not hold (provision re-ran post-reboot)" || ok "zero provision markers after the reboot boundary — the latch held"
    (( n_restage >= 1 ))  && ok "token-restage anchor re-emitted post-reboot ON THE PHONE-HOME CHANNEL (proves this boot ran AND the measured channel is live)" || want "token-restage anchor re-emitted post-reboot (stage=bs-token-restaged n=${n_restage})"
    systemd_path_check "$POST_ROWS"
    inngest_failed_check "$POST_ROWS"
    unpointed_refused_check "$POST_ROWS"
    KEY=REHEARSAL_POST_REBOOT_LATCH
    ;;
esac

if (( violated )); then
  echo "FAIL (${MODE}): a forbidden marker exists — see the table above." >&2
  exit 1
fi
if [[ -n "$missing" ]]; then
  echo "TRANSIENT (${MODE}): still missing — ${missing}" >&2
  exit 2
fi

# ── Evidence write ───────────────────────────────────────────────────────────
assert_fixture_dir "$OUT"
mkdir -p "$(dirname "$OUT")"
{
  printf '# inngest provision forced-race rehearsal evidence — %s\n' "$MODE"
  printf '%s=PASS\n' "$KEY"
  printf 'REHEARSAL_HOST=%s\n' "$HOST_NAME"
  printf 'REHEARSAL_RUN_URL=%s\n' "$EVIDENCE_URL"
  [[ -n "$IID" ]] && printf 'REHEARSAL_IID=%s\n' "$IID"
  printf 'CAPTURED_AT=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  # Self-describing completeness: an always() upload can ship a file carrying only
  # REHEARSAL_PHASE_A_OBSERVED=PASS. Only the post-reboot PASS writes the trailer, so the
  # presence of all three phase keys AND the trailer is the full-evidence contract.
  [[ "$MODE" == post-reboot ]] && printf 'REHEARSAL_COMPLETE=true\n' 
} >> "$OUT"
echo "PASS (${MODE}): appended ${KEY}=PASS to ${OUT}"
exit 0
