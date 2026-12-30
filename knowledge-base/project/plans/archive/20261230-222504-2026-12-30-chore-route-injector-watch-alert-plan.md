---
title: "chore(sentry): route the daily injector watch to an alert and declare a findings monitor"
date: 2026-12-30
slug: chore-route-injector-watch-alert
branch: feat-one-shot-14995-injector-watch-alert
issue: 14995
pr: 15034
type: chore
lane: cross-domain
brand_survival_threshold: none
---

# Route the daily injector watch to an alert, and declare a findings monitor

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-30. **Reviewers:** architecture-strategist (correctness, flow), code-simplicity-reviewer. The rest of the usual fan-out was left out on
the brief's limit. No review by a TypeScript or infrastructure specialist took place.

What changed: the job-output mechanism is proved for a *failed* job; the `clear` test has three terms, each with its own mutation; the claim that the first
monitor covers an unrouted findings monitor is corrected; the probe has fewer branches; the runbook text is shorter; the gate job has its present name; a
trap on naming the image is recorded.

Not taken: an expected word on every fixture. (The check that both-routed makes no request was kept then; the review ruling of 2026-12-30 replaced it.)

## Overview

The daily workflow `scheduled-egress-injector-watch.yml` checks the pinned credential injector. Its Sentry monitor
is red when anything is wrong, but no alert reads it, so nobody gets an email. This pull request does two things:

1. **Routes** `scheduled_egress_injector_watch` to the `cron-monitor-failure` email alert.
2. **Declares** a second monitor, `scheduled-egress-injector-findings`. It is red only for a critical finding with a fix, an open
   upstream advisory, or a day on which those two could not be measured. It starts unrouted, because its id does not
   exist until the apply (the two-PR rule). A later pull request routes it.

Why a second monitor: one that stays red emails once. If the first is already red for a small reason, a critical finding on top
sends nothing.

The design is ruled in
[decision-challenges.md](../../specs/archive/20261230-222504-feat-one-shot-14995-injector-watch-alert/decision-challenges.md). This plan implements it and
does not reopen it. The pull request is taken to green and reviewed, **not merged**. It uses `Ref #14995`, never `Closes`.

## Research Insights

**Premise validation (2026-12-30).** #14995, #13946, #14436 and #11637 are open. The monitor is still in the unrouted map on
`main`. Newest check-in: `ok` at 2026-12-30T14:24:56Z (scheduled run 52768738099), no incident, not muted. Its detector exists: a
read-only call to the detectors endpoint returned id `2914299`, enabled. Nobody else works on #14995 (`collision-precheck.sh`
finds only this pull request). No open `code-review` issue names the files.

**What the code does today**

- The watch script ends with one summary line (20 fields after its name) and `exit 1` when `FAILURES > 0`. An early
  `fail_fatal` or the xtrace refusal ends it before that line.
- When the scan or the canary cannot be trusted, the script turns each count that is 0 into `error` and keeps higher counts. So
  `cve_fixable_critical` above 0 is a finding even beside a failed canary, as ruled.
- `CVE_PROBLEMS` is `-` for no problem or a comma list. Only `gating` prints no `EGRESS_INJECTOR_WATCH_CVE status=` line. It is unset
  when the scan or its reading failed.
- `scheduled-marketplace-drift.yml` already reads one job's outputs in another job's heartbeat `status:`, but there the first job always succeeds.
  Here it ends in `exit 1`. That works: the runner sets job outputs without looking at the job's result (`JobExtension.cs`, "Evaluate and set
  job outputs"). Seen live in `dev-ledger-reconcile.yml` run 51316345770: `reconcile` failed, set its outputs, and `report` read them.
- `detectorIds` in `alert-reference.json` is sorted as strings: `2914299` goes **before** `2970385`, not at the end.
- The sweeper forwards only the names in the tracker's `secrets=` clause, comma-separated. The tracker names only `GH_TOKEN` today, so
  the new probe could not read Sentry until the issue body changes.
