# Tasks: merge watch reads and queue state

Plan: `knowledge-base/project/plans/2026-12-31-fix-merge-watch-reads-and-queue-state-plan.md`

Local runs: only the suites in AC12. The full run is CI's required `test` check on the pushed head.

## Phase 1. Harness and failing rows

- [ ] 1.1 `export i`; check the mocks that read it; export function-only mocks
- [ ] 1.2 Logging stub for `queue-ahead-conflicts.sh` with a call count per row
- [ ] 1.3 Rules mocks: count-first answers, error body on stdout with rc 1, `0` for the bare `"api "*` mocks
- [ ] 1.4 New rows U, W, N, QA, FD; changed rows Q3, Q3b, Q14g, Q14k, S1, token lists, census, state-read grep, redirect count
- [ ] 1.5 Static census (Guard 2)
- [ ] 1.6 Run the fixture suite once; record the red rows

## Phase 2. Feeder table

- [ ] 2.1 `plugins/soleur/test/required-check-feeds.test.sh` (red)
- [ ] 2.2 `scripts/required-check-feeders.txt`, `plugins/soleur/scripts/required-check-feeds.sh` (green)
- [ ] 2.3 `scripts/lib/test-affected-paths.sh` entry; suite tables if their guards ask

## Phase 3. Ship fence

- [ ] 3.1 Cut comments; record the free bytes
- [ ] 3.2 D3 limits and start line
- [ ] 3.3 D1 rules read, hold, stop
- [ ] 3.4 D4 queued tick is a wait, marker
- [ ] 3.5 D2 queue-ahead check
- [ ] 3.6 D5 feeder sentence
- [ ] 3.7 Fetch limit in `sync_step` and its row
- [ ] 3.8 `lint-skill-body-budget.py --base origin/main`

## Phase 4. Mirror

- [ ] 4.1 merge-pr section 5.2; diff the two copies

## Phase 5. Text and record

- [ ] 5.1 Prose in both skills
- [ ] 5.2 `monitor-hygiene.md`, `queue-mode.md`, `merge-queue-dequeue.md`, `red-on-main-quarantine.md`, two script headers
- [ ] 5.3 ADR-270 addendum 2026-12-31
- [ ] 5.4 Search for the superseded sentences (plan Phase 5 step 12)
- [ ] 5.5 Run the Guard Contract mutations on scratch copies
- [ ] 5.6 File the two follow-up issues after a duplicate search
