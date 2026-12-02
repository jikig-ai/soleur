# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-02-feat-bastion-host-kernel-marker-own-logs-source-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13157-bastion-kernel-marker-20261202T135114Z

### Errors
- Two text-anchored edits missed (no write), re-run after re-reading.
- Hook blocked an unredirected Doppler bulk-upload command in plan text; plan now requires /dev/null plus a names-only confirmation.
- Issue-filing hook refused gh issue create twice; third filed as #13383.
- PAT-token check false positive on var.bastion_betterstack_logs_token (noted on #8127).

### Decisions
- K1: new Better Stack sources need a new SQL query connection; fourth bootstrap stage `connection` with its own typed go; merge gate requires `verify` reporting `connection ok`.
- K3: Terraform check refuses compressed user_data over 32,768 bytes or a missing cloud-config header (nonsensitive() in the message); Inngest twin filed as #13383.
- D1: no parallel bastion for A; heartbeat stays armed through the replace; pre-dispatch check that no infra apply run is queued or in progress.
- K7/N1-N4: optional Logs egress set may empty on DNS failure; mandatory sets unchanged; no forced IPv4 or retry.
- All rulings recorded as CTO-agent rows in decision-challenges.md.
- Out-of-scope file accepted: plugins/soleur/test/preflight-discoverability-test.test.ts baseline 104->105, mechanically required by the plan's credentials_required probe.

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto, functional-discovery, dhh/kieran/code-simplicity reviewers, security-sentinel, terraform-architect, learnings-researcher, soleur:operations:coo, general-purpose agents.

## Operator Constraints

- constraint: Never SSH; never read a live secret or doppler.json; never git stash.
- constraint: No production dispatch or write without the owner's typed go naming the exact command (confirm=<TOKEN>@<sha> for the bastion).
- constraint: Do not touch PRs 13154 or 13169; Ref (never Closes) #12867, #9421, #12008.
- constraint: Keep the PR draft; merge waits on D5 (arming_pending gone, #13113 closed) and monitor paused=false status=up.
- ci-is-the-gate: shall we rely on CI in stead?
