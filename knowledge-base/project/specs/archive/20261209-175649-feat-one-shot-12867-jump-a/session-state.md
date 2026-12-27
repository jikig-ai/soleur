# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-07-feat-jump-holder-role-map-and-generator-j-a-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-12867-jump-a-20261207T160016Z

### Errors
- collision-precheck.sh 12867 exited 10: this PR #13684, J-log PR #13671 (overlaps bastion.tf, model.c4, ledger, ADR-327, terraform-target-parity.test.ts; second to merge rebases), an unrelated test-all.sh run. No duplicate.
- Environment switched the subagent CWD twice; absolute worktree paths used, nothing written elsewhere.
- Network-outage deep-dive subagent stalled at 600 s; checks run inline.
- Plan defects found and fixed before commit: holder regex never matched, bad bastion_pin_path default, pin check broke tftest runs, nonexistent runner path, unregistered suites, stricthostkeychecking yes vs ssh -G true.

### Decisions
- Ruled by CTO agent, 2026-12-07 (R1, R2): holder target is an alias of Host jump (no self-hop); probe via-web-2 arm moves to J-b.
- Ruled by CTO agent, 2026-12-07 (R4, R10): CI-key rotation gate on the saved plan before every apply of apps/web-platform/infra; bastion replace route refuses plans deleting or creating the bastion host key.
- Ruled by CTO agent, 2026-12-07 (R12): var.jump_holder stays a variable; a precondition refuses values differing from the committed default.
- Ruled by CTO agent, 2026-12-07 (R8, R9, R11): git-data key and pin are bridge inputs; no-raw-dial check is a second arm of test-no-tofu-ssh.sh; the red PR plan before pin capture is the hold.
- Deepen rows: jump listener stays on port 2222; probe gets git-data pin only; probe has no protected environment (own issue at ship).

### Components Invoked
- soleur:plan, soleur:deepen-plan; soleur:engineering:cto; plan-review panel; terraform-architect; security-sentinel.

## Operator Constraints

- constraint: Scope plan plus code plus tests plus DRAFT PR only, never mark ready, merge, or dispatch any workflow.
- constraint: Ref 12867, never Closes.
- constraint: No SSH, no git stash, no doppler or live credentialed probes, run suites detached and read exit-code files.
- constraint: Do not touch the ci.yml bubblewrap socat step, the inngest host-replace window, PR 13653, or .mcp.json in the bare root.
