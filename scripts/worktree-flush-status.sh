#!/usr/bin/env bash
# worktree-flush-status.sh — the latest count of unsaved workspace copies on a web host (#12870, ADR-357). Read-only, no SSH.
#
#   bash scripts/worktree-flush-status.sh [--host web-1] [--since 14d]
#   bash scripts/worktree-flush-status.sh --self-test
#
# It reads the WORKTREE_FLUSH_COUNT lines that ci-deploy.sh writes to the host's journal, from Better Stack. It never starts a count:
#   gh workflow run web-worktree-flush.yml --ref main -f host=web-1 -f verb=count      (needs the owner's go)
#
# Last line, always, and the exit code:
#   VERDICT=FLUSHED    0   nothing on the host is unsaved
#   VERDICT=UNFLUSHED  1   the number is on the line above
#   VERDICT=UNKNOWN    3   the last count got no total, or the logs could not be read; no number is printed
#   VERDICT=NEVER      4   the logs were read and hold no count of this host in the window
# --self-test prints FLUSH_STATUS_OK (exit 0) when the reader tells those cases apart AND the deploy script's log lines can be read back
# from Better Stack; otherwise FLUSH_STATUS_FAILED reason=<word> (exit 1).
#
# The Better Stack credentials come from the environment, or from one `doppler run` limited to those three names.
# TEST SEAM (WFS_TEST=1 only): WFS_QUERY, a stub for scripts/betterstack-query.sh.
set -uo pipefail
case "$-" in
  *x*)
    if [ -n "${BETTERSTACK_QUERY_PASSWORD:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QUERY="$HERE/betterstack-query.sh"
if [[ "${WFS_TEST:-}" == 1 ]]; then QUERY="${WFS_QUERY:-$QUERY}"; fi
# shellcheck source=lib/flush-count-render.sh disable=SC1091
. "$HERE/lib/flush-count-render.sh" || { echo "VERDICT=UNKNOWN"; exit 3; }

usage() { echo "usage: worktree-flush-status.sh [--host <host key>] [--since <Nh|Nd>] | --self-test" >&2; exit 64; }
HOST=web-1; SINCE=14d; SELF_TEST=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) [[ "${2:-}" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || usage; HOST="$2"; shift 2 ;;
    --since) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}[hd]$ ]] || usage; SINCE="$2"; shift 2 ;;
    --self-test) SELF_TEST=1; shift ;;
    *) usage ;;
  esac
done

# run_query <args>: the log query, with the credentials injected when the caller did not bring them.
run_query() {
  if [[ -n "${BETTERSTACK_QUERY_PASSWORD:-}" || "$QUERY" != "$HERE/betterstack-query.sh" ]]; then
    bash "$QUERY" "$@"
  else
    doppler run -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- bash "$QUERY" "$@"
  fi
}

# deploy_messages: Better Stack rows on stdin, the messages ci-deploy wrote on stdout. The match is on the decoded identifier, because a
# line that merely quotes the marker (a CI log, this script's own output) is not a count.
deploy_messages() { jq -r '.raw | fromjson? | select(.SYSLOG_IDENTIFIER == "ci-deploy") | .message | strings' 2>/dev/null; }

# latest_verdict: Better Stack rows, oldest first, on stdin. The newest count of $HOST decides; an older good one never replaces a newer
# failure. A line that names no host (reduce_failed) counts as this host's: it can only turn the answer into UNKNOWN.
latest_verdict() {
  local rows="" msg="" doc="" line="" rc=0 at=""
  rows="$(cat)"
  if [[ -n "$rows" ]] && ! jq -e -s 'all(.[]; (.raw | type) == "string")' >/dev/null 2>&1 <<<"$rows"; then
    echo "the log rows are not in the expected shape"; echo "VERDICT=UNKNOWN"; return 3
  fi
  while IFS= read -r msg; do
    [[ "$msg" == "WORKTREE_FLUSH_COUNT: "* ]] || continue
    msg="${msg#WORKTREE_FLUSH_COUNT: }"
    if jq -e --arg h "$HOST" 'type == "object" and (.host | type) == "string" and .host != $h' >/dev/null 2>&1 <<<"$msg"; then continue; fi
    doc="$msg"
  done < <(deploy_messages <<<"$rows")
  if [[ -z "$doc" ]]; then echo "no count of $HOST in the last $SINCE"; echo "VERDICT=NEVER"; return 4; fi
  line="$(flush_count_render "$HOST" <<<"$doc")" || rc=$?
  at="$(jq -r '.verified_at | numbers | todate' 2>/dev/null <<<"$doc")" || at=""
  [[ "$at" =~ ^[0-9TZ:-]+$ ]] || at=unknown
  case "$rc" in
    0)
      echo "host=$HOST counted_at=$at $line"
      if [[ "$line" == "unflushed=0 "* ]]; then echo "VERDICT=FLUSHED"; return 0; fi
      echo "VERDICT=UNFLUSHED"; return 1 ;;
    3) echo "host=$HOST counted_at=$at $line"; echo "VERDICT=UNKNOWN"; return 3 ;;
    *) echo "host=$HOST: the last count is malformed"; echo "VERDICT=UNKNOWN"; return 3 ;;
  esac
}

if [[ "$SELF_TEST" == 1 ]]; then
  bad() { echo "FLUSH_STATUS_FAILED reason=$1"; exit 1; }
  row() { jq -nc --arg i "$1" --arg m "$2" '{dt: "2026-01-01 00:00:00", raw: ({SYSLOG_IDENTIFIER: $i, message: $m} | tojson)}'; }
  good() { jq -nc --arg h "$HOST" --argjson n "$1" '{host: $h, verified_at: 1, unflushed_work: $n, dirty_worktrees: $n, git_index_locks: 0, tmp_packs: 0, backup_pending: 0, overlay_pending: 0, listed: 3, clean: (3 - $n), flushed: 0, settled: 0, system: 0, reflog_only_commits: 0, ignored_trees: 0, bytes: 0, roots: 1, reasons: []}'; }
  expect() { # <verdict> <rows>
    local out=""
    out="$(latest_verdict <<<"$2")" || true
    [[ "$(tail -n 1 <<<"$out")" == "VERDICT=$1" ]] || bad "reader_$1"
  }
  zero="$(row ci-deploy "WORKTREE_FLUSH_COUNT: $(good 0)")"
  expect FLUSHED "$zero"
  expect UNFLUSHED "$(row ci-deploy "WORKTREE_FLUSH_COUNT: $(good 2)")"
  expect UNKNOWN "$zero"$'\n'"$(row ci-deploy "WORKTREE_FLUSH_COUNT: reduce_failed")"
  expect UNKNOWN "not json"
  expect NEVER "$(row other "WORKTREE_FLUSH_COUNT: $(good 0)")"
  # The control: a deploy-script line must come back, or a silent log would read as "never counted".
  rows="$(run_query --since "$SINCE" --grep '"SYSLOG_IDENTIFIER":"ci-deploy"' --limit 5 2>/dev/null)" || bad log_query_failed
  [[ -n "$(deploy_messages <<<"$rows")" ]] || bad no_deploy_log_lines
  echo "FLUSH_STATUS_OK"
  exit 0
fi

rows="$(run_query --since "$SINCE" --grep 'WORKTREE_FLUSH_COUNT: ' --limit 200)" || { echo "the logs could not be read"; echo "VERDICT=UNKNOWN"; exit 3; }
latest_verdict <<<"$rows"
