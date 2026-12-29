#!/usr/bin/env bash
# Follow-through verification for #12911 (the Sentry uptime monitor cut of #12844).
#
# Closes #12911 once BOTH hold, read from live sources:
#   (1) Sentry's billed uptime usage (GET /api/0/customers/jikigai-eu/, `.categories.uptime.usage`)
#       is 1 for a billing period that starts on or after 2026-12-16, and the live figure derived
#       from that read is 50.06;
#   (2) the `| Sentry Team | Sentry | observability |` row of knowledge-base/operations/expenses.md
#       on origin/main has the Amount 50.06.
#
# Exit contract (scripts/sweep-followthroughs.sh renders the word; rulings D1-D9 in the plan
# knowledge-base/project/plans/archive/20261201-222654-2026-12-01-chore-sentry-billing-reread-followthrough-12911-plan.md):
#   0  = PASS              both conditions hold and the derived figure is 50.06; the sweeper closes #12911
#   1  = FAIL              billed uptime usage is above 1 in a qualifying period (names the ledger too when it is not 50.06)
#   2  = NOT YET           the billing period starts before 2026-12-16
#   3  = CANNOT ESTABLISH  a read failed or was malformed (token, curl, HTTP, JSON shape, ledger), or usage is 0
#   5  = ACTION REQUIRED   usage is 1 and only the ledger is owed (prints the exact edit), or the derived
#                          figure is not 50.06 (says NOT to write 50.06, or to restate a 50.06 already on main)
#   78 = refused under xtrace with the token set (rendered TRANSIENT)
# A failed read is never a pass and never NOT YET: read failures are evaluated before the period gate.
#
# Credential: SENTRY_ACTIONS_RO_TOKEN (the sweeper-bound actions-read-prd integration, scopes
# event:read, org:read, project:read). It reaches curl on stdin config, never argv. No Doppler call.
# Output carries only validated tokens (dates, whole numbers, the two-decimal Amount); every jq
# error goes to /dev/null, because jq quotes offending values and the sweeper posts stderr publicly.
#
# Local run (read-only), stdout only into any PR body:
#   git fetch origin main
#   doppler run -p soleur -c prd_terraform -- env -u SHELLOPTS -u BASH_ENV bash --norc -c \
#     'SENTRY_ACTIONS_RO_TOKEN="$SENTRY_ISSUE_RO_TOKEN" scripts/followthroughs/sentry-uptime-billing-12911.sh'
# That token's scopes are a subset of the CI token's, so a local 200 is a lower bound.
#
# After a sweeper PASS close the sweeper does not re-run this probe (closed_precheck in
# scripts/sweep-followthroughs.sh skips an issue carrying its own PASS comment). After a human close
# as completed it re-runs for up to 14 days: exit 1 reopens #12911, exit 5 comments without
# reopening; a close as not planned is never re-run.
# RETIREMENT: after a sweeper PASS close (or 14 days after a human close as completed), remove the
# `follow-through` label, then this file, its .test.sh, the run_suite line and comment in
# scripts/test-all.sh, the `sentry-uptime-billing-12911|...` DELEGATED_MANIFEST row in
# tests/scripts/argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh with EXPECTED_TESTS one
# lower in tests/scripts/test-argv-bearer-sweep.sh, re-run
# `python3 scripts/regenerate-shard-manifest.py --incremental --write`, and re-census with
# `git grep sentry-uptime-billing-12911`.

set -uo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797) while the credential is set: tracing echoes commands after
# expansion, so the token would be printed the moment it is used. `${VAR:+x}` tests non-emptiness
# without expanding the value.
case "$-" in
  *x*)
    if [ -n "${SENTRY_ACTIONS_RO_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (SENTRY_ACTIONS_RO_TOKEN). Unset it to trace safely (see #7797).\n' >&2
      exit 78
    fi
    ;;
esac

# soleur:followthrough-stub v1

# The [0-9] regexes and the period string compare must not depend on a local run's locale.
export LC_ALL=C

URL='https://jikigai-eu.sentry.io/api/0/customers/jikigai-eu/'
PERIOD_GATE='2026-12-16'
CLOSE_AMOUNT='50.06'
LEDGER_PATH='knowledge-base/operations/expenses.md'
ROW_HEAD='| Sentry Team | Sentry | observability |'

DATE_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
COUNT_RE='^(0|[1-9][0-9]{0,8})$'
AMOUNT_RE='^[0-9]+\.[0-9]{2}$'

# Summary fields: '?' until a value passes its check.
period_start='?' period_end='?' renewal='?'
uptime_usage='?' uptime_reserved='?' uptime_odq='?' seats_usage='?' seats_reserved='?'
ledger_amount='?' derived_amount='?'
causes=()

# Token-shape guard: a newline in the token would inject a curl config directive on the stdin
# channel, and an empty one would send the request headerless. Never echoes the value.
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }

