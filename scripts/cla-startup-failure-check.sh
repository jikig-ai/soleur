#!/usr/bin/env bash
# cla-startup-failure-check.sh — are the CLA workflows refused, disabled or skipped (#13457)?
#
# WHY. A `startup_failure` creates no check run, so a contributor PR whose cla-check /
# cla-evidence run was refused at startup simply sits with the required check absent and nothing
# tells the operator. The infra/github leg of scheduled-terraform-drift.yml runs this script with
# the job's own GITHUB_TOKEN (`actions: read`); it replaced the admin-scoped live Actions event
# policy probe (#13520 ruling). READ-ONLY: eleven GETs, no writes.
#
# READS, all `gh api -X GET`:
#   control (once) repos/$GH_REPO/actions/workflows/cla.yml/runs event=pull_request_target
#                  status=startup_failure per_page=1 — `startup_failure` is not in GitHub's documented
#                  status enum and an unknown status returns 200 with total_count 0, so this proves the
#                  filter still works (it relies on startup_failure runs still being retained).
#   per watched workflow (basename <b>):
#     state   repos/$GH_REPO/actions/workflows/<b>                  .state must be "active"
#     window  .../<b>/runs event=pull_request_target status=startup_failure created=>=<now-26h> per_page=1
#     skipwin .../<b>/runs event=pull_request_target status=skipped         created=>=<now-26h> per_page=1
#     comment .../<b>/runs event=issue_comment       status=startup_failure created=>=<now-26h> per_page=1
#     latest  .../<b>/runs event=pull_request_target status=completed per_page=1
# A read fails when gh exits non-zero (stdout is NOT parsed; the finding records http=<code> from
# gh's `(HTTP nnn)` stderr line, or http=unknown), stdout is empty, jq fails on it, or the response
# is malformed, inconsistent (total_count vs workflow_runs) or ignores a filter (every returned window
# item must carry the read's event, status completed, the read's conclusion and created_at >= now-26h).
# A 5xx, 429 or unknown failure is retried once after 5s.
#
# VERDICT per workflow: drift if a successful read shows the workflow is not active, a startup_failure
# (either window, or the newest completed run), or a skip (the skipped window, or a newest completed
# run that was skipped); else unverifiable if any read did not parse to an allowed state (an
# allowlist: latest ok or none, every other read ok) or the newest run is dated after the clock;
# else no-evidence if there is no completed run or the newest is older than
# STALE_DAYS (7 days); else clean. issue_comment has the window arm only. Combined: drift >
# unverifiable > no-evidence > clean; a failed control is unverifiable.
#
# OUTPUT: zero or more finding lines, then exactly one last line `verdict=<v>` (for people).
# Diagnostics go to stderr, prefixed `cla-startup-failure: diag `. EXIT CODES (the only machine
# channel): 0 clean, 1 drift, 3 no-evidence, 2 unverifiable, 64 usage. An EXIT trap turns any exit
# that did not go through finish() into `verdict=unverifiable`.
#
# Response-derived fields are validated in jq before printing (id/count integers, created_at
# ISO-8601 Z, head_sha 40-hex, state [a-z_]); fork-controlled fields (display_title, head_branch,
# actor) are never read. The report is posted to a public issue.
#
# ENV: GH_TOKEN (required), GH_REPO (required, owner/repo). Takes no arguments.
set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential (GH_TOKEN) and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

readonly WINDOW_HOURS=26
readonly STALE_DAYS=7
readonly -a WATCHED=(.github/workflows/cla.yml .github/workflows/cla-evidence.yml)

