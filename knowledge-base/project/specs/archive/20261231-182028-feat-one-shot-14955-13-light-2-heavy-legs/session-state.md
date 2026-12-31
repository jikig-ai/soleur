# Session State

run_health_dir: .soleur/runs/feat-one-shot-14955-13-light-2-heavy-legs-20261231T154405Z

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-31-perf-ci-13-light-2-heavy-test-legs-plan.md
- Status: complete
- cto_spawns=1 (one agent, two rounds, inside planning)

### Errors

- `scripts/ci-push-dedupe.test.sh` hit a time limit in the local trial and gave no verdict; its duplicate anchor was confirmed directly.
- `scripts-shard-totality.test.sh` and its mutation battery were not run locally (heavy). CI must show them green.

### Decisions

- Pack from the committed durations tables; only the two legs tables change.
- Heavy bounds 60, 65 and 85 minutes stay; their derivation comments are rewritten.
- Mutation row M9 gets a new fixture; ROW5B and y-census-matrix-exclude get two-line anchors.
- No ADR-240 amendment, one count-free sentence.

### Components Invoked

- soleur:plan, soleur:deepen-plan, soleur:engineering:cto, architecture-strategist, code-simplicity-reviewer

## Operator Constraints

- constraint: Never fix a slow test by raising a timeout, cap or bound. Never edit shard tables by hand, use scripts/regenerate-shard-manifest.py. No extra runners.
- constraint: Technical forks go to the CTO agent. No admin merge.
- constraint: List other open PRs that edit the shard tables, and trial-merge them, before marking ready.
- constraint: tenant-integration flakes under overlap (issue 14845), re-run at most once, never raise its timeout.
- constraint: After each merge, comment before and after numbers on epic 11556.
- constraint: Larger or self-hosted runners need explicit go-ahead. Do not apply any retrospective proposal without approval.
- ci-is-the-gate: This machine is overloaded, heavy suites run in CI, only light guards here.
