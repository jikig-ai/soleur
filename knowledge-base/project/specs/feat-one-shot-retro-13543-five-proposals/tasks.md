# Tasks — feat-one-shot-retro-13543-five-proposals

Plan: [2026-12-05-fix-retro-13543-five-proposals-plan.md](../../plans/2026-12-05-fix-retro-13543-five-proposals-plan.md)
Rulings: [decision-challenges.md](./decision-challenges.md)

## Phase 1 — wait-ready-run conflicting arm

- [ ] 1.1 RED: rows W16, W16b, W16c, W16d + mutants M132 (drop arm), M133 (arm inserted before the ready-event test); raise floors by exactly what was added
- [ ] 1.2 GREEN: `wait_once()` no-run branch returns 2 with `WAIT_REASON=conflicting` on `dirty`; `conflicting` in header enum and `usage`
- [ ] 1.3 ready-run-wait.md Outcomes: `exit 1, conflicting` row; `no-run` row runs `verdict` first

## Phase 2 — tsc gate

- [ ] 2.1 ready-run-wait.md: vitest pair alone; tsc block on `git diff --quiet origin/main...HEAD -- <pathspecs>` (rc 0 skip with a visible line, anything else runs tsc); reason sentence with rc 124 = unmeasured; "both blocks below"

## Phase 3 — archive-commit evidence route

- [ ] 3.1 RED: rows A1, A1b, A2-A8, A5b, A10 in `archive-kb-partial-run.test.sh` (full last-line assertions); header comment
- [ ] 3.2 GREEN: `archive-kb/scripts/archive-commit-check.sh` (ancestry, `--first-parent --no-merges` count = 1 single-parent commit, path-mapping pairs with `^[0-9]{8}-[0-9]{6}$`, `.md` prefix-normalized compare, non-`.md` byte-identical); `--help`
- [ ] 3.3 Link from archive-kb SKILL.md; add the checker to the suite's affected-paths array
- [ ] 3.4 review-evidence-comment.md: refusal sentence points to the bullet first; one bullet + one-call command after the main-sync bullet, with the "Not covered" limit; arm-check code block untouched

## Phase 4 — queue position token

- [ ] 4.1 RED: sync-pr-behind.test.sh mock drops `position` unless queried; rows `pos=3`, `pos=-`, mock-gap; re-pin end-anchored `removal=…$` rows
- [ ] 4.2 GREEN: query `mergeQueueEntry { state position }`; `jqp` appends ` pos=<N|->`; three 4-field reads end in `_`; usage, comment, ready-run-wait.md and merge-queue-dequeue.md output-shape sentences
- [ ] 4.3 Poll fixture mocks serve `position` + `MOCK_QPOS_SEQ`; re-pin `\(dequeued OPEN armed removal=…\)` rows with ` pos=-`

## Phase 5 — poll fence (ship, then merge-pr mirror)

- [ ] 5.0 Draft the fence in the scratchpad, measure the byte delta, choose trims covering it + ≥ 50 bytes
- [ ] 5.1 RED: Q13 (exact ticks 1/4/16), Q13b, Q13c, H4a, H4 (three), H4b/H4d/H4e reshaped, H4c, H4f, `MOCK_PV_FAIL_TICKS`, `WANTH`, static census, parity tokens
- [ ] 5.2 GREEN ship fence: `qs=""; qlast=""; fe=0` init, `st_read`, `hb` cadence, `fetch-error*` print arm, `fe >= 3` break, `qlast` re-print, post-sync `st_read` + echo; trims in the same edit; budget lint in the same call
- [ ] 5.3 Mirror into merge-pr §5.2; fixture green on both
- [ ] 5.4 Prose: ship "every 15th while queued", "3 consecutive failed reads", Queue-mode queued line; merge-pr §5.2 same facts

## Verification

- [ ] V1 AC1-AC12 from the plan
- [ ] V2 `technical-ruling-gate.sh --branch` exits 0
