#!/usr/bin/env bash
# cla-startup-failure-check.sh — did a CLA `pull_request_target` run fail to start (#13457)?
#
# WHY. A `startup_failure` creates no check run, so a contributor PR whose cla-check /
# cla-evidence run was refused at startup simply sits with the required check absent and nothing
# tells the operator. The infra/github leg of scheduled-terraform-drift.yml runs this script with
# the job's own GITHUB_TOKEN (`actions: read`); it replaced the admin-scoped live Actions event
# policy probe (#13520 ruling). READ-ONLY: four GETs, no writes.
#
# READS (per watched workflow, basename <b>), both `gh api -X GET repos/$GH_REPO/actions/workflows/<b>/runs`:
#   window  event=pull_request_target status=startup_failure created=>=<now-26h> per_page=1
#   latest  event=pull_request_target status=completed per_page=1
# A read fails when gh exits non-zero (stdout is NOT parsed; the finding records http=<code> from
# gh's `(HTTP nnn)` stderr line, or http=unknown), stdout is empty, jq fails on it, or the response
# is malformed, inconsistent (total_count vs workflow_runs) or ignores the filter.
#
# VERDICT per workflow: drift if a successful read shows a startup_failure (window total_count > 0,
# or the newest completed run concluded startup_failure); else unverifiable if a read failed or the
# newest run is dated after the clock; else no-evidence if there is no completed run or the newest
# is older than STALE_DAYS; else clean. Combined: drift > unverifiable > no-evidence > clean, and
# clean only when every watched workflow was evaluated and is clean.
#
# OUTPUT: zero or more finding lines, then exactly one last line `verdict=<v>` (for people).
# EXIT CODES (the only machine channel): 0 clean, 1 drift, 3 no-evidence, 2 unverifiable,
# 64 usage. An EXIT trap turns any exit that did not go through finish() into
# `verdict=unverifiable` (exit 2, or 128+n on a signal).
#
# Every response-derived field is validated before printing (count/id ^[0-9]+$, created_at ISO-8601
# Z, head_sha 40-hex; else `<invalid>`); fork-controlled fields (display_title, head_branch, actor)
# are never read. The report is posted to a public issue.
#
# ENV: GH_TOKEN (required), GH_REPO (required, owner/repo), CLA_CHECK_NOW_FOR_TEST (tests only:
# a 10-digit epoch; the workflow never sets it).
# MODES: no argument runs the check; --print-watched prints WATCHED one per line and exits 0
# without any read (the test pins WATCHED against scripts/actions-event-policy-canonical.json).
set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential (GH_TOKEN) and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

readonly WINDOW_HOURS=26
readonly STALE_DAYS=7
readonly -a WATCHED=(.github/workflows/cla.yml .github/workflows/cla-evidence.yml)

if [[ $# -gt 0 ]]; then
  if [[ $# -eq 1 && "$1" == "--print-watched" ]]; then
    printf '%s\n' "${WATCHED[@]}"
    exit 0
  fi
  printf 'usage: cla-startup-failure-check.sh [--print-watched]\n' >&2
  exit 64
fi

export GH_HOST=github.com

readonly ISO_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'

# --- exit plumbing --------------------------------------------------------------------------------
FINISHED=0
FINAL_RC=2
SIGNAL_RC=""
WORK=""
# shellcheck disable=SC2329 # invoked by the EXIT trap below
on_exit() {
  if [[ -n "$WORK" && "$WORK" == /?* && -d "$WORK" ]]; then rm -rf "${WORK:?}"; fi
  if [[ "$FINISHED" -ne 1 ]]; then
    printf 'verdict=unverifiable\n'
    exit "${SIGNAL_RC:-2}"
  fi
  exit "$FINAL_RC"
}
# shellcheck disable=SC2329 # invoked by the signal traps below
on_signal() { SIGNAL_RC=$((128 + $1)); exit "$SIGNAL_RC"; }
trap on_exit EXIT
trap 'on_signal 1' HUP
trap 'on_signal 2' INT
trap 'on_signal 15' TERM
# One scratch dir, owned by the EXIT trap above. A failed mktemp exits 2 through that trap.
WORK="$(mktemp -d)" || exit 2

F_DRIFT=()
F_UNV=()
F_NOEV=()
finish() { # <clean|drift|no-evidence|unverifiable> — the only writer of verdict= and the planned exit
  local line
  for line in "${F_DRIFT[@]}" "${F_UNV[@]}" "${F_NOEV[@]}"; do printf '%s\n' "$line"; done
  case "$1" in
    clean) FINAL_RC=0 ;;
    drift) FINAL_RC=1 ;;
    no-evidence) FINAL_RC=3 ;;
    *) FINAL_RC=2 ;;
  esac
  printf 'verdict=%s\n' "$1"
  FINISHED=1
  exit "$FINAL_RC"
}
clock_unverifiable() {
  local p
  for p in "${WATCHED[@]}"; do F_UNV+=("cla-startup-failure: unverifiable ${p}: clock"); done
  finish unverifiable
}

