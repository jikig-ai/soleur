---
lane: cross-domain
issue: 14551
plan: knowledge-base/project/plans/2026-12-27-feat-claude-5-6-model-swap-plan.md
---

# Tasks: Claude 5.6 model swap (PR 2 of #14551)

There is no spec.md, so `lane` defaults to cross-domain. The plan holds the detail; write each failing test before its code. Numbers in brackets are the archived task numbers.

## Phase 1: launch tooling

- [x] 1.1 [2.1] Add the two 5.5 to 5.6 pairs to `AUTOFIX_PAIRS`, retarget the same-tier pairs, update `model-launch-review.test.ts`.
- [x] 1.2 [2.2] Add the `HELD` list with five entries, and make the audit, `--detect` and `--fix` honour it.
- [x] 1.3 [2.2] Reword the 2026-09-30 note in `fix-constraints-stage-a.emitted.sha256`.
- [x] 1.4 [2.2] Change `KNOWN_ACTION_PINS` values to `{ tag, cli }` and add the expiry test.
- [x] 1.5 Run the Guard 1 mutation matrix.

## Phase 2: request shape

- [x] 2.1 [2.4] `postAnthropicMessage` takes `effort` with an optional `format`; set the effort of every caller in the plan's table; make `effort` a required key on the four leader modules.
- [x] 2.2 [2.5] Add the two stop reasons and two refusal categories; return `refusalCategory`.
- [x] 2.3 [2.5] Parse only on `end_turn` in the digest, cluster call, draft edit and create arm; replace `truncated` with `unusable` and add the `cluster_unusable` marker key; document the new create-arm token in `compound-promote-runbook.md`.
- [x] 2.4 [2.5] `scripts/compound-promote.sh`: exit 1 without a `stop_reason`, stop check before the empty-text check, empty list on any other stop than `end_turn`; fix the two mocks.
- [x] 2.5 [2.5b] Both hosted chat runners: our copy and no "finished" notice on a refused or cut turn; one tagged Sentry op for refused, cut, rejected, capped, errored and fallback turns; the main model on the cost marker (measure first whether the cost is cumulative).
- [x] 2.6 [2.5] Tag `reportSpawnDeadLetter` with stop reason, category and model.
- [x] 2.7 [2.6] Add the `pin-leader-prompt` step and use it for the request, `allowedTools` and `prompt_version`; refuse a pinned tool that the live module dropped.
- [x] 2.8 [2.6] Extract `buildLeaderTurnRequest`; update the lifecycle and leader-loop tests.

## Phase 3: comparison

- [x] 3.1 [2.7] Add the optional `model` argument to `selectChapter`.
- [x] 3.2 [2.7] Build `model-compare-lib.ts` (ledger, reservations, rates, verdict) with offline tests; run the Guard 2 and 3 matrices, and Guard 1 row 3.
- [x] 3.3 [2.7] Build `model-compare.ts`; add it to the two tests that list SDK scripts.
- [x] 3.4 Have phases 1 to 3 code-reviewed and fix what the review finds.
- [x] 3.5 Rehearse the whole matrix against the local mock with a dummy key and a scratch ledger, and show that a write outside the workspace fails.
- [x] 3.6 `--init` the ledger and commit it.
- [x] 3.7 Paid run, chat arm. Commit the ledger.
- [x] 3.8 Paid run, leader arm. Commit the ledger.
- [x] 3.9 Write `comparison-results.md`.

## Phase 4: swap

- [x] 4.1 (not needed: chat passed) [2.3] If chat is held, add its `HELD` entry first.
- [x] 4.2 (not needed: the CPO accepted the cost) [2.3] If the leader loop is held, move its constant to `LEADER_SONNET_MODEL` in `leader-prompts/leader-model.ts`, and hold that file.
- [x] 4.3 [2.3] Run `--fix`, regenerate `models.generated.json`, fix the remaining comments, tests and fixtures, and sweep the "5.5" prose.
- [x] 4.4 (no surface is held) For each held surface: tracking issue and expiry test.

## Phase 5: records and close

- [x] 5.1 [2.8] Amend ADR-053 and ADR-042; update `plugins/soleur/AGENTS.md`, the launch skill and the expense notes.
- [x] 5.2 [2.9] Route the 2026-12-22 learning to the two review references, in its own commit.
- [x] 5.3 Rehearse the revert in a scratch worktree. (2026-12-28: squash onto `cd6b94f79c`, then revert. No conflict, tree identical to main, `--detect` 0, 6,664 tests passed.)
- [x] 5.4 File the follow-through tracker (#14844) and its probe: the P16 rule and window for chat and leader, eight days for crons. Postmerge arms it.
- [ ] 5.5 Run the affected tests; CI's required `test` check passes on the pushed head.
- [x] 5.6 Fresh CPO sign-off on the results, the chat copy, the 25% line and the rollback trigger as P16 changed it.
- [ ] 5.7 PR body: `Closes #14551`, `Closes #9250`, #12589 as related, and the model each surface runs. Then mark ready.
