#!/usr/bin/env bash
# Follow-through probe for #12787: is the pinned Inngest CLI version live on the dedicated host?
#
# The pin merge is host-inert; the live flip is an owner-authorized host replace tracked in #13203. This probe reads what
# the host reports about itself (SOLEUR_INNGEST_SERVER_PROBE, hourly, journald -> Vector -> Better Stack); `cli_version`
# there is the installed /usr/local/bin/inngest. It replaces the 7463 probe, which checked that a replace job and the
# next health run succeeded and never read a version.
#
# NOTIFY-ONLY (CTO ruling A, 2026-11-29). The tracker closes by its checklist, never by a script, so the EXIT trap turns
# every exit this file did not decide into 3 (0 would let the sweeper close it; 1 would report a failure). Death by a
# direct signal keeps 128+N (143 for TERM), which the sweeper reports as TRANSIENT; the trap may then still print its
# `unplanned_exit` line, whose `rc=` is the last command's status. The sweeper's own time cap is reported as CANNOT
# ESTABLISH instead. The exits:
#   2 = NOT YET           not_live: the newest row is another version (before the flip, or after a rollback).
#                         not_serving: the target is installed but the row is not http_code=200, server_active=active and
#                         a positive registry_fns (a new host waits here until `op=resume`).
#                         pin_differs: the committed pin is not the target.
#   3 = CANNOT ESTABLISH  credential, query, selector, reader-shape, zero-row, row-time, version or pin-parse fault.
#   5 = ACTION REQUIRED   the newest row is at most 3 h old, has the target, serves by those three fields, and the pin
#                         agrees: run the tracker's checklist, which decides the rest (`sdk_sync` among others).
#  78 = refused to run under xtrace with a credential set (#7797).
#
# THE TARGET IS A LITERAL. Comparing the host with the pin instead would report success when the pin is reverted to the
# version still running. The next pin bump edits this line, or retires the probe with its tracker.
#
# ONE ROW DECIDES. Rows are pinned to host, host_name and host_role (the renderer is shared by every host) and reduced to
# the newest by the host's own journald `timestamp`. `dt` is the warehouse's receive time, so a drained backlog would
# make an old row look fresh. Rows that share the newest timestamp must agree. The timer is hourly, so 3 h is two missed
# rows; a host that goes dark right after the flip can read as live for up to 3 h.
#
# THE SWEEPER POSTS THIS OUTPUT PUBLICLY: fixed text, shape-checked values, return codes, variable names and the selector
# path, and the shell's own diagnostics, never a row. Reader stderr is dropped except its value-free SOLEUR_CREDENTIAL_REFUSED marker.
#
# RUN: doppler run -p soleur -c prd_terraform -- bash scripts/followthroughs/inngest-cli-version-12787.sh
#      (needs BETTERSTACK_QUERY_HOST, BETTERSTACK_QUERY_USERNAME and BETTERSTACK_QUERY_PASSWORD; read-only)
#
# RETIREMENT: with the tracker, remove its `follow-through` label and directive, then delete this file, its .test.sh, the
# run_suite block in scripts/test-all.sh, the rows in scripts/suite-durations.tsv and scripts/suite-shard-legs.tsv
# (regenerate-shard-manifest.py --incremental --write) and the rows in scripts/test-affected-kb-consumers.baseline.txt and
# plugins/soleur/test/fixture-relative-assert.baseline.txt (both suites take --write-baseline).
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

# Directly after the refusal, and the only trap: see the NOTIFY-ONLY note above.
WORK=""; _decided=""
_on_exit() {
  local rc=$?
  [ -z "$WORK" ] || rm -rf "$WORK"
  case "$_decided:$rc" in y:2|y:3|y:5) exit "$rc" ;; esac
  printf 'CANNOT ESTABLISH: reason=unplanned_exit rc=%s\n' "$rc" >&2
  exit 3
}
trap _on_exit EXIT

TARGET="1.53.0"
MAX_AGE_S=10800
HOST="soleur-inngest"
HOST_NAME="soleur-inngest-prd"
LIMIT=500

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
QUERY="${INNGEST_SERVING_QUERY_BIN:-$REPO_ROOT/scripts/betterstack-query.sh}"
PIN_TF="${INNGEST_PIN_TF:-$REPO_ROOT/apps/web-platform/infra/inngest.tf}"
NOW="${FOLLOWTHROUGH_NOW:-$(date -u +%s)}"

not_yet() { echo "NOT YET: reason=$1" >&2; _decided=y; exit 2; }
cannot() { echo "CANNOT ESTABLISH: reason=$1" >&2; _decided=y; exit 3; }

case "$NOW" in ''|*[!0-9]*) cannot "clock_unreadable" ;; esac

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

WORK="$(mktemp -d)" || cannot "no_work_dir"
rows="$("$QUERY" --since 6h --grep "$INNGEST_PROBE_MARKER" --limit "$LIMIT" 2>"$WORK/err")"
qrc=$?
if [ "$qrc" -ne 0 ]; then
  grep -m1 -E '^SOLEUR_CREDENTIAL_REFUSED script=[a-z_-]+ reason=[a-z_]+$' "$WORK/err" >&2
  cannot "query_failed rc=${qrc}"