if [[ $# -gt 0 ]]; then
  # shellcheck disable=SC2016 # a literal remedy for the operator to type, not an expansion
  printf 'usage: GH_TOKEN=$(gh auth token) GH_REPO=owner/repo cla-startup-failure-check.sh (no arguments)\n' >&2
  exit 64
fi

export GH_HOST=github.com

readonly ISO_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'

# --- exit plumbing --------------------------------------------------------------------------------
FINISHED=0
FINAL_RC=2
WORK=""
# shellcheck disable=SC2329 # invoked by the EXIT trap below
on_exit() {
  if [[ -n "$WORK" && "$WORK" == /?* && -d "$WORK" ]]; then rm -rf "${WORK:?}"; fi
  if [[ "$FINISHED" -ne 1 ]]; then
    printf 'verdict=unverifiable\n'
    exit 2
  fi
  exit "$FINAL_RC"
}
trap on_exit EXIT
# One scratch dir, owned by the EXIT trap above. A failed mktemp exits 2 through that trap.
WORK="$(mktemp -d)" || exit 2
# gh reads only what this script gives it: a private empty config dir, no enterprise token.
mkdir -m 700 "$WORK/gh" || exit 2
export GH_CONFIG_DIR="$WORK/gh"
unset GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN

diag() { # <tag> <file> — first line of a tool's stderr, to OUR stderr (the step log), never stdout.
  # A last line without a trailing newline still counts; the whole line is capped at 230 bytes and
  # every non-printable byte (CR included, so no `::command::` can start a log line) becomes '?'.
  local line="" msg
  { IFS= read -r line < "$2" || [[ -n "$line" ]]; } 2> /dev/null
  [[ -n "$line" ]] || return 0
  msg="cla-startup-failure: diag $1: $line"
  printf '%s\n' "${msg:0:230}" | tr -c '[:print:]\n' '?' >&2
}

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
  F_UNV+=("cla-startup-failure: unverifiable token: GH_TOKEN is empty or unset (locally: GH_TOKEN=\$(gh auth token))")
  finish unverifiable
fi
if [[ -z "${GH_REPO:-}" ]]; then
  F_UNV+=("cla-startup-failure: unverifiable repo: GH_REPO is empty or unset (set GH_REPO=owner/repo)")
  finish unverifiable
fi

NOW="$(date -u +%s 2> "$WORK/date.err")" || { diag date "$WORK/date.err"; NOW=""; }
[[ "$NOW" =~ ^[0-9]{10}$ ]] || clock_unverifiable
readonly NOW

# SINCE = now - WINDOW_HOURS, as ISO-8601 Z (jq does the date math: one portable parser).
jq -nr --argjson now "$NOW" --argjson h "$WINDOW_HOURS" '($now - $h * 3600) | todate' \
  > "$WORK/since.txt" 2> "$WORK/since.err" || { diag since "$WORK/since.err"; clock_unverifiable; }
SINCE="$(< "$WORK/since.txt")"
[[ "$SINCE" =~ $ISO_RE ]] || clock_unverifiable
readonly SINCE

# --- reads ----------------------------------------------------------------------------------------
http_code() { # <stderr-file> -> the code from gh's "(HTTP nnn)" line, or "unknown"
  local txt=""
  { txt="$(< "$1")"; } 2> /dev/null || txt=""
  if [[ "$txt" =~ \(HTTP\ ([0-9]{3})\) ]]; then printf '%s' "${BASH_REMATCH[1]}"; else printf 'unknown'; fi
}

# gh_get <tag> <endpoint> <filter-args...> — one GET (one retry after 5s on 5xx/429/unknown);
# stdout/stderr to $WORK/<tag>.out/.err (never piped). Returns gh's exit code.
gh_get() {
  local tag="$1" ep="$2" rc=0 code
  shift 2
  gh api -X GET "$ep" "$@" > "$WORK/$tag.out" 2> "$WORK/$tag.err" < /dev/null || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    code="$(http_code "$WORK/$tag.err")"
    if [[ "$code" == unknown || "$code" == 429 || "$code" == 5?? ]]; then
      diag "$tag (retrying)" "$WORK/$tag.err"
      sleep 5
      rc=0
      gh api -X GET "$ep" "$@" > "$WORK/$tag.out" 2> "$WORK/$tag.err" < /dev/null || rc=$?
    fi
  fi
  [[ "$rc" -eq 0 ]] || diag "$tag" "$WORK/$tag.err"
  return "$rc"
}

# Shared jq definitions. \A...\z, not ^...$: Oniguruma's $ also matches before a trailing newline.
# shellcheck disable=SC2016 # jq programs below: $r/$ev/$since/$path/$concl are jq variables
readonly JQ_DEFS='
  def iso_ok: type == "string"
    and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z")
    and ((try fromdateiso8601 catch null) | type == "number");
  def count_ok: type == "number" and . >= 0 and . == floor;
  def id_s: if type == "number" and . >= 0 and . == floor then tostring else "<invalid>" end;
  def sha_s: if type == "string" and test("\\A[0-9a-f]{40}\\z") then . else "<invalid>" end;
  def envelope_ok: type == "object" and (.total_count | count_ok) and (.workflow_runs | type == "array")
    and ((.total_count > 0) == ((.workflow_runs | length) > 0));
  def run_ok: type == "object" and .event == $ev;
  def item_bad($c): (run_ok | not) or .status != "completed" or .conclusion != $c;
  def sf_item: item_bad("startup_failure");
'
# Control: "shape" | "empty" | "ok".
# shellcheck disable=SC2016
readonly JQ_CONTROL="$JQ_DEFS"'
  if (envelope_ok | not) then "shape"
  elif .total_count == 0 then "empty"
  elif any(.workflow_runs[]; sf_item) then "shape"
  else "ok"
  end'
# State: "shape" | "ok <state>".
# shellcheck disable=SC2016
readonly JQ_STATE='
  if type == "object" and .path == $path and (.state | type == "string" and test("\\A[a-z_]{1,40}\\z"))
  then "ok \(.state)" else "shape" end'
# Window ($concl: startup_failure or skipped): "shape" | "shape-created" |
# "ok <count> <id> <created_at> <epoch> <sha>" ("-" fields when 0). Every item must be a completed
# $ev run that concluded $concl; one created before $since means the created filter was ignored.
# shellcheck disable=SC2016
readonly JQ_WINDOW="$JQ_DEFS"'
  if (envelope_ok | not) then "shape"
  elif .total_count == 0 then "ok 0 - - - -"
  elif any(.workflow_runs[]; item_bad($concl) or ((.created_at | type) == "string" and .created_at < $since)) then "shape"
  else .workflow_runs[0] as $r
    | if ($r.created_at | iso_ok | not) then "shape-created"
      else "ok \(.total_count | tostring) \($r.id | id_s) \($r.created_at) \($r.created_at | fromdateiso8601 | tostring) \($r.head_sha | sha_s)"
      end
  end'
# Latest: "shape" | "shape-created" | "none" | "ok <sf|skipped|other> <id> <created_at> <epoch> <sha>".
# shellcheck disable=SC2016
readonly JQ_LATEST="$JQ_DEFS"'
  if (envelope_ok | not) then "shape"
  elif .total_count == 0 then "none"
  elif any(.workflow_runs[]; (run_ok | not) or .status != "completed" or (.conclusion | type) != "string") then "shape"
  else .workflow_runs[0] as $r
    | if ($r.created_at | iso_ok | not) then "shape-created"
      else "ok \(if $r.conclusion == "startup_failure" then "sf" elif $r.conclusion == "skipped" then "skipped" else "other" end) \($r.id | id_s) \($r.created_at) \($r.created_at | fromdateiso8601 | tostring) \($r.head_sha | sha_s)"
      end
  end'

# parse_read <tag> <jq-program> <gh-rc> [jq-args...] — sets R_STATE (ok|none|empty|failed), R_WHY
# (finding suffix when failed) and R_F1..R_F5 from the program's single output line.
R_STATE=""; R_WHY=""; R_F1=""; R_F2=""; R_F3=""; R_F4=""; R_F5=""
parse_read() {
  local tag="$1" prog="$2" ghrc="$3" st=""
  shift 3
  local -a lines=()
  R_STATE=failed; R_WHY=""; R_F1=""; R_F2=""; R_F3=""; R_F4=""; R_F5=""
  if [[ "$ghrc" -ne 0 ]]; then R_WHY="read failed http=$(http_code "$WORK/$tag.err")"; return 0; fi
  R_WHY="read shape"
  [[ -s "$WORK/$tag.out" ]] || return 0
  if ! jq -r "$@" "$prog" < "$WORK/$tag.out" > "$WORK/$tag.parsed" 2> "$WORK/$tag.jqerr"; then
    diag "$tag jq" "$WORK/$tag.jqerr"
    return 0
  fi
  mapfile -t lines < "$WORK/$tag.parsed"
  [[ "${#lines[@]}" -eq 1 ]] || return 0
  read -r st R_F1 R_F2 R_F3 R_F4 R_F5 <<< "${lines[0]}"
  case "$st" in
    shape-created) R_WHY="read shape created_at <invalid>" ;;
    none | empty | ok) R_STATE="$st"; R_WHY="" ;;
    *) ;;
  esac
  return 0
}

