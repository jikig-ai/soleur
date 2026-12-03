#!/usr/bin/env bash
# Tests for infra-config-red-alert.sh (#7220).
#
# This emitter exists because reusing `seccomp_unenforced_alert`'s TRANSPORT reused its
# IDENTITY: an infra-config delivery failure filed an issue TITLED "Security profile (seccomp)
# not enforced", deduped against the seccomp label (so an open seccomp incident swallowed it),
# and paged the seccomp Sentry rule. So the properties under test are mostly about IDENTITY and
# about the two-state split — not about "does it call gh".
#
# The reachable/unreachable split is the second P1: the alert fires on ANY gate failure, and on
# 000/502/503 the listener is DOWN, where `-replace` on the handler bootstrap IS the documented
# route back. Emitting the reachable text there told the operator not to pull the exact lever the
# gate had just prescribed.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/infra-config-red-alert.sh"
PASS=0; FAIL=0

# Single owning trap for every sandbox this file allocates (ADR-129, rule (c)). Each mock set
# needs its own dir — the mocks are stateful per case — so they accumulate here and one EXIT
# trap reclaims them all. Without it a mid-run death (a failing assertion under a future
# `set -e`, a SIGINT) leaves a /tmp dir per case behind, and /tmp here is a machine-global
# 4 GiB tmpfs shared by parallel worktrees.
# One owning ROOT, not an array of children (from #7575, kept through this merge). `mk_sandbox`
# is always called as `T=$(mk_sandbox)`, i.e. in a COMMAND SUBSTITUTION, so an array append inside
# it lands in the subshell and is discarded — measured: every call left the array at length 0 and
# the trap reclaimed nothing, leaking a sandbox per case onto the shared 4 GiB tmpfs.
SANDBOX_ROOT="$(mktemp -d)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
cleanup_tmpdirs() { [[ -n "${SANDBOX_ROOT:-}" && -d "$SANDBOX_ROOT" ]] && rm -rf "$SANDBOX_ROOT"; return 0; }
trap cleanup_tmpdirs EXIT INT TERM
mk_sandbox() { local d; d=$(mktemp -d "$SANDBOX_ROOT/sb.XXXXXX") || return 1; printf '%s' "$d"; }

# CASES is the INDEPENDENT producer, incremented at every verdict CALL SITE and never inside
# ok()/bad(). A counter living inside the verdict helpers moves WITH the verdict, so stubbing
# bad() to a no-op drops the row and its count together and the accounting identity still holds.
#
# THIS SUPERSEDES THE STDOUT-CAPTURE RECONCILIATION this branch had added for the same finding
# (F7). Both are valid independent producers; keeping two mechanisms in one file would mean two
# things to keep in step and one of them silently rotting. #7575's call-site counter floors on
# CASES, which moves only with call sites, where a PASS-based floor DEFLATES when verdicts are
# discarded and so reports a vacuity that did not happen while hiding the one that did.
#
# TWO CORRECTIONS, both measured (#7546 review):
#
#   * "the repo-wide convention across 17 suites" was wrong. Measured 2026-08-20 by
#     `grep -lE 'CASES=\$\(\( *CASES *\+ *1 *\)\)' **/*.test.sh`: SIX suites, this one
#     included. It is a real and growing pattern, not yet a convention, and a number cited to
#     justify a design ruling should carry the value it actually has.
#   * "the stronger of the two" is true only against the mutation class it was chosen for. The
#     conservation identity PASS+FAIL == CASES catches a DROPPED verdict and is blind to a
#     SWAPPED one -- a helper that records a failure as a pass keeps the identity balanced at
#     66, because one verdict left a bucket and entered another. Measured: swapping bad() left
#     this suite reporting `66 passed, 0 failed (66 assertions)`, rc=0, with a live defect
#     present. Neither mechanism sees a swap; the known-negative self-test at the foot of this
#     file is what does, and it is why all four sibling suites now carry one.
#
# Never increment inside `$( )` — a subshell discards it.
CASES=0

