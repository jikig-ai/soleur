---
title: "fix(ship): the merge poll reports a false failure and starts a sync after a manual full CI run on the same commit"
type: fix
date: 2026-12-30
slug: fix-merge-poll-draft-red-verdict
branch: feat-one-shot-14680-poll-draft-red-verdict
issue: 14680
closes: 14680
priority: p2-medium
domain: engineering
lane: single-domain
brand_survival_threshold: none
---

# fix(ship): the merge poll misreads a draft run's red `test` row

## Enhancement Summary

**Deepened on:** 2026-12-30. **Seats:** CTO (rulings), simplicity reviewer, flow analyzer. Two scratch prototypes of the fence were traced by the flow analyzer; the resolver was reviewed on paper only.

- **Resolver rule restated on the ready run's newest own `test` row.** The first wording would have stopped a healthy pull request whose re-run turned `test` green while another job kept the run red.
- **A stalled ready run stops the queue wait too** (`ready_unarmed`), instead of counting as idle and syncing over a slow run.
- **One verdict call per tick.** The first prototype asked twice once the `no-run` allowance was spent.
- **Rows:** dropped V17e, V19 and V22 (V18e, V24 and V21 cover them); added V18e, V26 and V27. V25 is a guard and is green from the start.

## Overview

The Phase 7 merge poll stops, or pushes a sync, on a healthy pull request in two situations:

1. Someone ran the full CI by hand on the head, so a green `test` exists beside the draft run's red one while the ready run is still going.
2. One read of the head verdict failed, and the red row on the screen was the draft run's.

The fix gives the poll the one fact it lacks (is the ready run still in flight?), makes a green verdict outrank a red draft row, and makes a failed verdict read mean "not known yet" for a bounded number of ticks. A red `test` from the ready run still stops the poll on the first tick that reads that run as completed.

Spec lacks valid `lane:` (there is no spec.md); set to `single-domain`, because every file is plugin workflow code.

## Research Insights

**Where it breaks (verified in this worktree)**

- `plugins/soleur/scripts/ci-head-verdict.sh` > `cmd_verdict`: when the newest `test` row is green it emits `full-decided … reason=green-test` before `read_newest_run`, so the answer cannot say that a ready run is in flight.
- `plugins/soleur/skills/ship/SKILL.md`, Phase 7 fence, block that starts at `vstate=""`: a red `test` row is skipped only for `pending-full` and `no-run`. The queue wait (comment `# #13165:`) turns the red row into `pending` for the same two states. `merge-pr/SKILL.md` §5.2 carries the same lines.
- The scan asks the resolver only when a red `test` row exists. With only the manual green row at the head, nobody asks, `test` is in `seen`, and the tick counts as idle.
- `gh pr checks` shows one row per name, workflow and event, so the manual green row and the draft red row both appear, and the ready run's own `test` replaces the draft row once it exists. A cancelled draft row also reads `fail` (learning 2026-11-01).

**Readers of the verdict marker (all grepped)**: `admin-merge-ready.sh`, `monitor-pr-checks.sh`, `triage-prs.sh`, `jump-drain-keeper.sh`, `jump-flip-preflight.sh` (matches `reason=green-test` at the end of the line), the two poll fences. None may change behaviour here.

**Budgets**

- `ship/SKILL.md` is 273,837 bytes under a hard ceiling of 273,955 (`plugins/soleur/test/skill-body-budget.json`, enforced against the merge base): 118 bytes free. The merge-queue learning of 2026-11-17 asks for at least 50 free at ready time.
- A scratch prototype of the fence edit costs +518 bytes in ship and +473 in merge-pr, and parses in both. With about 110 bytes of prose and a 50-byte reserve, ship needs about 560 bytes of trims. The two comment blocks named in Phase 3 hold 757. `merge-pr/SKILL.md` has no ceiling row.
- PR #14957 removes a few bytes from the same ship fence (heartbeat line) and rewrites the Q13 rows. Different hunks; `MIN_VERDICTS` and `WANTQ` are the likely conflicts.

