# Tasks: merge watch reads and queue state

Plan: `knowledge-base/project/plans/2026-12-31-fix-merge-watch-reads-and-queue-state-plan.md`

Local runs: only the suites in AC12. The full run is CI's required `test` check on the pushed head.

## Phase 1. Harness and failing rows

- [x] 1.1 `export i` and `export tmp`; check the mocks that read them
- [x] 1.2 Queue-ahead stub with body, exit code, hang and a call count per row
- [x] 1.3 Rules mocks and the other knobs, short-limit copies, `git rev-parse --show-toplevel` arm (plan Phase 1 steps 3 to 6)
- [x] 1.4 New rows U, W, N, QA, FD; changed rows Q3, Q3b, Q14g, Q14k, S1, `WANTQ`, token lists, census, state-read grep, redirect count; raise `MIN_VERDICTS`
- [x] 1.5 Static census (Guard 2)
- [x] 1.6 Run the fixture suite once; record the red rows

## Phase 2. Feeder table

- [x] 2.1 `plugins/soleur/test/required-check-feeds.test.sh` (red)
- [x] 2.2 `scripts/required-check-feeders.txt`, `plugins/soleur/scripts/required-check-feeds.sh` (green)
- [x] 2.3 Array for the new suite in `scripts/lib/test-affected-paths.sh` (plan Phase 2 step 9)

## Phase 3. Ship fence

- [x] 3.1 Cut comments; record the free bytes
- [x] 3.2 D3 limits and start line
- [x] 3.3 D1 rules read, hold, stop
- [x] 3.4 D4 queued tick is a wait, marker
- [x] 3.5 D2 queue-ahead check
- [x] 3.6 D5 feeder sentence
- [x] 3.7 Fetch limit in `sync_step` and its row
- [x] 3.8 `lint-skill-body-budget.py --base origin/main`

## Phase 4. Mirror

- [x] 4.1 merge-pr section 5.2; diff the two copies

## Phase 5. Text and record

- [x] 5.1 Prose in both skills
- [x] 5.2 `monitor-hygiene.md`, `queue-mode.md`, `merge-queue-dequeue.md`, `red-on-main-quarantine.md`, two script headers
- [x] 5.3 ADR-270 addendum 2026-12-31
- [x] 5.4 Search for the superseded sentences (plan Phase 5 step 16)
- [x] 5.5 Run the Guard Contract mutations on scratch copies
- [x] 5.6 File the two follow-up issues after a duplicate search
