#!/usr/bin/env bash
# flush-count-render.sh — the one reader of the `flush_count` object that ci-deploy.sh writes (#12870, ADR-357).
# SOURCE it; it defines one function. Callers: .github/actions/dispatch-web-redeploy/track.sh (the object arrives in a
# deploy-status frame) and scripts/worktree-flush-status.sh (it arrives in a journal line). Both are bytes from another machine, so
# only integers, the word `unknown` and closed-shape reason words leave this function.
#
# flush_count_render <host key>    the object on stdin
#   rc 0  a finished count of that host; prints `unflushed=<n> roots=<n> ...`
#   rc 3  the host says it has no total; prints `causes=<word>[,<word>]`, never a number
#   rc 1  neither; prints nothing
flush_count_render() {
  local doc="" line=""
  doc="$(cat)"
  line="$(jq -re --arg h "$1" '
    def n: type == "number" and . >= 0 and . == floor and . < 1e15;
    def m: if n or . == "unknown" then . else error("shape") end;
    select(type == "object" and .host == $h and .reasons == [])
    | select(all((.unflushed_work, .roots, .listed, .clean, .flushed, .settled, .system, .reflog_only_commits, .ignored_trees, .bytes, .backup_pending, .overlay_pending, .verified_at); n))
    | select(.unflushed_work == .dirty_worktrees and .roots >= 1 and .listed == .clean + .flushed + .settled + .unflushed_work)
    | "unflushed=\(.unflushed_work) roots=\(.roots) listed=\(.listed) clean=\(.clean) flushed=\(.flushed) settled=\(.settled) system=\(.system) reflog_only_commits=\(.reflog_only_commits) ignored_trees=\(.ignored_trees) bytes=\(.bytes) backup_pending=\(.backup_pending) overlay_pending=\(.overlay_pending) git_index_locks=\(.git_index_locks | m) tmp_packs=\(.tmp_packs | m)"
    ' <<<"$doc" 2>/dev/null)" || line=""
  if [[ "$line" =~ ^unflushed=[0-9]+\ [a-z0-9_=\ ]+$ ]]; then
    printf '%s\n' "$line"
    return 0
  fi
  line="$(jq -re --arg h "$1" '
    select(type == "object" and .host == $h and .unflushed_work == "unknown")
    | [.reasons[] | strings | select(test("^[a-z_]{1,40}$"))] | unique | select(length > 0) | "causes=" + join(",")
    ' <<<"$doc" 2>/dev/null)" || line=""
  if [[ "$line" =~ ^causes=[a-z_,]+$ ]]; then
    printf '%s\n' "${line:0:300}"
    return 3
  fi
  return 1
}
