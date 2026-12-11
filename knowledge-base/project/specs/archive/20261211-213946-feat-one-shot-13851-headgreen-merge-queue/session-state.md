# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13851-headgreen-merge-queue/knowledge-base/project/plans/2026-12-11-ci-evaluate-merge-queue-headgreen-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13851-headgreen-merge-queue-20261211T200957Z
- cto_spawns: 1
- clo_spawns: 1

### Errors
None

### Decisions
- Declined flipping `grouping_strategy` to `HEADGREEN` (CTO + CLO rulings): GitHub docs state merge limits do not combine `merge_group` builds (`HEADGREEN` is inert at `max_entries_to_build=1`), and `ci-parked-hold.sh` / `ci-kb-archive-gate.sh` do not enumerate shallower members.
- Hardening Guard-2 (`_mq_guard2` in `tests/scripts/test-audit-ruleset-bypass.sh`) to safety-pin `grouping_strategy == "ALLGREEN"` with parity-preserved mutation row `T-mq-1.m16`.
- Updating `infra/github/ruleset-ci-required.tf` (comment only), `infra/github/README.md`, `ADR-270`, and `ADR-032`; keeping `#12269` strictly separate.
- CLO confirmed `#11678`/`#11681` CLA enumeration already covers `HEADGREEN` and no `docs/legal/**` or `2026-08-17-clo-ruling` edit is needed on decline.

### Components Invoked
- `soleur:go` -> `soleur:one-shot`
- `soleur:legal:clo` (formal CLA + compliance assessment)
- `soleur:engineering:cto` (binding technical ruling, Items 1-3)

## Operator Constraints
- Skip any candidate issue with open PR, sibling worktree/lease, or file overlap (`#13881` skipped due to open READY PR `#13763`; `#12885` skipped due to PR `#13920`).
- Run targeted suites / `scripts/pre-push-ratchet-lane.sh` rather than contending on a full-gate run if `--capacity` shows a sibling gate in flight.
- Ensure commits use CLA-signed identity `Jean Deruelle <jean.deruelle@jikigai.com>`.
