# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13831-12978/knowledge-base/project/plans/2026-12-17-fix-migration-184-deadlock-f2-gateway-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13831-12978-20261217T201307Z

### Errors
None

### Decisions
- Ruled by CTO agent, 2026-12-17: replay the whole scenario() call at most three times, and only on SQLSTATE 40P01. The third 40P01 fails. Any other error fails immediately. Do not import withTransientRetry.
- Ruled by CTO agent, 2026-12-17: keep F2 teardown timing. An empty F2 gateway list fails as f2-gateway-never-delivered and does not exit 0. A present wrong line list stays candidate:teardown.
- Close only 13831 and 12978. Leave 12914 open. Keep pull request 14351 a draft.
- Do not edit the egress harness, sandbox-network-access.ts, or ADR-278.
- Spec has no lane, so the plan lane is cross-domain.

### Components Invoked
- soleur:plan
- soleur-engineering-cto
- soleur:deepen-plan
- scripts/lint-guard-contract.py

## Work Phase
- Status: complete
- Unit tests: vitest `test/server/legal-acceptance.tenant-isolation.test.ts` and `test/sandbox-network-cache-verdict.test.ts` — 159 passed, 54 skipped (DB describes stay skipIf). The netns runtime suite was not run.
- format-lint-gate: PASS (repo root and apps/web-platform). `tsc --noEmit`: exit 0.
- Every production `scenario()` call goes through `withScenarioReplay(() => scenario(...))`. Empty F2 gateway is `f2-gateway-never-delivered`. Harness, `sandbox-network-access.ts`, and ADR-278 were not edited. Pull request 14351 stays a draft.

### Errors
None

## Operator Constraints

- constraint: let's rely on CI given the machine is contended
- ci-is-the-gate: let's rely on CI given the machine is contended

## Review synthesis

structural-cause roll-up: none
dedup: 2 raw → 2 unique

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| shape test accepts an unwrapped scenario( that is not spelled await scenario( | source-shape-cardinality | quality | review: count every scenario() call against its replay wrap (P1) |
| no sleep between 40P01 replays | replay-backoff | pattern | skipped |

- class=hand-written lexer round=1 class-fix=landed run-time-binding=no — this test file is the artifact; TypeScript does not enforce the wrap, so the scan is the judge
- FQ-1 (P2) is a stated residual: a comment between scenario and `(`. FQ-2 is split. An identifier that only ends in function is unjudged. A name that only ends in withScenarioReplay is still counted as the wrap (verifier P3). The lookahead was not widened.
- P2 replay-backoff skipped: performance and security concur the peer lock wait is the delay and the three-attempt bound stays fail-closed. No sleep added. withTransientRetry stays unimported.
- hist and data: findings none. Design, sast, agent, perf, tests, ts, security: findings none.