**Suite cost (scripts/suite-durations.tsv)**: `ci-head-verdict.test.sh` 371 s, `ship-phase-7-poll-fixtures.test.sh` 174 s. Neither was run while planning. The machine load was above 30, so the byte count and the helper's answers were checked on scratch copies only. The flow analyzer ran the V rows against the first prototype, not against the final one.

**Learnings applied**

- `2026-11-29-a-wait-loop-must-read-the-verdict-the-failure-scan-already-has.md`: one row, two consumers; fix both, and look for a third (see the required-set row in Decisions).
- `2026-11-17-merge-queue-ate-byte-headroom…`: leave 50 bytes.
- `2026-11-01-gh-pr-checks-cancelled-superseded-runs-read-as-fail.md`.

**Premise Validation.** #14680 is open and no merged PR closes it. Both faults follow from the code on this branch. The only open PR naming the issue is #14989, this branch's own draft. One premise needed a correction: many rows outside the V set use the default stub that answers `state=error`, so the new error rule would change them too (Q10, scenario 2, the S rows). Phase 1 handles that.

**Property List**

- P1. A red `test` row that a newer green `test` supersedes neither stops the poll nor counts as a failure.
- P2. While a `pull_request` run created after the ready event is not completed and has no green `test` row of its own, the poll neither expires the queue wait nor syncs.
- P3. A failed verdict read never stops the poll by itself; five in a row are tolerated and the sixth takes the row at face value.
- P4. A red `test` decided by the completed ready run stops the poll on the first tick that reads it, even when a manual run is green.
- P5. No other reader of the resolver sees a different answer.

**Cut List**

- A new `ready-run` subcommand: buys P2, but `verdict` already reads the runs and classifies them.
- A new marker field for every reader: buys P2 at the cost of P5 and one more API read everywhere.
- A new log line for each failed read: the exit line carries the verdict instead.

## Research Reconciliation

| Claim | Reality | Plan response |
|---|---|---|
| Fixture V6 contradicts the second comment | True, and the default stub (`state=error`) feeds the same rule to every other red-`test` row | Rewrite V6; change the default stub to `state=n/a reason=no-draft-light` (the answer of a repo without the mechanism), under which a red `test` stays an immediate stop |
| V5, V14 and V16 encode today's behaviour | They use `reason=stub` and a failed wait read, which the change leaves alone | Keep all three unchanged |
| "A red ready run must still exit" | Today the stop comes when the ready run is completed; while it is open the verdict is `pending-full` | Keep exactly that |

## Decisions

Ruled by CTO agent, 2026-12-30 (full rows in `knowledge-base/project/specs/feat-one-shot-14680-poll-draft-red-verdict/decision-challenges.md`):

1. **How the poll learns it: an opt-in flag, `verdict <pr> --ready-run`.** One bundle of reads per tick, and no other reader changes. Rejected: a marker field for all readers, a separate subcommand, a new default order. Amendment: under the flag, a completed `failure` or `timed_out` ready run whose newest own `test` row is red also beats the green shortcut. Without it, an overlapping manual run that turns green later would hide a real red for good.
2. **Limit: reuse `QUEUE_GRACE_TICKS` (5).** Only the scan's failed reads count. In the idle count, a tick whose red row could not be read is neutral: it neither adds nor resets. Otherwise five settled ticks plus one failed read would push a sync on unknown state.
3. **Idle count without a red row:** ask once in that tick, only when `test` is a required check, nothing required is pending and the scan did not ask (review ruling: the `test` row itself is not looked at). A failed read there is an idle tick, as today, and does not feed the limit in 2. If the answer is `stalled` or `awaiting-approval`, the poll stops with the same `ready_unarmed` line as the scan: a sync would cancel a run that may only be slow, and waiting silently would hide a state that needs a person.
4. **The required-set dwell** (`rs_vo=` in the same loop) has the same blind spot: with a green manual run it can spend its three reads while the ready run is still going. The CTO would fix it here. The operator scoped this PR to the issue body and its second comment, which do not name it, so the default is to leave it out. It is recorded as a scope row for the operator, with a follow-up issue owed at ship time.
5. **Which own row counts:** the ready run's newest own `test` row, red only on `failure` or `timed_out`. Accepted gap: with attempt 1 red, attempt 2 `cancelled` and a manual run green, the poll keeps the green; GitHub's ruleset still decides.

