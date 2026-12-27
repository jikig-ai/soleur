# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9773-opencode-runsc-gate/knowledge-base/project/plans/2026-12-27-chore-opencode-v251-runsc-verification-gate-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-9773-opencode-runsc-gate-20261227T083114Z
- cto_spawns: 1

### Errors
None

### Decisions
- Ruled by CTO agent, 2026-12-27 (Item R1): Select gVisor runsc systrap --directfs=true on Hetzner Cloud as the primary Stage-1 runtime substrate via explicit ADR-355 threshold amendment (S1a-2 <= 6.0x AND p95 <= 2,000 ms; S1a-6 p50 <= 5 ms AND total p95 <= 50 ms AND delta p95 <= 40 ms; --directfs=false permanently ineligible; status: proposed retained), held behind mandatory $0.00 OpenCode v2.5.1-in-runsc binary gate.
- Ruled by CTO agent, 2026-12-27 (Item R2): Execute the $0.00 OpenCode v2.5.1 exact-image-in-runsc verification spike plus ADR-355 CTO ratio amendment PR next before S3/S5.
- Probed locally cached ghcr.io/jikig-ai/soleur-web-platform:v0.478.7 to ground exact binary/plugin SHA-256 digests, native opencode.json schema, OpenAI-compatible SSE protocol, and block-backed XDG_DATA_HOME SQLite path.
- Preserved historical evaluateS1aResults untouched and added separate evaluateS1aAmendedResults.

### Components Invoked
- soleur:engineering:cto
- soleur:plan
- soleur:deepen-plan
- plugins/soleur/scripts/collision-precheck.sh
- scripts/lint-guard-contract.py
- scripts/lint-infra-no-human-steps.py
- plugins/soleur/skills/preflight/scripts/probe-verb-gate.sh

## Operator Constraints

- constraint: Do not spend money or provision bare metal until explicitly confirmed.
- constraint: Keep FLAG_OPENCODE_OPENROUTER_BYOK=0, FLAG_OPENCODE_ENGINE=0, FLAG_CREDENTIAL_BROKER=0, frozen Stage-3 legal files TC_VERSION 2.6.2, and opencode-stage3-wbs-v2.5.md untouched.
- constraint: Use Ref #9773, Ref #9842, Ref #9854, Ref #14404 only.
