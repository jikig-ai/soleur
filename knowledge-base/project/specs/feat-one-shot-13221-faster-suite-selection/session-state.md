# Session State

run_health_dir: .soleur/runs/feat-one-shot-13221-faster-suite-selection-20261223T192048Z

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-23-perf-affected-prepass-cpu-cost-plan.md
- Status: complete

### Errors
- No complete base pass exists: the committed walk hit its deadline after 1,266 CPU-seconds with 639 of 891 registrations done, so the plan's cost table is mostly estimates.
- Several planning measurements overran one minute (all capped at one core); two left a bash:3.2 container running briefly, stopped by the planner.
- deepen-plan's "run every agent" step was replaced by four reviewers and the CTO agent, because of the local load limit. The community-registry search was skipped and plan-sharp-edges.md was not read in full.

### Decisions
- Cheaper derive only; the shared cache tier is rejected (D1) and its uncommitted prototype is reverted first (D8).
- Two binding ratios, no absolute CPU-seconds: CI select+enum / tail at most 2.2 (median of three), local base/head CPU at least 3.0.
- Identity is proven by per-file edge and probe-set comparison, one stream comparison, and a bash 3.2.57 repeat; the full bench returns if any difference is unexplained.
- The under-recorded probe slice in the existing cache is fixed here with failing-first tests (D6).
- Closes #13221 only if both ratios, the identity proof and the 135 s bound hold; otherwise Ref. #14170 is Ref only.

### Components Invoked
- soleur:plan, soleur:deepen-plan; repo-research-analyst, learnings-researcher, cto (three ruling rounds, planning), code-simplicity-reviewer, architecture-strategist, test-design-reviewer, performance-oracle, general-purpose

## Operator Constraints

- constraint: Keep local runs light: the longer check makes the machine crash. Never start the ratchet lane, the full battery, an `--affected` run or the full bench until the selection step is cheaper.
- constraint: Cap every measurement at one core with a memory limit, about a minute each, one at a time.
- constraint: Never stop processes this session did not start.
- constraint: Selection output stays byte-identical; do not drop, skip or weaken any test or gate to save time.
