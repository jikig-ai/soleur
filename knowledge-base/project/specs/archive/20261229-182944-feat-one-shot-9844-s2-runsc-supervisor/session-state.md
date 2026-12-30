# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9844-s2-runsc-supervisor/knowledge-base/project/plans/2026-12-29-chore-s2-runsc-supervisor-cgroups-workspace-bind-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-9844-s2-runsc-supervisor-20261229T102635Z

### Errors
None

### Decisions
- CTO T1: Direct pinned runsc release-20261226.0 inside per-session ADR-161 systemd transient scopes behind SandboxRuntimeBackend seam with python3 kernel SO_PEERCRED and domain-separated raw-byte Ed25519 single-use launch claims.
- CTO T2: Stage-1 co-located 8-GiB cpx32 cgroup defaults (768M/1024M/0/256/stop + OCI RLIMIT_NPROC=256), isolated user-bus soleur-s2-sandboxes.slice locally, 4 ext4 arms + overlay2=all:memory informational, #9767 workspace-root-only bind confinement.
- CTO T3: Lock S2-1..S2-8 verbatim in ADR-355 (status: proposed); Phase A 6/6 yields PHASE-A PASS (PENDING PHASE-B CPX32 CONFORMANCE) and keeps #9844 open.
- CTO T4: Option A two-PR split: PR 1 ($0.00, quarantined under test/s2-runsc-supervisor-spike/, Ref #9844) ships supervisor spike + run-s2-cpx32-conformance.ts + ADR-355 criteria + Phase A results; PR 2 ships zero-SSH Terraform root + CI workflow after operator spend authorization O1.

### Components Invoked
soleur:plan, soleur:deepen-plan, soleur:gdpr-gate, soleur:typescript-node, soleur:nextjs-react, CTO (T1-T4), COO, CFO, CLO, CPO, SpecFlow, Scoped Advisor, Sharp Edges Verifier, Architecture/Security/Perf Plan Reviewer, Simplicity/TS Plan Reviewer, Deepen-Plan Realism Auditor

## Operator Constraints

- constraint: Note cpx32 provisioning requires explicit operator spend authorization per ADR-355 Cost Preview.
- ci-is-the-gate: can we rely on Ci as the machine as contended
