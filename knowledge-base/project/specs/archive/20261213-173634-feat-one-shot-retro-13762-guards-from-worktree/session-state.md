# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-11-chore-apply-keyward-slice-b-retro-ready-guards-and-lane-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-retro-13762-guards-from-worktree-20261211T112630Z

### Errors
- Edit-script text mismatches (re-run, nothing written on failure); a pgrep self-match hook block (rewrote to /proc cmdline); decision log class and pipe fixes; research subagent created and removed /data/git-repositories/tmp/nope.

### Decisions
- CTO split: proposals 1-11 on this PR; proposal 12 (unpushed-commits hook) ships as its own PR from origin/main.
- Ready guards run through new scripts/ready-repo-scanning-guards.sh from the worktree; shared plugin-root header untouched.
- Workflow-consumer selector with census registry; lane member workflow-consumers; selector cap 12.
- Lane UNMEASURED (exit 3) when only timeouts under load; one retry with raised limits; ready needs PASS.
- Seat brief Run discipline item; SKIPPABLE lists every remaining pre-ready obligation.

### Components Invoked
- soleur:plan, soleur:deepen-plan, repo-research-analyst, learnings-researcher, cto, architecture-strategist, code-simplicity-reviewer, test-design-reviewer

### Review dedup ledger (escalated fix round, 2026-12-13)

- Panel snapshot db55d4870f; escalated class panel at 4fcb739975 (10 seats, findings in `.soleur/runs/feat-one-shot-retro-13762-guards-from-worktree-20261211T112630Z/seats/*-esc-4fcb739.md`).
- Fixed: SIMP-E1 (P1), TD-E1, TD-E2/PAT-7, AN-ESC-1, SEC-E1 (P2), lint-bot-statuses glob, PAT-1/ARCH-E6, PAT-2, AN-ESC-2/CQ-E5, ARCH-E4, PAT-6, GH-1 (via TD-E1), W5 fixture.
- Structural seat (26990a32be): SE-E1 (P1) fixed; SE-E2..E5 -> #14072.
- Deferred: P3 residuals -> #14072. Dissent SIMP-E5 -> CTO upheld FR1-F1/FR1-V (decision-challenges ESC-D2).
- History: 7 commits authored `a <a@b>` (polluted global git config) were re-authored by an identity-only rewrite on 2026-12-11; trees unchanged.

## Operator Constraints

- constraint: never read admin-full.key, admin-lock.key or age-identity.txt, no secrets via bang or chat, deploy window arm ack-recovery are operator-typed only, no test reads KEYWARD_HOME or the keyward config dir, keys generated per run in a tmp dir, run guards with CLAUDE_PLUGIN_ROOT set to the worktree plugin dir, if the host is under heavy load, rely on CI for the full battery but still run the ratchet lane.
- ci-is-the-gate: if the host is under heavy load, rely on CI for the full battery but still run the ratchet lane