- The watch suite runs the script without setting `GITHUB_OUTPUT`. In CI the script would then write into the real step's output file.
- ADR-031 (2026-10-29) gives a monitor seat only where a cron's *silence* goes unseen. The findings monitor carries a *state*.
- Sentry mutes a monitor environment after a long open incident and never unmutes it (ADR-031, 2026-09-24).

**Learnings applied:** `2026-10-11-two-pr-rule-monitor-routing-recipe.md` (derive the id locally, let the PR plan gate prove it);
`workflow-patterns/2026-11-07-a-routing-change-is-declared-until-the-apply-and-the-prose-must-say-so.md` (write "declared", not
"emails", before the apply).

**Property List**

- P1. A red daily watch emails the org's active members.
- P2. A critical finding with a fix or an open advisory turns a monitor of its own red, even while the first one is already red.
- P3. A day on which P2 could not be measured never reads `ok`.
- P4. The tracker stays open until both monitors are routed and the findings monitor reads `ok`, and says when the second pull request is due.
- P5. An agent that reads the runbook knows what a red findings monitor does and does not send.

**Cut List**

- A second scan in the new job: P2 is bought by one word from the first scan; two scans could disagree (ruled).
- The probe's read of the workflow result, with `gh`: the Sentry check-in answers the question directly. Removing it leaves one read.
- A separate flag for "a `status=` line was printed": `CVE_PROBLEMS` already says it.
- A re-page while red: ruled out of this pull request; it becomes a condition before the flag goes on.
- A new tracker for the second pull request: #14995 stays open and its probe is widened.

## Files to Edit

| File | Change |
|---|---|
| `scripts/egress-injector-watch.sh` | compute `FINDINGS` (below); add `findings=` as the last summary field; append `findings=<word>` to `$GITHUB_OUTPUT` when it is set, before the final `exit 1`; describe the word in the header |
| `.github/workflows/scheduled-egress-injector-watch.yml` | `id: watch` on the run step; `outputs.findings` on the `watch` job; new job `findings-heartbeat`; header lines |
| `plugins/soleur/test/scheduled-egress-injector-watch.test.sh` | workflow contract for three jobs, mutation rows, the word for each fixture, raised `MIN_TESTS` |
| `apps/web-platform/infra/sentry/cron-monitors.tf` | new `sentry_cron_monitor.scheduled_egress_injector_findings`; correct the ROUTING comment of the first monitor |
| `apps/web-platform/infra/sentry/cron-monitor-alerts.tf` | move the watch label into `monitor_ids` (after `scheduled_approval_expiry`); replace its map entry with `scheduled_egress_injector_findings = "route after first apply (#14995)"` |
| `apps/web-platform/infra/sentry/alert-reference.json` | one more id in `cron-monitor-failure.detectorIds` |
| `apps/web-platform/infra/sentry/README.md` | the two counts, 32 to 33 |
| `apps/web-platform/scripts/sentry-monitors-audit.sh` | addendum, 32 to 33 |
| `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts` | the watch block selects its step by slug; its "unrouted" test goes, because the routing-parity test already holds each monitor to one place; one new test: the two monitor blocks are equal apart from label and name |
| `apps/web-platform/test/server/inngest/function-registry-count.test.ts` | add the slug to `NON_INNGEST_MONITORS` |
| `scripts/followthroughs/injector-watch-routing-14436.sh` and `.test.sh` | PASS needs both routes; the Sentry read |
| `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md` | see Phase 4 |
| `knowledge-base/engineering/architecture/decisions/ADR-031-sentry-as-iac.md` | short dated amendment |
| `knowledge-base/engineering/architecture/diagrams/model.c4` and `model.likec4.json` | counts 32 to 33 and 17 to 18, the second `17/15` to `18/15`, and the two slugs of this workflow; regenerate the JSON |
| `knowledge-base/operations/expenses.md` | one seat, about +$0.78 a month |

## Files to Create

None.

## Implementation Phases

Tests first in each phase (`cq-write-failing-tests-before`). Run only the suite of the file you changed, one at a time.

### Phase 1 — The word and the second heartbeat

The word, computed after the three checks and before the summary line:

