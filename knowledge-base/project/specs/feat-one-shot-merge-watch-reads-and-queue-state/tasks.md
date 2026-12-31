# Tasks: merge watch reads and queue state

Plan: `knowledge-base/project/plans/2026-12-31-fix-merge-watch-reads-and-queue-state-plan.md`

Local runs: only the suites in AC12. The full run is CI's required `test` check on the pushed head.

## Phase 1. Harness and failing rows

- [ ] 1.1 Harness `timeout` function for `gh`/`git`; real binary for everything else
- [ ] 1.2 PATH tripwire for a real `gh`
- [ ] 1.3 Rules mocks: count-first answers, error body on stdout with rc 1, `0` for the bare `"api "*` mocks
- [ ] 1.4 Rows U1 to U11, W1 to W4, N1 to N6, A1 to A5, F1 to F4; changed rows Q3, Q3b, Q14k, S1, token lists, census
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
- [ ] 3.7 `lint-skill-body-budget.py --base origin/main`

## Phase 4. Mirror

- [ ] 4.1 merge-pr section 5.2; diff the two copies

## Phase 5. Text and record

- [ ] 5.1 Prose in both skills
- [ ] 5.2 `monitor-hygiene.md`, `queue-mode.md`, `merge-queue-dequeue.md`
- [ ] 5.3 ADR-270 addendum 2026-12-31
- [ ] 5.4 Search for the superseded sentences (plan Phase 5 step 11)
- [ ] 5.5 Run the Guard Contract mutations on scratch copies
- [ ] 5.6 File the two follow-up issues after a duplicate search