# --- inputs (checked before any gh call) ----------------------------------------------------------
if [[ -z "${GH_TOKEN:-}" ]]; then
  F_UNV+=("cla-startup-failure: unverifiable token: GH_TOKEN is empty or unset")
  finish unverifiable
fi
if [[ -z "${GH_REPO:-}" ]]; then
  F_UNV+=("cla-startup-failure: unverifiable repo: GH_REPO is empty or unset")
  finish unverifiable
fi

NOW=""
if [[ -n "${CLA_CHECK_NOW_FOR_TEST+set}" ]]; then
  NOW="$CLA_CHECK_NOW_FOR_TEST"
  [[ "$NOW" =~ ^[0-9]{10}$ ]] || clock_unverifiable
else
  NOW="$(date -u +%s 2> "$WORK/date.err")" || NOW=""
  [[ "$NOW" =~ ^[0-9]+$ ]] || clock_unverifiable
fi
readonly NOW

# SINCE = now - WINDOW_HOURS, as ISO-8601 Z (jq does the date math: one portable parser).
jq -nr --argjson now "$NOW" --argjson h "$WINDOW_HOURS" '($now - $h * 3600) | todate' \
  > "$WORK/since.txt" 2> "$WORK/since.err" || clock_unverifiable
SINCE="$(< "$WORK/since.txt")"
[[ "$SINCE" =~ $ISO_RE ]] || clock_unverifiable
readonly SINCE

# --- reads ----------------------------------------------------------------------------------------
# gh_read <tag> <basename> <filter-args...> — one GET; stdout/stderr to $WORK/<tag>.out/.err (never
# piped). Returns gh's exit code.
gh_read() {
  local tag="$1" b="$2" rc=0
  shift 2
  gh api -X GET "repos/${GH_REPO}/actions/workflows/${b}/runs" "$@" \
    > "$WORK/$tag.out" 2> "$WORK/$tag.err" < /dev/null || rc=$?
  return "$rc"
}

http_code() { # <stderr-file> -> the code from gh's "(HTTP nnn)" line, or "unknown"
  local txt=""
  { txt="$(< "$1")"; } 2> /dev/null || txt=""
  if [[ "$txt" =~ \(HTTP\ ([0-9]{3})\) ]]; then printf '%s' "${BASH_REMATCH[1]}"; else printf 'unknown'; fi
}

# Shared jq definitions. \A...\z, not ^...$: Oniguruma's $ also matches before a trailing newline.
# shellcheck disable=SC2016 # jq programs below: $r is a jq variable
readonly JQ_DEFS='
  def iso_ok: type == "string"
    and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z")
    and ((try fromdateiso8601 catch null) | type == "number");
  def count_ok: type == "number" and . >= 0 and . == floor;
  def id_s: if type == "number" and . >= 0 and . == floor then tostring else "<invalid>" end;
  def sha_s: if type == "string" and test("\\A[0-9a-f]{40}\\z") then . else "<invalid>" end;
  def envelope_ok: type == "object" and (.total_count | count_ok) and (.workflow_runs | type == "array")
    and ((.total_count > 0) == ((.workflow_runs | length) > 0));
  def run_ok: type == "object" and .event == "pull_request_target";