ages_out() { # <epoch> -> created + WINDOW_HOURS as ISO-8601 Z, or <invalid>
  # shellcheck disable=SC2016 # a jq program: $e/$h are jq variables
  jq -nr --argjson e "$1" --argjson h "$WINDOW_HOURS" '($e + $h * 3600) | todate' 2> "$WORK/ages.jqerr" || {
    diag "ages_out jq" "$WORK/ages.jqerr"
    printf '<invalid>'
  }
}
past_line() { # <path> <event> <count> <id> <created_at> <epoch> <sha>
  printf 'cla-startup-failure: drift %s past: %s %s startup_failure in %sh; newest run %s at %s head_sha %s; ages out at %s' \
    "$1" "$3" "$2" "$WINDOW_HOURS" "$4" "$5" "$7" "$(ages_out "$6")"
}

# window_read <tag> <basename> <event> <status> — a startup_failure or skipped window read; sets R_*
# (count in R_F1, bounded so bash arithmetic on it cannot wrap).
window_read() {
  local rc=0
  gh_get "$1" "repos/${GH_REPO}/actions/workflows/$2/runs" -f "event=$3" -f "status=$4" \
    -f "created=>=${SINCE}" -F per_page=1 || rc=$?
  parse_read "$1" "$JQ_WINDOW" "$rc" --arg ev "$3" --arg since "$SINCE" --arg concl "$4"
  if [[ "$R_STATE" == ok && ! "$R_F1" =~ ^[0-9]{1,9}$ ]]; then R_STATE=failed; R_WHY="read shape"; fi
}

