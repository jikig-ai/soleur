# Tasks: retro of #13415 batch — 11 approved proposals plus #13494

Plan: `knowledge-base/project/plans/2026-12-04-fix-retro-13415-batch-proposals-and-13494-plan.md`. Each batch writes its failing test first and runs RED against the pre-fix file restored in the tree.

## Phase 1: Incremental shard regen keeps `# generated-at=`

- [x] 1.1 Add T1a-T1e and T2 to `plugins/soleur/test/regenerate-shard-manifest.test.sh` (base built by a full regen; per-file sentinels 2001/2002; T2 control stamps BOTH branches with distinct literals and requires exit 1 + `CONFLICT`); raise `MIN_CASES`
- [x] 1.2 Confirm T1a and T1b fail on the unchanged `scripts/regenerate-shard-manifest.py`
- [x] 1.3 Keep the `# generated-at=` line in `write_durations_delta()`; add `render(..., generated_at=None)` and `read_generated_at(path)`; pass the incumbent stamp from the incremental branch only
- [x] 1.4 Update the docstrings; run `regenerate-shard-manifest.test.sh` and `scripts-shard-manifest.test.sh`

## Phase 2: ci-is-the-gate token and the ratchet lane

- [x] 2.1 Add T19b-lane (pins "still owed before ready" and "ready only on verdict=PASS") and its no-token control to `plugins/soleur/test/ship-battery-owed.test.sh`; move `print_results`
- [x] 2.2 Extend the token arm's "Record in the PR Test plan:" clause in `battery-owed.sh` to name the lane and the `RATCHET_LANE verdict=` line
- [x] 2.3 Add the lane sentence to `one-shot/references/operator-constraints.md` item 4
- [x] 2.4 Add the two Arm 16 `EXPECTED` rows and the defect arm (scoped `git archive HEAD -- <paths>` seed, committed; control row; probe outputs named) to `scripts/pre-push-ratchet-lane.test.sh`; raise `MIN_ASSERTED`; re-measure its weight row
- [x] 2.5 Add `test-all-corpus-weight-budget` and `context-sanitize` (fast) to `LANE_MEMBERS` in `scripts/pre-push-ratchet-lane.sh`
- [x] 2.6 Run both suites

## Phase 3: Merge-queue wording and the projected-conflict recipe

- [x] 3.1 Rewrite the four push-dequeues phrasings in `ship/references/merge-queue-dequeue.md`; add `## Queued and projected to conflict with main`
- [x] 3.2 Link the runbook `merge-queue-jump.md` §"Manual dequeue + re-enqueue" to the new section
- [x] 3.3 Edit the two Phase 7 echoes and the "Auto-sync on BEHIND" prose in `ship/SKILL.md` (net shrink)
- [x] 3.4 Mirror both echoes and the §5.2 prose in `merge-pr/SKILL.md`; add `(a push is refused)` and `a queued PR refuses it` to the mirror token list in `plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh` (test first)
- [x] 3.5 Run `ship-phase-7-poll-fixtures.test.sh`, the skill-body budget lint, and the AC6 greps

## Phase 4: Postmerge `ci/inngest-*` family

- [x] 4.1 Write `plugins/soleur/test/postmerge-inngest-family.test.sh` (R1, R1b, R2, R3, R4, R5, R6, R6b, R7, R9) with a query-aware, argv-strict stub `gh` and an empty-refusal-log check
- [x] 4.2 Create `postmerge/scripts/inngest-open-incidents.sh` (label list, exact prefix, one OR search without `--jq` piped to `jq`, codepoint sanitizer, could-not-read lines)
- [x] 4.3 Replace the inline read in `postmerge/SKILL.md` with the script link
- [x] 4.4 Add the pre-existing-incident first step to the `inngest_link_selfgate_failed` row in `postmerge/references/deploy-status-debugging.md`
- [x] 4.5 After Phase 1, run `regenerate-shard-manifest.py --incremental --write`; check `test-all.sh --enumerate` and the corpus-weight budget

## Phase 5: Triage — unsealed ledger, `--live-run`, `Exit code N` (#13494)

- [x] 5.1 Add U1-U7 (U1 written by `run-health-emit.sh`), L1-L2 (L1 asserts a positive `false` line), S1, S1b, E1, E2, E6, E7 (under `env -u RETROSPECTIVE_TOOL_FAILURE_THRESHOLD`) and the anchored doc pin to `proposal-queue.test.sh`; pin `--tool-failure-threshold 2` on Case 5, T17, T19h, T19d (plus T19d's threshold-1 control); move the pass pin
- [x] 5.2 Confirm U1, U2, U6, E1, E2 fail on the unchanged `triage-session.sh`
- [x] 5.3 In `triage-session.sh`: default threshold 3, line-anchored colon-optional pattern, `PLAN_ONLY_PHASES`, `run_health_unsealed`, `--live-run`
- [x] 5.4 Append `--live-run` to `triage_args` in `plugins/soleur/hooks/stop-hook.sh`
- [x] 5.5 Update retro `SKILL.md` (six signals, branch-scoped Phase 1 step 1) and the analyst agent's threshold table
- [x] 5.6 Run `proposal-queue.test.sh` and `triage-session.sh --discover`

## Phase 6: Ship

- [x] 6.1 PR body: `Closes #13494`, the eleven proposal ids, the firing-rate table, `Ref #13547`, `Ref #13548`
- [x] 6.2 Quote the `RATCHET_LANE verdict=` line from the readied head's push; run the `ready-run-wait.md` repo-wide guards. Lane at ec6c1b1789 (later commits are markdown only): `RATCHET_LANE verdict=RED members=21 red=1 seconds=1329 merge=ok`; the one red, `test-affected-kb-consumers`, timed out at load average 44 and passed 32/32 when re-run on its own.
