# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14188-opencode-production-dispatch/knowledge-base/project/plans/2026-12-15-feat-opencode-production-dispatch-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14188-opencode-production-dispatch-20261215T131807Z

### Errors
- Collision pre-check reported open PR #14216 naming #14188 and a foreign test-all.sh process; verified #14216 is this branch's own WIP PR (headRefName matches), so not a duplicate.
- Initial broad grep returned no matches for engine symbols (search-tool path issue); re-verified by direct file reads and git grep on HEAD.
- deepen-plan gates initially unsatisfied; repaired inline in the plan.

### Decisions
- Seam closure: remove routeTable/binaryPath from public production options with typed runtime rejection of smuggled keys, plus refusal of a smuggled opencode factory via additionalFactories; fixture injection moves to a non-production test path; fabricated table/binary/boolean RED tests required in production mode.
- Fact derivation: euTenant and capWithinLimit derived only inside new dispatch modules via injected loaders, fail-closed in production (no EU column, no per-tenant Model-1 cap store exist); pending - assumed technical rulings recorded.
- Production caller: new opencode-conversation-dispatch.ts / opencode-routine-dispatch.ts mirroring Codex wrappers; live routing stays part of blocked enablement. Qualification via extending assertRemoteEngineEgress to OpenCode and requiring selection+evidence.
- Deny-read roots reintroduced at base-owning dispatch seam; gauntlet real-sandbox arm attempted-and-recorded-blocked; env-shape approved set stays empty.
- Enumeration: new per-route enumerateOpencodeEligibility consumed by settings GET (read-only); dead enumerateResolvableOpencodeRoutes deleted. Flag stays OFF; retro proposals p1-p5, proxy, enablement blocked/deferred per operator decisions.

### Components Invoked
- plan skill (bare id, sequential inline, no subagents)
- deepen-plan skill (bare id, sequential inline, Reviewed-Coverage: sequential-fallback)
- Inline research only (file reads, git grep, gh views, collision-precheck, PAT sweep, guard-contract lint)

## Operator Constraints

- constraint: Pick one residual per one-shot run; this run is the production dispatch wiring issue only.
- constraint: Land flag-OFF with no route enablement flip; env-shape set stays empty until the Stage 1 sandbox gate or equivalent.
- constraint: Retrospective proposals p1 to p5 are deferred this session and never auto-applied.
- constraint: Blocked residuals stay blocked: real-sandbox decoy gauntlet, credential-injecting proxy build, any route enablement flip.

## Technical Rulings

- cto_spawns=1 (one batched spawn, 9 rows; all assumed defaults confirmed; technical-ruling-gate PASS 10 rows)
- Post-planning collision re-probe: issue OPEN, no linked PRs, anchor probe clean, overlap preflight exit 0; floor plan pass