| Word | When |
|---|---|
| `finding` | `cve_fixable_critical` or `ghsa_open_count` is a number above 0. Checked first, whatever else failed |
| `clear` | `cve_canary` is `ok`, `ghsa_open_count` is 0, and `CVE_PROBLEMS` is `-` or `gating` |
| `unmeasured` | everything else |

- Initialise `CVE_PROBLEMS=""`, so a failed scan never reaches `clear` and `set -u` cannot stop the script.
- These three terms are the ruled `clear` state, not a weaker one. `CVE_PROBLEMS` is set only after a regular expression has proved every
  count a number. With a good canary and no problem but `gating`, no count is turned into `error` and no `EGRESS_INJECTOR_WATCH_CVE status=`
  line is printed. A separate test of the 11 fields could never decide a case, so no test could prove it works. Say this in a comment.
- A fixable high finding, a fixable finding of unknown severity (it is counted, so it was measured; the runbook gives it the 7-day limit), a public package, an overdue review or a failed release read can still be `clear`. The first monitor is red
  for those. That is the ruled split.

The job, next to `heartbeat` and with the same permissions, runner, timeout, checkout and secrets:

```yaml
  findings-heartbeat:
    needs: [watch]
    if: always() && github.event_name == 'schedule'
    # ... as `heartbeat`, with:
          monitor-slug: scheduled-egress-injector-findings
          status: ${{ needs.watch.outputs.findings == 'clear' && 'ok' || 'error' }}
```

Never test for `finding`, and do not add `needs.watch.result`: an empty value must read `error`, and a watch that is red for another reason
must still be able to read `ok` here.

Suite changes:

- `unset GITHUB_OUTPUT` once at the top of the suite; `run_watch_case` sets it to a file in the case directory.
- The summary regexp goes from 19 to 20 fields after `status=`. For every case that prints the summary, the output file holds exactly
  one line and its word equals the summary's.
- Expected words, one case for each cause: `finding` for d2, e and one new case, a failed canary beside a critical finding; `clear` for a, c, d,
  `unknown` and the overdue review `two`; `unmeasured` for g2, `canary-silent`, `unclassified` and `page-100`. `WANT_WORD=<word>` before the call names it, and a
  counter proves that all of these were compared. (Review, 2026-12-30: also `finding` for `split`, and `unmeasured` for `gating` with another
  problem before or after it. Every case that reads `clear` must show a good canary, no advisory, no fixable critical and no problem line.)
- Workflow mutation rows: see Guard 1.

### Phase 2 — Terraform and the ledgers

