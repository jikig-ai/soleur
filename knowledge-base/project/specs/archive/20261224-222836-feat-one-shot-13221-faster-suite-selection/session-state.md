# Session State

run_health_dir: .soleur/runs/feat-one-shot-13221-faster-suite-selection-20261223T192048Z

## Plan Phase
- Plan file: knowledge-base/project/plans/archive/20261224-222836-2026-12-23-perf-affected-prepass-cpu-cost-plan.md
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

## Review Phase

- Panel at `bc476ab290`: 10 of 10 seats returned. No finding that changes a result today was introduced by this PR.
- Causes, not instances: (a) ST-1, ST-2, ST-3, ARCH-1: an input that shapes edges was not part of the key of a stored result. (b) TD-1,
  TD-3 to TD-6: the mutation list came from the plan's Guard Contract, which has no row for the prefilters.
- Rulings D22 to D30. Fixed on the branch: E1, E2, E4, E6, E7 (comments), E9, ARCH-3, ARCH-4, SIMP-1, SIMP-4, CQ-1, CQ-2, CQ-4, CQ-5. Recorded as a
  limit: E3, TD-7. Follow-up PR (#14651): E5 with PAT-1. Dismissed: SIMP-2, PERF-4/CQ-3, PAT-3, PAT-4.
- ARCH-2 (a comment in `scripts/lib/test-affected-paths.sh`) is left alone: open PR #14592 edits that file, and any edit flushes every record.
- Also fixed: PERF-1 and PERF-5 (text), SIMP-3 (prototype file deleted). No change for PERF-3: older than this PR, about 0.5 s at worst.
- Fix round 1 at `9c824c3bdf`: 6 of 6 seats returned, no product defect introduced by the fixes. Causes: (a) a limit written from a scan that had
  stopped early (CQ-6); (b) rows that cover the case at hand and not the whole class (TF-1 to TF-4, ARCH-5, ST-7); (c) the environment as an
  input again (SEC-3, SEC-4, ST-5). Rulings D31 to D34. All fixed on the branch except ST-4 (#14651) and ST-6 (limit).
- cto_spawns=2 (this phase)

## Operator Constraints

- constraint: Keep local runs light: the longer check makes the machine crash. Never start the ratchet lane, the full battery, an `--affected` run or the full bench until the selection step is cheaper.
- constraint: Cap every measurement at one core with a memory limit, about a minute each, one at a time.
- constraint: Never stop processes this session did not start.
- constraint: Selection output stays byte-identical; do not drop, skip or weaken any test or gate to save time.
