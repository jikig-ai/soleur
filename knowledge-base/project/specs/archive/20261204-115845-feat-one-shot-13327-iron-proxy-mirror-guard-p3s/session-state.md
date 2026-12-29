# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-04-test-image-mirror-guard-p3s-bearer-curl-routing-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13327-iron-proxy-mirror-guard-p3s-20261204T082526Z
- Plan artifact: complete (selector=branch)
- cto_spawns=1 (planning subagent; 9 rulings)

### Errors
- plan Phase 6.5 skipped reading plan-sharp-edges.md (token budget); recorded in plan Sharp Edges.
- deepen-plan ran halt checks inline instead of the full research/reviewer fan-out (token budget); soleur:review covers the diff.

### Decisions
- Floor to drop: stale-ghs census per-arm liveness clause `[ "$_ghs_n_f" -ge 1 ]` in scripts/lint-shell-trace-credential-refusal.test.sh; fixture gains a nested-case row (n_f 6 -> 7).
- Engine sources scripts/lib/bearer-curl.sh; bc_ok_var GITHUB_TOKEN check then bc_curl (Ruled by CTO agent, 2026-12-04).
- Guard 2b -> crane subcommand allowlist + forbidden-tool list; copy check pins the four call texts; gh_glob fails closed on ? + [ ] and leading **/ matches zero dirs.
- Census case/esac window fixed via depth tracking; other three edges recorded as residuals.
- No production mirror/verify dispatch in scope.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:engineering:research:learnings-researcher

## Operator Constraints

- constraint: CTO owns technical forks, CLO legal, never ask the operator technical questions.
- constraint: Production writes need the operator's explicit go-ahead.
- constraint: Rely on CI for suites. Known flakes 13305 ci-path-gating B4a, 13380 cf-token-scope D10, 13461 plan apps web-platform infra.
- constraint: A floor-bearing suite added in a deferred directory is promoted as a FILE in PROMOTED_FILES, never raise MAX_DEFERRED.
- ci-is-the-gate: Rely on CI for suites.
