# Decision Challenges — `feat-one-shot-12651-mlr-fable-timeout`

Tracking issue: `#12651` (Epic `#11556`, Lever D).
Plan: `knowledge-base/project/plans/2026-12-12-fix-mlr-fable-test-timeout-plan.md`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 sibling test timeout scope in plugins/soleur/test/model-launch-review.test.ts (all 25 spawnSync tests vs 12 multi-spawn/multi-file subset) | technical | Ruled by CTO agent, 2026-12-12: Apply explicit per-test timeouts to all 25 spawnSync-invoking tests in plugins/soleur/test/model-launch-review.test.ts, leaving the 8 pure in-process tests at Bun's 5000ms default - single-spawn audit/--fix tests fork 11-25+ child processes and project to 3.1-4.6s under 40.6x-60x CI contention, and a uniform file-level invariant mirrors #4096 cleanly |
| T2 timeout values, Bun test() syntax, and audit-models.sh edit boundary | technical | Ruled by CTO agent, 2026-12-12: Use Bun's numeric 3rd-argument syntax with SPAWN_TEST_TIMEOUT_MS = 30_000 for 24 tests and ALL_PAIRS_FIX_TIMEOUT_MS = 60_000 for EVERY declared pair, and leave audit-models.sh untouched - numeric 3rd arg matches 34/34 repo sites, 30_000 bounds the 10.5s 60x projection of the other 24 tests, 60_000 bounds EVERY declared pair's O(P^2) sed forks (509.72ms -> 30.6s at 60x), and leaving audit-models.sh untouched avoids production-script risk |
| T3 keep ALL_PAIRS_FIX_TIMEOUT_MS as a top-of-file module constant vs inlining 60_000 directly at the EVERY declared pair test | taste |  |
| T4 include future-launch authoring invariant and ~1s upgrade-trigger guidance in constant rationale comments | taste |  |
