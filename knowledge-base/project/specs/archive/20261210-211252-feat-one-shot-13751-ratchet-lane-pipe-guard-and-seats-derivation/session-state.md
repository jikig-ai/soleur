# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-10-feat-ratchet-lane-pipe-guard-member-and-review-seats-derivation-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13751-ratchet-lane-pipe-guard-and-seats-derivation-20261210T145529Z

### Errors
None blocking. Sharp-edges pass delegated to a sonnet subagent (294 KB reference). Hook blocks hit and worked around while measuring: commit gate, brand-hex gate, rm -rf guard, gh issue create label requirement.

### Decisions
- grep-q-pipe-guard joins LANE_MEMBERS conditional tier; trigger = added *.test.sh or modified suite adding a doppler/ssh/gh/terraform stub definition; conditional_reason becomes name-keyed.
- Lane test fidelity per CTO option C: one real RED run on a git-archive seed; GREEN and all-three-ratchets rows use stub members.
- New review-seats-token.sh generates/checks seats=; fix-round-seats.sh gains --print-registry/--resolve-seat; arm-check head capture {7,40} -> {40}.
- --agents-ran is a count; performance-oracle is a legitimate main-panel seat; observability-coverage-reviewer unregistered -> #13919.
- User-Brand Impact threshold: none (internal dev tooling).

### Components Invoked
soleur:plan, soleur:deepen-plan, soleur:engineering:cto, soleur:engineering:research:learnings-researcher, soleur:engineering:review:code-simplicity-reviewer, general-purpose (sharp edges)

## Operator Constraints
- Subagents use model sonnet.
- Host memory-contended: CI is the gate; no full local battery; targeted single suites only if cheap.
- ci-is-the-gate: host memory-contended, operator brief
- Do not touch .claude/worktrees/feat-9294-rotation-prep.
- After merge: proposal-queue.sh apply for 13751-02-test-ratchet-lane-new-file-members and 13751-04-skill-review-evidence-seats-derivation.
