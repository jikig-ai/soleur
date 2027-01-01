# Trial: one against two suites at a time in the light `test-scripts` legs (#14252)

Status: **not started.** Rules: "Trial Rules" in `knowledge-base/project/plans/2027-01-01-fix-ci-reliability-and-two-suites-plan.md`, implemented by
`ab_gates.py` in this folder. 8 pairs, one CI run at a time, 00:05 to 10:00 UTC, at most two nights.

- **Width-2 arm:** the frozen head of `feat-one-shot-11556-ci-reliability-two-suites`: not set yet.
- **Width-1 arm:** `ab-11556-w1`, the same head without the `SOLEUR_TEST_JOBS` line: not created yet.

## Evaluator check

`ab_gates.py selftest`: 34 checks pass. `ab_gates.py run 53153403018` (serial, merge queue, `28d9d21684`): longest job 1,423 s, `test-scripts (8/13)`;
ratio 1.156; 13 light and 2 heavy files, all stamped 1; no defects.

## Flake table

Frozen with the head. A row needs an open issue and a red of that suite in a serial light leg from 2026-12-18 on. The signature is what that red printed;
a width-2 red counts as known only with the same suite and the same signature.

| Suite | Issue | Signature | Serial red |
|---|---|---|---|
| `plugins/soleur/test/review-seat-guard-hook.test.sh` | #13964 | `M40: target nest-xargs went red only on the time bound` | [53058447610](https://github.com/jikig-ai/soleur/actions/runs/53058447610), 2026-12-31 |
| `scripts/test-contention` | #12254 | `Q9/AC8: no position=2 heartbeat` (the issue records Q4 W3 of the same suite; that one has no red in the window, so it does not count as known) | [52979381766](https://github.com/jikig-ai/soleur/actions/runs/52979381766), 2026-12-31 |
| `scripts/test-all-killed-classification` | #14587 | `AC8 — clean-run tail DIFFERS from origin/main's`, with a `trap: line 2: unexpected EOF` line | [52747883380](https://github.com/jikig-ai/soleur/actions/runs/52747883380), 2026-12-30 |
| `tests/scripts/argv-bearer-sweep` | #13795 | `a MISSING python3 at every single-request arm … [copy N: bash-error]`, any N | [51892444873](https://github.com/jikig-ai/soleur/actions/runs/51892444873), 2026-12-26 |
| `plugins/soleur/scripts/delegation-verify.test.sh` | #14665 | `render refuses an expiry beyond 30 days`, only in a run that crosses 00:00 UTC | [51465446860](https://github.com/jikig-ai/soleur/actions/runs/51465446860), 2026-12-23 |
| `scripts/content-publisher` | #14572 | `success-dominates-published: expected 'published', got 'stale'` and the rows that follow it, only across 00:00 UTC | [51203012290](https://github.com/jikig-ai/soleur/actions/runs/51203012290), 2026-12-22 |

## Run ledger

A row is added when the run is dispatched and completed when it ends. Discarded runs stay listed. The evaluator reads `ab-ledger.json`.

| # | Width | Pair | Run | Commit | Dispatched (UTC) | Result | Longest job (s) | Ratio | Red jobs |
|---|---|---|---|---|---|---|---|---|---|