read_api() {
  local tmp body http_code curl_rc fields
  tmp="$(mktemp -d)" || { causes+=("could not create a temporary directory"); return; }
  # shellcheck disable=SC2064 # expand now: the trap must remove THIS directory
  trap "rm -rf '$tmp'" EXIT
  body="$tmp/body.json"
  curl_rc=0
  http_code="$(curl --disable --noproxy '*' -sS --max-time 30 --max-filesize 1048576 -o "$body" -w '%{http_code}' --config - "$URL" \
    < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN") 2>/dev/null)" || curl_rc=$?
  # Any curl failure decides, whatever -w printed (rc 63 can still print 200 over a truncated body).
  if [[ "$curl_rc" -ne 0 ]]; then
    causes+=("curl exited $curl_rc reading the Sentry billing endpoint (28 = timed out after 30s, 63 = response over 1 MiB)")
    return
  fi
  [[ "$http_code" =~ ^[0-9]{3}$ ]] || http_code='?'
  case "$http_code" in
    200) : ;;
    401|403) causes+=("HTTP $http_code from the Sentry billing endpoint: SENTRY_ACTIONS_RO_TOKEN lacks org:read or was revoked"); return ;;
    *) causes+=("HTTP $http_code from the Sentry billing endpoint"); return ;;
  esac
  if ! jq -e -s 'length == 1 and (.[0] | type) == "object"' "$body" >/dev/null 2>&1; then
    causes+=("the response is not exactly one JSON object")
    return
  fi
  # One line of space-separated tokens; anything that fails its check prints '?'.
  # shellcheck disable=SC2016 # jq program, not shell
  fields="$(jq -r '
    def g(f): try f catch null;
    def whole: type == "number" and . >= 0 and . == floor;
    def cnt(f): g(f) | if whole then floor | tostring else "?" end;
    def day(f): g(f) | if type == "string" and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}\\z") then . else "?" end;
    [ day(.billingPeriodStart), day(.billingPeriodEnd), day(.renewalDate),
      cnt(.categories.uptime.usage), cnt(.categories.uptime.reserved), cnt(.categories.uptime.onDemandQuantity),
      cnt(.categories.monitorSeats.usage), cnt(.categories.monitorSeats.reserved) ] | join(" ")
  ' "$body" 2>/dev/null)" || { causes+=("the response could not be read as the billing shape"); return; }
  local a b c d e f h i
  read -r a b c d e f h i <<<"$fields"
  [[ "${a:-}" =~ $DATE_RE ]] && period_start="$a"
  [[ "${b:-}" =~ $DATE_RE ]] && period_end="$b"
  [[ "${c:-}" =~ $DATE_RE ]] && renewal="$c"
  [[ "${d:-}" =~ $COUNT_RE ]] && uptime_usage="$d"
  [[ "${e:-}" =~ $COUNT_RE ]] && uptime_reserved="$e"
  [[ "${f:-}" =~ $COUNT_RE ]] && uptime_odq="$f"
  [[ "${h:-}" =~ $COUNT_RE ]] && seats_usage="$h"
  [[ "${i:-}" =~ $COUNT_RE ]] && seats_reserved="$i"
  [[ "$period_start" == '?' ]] && causes+=("billingPeriodStart is missing or not YYYY-MM-DD")
  [[ "$uptime_usage" == '?' ]] && causes+=("categories.uptime.usage is missing or not a non-negative whole number")
  [[ "$uptime_reserved" == '?' ]] && causes+=("categories.uptime.reserved is missing or not a non-negative whole number")
  [[ "$seats_usage" == '?' ]] && causes+=("categories.monitorSeats.usage is missing or not a non-negative whole number")
  [[ "$seats_reserved" == '?' ]] && causes+=("categories.monitorSeats.reserved is missing or not a non-negative whole number")
  if [[ "$uptime_usage" != '?' && "$uptime_reserved" != '?' && "$seats_usage" != '?' && "$seats_reserved" != '?' ]]; then
    local seats_over=$(( seats_usage - seats_reserved )) uptime_over=$(( uptime_usage - uptime_reserved )) cents
    (( seats_over < 0 )) && seats_over=0
    (( uptime_over < 0 )) && uptime_over=0
    cents=$(( 2900 + seats_over * 78 + uptime_over * 100 ))
    derived_amount="$(printf '%d.%02d' $(( cents / 100 )) $(( cents % 100 )))"
  fi
}

