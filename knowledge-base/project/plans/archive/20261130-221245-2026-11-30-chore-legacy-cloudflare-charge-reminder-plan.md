---
title: "chore(ops): remind after 2026-12-21 to confirm the legacy Cloudflare account was charged nothing more"
type: chore
date: 2026-11-30
slug: chore-legacy-cloudflare-charge-reminder
branch: feat-one-shot-13198-legacy-charge-reminder
issue: 13198
epic: 13201
lane: cross-domain
brand_survival_threshold: none
---

# chore(ops): legacy Cloudflare charge reminder (Ref #13198)

## Enhancement Summary

**Deepened on:** 2026-11-30. **Agents used:** one CTO ruling; every lookup was inline (token discipline, tiny change).

1. Observability fields filled (the deepen gate applies to `scripts/`).
2. Precedent check: shape taken from `arm-token-revisit-12229.sh` minus its file reads, per the CTO ruling.
3. Measured causes for the three learning errors; (b) stays "cause not established".
4. Halt gates 4.6, 4.7, 4.8, 4.12 pass; 4.5, 4.55, 4.9, 4.10, 4.11, 4.13 do not fire (no network symptom, cutover, UI, store, guard, or new scheduled task: the sweeper already exists).

## Overview

Three items, one draft PR (#13211). The PR body says `Ref #13198`, never `Closes`.

1. A notify-only follow-through probe that says, daily from 2026-12-22, that the legacy-account invoice read is owed.
2. The owed learning about three errors made around the merge of PR 13205.
3. One false sentence in ADR-329 "Cost Impacts".

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Research Insights

**Premise validation (2026-11-30).** #13198, #13201, #12931 and #13199 are open; PR 13205 is merged as `e8599556bd`; PR 13207
and PR 13169 are open drafts. No `*-13198.sh` probe exists. ADR-329 still carries "The old zone's Pro plan cost $0";
`expenses.md` on main carries $25.00/month and $112.90. Collision: the only open PR naming 13198 is this one (#13211).
PR 13207 adds one other learning (a dropped re-pin step); no overlap. PR 13169 edits `scripts/test-all.sh`, both suite TSVs,
ADR-329 and `expenses.md`, so this PR registers beside the sibling revisit suites and leaves `expenses.md` untouched.

**Sweeper, read in `scripts/sweep-followthroughs.sh` (daily, `0 18 * * *`).**

| State of the issue | exit 0 | exit 1 | exit 2 / 3 / 5 / other |
|---|---|---|---|
| open, labelled, before `earliest` | nothing is posted or run | same | same |
| open, labelled, after `earliest` | PASS comment, issue closed | FAIL comment every sweep | one comment EVERY sweep (NOT YET, CANNOT ESTABLISH, ACTION REQUIRED, TRANSIENT) |
| closed as completed within 14 days, still labelled | silent | reopened | 5 comments every sweep; the rest are silent |

- So an exit-5 comment repeats once a day until the `follow-through` label is removed. Removing the label is enough; closing the issue alone does not end it for 14 days.
- A directive whose script is not on the default branch only logs an error. Hence the body edit and the label come after the merge.
- A fenced or indented directive is not parsed. An empty or unreadable `earliest=` becomes epoch 0 and fires at once, so the text
  must stay true when read early.
- Closing #13198 before about 2026-12-08 drops it out of the 14-day lookback before `earliest`: the reminder would never fire.
- The issue edit is not gated by `follow-through-directive-gate.sh` (it gates `gh issue create` only), so the parse is checked by a dry run.

**Siblings.** `arm-token-revisit-12229.sh` and `inngest-write-token-revisit-12738.sh` (shape, xtrace refusal, stub marker,
RETIREMENT header, floors). `claude-cli-fable-bump-12514.sh` has no suite; `hosted-destroy-ask-window-9776.sh` reads Better Stack.
Registration of a sibling suite: a `run_suite` line in `scripts/test-all.sh` plus one row in each of `scripts/suite-shard-legs.tsv`
and `scripts/suite-durations.tsv` (written by `python3 scripts/regenerate-shard-manifest.py --incremental --write`). The
affected-set edge is derived from the file names.

**Learning evidence (transcript `b00b18d1…jsonl`, times UTC, 2026-11-30).**

- (a) 13:56:46 the Phase 7 poll logged `queue_wait_expired` (6 idle ticks) and synced the branch; ready run 46431863890
  (created 13:46:47, head `85c07a337f`) became `cancelled` at 13:57:19. A red `test` row from the cancelled run 46430575353 (the
  ready event cancelled it at 13:47) was on the head. This is the defect #13165, fixed by PR 13167, merged 00:17:29, 13.5 hours
  earlier. The session extracted the poll at 13:47:35 from the main checkout's plugin copy (HEAD `1dda5c4301`,
  2026-11-29T16:36:16Z), which predates the fix; the extracted file has no mention of 13165. The session's own message
  called the cause "probable"; the learning corrects it.
- (b) 14:30:50 a hand-written watch printed `ALL PUSH RUNS COMPLETED` above its own listing, in which CI and Tenant integration were
  `in_progress`. Predicate: `if ! printf '%s\n' "$p" | grep -qv '^completed'`. Cause NOT established: replays in plain bash and behind the
  grep wrapper hook, with and without pipefail, did not reproduce it. The replacement counts total and open and needs both.
- (c) 13:47:38 the message to the session owning #12931 said the merge "starts only the unfiltered main runs". The list came from push
  triggers and omitted `web-platform-release.yml` and `post-merge-monitor.yml` (`workflow_run` on CI). Corrected at 14:31:05.
  `image-cve-verdict`, started by the release run, surfaced at 14:58. The 12 runs the merge started ended by 15:02:36; comment 7282686344 on
  #13198 counts 13 `push` and `workflow_run` runs on that commit by 15:14:53, two of them not started by the merge (see the learning).

Existing learnings searched: `workflow-patterns/2026-11-29-a-wait-loop-must-read-the-verdict-the-failure-scan-already-has.md` (the defect behind
(a), not the stale copy), `2026-09-24-my-own-push-cancelled-the-green-certificate-…`, `2026-06-02-auto-merge-livelock-…`,
`2026-09-26-git-show-main-on-a-dirty-detached-root-reads-stale-content.md` (stale ref reads, not stale executed plugin text). None covers (a)-(c).

**Property list.** P1: from 2026-12-22 a daily comment on #13198 states the owed read until a person ends it. P2: the probe cannot close or
reopen the issue. P3: the three errors and their measured causes are findable. P4: ADR-329 no longer says $0.
**Cut list.** Ledger-aware parsing (couples to a table PR 13169 edits; a wrongly set `retired` would soften the heading). Pinned date guard
in the probe (`earliest=` already gates both modes). Runbook edit. C4 edit. New ADR.

**Coverage note.** The plan skill's 275 KB sharp-edges catalogue was searched by keyword, not read whole (token discipline). Research agents were not
spawned; the lookups were inline. One CTO ruling was taken (decision-challenges.md).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing in the product; the operator misses a daily GitHub comment, and a further $5.00 legacy charge could go unread.
- **If this leaks, the user's data is exposed via:** no exposure path; the probe holds no credential, reads no file and makes no network call.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** internal reminder text and documentation; no user-facing path is touched.
- threshold: none, reason: no sensitive path is in the diff (scripts/followthroughs, suite registration, knowledge-base prose).

## Observability

```yaml
liveness_signal:
  what: "one ACTION REQUIRED comment on #13198 per sweep from the first sweep that starts on or after 2026-12-22T00:00Z until the follow-through label is removed"
  cadence: "daily, scheduled-followthrough-sweeper.yml (0 18 * * *; recent scheduled runs started between 22:32 and 03:34 UTC)"
  alert_target: "comment on #13198"
  configured_in: "the directive in #13198's body, added after the merge"
error_reporting:
  destination: "the sweeper's run log, plus its missing-directive report"
  fail_loud: "after earliest=, exit 5 and exit 78 both post a comment on an open, labelled issue"
failure_modes:
  - mode: "directive fenced, indented or absent"
    detection: "sweeper run log and its missing-directive report; the post-merge dry run"
    alert_route: "the agent running Phase 5"
  - mode: "issue closed before 2026-12-08 as completed"
    detection: "not detected by the sweeper after its 14-day lookback; prevented by the line added to the issue body"
    alert_route: "the issue body line"
logs:
  where: "GitHub Actions run logs of the sweeper and the issue's comments"
  retention: "Actions log retention; comments are permanent"
discoverability_test:
  command: grep -om1 ACTION scripts/followthroughs/legacy-cf-final-charge-13198.sh
  expected_output: "ACTION"
```

## Files to Create

- `scripts/followthroughs/legacy-cf-final-charge-13198.sh` (mode 755)
- `scripts/followthroughs/legacy-cf-final-charge-13198.test.sh` (mode 755)
- `knowledge-base/project/learnings/workflow-issues/2026-11-30-the-fix-was-on-main-and-my-session-ran-the-copy-from-before-it.md`

## Files to Edit

- `scripts/test-all.sh`: one `run_suite "scripts/legacy-cf-final-charge-13198"` line with a short comment, directly after the `inngest-write-token-revisit-12738` line
- `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`: one row each, written by the generator
- `knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md`: one sentence
- `knowledge-base/project/learnings/workflow-patterns/2026-11-29-a-wait-loop-must-read-the-verdict-the-failure-scan-already-has.md`: one recurrence pointer line

Nothing under `apps/web-platform/infra`, `.github/workflows`, `.github/actions`, `tests/scripts/lib`, `scripts/lib`; not `.mcp.json`, `0`, `doppler.json`, `expenses.md`.

## Open Code-Review Overlap

2 open issues name these files: #8881 (K=6 to K=7 rebalance record) and #7942 (unrun mutation batteries). Acknowledge both: they concern
shard balance and other suites; this PR adds one row through the generator.

## Implementation Phases

**Phase 1 — probe, test first.**

1. Write the suite; see it fail.
2. Write the probe: `set -uo pipefail`, the sibling xtrace refusal (exit 78), `# soleur:followthrough-stub v1`, one printed message, `exit 5`. No arguments, no
   environment reads, no file reads, no network, no `trap`/`exec`. Header: notify-only, exit semantics (5; 78 under xtrace; never 0 or 1), credential
   posture none, `earliest=` lives only in the directive, RETIREMENT list (both files, the `run_suite` line, both TSV rows, the directive in #13198's body).
   Message content: ACTION REQUIRED; read, in the owner's signed-in session, the legacy account's (`4d5ba6f0`) invoices and subscriptions;
   only a read made on or after 2026-12-21 counts and until then the row stays `active`; if nothing further was charged, set the
   "Cloudflare Load Balancing (legacy account)" row of `knowledge-base/operations/expenses.md` to `retired` and record the read on #13198; any charge above $0.00
   dated after 2026-11-21 leaves the row as it is and is reported on #13198; afterwards close #13198 by hand if its other items are done, and remove the
   `follow-through` label, which is what stops this daily comment. Amended by the CTO ruling after review (D, E in `decision-challenges.md`): the
   outcome cutoff is the last recorded charge (2026-11-21, above $0.00), the ledger is named as `operations/expenses.md`, and the lines are short.
3. Register: `run_suite` line, then `python3 scripts/regenerate-shard-manifest.py --incremental --write`.

**Phase 2 — learning.** One new file covering (a)-(c), from the evidence above. (a): a merged fix does not protect a session that runs the copy from before it;
check that the plugin root carries `origin/main`'s version before extracting a poll. (b): say "cause not established"; prevention: count total and open, and read the listing
under the headline before reporting it. (c): prevention: enumerate `push` and `workflow_run` triggers plus the runs those start. Add the one-line pointer to the
2026-11-29 file. Search open issues, then file ONE workflow-fix issue for (a) only (scope: take an extracted ship or merge-pr fence from a checkout that has
`origin/main`'s version, or warn when the plugin root's copy differs), with the `wg-defer-only-after-inline-triage` justification in its body: this PR may
not carry a skill or hook change; `Ref #13198`.

**Phase 3 — ADR-329.** Replace the one sentence with: "The old zone's Pro plan was billed at $25.00/month from 2026-08-05, $112.90 in total per the expense
ledger (corrected 2026-11-30, #13198: this line said $0); the new zone stays on Free (all rule counts fit the Free". Break the new text into extra lines above the line starting
`caps; only Super Bot Fight Mode`, which stays byte-identical (it carries "Load Balancing (about $5/mo base) is deferred", which PR 13169's addendum
quotes as superseded). "Neutral to slightly lower." stays. No status, title or decision change.

**Phase 4 — checks, then stop at draft.** Run the suite, `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/lint-followthrough-varq-ban.sh`,
`python3 scripts/lint-shell-trace-credential-refusal.py` (each with its documented invocation) and the manifest check; push to the draft PR.

**HOLD.** Until step 6 is recorded green on #12931: no merge, no ready, no auto-merge, no enqueue, no legacy-account act, no Terraform state write.

**Phase 5 — agent post-merge step (only once the script is on main).**

1. `git ls-tree origin/main scripts/followthroughs/legacy-cf-final-charge-13198.sh` prints mode 100755.
2. Read #13198's current body to a scratch file; append a blank line, then the block below at column 0 (the outer fence and the indent are display
   only: the yaml block stays fenced, the directive stays unfenced); `gh issue edit 13198 --body-file`. Read it back: the rest of the body is unchanged.
   The `## Verification` block is for `cron-follow-through-monitor`, which watches the same label and would otherwise apply a 5-business-day limit from
   2026-11-30 and mention the owner about 2026-12-08 (CTO ruling B).

   ````
   This issue stays open until the legacy account's invoice read is recorded here; closing it earlier can lose the reminder.

   ## Verification

   ```yaml
   type: manual
   sla_business_days: 20
   ```

   <!-- soleur:followthrough script=scripts/followthroughs/legacy-cf-final-charge-13198.sh earliest=2026-12-22T00:00:00Z -->
   ````
3. `gh issue edit 13198 --add-label follow-through`.
4. `gh workflow run scheduled-followthrough-sweeper.yml -f dry_run=true` (read-only, posts nothing), arm a watch on the run, and confirm #13198's line says its `earliest` is not
   yet reached. First real comment: the first sweep that starts on or after 2026-12-22T00:00Z.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "A notify-only follow-through script under scripts/followthroughs/ (name ending -13198.sh, with a .test.sh beside it, registered wherever sibling .test.sh files are registered)" [brief] | Phase 1 | mapped |
| 2 | "exit 5 (ACTION REQUIRED), earliest=2026-12-22, directive lives on #13198's own issue body" [brief] | Phase 1, Phase 5 | mapped |
| 3 | "The issue body edit (directive at column 0, unfenced) and the follow-through label happen only AFTER the script is on main; plan them as an agent post-merge step" [brief] | Phase 5 | mapped |
| 4 | "Check what the sweeper does to a labelled issue on each exit code and how often an exit-5 comment repeats" [brief] | Research Insights, sweeper table | mapped |
| 5 | "The owed learning under knowledge-base/project/learnings/" [brief] | Phase 2 | mapped |
| 6 | "Search existing learnings first; extend rather than duplicate" [brief] | Phase 2 pointer, Research Insights | mapped |
| 7 | "Correct that sentence only; no status, title or R2 decision change" [brief] | Phase 3 | mapped |
| 8 | "NO MERGE of this PR: keep it a draft" [brief] | HOLD | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Probe, suite, `scripts/test-all.sh`, both TSVs | asks 1-2 | asked |
| New learning and pointer in the 2026-11-29 learning | asks 5-6 | asked |
| ADR-329 sentence | ask 7 | asked |
| Phase 5 | asks 2-4 | asked |
| HOLD | ask 8 | asked |
| One workflow-fix issue for (a) | — | inferred — justification: `wg-when-a-workflow-gap-causes-a-mistake-fix` requires a fix or an issue, and the CTO ruled the learning alone does not meet it |

### Split Assessment

- Subsystems touched: 2 — scripts, knowledge-base
- Planned files: 8 | Estimated changed lines: about 250
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

Pre-merge:

- [x] `bash scripts/followthroughs/legacy-cf-final-charge-13198.sh; echo $?` ends in `5`, and the same under `env -i PATH="$PATH" bash …`.
- [x] `bash -x scripts/followthroughs/legacy-cf-final-charge-13198.sh; echo $?` ends in `78`.
- [x] `bash scripts/followthroughs/legacy-cf-final-charge-13198.test.sh` exits 0, and the four mutants below each turn it red.
- [ ] The suite label `scripts/legacy-cf-final-charge-13198` is found once in each of `scripts/test-all.sh`, `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`; `bash scripts/lint-orphan-test-suites.sh` exits 0.
- [x] `grep -c 'Pro plan cost \$0' knowledge-base/engineering/architecture/decisions/ADR-329-*.md` prints `0`; `git diff origin/main -- 'knowledge-base/engineering/architecture/decisions/ADR-329*'` removes exactly one line (the one starting `Neutral to slightly lower.`) and leaves the `caps; only Super Bot Fight Mode` line as context.
- [x] The new learning states the cause of (a) with the stale copy's commit time and the fix's merge time, says the cause of (b) is not established, and names the three omitted workflows of (c); the 2026-11-29 file gains one line and the blank line before it.
- [x] `git diff --name-only origin/main...HEAD` is a subset of: the files listed above, this plan, the branch spec directory, the compound learning of this run (`test-failures/2026-11-30-a-closed-set-with-an-exclusion-is-open-pin-the-constant.md`), and generated `knowledge-base/INDEX.md`.
- [x] The PR body says `Ref #13198`, has no closing keyword, and the PR is a draft without auto-merge.

Post-merge (agent):

- [ ] Phase 5 done; #13198 is open, labelled, and the dry-run log reports its `earliest` as not yet reached.

## Test Scenarios

Cases: exit 5; output contains `ACTION REQUIRED`, `2026-12-21`, `Cloudflare Load Balancing (legacy account)`, `expenses.md`, `retired`, `#13198`, `follow-through`, and the stay-`active`-until wording;
same result under `env -i`; exit 78 under `-x` with the message not printed; line 1 and everything from `set -uo pipefail` on equal a pinned text byte for byte (so no `curl`, `gh`, `doppler` or `secrets` read); the file runs when executed directly. An instrument self-test (one known-negative)
and an assertion-count floor, as in the sibling suite, but short.

Mutants on a scratch copy, each red: `exit 5` to `exit 0`; `exit 5` to `exit 1`; the xtrace refusal removed; the row name dropped from the message.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled the probe shape, the learning's form and the ADR wording on 2026-11-30 (rows in `decision-challenges.md`). Finance and operations: no ledger row changes here. Product: no UI surface.

## Architecture Decision (ADR/C4)

Skipped: a one-sentence factual correction of ADR-329; no decision is made, changed or reversed, and no actor, system or relationship changes.

## Sharp Edges

- Closing #13198 early silently loses the reminder (14-day lookback). Use `Ref` only.
- The probe keeps saying ACTION REQUIRED after the row is `retired`, until the label is removed. Accepted by the CTO ruling.
- PR 13169 also edits the suite TSVs and `scripts/test-all.sh`: on conflict take main's version and rerun the generator.