ok()   { echo "  PASS: $1"; PASS=$((PASS + 1)); }
bad()  { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
has()  { grep -qF "$2" "$1"; }

mk_mocks() {
  local dir="$1"
  cat > "$dir/gh" <<'EOF'
#!/usr/bin/env bash
printf 'GH:%s\n' "$*" >> "$MOCK_GH_FILE"
if [[ "${1:-}" == "issue" && "${2:-}" == "list" ]]; then
  [[ -n "${MOCK_EXISTING_ISSUE:-}" ]] && printf '%s\n' "$MOCK_EXISTING_ISSUE"
  exit 0
fi
[[ "${MOCK_GH_WRITE_FAIL:-}" == "1" ]] && exit 4
exit 0
EOF
  cat > "$dir/curl" <<'EOF'
#!/usr/bin/env bash
printf 'CURL_ARG1:%s\n' "${1:-}" >> "$MOCK_CURL_FILE"
for a in "$@"; do
  [[ "$a" == https://* ]] && printf 'CURL_URL:%s\n' "$a" >> "$MOCK_CURL_FILE"
  [[ "$a" == "--noproxy" ]] && printf 'CURL_NOPROXY\n' >> "$MOCK_CURL_FILE"
  case "$a" in '{'*) printf 'CURL_BODY:%s\n' "$a" >> "$MOCK_CURL_FILE" ;; esac
done
[[ "${MOCK_CURL_FAIL:-}" == "1" ]] && exit 7
exit 0
EOF
  chmod +x "$dir/gh" "$dir/curl"
}

run_alert() {  # <detail> <reach>
  T=$(mk_sandbox); mk_mocks "$T"
  export MOCK_GH_FILE="$T/gh.log" MOCK_CURL_FILE="$T/curl.log"
  : > "$MOCK_GH_FILE"; : > "$MOCK_CURL_FILE"
  PATH="$T:$PATH" \
  SENTRY_INGEST_DOMAIN=o1.ingest.sentry.io SENTRY_PROJECT_ID=1 SENTRY_PUBLIC_KEY=k \
  INFRA_CONFIG_ALERT_RUN_URL=https://example/run INFRA_CONFIG_ALERT_SHA=abc123 \
    bash "$SCRIPT" --apply "$1" "$2" >/dev/null 2>&1
}

echo "infra-config-red-alert.test.sh"

# --- IDENTITY: the whole reason this file exists ------------------------------------------
run_alert "delivery channel is RED" reachable
CASES=$((CASES + 1))
if has "$MOCK_GH_FILE" 'ci/infra-config-red'; then
  ok "files under its OWN label, not ci/seccomp-unenforced"
else bad "did not use the ci/infra-config-red label"; fi
CASES=$((CASES + 1))
if grep -qF 'ci/seccomp-unenforced' "$MOCK_GH_FILE"; then
  bad "LEAKED the seccomp label — an open seccomp incident would swallow this alert"
else ok "never touches the seccomp label (no dedupe collision)"; fi
CASES=$((CASES + 1))
if grep -qiF 'seccomp' "$MOCK_GH_FILE"; then
  bad "issue text mentions seccomp — the fabricated-security-claim defect"
else ok "issue text makes no security claim"; fi
# jq -n pretty-prints, so the payload carries `"feature": "infra-config"` WITH a space —
# assert the rendered shape, whitespace-tolerant, rather than a compact form the code never emits.
CASES=$((CASES + 1))
if grep -qE '"feature":[[:space:]]*"infra-config"' "$MOCK_CURL_FILE"; then
  ok "Sentry tags feature:infra-config, not agent-sandbox"
else bad "Sentry payload did not carry feature:infra-config"; fi
CASES=$((CASES + 1))
if grep -qE '"feature":[[:space:]]*"agent-sandbox"' "$MOCK_CURL_FILE"; then
  bad "Sentry payload still tags agent-sandbox — would page the seccomp rule"
else ok "Sentry never tags agent-sandbox (no rule misroute)"; fi

# --- THE TWO-STATE SPLIT: reachable vs unreachable must NOT say the same thing ------------
run_alert "listener did not answer" unreachable
UNREACH_GH=$(cat "$MOCK_GH_FILE"); UNREACH_CURL=$(cat "$MOCK_CURL_FILE")
run_alert "died at a known line" reachable
REACH_GH=$(cat "$MOCK_GH_FILE")

CASES=$((CASES + 1))
if [[ "$UNREACH_GH" != "$REACH_GH" ]]; then
  ok "the two states produce DIFFERENT operator-facing output"
else bad "reachable and unreachable emit identical text — the contradiction defect"; fi
CASES=$((CASES + 1))
if grep -qF 'is not responding' <<<"$UNREACH_GH"; then
  ok "unreachable title says the channel is not responding"
else bad "unreachable state did not use its own title"; fi
# The load-bearing one: on 000/502/503 the gate PRESCRIBES -replace, so the alert must not
# assert app health or forbid the lever.
CASES=$((CASES + 1))
if grep -qiF 'app health is unaffected' <<<"$UNREACH_GH"; then
  bad "unreachable body asserts app health — it cannot know that when the listener is down"
else ok "unreachable body makes no app-health claim"; fi
CASES=$((CASES + 1))
if grep -qF 'Do NOT run' <<<"$UNREACH_GH"; then
  bad "unreachable body forbids -replace, contradicting the gate's own recovery guidance"
else ok "unreachable body does not contradict the gate on the -replace lever"; fi
CASES=$((CASES + 1))
if printf '%s' "$UNREACH_CURL" | grep -cF >/dev/null 'infra-config-listener-down'; then
  ok "unreachable Sentry op is distinguishable from the gate-red op"
else bad "unreachable state reused the gate-red Sentry op"; fi

# --- DEDUPE: comment on an open issue rather than filing a second -------------------------
T=$(mk_sandbox); mk_mocks "$T"
export MOCK_GH_FILE="$T/gh.log" MOCK_CURL_FILE="$T/curl.log"; : > "$MOCK_GH_FILE"; : > "$MOCK_CURL_FILE"
PATH="$T:$PATH" MOCK_EXISTING_ISSUE=4242 bash "$SCRIPT" --apply "recurred" reachable >/dev/null 2>&1
CASES=$((CASES + 1))
if has "$MOCK_GH_FILE" 'issue comment 4242' && ! has "$MOCK_GH_FILE" 'issue create'; then
  ok "comments on the open issue instead of filing a duplicate"
else bad "did not dedupe onto the existing open issue"; fi

# --- FAIL-OPEN: this runs on the failure path and must never abort the caller -------------
T=$(mk_sandbox); mk_mocks "$T"
export MOCK_GH_FILE="$T/gh.log" MOCK_CURL_FILE="$T/curl.log"; : > "$MOCK_GH_FILE"; : > "$MOCK_CURL_FILE"
PATH="$T:$PATH" MOCK_GH_WRITE_FAIL=1 MOCK_CURL_FAIL=1 bash "$SCRIPT" --apply "everything broken" reachable >/dev/null 2>&1
CASES=$((CASES + 1))
if [[ "$?" -eq 0 ]]; then
  ok "returns 0 even when BOTH gh and curl fail (fail-open contract)"
else bad "non-zero exit on telemetry failure — would mask the real failure it reports"; fi

# Sentry is skipped, not fatal, when its env is absent.
T=$(mk_sandbox); mk_mocks "$T"
export MOCK_GH_FILE="$T/gh.log" MOCK_CURL_FILE="$T/curl.log"; : > "$MOCK_GH_FILE"; : > "$MOCK_CURL_FILE"
env -u SENTRY_INGEST_DOMAIN -u SENTRY_PROJECT_ID -u SENTRY_PUBLIC_KEY \
  PATH="$T:$PATH" bash "$SCRIPT" --apply "no sentry env" reachable >/dev/null 2>&1
rc_nosentry=$?
CASES=$((CASES + 1))
if [[ "$rc_nosentry" -eq 0 ]] && [[ ! -s "$MOCK_CURL_FILE" ]] && has "$MOCK_GH_FILE" 'issue'; then
  ok "skips Sentry when its env is unset and still files the issue"
else bad "unset Sentry env broke the GitHub surface (rc=$rc_nosentry)"; fi

# --- #7220 review: THE THIRD STATE, for a gate that never ran -----------------------------
#
# The alert step fires on a job failure where the gate did not pass, which includes the gate
# being SKIPPED because something before it died. Neither existing body is true there:
# "reachable" asserts the files reached the server, "unreachable" asserts the channel did not
# answer. Both name an unmeasured cause. What is actually known is that activation is UNGRADED.
run_alert "the gate never ran" ungraded
UNGRADED_GH=$(cat "$MOCK_GH_FILE"); UNGRADED_CURL=$(cat "$MOCK_CURL_FILE")

CASES=$((CASES + 1))
if [[ "$UNGRADED_GH" != "$REACH_GH" && "$UNGRADED_GH" != "$UNREACH_GH" ]]; then
  ok "ungraded produces output distinct from BOTH other states"
else bad "ungraded reused another state's text — it would name a cause nothing measured"; fi
CASES=$((CASES + 1))
if grep -qF 'before it could be checked' <<<"$UNGRADED_GH"; then
  ok "ungraded title says the update was never checked"
else bad "ungraded state did not use its own title"; fi
# The two claims it must NOT make, because it cannot know either.
CASES=$((CASES + 1))
if grep -qF 'the files themselves reached the server' <<<"$UNGRADED_GH"; then
  bad "ungraded body asserts the files landed — nothing measured that"
else ok "ungraded body makes no delivery claim"; fi
CASES=$((CASES + 1))
if grep -qF 'did not answer' <<<"$UNGRADED_GH"; then
  bad "ungraded body asserts the channel did not answer — nothing asked it"
else ok "ungraded body makes no listener-down claim"; fi
CASES=$((CASES + 1))
if grep -qF 'infra-config-gate-ungraded' <<<"$UNGRADED_CURL"; then
  ok "ungraded Sentry op is distinguishable from both other ops"
else bad "ungraded state reused another Sentry op"; fi

# --- #7104 PR-B: THE FOURTH STATE, and the only NON-RED one -------------------------------
#
# The bounded re-push writes PRODUCTION on the sole no-SSH remediation channel and then, on the
# path #7104 exists to create, SUCCEEDS — so the run ends GREEN and, before this mode, told the
# operator nothing at all: the workflow's Sentry breadcrumb (op=infra-config-repush-attempted)
# matches no sentry_issue_alert rule, and the ledger issue is created CLOSED and only ever
# body-edited, which is by construction a surface that never notifies.
#
# The rows below are mostly about what this mode must NOT inherit from the three red ones. The
# dedupe-key row is the load-bearing one: `ci/infra-config-red` is the dedupe key for real P1
# gate failures, so a routine self-heal filed into it would be swallowed as a COMMENT on an open
# incident — or, worse, would itself become the open issue that swallows the next real one. That
# is the identical "two independent classes, one slot" defect this helper's own header records as
# the reason it is not seccomp_unenforced_alert, and it is the failure mode a naive reading of
# "route green runs through infra_config_red_alert" produces.
run_alert "the re-push applied and pass 2 verified" recovered
RECOV_GH=$(cat "$MOCK_GH_FILE"); RECOV_CURL=$(cat "$MOCK_CURL_FILE")

CASES=$((CASES + 1))
if [[ "$RECOV_GH" != "$REACH_GH" && "$RECOV_GH" != "$UNREACH_GH" && "$RECOV_GH" != "$UNGRADED_GH" ]]; then
  ok "recovered produces output distinct from ALL THREE red states"
else bad "recovered reused a red state's text — it would report a failure that did not happen"; fi

# THE DEDUPE-SLOT SEPARATION. Both directions matter, so both are asserted.
CASES=$((CASES + 1))
if grep -qF 'infra-config-recovery-notice' <<<"$RECOV_GH"; then
  ok "recovered files under its OWN infra-config-recovery-notice label"
else bad "recovered did not use its own label"; fi
CASES=$((CASES + 1))
if grep -qF 'ci/infra-config-red' <<<"$RECOV_GH"; then
  bad "recovered touched ci/infra-config-red — a self-heal would swallow (or be swallowed by) a real P1 gate failure in that dedupe slot"
else ok "recovered never touches the red dedupe slot"; fi
CASES=$((CASES + 1))
if grep -qF 'issue list --label infra-config-recovery-notice' <<<"$RECOV_GH"; then
  ok "recovered DEDUPES against its own label, so an open red incident cannot absorb it"
else bad "recovered deduped against the wrong label"; fi

# THE ci/ NAMESPACE IS RESERVED FOR RED ALARMS (plan :405 / R14.2). The recovered mode shipped
# as `ci/infra-config-recovered`, which is the literal name the plan names as the one not to use.
# The rationale is not cosmetic and it is not about the ledger alone: every other `ci/*` label in
# this repo is an alarm, the two live `ci/infra-config-red` issues literally read "needs a
# decision", and a p2 "no action needed" note in that namespace spends the P1 channel's
# credibility on a success.
CASES=$((CASES + 1))
if grep -qE 'ci/infra-config-recovered' <<<"$RECOV_GH"; then
  bad "recovered still files under ci/infra-config-recovered — the plan reserves ci/* for red alarms and names this exact string as the one not to use"
else ok "recovered's label is outside the ci/ alarm namespace"; fi

# --- #7104 PR-B review: THE RECOVERED BODY'S THREE UNMEASURED CLAIMS ----------------------
#
# The body asserted three things nothing in this run measured, and the first is INVERTED.
#
#   1. "the first attempt landed the files". The race is the opposite: the predicate that
#      authorises the re-push establishes only that the frame on the host describes a PREVIOUS
#      apply. Whether THIS apply's files landed is precisely what is unknown — it is why a
#      re-push happens at all.
#   2. "The website stayed up throughout". The only thing probed is the webhook endpoint, and
#      the container swap is still AHEAD of this step in the same job.
#   3. "no customer data is affected". Nothing in this workflow looks at customer data.
#
# An operator-facing body is the one artifact a non-technical founder reads end to end, so a
# reassurance that was never measured is worse here than in a log line.
CASES=$((CASES + 1))
if grep -qF 'the first attempt landed the files' <<<"$RECOV_GH"; then
  bad "recovered body claims the first attempt landed the files — INVERTED: the race is that it may not have, which is why a re-push fired"
else ok "recovered body makes no claim about what the first attempt delivered"; fi
CASES=$((CASES + 1))
if grep -qiF 'stayed up throughout' <<<"$RECOV_GH"; then
  bad "recovered body asserts the website stayed up — the only probe is the webhook endpoint, and the container swap is still ahead in this job"
else ok "recovered body makes no website-uptime claim"; fi
CASES=$((CASES + 1))
if grep -qiF 'no customer data is affected' <<<"$RECOV_GH"; then
  bad "recovered body asserts no customer data is affected — nothing in this workflow measured that"
else ok "recovered body makes no customer-data claim"; fi
# A ROLLING issue, not a per-event one. "Close it whenever you like" invites the operator to
# close the dedupe target, after which the next recovery files a fresh issue instead of
# commenting — converting the rolling record this mode exists to be into one issue per event.
CASES=$((CASES + 1))
if grep -qiF 'Close it whenever you like' <<<"$RECOV_GH"; then
  bad "recovered body invites closing the issue, which converts the rolling record into one issue per recovery"
else ok "recovered body does not invite closing its own dedupe target"; fi

# --- #7104 PR-B review: THE FIFTH STATE, for a re-push that FAILED ------------------------
#
# The re-push-failure path reused `reachable`, whose body opens "the files themselves reached
# the server" — false on the plan-failure path, where nothing was written. The workflow patched
# that by appending a clause telling the founder to "Ignore any suggestion that app health is
# unaffected", i.e. to disregard the body it is printed inside. A body that needs a disclaimer
# contradicting it is the wrong body.
run_alert "the bounded re-push did not deliver" repush_failed
RPF_GH=$(cat "$MOCK_GH_FILE"); RPF_CURL=$(cat "$MOCK_CURL_FILE")

CASES=$((CASES + 1))
if [[ "$RPF_GH" != "$REACH_GH" && "$RPF_GH" != "$UNREACH_GH" && "$RPF_GH" != "$UNGRADED_GH" && "$RPF_GH" != "$RECOV_GH" ]]; then
  ok "repush_failed produces output distinct from all four other states"
else bad "repush_failed reused another state's text"; fi
CASES=$((CASES + 1))
if grep -qF 'the files themselves reached the server' <<<"$RPF_GH"; then
  bad "repush_failed body asserts the files reached the server — false on the plan-failure path, where nothing was written"
else ok "repush_failed body makes no delivery claim"; fi
CASES=$((CASES + 1))
if grep -qiF 'Ignore any suggestion' <<<"$RPF_GH"; then
  bad "repush_failed body still needs a clause telling the operator to disregard the body it is in"
else ok "repush_failed body needs no self-contradicting disclaimer"; fi
CASES=$((CASES + 1))
if grep -qF 'infra-config-repush-failed' <<<"$RPF_CURL"; then
  ok "repush_failed Sentry op is distinguishable from all four other ops"
else bad "repush_failed reused another Sentry op"; fi
# It IS a red state: a production write was attempted on the sole no-SSH channel and the run is
# terminally red. p1, unlike recovered.
CASES=$((CASES + 1))
if grep -qF 'priority/p1-high' <<<"$RPF_GH"; then
  ok "repush_failed files at p1 — a spent recovery on the sole no-SSH channel is a real incident"
else bad "repush_failed did not file at p1"; fi

# Priority: a self-heal that worked is not a p1 page.
CASES=$((CASES + 1))
if grep -qF 'priority/p2-medium' <<<"$RECOV_GH" && ! grep -qF 'priority/p1-high' <<<"$RECOV_GH"; then
  ok "recovered files at p2, never p1 — it did not page the founder for a success"
else bad "recovered filed at p1 (or omitted p2) — pages the operator for a run that worked"; fi

CASES=$((CASES + 1))
if grep -qF 'retried itself and succeeded' <<<"$RECOV_GH"; then
  ok "recovered title says the retry succeeded"
else bad "recovered state did not use its own title"; fi

# The three claims it must NOT make, because all three are false on a successful self-heal.
CASES=$((CASES + 1))
if grep -qF 'did not finish applying' <<<"$RECOV_GH"; then
  bad "recovered body says the update did not finish — it did finish, on the second attempt"
else ok "recovered body asserts no failure"; fi
CASES=$((CASES + 1))
if grep -qF 'did not answer' <<<"$RECOV_GH"; then
  bad "recovered body asserts the channel did not answer — it answered"
else ok "recovered body makes no listener-down claim"; fi
CASES=$((CASES + 1))
if grep -qF 'we do not know whether the change took effect' <<<"$RECOV_GH"; then
  bad "recovered body says the outcome is unknown — pass 2 rendered verdict=verified"
else ok "recovered body makes no ungraded claim"; fi

CASES=$((CASES + 1))
if grep -qF 'infra-config-repush-recovered' <<<"$RECOV_CURL"; then
  ok "recovered Sentry op is distinguishable from all three red ops"
else bad "recovered state reused a red Sentry op"; fi
# Severity and message prefix: an `error`-level event prefixed "delivery gate RED" would train
# the operator to distrust the channel that carries real gate failures.
CASES=$((CASES + 1))
if grep -qE '"level":[[:space:]]*"warning"' <<<"$RECOV_CURL"; then
  ok "recovered emits at Sentry level warning, not error"
else bad "recovered emitted an error-level Sentry event for a successful recovery"; fi
CASES=$((CASES + 1))
if grep -qF 'delivery gate RED' <<<"$RECOV_CURL"; then
  bad "recovered Sentry message carries the 'delivery gate RED' prefix — the gate was GREEN"
else ok "recovered Sentry message does not claim the gate was red"; fi

# --- #7220 review: CALLER/CALLEE ENV LOCKSTEP ---------------------------------------------
#
# THE BUG THIS EXISTS FOR. The workflow's alert step exported SECCOMP_ALERT_RUN_URL /
# SECCOMP_ALERT_SHA — copied from the seccomp precedent — while this helper reads
# INFRA_CONFIG_ALERT_RUN_URL / INFRA_CONFIG_ALERT_SHA. Both were therefore ALWAYS empty, so
# every alert body omitted its Commit and CI run lines while its own prose told the operator
# that "the CI run linked below records exactly what was tried". The link was never there.
#
# This file's other cases could not see it: they set the CORRECT names themselves, so they
# proved the helper READS those variables and never that the caller SETS them. A check
# certifying a property adjacent to the one it was named for.
WF="$HERE/../.github/workflows/apply-deploy-pipeline-fix.yml"
if [[ -f "$WF" ]]; then
  # Every variable the helper reads out of the environment, derived from the helper rather than
  # listed here, so a newly-read variable is covered without editing this test.
  helper_vars=$(grep -oE '\$\{INFRA_CONFIG_ALERT_[A-Z_]+' "$SCRIPT" | sed 's/^\${//' | sort -u)
  n_vars=$(grep -c . <<<"$helper_vars")
  CASES=$((CASES + 1))
  if [[ "$n_vars" -ge 2 ]]; then
    ok "derived $n_vars INFRA_CONFIG_ALERT_* variable(s) from the helper"
  else bad "derived only $n_vars INFRA_CONFIG_ALERT_* variables — the extraction is broken, so the lockstep below is vacuous"; fi

  # The alert step's own env block, not the whole workflow: a sibling step legitimately exports
  # SECCOMP_ALERT_* for seccomp_unenforced_alert, and matching that would pass on the bug.
  alert_env=$(awk '
    /^      - name: Alert on a red infra-config gate/ { instep=1; next }
    instep && /^      - name: / { exit }
    instep && /^        run: \|/ { exit }
    instep { print }
  ' "$WF")
  missing=""
  while IFS= read -r v; do
    [[ -n "$v" ]] || continue
    grep -qE "^[[:space:]]+${v}:" <<<"$alert_env" || missing="${missing} ${v}"
  done <<<"$helper_vars"
  CASES=$((CASES + 1))
  if [[ -z "$missing" ]]; then
    ok "the alert step exports every INFRA_CONFIG_ALERT_* variable the helper reads"
  else bad "the alert step never sets:${missing} — the issue body would omit the Commit/CI-run lines it promises"; fi

  # And the inverse half: the step must not be exporting the seccomp names INSTEAD, which is the
  # exact shape of the original defect.
  CASES=$((CASES + 1))
  if grep -qE '^[[:space:]]+SECCOMP_ALERT_' <<<"$alert_env"; then
    bad "the alert step still exports SECCOMP_ALERT_* — the helper does not read those"
  else ok "the alert step does not export the seccomp variable names"; fi

  # --- #7220 review: THE STEP'S CONDITION MUST COVER A GATE THAT NEVER RAN ------------------
  #
  # `== 'failure'` excluded `skipped`, so a pre-gate failure notified nobody. Asserted on the
  # condition text because the branch it guards cannot be reached to observe otherwise.
  #
  # EXTRACTED WITH PyYAML, NOT awk (#7104 PR-B review). The previous extractor was
  # `awk '... /^        if: /{sub(...); print}'`, which reads ONE physical line at a fixed
  # indent. That is an extractor escape, and it fired: when the condition grew past one line and
  # became a folded `if: >-` block, the extractor returned the literal string `>-` and every
  # assertion below graded that instead of the condition. A guard whose subject can be silently
  # replaced by a YAML sigil is not pinning anything. Parsing the document yields the resolved
  # scalar regardless of whether it is written inline, folded, or literal-block.
  #
  # Whitespace is normalised because a folded scalar's line breaks become spaces, so the same
  # logical condition has several byte-representations.
  cond=$(python3 -c '
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
for job in wf.get("jobs", {}).values():
    for st in job.get("steps", []) or []:
        if str(st.get("name", "")).startswith("Alert on a red infra-config gate"):
            print(" ".join(str(st.get("if", "")).split()))
            sys.exit(0)
' "$WF" 2>/dev/null)

  CASES=$((CASES + 1))
  if [[ -n "$cond" && "$cond" != ">-" && "$cond" != "|" ]]; then
    ok "extracted the alert step's condition as a resolved scalar ($(wc -c <<<"$cond" | tr -d ' ') bytes)"
  else bad "could not extract the alert condition (got '${cond:-<empty>}') — every row below would be vacuous"; fi

  # A GATE THAT NEVER RAN. Since PR-B the condition keys on the VERDICT, not the step outcome:
  # pass 1 now soft-fails with verdict=pending and exit 0, so `outcome != 'success'` was false on
  # every new terminal-red path. An unset output is '' and `'' != 'verified'` is TRUE, so the
  # verdict form still covers the gate-never-ran case the #7220 review added this row for.
  CASES=$((CASES + 1))
  if grep -qF "steps.infra_config_gate.outputs.verdict != 'verified'" <<<"$cond" \
     && grep -qF "steps.infra_config_gate_pass2.outputs.verdict != 'verified'" <<<"$cond"; then
    ok "the alert keys on BOTH passes' verdicts, so an unset verdict (the gate never ran) still notifies"
  else bad "the alert condition is '${cond}' — it does not require both passes to be non-'verified', so a skipped gate or a mis-keyed pass 2 would notify nobody"; fi

  # A cancelled run must not page. `failure()` gave this for free; `!cancelled()` is the
  # equivalent once the condition also has to fire on a GREEN recovery, where `failure()` is
  # false by construction. Either is acceptable; a bare `always()` is not.
  CASES=$((CASES + 1))
  if grep -qE '(^|[^!])failure\(\)' <<<"$cond" || grep -qF '!cancelled()' <<<"$cond"; then
    ok "the alert cannot fire on a cancelled run (failure() or !cancelled() present)"
  else bad "the alert condition lost its cancellation guard — condition is '${cond}'"; fi
  CASES=$((CASES + 1))
  if grep -qF 'always()' <<<"$cond"; then
    bad "the alert condition uses always(), so a run the operator cancelled would file a P1 incident"
  else ok "the alert condition does not use always()"; fi

  # --- #7104 P0-B: THE LIVENESS PROBE MUST BE READABLE --------------------------------------
  #
  # The probe carried no `id:`, which is the root cause: its outcome is then unreadable, so a
  # re-push that BRICKED the sole no-SSH remediation channel is indistinguishable downstream
  # from "pass 2 was skipped for some other reason". Both halves are asserted — the step must
  # declare an id, and the alert step must actually read it — because either alone leaves the
  # state unreachable, and this is the one failure with no fallback lever.
  probe_id=$(python3 -c '
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
for job in wf.get("jobs", {}).values():
    for st in job.get("steps", []) or []:
        if str(st.get("name", "")).startswith("Verify webhook is alive post-re-push"):
            print(st.get("id") or "")
            sys.exit(0)
print("<step-absent>")
' "$WF" 2>/dev/null)
  CASES=$((CASES + 1))
  if [[ -n "$probe_id" && "$probe_id" != "<step-absent>" ]]; then
    ok "#7104 P0-B: the post-re-push liveness probe declares an id ($probe_id), so its failure is readable downstream"
  else
    bad "#7104 P0-B: the post-re-push liveness probe has no id (got '${probe_id:-<none>}') — its outcome is unreadable, so a re-push that bricked the only no-SSH channel cannot be distinguished from a routine skip"
  fi
  CASES=$((CASES + 1))
  if [[ -n "$probe_id" && "$probe_id" != "<step-absent>" ]] \
     && grep -qF "steps.${probe_id}.outcome" <<<"$alert_env"; then
    ok "#7104 P0-B: the alert step reads steps.${probe_id}.outcome, so the bricked-channel state reaches an arm"
  else
    bad "#7104 P0-B: the alert step never reads the liveness probe's outcome — the probe has an id nothing consumes, so the state is still unreachable from every arm"
  fi

  # --- #7104 PR-B: THE GREEN RECOVERY PATH MUST ALSO NOTIFY ---------------------------------
  #
  # The re-push writes production and then succeeds, so the run ends GREEN and `failure()` is
  # false. Before this row the condition was `failure() && ...` alone, and the one path this PR
  # exists to create was the one path that notified nobody.
  CASES=$((CASES + 1))
  if grep -qF 'steps.repush_apply.outcome' <<<"$cond"; then
    ok "the alert condition reads the re-push apply outcome, so a green recovery reaches the operator"
  else bad "the alert condition never mentions steps.repush_apply.outcome — a successful production re-push would notify nobody"; fi

  # THE INVERTED NULL TRAP. `!= 'skipped'` is the natural spelling and is wrong: a renamed or
  # typo'd step id resolves to '', and `'' != 'skipped'` is TRUE, so the mis-keyed case — the one
  # the backstop step exists for — would fire this alert on EVERY run rather than none.
  CASES=$((CASES + 1))
  if grep -qF "steps.repush_apply.outcome != 'skipped'" <<<"$cond"; then
    bad "the alert condition uses \`outcome != 'skipped'\`, which is TRUE for the empty string a renamed step id yields — it would alert on every run"
  else ok "the alert condition does not use the inverted-null \`!= 'skipped'\` form"; fi
else
  CASES=$((CASES + 1))
  bad "could not locate apply-deploy-pipeline-fix.yml — the caller/callee lockstep did NOT run"
fi

# --- #7220 review: THE ALERT STEP'S OWN LOGIC ---------------------------------------------
#
# Drives the step's real `run:` block with a stubbed emitter, so the branch selection and the
# operator-facing rendering are both graded. Run under GitHub's own default shell flags
# (`bash --noprofile --norc -eo pipefail`): `set -e` is ON there and NOT cleared by the block's
# own `set -uo pipefail`, so a harness using a bare `bash` would be blind to an abort.
if [[ -f "$WF" ]]; then
  step_body=$(awk '
    /^      - name: Alert on a red infra-config gate/ { instep=1 }
    instep && /^        run: \|/ { inrun=1; next }
    inrun && /^      - name: / { exit }
    inrun { sub(/^          /, ""); print }
  ' "$WF")
  n_body=$(grep -c . <<<"$step_body")
  CASES=$((CASES + 1))
  if [[ "$n_body" -ge 20 ]]; then
    ok "extracted the alert step's run block ($n_body lines)"
  else bad "extracted only $n_body lines of the alert step — every case below would be vacuous"; fi

  # <gate-outcome> <apply-outcome> <frame-json-or-empty> [NAME=VALUE ...]
  #
  # The trailing NAME=VALUE arguments are what make the re-push arms drivable at all. The two
  # positional outcomes were the whole environment this driver supplied, so every arm keyed on
  # REPUSH_APPLY_OUTCOME / PASS2_VERDICT / WEBHOOK_LIVENESS_OUTCOME ran with all of them EMPTY —
  # which is exactly one point in a space the step branches on five ways, and it is the point at
  # which the recovered and re-push arms are both unreachable. That is why P0-B was invisible
  # here: the suite could not construct the state in which the bug occurs.
  drive_step() {
    D=$(mk_sandbox)
    # Stub the emitter: record the ARGUMENTS, which is where reach-mode and WHERE live.
    cat > "$D/stub-helper.sh" <<'STUB'
infra_config_red_alert() { printf 'REACH=%s\n' "${2:-}" >> "$STEP_LOG"; printf 'DETAIL=%s\n' "${1:-}" >> "$STEP_LOG"; return 0; }
STUB
    mkdir -p "$D/ws/scripts"
    cp "$D/stub-helper.sh" "$D/ws/scripts/infra-config-red-alert.sh"
    printf '%s\n' "$step_body" > "$D/step.sh"
    : > "$D/step.log"
    if [[ -n "$3" ]]; then printf '%s' "$3" > "$D/resp.txt"; fi
    # The step hardcodes /tmp/infra-config-status-response.txt; point RESP at the fixture by
    # pre-seeding that path is not safe across parallel runs, so rewrite the one assignment.
    sed -i "s|^RESP=/tmp/infra-config-status-response.txt$|RESP=$D/resp.txt|" "$D/step.sh"
    grep -qF "RESP=$D/resp.txt" "$D/step.sh" || { CASES=$((CASES + 1)); bad "could not repoint RESP — driver is broken"; return 1; }
    local _g="$1" _a="$2"; shift 3
    env STEP_LOG="$D/step.log" GITHUB_WORKSPACE="$D/ws" \
      GATE_OUTCOME="$_g" APPLY_OUTCOME="$_a" "$@" \
      bash --noprofile --norc -eo pipefail "$D/step.sh" >"$D/out.txt" 2>&1
    STEP_RC=$?
    STEP_OUT=$(cat "$D/step.log")
  }

  # (a) The gate never ran -> ungraded, and it must not fall through to the frame branches.
  drive_step skipped failure ""
  CASES=$((CASES + 1))
  if grep -qF 'REACH=ungraded' <<<"$STEP_OUT"; then
    ok "a skipped gate alerts in the ungraded mode"
  else bad "a skipped gate did not alert as ungraded (rc=$STEP_RC, log=${STEP_OUT:-<empty>})"; fi
  CASES=$((CASES + 1))
  if grep -qF 'terraform apply' <<<"$STEP_OUT"; then
    ok "the ungraded detail names the step that actually failed"
  else bad "the ungraded detail does not name the failing step"; fi

  # (b) The gate ran and failed on a frame with a failed FILE -> the file and reason reach the
  #     operator, rather than "go read the CI log".
  drive_step failure success '{"fatal_line":0,"fatal_rc":0,"fatal_cmd":"","files_written":18,"files_total":19,"files":[{"file":"/etc/webhook/hooks.json","status":"failed","reason":"hooks_json_unparseable"}],"restarts":[]}'
  CASES=$((CASES + 1))
  if grep -qF '/etc/webhook/hooks.json' <<<"$STEP_OUT" && grep -qF 'hooks_json_unparseable' <<<"$STEP_OUT"; then
    ok "the failed file AND the host's reason reach the operator-facing detail"
  else bad "the failed file/reason never reached the detail (log=${STEP_OUT:-<empty>})"; fi

  # (c) Seam normalisation: fatal_cmd carries the handler's internal variable name.
  drive_step failure success '{"fatal_line":642,"fatal_rc":1,"fatal_cmd":"$SYSTEMCTL_PRIV daemon-reload","files_written":19,"files_total":19,"files":[],"restarts":[]}'
  CASES=$((CASES + 1))
  if grep -qF 'sudo systemctl daemon-reload' <<<"$STEP_OUT"; then
    ok "the seam name is rendered as the command that actually ran"
  else bad "fatal_cmd still shows the raw seam variable (log=${STEP_OUT:-<empty>})"; fi
  CASES=$((CASES + 1))
  if grep -qF 'SYSTEMCTL_PRIV' <<<"$STEP_OUT"; then
    bad "the raw \$SYSTEMCTL_PRIV seam name still leaks to the operator"
  else ok "no raw seam variable name leaks to the operator"; fi

  # --- #7104 P0-B: A RE-PUSH THAT BRICKS THE CHANNEL --------------------------------------
  #
  # THE STATE. The re-push applied cleanly, and the post-re-push liveness probe then found the
  # webhook listener DOWN — i.e. the recovery destroyed the only no-SSH remediation channel on a
  # host that cannot be replaced (cx33, 0/6 stock). The probe carried no `id:` and a bare-
  # expression `if:`, so it and pass 2 both received the implicit `success() &&`; the probe's
  # failure therefore SKIPS pass 2 rather than failing it.
  #
  # Every arm then declined in turn: recovered needs PASS2_VERDICT=='verified' (unset),
  # re-push-failure tested only for 'failure' and saw 'skipped', and gate-never-ran tested
  # `GATE_OUTCOME != 'failure'` — but pass 1 SOFT-FAILED with exit 0, so GATE_OUTCOME is
  # 'success' and that arm fired. The operator received "Server config update failed before it
  # could be checked — the site is up", "nothing needs re-provisioning", "The infra-config gate
  # never ran (outcome=success)". Every clause false, on the one failure whose lever
  # (-replace=terraform_data.infra_config_handler_bootstrap) is the only route back.
  drive_step success success '{"exit_code":0,"files_written":19,"files_total":19}' \
    REPUSH_APPLY_OUTCOME=success WEBHOOK_LIVENESS_OUTCOME=failure \
    PASS2_OUTCOME=skipped PASS2_VERDICT=
  CASES=$((CASES + 1))
  if grep -qF 'REACH=unreachable' <<<"$STEP_OUT"; then
    ok "#7104 P0-B: a bricked channel alerts in the UNREACHABLE mode"
  else bad "#7104 P0-B: a re-push that killed the webhook listener alerted as '${STEP_OUT//$'\n'/ }' — the channel is down and the operator is not being told so"; fi
  CASES=$((CASES + 1))
  if grep -qF 'never ran' <<<"$STEP_OUT"; then
    bad "#7104 P0-B: the operator is told 'the gate never ran' for a run whose gate ran, graded, deferred, re-pushed and bricked the channel — every clause of that message is false"
  else ok "#7104 P0-B: the bricked-channel path does not claim the gate never ran"; fi
  CASES=$((CASES + 1))
  if grep -qF 'terraform_data.infra_config_handler_bootstrap' <<<"$STEP_OUT"; then
    ok "#7104 P0-B: the detail names the -replace lever, which is the only route back on this path"
  else bad "#7104 P0-B: the detail never names terraform_data.infra_config_handler_bootstrap — the operator is given no lever for the one failure that removes every other one"; fi

  # THE GATE-NEVER-RAN ARM MUST NARROW. `!= 'failure'` made it the catch-all for every
  # GATE_OUTCOME that is not literally 'failure', which is how it swallowed the case above. It
  # must fire on the two states that actually mean "it never ran": skipped, and the empty string
  # a renamed step id yields.
  drive_step skipped failure "" REPUSH_APPLY_OUTCOME=skipped PASS2_OUTCOME=skipped PASS2_VERDICT=
  CASES=$((CASES + 1))
  if grep -qF 'REACH=ungraded' <<<"$STEP_OUT"; then
    ok "#7104 P0-B: a SKIPPED gate still alerts as ungraded (the arm narrowed without losing its own case)"
  else bad "#7104 P0-B: narrowing the gate-never-ran predicate dropped the case it exists for (log=${STEP_OUT:-<empty>})"; fi
  drive_step "" "" "" REPUSH_APPLY_OUTCOME=skipped PASS2_OUTCOME=skipped PASS2_VERDICT=
  CASES=$((CASES + 1))
  if grep -qF 'REACH=ungraded' <<<"$STEP_OUT"; then
    ok "#7104 P0-B: an EMPTY gate outcome (a renamed step id) also alerts as ungraded"
  else bad "#7104 P0-B: an empty GATE_OUTCOME did not reach the ungraded arm (log=${STEP_OUT:-<empty>})"; fi

  # THE RE-PUSH FAILURE GETS ITS OWN MODE, not the `reachable` body. That body opens "the files
  # themselves reached the server", which is FALSE on the plan-failure path where nothing was
  # written at all — and it was mitigated only by a clause asking a non-technical founder to
  # "Ignore any suggestion that app health is unaffected", i.e. to disregard the body it is
  # printed inside.
  drive_step success success "" REPUSH_APPLY_OUTCOME=failure PASS2_OUTCOME=skipped PASS2_VERDICT=
  CASES=$((CASES + 1))
  if grep -qF 'REACH=repush_failed' <<<"$STEP_OUT"; then
    ok "#7104 alert honesty: a failed re-push uses its OWN reach mode, not the reachable body"
  else bad "#7104 alert honesty: a failed re-push alerted as '${STEP_OUT//$'\n'/ }' — reusing a body whose first claim is false on this path"; fi

  # THE RESIDUE ARM. Narrowing gate-never-ran to {skipped, empty} leaves the case where the gate
  # RAN, did not fail, and we are here anyway — reachable when pass 1 rendered `unadjudicated`
  # (the 404 escape hatch, which adjudicates nothing) and something later in the job went red.
  # Without its own arm that case falls into the frame-derived branches, which all describe a
  # DELIVERY failure the gate never reported.
  drive_step success failure '{"exit_code":0,"files_written":19,"files_total":19}' \
    PASS1_VERDICT=unadjudicated REPUSH_APPLY_OUTCOME=skipped PASS2_OUTCOME=skipped PASS2_VERDICT=
  CASES=$((CASES + 1))
  if grep -qF 'unadjudicated' <<<"$STEP_OUT"; then
    ok "#7104 P0-B: a gate that ran, did not fail, and adjudicated NOTHING says so by name — it is not described as a delivery failure"
  else
    bad "#7104 P0-B: the unadjudicated residue alerted as '${STEP_OUT//$'\n'/ }' — the 404 escape hatch checked nothing and the operator is being told something else happened"
  fi
  CASES=$((CASES + 1))
  if grep -qF 'never ran' <<<"$STEP_OUT"; then
    bad "#7104 P0-B: the residue arm claims the gate never ran — it ran, and its own verdict says it adjudicated nothing, which is a different fact with a different remedy"
  else
    ok "#7104 P0-B: the residue arm does not claim the gate never ran"
  fi

  # THE RECOVERED ARM still wins on its own path, and the liveness arm must not steal it.
  drive_step success success "" REPUSH_APPLY_OUTCOME=success WEBHOOK_LIVENESS_OUTCOME=success \
    PASS2_OUTCOME=success PASS2_VERDICT=verified
  CASES=$((CASES + 1))
  if grep -qF 'REACH=recovered' <<<"$STEP_OUT"; then
    ok "#7104 P0-B: a genuine self-heal still reaches the recovered arm (the new arms did not steal it)"
  else bad "#7104 P0-B: the recovered path now alerts as '${STEP_OUT//$'\n'/ }'"; fi

  # --- #9597 / ADR-280: A REFUSED CREDENTIAL IS NOT A LISTENER OUTAGE -----------------------
  #
  # infra-config-verify.sh refuses a malformed deploy-webhook credential BEFORE any request: it makes
  # zero requests, truncates the status file and writes `credential_refused=true`. The alert step
  # would then read an EMPTY frame and file the `unreachable` P1 ("the listener may be down", whose
  # remedy is the OPPOSITE: -replace the handler bootstrap). The step maps the output to the
  # `ungraded` class ahead of the empty-frame arm. The producer side is pinned by the I12 rows of
  # the verify suite and the reference count by G1_EXPECTED_REFERENCES; this is the only place the
  # CONSUMER arm is executed. Mutants measured on a scratch workflow copy: arm deleted, the literal
  # compared against "yes", the arm moved after the empty-frame arm -- each must fail rows (1)-(4)
  # below by name.
  #
  # (1)-(4) The refusal, with NO frame (the state the producer leaves): ungraded, with the refusal's
  # own text, and not the listener-down class.
  drive_step failure success "" CREDENTIAL_REFUSED=true
  CASES=$((CASES + 1))
  if grep -qF 'REACH=ungraded' <<<"$STEP_OUT"; then
    ok "#9597 (1): a refused credential with no frame alerts in the UNGRADED mode"
  else bad "#9597 (1): a refused credential alerted as '${STEP_OUT//$'\n'/ }' — it must be ungraded"; fi
  CASES=$((CASES + 1))
  if grep -qF 'REACH=unreachable' <<<"$STEP_OUT" || grep -qF 'listener may be down' <<<"$STEP_OUT"; then
    bad "#9597 (2): a refused credential was filed as a listener outage — the original misfile, whose remedy is the opposite one (log=${STEP_OUT//$'\n'/ })"
  else ok "#9597 (2): a refused credential is not filed as a listener outage"; fi
  CASES=$((CASES + 1))
  if grep -qF 'REFUSED a deploy-webhook credential' <<<"$STEP_OUT" && grep -qF 'made NO request' <<<"$STEP_OUT"; then
    ok "#9597 (3): the detail is the refusal's own text (names the refusal and that no request was made)"
  else bad "#9597 (3): the refusal detail is not the credential-refused text (log=${STEP_OUT//$'\n'/ })"; fi
  CASES=$((CASES + 1))
  if [[ "$STEP_RC" -eq 0 ]] && ! grep -qF 'never ran' <<<"$STEP_OUT"; then
    ok "#9597 (4): the refusal arm exits 0 and does not borrow the gate-never-ran story"
  else bad "#9597 (4): the refusal arm exited rc=$STEP_RC or claimed the gate never ran (log=${STEP_OUT//$'\n'/ })"; fi

  # (5) CONVERSE: the arm is not "always ungraded". The same no-frame state with the output empty
  # (every run that did not refuse) or false still files the listener-down class.
  drive_step failure success "" CREDENTIAL_REFUSED=
  CASES=$((CASES + 1))
  if grep -qF 'REACH=unreachable' <<<"$STEP_OUT" && ! grep -qF 'REFUSED a deploy-webhook credential' <<<"$STEP_OUT"; then
    ok "#9597 (5a): an EMPTY credential_refused output with no frame still files the unreachable class"
  else bad "#9597 (5a): empty CREDENTIAL_REFUSED with no frame alerted as '${STEP_OUT//$'\n'/ }'"; fi
  drive_step failure success "" CREDENTIAL_REFUSED=false
  CASES=$((CASES + 1))
  if grep -qF 'REACH=unreachable' <<<"$STEP_OUT" && ! grep -qF 'REFUSED a deploy-webhook credential' <<<"$STEP_OUT"; then
    ok "#9597 (5b): CREDENTIAL_REFUSED=false with no frame still files the unreachable class"
  else bad "#9597 (5b): CREDENTIAL_REFUSED=false with no frame alerted as '${STEP_OUT//$'\n'/ }'"; fi

  # (6) The compare is the LITERAL the producer emits (`credential_refused=true`): any other spelling
  # does not take the arm, so a comparison widened to a truthy-looking set, or a producer drifting to
  # another literal, is caught by (1) and (6) from the two sides.
  for _cr in True TRUE yes 1 " true" "true "; do
    drive_step failure success "" "CREDENTIAL_REFUSED=$_cr"
    CASES=$((CASES + 1))
    if grep -qF 'REACH=unreachable' <<<"$STEP_OUT" && ! grep -qF 'REFUSED a deploy-webhook credential' <<<"$STEP_OUT"; then
      ok "#9597 (6): CREDENTIAL_REFUSED='$_cr' does not take the refusal arm (literal compare against \"true\")"
    else bad "#9597 (6): CREDENTIAL_REFUSED='$_cr' took the refusal arm or alerted as '${STEP_OUT//$'\n'/ }'"; fi
  done

  # (7) PRECEDENCE, asserted as found: the refusal arm sits ahead of the frame-parse arm and ahead of
  # every frame-derived arm, so `true` wins even over a parseable frame with a failed file. That is
  # not a defect: the output is written only by the verify run that REFUSED, in the same attempt
  # that truncated the status file and made no request, and that step exits 1 (pass 2 is then
  # skipped), so a refusal and a real frame cannot coexist in one job. Pinning it makes the
  # ordering explicit: a reorder that lets a frame outrank the refusal is a decision to take, not an
  # accident to make.
  drive_step failure success '{"fatal_line":0,"fatal_rc":0,"fatal_cmd":"","files_written":18,"files_total":19,"files":[{"file":"/etc/webhook/hooks.json","status":"failed","reason":"hooks_json_unparseable"}],"restarts":[]}' CREDENTIAL_REFUSED=true
  CASES=$((CASES + 1))
  if grep -qF 'REACH=ungraded' <<<"$STEP_OUT" && ! grep -qF 'REACH=reachable' <<<"$STEP_OUT" && ! grep -qF 'hooks_json_unparseable' <<<"$STEP_OUT"; then
    ok "#9597 (7): the refusal outranks a parseable frame (ordering pinned: ungraded, no frame-derived text)"
  else bad "#9597 (7): with credential_refused=true AND a parseable frame the step alerted as '${STEP_OUT//$'\n'/ }'"; fi
  # and the same parseable frame WITHOUT the refusal still reaches the frame-derived arms.
  drive_step failure success '{"fatal_line":0,"fatal_rc":0,"fatal_cmd":"","files_written":18,"files_total":19,"files":[{"file":"/etc/webhook/hooks.json","status":"failed","reason":"hooks_json_unparseable"}],"restarts":[]}' CREDENTIAL_REFUSED=
  CASES=$((CASES + 1))
  if grep -qF 'REACH=reachable' <<<"$STEP_OUT" && grep -qF 'hooks_json_unparseable' <<<"$STEP_OUT"; then
    ok "#9597 (7b): the same frame without the refusal still reaches the frame-derived reachable arm"
  else bad "#9597 (7b): the parseable frame without the refusal alerted as '${STEP_OUT//$'\n'/ }'"; fi
fi


# --- #13331: the DIRECT-EXEC form writes only with --apply; the sourced function is unchanged ----
# A refusal must leave BOTH stub logs empty: rc 64 alone is not the property (a gate that wrote
# first and exited 64 afterwards would satisfy it).
direct() {  # direct [env-assignments...] -- <SUT args...>
  T=$(mk_sandbox); mk_mocks "$T"
  export MOCK_GH_FILE="$T/gh.log" MOCK_CURL_FILE="$T/curl.log"
  : > "$MOCK_GH_FILE"; : > "$MOCK_CURL_FILE"
  local envs=()
  while [[ "$#" -gt 0 && "$1" != "--" ]]; do envs+=("$1"); shift; done
  shift
  DRC=0
  env PATH="$T:$PATH" SENTRY_INGEST_DOMAIN=o1.ingest.sentry.io SENTRY_PROJECT_ID=1 SENTRY_PUBLIC_KEY=k \
    ${envs[@]+"${envs[@]}"} bash ${XFLAG:-} "$SCRIPT" "$@" >"$T/out" 2>"$T/err" || DRC=$?
}
stubs_empty() { [[ ! -s "$MOCK_GH_FILE" && ! -s "$MOCK_CURL_FILE" ]]; }

direct --
CASES=$((CASES + 1))
if [[ $DRC -eq 64 ]] && grep -qi usage "$T/err" && stubs_empty; then ok "no args: exit 64, usage on stderr, no gh/curl call"
else bad "no args did not refuse cleanly (rc=$DRC)"; fi
direct -- "delivery channel is RED" reachable
CASES=$((CASES + 1))
if [[ $DRC -eq 64 ]] && stubs_empty; then ok "legacy bare-detail form (no --apply): exit 64, no gh/curl call"
else bad "bare-detail form wrote or did not exit 64 (rc=$DRC)"; fi
direct -- --bogus
CASES=$((CASES + 1))
if [[ $DRC -eq 64 ]] && stubs_empty; then ok "unknown flag: exit 64, no gh/curl call"
else bad "unknown flag did not refuse cleanly (rc=$DRC)"; fi
for args in "--apply" "--apply --dry-run" "--apply d reachable extra" "--help extra" "--apply d bogus" "--apply d --dry-run"; do
  # shellcheck disable=SC2086  # word-split on purpose: each string is one argv
  direct -- $args
  CASES=$((CASES + 1))
  if [[ $DRC -eq 64 ]] && stubs_empty; then ok "'$args': exit 64, no gh/curl call (a detail is required, extra words refuse)"
  else bad "'$args' did not refuse cleanly (rc=$DRC)"; fi
done
direct -- --help
CASES=$((CASES + 1))
if [[ $DRC -eq 0 ]] && grep -qi usage "$T/out" && stubs_empty; then ok "--help: exit 0, usage on stdout, no gh/curl call"
else bad "--help did not print usage cleanly (rc=$DRC)"; fi
direct -- --apply "d" reachable
CASES=$((CASES + 1))
if [[ $DRC -eq 0 ]] && has "$MOCK_GH_FILE" 'issue create' && grep -qxF 'CURL_URL:https://o1.ingest.sentry.io/api/1/store/' "$MOCK_CURL_FILE"; then
  ok "--apply: files the issue and posts to the pinned Sentry host"
else bad "--apply did not reach both surfaces (rc=$DRC)"; fi
CASES=$((CASES + 1))
if grep -qxF 'CURL_ARG1:--disable' "$MOCK_CURL_FILE" && grep -qx CURL_NOPROXY "$MOCK_CURL_FILE"; then
  ok "the Sentry curl carries --disable FIRST and --noproxy"
else bad "the Sentry curl is not transport-confined (no leading --disable / no --noproxy)"; fi
direct SENTRY_INGEST_DOMAIN=collector.example -- --apply "d" reachable
CASES=$((CASES + 1))
if [[ $DRC -eq 0 ]] && [[ ! -s "$MOCK_CURL_FILE" ]] && has "$MOCK_GH_FILE" 'issue create'; then
  ok "a non-Sentry ingest domain is refused: no curl, issue still filed"
else bad "a non-Sentry ingest domain received the Sentry key, or the issue was lost (rc=$DRC)"; fi
direct SENTRY_PROJECT_ID=1/../x -- --apply "d" reachable
CASES=$((CASES + 1))
if [[ $DRC -eq 0 ]] && [[ ! -s "$MOCK_CURL_FILE" ]] && has "$MOCK_GH_FILE" 'issue create'; then
  ok "a non-numeric project id is refused: no curl, issue still filed"
else bad "a non-numeric project id reached curl, or the issue was lost (rc=$DRC)"; fi
XFLAG=-x direct -- --apply "d" reachable
CASES=$((CASES + 1))
if [[ $DRC -eq 78 ]] && stubs_empty; then ok "under xtrace: exit 78, no gh/curl call"
else bad "ran under xtrace (rc=$DRC)"; fi
SRC_OUT="$( ( set -x; source "$SCRIPT" 2>/dev/null; echo "RC:$?"; declare -F infra_config_red_alert >/dev/null && echo DEFINED ) 2>/dev/null )"
CASES=$((CASES + 1))
if [[ "$SRC_OUT" == "RC:78" ]]; then ok "sourced under xtrace: source returns 78 (never exit) and defines no function"
else bad "sourced under xtrace did not refuse with return 78: $SRC_OUT"; fi
# The workflow SOURCES this file and calls the function with no --apply; that path must still write.
T=$(mk_sandbox); mk_mocks "$T"
export MOCK_GH_FILE="$T/gh.log" MOCK_CURL_FILE="$T/curl.log"; : > "$MOCK_GH_FILE"; : > "$MOCK_CURL_FILE"
( PATH="$T:$PATH" SENTRY_INGEST_DOMAIN=o1.ingest.sentry.io SENTRY_PROJECT_ID=1 SENTRY_PUBLIC_KEY=k
  set -euo pipefail; source "$SCRIPT"; infra_config_red_alert "sourced" reachable ) >/dev/null 2>&1
SRC_RC=$?
CASES=$((CASES + 1))
if [[ $SRC_RC -eq 0 ]] && has "$MOCK_GH_FILE" 'issue create' && has "$MOCK_CURL_FILE" 'CURL_URL:https://o1.ingest.sentry.io/'; then
  ok "sourced function (the workflow path) still files and posts without --apply"
else bad "the sourced function no longer writes (rc=$SRC_RC) -- the gate leaked into the function"; fi

# --- ASSERTION FLOOR ----------------------------------------------------------------------
# Floored on CASES, not PASS. PASS deflates whenever a verdict is discarded, so a floor on it
# reports a vacuity that did not happen and hides the one that did.

# KNOWN-NEGATIVE SELF-TEST (#7546 review). Ported from infra-config-gate.test.sh, which was the
# ONLY one of the four sibling suites to carry it -- and the only one that survived the mutation
# below. An assertion harness that has never been shown to emit a FAIL has not returned a pass.
#
# MEASURED on a sandbox copy, with a genuine defect present: swapping this suite's bad()
# to record a PASS instead of a FAIL left the suite reporting `66 passed, 0 failed (66 assertions)`, rc=0, zero FAIL lines.
# Every existing backstop held, because none of them can see a SWAP:
#   - the `FAIL -eq 0` exit gate  (FAIL never moves)
#   - any assertion-count floor        (the count is unchanged -- the verdict moved buckets)
#   - any passes+fails == cases identity (still balanced: one left one bucket, entered another)
# A swap is invisible to every count and every conservation identity by construction. The only
# thing that sees it is driving the REAL helper and asserting WHICH counter moved.
#
# Runs in a subshell so the side effects stay off the parent's tally.
if ( _p0="$PASS"; _f0="$FAIL"
     bad "self-test (expected -- this line proves bad() records a FAILURE)" >/dev/null 2>&1
     [[ "$FAIL" -eq $((_f0 + 1)) && "$PASS" -eq "$_p0" ]] ); then
  :
else
  echo "harness self-test: the REAL bad() does not record a failure into FAIL -- it is neutered, or it records failures as passes. Every verdict above is unverifiable." >&2
  exit 1
fi

# THE p1 MODES MUST REACH AN OPERATOR SURFACE (#7546 review).
#
# Both the weekly operator digest and the cron-action-required-sla escalation clock SELECT on
# `--label action-required`; neither selects on priority. So a p1 issue carrying only its dedupe
# label, domain/engineering and priority/p1-high appears in NEITHER -- while the p2 `recovered`
# notice did get a digest line. Pinned per-mode rather than globally, because putting it on
# `recovered` would page the operator for a run whose entire message is "no action needed".
CASES=$((CASES + 1))
ar_problems=""
grep -qF -- '--label action-required' <<<"$RPF_GH"     || ar_problems="$ar_problems repush_failed:missing"
grep -qF -- '--label action-required' <<<"$UNREACH_GH" || ar_problems="$ar_problems unreachable:missing"
grep -qF -- '--label action-required' <<<"$RECOV_GH"   && ar_problems="$ar_problems recovered:present-but-must-not-be"
if [[ -z "$ar_problems" ]]; then
  ok "the two decision-needing modes (repush_failed, unreachable) carry action-required so the digest and the SLA clock can see them; recovered does not"
else
  bad "action-required routing is wrong:$ar_problems — a p1 without it reaches neither the operator digest nor the SLA clock, and the issue body's own 'reply on this issue' promise is addressed to a surface nobody reads"
fi

# --- ACCOUNTING CONSERVATION (from #7575, kept through this merge) ------------------------
# Every counted case must have recorded exactly one verdict. This is what catches a neutered
# ok()/bad(): the helper stops recording while CASES, incremented at the call site, does not.
# Reported DIRECTLY rather than through FAIL — routing it through the counter a neutered verdict
# helper is corrupting is the vacuity one level up.
if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf '\n[FATAL] accounting: %d verdict(s) recorded across %d counted case(s).\n' \
    "$((PASS + FAIL))" "$CASES" >&2
  if [[ $((PASS + FAIL)) -lt "$CASES" ]]; then
    printf '  An assertion was counted but its verdict was not recorded — that is what a neutered ok()/bad() looks like.\n' >&2
  else
    printf '  A verdict was recorded at a call site with no `CASES=$((CASES + 1))` before it. This is a harness bug, not a product failure: add the increment at that call site.\n' >&2
  fi
  echo "=== Results: $PASS passed, $FAIL failed ($CASES assertions) ==="
  exit 1
fi

ALERT_MIN_ASSERTIONS=96
if [[ "$CASES" -lt "$ALERT_MIN_ASSERTIONS" ]]; then
  printf '\n[FATAL] anti-vacuity floor: only %d assertion(s) ran, expected >= %d.\n' \
    "$CASES" "$ALERT_MIN_ASSERTIONS" >&2
  echo "=== Results: $PASS passed, $FAIL failed ($CASES assertions) ==="
  exit 1
fi

echo ""
echo "=== Results: $PASS passed, $FAIL failed ($CASES assertions) ==="
[[ "$FAIL" -eq 0 ]] || exit 1