read_ledger() {
  local root sha ledger line rest n=0 amount=''
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || { causes+=("the repository root could not be resolved"); return; }
  # show-ref --verify matches the full ref name exactly: rev-parse would fall back to a tag or branch
  # literally named refs/remotes/origin/main. Reading by the resolved SHA closes the window between
  # the check and the read.
  sha="$(git -C "$root" show-ref --verify -s refs/remotes/origin/main 2>/dev/null)"
  if [[ ! "$sha" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]]; then
    causes+=("origin/main does not resolve in the checkout (fetch it first)")
    return
  fi
  # ^{commit} refuses a ref that points at a tree or blob (a tree:path read would succeed).
  if ! ledger="$(git -C "$root" show "$sha^{commit}:$LEDGER_PATH" 2>/dev/null)"; then
    causes+=("$LEDGER_PATH is not present at origin/main")
    return
  fi
  # A literal prefix match on ROW_HEAD (one source for the match and the messages), anchored at the
  # start of the line; the Amount is the cell up to the next " |", which must exist (a row cut off
  # after the Amount reads as malformed).
  while IFS= read -r line; do
    if [[ "$line" == "$ROW_HEAD "* ]]; then
      n=$(( n + 1 ))
      rest="${line#"$ROW_HEAD "}"
      amount=''
      [[ "$rest" == *" |"* ]] && amount="${rest%% |*}"
    fi
  done <<<"$ledger"
  if (( n != 1 )); then
    causes+=("$n rows match $ROW_HEAD in $LEDGER_PATH at origin/main (want exactly 1)")
    return
  fi
  if [[ ! "$amount" =~ $AMOUNT_RE ]]; then
    causes+=("the Sentry Team Amount cell is not a two-decimal figure")
    return
  fi
  ledger_amount="$amount"
}

summary() {
  printf 'SENTRY_UPTIME_BILLING period_start=%s period_end=%s renewal=%s uptime_usage=%s uptime_reserved=%s uptime_on_demand_qty=%s cron_seats_usage=%s cron_seats_reserved=%s ledger_amount=%s derived_amount=%s verdict=%s\n' \
    "$period_start" "$period_end" "$renewal" "$uptime_usage" "$uptime_reserved" "$uptime_odq" "$seats_usage" "$seats_reserved" "$ledger_amount" "$derived_amount" "$1"
}

message_a() {
  local today period s=1
  today="$(date -u +%F 2>/dev/null)"; [[ "$today" =~ $DATE_RE ]] || today='?'
  period="$period_start"; [[ "$period_end" != '?' ]] && period="$period_start to $period_end"
  printf '%s %s. One ledger edit is owed.\n' 'Billing confirmed: Sentry uptime usage is 1 for the period starting' "$period_start"
  printf '%d. File %s, the row beginning %s\n' "$s" "$LEDGER_PATH" "$ROW_HEAD"; s=$(( s + 1 ))
  printf '%d. Amount cell: %s → %s.\n' "$s" "$ledger_amount" "$CLOSE_AMOUNT"; s=$(( s + 1 ))
  # The row records the billing period END as its Renewal Date (2026-12-16 for 2026-11-17 to 2026-12-16).
  if [[ "$period_end" != '?' ]]; then
    printf '%d. Renewal Date cell → %s (the billing period end, as the row records it).\n' "$s" "$period_end"; s=$(( s + 1 ))
  fi
  printf '%d. Append to the end of the Notes cell (escape any pipe as \\|): **%s (#12911):** Amount %s → %s, read live (GET /customers/jikigai-eu/, period %s): uptime usage 1 (reserved %s), cron seats usage %s (reserved %s).\n' \
    "$s" "$today" "$ledger_amount" "$CLOSE_AMOUNT" "$period" "$uptime_reserved" "$seats_usage" "$seats_reserved"; s=$(( s + 1 ))
  printf '%d. Bump the file front matter last_updated: date. Add no estimate marker: the figure is a live read.\n' "$s"; s=$(( s + 1 ))
  printf '%d. Land it as a PR to main that says Ref #12911 (no closing keyword); the next daily sweep reads it and closes the tracker.\n' "$s"
}