fi
# A mid-stream warehouse error is a 200 with a non-row line and a truncated tail, which is where the newest rows are.
# A row whose payload does not decode could be the newest one, so it is a fault and never skipped.
if ! printf '%s\n' "$rows" | jq -R -s -e 'split("\n") | map(select(test("\\S")))
      | all(.[]; (fromjson? // null) | type == "object"
                 and ((.raw | fromjson? // null) | type) == "object")' >/dev/null 2>&1; then
  cannot "reader_untrusted (a line is not a decodable row)"
fi

newest="$(printf '%s\n' "$rows" | jq -R -s -c --arg h "$HOST" --arg hn "$HOST_NAME" "$INNGEST_PROBE_ROW_JQ"'
    [ split("\n")[] | fromjson? | .raw | fromjson?
      | select(.host == $h and .host_name == $hn)
      | select(inngest_probe_row)
      | select(.message | test(" host_role=dedicated( |$)"))
      | {t: ((.timestamp // "" | tostring
              | capture("^(?<s>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})([.](?<f>[0-9]{1,9}))?Z$")
              | .s + "." + (((.f // "") + "000000000") | .[0:9]) + "Z") // ""), message} ]
    | if any(.[]; .t == "") then {fault: "time"}
      elif length == 0 then empty
      else (sort_by(.t) | last) as $n
        | if any(.[]; .t == $n.t and .message != $n.message) then {fault: "tie"} else $n end
      end' 2>/dev/null)"
jrc=$?
[ "$jrc" -eq 0 ] || cannot "selector_failed jq_rc=${jrc}"
if [ -z "$newest" ]; then
  [ "$(printf '%s\n' "$rows" | grep -c .)" -lt "$LIMIT" ] || cannot "limit_saturated (${LIMIT} rows quote the marker, none is the host's)"
  cannot "channel_dark (no dedicated-host probe row in 6h)"
fi
case "$(jq -r '.fault // ""' <<<"$newest")" in
  time) cannot "row_time_unreadable" ;;
  tie) cannot "tied_rows (two different rows share the newest timestamp)" ;;
esac

message="$(jq -r .message <<<"$newest")"
row_s="$(date -u -d "$(jq -r .t <<<"$newest")" +%s 2>/dev/null)" || cannot "row_time_unreadable"
age=$((NOW - row_s))
if [ "$age" -gt "$MAX_AGE_S" ] || [ "$age" -lt -300 ]; then cannot "stale_row age_s=${age} max=${MAX_AGE_S}"; fi   # 5 min of skew

# A key must occur exactly once; a missing or repeated key reads as empty, which no check below accepts.
field() { printf '%s\n' "$message" | tr ' ' '\n' | awk -v k="$1=" 'index($0, k) == 1 { n++; v = substr($0, length(k) + 1) } END { if (n == 1) print v }'; }
shown() { case "$1" in ''|*[!A-Za-z0-9._/-]*) echo '?' ;; *) printf '%.40s\n' "$1" ;; esac; }
[ "$(field host_role)" = "dedicated" ] || cannot "role_unreadable"
live="$(field cli_version)"
active="$(field server_active)"
code="$(field http_code)"
fns="$(field registry_fns)"
case "$live" in ''|unknown|*[!A-Za-z0-9._+-]*) cannot "version_unreadable" ;; esac
[ "${#live}" -le 64 ] || cannot "version_unreadable"

[ "$(grep -cE '^[[:space:]]*inngest_cli_version[[:space:]]*=' "$PIN_TF" 2>/dev/null)" = 1 ] || cannot "pin_unreadable (want exactly one active inngest_cli_version)"
pins="$(sed -nE 's/^[[:space:]]*inngest_cli_version[[:space:]]*=[[:space:]]*"v([0-9][0-9.]{0,30})".*$/\1/p' "$PIN_TF" 2>/dev/null)"
[ -n "$pins" ] || cannot "pin_unreadable (want \"v<digits and dots>\")"

# The release binary prints <version>-<commit>; any other suffix (a pre-release) is not the target.
target_re="^${TARGET//./\\.}(-[0-9a-f]{7,40})?$"
[[ "$live" =~ $target_re ]] || not_yet "not_live live=${live} target=${TARGET}"
if [ "$active" != "active" ] || [ "$code" != "200" ] || ! [[ "$fns" =~ ^[1-9][0-9]*$ ]]; then
  not_yet "not_serving live=${live} server_active=$(shown "$active") http_code=$(shown "$code") registry_fns=$(shown "$fns")"
fi
[ "$pins" = "$TARGET" ] || not_yet "pin_differs pin=${pins} live=${live} target=${TARGET}"

echo "ACTION REQUIRED: the dedicated host reports ${live} and serves (row ${age}s old); the committed pin is ${pins}."
echo "                 Run the #13203 checklist; this probe never closes the tracker."
_decided=y
exit 5