'
# Window: "shape" | "shape-created" | "ok <count> <id> <created_at> <epoch> <sha>" ("-" fields when 0).
# shellcheck disable=SC2016
readonly JQ_WINDOW="$JQ_DEFS"'
  if (envelope_ok | not) then "shape"
  elif .total_count == 0 then "ok 0 - - - -"
  elif any(.workflow_runs[]; (run_ok | not) or .conclusion != "startup_failure") then "shape"
  else .workflow_runs[0] as $r
    | if ($r.created_at | iso_ok | not) then "shape-created"
      else "ok \(.total_count | tostring) \($r.id | id_s) \($r.created_at) \($r.created_at | fromdateiso8601 | tostring) \($r.head_sha | sha_s)"
      end
  end'
# Latest: "shape" | "shape-created" | "none" | "ok <sf|other> <id> <created_at> <epoch> <sha>".
# shellcheck disable=SC2016
readonly JQ_LATEST="$JQ_DEFS"'
  if (envelope_ok | not) then "shape"
  elif .total_count == 0 then "none"
  elif any(.workflow_runs[]; (run_ok | not) or .status != "completed" or (.conclusion | type) != "string") then "shape"
  else .workflow_runs[0] as $r
    | if ($r.created_at | iso_ok | not) then "shape-created"
      else "ok \(if $r.conclusion == "startup_failure" then "sf" else "other" end) \($r.id | id_s) \($r.created_at) \($r.created_at | fromdateiso8601 | tostring) \($r.head_sha | sha_s)"
      end
  end'

# parse_read <tag> <jq-program> <gh-rc> — sets R_STATE (ok|none|failed), R_WHY (finding suffix when
# failed) and R_F1..R_F5 from the program's single output line.
R_STATE=""; R_WHY=""; R_F1=""; R_F2=""; R_F3=""; R_F4=""; R_F5=""
parse_read() {
  local tag="$1" prog="$2" ghrc="$3" st=""
  local -a lines=()
  R_STATE=failed; R_WHY=""; R_F1=""; R_F2=""; R_F3=""; R_F4=""; R_F5=""
  if [[ "$ghrc" -ne 0 ]]; then R_WHY="read failed http=$(http_code "$WORK/$tag.err")"; return 0; fi
  R_WHY="read shape"
  [[ -s "$WORK/$tag.out" ]] || return 0
  jq -r "$prog" < "$WORK/$tag.out" > "$WORK/$tag.parsed" 2> "$WORK/$tag.jqerr" || return 0
  mapfile -t lines < "$WORK/$tag.parsed"
  [[ "${#lines[@]}" -eq 1 ]] || return 0
  read -r st R_F1 R_F2 R_F3 R_F4 R_F5 <<< "${lines[0]}"
  case "$st" in
    shape-created) R_WHY="read shape created_at <invalid>" ;;
    none) R_STATE=none; R_WHY="" ;;
    ok) R_STATE=ok; R_WHY="" ;;
    *) ;;
  esac
  return 0
}

# Re-validate the printed fields in bash too (the jq program already did; this is the print gate).
valid_or_invalid() { # <value> <regex>
  if [[ "$1" =~ $2 ]]; then printf '%s' "$1"; else printf '<invalid>'; fi
}
ages_out() { # <validated-epoch> -> created + WINDOW_HOURS as ISO-8601 Z, or <invalid>
  local out=""
  if [[ "$1" =~ ^[0-9]+$ ]] \
     && out="$(jq -nr --argjson e "$1" --argjson h "$WINDOW_HOURS" '($e + $h * 3600) | todate' 2> /dev/null)" \
     && [[ "$out" =~ $ISO_RE ]]; then
    printf '%s' "$out"
  else
    printf '<invalid>'
  fi
}
drift_line() { # <path> <ongoing|past> <count> <id> <created_at> <epoch> <sha>
  printf 'cla-startup-failure: drift %s %s: %s startup_failure in %sh; newest run %s at %s head_sha %s; ages out at %s' \
    "$1" "$2" "$(valid_or_invalid "$3" '^[0-9]+$')" "$WINDOW_HOURS" "$(valid_or_invalid "$4" '^[0-9]+$')" \
    "$(valid_or_invalid "$5" "$ISO_RE")" "$(valid_or_invalid "$7" '^[0-9a-f]{40}$')" "$(ages_out "$6")"
}