# The derived figure is a model: live counts priced at 29.00 base + 0.78 per billable cron seat +
# 1.00 per billable uptime monitor (rulings D7, D9), not Sentry's billed total.
message_b() {
  if [[ "$ledger_amount" == "$CLOSE_AMOUNT" ]]; then
    printf 'The ledger on origin/main reads %s, but the figure derived from the live counts is %s: restate both the ledger Amount and this probe'"'"'s close figure.\n' "$CLOSE_AMOUNT" "$derived_amount"
  else
    printf 'Do NOT edit the ledger to %s: the figure derived from the live counts is %s.\n' "$CLOSE_AMOUNT" "$derived_amount"
    if [[ "$ledger_amount" != "$derived_amount" ]]; then
      printf 'The ledger Amount (%s) also differs from that figure.\n' "$ledger_amount"
    fi
  fi
  printf 'The close figure in this probe must be restated (an operator scope decision: row D7a of the #12911 decision record, decision-challenges.md of feat-one-shot-12911-billing-reread-followthrough) and the probe literal edited in a PR.\n'
  printf 'The ledger Amount on origin/main reads %s; billed uptime usage is 1 (reserved %s), cron seats usage %s (reserved %s).\n' "$ledger_amount" "$uptime_reserved" "$seats_usage" "$seats_reserved"
}

if _bearer_ok "${SENTRY_ACTIONS_RO_TOKEN:-}"; then
  read_api
else
  causes+=("SENTRY_ACTIONS_RO_TOKEN is empty or not bearer-shaped; the billing endpoint was not called")
fi
read_ledger

# Verdict chain: rc starts at 3, the first matching row decides, and the final else keeps 3, so
# an input no row names can never reach 0.
rc=3; verdict='CANNOT ESTABLISH'
if (( ${#causes[@]} > 0 )); then
  for c in "${causes[@]}"; do printf 'CANNOT ESTABLISH: %s\n' "$c"; done
elif [[ ! "$period_start" =~ $DATE_RE ]]; then
  # Defence in depth, unreachable today (every unread period adds a cause in read_api) and so
  # untested: '?' sorts after every date, so a lost cause line would let an unread period pass the
  # gate below without this row.
  printf 'CANNOT ESTABLISH: the billing period start was not read.\n'
elif [[ "$period_start" < "$PERIOD_GATE" ]]; then
  rc=2; verdict='NOT YET'
  renewal_note=''; [[ "$renewal" != '?' ]] && renewal_note=" ($renewal)"
  printf 'NOT YET: the billing period starting %s predates %s; the first period that can show the 2026-11-18 monitor cut starts on its renewal date%s.\n' \
    "$period_start" "$PERIOD_GATE" "$renewal_note"
elif (( uptime_usage == 0 )); then
  printf 'CANNOT ESTABLISH: the app uptime monitor is not billed in the period starting %s (usage 0): it may be missing, or the period has just rolled over; read the next sweep.\n' "$period_start"
elif (( uptime_usage > 1 )); then
  rc=1; verdict='FAIL'
  printf 'FAIL: condition (1) unmet: billed uptime usage is %s in the period starting %s (want 1, reserved %s).\n' "$uptime_usage" "$period_start" "$uptime_reserved"
  if [[ "$ledger_amount" != "$CLOSE_AMOUNT" ]]; then
    printf 'FAIL: condition (2) unmet: the Sentry Team ledger Amount on origin/main reads %s (want %s).\n' "$ledger_amount" "$CLOSE_AMOUNT"
  fi
  printf 'FAIL: usage accrues over the whole period, so removing an extra uptime monitor (a declared sentry_uptime_monitor, or an auto-detected one; scripts/sentry-alert-live-fidelity.sh lists the live ones) changes this verdict only from the next period; this repeats on every sweep until then.\n'
elif (( uptime_usage == 1 )) && [[ "$derived_amount" != "$CLOSE_AMOUNT" ]]; then
  rc=5; verdict='ACTION REQUIRED'
  message_b
elif (( uptime_usage == 1 )) && [[ "$ledger_amount" != "$CLOSE_AMOUNT" ]]; then
  rc=5; verdict='ACTION REQUIRED'
  message_a
elif (( uptime_usage == 1 )) && [[ "$ledger_amount" == "$CLOSE_AMOUNT" && "$derived_amount" == "$CLOSE_AMOUNT" ]]; then
  rc=0; verdict='PASS'
  printf 'PASS: billed uptime usage is 1 for the period starting %s, the ledger reads %s on origin/main, and the figure derived from the live counts is %s.\n' \
    "$period_start" "$CLOSE_AMOUNT" "$derived_amount"
else
  printf 'CANNOT ESTABLISH: the reads matched no verdict row.\n'
fi
summary "$verdict"
exit "$rc"