One deviation from the CTO's note: the default stub answers `n/a`, not `full-decided`. `full-decided` would start the required-set dwell in every default-root row that sits on `OPEN BLOCKED`.

## User-Brand Impact

- **If this lands broken, the user experiences:** a merge poll that stops on a healthy pull request, or pushes a sync that restarts CI and replaces the reviewed commit; in the other direction, a real red `test` reported up to five minutes late.
- **If this leaks, the user's data is exposed via:** no exposure path. The change reads CI state that the poll already reads and writes nothing.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the poll cannot merge anything by itself; GitHub's ruleset decides, so a wrong reading costs time and never lets a red commit in.
- `threshold: none, reason: the touched paths are the merge-watch loop and a read-only CI resolver, neither of which handles user data or decides a merge.`

## Implementation Phases

### Phase 0: preconditions

- `git fetch origin main`, merge if #14957 has landed, and re-measure `wc -c` on `ship/SKILL.md` against its ceiling.

### Phase 1: failing tests first

In `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`:

1. Default stub (the `printf` that writes `$PLUGIN_COPY/scripts/ci-head-verdict.sh`): answer `state=n/a … reason=no-draft-light`, exit 0. Rewrite the comment above it. No expectation outside the V rows may change.
2. `VSTUB`: accept `<state>:<reason>` in `vstate` and `vseq` (no colon keeps `reason=stub`), and one special token `mute` that prints nothing. The `error` path stays as it is. For the token `inflight` it answers by argument: `pending-full run-in-progress` with `--ready-run`, `full-decided green-test` without it. That makes a fence that forgets the flag fail the row.
3. Check modes in `QGH`: `manual_green` = `test` fail, `test` pass, `e2e` pass, `test-shard` pending; `manual_green_only` = the same without the red row.
4. New rows, each through `v_both` (so both fences):

