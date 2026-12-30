# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9844-9859-s2-s0-cpx32/knowledge-base/project/plans/2026-12-29-feat-stage0-cpx32-s2-s0-conformance-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-9844-9859-s2-s0-cpx32-20261229T201155Z
- cto_spawns: 1

### Errors
None

### Decisions
- T1 (CTO Ruling, standalone IaC root & 11-surface CI wiring): Place disposable cpx32/hel1/ubuntu-26.04 root at infra/stage0-cpx32-conformance/ (disjoint R2 key stage0-cpx32-conformance/terraform.tfstate, .pr-plan-skip, 4-managed + 1-data closed resource set, $5.00 USD NTE / <=4h cap), manual AP-024 .github/workflows/stage0-cpx32-conformance.yml, fail-closed scripts/stage0-cpx32-conformance-plan-shape.sh, and update all 11 CI registries.
- T2 (CTO Ruling, S0 pre-run numeric criteria & TCO rule): Lock symmetric S0-1..S0-6 thresholds and deterministic 12-month TCO decision formula (8 GiB cpx32 + projected 32 GiB Stage-2 density) in ADR-355 (status: proposed).
- T3 (CTO Ruling, 5-stage sequential VM order & supply-chain pins): Minimal <8 KiB cloud-init.sh cloning pinned repo_commit_sha from public jikig-ai/soleur and pre-exec SHA-256 verifying all 4 upstream binaries, executing Stages 1-4 cleanly before installing k3s in Stage 5, streaming redacted JSON checkpoints to Better Stack Logs via curl -K - stdin.
- T4 (CTO Ruling, sibling-PR isolation & budget ledger lifecycle): Keep PR #14954 100% file-disjoint from open sibling PR #14923 via apps/web-platform/test/s0-cpx32-conformance-spike/, add one 0.00 approved-not-billing row in expenses.md, keep all tracking issues OPEN (Ref only), and gate live main-only workflow_dispatch post-merge.

### Components Invoked
- soleur:plan
- soleur:deepen-plan
- soleur:engineering:cto
- research (Learnings Researcher)
- technical-ruling-gate.sh
- lint-guard-contract.py
- lint-infra-no-human-steps.py
- probe-verb-gate.sh
- c4-count-parity.test.sh
- collision-precheck.sh

## Operator Constraints

- constraint: Do NOT provision any cloud or bare-metal VM or incur spend without explicit operator spend authorization. Operator authorized approve bundled in session at 2026-12-29T20:06:31Z up to 5.00 USD hard cap, with zero live spend during this PR.
- constraint: Keep FLAG_OPENCODE_OPENROUTER_BYOK=0, FLAG_OPENCODE_ENGINE=0, FLAG_CREDENTIAL_BROKER=0.
- constraint: Do NOT edit frozen Stage-3 legal files TC_VERSION 2.6.2 or opencode-stage3-wbs-v2.5.md.
- constraint: Keep ADR-355 at status proposed until all Stage-0 spikes conclude.
- constraint: Keep 9773, 9842, 9844, 9854, 9859, 14404, 14941 OPEN Ref only.
