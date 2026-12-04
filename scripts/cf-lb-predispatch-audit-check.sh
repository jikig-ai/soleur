#!/usr/bin/env bash
# cf-lb-predispatch-audit-check.sh — the R5 gate of #13351 (PR #13387, Guard 4).
#
# `cf-lb-overlay.yml` arm=ga-pool-update mode=serve gives web-2 a load-balancer weight above 0. Its
# FIRST serve-only step runs this script, before any credential is loaded and before any plan. It
# refuses (exit 1, nothing planned) unless the CLO pre-dispatch audit named by the `predispatch_audit`
# input satisfies the mechanically checkable parts of the runbook condition "Legal condition for
# every web-2 weight>0 dispatch (#13173)" in
# knowledge-base/engineering/operations/runbooks/cf-lb-a-record-gaplessness-verify.md:
#
#   - the dispatch ref is main (the file is on main, which only a reviewed PR changes);
#   - the path is knowledge-base/legal/audits/<YYYY-MM-DD>-clo-predispatch-<n>[-r<n>].md (CTO B-8:
#     `-r<n>` lets a rolled-back serve be re-dispatched the same day with a fresh file) and exists;
#   - the filename date is today (UTC) and the frontmatter `read_utc:` is no more than 12 h old;
#   - no table row carries `unclassified`, and at least one account row (not a header or separator row)
#     carries a class in its last cell;
#   - any `arms-length` row needs frontmatter `external_counsel:` = a #13350 comment link or
#     `declined-by-owner <YYYY-MM-DD>` (CLO L6(1));
#   - findings A and B are dispositioned (CLO L6(2)): every FINDING_ISSUES issue is CLOSED, or the
#     file has no arms-length row and carries `finding_a: accepted-for-dispatch`,
#     `finding_b: accepted-for-dispatch; interim_cure: D28` and a non-empty `d39_read:`;
#   - every NO_BYPASS_ISSUES issue is CLOSED (CPO C1(a): #13389 session continuity is a product
#     condition; no key in the file waives it);
#   - this is the run's first attempt (a re-run keeps the run id, so it is refused as reused), and no
#     other cf-lb-overlay.yml run names this path in its title while queued/in progress
#     (concurrent_serve) or after completing with any conclusion (reused), per CTO Q5: a path serves
#     once, and a refused or failed serve spends it too. The current run must be in the list with the
#     path in its own title (the run-name binding), or the list is not trusted.
#
# The gate checks the file's FORM, not the truth of what it says (CLO L6): provenance of each class,
# the query's shape and the soundness of an acceptance stay the CLO agent's attestation in the file.
# Every unreadable or missing input refuses. Each refusal prints
# `predispatch_audit_refused reason=<word>` to stderr and the step summary.
#
# The run is bound to the path at dispatch: run-name puts the input in this run's title, and the reuse
# read below matches titles by substring. So once the input names a path, this run spends it whatever
# happens next, and every later refusal says so: the refusal line ENDS with `next: <action>`, and that
# action says the path is spent and to dispatch a `-r<n>` copy (CTO Q5: single use fails closed, and a
# `-r<n>` copy is the documented re-dispatch path; review ruling R2-6). refuse() adds it, not each arm.
# One exception: run_name_unbound fires when this run's title does NOT carry the path, so the reuse read
# does not count this run against it; that arm clears BOUND_PATH and names the run-name fix instead.
# The input is validated FIRST so that the dispatch-context refusals carry it too.
#
# Env: PREDISPATCH_AUDIT (the input), GITHUB_REF, GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_RUN_ATTEMPT (a
# runner default, like GITHUB_RUN_ID; the step env does not set it), GITHUB_WORKSPACE,
# GH_TOKEN (the job token: issues: read, actions: read), GITHUB_STEP_SUMMARY (optional),
# NOW_EPOCH (optional; default `date -u +%s` — injected by the tests so no fixture reads the clock).
# Tests: scripts/cf-lb-predispatch-audit-check.test.sh.
case "$-" in
  *x*)
    if [ -n "${GH_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
set -uo pipefail

# CTO B-11: two constants, two semantics. Both are cross-checked against the runbook by the test.
FINDING_ISSUES=(13364 13365)
NO_BYPASS_ISSUES=(13389)
WORKFLOW_FILE=cf-lb-overlay.yml
RUN_LIST_LIMIT=200
MAX_READ_AGE_S=43200
PATH_BODY='knowledge-base/legal/audits/([0-9]{4}-[0-9]{2}-[0-9]{2})-clo-predispatch-[0-9]+(-r[0-9]+)?\.md'
PATH_RE="^${PATH_BODY}\$"
COUNSEL_LINK_RE='^https://github\.com/jikig-ai/soleur/issues/13350#issuecomment-[0-9]+$'
DECLINE_RE='^declined-by-owner ([0-9]{4}-[0-9]{2}-[0-9]{2})$'
FINDING_A_ACCEPT='accepted-for-dispatch'
FINDING_B_ACCEPT='accepted-for-dispatch; interim_cure: D28'

BOUND_PATH="" # set once the input names a path: this run's title carries it from dispatch on
refuse() { # <reason-word> <detail> [<first step of the next action>]
  local line="predispatch_audit_refused reason=$1" step="${3:-}"
  [[ -z "${2:-}" ]] || line="$line $2"
  if [[ -n "$BOUND_PATH" ]]; then
    line="$line. next: ${step:+$step; }this run named $BOUND_PATH, so that path is spent whatever the outcome (a path serves once) — file a fresh audit as a -r<n> copy on main and dispatch a new run with it, not a re-run"
  elif [[ -n "$step" ]]; then
    line="$line. next: $step"
  fi
  printf '::error::%s\n' "$line" >&2
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    printf -- '- %s\n' "$line" >> "$GITHUB_STEP_SUMMARY" || true
  fi
  exit 1
}

# A calendar date that round-trips through `date` (rejects 2026-02-30 and the like).
valid_day() { [[ "$(date -u -d "$1" +%F 2>/dev/null)" == "$1" ]]; }

# --- the input (first: from here on this run has spent the path) ---------------------------------------
audit="${PREDISPATCH_AUDIT:-}"
[[ -n "$audit" ]] || refuse missing_input "mode=serve requires the predispatch_audit input"
# The raw input is never echoed: it is operator text and could carry workflow commands. A malformed input
# still spends any well-formed path it contains (the reuse read matches titles by substring), so that
# path, and only that, is named.
if ! [[ "$audit" =~ $PATH_RE ]]; then
  if [[ "$audit" =~ $PATH_BODY ]]; then BOUND_PATH="${BASH_REMATCH[0]}"; fi
  refuse bad_path "predispatch_audit must match knowledge-base/legal/audits/<YYYY-MM-DD>-clo-predispatch-<issue>[-r<n>].md"
fi
file_day="${BASH_REMATCH[1]}"
BOUND_PATH="$audit"

# --- dispatch context ---------------------------------------------------------------------------------
[[ "${GITHUB_REF:-}" == refs/heads/main ]] || refuse ref_not_main "a serve is dispatched from main only"
repo="${GITHUB_REPOSITORY:-}"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || refuse no_repository "GITHUB_REPOSITORY is unset or malformed"
run_id="${GITHUB_RUN_ID:-}"
[[ "$run_id" =~ ^[1-9][0-9]*$ ]] || refuse no_run_id "GITHUB_RUN_ID is unset or not a number"
run_attempt="${GITHUB_RUN_ATTEMPT:-}"
[[ "$run_attempt" =~ ^[1-9][0-9]*$ ]] || refuse no_run_attempt "GITHUB_RUN_ATTEMPT is unset or not a number"
# A re-run keeps the run id, so the run-history read below (which excludes this run id) would pass it again.
[[ "$run_attempt" == 1 ]] || refuse reused "this is attempt $run_attempt of run $run_id; its first attempt already named the audit"
ws="${GITHUB_WORKSPACE:-}"
[[ "$ws" == /* && -d "$ws" ]] || refuse no_workspace "GITHUB_WORKSPACE is not an absolute directory"
now="${NOW_EPOCH:-$(date -u +%s)}"
# At most 11 digits: `date` renders every such epoch and `now - 86400` cannot overflow, so no later step sees a
# clock it cannot use. (An empty `today` would still refuse, as stale_date.)
[[ "$now" =~ ^[0-9]{1,11}$ ]] || refuse bad_clock "NOW_EPOCH is not an epoch"
today="$(date -u -d "@$now" +%F)"
yday="$(date -u -d "@$((now - 86400))" +%F)"

# --- the audit file -----------------------------------------------------------------------------------
file="$ws/$audit"
[[ -f "$file" && ! -L "$file" && -r "$file" ]] || refuse not_found "$audit is not a regular file on this ref"
[[ "$file_day" == "$today" ]] || refuse stale_date "$audit is dated $file_day, today (UTC) is $today"

lines=()
mapfile -t lines < "$file" || refuse not_found "$audit is unreadable"
[[ "${lines[0]:-}" == "---" ]] || refuse no_frontmatter "$audit does not open with a --- frontmatter"
fm_end=0
for ((i = 1; i < ${#lines[@]}; i++)); do
  if [[ "${lines[i]}" == "---" ]]; then fm_end=$i; break; fi
done
(( fm_end > 0 )) || refuse no_frontmatter "$audit has no closing --- for its frontmatter"

# fm_get <key>: sets FM_N (occurrences) and FM_VAL (value, trailing blanks and one pair of quotes off).
# A key given twice refuses: the gate must not pick one of two answers.
FM_N=0; FM_VAL=""
fm_get() {
  local k="$1" l v="" i
  FM_N=0
  for ((i = 1; i < fm_end; i++)); do
    l="${lines[i]}"
    if [[ "$l" == "$k:"* ]]; then
      FM_N=$((FM_N + 1))
      v="${l#"$k:"}"
    fi
  done
  (( FM_N <= 1 )) || refuse duplicate_key "$audit gives '$k' $FM_N times"
  v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}"
  if [[ ${#v} -ge 2 && ( ( "${v:0:1}" == '"' && "${v: -1}" == '"' ) || ( "${v:0:1}" == "'" && "${v: -1}" == "'" ) ) ]]; then
    v="${v:1:${#v}-2}"
  fi
  FM_VAL="$v"
}

# --- read time ------------------------------------------------------------------------------------------
fm_get read_utc
read_utc="$FM_VAL"
# One check: the value must round-trip through `date` to itself in the one accepted spelling. A missing key
# (""), another spelling, an offset or an impossible time all fail it.
read_epoch="$(date -u -d "$read_utc" +%s 2>/dev/null)" || read_epoch=""
[[ "$(date -u -d "@$read_epoch" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" == "$read_utc" ]] \
  || refuse read_utc_unreadable "$audit needs one 'read_utc: <YYYY-MM-DDTHH:MM:SSZ>' frontmatter line with a valid UTC time"
(( read_epoch <= now )) || refuse read_in_future "read_utc $read_utc is later than now"
(( now - read_epoch <= MAX_READ_AGE_S )) || refuse read_stale "read_utc $read_utc is more than 12 h old"

# --- the classification read --------------------------------------------------------------------------
# A separator row is pipes, colons, dashes and blanks only; a header row is the row right above one.
is_sep_row() { local r="${1//[|:[:space:]-]/}"; [[ -z "$r" && "$1" == *-* ]]; }
CLASS_RE="^(owner|owner'?s[[:space:]]+alias|alias|team[-[:space:]]member|arm'?s[-[:space:]]+length)$"
has_arms=0
n_classified=0
for ((i = fm_end + 1; i < ${#lines[@]}; i++)); do
  row="${lines[i],,}"
  [[ "$row" =~ ^[[:space:]]*\| ]] || continue
  # Any pipe row, header included, that reads unclassified or arms-length counts against the dispatch (fail-closed).
  [[ "$row" != *unclassified* ]] || refuse unclassified "a row reads unclassified: the owner has not classified every account" "the owner classifies each such account and the CLO agent makes a new read"
  if [[ "$row" =~ arm\'?s[-[:space:]]+length ]]; then has_arms=1; fi
  is_sep_row "$row" && continue
  next_row="${lines[i + 1]:-}"
  [[ "$next_row" =~ ^[[:space:]]*\| ]] && is_sep_row "$next_row" && continue
  # The last cell: drop trailing blanks and one closing pipe, then keep what follows the last pipe.
  cell="${row%"${row##*[![:space:]]}"}"; cell="${cell%|}"; cell="${cell##*|}"
  cell="${cell//\`/}"; cell="${cell#"${cell%%[![:space:]]*}"}"; cell="${cell%"${cell##*[![:space:]]}"}"
  if [[ "$cell" =~ $CLASS_RE ]]; then n_classified=$((n_classified + 1)); fi
done
(( n_classified > 0 )) || refuse no_read_rows "$audit has no classified account row"

if (( has_arms )); then
  fm_get external_counsel
  [[ "$FM_N" -eq 1 && -n "$FM_VAL" ]] || refuse no_external_counsel "an arms-length row needs external_counsel: (a #13350 answer or declined-by-owner <date>)"
  if [[ "$FM_VAL" =~ $COUNSEL_LINK_RE ]]; then
    :
  elif [[ "$FM_VAL" =~ $DECLINE_RE ]] && decline_day="${BASH_REMATCH[1]}" && valid_day "$decline_day" \
       && (( 10#${decline_day//-/} <= 10#${today//-/} )); then
    :
  else
    refuse external_counsel_invalid "external_counsel must be a #13350 issuecomment link or 'declined-by-owner <YYYY-MM-DD>' not after today"
  fi
fi

# --- issue states ---------------------------------------------------------------------------------------
ISSUE_STATE=""
issue_state() { # <n> -> ISSUE_STATE (OPEN|CLOSED) or refuse
  local s
  if ! s="$(gh issue view "$1" -R "$repo" --json state --jq .state 2>/dev/null)"; then
    refuse issue_state_unreadable "#$1 state could not be read"
  fi
  case "$s" in
    OPEN | CLOSED) ISSUE_STATE="$s" ;;
    *) refuse issue_state_unreadable "#$1 state is not OPEN or CLOSED" ;;
  esac
}

findings_closed=1
for n in "${FINDING_ISSUES[@]}"; do
  issue_state "$n"
  [[ "$ISSUE_STATE" == CLOSED ]] || findings_closed=0
done
if (( ! findings_closed )); then
  (( ! has_arms )) || refuse findings_acceptance_barred "a per-dispatch acceptance of findings A/B is not permitted with an arms-length row"
  fm_get finding_a
  [[ "$FM_N" -eq 1 && "$FM_VAL" == "$FINDING_A_ACCEPT" ]] || refuse finding_a_open "#${FINDING_ISSUES[1]} or #${FINDING_ISSUES[0]} is open and finding_a is not '$FINDING_A_ACCEPT'"
  fm_get finding_b
  [[ "$FM_N" -eq 1 && "$FM_VAL" == "$FINDING_B_ACCEPT" ]] || refuse finding_b_open "#${FINDING_ISSUES[0]} or #${FINDING_ISSUES[1]} is open and finding_b is not '$FINDING_B_ACCEPT'"
  fm_get d39_read
  [[ "$FM_N" -eq 1 && -n "${FM_VAL//[[:space:]]/}" ]] || refuse d39_read_missing "the finding B acceptance needs a d39_read: line"
fi

for n in "${NO_BYPASS_ISSUES[@]}"; do
  issue_state "$n"
  [[ "$ISSUE_STATE" == CLOSED ]] || refuse product_blocker_open "#$n is open; it is a product condition and no key in the audit file waives it" "merge the #$n fix and close it"
done

# --- single use: GitHub's own run history ---------------------------------------------------------------
# From yesterday (UTC), not today: a run created before midnight can still name today's file.
if ! runs="$(gh run list -R "$repo" --workflow "$WORKFLOW_FILE" --created ">=$yday" --limit "$RUN_LIST_LIMIT" \
      --json databaseId,displayTitle,status,conclusion 2>/dev/null)"; then
  refuse run_list_unreadable "gh run list failed"
fi
# shellcheck disable=SC2016  # jq program
verdict="$(jq -r --arg p "$audit" --argjson self "$run_id" --argjson lim "$RUN_LIST_LIMIT" '
  if type != "array" then "malformed"
  elif length >= $lim then "truncated"
  elif any(.[]; type != "object" or (.databaseId | type) != "number" or (.displayTitle | type) != "string" or (.status | type) != "string") then "malformed"
  else
    [.[] | select(.databaseId == $self)] as $me
    | [.[] | select(.databaseId != $self and (.displayTitle | contains($p)))] as $m
    | if ($me | length) != 1 then "self_absent"
      elif (($me[0].displayTitle // "") | contains($p)) | not then "self_title"
      elif any($m[]; .status != "completed") then "concurrent"
      elif ($m | length) > 0 then "reused"
      else "clear" end
  end' <<<"$runs" 2>/dev/null)" || verdict="unparseable"
case "$verdict" in
  clear) ;;
  concurrent) refuse concurrent_serve "another cf-lb-overlay.yml run naming $audit is queued or in progress" "let that run finish or cancel it" ;;
  reused) refuse reused "$audit was named by an earlier completed serve (any conclusion)" ;;
  self_title)
    BOUND_PATH=""
    refuse run_name_unbound "this run's title does not carry $audit, so the reuse read cannot be trusted" \
      "fix the run-name template in cf-lb-overlay.yml so the run title carries the predispatch_audit input, then dispatch a new run with the same path (this run's title does not carry it, so the reuse read does not count this run)" ;;
  *) refuse run_list_unreadable "the run list is ${verdict:-empty}" ;;
esac

ok_line="predispatch_audit_ok path=$audit read_utc=$read_utc findings=$([[ $findings_closed -eq 1 ]] && echo closed || echo accepted-for-dispatch)"
echo "$ok_line"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  printf -- '- %s\n' "$ok_line" >> "$GITHUB_STEP_SUMMARY" || true
fi
exit 0
