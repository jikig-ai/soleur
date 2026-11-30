#!/usr/bin/env bash
# Follow-through probe for #12787: does the dedicated Inngest host RUN the pinned CLI version?
#
# The pin merge is host-inert; the live flip is an owner-authorized host replace tracked in #13203. This probe reads the
# version the host itself reports (`cli_version` in SOLEUR_INNGEST_SERVER_PROBE, hourly, journald -> Vector -> Better
# Stack) and says when it equals the target. It replaces the 7463 probe, which proved that a job succeeded, not which
# version runs.
#
# NOTIFY-ONLY (CTO ruling A, 2026-11-29). The tracker closes by its checklist, never by a script, so nothing here exits
# 0 (the sweeper would close it) or 1:
#   2 = NOT YET           the newest row is not the target version, its server is not active, or the committed pin is
#                         not the target. The normal state until the flip.
#   3 = CANNOT ESTABLISH  credential, query, selector, reader-shape, zero-row, stale-row, version or pin-parse fault.
#   5 = ACTION REQUIRED   the newest fresh row of the serving dedicated host runs the target and the pin agrees: run the
#                         tracker's checklist.
#  78 = refused to run under xtrace with a credential set (#7797).
#
# THE TARGET IS A LITERAL. Comparing the host with the pin instead would report success when the pin is reverted to the
# version still running. The next pin bump edits this line, or retires the probe with its tracker.
#
# ONE ROW DECIDES. Rows are pinned to host, host_name and host_role (the renderer is shared by every host), reduced to
# the newest by `dt` (never by position), and must be at most 3 h old: the timer is hourly, so a newer row than that
# exists unless the host or the channel is dark, and a dark host must not read as flipped.
#
# THE SWEEPER POSTS THIS OUTPUT PUBLICLY: fixed reason tokens, a version and an age only, never a row or reader stderr.
#
# RETIREMENT: with the tracker, delete this file, its .test.sh, the run_suite block in scripts/test-all.sh and the rows in
# scripts/suite-durations.tsv and scripts/suite-shard-legs.tsv (regenerate-shard-manifest.py --incremental --write).
#
# The `${VAR:?}` form is banned here (lint-followthrough-varq-ban.sh). No `set -e`: failures are routed explicitly.
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${BETTERSTACK_QUERY_PASSWORD:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi ;;
esac

TARGET="1.53.0"
MAX_AGE_S=10800

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
QUERY="${INNGEST_SERVING_QUERY_BIN:-$REPO_ROOT/scripts/betterstack-query.sh}"
PIN_TF="${INNGEST_PIN_TF:-$REPO_ROOT/apps/web-platform/infra/inngest.tf}"
NOW="${FOLLOWTHROUGH_NOW:-$(date -u +%s)}"

not_yet() { echo "NOT YET: reason=$1" >&2; exit 2; }
cannot() { echo "CANNOT ESTABLISH: reason=$1" >&2; exit 3; }

unset INNGEST_PROBE_ROW_JQ INNGEST_PROBE_EMITTER INNGEST_PROBE_MARKER
_ipr_lib="${INNGEST_PROBE_ROW_LIB:-$REPO_ROOT/scripts/lib/inngest-probe-row.sh}"
# shellcheck source=scripts/lib/inngest-probe-row.sh
if ! source "$_ipr_lib" || ! declare -F inngest_probe_row_selftest >/dev/null || ! inngest_probe_row_selftest; then
  cannot "selector_unavailable lib=${_ipr_lib}"
fi

missing=""
[ -n "${BETTERSTACK_QUERY_HOST:-}" ] || missing="$missing BETTERSTACK_QUERY_HOST"
[ -n "${BETTERSTACK_QUERY_USERNAME:-}" ] || missing="$missing BETTERSTACK_QUERY_USERNAME"
[ -n "${BETTERSTACK_QUERY_PASSWORD:-}" ] || missing="$missing BETTERSTACK_QUERY_PASSWORD"
[ -z "$missing" ] || cannot "credentials_unprovisioned missing:${missing}"

rows="$("$QUERY" --since 6h --grep "$INNGEST_PROBE_MARKER" --limit 2000 2>/dev/null)"
qrc=$?
[ "$qrc" -eq 0 ] || cannot "query_failed rc=${qrc}"
# A mid-stream warehouse error is a 200 with a non-row line and a truncated tail, which is where the newest rows are.
if ! printf '%s\n' "$rows" | jq -R -s -e 'split("\n") | map(select(test("\\S")))
      | all(.[]; (fromjson? // null) | type == "object" and (.dt | type) == "string" and (.raw | type) == "string")' >/dev/null 2>&1; then
  cannot "reader_untrusted (a line is not a dt/raw row)"
fi

newest="$(printf '%s\n' "$rows" | jq -R -s -c --arg h "${INNGEST_HOST:-soleur-inngest}" --arg hn "${INNGEST_HOST_NAME:-soleur-inngest-prd}" \
  "$INNGEST_PROBE_ROW_JQ"'
    [ split("\n")[] | fromjson? | .dt as $dt | .raw | fromjson?
      | select(type == "object")
      | select(.host == $h and .host_name == $hn)
      | select(inngest_probe_row)
      | select(.message | test(" host_role=dedicated( |$)"))
      | {dt: $dt, message} ]
    | sort_by(.dt) | last // empty' 2>/dev/null)"
jrc=$?
[ "$jrc" -eq 0 ] || cannot "selector_failed jq_rc=${jrc}"
[ -n "$newest" ] || cannot "channel_dark (no dedicated-host probe row in 6h)"

dt="$(jq -r .dt <<<"$newest")"
message="$(jq -r .message <<<"$newest")"
dt_s="$(date -u -d "$dt UTC" +%s 2>/dev/null)" || dt_s=""
case "$dt_s" in ''|*[!0-9]*) cannot "stale_row (unreadable row time)" ;; esac
age=$((NOW - dt_s))
if [ "$age" -gt "$MAX_AGE_S" ] || [ "$age" -lt -300 ]; then cannot "stale_row age_s=${age} max=${MAX_AGE_S}"; fi

field() { printf '%s\n' "$message" | tr ' ' '\n' | sed -n "s/^$1=//p" | head -n 1; }
live="$(field cli_version)"
active="$(field server_active)"
case "$live" in ''|unknown|*[!A-Za-z0-9._+-]*) cannot "version_unreadable" ;; esac

pins="$(sed -nE 's/^[[:space:]]*inngest_cli_version[[:space:]]*=[[:space:]]*"v([^"]+)".*$/\1/p' "$PIN_TF" 2>/dev/null)"
case "$pins" in ''|*$'\n'*) cannot "pin_unreadable (want exactly one active inngest_cli_version)" ;; esac

target_re="^${TARGET//./\\.}(-[A-Za-z0-9._+-]+)?$"
[[ "$live" =~ $target_re ]] || not_yet "not_live live=${live} target=${TARGET}"
[ "$active" = "active" ] || not_yet "not_active live=${live} (the host runs the target but the server is not active)"
[ "$pins" = "$TARGET" ] || not_yet "pin_differs pin=${pins} live=${live} target=${TARGET}"

echo "ACTION REQUIRED: the dedicated host runs ${live} (row ${age}s old) and the committed pin is ${pins}."
echo "                 Run the #13203 checklist; this probe never closes the tracker."
exit 5
