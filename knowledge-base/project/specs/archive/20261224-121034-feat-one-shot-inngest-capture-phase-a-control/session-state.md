# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-inngest-capture-phase-a-control/knowledge-base/project/plans/2026-12-24-fix-inngest-capture-phase-a-control-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-inngest-capture-phase-a-control-20261224T095938Z
- cto_spawns: 1

### Errors
None

### Decisions
- CTO Item 1 (Option 1C): Remove `systemd_path_check` from `phase-a)` and make `phase-a)`'s `'Failed to start'` check violation-only (`viol` if `> 0`, informational deferral `note` when `0` — never `ok`/`PASS:`), pinned negatively in `.test.sh`.
- CTO Item 2 (Option 2B): Bind `phase-b)` `systemd_path_check` to `--since`-bounded `"$HOST_ROWS"`, delete obsolete `CONTROL_SQL`/`fetch_control_rows`, flip `.test.sh` arm (d) to reject stale pre-`--since` control rows, and retain `--window`-only coverage.
- CTO Item 3 (Option 3A): Keep PR `#14633` strictly scoped to `scripts/followthroughs/inngest-provision-rehearsal-capture.{sh,test.sh}` (+ pipeline KB/spec artifacts) and track the two verified latent Phase-B live blockers in a follow-up GitHub issue before dispatching the next live `#13777` rehearsal.
- Hardened test suite: move `#9963` positive-control & 5-class forgery battery to `phase-b`, harden `r-ctrlforge.json` Python round-trip guard wired to `pass`/`fail`, add `post-reboot` arm (e) with pre-reboot stale control rejection + `awk` ordering pins, preserve `fixture-relative-assert` `SITES=2`.

### Components Invoked
- `soleur:plan`
- `soleur:deepen-plan`
- `soleur:product:spec-flow-analyzer`
- `soleur:engineering:review:code-simplicity-reviewer`
- `soleur:engineering:review:architecture-strategist`
- `soleur:engineering:review:observability-coverage-reviewer`
- `soleur:engineering:review:test-design-reviewer`
- `soleur:engineering:review:security-sentinel`
- `soleur:engineering:cto`

## Operator Constraints
- Standing constraint (from Epic `#13780` resume brief): always set `PU_TIERB=0` for any local run of `cloud-init-inngest-provision-unit.test.sh`.
- Each live cloud rehearsal or host replace requires explicit per-command operator authorization naming the exact command (`hr-menu-option-ack-not-prod-write-auth`).
- PR `#14633` uses `Ref #13777, Ref #9175, Ref #9963` (never `Closes #13777`).