# verdict_for <path> — five reads, one verdict: sets V (clean|drift|no-evidence|unverifiable) and
# appends this member's finding lines.
V=""
verdict_for() {
  local p="$1" b="${1##*/}" rc age
  local s_state s_why s_val
  local w_state w_why w_n w_id w_at w_ep w_sha
  local k_state k_why k_n k_id k_at k_sha
  local c_state c_why c_n c_id c_at c_ep c_sha
  local l_state l_why l_kind l_id l_at l_ep l_sha
  local -a drift=() unv=()

  rc=0
  gh_get state "repos/${GH_REPO}/actions/workflows/${b}" || rc=$?
  parse_read state "$JQ_STATE" "$rc" --arg path "$p"
  s_state="$R_STATE"; s_why="$R_WHY"; s_val="$R_F1"

  window_read window "$b" pull_request_target startup_failure
  w_state="$R_STATE"; w_why="$R_WHY"; w_n="$R_F1"; w_id="$R_F2"; w_at="$R_F3"; w_ep="$R_F4"; w_sha="$R_F5"

  window_read skipwin "$b" pull_request_target skipped
  k_state="$R_STATE"; k_why="$R_WHY"; k_n="$R_F1"; k_id="$R_F2"; k_at="$R_F3"; k_sha="$R_F5"

  window_read comment "$b" issue_comment startup_failure
  c_state="$R_STATE"; c_why="$R_WHY"; c_n="$R_F1"; c_id="$R_F2"; c_at="$R_F3"; c_ep="$R_F4"; c_sha="$R_F5"

  rc=0
  gh_get latest "repos/${GH_REPO}/actions/workflows/${b}/runs" -f event=pull_request_target \
    -f status=completed -F per_page=1 || rc=$?
  parse_read latest "$JQ_LATEST" "$rc" --arg ev pull_request_target
  l_state="$R_STATE"; l_why="$R_WHY"; l_kind="$R_F1"; l_id="$R_F2"; l_at="$R_F3"; l_ep="$R_F4"; l_sha="$R_F5"
  # Bounded before any arithmetic: an epoch is exactly 10 digits until 2286.
  if [[ "$l_state" == ok && ! "$l_ep" =~ ^[0-9]{10}$ ]]; then l_state=failed; l_why="read shape"; fi

  # drift: any successful read shows the workflow disabled, refused at startup, or skipped.
  [[ "$s_state" == ok && "$s_val" != active ]] && drift+=("cla-startup-failure: drift ${p} disabled: workflow state ${s_val}")
  if [[ "$l_state" == ok && "$l_kind" == sf ]]; then
    local n="<invalid>"
    [[ "$w_state" == ok ]] && n="$w_n"
    drift+=("cla-startup-failure: drift ${p} ongoing: newest completed pull_request_target run ${l_id} at ${l_at} head_sha ${l_sha} concluded startup_failure (${n} in ${WINDOW_HOURS}h); clears when a newer completed run is not startup_failure")
  elif [[ "$w_state" == ok && "$w_n" -gt 0 ]]; then
    drift+=("$(past_line "$p" pull_request_target "$w_n" "$w_id" "$w_at" "$w_ep" "$w_sha")")
  fi
  [[ "$k_state" == ok && "$k_n" -gt 0 ]] && drift+=("cla-startup-failure: drift ${p} skipped: ${k_n} pull_request_target skipped in ${WINDOW_HOURS}h; newest run ${k_id} at ${k_at} head_sha ${k_sha}")
  [[ "$l_state" == ok && "$l_kind" == skipped ]] && drift+=("cla-startup-failure: drift ${p} skipped: newest completed pull_request_target run ${l_id} at ${l_at} head_sha ${l_sha} concluded skipped (a skipped required check counts as passing)")
  [[ "$c_state" == ok && "$c_n" -gt 0 ]] && drift+=("$(past_line "$p" issue_comment "$c_n" "$c_id" "$c_at" "$c_ep" "$c_sha")")
  if [[ "${#drift[@]}" -gt 0 ]]; then
    F_DRIFT+=("${drift[@]}")
    V=drift; return 0
  fi
  # unverifiable (an ALLOWLIST: any state not named here, failed or unforeseen, is unverifiable), or
  # the newest run is dated after the clock.
  [[ "$s_state" == ok ]] || unv+=("state ${s_why:-read shape}")
  [[ "$w_state" == ok ]] || unv+=("window ${w_why:-read shape}")
  [[ "$k_state" == ok ]] || unv+=("skipwin ${k_why:-read shape}")
  [[ "$c_state" == ok ]] || unv+=("comment ${c_why:-read shape}")
  [[ "$l_state" == ok || "$l_state" == none ]] || unv+=("latest ${l_why:-read shape}")
  if [[ "${#unv[@]}" -gt 0 ]]; then
    local u
    for u in "${unv[@]}"; do F_UNV+=("cla-startup-failure: unverifiable ${p}: ${u}"); done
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
    F_NOEV+=("CLA checks may not be running: no completed pull_request_target run for ${p} since ${l_at}")
    V=no-evidence; return 0
  fi
  V=clean
  return 0
}

# --- combine --------------------------------------------------------------------------------------
# VS collects one token per evaluated member (and the control on failure); clean needs at least one
# evaluated member and nothing worse.
VS=""
rc=0
gh_get control "repos/${GH_REPO}/actions/workflows/cla.yml/runs" -f event=pull_request_target \
  -f status=startup_failure -F per_page=1 || rc=$?
parse_read control "$JQ_CONTROL" "$rc" --arg ev pull_request_target
# Allowlist: only ok passes the control.
case "$R_STATE" in
  ok) ;;
  empty) F_UNV+=("cla-startup-failure: unverifiable control: no startup_failure run found at all (the status=startup_failure filter may no longer work)"); VS+=" unverifiable" ;;
  *) F_UNV+=("cla-startup-failure: unverifiable control: control ${R_WHY}"); VS+=" unverifiable" ;;
esac
for p in "${WATCHED[@]}"; do
  V=unverifiable
  verdict_for "$p"
  VS+=" $V"
done
for v in drift unverifiable no-evidence; do
  [[ "$VS" == *" $v"* ]] && finish "$v"
done
[[ "$VS" == *" clean"* ]] && finish clean
finish unverifiable # the only planned exits after the reads
