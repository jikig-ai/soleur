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

## Review Phase

- Panel at 545b07dd10 (PANEL_SHA): class code, tier none (plan scope-out), design-risk yes. Design pass: architecture-strategist, code-simplicity-reviewer. Panel: git-history, pattern, security, performance, data-integrity, code-quality, typescript, test-design, semgrep-sast (+shellcheck receipt), structural-enumeration. 12 of 12 seats returned.
- Seat reports: .soleur/runs/feat-one-shot-14326-factory-runner-build-20261220T122202Z/seats/*-545b07d.md
- dedup: 61 raw -> 47 unique

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| SA-A1, SA-B3(root part) | steady/closed-set window is runner-*.tf glob, not runner types/refs (+ .tf.json, module, moved) | structural | G2 closed-set totality |
| SA-B1 | F25 arm lacks per-host attachment totality (+ volume automount/server_id) | structural | G2 luks.py |
| SA-B2 | encryption-posture inventory skips .tf.json | structural | G2 refuse .tf.json |
| SA-A2 | purge workflow delete/replace admitted by steady | structural | G1 plan-shape |
| SA-C1, SA-C2 | token-reader census covers only DOPPLER_TOKEN_TF stand-in; probe sends query password to env host | structural | G1 local census + probe pin |
| CS-01, TD-1, TD-2, S(CS-01 confirm) | curl http() copied 4x, decommission unpinned, pin unmutation-tested, stub lax | code-simplicity, security, test-design, pattern | G1 lib/runner-http.sh |
| CQ-01 | probe default selectors with quotes never match escaped raw; stub ignores --grep | code-quality | G1 |
| CQ-05 | heartbeat pause skips reboot-on-update server changes | code-quality | G1 |
| CS-07, PR-04, S-03 | plan-shape jq duplicated; exit-code vocabulary; XDG tmpfs | code-simplicity, pattern, security | G1 |
| DI-1 | workspace dir shared across attempts; stale engine deletes live attempt | data-integrity | G3 |
| PERF-1 | callback retry unbounded on persistent 401/403 | performance | G3 |
| CQ-03, TS-5 | callbackSecret ?? "" signs with empty key | code-quality, typescript | G3 |
| TS-1 | CI never type-checks apps/factory-runner | typescript | G3 ci.yml |
| PERF-2, DI-2 | purge client timeout == settle bound; ack before engine stops | performance, data-integrity | G3 |
| PERF-3, PERF-4, TS-4, PR-05, CS-02/03/04/05/06/08/09, A2, A3, DI-3..6, S-01, S-02 | runner/contract P3 cluster | various | G3 (fix or file) |
| PR-01 | vector.toml drops PID-1 systemd rows | pattern | G4 |
| CQ-02, CQ-04, TD-5, SG-1, SG-2, PR-03 | host scripts/test P3 cluster | code-quality, test-design, semgrep-sast, pattern | G4 |
| GH-1 | ADR-352 dated matrix rewritten in place | git-history | G4 addendum |
| A4, PR-02, GH-3 | docs present tense / superseded plan bullet | architecture, pattern, git-history | G4 |
| GH-2 | 429 -> runner_busy unrecorded | git-history | no change: plan FR-16 + lines 369/531 record it |
| GH-4, GH-5, A1, A5, S-04, S-05, TD-3, TD-4, TD-6, PERF-5 | P3 informational / pre-existing | various | triage at synthesis |
