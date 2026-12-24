#!/usr/bin/env bash
# Follow-through probe: OpenRouter DPA / EU / transfer-instrument transition review (#14416, Ref #14404, #13980).
#
# NOTIFY-ONLY. Tracks the two CLO L3 legal review milestones ahead of Stage-3 PR D customer-BYOK enablement:
#   - Milestone 1 (<= 2027-01-03): identify currently executed Terms, DPA, EU addendum/election, SCCs/transfer
#     mechanism, contracting entities, versions, effective dates, incorporation method, and order of precedence;
#     resolve Ordinary Terms §10.2's link to the future standalone DPA and current EU-election requirements.
#   - Milestone 2 (>= 2027-01-10): internal live public OpenRouter standalone DPA and Addendum A transition
#     read-back (per 2026-12-22 CLO L3 re-audit: zero Phase-1 vendor outreach; account-specific Connect reseller
#     DPA applies to Phase 2 / Model 1 under CLO L4; do not backdate future terms).
#
# Exit semantics (enforced by scripts/sweep-followthroughs.sh):
#   2  = NOT YET           Current UTC date is before 2027-01-03.
#   5  = ACTION REQUIRED   Current UTC date is on or after 2027-01-03 (Milestone 1) or 2027-01-10 (Milestone 2).
#   3  = CANNOT ESTABLISH  Clock unreadable or malformed OPENROUTER_DPA_NOW_UTC override (or EXIT trap remap).
#   78 = REFUSED           Shell tracing (-x) enabled (#7797).
#   NEVER 0 or 1: must never auto-close or reopen #14416. An EXIT trap remaps any other exit code to 3.
#
# CREDENTIAL POSTURE: none. No secrets, no arguments, no network calls, no files written; no secrets= clause.
# Optional test/manual date override: OPENROUTER_DPA_NOW_UTC (YYYY-MM-DD or YYYY-MM-DDTHH:MM:SSZ).
#
# RETIREMENT: CLO/operator ends this tracker after both 2027-01-03 and 2027-01-10 reviews are recorded by:
#   1. Closing #14416 AND removing its `follow-through` label (required so the 14d closed-set pass stops).
#   2. Removing scripts/followthroughs/openrouter-dpa-transition-14416.sh, its .test.sh, the run_suite line in
#      scripts/test-all.sh, and regenerating scripts/suite-shard-legs.tsv and scripts/suite-durations.tsv.
#
# Convention: knowledge-base/engineering/operations/runbooks/followthrough-convention.md

set -uo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797) — directly below `set` (Rule A).
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace (see #7797)\n' >&2; exit 78 ;;
esac
# shellcheck disable=SC2329  # invoked via EXIT trap
_on_exit() {
  local rc=$?
  case "$rc" in
    2|3|5|78) ;;
    *) printf 'CANNOT ESTABLISH: unexpected exit status %s\n' "$rc"; exit 3 ;;
  esac
}
trap _on_exit EXIT

cannot() {
  printf 'CANNOT ESTABLISH: %s\n' "$1"
  exit 3
}

# Resolve current UTC date (YYYY-MM-DD), honoring strict optional override OPENROUTER_DPA_NOW_UTC.
raw_now="${OPENROUTER_DPA_NOW_UTC:-}"
if [ -n "$raw_now" ]; then
  if ! [[ "$raw_now" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9]{2}:[0-9]{2}:[0-9]{2}Z)?$ ]]; then
    cannot "OPENROUTER_DPA_NOW_UTC is not a valid YYYY-MM-DD or ISO-8601 UTC instant"
  fi
  today_utc="$(date -u -d "$raw_now" +%Y-%m-%d 2>/dev/null)" || cannot "OPENROUTER_DPA_NOW_UTC failed UTC date validation"
  expected_date="${raw_now:0:10}"
  [ "$today_utc" = "$expected_date" ] || cannot "OPENROUTER_DPA_NOW_UTC is not a calendar date"
else
  today_utc="$(date -u +%Y-%m-%d 2>/dev/null)" || cannot "failed to read UTC clock"
  if ! [[ "$today_utc" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    cannot "unexpected UTC date format from system clock"
  fi
fi

MILESTONE_1_DATE="2027-01-03"
MILESTONE_2_DATE="2027-01-10"

if [[ "$today_utc" < "$MILESTONE_1_DATE" ]]; then
  printf 'NOT YET: OpenRouter DPA transition review (#14416, Ref #14404) Milestone 1 opens %s (current UTC date: %s; Milestone 2 standalone DPA effective %s).\n' \
    "$MILESTONE_1_DATE" "$today_utc" "$MILESTONE_2_DATE"
  exit 2
fi

if [[ "$today_utc" < "$MILESTONE_2_DATE" ]]; then
  printf '%s\n' \
    "ACTION REQUIRED: OpenRouter DPA transition review Milestone 1 (<= ${MILESTONE_1_DATE}) is due (#14416, Ref #14404; UTC date: ${today_utc})." \
    '' \
    '- Verify currently executed Terms, DPA, EU addendum/election, SCCs or transfer mechanism, contracting entities,' \
    '  versions, effective dates, incorporation method, and order of precedence.' \
    '- Resolve Ordinary Terms section 10.2 link to the future standalone DPA and confirm current EU-election posture.' \
    '- Per 2026-12-22 CLO L3 re-audit: Phase-1 customer-BYOK requires zero vendor outreach; prepare for the' \
    "  Milestone 2 (${MILESTONE_2_DATE}) live public standalone DPA and Addendum A read-back." \
    '- Real/test credentials, customer data, EU-enabled routing, and Model 1 remain blocked until CLO gates pass.' \
    '- Do NOT close #14416 until both reviews complete; closing requires BOTH closing the issue AND removing its' \
    '  `follow-through` label.'
  exit 5
fi

printf '%s\n' \
  "ACTION REQUIRED: OpenRouter standalone DPA and Addendum A transition review Milestone 2 (${MILESTONE_2_DATE}) is due (#14416, Ref #14404; UTC date: ${today_utc})." \
  '' \
  '- Execute the CLO L3 internal live public OpenRouter standalone DPA and Addendum A read-back (effective' \
  "  ${MILESTONE_2_DATE}); zero Phase-1 vendor outreach (account-specific Connect reseller DPA applies to" \
  '  Phase 2 / Model 1 under CLO L4).' \
  '- Do not backdate future terms or treat EU API submission as a current election.' \
  '- Commit CLO review evidence before Stage-3 PR D enablement; real/test credentials, customer data, EU-enabled' \
  '  routing, and Model 1 remain blocked until all applicable gates pass.' \
  '- Once both 2027-01-03 and 2027-01-10 reviews are complete, close #14416 AND remove its `follow-through` label' \
  '  (both actions are required so the 14-day closed-set sweep stops).'
exit 5