# verdict_for <path> — two reads, one verdict on stdout-less globals: sets V (clean|drift|no-evidence|
# unverifiable) and appends this member's finding lines.
V=""
verdict_for() {
  local p="$1" b="${1##*/}" rc
  local w_state w_why w_n w_id w_at w_ep w_sha
  local l_state l_why l_sf l_id l_at l_ep l_sha age

  rc=0
  gh_read window "$b" -f event=pull_request_target -f status=startup_failure -f "created=>=${SINCE}" -F per_page=1 || rc=$?
  parse_read window "$JQ_WINDOW" "$rc"
  w_state="$R_STATE"; w_why="$R_WHY"; w_n="$R_F1"; w_id="$R_F2"; w_at="$R_F3"; w_ep="$R_F4"; w_sha="$R_F5"

  rc=0
  gh_read latest "$b" -f event=pull_request_target -f status=completed -F per_page=1 || rc=$?
  parse_read latest "$JQ_LATEST" "$rc"
  l_state="$R_STATE"; l_why="$R_WHY"; l_sf="$R_F1"; l_id="$R_F2"; l_at="$R_F3"; l_ep="$R_F4"; l_sha="$R_F5"

  if [[ "$w_state" == ok && ! "$w_n" =~ ^[0-9]+$ ]]; then w_state=failed; w_why="read shape"; fi
  if [[ "$l_state" == ok && ! "$l_ep" =~ ^[0-9]+$ ]]; then l_state=failed; l_why="read shape"; fi

  # drift: any successful read shows a startup_failure.
  if [[ "$l_state" == ok && "$l_sf" == sf ]]; then
    local n="<invalid>"
    [[ "$w_state" == ok ]] && n="$w_n"
    F_DRIFT+=("$(drift_line "$p" ongoing "$n" "$l_id" "$l_at" "$l_ep" "$l_sha")")
    V=drift; return 0
  fi
  if [[ "$w_state" == ok && "$w_n" -gt 0 ]]; then
    F_DRIFT+=("$(drift_line "$p" past "$w_n" "$w_id" "$w_at" "$w_ep" "$w_sha")")
    V=drift; return 0
  fi
  # unverifiable: a read failed, or the newest run is dated after the clock.
  if [[ "$w_state" == failed || "$l_state" == failed ]]; then
    [[ "$w_state" == failed ]] && F_UNV+=("cla-startup-failure: unverifiable ${p}: window ${w_why}")
    [[ "$l_state" == failed ]] && F_UNV+=("cla-startup-failure: unverifiable ${p}: latest ${l_why}")
    V=unverifiable; return 0
  fi
  if [[ "$l_state" == none ]]; then
    F_NOEV+=("CLA checks may not be running: no completed pull_request_target run for ${p} since never")
    V=no-evidence; return 0
  fi
  age=$((NOW - l_ep))
  if [[ "$age" -lt 0 ]]; then
    F_UNV+=("cla-startup-failure: unverifiable ${p}: clock")
    V=unverifiable; return 0
  fi
  if [[ "$age" -gt $((STALE_DAYS * 86400)) ]]; then
    F_NOEV+=("CLA checks may not be running: no completed pull_request_target run for ${p} since $(valid_or_invalid "$l_at" "$ISO_RE")")
    V=no-evidence; return 0
  fi
  V=clean
  return 0
}

rank() { # <verdict> -> precedence rank
  case "$1" in
    drift) printf 3 ;;
    unverifiable) printf 2 ;;
    no-evidence) printf 1 ;;
    clean) printf 0 ;;
    *) printf 2 ;;
  esac
}

# --- combine --------------------------------------------------------------------------------------
# Starts at unverifiable; clean is earned only when every WATCHED member (exactly two) was evaluated.
COMBINED=unverifiable
EVALUATED=0
MAX_RANK=-1
for p in "${WATCHED[@]}"; do
  V=unverifiable
  verdict_for "$p"
  EVALUATED=$((EVALUATED + 1))
  r="$(rank "$V")"
  if [[ "$r" -gt "$MAX_RANK" ]]; then MAX_RANK="$r"; fi
done
if [[ "$MAX_RANK" -eq 3 ]]; then
  COMBINED=drift
elif [[ "$EVALUATED" -eq "${#WATCHED[@]}" && "$EVALUATED" -eq 2 ]]; then
  case "$MAX_RANK" in
    0) COMBINED=clean ;;
    1) COMBINED=no-evidence ;;
    *) COMBINED=unverifiable ;;
  esac
fi
finish "$COMBINED" # the only planned exit after the reads
