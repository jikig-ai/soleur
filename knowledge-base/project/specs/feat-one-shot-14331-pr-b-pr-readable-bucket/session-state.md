# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-30-security-pr-readable-state-bucket-and-pr-b-list-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: .soleur/runs/feat-one-shot-14331-pr-b-pr-readable-bucket-20261230T093509Z
- cto_spawns=1 (rulings F1 to F8, during planning)

run_health_dir: .soleur/runs/feat-one-shot-14331-pr-b-pr-readable-bucket-20261230T093509Z

### Errors

- Row lk.2 of the flip-read suite fails under a hex TMPDIR on the unchanged tree. This is PAT-12, which the plan fixes.
- A pre-command hook twice read plan text in a heredoc as a merge command. The text was written with the Write tool instead.
- collision-precheck.sh exited 10: the hits were PR 14986 itself and test runs of another worktree.

### Decisions

- F1: the ship bullet goes into ship/references/unattended-waits.md, because ship/SKILL.md has 118 bytes left.
- F2, F3, F4, F7: the comparison script uses a closed list per file, and one helper names the file and a way out.
- F5: variables.tf stays unedited, because a change starts the registry host-replace workflow.
- F8: the drift condition is read right before enqueueing and held until the merge.

### Components Invoked

- soleur:plan, soleur:deepen-plan, and the agents listed in the plan's Enhancement Summary

## Operator Constraints

- constraint: Do NOT run cleanup-merged across other sessions worktrees.
- constraint: Technical questions go to the CTO agent, not to the operator.
- constraint: PR B needs its own fresh drift reading. Check the scheduled runs, about 06.00 and 18.00 UTC, before asking for a dispatch.
- constraint: No relay stage, host replace, op resume, op rollback or workflow dispatch without a typed go naming the exact command.
- constraint: No inngest-host-replace before section 4 of the design ruling is done.
- constraint: No 14331 merge that moves, rotates or destroys a credential or state without a typed go.
- constraint: Export PU_TIERB 0 for local tests.
- constraint: PRs use Ref, never Closes, for 14331, 12158, 9927 and 10390.
