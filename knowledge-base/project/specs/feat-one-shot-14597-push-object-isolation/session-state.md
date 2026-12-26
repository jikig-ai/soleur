# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-26-fix-push-object-isolation-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)

run_health_dir: .soleur/runs/feat-one-shot-14597-push-object-isolation-20261226T090333Z

cto_spawns=2 (main context, review of PR #14725: T39 to T59, then T60 to T71 on fix round 1; none is left; the planning subagent made its own)

### Errors
- The run started from the belief that the approval-queue flag is off in production; the repository records it as on (ADR-309, addendum 2026-11-09). Production was not queried.
- The memory measurement timed out in the product image; it is Phase 0 of the plan.
- deepen-plan ran a chosen set of agents, not all; no separate performance or data review.

### Decisions
- Private complete copy, import by content hash, completeness check, then the push (T1 to T4).
- End events end an approved push that has not started (T20, T31).
- The merge changes a live path and starts apply-deploy-pipeline-fix.yml: hard stop before the merge.
- Overlap: #14726 edits git-isolated-push-dir.ts, workspace-head.ts and the battery for another purpose; merge main again after it lands.

### Components Invoked
- soleur:plan, soleur:deepen-plan, CTO, CLO, CPO and review agents

## Operator Constraints

- constraint: No prod apply, workflow dispatch, flag flip or credential change without the operator typed go. Ask for a one-line go command.
- constraint: Never read secrets. Never open doppler.json.
- constraint: Stop before merging anything that carries a migration or new secret, or changes live approval behaviour.
- constraint: CI is the test gate. Keep local runs small.
- constraint: Technical questions go to the CTO agent, legal ones to the CLO agent.
- constraint: After each merge, post a short dated comment on issue 9601.
- constraint: No public security claim, and never describe in public text how a check could be got around.
- constraint: Main checkout is behind and has files that are not ours. Use the worktree copies of the plugin scripts.
- ci-is-the-gate: CI is the test gate. keep local runs small.
