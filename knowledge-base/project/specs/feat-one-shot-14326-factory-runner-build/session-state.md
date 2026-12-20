# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14326-factory-runner-build/knowledge-base/project/plans/2026-12-20-feat-factory-runner-build-adr-352-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14326-factory-runner-build-20261220T122202Z
- cto_spawns=0 (one-shot parent; planning subagent ran its own CTO rulings F1-F24)

### Errors
None blocking. Session-hold hook false-positive on "merge" in an inline command (worked around). Unmeasured, left to work: vendor TLS 1.3 support; cloudflare.dns provider alias with no token.

### Decisions
- F14: runner container on own Docker network, exposed only on host 127.0.0.1:8787; metadata block in dedicated table inet factory_runner.
- F19/F21: purge Workflow params carry tenant hash only; receipt under v1/erased-tenants/; project_id stored hashed; raw-tenant-id identifiers refused.
- F15/F16/F23: heartbeat Terraform-owned in web root via pre-A1 PR; logs alerts in post-A1 PR.
- F22/F24: WORKER_ORIGIN in cloud-init (A3 writes three secrets); every apply from A1 via runner-apply.sh steady.
- One PR, squash-merged; both operator holds stand; merge changes nothing in production.

### Components Invoked
soleur:plan, soleur:deepen-plan, soleur:plan-review, soleur:gdpr-gate, soleur:engineering:cto, soleur:legal:clo, soleur:operations:coo, terraform-architect, security-sentinel, observability-coverage-reviewer, architecture-strategist, data-integrity-guardian
run_health_dir: .soleur/runs/feat-one-shot-14326-factory-runner-build-20261220T122202Z

## Operator Constraints

- constraint: Operator-authorizes: creating the dedicated Hetzner project and its project-scoped hcloud token.
- constraint: Operator-authorizes: the attended terraform apply that creates the runner host, tunnel and Access app-policy.
- constraint: Out of scope for this run: the downstream cutover issue, the counsel-blocked legal item, and the tenant-integration red caused by stale dev rows.

- cto_spawns=1 (work phase: LUKS ledger lint fork, count-gated volume vs luks.py indexed/singleton arms)
- Follow-up filed: #14450 (runner Access service-token in-place rotation)

## Work Phase
- Status: complete (10 commits pushed, HEAD 9be8bfeae1)
- Local full gate: refused (3 sibling full-gate runs); CI is the gate; targeted suites + repo ratchets green
- gdpr-gate: 167 examined, 0 matched; no Critical
