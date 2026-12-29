#!/usr/bin/env bash
# flush-count-render.sh — the one reader of the `flush_count` object that ci-deploy.sh writes (#12870, ADR-358).
# SOURCE it. Callers: .github/actions/dispatch-web-redeploy/track.sh (the object arrives in a deploy-status frame) and
# scripts/worktree-flush-status.sh (it arrives in a journal line). Both are bytes from another machine, so only integers, times, the
# word `unknown` and closed-shape reason words leave these functions.
#
# flush_count_render <host key>    the object on stdin
#   rc 0  a finished count of that host; prints `unflushed=<n> roots=<n> ... started=<ISO time> finished=<ISO time>`
#   rc 3  the host says it has no total; prints `causes=<word>[,<word>]`, never a number
#   rc 1  neither, or a field this reader does not know, which could be work that it would leave unsaid; prints nothing
# flush_count_remainder <line>     the numbers outside the total that are above 0, as `name=<n> name=<n>`; empty when none is
# flush_count_verdict <line>       FLUSHED, FLUSHED_WITH_REMAINDER or UNFLUSHED
# flush_count_next <verdict word> [the line, or the causes]    one line: what to do about it

# Work the total leaves out, or cannot vouch for. FLUSHED needs every one of them at 0.
FLUSH_COUNT_SIDE_NUMBERS="reflog_only_commits outside_worktrees ignored_trees backup_pending overlay_pending unknown_data_entries"

flush_count_render() {
  local doc="" line=""
  doc="$(cat)"
  line="$(jq -re --arg h "$1" --arg side "$FLUSH_COUNT_SIDE_NUMBERS" '
    def n: type == "number" and (tostring | test("^[0-9]{1,15}$"));
    def m: if n or . == "unknown" then . else error("shape") end;
    (["roots","listed","clean","flushed","settled","system"] + ($side | split(" ")) + ["bytes"]) as $names
    | select(type == "object" and .host == $h and .reasons == [])
    | select(keys - ($names + ["host","reasons","unflushed_work","dirty_worktrees","git_index_locks","tmp_packs","verified_at","finished_at"]) == [])
    | . as $d
    | select(all((["unflushed_work","verified_at","finished_at"] + $names)[]; $d[.] | n))
    | select(.unflushed_work == .dirty_worktrees and .roots >= 1 and .listed == .clean + .flushed + .settled + .unflushed_work)
    | select(.verified_at <= .finished_at and .finished_at < 1e11)
    | "unflushed=\(.unflushed_work) " + ($names | map("\(.)=\($d[.])") | join(" "))
      + " git_index_locks=\(.git_index_locks | m) tmp_packs=\(.tmp_packs | m) started=\(.verified_at | todate) finished=\(.finished_at | todate)"
    ' <<<"$doc" 2>/dev/null)" || line=""
  if [[ "$line" =~ ^unflushed=[0-9]+\ [a-z0-9_=\ TZ:-]+$ ]]; then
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

flush_count_remainder() {
  local name="" pair="" out=""
  for name in $FLUSH_COUNT_SIDE_NUMBERS; do
    for pair in $1; do
      if [[ "$pair" == "$name="* && "$pair" != "$name=0" ]]; then out+="${out:+ }$pair"; fi
    done
  done
  printf '%s' "$out"
}

flush_count_verdict() {
  if [[ "$1" != "unflushed=0 "* ]]; then echo UNFLUSHED
  elif [[ -n "$(flush_count_remainder "$1")" ]]; then echo FLUSHED_WITH_REMAINDER
  else echo FLUSHED; fi
}

flush_count_next() {
  local since=1d rows="" causes=""
  if [[ "${2:-}" =~ started=([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z) ]]; then since="${BASH_REMATCH[1]}"; fi
  rows="doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since $since --limit 5000 --grep worktree-flush-count-tree"
  case "$1" in
    FLUSHED) echo "next: nothing that the count can see is unsaved; ADR-358 lists what it cannot see" ;;
    UNFLUSHED) echo "next: a failed read counts as unflushed too; the rows of class unflushed name the reason per copy: $rows. A deploy deletes the copies of older generations (#14806)" ;;
    FLUSHED_WITH_REMAINDER) echo "next: these are outside the total; ADR-358 decision 1 says what each one is; the rows behind them (ignored files: ignored_entries above 0): $rows --grep worktree-flush-count-root --grep WORKTREE_FLUSH_UNKNOWN_DATA" ;;
    UNKNOWN)
      causes="${2#*causes=}"
      case ",${causes%% *}," in
        *,executor_absent,*) echo "next: the running image has no counter; release one that has, then count again. That deploy deletes older worktree generations with what is unsaved in them (#14806)" ;;
        *) echo "next: ADR-358 lists what each cause asks for; the generation behind each: doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since $since --limit 200 --grep WORKTREE_FLUSH_ROOT_UNKNOWN" ;;
      esac ;;
  esac
}
