#!/usr/bin/env bash
# worktree-flush-status.sh — the latest count of unsaved workspace copies on a web host (#12870, ADR-358). Read-only, no SSH.
#
#   bash scripts/worktree-flush-status.sh [--host web-1] [--since 14d]
#   bash scripts/worktree-flush-status.sh --self-test
#
# It reads the WORKTREE_FLUSH_COUNT lines that ci-deploy.sh writes to the host's journal, from Better Stack. It never starts a count:
#   gh workflow run web-worktree-flush.yml --ref main -f host=web-1 -f verb=count      (needs the owner's go)
#
# Last line and exit code:
#   VERDICT=FLUSHED                 0   nothing the count can see was unsaved when it started; ADR-358 lists what it cannot see
#   VERDICT=UNFLUSHED               1   the number is on a line above
#   VERDICT=FLUSHED_WITH_REMAINDER  2   the total is 0, but work it leaves out remains; named on a line above
#   VERDICT=UNKNOWN                 3   the last count got no total, runs still, or the logs could not be read; no number is printed
#   VERDICT=NEVER                   4   the logs were read, hold other lines of the deploy script, and hold no count of this host
#   VERDICT=STALE                   5   the last count has a total, but started more than 24 hours ago
# A usage error exits 64 and a refusal to run under tracing 78, both without a VERDICT line.
# --self-test prints FLUSH_STATUS_OK (exit 0) when the deploy script's log lines can be read back from Better Stack; otherwise
# FLUSH_STATUS_FAILED reason=<word> (exit 1).
#
# The Better Stack credentials come from the environment, or from one `doppler run` limited to those three names.
# TEST SEAM (WFS_TEST=1 only): WFS_QUERY, a stub for scripts/betterstack-query.sh, and WFS_NOW, the time as an epoch.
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
NOW="$(date +%s)"
if [[ "${WFS_TEST:-}" == 1 ]]; then QUERY="${WFS_QUERY:-$QUERY}"; NOW="${WFS_NOW:-$NOW}"; fi
# The quiesce gate accepts evidence of at most this age (MAX_TTL in tests/scripts/lib/web1-quiesce-gate.sh).
MAX_AGE_SECS=86400
MAX_AHEAD_SECS=300
# ci-deploy-wrapper.sh kills a run after this long, so a start without a result is no running count any more.
MAX_RUN_SECS=4800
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
    # A stray host in the environment must not receive the real password, so all three names are dropped first; what is
    # left of the environment (PATH, a Doppler token) is kept.
    env -u BETTERSTACK_QUERY_HOST -u BETTERSTACK_QUERY_USERNAME -u BETTERSTACK_QUERY_PASSWORD \
      doppler run --preserve-env -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- bash "$QUERY" "$@"
  fi
}

# deploy_messages: Better Stack rows on stdin, the messages ci-deploy wrote on stdout. The match is on the decoded identifier, because a
# line that merely quotes the marker (a CI log, this script's own output) is not a count.
deploy_messages() { jq -r '.raw | fromjson? | select(.SYSLOG_IDENTIFIER == "ci-deploy") | .message | strings' 2>/dev/null; }

iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
count_again() {
  if [[ "$HOST" != web-1 ]]; then echo "next: nothing to start: the deploy endpoint reaches only web-1 today, so $HOST cannot be counted"; return; fi
  echo "next: count again (needs the owner's go): gh workflow run web-worktree-flush.yml --ref main -f host=$HOST -f verb=count"
}