- The new monitor copies `scheduled_egress_injector_watch`: crontab `17 6 * * *`, margin 1320, runtime 30, both thresholds 1, UTC. Its comment
  says what turns it red, that unmeasured is red on purpose, and that PR 2 routes it (#14995).
- Move the label, then update the counts in the README, the audit script, the registry test, `model.c4` and the expense row. Regenerate the JSON
  with `bash scripts/regenerate-c4-model.sh`. Count gates: `c4-count-parity.test.sh`, and T25 of `sentry-monitors-audit.test.sh`.
- `alert-reference.json`: produce it with the local read-only plan in the README ("Drift detection"). If that cannot run, take the CI artifact
  `sentry-alert-reference-expected-<run>`. Expected change: `2914299` between `2607514` and `2970385`, nothing else. Do not type it in by
  hand and stop there: the reference gate in the job `sentry-destroy-required` is the proof (the README still calls it `plan_pr`).
- Expense row: 32 to 33 declared; 32 billable after the one included = $24.96; steady state $53.96 a month. Amount cell unchanged until a
  billing read.
- Every count and price here is today's value plus one. If another monitor merges first, derive them again.
- Keep the edits in `README.md` and `alert-reference.json` minimal: PR #14988 edits both. Whichever merges second updates from `main` and
  regenerates the reference file.

### Phase 3 — The probe

`scripts/followthroughs/injector-watch-routing-14436.sh`, same name, so the tracker's directive stays valid:

1. Refuse xtrace (78), before anything else, now when `SENTRY_ACTIONS_RO_TOKEN` is set. Rewrite the header with it: the directive
   (`secrets=SENTRY_ACTIONS_RO_TOKEN`), the exit table and "Required env".
2. Find the place of each label in the Terraform file with the two existing patterns. A label in both places or in neither: exit 3.
   The watch in the unrouted map: exit 5 ACTION REQUIRED, "someone moved the route of #14995 back" (ruled). Both come before any token check or request.
3. The watch is routed: read the newest check-in of the findings monitor (review ruling, 2026-12-30: also when both are routed), then

| Newest check-in | Findings monitor unrouted | Both routed |
|---|---|---|
| `ok` | 5 ACTION REQUIRED: check that it has no incident, is not muted and that the newest scheduled run's log reads `findings=clear`, then open the alert pull request | 0 PASS |
| `error`, `missed` or `timeout` | 2 NOT YET, with the status | 5 ACTION REQUIRED: handle the newest scheduled run, whether the route came before or after this red |
| an empty list | 2 NOT YET | 3 CANNOT ESTABLISH |
| anything else: `in_progress` or any other word (never printed), another HTTP code, a reply that is not a list, a transport error, a missing or malformed token (the message names the fix, and the next step while unrouted) | 3 CANNOT ESTABLISH | 3 CANNOT ESTABLISH |

The request goes to `https://de.sentry.io/api/0/organizations/jikigai-eu/monitors/scheduled-egress-injector-findings/checkins/?per_page=1`, both
names pinned as literals as in `community-monitor-checkin-soak-5728.sh`. The token `SENTRY_ACTIONS_RO_TOKEN` travels through
`scripts/lib/bearer-curl.sh` (ADR-280), never in an argument. Print no other text from the reply: the
sweeper posts the output on a public issue.

What the sweeper does with each code: 0 closes #14995; 5, 2 and 3 comment and leave it open. So a false 0 is the costly error.
Off `main` the sweeper is always a dry run (review ruling, 2026-12-30): a run started by hand on the second pull request's branch would close the tracker early.

The test suite swaps its `gh` stub for a `curl` stub that records each call and refuses any other URL. The fixture tree also gets a copy of
`bearer-curl.sh`. The fixed count of checks moves with the rows. Run
`tests/scripts/test-argv-bearer-sweep.sh` too, because the probe now sends a bearer token.

### Phase 4 — Runbook, ADR, tracker

**Runbook** `iron-proxy-rebuild.md`:

- "When to rebuild": say that there are two monitors and what each is red for. Note that `findings=` in the log line is the word the second one reads.
- One paragraph in the same place: after any red on the findings monitor, and until it is routed after a red on either monitor, read the line of **every** scheduled run until one of a later day reads
  `status=ok` (once it is routed: `findings=clear`), where a re-run does not count; do not count on another email (at most one email per 1441 minutes per monitor); never archive the Sentry issue; after a long red, check
  that Sentry has not muted the monitor, because it never unmutes. Name
  the likeliest standing red: a fix state that stays unknown after a person has recorded the reading.
- "Before the flag is ever turned on": a new item, "a standing red emails again". The item on a separate routed monitor stays open, now naming
  the second pull request of #14995. The item on the watcher's alert says "declared in #15034", with its remaining condition.
- "Move the pin", step 4 goes: the tracker exists and the alert is routed. The probe's header stops naming that step.

**ADR-031**, dated amendment of a few sentences: a seat may carry a *state* only when all three hold: the state has its own response deadline, another
monitor's standing red would hide it, and no alert route other than that monitor's own reports it. First case: `scheduled-egress-injector-findings`.

**Tracker #14995**: not edited by this pipeline (ruled). The pull request body holds the exact new text for whoever merges, to paste right after the merge:
`secrets=SENTRY_ACTIONS_RO_TOKEN`, and both monitors in "Done when". Before the merge the old probe on `main` still needs `GH_TOKEN`. Until the text is
pasted, the new probe has no token and exits 3, so the tracker stays open.

**Pull request body**: `Ref #14995`, `Ref #13946`, `Ref #14436`; the overlap with PR #14988; the merge checks below; the new text for #14995; and that one
`::warning::` for the watch monitor on the merge run's audit is expected, because the audit runs before the apply.

## Merge checks (for the person who merges; an agent runs them on request)

All read-only. All must hold directly before the merge:

- the newest check-in of `scheduled-egress-injector-watch` still reads `ok`, with no incident and not muted, and its Sentry issue is still resolved. A
  route added while a monitor is red never fires for that failure;
- the alert `cron-monitor-failure` is still enabled;
- `sentry-destroy-required` is green on the final head, so `alert-reference.json` equals the plan;
- merge and apply finish before the next scheduled check-in, or start after it reads `ok`. Check-ins have landed between 12:11 and 17:05 UTC.

The second pull request comes after the apply and a scheduled `ok` check-in of the findings monitor, with no incident and not muted. Until then a red
findings monitor emails nobody. The watch monitor turns red for the same cause and is routed, but if it is **already** red for another cause (a public
package, an overdue review, a fix state still unknown), a new critical finding emails nobody until the second pull request is applied. Accepted while
the flag is off; the daily read in the runbook covers it.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing today. The broker flag is off everywhere, so no session's GitHub traffic passes the
  injector. After the flag goes on, a silent monitor would leave a vulnerable injector running past the 24-hour limit.
- **If this leaks, the user's data is exposed via:** no path here. The change handles counts and one word. The probe prints a status word to a
  public issue.
- **Brand-survival threshold:** none
- `threshold: none, reason: the infra paths touched only declare Sentry monitoring for a component that no user traffic reaches while FLAG_CREDENTIAL_BROKER is off, and the runbook blocks turning it on until both monitors are routed.`

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-031 (Phase 4). It extends the 2026-10-29 seat policy; nothing is reversed. No new ADR.

### C4 views

No new element. Checked against `model.c4`, `views.c4` and `spec.c4`: the actor is `founder` (receives the email, edge `sentry -> founder`); the
systems are `github` (runs the workflow) and `sentry` (receives the check-ins, edge `github -> sentry`); no data store and no access
relationship changes. What changes is the prose of the `github -> sentry` edge: its gated counts C4 and C5, and the slugs of this workflow. C6 and C9 stay at
15, C1 to C3 stay as they are, because no workflow is added. Proof: `plugins/soleur/test/c4-count-parity.test.sh` green.

### Sequencing

Neither the amendment nor the diagram states which monitors are routed: the unrouted map holds that, and the second pull request need not edit them.

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/sentry/`, the existing root: one new `sentry_cron_monitor`, one id added to `sentry_alert.cron_monitor_failure`. No provider, variable or
secret changes.

### Apply path

`apply-sentry-infra.yml` applies on the push to `main`. One create and one update in place. No destroy, so no `[ack-destroy]`. No downtime. This pipeline
does not merge and starts no apply.

### Distinctness / drift safeguards

The routing-parity test holds each monitor to one of the two lists. `sentry-destroy-required` holds the reference file to the plan. The daily drift job compares it with live
Sentry. Undo of the route: move the label back to the map and regenerate the reference file. The probe then exits 5 and keeps the tracker open.

### Vendor-tier reality check

One more seat, about +$0.78 a month, inside the $75 pay-as-you-go cap.

## Observability

```yaml
liveness_signal:
  what: Sentry cron monitors scheduled-egress-injector-watch and scheduled-egress-injector-findings
  cadence: daily, on scheduled runs only
  alert_target: email to the org's active members through sentry_alert.cron_monitor_failure (watch after this PR's apply; findings after the second PR)
  configured_in: apps/web-platform/infra/sentry/cron-monitors.tf and cron-monitor-alerts.tf
