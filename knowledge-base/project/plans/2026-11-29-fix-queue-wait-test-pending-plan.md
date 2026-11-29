---
title: "fix(ship): the poll's queue wait counts a draft run's red test row as pending"
type: fix
date: 2026-11-29
slug: fix-queue-wait-test-pending
branch: feat-one-shot-13165-queue-wait-test-pending
issue: 13165
closes: 13165
lane: cross-domain
priority: p3-low
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
---

# fix(ship): the poll's queue wait counts a draft run's red `test` row as pending

Detail level: MINIMAL. Spec lacks valid `lane:`, defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-11-29. **Agents:** CTO (ruling), kieran-rails-reviewer, code-simplicity-reviewer. Fan-out kept small by size; the per-section research, skill and all-agent sweeps of deepen-plan, and the full sharp-edges read, were not run.

1. The `no-run` hold is bounded (CTO), reproduced in a scratch prototype on both fences.
2. Byte budget: 16 usable bytes in ship/SKILL.md; four measured comment trims make the edit fit.
3. Review: no blocking defect; three statements corrected, the parity tokens cut (both fences are executed by every row).

## Overview

With draft-light CI, a readied PR's head keeps the draft run's completed red `test` row until the ready run's `test`
aggregate exists (38 to 51 minutes). The queue-wait block of the poll fence counts a required check as pending only when
its row is pending or no row of that name exists. The red row is neither, so once the other required checks finish the
wait expires after 6 idle ticks, the fallback sync pushes, and the push cancels the battery that was deciding `test`
(PR #13164: run 46282079452 cancelled, then a second battery lost). The failure scan in the same tick already has the
resolver's answer in `vstate`; the queue-wait block must use it.

## Research Insights

**Premise validation (2026-11-29).** #13165 is OPEN, no closing PR. Collision pre-check: only PR #13167, this branch's
own draft. Anchors exist on this head in both fences. Nothing stale.

**Property List.** (P1) While the resolver says `pending-full`, a red `test` row never lets the wait expire. (P2) While
it says `no-run`, the row counts as pending too, but only for a bounded number of ticks. (P3) Any other answer, an absent
resolver, and an unread check list behave exactly as today. (P4) Both fences behave the same. (P5) `ship/SKILL.md` stays
inside its byte ceiling with the required margin.

**Cut List.** A new resolver call in the queue block (the scan already calls it every tick with a red `test`, BEHIND ticks
included, so `vstate` is fresh and no GitHub read is added). A new constant for the bound (reuse `QUEUE_GRACE_TICKS`). A
new helper script (two lines per fence do not earn one). Extra mirror-parity tokens: `run_scenario_both` executes both fences.
A shorter `pend=1` after the loop (code-simplicity reviewer): it skips the required-set filter and the second read's row.

**Facts read from the code.**

- `vstate` is reset only inside `if (( ${#failed_names[@]} > 0 ))`. A tick whose failure read fails keeps the previous
  tick's answer (or leaves it unset, which dies under a nounset host shell), so the reset has to move above the scan.
- `verdict` speaks only for `test` and returns six states plus `error`. `stalled` and `awaiting-approval` already exit the
  poll; `full-decided`, `n/a`, `error` and an unusable root (`VERDICT_OK=0`) leave the row a real required failure, which
  exits before the queue block. So the queue block only ever sees a red required `test` with `pending-full`, `no-run`, or
  an empty `vstate` (failed read, or a row that turned red between the scan's read and the wait's).
- Bound: `MAX_POLL_MIN=90` is shorter than the resolver's 120-minute `stalled` clock, so inside one poll `stalled` may
  never be reached. A cancelled, skipped or `startup_failure` newest run stays `no-run` and starts no run by itself: today's 6-tick expiry
  plus sync push starts a fresh run. An unbounded `no-run` hold would turn that self-heal into a 90-minute wait.
- Byte budget: `ship/SKILL.md` is 273889 bytes against a 273955 ceiling anchored at the merge base
  (`plugins/soleur/test/skill-body-budget.json`, ratchets down only), and `ready-run-wait.md` requires at least 50 bytes
  of room, so the file may grow by 16 bytes at most. Trims are part of the change. `merge-pr` has no row.
- The fixture suite is green on this head: 2261 verdicts, 3m34s; `MIN_VERDICTS=2261`, ratchets up only.

**Prototype (scratch copy, not in this branch).** The edit below plus the rows below: all V and Q rows pass on both
fences; without the fence edit the new rows fail (issue reproduced at tick 6). Guard
Contract mutations 1 to 6 were run and went red (7 and 8 were not run). The full suite passed on the prototype (2343
verdicts, which include one extra errexit row since dropped). Measured sizes: ship 273893 bytes, merge-pr +297.
**Shipped (after review):** rows V14, V15, V16 and a V row-set pin were added, the `@(...)` pattern became the scan's `||` spelling
(bash 3.2 cannot parse it), the expiry line prints the `no-run` tick count; ship 273878 bytes, 2404 verdicts.

**Learnings applied.**
`knowledge-base/project/learnings/workflow-patterns/2026-11-29-an-outage-is-not-a-hold-re-read-the-deploy-pin-before-arming-a-merge.md`
(deploy pin); `plugins/soleur/skills/ship/references/queue-mode.md` "Known gap (2026-11-07, #12332)" names this defect's
family as not fixed.

**Not run, by size (p3, about 15 lines):** the research fan-out, community and functional-overlap agents, external
research. The technical fork went to the CTO (see `decision-challenges.md`).

## User-Brand Impact

- **If this lands broken, the user experiences:** a Soleur session whose merge poll either waits too long for a run that
  will not come (a permanent `no-run` is bounded at 11 ticks) or restarts CI on a readied PR (today's behaviour).
- **If this leaks, the user's data is exposed via:** nothing; the change reads one CI state already read in the same tick.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** `none`: an agent-side polling delay, no data, money or production surface.
- threshold: none, reason: the fence only decides when to wait or sync a PR branch; no user-facing surface is touched.

## Observability

```yaml
liveness_signal:
  what: "the poll's own stdout lines [ship.phase7.queue_wait] and [ship.phase7.queue_wait_expired], streamed by the Monitor tool"
  cadence: "once per poll each; a heartbeat line at least every third tick"
  alert_target: "the session that armed the Monitor"
  configured_in: "plugins/soleur/skills/ship/SKILL.md Phase 7 fence"
error_reporting:
  destination: "stdout of the pasted fence (no server-side code in this change)"
  fail_loud: "[ship.phase7.ready_unarmed], [ship.phase7.required_failed] and the timeout line, all unchanged"
failure_modes:
  - mode: "a no-run that never becomes a run"
    detection: "[ship.phase7.queue_wait_expired] at the 11th consecutive wait tick, then today's sync"
    alert_route: "the session's Monitor stream"
  - mode: "the resolver is absent or answers error"
    detection: "[ship.phase7.required_failed] check='test', as today"
    alert_route: "the session's Monitor stream"
logs:
  where: "session transcript (Monitor output)"
  retention: "the transcript's own"
discoverability_test:
  command: "grep -c 13165 plugins/soleur/skills/ship/SKILL.md plugins/soleur/skills/merge-pr/SKILL.md"
  expected_output: "plugins/soleur/skills/ship/SKILL.md:1 and plugins/soleur/skills/merge-pr/SKILL.md:1"
```

## Implementation

### Phase 1: failing rows first (`plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`)

1. `QGH` `pr checks` modes: `draft_red` = `[{"name":"test","bucket":"fail"},{"name":"e2e","bucket":"pass"}]` and
   `draft_red_scan_err` = the same rows, except that from tick 4 the failure-scan read (the call whose `--jq` holds
   `bucket == "fail"`) errors. Add both names to the mode list in the comment above `QGH`.
2. `VSTUB`: support `$MOCK_STATE/vseq` as `RVSTUB` does (comma list, last entry repeats, indexed by the `vcalls` count).
3. Rows, each through `run_scenario_both`, placed after V8 and before the V9 block (V9-V11 need `Q_TAIL`), all with
   `MOCK_RULES=queue2 MOCK_ARMED=true`:
   - `V12-pending-full-holds-the-queue-wait`: `draft_red`, verdict `pending-full`, `MOCK_MERGED_AT=14`, `X_V_CALLS=13`;
     expect exactly one `queue_wait`, `MERGED CLEAN`, and no `queue_wait_expired`, `BEHIND detected`, `auto-sync` or
     `required_failed`. This is the issue's row.
   - `V12b-a-permanent-no-run-expires-at-tick-11`: `draft_red`, verdict `no-run`, `SCENARIO_SET_E=1`; expect the expiry
     line and the sync on tick 11, none on ticks 1 to 10.
   - `V12c-the-no-run-allowance-is-per-poll`: `vseq` `no-run,no-run,no-run,pending-full,no-run`; expiry on tick 12 (an
     allowance refilled by the `pending-full` tick would expire on 15).
   - `V13-a-stale-verdict-never-holds`: `draft_red_scan_err`, `pending-full`; expiry and sync on tick 9 (ticks 1 to 3 held,
     4 to 9 idle).
4. Raise `MIN_VERDICTS` to the count the green suite prints (after Phase 2). Extend the row-family comment.
5. Run the suite: the new rows fail, everything else passes.

### Phase 2: the fences (identical edit in `ship/SKILL.md` Phase 7 and `merge-pr/SKILL.md` section 5.2)

1. Move `vstate=""` from inside `if (( ${#failed_names[@]} > 0 ))` to just before `if (( ${#REQUIRED_CHECKS[@]} > 0 ))`
   at the top of the scan, so it clears on every tick.
2. Add `nrun=0` next to `qidle=0` on the `QUEUE_GRACE_TICKS=5` line.
3. After `pend=0; anypend=0; seen=$'\n'`:

   ```bash
       # #13165: the scan's draft-run red `test` is pending; a no-run for at most QUEUE_GRACE_TICKS ticks per poll.
       [[ "$vstate" == no-run ]] && (( ++nrun > QUEUE_GRACE_TICKS )) && vstate=""
   ```

4. First line after the `n=…; seen+=…` line of the `chk_rows` loop:

   ```bash
           [[ "$row" == $'fail\ttest' && ( "$vstate" == pending-full || "$vstate" == no-run ) ]] && row=$'pending\ttest'
   ```

   The required-set filter below it still decides whether `test` itself counts. The rewritten row also raises `anypend`, so
   an ABSENT required check counts as pending too while the verdict holds. Accepted: `anypend` means "something is still
   running", which is what `pending-full` says (the ready run's own shard rows already raise it), and `no-run` is bounded.

### Phase 3: byte budget and prose

1. `ship/SKILL.md` only, four comment trims in the same fence (meaning kept; the detail lives in `queue-mode.md`): the
   queue-mode comment's "a push restarts CI and dequeues a queued PR" (kept in the `queue_wait` echo), its
   "positive count" parenthetical about a not-yet-created check (restated in the same block), its
   "zero, no checks" sentence shortened with the trailing "Any tick that is not a wait tick…" dropped (restated on the
   `(( qwait == 1 )) || qidle=0` line), and the "Expiry needs no queue read" comment reduced to one line. Target: at most
   273905 bytes after Phases 2 and 3 (`wc -c`), preferably at or under 273895.
2. `plugins/soleur/skills/ship/references/queue-mode.md`: one sentence in the "bounded two ways" passage (a red `test` row
   that the verdict reads as the draft run's counts as pending: `pending-full` while it lasts, `no-run` for at most 5 ticks
   per poll), and rewrite the "Known gap (2026-11-07, #12332)" paragraph to say what #13165 closed. Re-read the paragraph
   before rewriting: keep any part of the gap this change does not close.

### Phase 4: verify

1. `bash plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` (about 3.5 minutes).
2. `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` and `wc -c`.
3. `bash .claude/hooks/grep-q-pipe-guard.test.sh` and `bash plugins/soleur/test/ci-head-verdict.test.sh` (both read these
   files), then the repo-wide guards listed in `ready-run-wait.md` ("Before `gh pr ready`") on the head to be readied.

### Phase 5: right before arming auto-merge, re-read the deploy pins

Not at plan time and not from session notes; in the same step that arms. This diff touches `plugins/soleur/skills/**`,
which is inside `RELEASE_PATH_FILTER` (`.github/workflows/web-platform-release.yml`), so the merge starts a web-platform
release and deploy. Procedure: the four facts in
`knowledge-base/project/learnings/workflow-patterns/2026-11-29-an-outage-is-not-a-hold-re-read-the-deploy-pin-before-arming-a-merge.md`
("Solution"):

1. State of any issue that names a pin or hold (`gh issue view <N> --json state,closedAt`); none named in this brief.
2. `gh run list --workflow web-platform-release.yml --event push --limit 5 --json databaseId,attempt,status,conclusion,headSha,createdAt`,
   then the same with `--event workflow_run`, with attempt numbers.
3. `curl -fsS https://app.soleur.ai/health` and its `build_sha`.
4. `git diff --name-only origin/main...HEAD -- apps/web-platform/ plugins/soleur/ ':(exclude)plugins/soleur/docs/' ':(exclude)plugins/soleur/test/'`
   (non-empty means it deploys).

Write the four values and the UTC time into the PR before `gh pr merge --auto`. A named mechanism that refuses (a hold) or
a red release train stops the arm; otherwise treat the merge as a deploy and verify it after merge (`soleur:postmerge`).

## Files to Edit

- `plugins/soleur/skills/ship/SKILL.md`
- `plugins/soleur/skills/merge-pr/SKILL.md`
- `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`
- `plugins/soleur/skills/ship/references/queue-mode.md`
- added at review: `ship/references/merge-queue-dequeue.md`, `ship/references/ready-run-wait.md`, `drain-prs/SKILL.md`,
  `drain-prs/scripts/triage-prs.sh` (the matching sentences) and the ADR-270 addendum

## Files to Create

None.

## Open Code-Review Overlap

None (open `code-review` issues searched for the four paths).

## Guard Contract

### Guard 1 — the queue-wait verdict rows (V12, V12b, V12c, V13; V14 to V16 added at review)

**Property.** The queue wait holds on a red required `test` row exactly while the current tick's resolver answer is
`pending-full`, or `no-run` within a per-poll allowance of `QUEUE_GRACE_TICKS` ticks.

**Assembly.** Every fence that carries the `phase-7-poll-block` markers: the ship block and the merge-pr mirror, both
extracted and executed by `run_scenario_both`. Inside each, the single chokepoint is the `row` value the `chk_rows` loop
tests for `pending`; `vstate` is written by the scan, reset at the top of each tick and cleared by the spent `no-run`
allowance (nothing later in the tick reads it); `nrun` has one writer.

**Mutation matrix.** Rows 1 to 6 were run against the prototype on the ship fence and went red.

| # | Mutation | Red row |
|---|---|---|
| 1 | drop `pending-full` from the alternation | V12, V13 |
| 2 | drop `no-run` from the alternation | V12b, V12c |
| 3 | remove the `no-run` bound (`> 999`) | V12b, V12c |
| 4 | `nrun++` instead of `++nrun` (one tick too many) | V12b, V12c |
| 5 | leave the `vstate` reset where it is (stale answer on a failed read) | V13 |
| 6 | reset `nrun` on a `pending-full` tick | V12c |
| 7 | edit only one fence | the unedited fence's `:ship` or `:merge-pr` label |
| 8 | harness: the `V12*` calls stop running | `MIN_VERDICTS` floor, `[V-rows]` pin |
| 9 | hold on the verdict alone, without reading the row | V14 |
| 10 | reset `nrun` on a tick that is not a wait tick | V15 |
| 11 | count `nrun` on a tick that is not a wait tick | V15 |
| 12 | hold on any non-empty verdict | V16 |
| 13 | drop the printed `no-run` tick count | V15, V16 |

**Harness rows.** Row 8 is the suite-side mutation. Must-pass inputs that are not the canonical: Q6f (advisory pending,
still expires on tick 6), Q12 and V1/V2 (existing rows) stay green, so a guard that always holds or never holds fails.

**Anchor.** `MIN_VERDICTS` is a floor only, and lives in the same diff; the row identities are pinned by this plan and by
the issue's own expected result (no `queue_wait_expired` after 6 ticks), both outside the suite. The resolver's own truth is tested by its own suite, not here.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected: an engineering tooling change. CTO ruled the one technical fork.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "the ship Phase 7 poll's queue wait must treat test as pending when ci-head-verdict.sh says pending-full or no-run" | Phase 2 | mapped |
| 2 | "fix both mirrored fences (ship Phase 7, merge-pr section 5.2)" | Phase 2, both SKILL.md entries | mapped |
| 3 | "add the fixture row to plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh" | Phase 1, V12 | mapped |
| 4 | "re-read deploy pins right before arming auto-merge" | Phase 5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 2 edits in both fences | asks 1–2 | asked |
| Fixture rows V12, V12b, V12c, V13 (V14 to V16 from review) | "add the fixture row"; "the wait must still be bounded (a no-run that never becomes a run)" | asked |
| `no-run` bound (`nrun`) | "the wait must still be bounded (a no-run that never becomes a run)" | asked |
| `vstate` reset moved to the top of the tick | — | inferred — justification: without it a failed check read reuses an old answer, breaking "resolver-absent or unknown/error answer must keep today's behaviour" |
| Four comment trims in ship/SKILL.md | — | inferred — justification: the merge-base byte ceiling leaves 16 usable bytes |
| queue-mode.md sentence | "prose that describes the queue wait and needs one matching sentence" | asked |
| Phase 5 | ask 4 | asked |

### Split Assessment

- Subsystems touched: 1 — plugins/soleur
- Planned files: 4 | Estimated changed lines: 70
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] V12 passes on both fences: red `test` row, verdict `pending-full`, all else green, 13 ticks, no `queue_wait_expired`.
- [x] V12b passes on both fences: a permanent `no-run` expires at tick 11 and syncs.
- [x] V12c and V13 pass on both fences; V1 to V11 and every Q, R, F and H row still pass; the suite exits 0 with
  `MIN_VERDICTS` raised to its printed total.
- [ ] Phase 1's rows were red before Phase 2 (record the failing output in the PR).
- [ ] `wc -c < plugins/soleur/skills/ship/SKILL.md` is at most 273905 and `lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` exits 0 on the readied head.
- [x] `queue-mode.md` states the new rule and no longer lists the closed shape as an open gap.
- [ ] The PR carries the four deploy-pin facts with a UTC time, read in the step that armed auto-merge.
- [ ] PR body says `Closes #13165`.

## Test Scenarios

Covered by the V rows above (V12 to V16); existing rows V5 and V6 pin that `full-decided`, `n/a` and an unanswered resolver keep
`required_failed`, V11 the unset root, V3 and V4 the `ready_unarmed` exits.

## Context

- Sharp edge: a `## User-Brand Impact` section that is empty or lacks a threshold fails `deepen-plan` Phase 4.6; filled above.
- Sharp edge: merge `origin/main` before readying; another PR may spend ship/SKILL.md's remaining bytes. Re-measure, and
  trim further comments in the same fence if the margin shrank. Never raise the ceiling in this PR.
- Sharp edge: pasted fences are never re-read from disk. This PR's own poll uses the delivered text, so it can still show
  the old behaviour; do not read that as a failed fix.
