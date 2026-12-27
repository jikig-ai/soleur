# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9847-s5-netns-egress-probes/knowledge-base/project/plans/2026-12-27-chore-s5-netns-egress-probes-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-9847-s5-netns-egress-probes-20261227T204713Z

### Errors
None

### Decisions
- T1 (Ruled by CTO agent, 2026-12-27): Locked 8 explicit binary/numeric pre-run pass/fail criteria (S5-1 to S5-8) in ADR-355 across both runsc and bwrap with host-side positive decoy controls and offline deterministic CI unit tests.
- T2 (Ruled by CTO agent, 2026-12-27): Selected zero-network sandbox (runsc --network=none --host-uds=open; bwrap --unshare-net + single UDS bind) + single bind-mounted host UDS Egress Policy Proxy enforcing IPv4+IPv6 egress-deny-cidrs.txt post-DNS + host cron-egress-nftables.sh belt-and-braces; Cilium toFQDNs conditional on Arm B; rejected coder/boundary, OpenShell, and OpenSandbox sidecar.
- T3 (Ruled by CTO agent, 2026-12-27): Adopted two-tier proxy TLS inspection boundary (Tier-1 Name-Constrained MITM CONNECT===SNI===Host + L7 repo/path policy; Tier-2 strict pre-dial CONNECT===SNI transparent tunnel with explicit T4 residual disclosure).
- T4 (Ruled by CTO agent, 2026-12-27): Minimal conflict-isolated ADR-355 edit (Spike S5 pre-run criteria + single S5 status row, status: proposed preserved) plus full results report in knowledge-base/project/s5-netns-egress-probe-results.md.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:typescript-node, soleur:engineering:cto, soleur:product:spec-flow-analyzer, research

## Operator Constraints

- constraint: Zero live cash spent to date; do not provision cloud or bare-metal VMs or spend money without explicit operator spend authorization.
- constraint: Keep FLAG_OPENCODE_OPENROUTER_BYOK=0, FLAG_OPENCODE_ENGINE=0, FLAG_CREDENTIAL_BROKER=0.
- constraint: Do not edit frozen Stage-3 legal files (TC_VERSION = 2.6.2) or opencode-stage3-wbs-v2.5.md.
- constraint: Keep ADR-355 status proposed until Stage-0 spikes conclude; keep #9773, #9842, #9854, #14404 OPEN (Ref only).
- constraint: Do not touch S3 (#9845) files while PR #14795 is open in parallel.
