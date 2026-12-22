# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-22-feat-factory-runner-stg-heartbeat-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14504-factory-runner-heartbeat-20261222T101611Z
- cto_spawns=1 (pipeline-level; fix round 2 arm-guard evidence bar; planning-phase CTO rulings recorded in decision-challenges.md)

### Errors

- Plan-prose write guard blocked two writes; reworded, no opt-out.
- gh run view --log hit HTTP 403 rate limit; fell back to declared-vs-live heartbeat count (22 each).
- technical-ruling-gate initially failed on 3 decision-challenges rows; fixed, passes 16 rows.
- test-all.sh --print-selection killed at 300 s; rerun completed in 765 s.
- terraform-target-parity.test.ts baseline: 2 per-test timeouts (B10, M15d) at 5000 ms under local load, unchanged tree.

### Decisions

- R1: arming external-probe, exempt_reason names the foreign-root route (CTO agent).
- R2: feeder kind none, tracking_issue 14504; no third evidence arm (CTO re-ruling at plan review).
- R5: no ADR-117 amendment and no C4 edit.
- Guard 1 trimmed to name match plus born-paused, RS_MIN_CASES 262 to 264; Guard 2 (not on arm list) kept.
- A3 follow-up lives in the 14504 issue body as an unticked item plus one runbook section 3.4 line; PR body uses Ref 14504.

### Components Invoked

- soleur:plan, soleur:plan-review, soleur:deepen-plan; CTO, repo-research, learnings, functional-discovery, typescript and simplicity reviewers, terraform-architect.

## Operator Constraints

- constraint: Never run terraform apply, never plan against real state, never create Hetzner resources, never read Doppler secrets. Validate offline only (terraform init -backend=false / validate).
- constraint: A Doppler probe uses an invalid token (dp.st.invalid...) against a non-existent name, never an empty token.
- constraint: Review seats make no live credentialed probes and run no gh, doppler or ssh.
- constraint: The 14503 operator holds stand. This PR prepares only and discharges nothing.