error_reporting:
  destination: Sentry Crons check-ins, project soleur-web-platform, through .github/actions/sentry-heartbeat
  fail_loud: the run's EGRESS_INJECTOR_WATCH line with findings=finding or findings=unmeasured, and a red watch job
failure_modes:
  - mode: critical finding with a fix, or an open upstream advisory
    detection: findings=finding, so findings-heartbeat posts error; the watch job is red too
    alert_route: watch monitor's email after this PR's apply, only if that monitor was not already red; findings monitor's email after the second PR
  - mode: the scan, the canary or the advisory read did not finish, or the script died early
    detection: findings=unmeasured or an empty output, so findings-heartbeat posts error
    alert_route: the same two monitors
  - mode: the scheduled run never starts, or a check-in is lost
    detection: Sentry records a missed check-in after the 1320-minute margin
    alert_route: the same two monitors
  - mode: the route is moved back, or the second PR is forgotten
    detection: scripts/followthroughs/injector-watch-routing-14436.sh in the daily sweeper
    alert_route: comment on issue 14995
logs:
  where: GitHub Actions run log of scheduled-egress-injector-watch.yml
  retention: 90 days, the GitHub default for run logs
discoverability_test:
  command: grep -E "sentry_cron_monitor.scheduled_egress_injector_watch.id" apps/web-platform/infra/sentry/cron-monitor-alerts.tf
  expected_output: "sentry_cron_monitor.scheduled_egress_injector_watch.id"
