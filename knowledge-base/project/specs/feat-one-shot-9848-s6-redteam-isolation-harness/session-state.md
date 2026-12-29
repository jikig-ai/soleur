# Session State

## Plan Phase
- Plan file: `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9848-s6-redteam-isolation-harness/knowledge-base/project/plans/2026-12-29-chore-s6-two-tenant-redteam-isolation-harness-plan.md`
- Status: complete

### Errors
None

### Decisions
- CTO T0: Execute S6 (`#9848`) now at `$0.00` locally; defer S0 (`#9859`) Arms A/B to bundle with spend-gated S2 (`#9844`).
- CTO T1: Lock `S6-1..S6-8` pre-run criteria into `ADR-355` before running S6.
- CTO T2: Identical probe payload across `in-process` (`MUST_FAIL`), `runsc` (`MUST_PASS`), and `bwrap` (`PASS_WITH_EXPLICIT_SHARED_KERNEL_RESIDUALS`).
- CTO T3: Live `.claude/settings.json`/`.git`/device-node/inner-`bwrap` probes in `S6-5`; parked Kata VM-escape contract (`skipped_arm_parked_cto_r1`) in `S6-7`.
- CTO T4: Reuse S5 strictly via `run-s5-live.ts` CLI/JSON seam (`s5.egress.v1`), zero cross-spike TS imports; narrow `*.test.ts`-only allowlist for `server/stream-replay-buffer.ts`.
- CTO T5: Two-tier Stage-1 merge-gate CI wiring plan (Tier A offline Vitest `< 15 s` + Tier B path-gated `ubuntu-24.04` rootless `runsc`+`bwrap` job with `S6_LIVE_REQUIRED=1`).

### Components Invoked
- `soleur:go` -> `soleur:one-shot`
- `soleur:engineering:cto` (Rule interface — `T0..T5`)

## Operator Constraints
- `$0.00` live cash spend; do NOT provision cloud/bare-metal VMs or spend money without explicit operator spend authorization.
- Keep `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `FLAG_CREDENTIAL_BROKER=0`.
- Do NOT edit frozen Stage-3 legal files (`TC_VERSION = "2.6.2"`) or `opencode-stage3-wbs-v2.5.md`.
- Keep `ADR-355` `status: proposed` until Stage-0 spikes conclude.
- Keep `#9773`/`#9842`/`#9854`/`#14404` OPEN (`Ref` only); close `#9848` only.