# latest_verdict: Better Stack rows, oldest first, on stdin. The newest count of $HOST decides; an older good one never replaces a newer
# failure or a count that only started. A line that names no host (reduce_failed) counts as this host's: it can only turn the answer into
# UNKNOWN.
latest_verdict() {
  local rows="" msg="" doc="" line="" rc=0 at="" verdict="" left=""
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
  if [[ -z "$doc" ]]; then echo "no count of $HOST in the last $SINCE"; count_again; echo "VERDICT=NEVER"; return 4; fi
  at="$(jq -r 'select(has("unflushed_work") | not) | .started_at | numbers' 2>/dev/null <<<"$doc")" || at=""
  if [[ "$at" =~ ^[0-9]{1,11}$ ]]; then
    if (( NOW - at > MAX_RUN_SECS )); then
      echo "host=$HOST: the count that started at $(iso "$at") ended early, without a result"
      echo "next: the host's own lines: doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since $(iso "$at") --until $(iso "$((at + MAX_RUN_SECS + 60))") --limit 200 --grep 'FAILED: flush-count' --grep 'FATAL: ' --grep 'DEPLOY_ABORT' --grep WORKTREE_FLUSH_"
    else
      echo "host=$HOST: the count that started at $(iso "$at") has no result yet: it still runs, or it ended early"
      echo "next: ask again; at $(iso "$((at + MAX_RUN_SECS))") the host has stopped it at the latest"
    fi
    echo "VERDICT=UNKNOWN"; return 3
  fi
  line="$(flush_count_render "$HOST" <<<"$doc")" || rc=$?
  case "$rc" in
    0)
      # The start decides: work done after it is not in the numbers.
      at="$(jq -r '.verified_at' <<<"$doc")"
      if (( at > NOW + MAX_AHEAD_SECS )); then echo "host=$HOST: the last count carries a time in the future"; echo "VERDICT=UNKNOWN"; return 3; fi
      echo "host=$HOST $line"
      left="$(flush_count_remainder "$line")"
      if [[ -n "$left" ]]; then echo "remains outside the total: $left"; fi
      if (( NOW - at > MAX_AGE_SECS )); then echo "that count started more than 24 hours ago"; count_again; echo "VERDICT=STALE"; return 5; fi
      verdict="$(flush_count_verdict "$line")"
      flush_count_next "$verdict" "$line"
      echo "VERDICT=$verdict"
      case "$verdict" in FLUSHED) return 0 ;; FLUSHED_WITH_REMAINDER) return 2 ;; *) return 1 ;; esac ;;
    3) at="$(jq -r '.verified_at | numbers' <<<"$doc")"
      if [[ "$at" =~ ^[0-9]{1,11}$ ]]; then at=" started=$(iso "$at")"; else at=""; fi
      echo "host=$HOST $line$at"; flush_count_next UNKNOWN "$line$at"; echo "VERDICT=UNKNOWN"; return 3 ;;
    *) echo "host=$HOST: the last count is malformed for this reader"
      if [[ "$doc" == reduce_failed ]]; then echo "next: the host could not add up its results, which is a defect in ci-deploy.sh; its lines around that time have the cause"
      else echo "next: update this checkout to origin/main and ask again; if it stays, ci-deploy.sh on the host is older or newer than the reader"; fi; echo "VERDICT=UNKNOWN"; return 3 ;;
  esac
}

# deploy_log_fault: why the log cannot be trusted to show a count, or nothing. A silent log would otherwise read as "never counted".
deploy_log_fault() {
  local rows=""
  rows="$(run_query --since "$SINCE" --grep '"SYSLOG_IDENTIFIER":"ci-deploy"' --limit 5 2>/dev/null)" || { echo log_query_failed; return; }
  [[ -n "$(deploy_messages <<<"$rows")" ]] || echo no_deploy_log_lines
}

if [[ "$SELF_TEST" == 1 ]]; then
  fault="$(deploy_log_fault)"
  if [[ -n "$fault" ]]; then echo "FLUSH_STATUS_FAILED reason=$fault"; exit 1; fi
  echo "FLUSH_STATUS_OK"
  exit 0
fi

rows="$(run_query --since "$SINCE" --grep 'WORKTREE_FLUSH_COUNT: ' --limit 200)" || { echo "the logs could not be read"; echo "VERDICT=UNKNOWN"; exit 3; }
rc=0
answer="$(latest_verdict <<<"$rows")" || rc=$?
if [[ "$rc" == 4 ]]; then
  fault="$(deploy_log_fault)"
  if [[ -n "$fault" ]]; then echo "no count was found, and the logs prove nothing ($fault)"; echo "VERDICT=UNKNOWN"; exit 3; fi
fi
printf '%s\n' "$answer"
exit "$rc"