```

## Encryption Posture

```yaml
at_rest: []
in_transit: []
```

A Terraform file changes, but nothing here adds a store, a connection type or cryptography. The check-in and the API read use the HTTPS paths to Sentry that
other workflows and probes already use.

## Guard Contract

### Guard 1 — The findings word reaches the monitor, and only a measured clean day reads ok

**Property.** `scheduled-egress-injector-findings` receives `ok` only from a scheduled run whose own scan and advisory read both finished and found no
critical finding with a fix and no open advisory.

**Assembly.** One chain with no side entrance: the counts, then the one `FINDINGS` assignment block in `scripts/egress-injector-watch.sh`, the single write to
`$GITHUB_OUTPUT`, step output `steps.watch.outputs.findings`, job output `needs.watch.outputs.findings`, and the one `status:` expression of
`findings-heartbeat`. An empty value at any link compares unequal to `clear` and reads `error`. The suite covers the script by fixtures and
compares the whole workflow with one expected structure, so a second writer of the word or a second check-in is refused.

**Threat model.** Accidental drift. Accepted: someone who edits the script and its suite in one diff can weaken both; review is the control. Also accepted: a scanner
database that knows the canary packages but misses a new finding. Known limits: a re-run of an old scheduled run posts that day's result as today's; the
advisory read has no canary, so an empty list from upstream reads as measured.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | status expression tests `!= 'finding'`, or gains `&& needs.watch.result == 'success'` | RED: exact expression |
| 2 | `outputs:` removed from the `watch` job, or the step `id` renamed | RED: output contract |
| 3 | `always()` removed from this job's `if`, or its `&&` turned into `\|\|` | RED: exact `if`. Mutate one job at a time and require that the error names that job: the present `sed` changes every match |
| 4 | the slugs of the two heartbeat jobs swapped | RED: slug per job |
| 5 | the write to `$GITHUB_OUTPUT` moved below the final `exit 1` | RED: a failing case leaves the output file empty |
| 6 | the canary term dropped from `clear` | RED: `canary-silent` |
| 7 | the `CVE_PROBLEMS` term dropped | RED: `unclassified` |
| 8 | the advisory term dropped | RED: `page-100` |
| 9 | the advisory half of `finding` dropped (second member) | RED: case e |
| 10 | the scan half of `finding` checked only when the canary is `ok` | RED: failed canary beside a critical finding |
| 11 | the suite's word comparison removed or its cases skipped (own dispatch) | RED: `MIN_TESTS` floor |
| 12 | a second writer of the word: a line before the script, an `EXIT` trap, `BASH_ENV` | RED: whole-job comparison |
| 13 | a second check-in, in `findings-heartbeat` or in `watch` | RED: whole-job comparison |
| 14 | a narrowed step `if`, a missing public key, a `ref` on the checkout of `watch` | RED: whole-job comparison |
| 15 | the `CVE_PROBLEMS` test loses an anchor or gains a word, or the critical count is compared with `1` | RED: the rule for `clear`, and the cases with `gating` beside another problem |

Must pass although not the plain clean case: a public package, a fixable high finding and an overdue review each read `clear` with a red run.

### Guard 2 — The tracker closes only when both monitors are routed and the findings monitor reads ok

**Property.** The probe exits 0 only when both labels are in `monitor_ids`, neither is in the unrouted map, and the newest check-in of the findings monitor
reads `ok`.

**Assembly.** Two labels, one Terraform file, one function that reads a label's place, one check-in read, and one line that can print PASS. The sweeper
acts only on the exit code, and off `main` it is a dry run.

**Threat model.** Accidental drift. Accepted: the probe reads the checked-out file (a scheduled sweep reads `main`; off `main` the sweeper is a dry run), not the live alert; the apply and the daily drift job cover that.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | PASS when only the watch is routed (today's behaviour) | RED: the watch-only row wants 5 |
| 2 | PASS when only the findings monitor is routed (second member) | RED: that row wants 5 and the "moved back" text, without a token |
| 3 | a commented-out route counts as a route | RED: the comment row |
| 4 | an unknown status or an HTTP error maps to `ok` | RED: those rows want 3 |
| 5 | PASS without reading the check-in, or on `error`, `missed` or `timeout`; the token check moved above the "moved back" answer | RED: the both-routed rows; the row without a token |
| 6 | a row dropped from the suite (own dispatch) | RED: fixed count of checks |
| 7 | a quoted map key, or one with `:`, is not seen | RED: that row wants 3 |
| 8 | either sweeper job loses the dry run off `main` | RED: `sweep-followthroughs.test.sh`, DRY-1 |

Must pass although not canonical: the tracked file itself, with a token and a stub that
answers `ok` (0 or 5; never 3, the code for a file that does not parse).

## Domain Review

**Domains relevant:** Engineering, Operations

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent ruled the design on 2026-12-30 (decision-challenges.md): route now, new monitor unrouted, `ok` only for a measured clean result, one word from
the script, both monitors in the probe. Carried forward, not asked again.

### Operations

**Status:** reviewed
**Assessment:** one Sentry seat, about +$0.78 a month, inside the cap. The expense row is a task here. No vendor or contract changes, so no leader was started.

No user interface, legal text, marketing or personal data is touched. The GDPR gate does not apply: only counts and a status word move.

## Open Code-Review Overlap

None

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | [brief] "route the daily egress-injector watch monitor to the cron-monitor-failure alert" | Phase 2 | mapped |
| 2 | [brief] "declare a separate Sentry monitor for critical findings and open upstream advisories (unrouted first, two-PR rule)" | Phases 1 and 2 | mapped |
| 3 | [brief] "One PR, taken to green and reviewed but NOT merged" | Overview, Merge checks | mapped |
| 4 | [brief] "PASS only when both monitors are routed" | Phase 3 | mapped |
| 5 | [brief] "Runbook iron-proxy-rebuild.md gains" (four items) | Phase 4 | mapped |
| 6 | [brief] "Merge checks for the PR body" | Merge checks, Phase 4 | mapped |
| 7 | [issue #14995] "confirm that the newest check-in of the Sentry monitor reads ok, then open the alert pull request" | Research Insights, Merge checks | mapped |
| 8 | [issue #14995] "Then retire the probe" | — | descoped — justification: the findings monitor is not routed yet, so the probe is still needed; it retires after the second pull request |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Watch script, workflow, watch suite | asks 1–2; "The word is written before the script's final exit 1" | asked |
| Terraform files, reference file, README, audit script, two TypeScript tests, C4 files, expense row | "Files already known to change" | asked |
| Probe and its suite | ask 4 | asked |
| Runbook | ask 5 | asked |
| New text for the tracker body, in the pull request | — | inferred — justification: without `SENTRY_ACTIONS_RO_TOKEN` in the directive the probe of ask 4 can never read Sentry |
| ADR-031 amendment | — | inferred — justification: the new monitor falls outside the seat policy as written; the plan skill makes the record part of the change |
| Mute check in the runbook | — | inferred — justification: one sentence; Sentry's own mute would silence the red that ask 5 is about |

### Split Assessment

- Subsystems touched: 5 — `.github`, `apps/web-platform`, `scripts`, `plugins`, `knowledge-base`
- Planned files: 18 | Estimated changed lines: 400
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the count gates and parity tests fail unless the monitor, its heartbeat and every ledger move together, and the brief asks for one pull request

## Acceptance Criteria

- [x] AC1. `scheduled_egress_injector_watch` is in `monitor_ids` and not in the unrouted map; `scheduled_egress_injector_findings` is the reverse, with `(#14995)`. `sentry-cron-monitor-routing-parity.test.ts` is green.
- [x] AC2. The new monitor has the same crontab, margin, runtime, thresholds and time zone as the watch monitor; the block-equality test is green.
- [x] AC3. `sentry-destroy-required` is green on the head commit when the pull request is marked ready. Against the merge base, `alert-reference.json` gains only `2914299`.
- [x] AC4. The watch suite is green: every expected word of Phase 1, and one self-test for each of Guard 1's workflow rows 1 to 4.
- [x] AC5. The probe suite is green, with a row for each line of Phase 3's table and for both-routed with each status and without a token.
- [x] AC6. `sentry-monitor-iac-parity.test.ts`, `function-registry-count.test.ts`, `sentry-monitors-audit.test.sh` and `c4-count-parity.test.sh` are green.
- [x] AC7. The runbook holds the items of Phase 4, and no text says that the findings monitor emails anyone yet.
- [x] AC8. No added line, and no text written to the pull request or the issue, holds a `CVE-` or `GHSA-` id. Findings appear as counts.
- [x] AC9. The pull request body holds the exact new text for the body of #14995 (`secrets=SENTRY_ACTIONS_RO_TOKEN`, both monitors). This pipeline does not edit the issue. No closing keyword names it in the pull request or a commit.
- [x] AC10. The pull request body has the merge checks, `Ref` and never `Closes`, and the overlap with PR #14988. This pipeline merges, arms and applies nothing.

## Test Scenarios

- Given a clean scan and no open advisory, when a scheduled run ends, then the word is `clear` and both monitors read `ok`.
- Given a fixable high finding only, then the run is red, the word is `clear`, the watch monitor reads `error` and the findings monitor `ok`.
- Given a failed canary and one fixable critical finding, then the word is `finding`.
- Given the script stops in setup, then the output is empty and the findings monitor reads `error`.
- Given a manual run, then neither heartbeat job runs.
- Given both labels routed, when the probe runs, then it exits 0 only if the newest findings check-in reads `ok`, 5 on `error`, `missed` or `timeout`, and 3 without a token.

## Risks

| Risk | Answer |
|---|---|
| The watch goes red between the last check and the apply; the route then never fires for that failure | the merge window and the pre-merge read |
| Two emails for one critical finding once both are routed | accepted by the ruling; a missed email is the worse error |
| PR #14988 changes the same reference file | the later one regenerates; `sentry-destroy-required` refuses a stale file |
| The first findings check-in is red and nobody is emailed by it | the watch monitor is red for the same cause and is routed, but it emails only if it was not already red; the probe reads NOT YET, which holds back the second pull request |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, holds only placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6.
- The step heartbeat is `continue-on-error`. A green heartbeat job does not prove a delivered check-in: read `http_code=202` in its log.
- `needs.<job>.outputs` is still filled when that job failed, because the step wrote the file before it exited (evidence in Research Insights). The learning of
  2026-10-09 says the opposite in passing; it holds only for a job that failed before it wrote. A job killed before the write leaves it empty, which reads `error`.
- Do not write the image's name, or the runbook's file name that contains it, in the Sentry root, the audit script, the probe, its suite or the two TypeScript
  tests: Guard 3 of `iron-proxy-image-pin.test.ts` allows only listed files to name it. Write "the injector" and cite #14995.
- New Bash text in the suite must not hold the pin's digest or binary hash: Guard 5 of that suite refuses them.

## References

- Rulings and constraints: `knowledge-base/project/specs/archive/20261230-222504-feat-one-shot-14995-injector-watch-alert/`
- `apps/web-platform/infra/sentry/README.md`, "Adding or removing a cron monitor — the two-PR rule"
- ADR-031, ADR-033, ADR-280, ADR-325
- Ref #14995, #13946, #14436, #11637; overlap: PR #14988