| Row | Set-up | Must |
|---|---|---|
| V17 | `queue2`, armed, BEHIND, `manual_green`, `inflight`, merges at tick 14 | reach MERGED; no `required_failed`, no `queue_wait_expired`, no sync |
| V18, V18e (errexit host) | same with `manual_green_only` | the same (the wait's own ask) |
| V20 | `draft_red`, `vseq` = five errors, then `pending-full`, then five errors, then `pending-full`; merges at tick 14 | reach MERGED; no exit, no expiry (the count is consecutive) |
| V24 | `manual_green`, `vseq` = five `full-decided:green-test`, one error, then `full-decided:green-test` | never `required_failed`; expiry on tick 7, not 6 (a failed read is neutral), and the sync, as for any settled PR |
| V25 (guard) | `queue_e2e` (`test` not required), `manual_green_only`, `inflight` | expiry on tick 6 and zero `verdict` calls |
| V26 (three rows) | `manual_green_only`; error, a settled green or `no-run` for good | expiry on tick 6 (only `pending-full` holds) |
| V27 | `manual_green_only`, `vseq` = two `pending-full`, then `stalled` | `ready_unarmed` with `stalled` on tick 3, three `verdict` calls; no expiry, no sync, no `required_failed` |
| V13, V13b | `draft_red_scan_err`: the scan's read fails from tick 4; the own ask answers a settled green, or `pending-full` | expiry on tick 9; or MERGED without a sync |
| V18c, V18s, V18a | `test` cancelled, skipped or absent, `inflight` | MERGED, no expiry, no sync |
| V28 | `manual_green`, `no-run` for good | expiry on tick 11 with 11 `verdict` calls |
| V29 | `test` pass, `e2e` pending | no `verdict` call |
| V30 (BEHIND, DIRTY) | no queue rule, `draft_red`, error for good | no sync and no regeneration; `required_failed` with `verdict=unread` on tick 6 |
| V31 | logging `timeout` first in PATH | the ask runs under `timeout -k 5 60` |
| V20b | `draft_red`, `mute` for three calls, then `pending-full` | an empty answer behaves as an error |
| V21 | `manual_green`, `vseq` = error, then `full-decided:run-failure` | `required_failed` on tick 2 with `verdict=full-decided` (the ready run's red outranks the manual green, also after a failed read) |
| V23 | `queue_e2e` (`test` not required), `required_fail` mode, error for good | neutral on ticks 1 to 5, idle from tick 6, expiry on tick 11 |

5. V6 becomes `V6-an-unanswered-resolver-holds-five-ticks-then-required_failed`: ticks 1 to 5 do not exit, tick 6 prints `required_failed` with `verdict=unread`. Keep the row; change its name in `WANTV`.
6. Add the new rows to `WANTV`, raise `MIN_VERDICTS` to the measured count, and add the new tokens (`verdict "$PR" --ready-run`, `++vunk > QUEUE_GRACE_TICKS`, the scan's skip pattern) to the mirror token list. The existing token `"$vstate" == pending-full || "$vstate" == no-run` stays true: the queue wait keeps that line.

In `plugins/soleur/test/ci-head-verdict.test.sh`, one new row function (next free V number, wired like its neighbours), all with `--ready-run` unless said:

- manual green (run 7) + ready run 8 `in_progress` -> `pending-full run-in-progress 8`; the same data without the flag -> `full-decided green-test 7`, and `ci.yml/runs` is not called.
- the in-flight ready run's own newest `test` row is green -> `full-decided green-test`.
- ready run completed `cancelled`, and no ready run at all -> `full-decided green-test`.
- ready run in flight past the stall limit -> `stalled`.
- the runs read fails -> `state=error api-error`, exit 3.
- ready run 8 completed `failure` with its own red `test` row, and a newer manual green -> `full-decided run-failure 8`.
- ready run completed `failure`, its attempt 1 `test` red and its newer `test` green (another job failed) -> `green-test`; the same with no own `test` row.
- `--ready-run` on `ready-count`, `wait-ready-run` and `required` -> exit 2.

Add at least three mutants (see Guard Contract) and raise `MIN_ASSERTIONS` and `MIN_MUTANTS` to the measured counts.

Run both suites and see the new rows red against the unchanged sources, except V25, which guards a behaviour that is already right.

### Phase 2: the resolver

`plugins/soleur/scripts/ci-head-verdict.sh`:

- Parse `--ready-run` (accepted by `verdict` only) and show it in `usage`.
- In `cmd_verdict`, on a green `test` row with the flag set, call `read_newest_run`, then look up the ready run's **newest own** `test` row in `$WORK/checks.json` (the same name, app and head filters as `read_test_row`, run id from `details_url`, highest numeric check id, never `started_at`; no extra read). The answer is `green-test` as today unless one of these holds, in which case go on to the existing classification and stall clock:
  - the run is not completed and its own row is not a completed `success`;
  - the run completed `failure` or `timed_out` and its own row is `failure` or `timed_out`. Any other conclusion decides nothing about `test`, so the green row stands.
- Do not read the run list a second time.
- Header: step 2 of the order of evaluation, the flag, and the sentence that readers keep their own reading on `state=error` (the poll now holds the row for five ticks first).

### Phase 3: both fences

Same edit in `ship/SKILL.md` and `merge-pr/SKILL.md`. The helper goes beside `st_read` (sketch, checked on a scratch copy for green, red, pending, error, empty and garbage answers, also under `set -euo pipefail`):

```bash
hv() { vstate="$(bash "$SYNC_ROOT/scripts/ci-head-verdict.sh" verdict "$PR" --ready-run 2>/dev/null | sed -nE 's/^SOLEUR_CI_HEAD_VERDICT .* reason=(green-test)$/\1/p;s/^SOLEUR_CI_HEAD_VERDICT state=([^ ]+).*/\1/p')" || :; vstate="${vstate:-error}"; }
```

- The scan's `stalled|awaiting-approval` case moves into a function `ru` that prints the line and returns 0 on either state, 1 otherwise. Both places call `ru && break`. Its text says "any red test row is the draft run's"; each file keeps its own recovery path.
- Failure scan: call `hv` where the read is today. After `ru`, `error` raises `vunk`, any other answer clears it, and above `QUEUE_GRACE_TICKS` the state becomes `unread`. Skip a red `test` for `pending-full`, `no-run`, `green-test` and `error`.
- Queue wait: the line that turns the red row into `pending` stays as it is. A superseded row is settled, so it adds nothing. `elif [[ "$vstate" != error ]]` guards the idle increment (ruling 2).
- Queue wait, no verdict yet this tick: when nothing required is pending, `test` is in `REQUIRED_CHECKS` and `VERDICT_OK` is 1, call `hv` once. After the loop over the required names closes: `ru && break`, then `pending-full` makes the tick pending, then clear `vstate` (ruling 3).
- One ask per tick: the existing line that spends the `no-run` allowance sets `vstate=spent` instead of clearing it, so the wait does not ask again.
- Exit line: append `${vstate:+ verdict=$vstate}` after the check name, so the log shows what the poll read.
- `VERDICT_OK=0` still never asks, so the immediate stop stays for an install without the resolver.

Pay for the bytes in ship by trimming fence comments that repeat the prose below it: the `Auto-sync on BEHIND` and `BEHIND cap exhausted` blocks, which the mirror already dropped. Remove no rule and no `#NNNN` reference that exists nowhere else. End with at least 50 bytes free.

### Phase 4: prose that describes the poll

- `ship/SKILL.md`, "Required-check failure exit": add `green-test` and the five-tick hold to the sentence about a red `test`.
- `ship/references/queue-mode.md`: the clause on the draft run's red row.
- `ship/references/ready-run-wait.md`: the sentence that a failed read never turns a real red `test` into a wait (readers keep today's reading) now has the poll's five-tick exception.
- Fixture header comment: the V row summary.

### Phase 5: verify

- Both suites, each in its own `systemd-run --user --scope -p CPUQuota=200% -p MemoryMax=4G`, when the load allows; `python3 scripts/lint-skill-body-budget.py --base origin/main`; `shellcheck` on the resolver.
- The affected gate and the ratchet lane later, at ship time, with the load below 16. CI's required `test` check on the pushed head is the full battery.

## Files to Edit

- `plugins/soleur/scripts/ci-head-verdict.sh`
- `plugins/soleur/skills/ship/SKILL.md`
- `plugins/soleur/skills/merge-pr/SKILL.md`
- `plugins/soleur/skills/ship/references/queue-mode.md`
- `plugins/soleur/skills/ship/references/ready-run-wait.md`
- `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh`
- `plugins/soleur/test/ci-head-verdict.test.sh`

## Files to Create

None.

## Open Code-Review Overlap

One: #14072 names `ready-run-wait.md` for the ratchet-lane ready flow. Acknowledge: a different section and concern; it stays open.

## Guard Contract

### Guard 1 — the poll's stop and sync decision on a `test` row

**Property.** The poll stops for `test`, or lets the queue wait expire, only when the ready run's own result (or a sixth failed read in a row) says so. Exceptions, each pinned by a row: no usable resolver (V11) or an `n/a` answer (V5) takes the red row as it reads; the wait still expires when `test` is not required (V25), when its own ask fails or answers `no-run` (V26), and when the wait's row read fails (V14).

**Assembly.** In the failure scan and the queue wait, every reading of a `test` row goes through `vstate`, which one helper, `hv`, fills; `ru` holds the one stop on a stalled run. Those are the two consumers in each of the two fences; the token list in the fixture suite keeps the fences equal. Outside this guard: the required-set dwell read (`rs_vo=`), see Decision 4.

**Threat model.** accidental drift. Accepted: someone who edits a fence and its fixture row together.

**Anchor.** `WANTV`, `MIN_VERDICTS`, `MIN_ASSERTIONS` and `MIN_MUTANTS` sit in the suites, so one diff can move both; review of that diff is the outside check.

**Mutation matrix.**

| # | Mutation | Must go red |
|---|---|---|
| 1 | Drop `--ready-run` from the helper | V17 (expires on tick 6), V18 |
| 2 | Remove `green-test` from the scan's skip | V24 (stops on tick 1) |
| 3 | Treat `green-test` as pending in the wait | V24 (never expires) |
| 4 | Remove `error` from the scan's skip, or let it count as idle, or read an empty answer as decided | V6 and V20, or V24, or V20b |
| 5 | Never reset the failure count | V20 |
| 6 | Hold `error` with no limit | V6, V23 |
| 7 | Skip a red `test` for every `full-decided` | V5, V21 |
| 8 | Remove the wait's own ask (second consumer, first left correct); drop its `test`-is-required condition; drop the clear after it; drop its `ru` | V18; V25; V26; V27 |
| 8b | Put the `test`-row condition back on the wait's ask; drop `error` from the sync arm's skip or from the DIRTY guard; let `spent` read as empty; drop the `timeout` prefix; print the verdict beside any check | V18c, V18s, V18a, V13b; V30-BEHIND, V30-DIRTY; V28; V31; V7 |
| 9 | Resolver: ignore the flag; drop the own-row comparison; match any own row instead of the newest; drop the red-ready-run arm | the new resolver row (one mutant each) |
| 10 | Harness: `v_both` runs only the ship fence, or the new rows are not called | `MIN_VERDICTS`, `WANTV` |

**Harness rows.** Row 10, plus two inputs that must pass and differ from the canonical case: V24 (green verdict, nothing in flight, still expires) and V11 (no resolver, immediate stop).

## Observability

```yaml
liveness_signal:
  what: "the poll's stdout state line, first tick and heartbeat, unchanged"
  cadence: "every 3rd tick (60 s ticks)"
  alert_target: "the agent session that armed the Monitor"
  configured_in: "plugins/soleur/skills/ship/SKILL.md, Phase 7 fence"
error_reporting:
  destination: "stdout of the Monitor (a local CLI loop; no Sentry on this surface)"
  fail_loud: "[ship.phase7.required_failed] check='test' verdict=<state>"
failure_modes:
  - mode: "the verdict read fails six times in a row on a red test"
    detection: "the exit line carries verdict=unread"
    alert_route: "the armed Monitor notifies the agent"
  - mode: "the ready run never completes"
    detection: "the resolver answers stalled and the poll prints ship.phase7.ready_unarmed"
    alert_route: "the armed Monitor notifies the agent"
logs:
  where: "the session transcript"
  retention: "as long as the transcript"
discoverability_test:
  command: bash plugins/soleur/scripts/ci-head-verdict.sh --help
  expected_output: "--ready-run"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "In both places, when the verdict is `full-decided` with `reason=green-test`, treat a red `test` row as superseded, not as a failure." | Phase 3; V24 | mapped |
| 2 | "In the idle count, treat `test` as pending while a `pull_request` run created after the ready event is not completed." | Phases 2 and 3; V17, V18, V27 | mapped |
| 3 | "Keep a real red `test` from the ready run as an immediate stop." | Phase 3; V5, V21 | mapped |
| 4 | "Apply the same change to the mirror in `plugins/soleur/skills/merge-pr/SKILL.md`, and add poll fixtures" | Phases 1 and 3 | mapped |
| 5 | "green manual run plus red draft row plus pending ready run must neither exit nor sync; a red ready run must still exit." | V17, V5, V21 | mapped |
| 6 | "treat `state=error` and an empty answer as \"not known yet\" and keep polling, with a limit on how many ticks in a row." | Phase 3; V6, V20, V20b, V23, V24 | mapped |
| 7 | "a red draft row plus `state=error` must not exit; a red ready run still must." | V20, V21 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Both fences, poll fixtures | asks 1-7 | asked |
| `ci-head-verdict.sh` flag and its suite rows | "Decide how the poll learns that (e.g. an added field on the marker line, or a different subcommand/read)" | asked |
| V6 rewrite | "V6 contradicts the second comment and must change deliberately, not be deleted." | asked |
| Default stub answers `n/a` | — | inferred — justification: rows outside the V set use a red `test` with an erroring resolver and would otherwise test the new hold instead of their own subject |
| `verdict=` on the exit line | "The state the poll itself read is not in its output" | asked |
| Comment trims in ship | "check the current headroom before planning prose growth in either SKILL.md" | asked |
| `queue-mode.md`, `ready-run-wait.md` | — | inferred — justification: both state the old behaviour, and agents act on them when the poll stops |

### Split Assessment

- Subsystems touched: 1 — `plugins/soleur`
- Planned files: 7 | Estimated changed lines: about 200
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] V17, V18 and V18e reach MERGED in both fences with no `required_failed`, no `queue_wait_expired` and no sync; V17 and V18 are red on the unchanged fences.
- [ ] V20 and V20b do not exit; V6 exits on tick 6 with `verdict=unread`.
- [ ] V24 expires on tick 7, V25 and the three V26 rows on tick 6; V27 stops with `ready_unarmed` on tick 3 and syncs nothing.
- [ ] V5 and V21 print `required_failed` for `test` on the first tick whose verdict says the red is real.
- [ ] V1 to V5, V7 to V16 and every Q, R, A, S and H row keep their expectations. (Review rulings: V13 keeps its expiry tick but now sees 9 asks instead of 3; V7 also forbids a verdict beside `e2e`; V8 is renamed and pins 0 asks.)
- [ ] V13b, V18c, V18s and V18a reach MERGED without a sync; V30 stops on tick 6 without a sync or a regeneration; V28, V29 and V31 hold.
- [ ] Without `--ready-run`, `verdict` answers and calls exactly what it did before (existing V rows unchanged, and the new row's `ci.yml/runs` not-called check).
- [ ] `python3 scripts/lint-skill-body-budget.py --base origin/main` passes and `ship/SKILL.md` has at least 50 bytes free.
- [ ] `ship-phase-7-poll-fixtures.test.sh` and `ci-head-verdict.test.sh` pass, with raised floors.
- [ ] The PR body says `Closes #14680`.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings are in the Decisions section. No other domain: the change is internal workflow tooling with no user interface, no data and no spend.

## Risks

- A real red `test` is reported up to five ticks late when the resolver is down for that long. Accepted: a wrong stop costs more, and nothing merges meanwhile.
- With a manual green row on screen, an armed `BEHIND` pull request costs one resolver call per tick (up to five API reads) where the scan did not ask before, until the wait expires or ends. Accepted: the poll already pays that for every red draft row.
- A re-run keeps the run's old creation time, so a re-run started more than 120 minutes after the ready event reads `stalled` and stops the poll although it is live. The stall clock behaves this way today; it now also applies beside a manual green row. The line says to start no fix loop.
- Ready run red, then a newer manual green: the poll stops, because the issue keeps a real red from the ready run as an immediate stop. Other readers still see `green-test`.
- Conflict with #14957: take its heartbeat lines and Q13 rows, keep ours, then re-measure bytes and re-count `MIN_VERDICTS`.
- An empty or placeholder `## User-Brand Impact` section fails deepen-plan Phase 4.6.
