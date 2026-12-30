# Decision Challenges — Stage-0 Spike S9 Phase-B Uncontended Live Verification (`#9864`)

- **Branch:** `feat-one-shot-9864-s9-uncontended-live`
- **Issue:** `#9864` (Epic `#9842`, Tracking ADR `#9854` OPEN, `ADR-355` `status: proposed`)
- **Date:** `2026-12-30`
- **Brand-Survival Threshold:** `none` (2-file `knowledge-base/` verification & append-only documentation PR; zero production runtime, infra, UI, or legal-doc mutations; Phase-A Threat `T10` controls remain untouched and re-verified live)

## Carry-Forward Baseline (Settled in Phase A, PR `#14991`)

- **CTO Rulings `T1`–`T5` (`2026-12-30`):** Archived in `knowledge-base/project/specs/archive/20261230-143533-feat-one-shot-9864-s9-warm-pool-luks-attach/decision-challenges.md`. Already settled the locked `S9-1`–`S9-7` thresholds, `$0.00` local dm-crypt `ext4` scope, dual Stage-1/Stage-3 Candidate 4 evaluation, `requires_cpx32_verification` parity flag, and Phase-B uncontended discharge contract (`1-min loadavg < 8.0`, plus append-only CTO ratio ruling if `bun` ratio alone exceeds `5.0x` on a `~130–220 ms` native denominator).
- **Hetzner Cloud EU `cpx32` `$5.00` Spend Hold (`O1` / `#14941`):** Remains OPEN and untouched in this PR (already tracked by open issue `#14941`); this PR executes the `$0.00` local uncontended verification per CTO Ruling `T5` with zero cloud spend.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| TASTE-1 Phase-1 pre-flight substrate checks (`runsc`/`gvisor_sentry`/`ext4`/`bun`) vs. relying solely on `run-s9-live.ts` internal guards (plan-review S-1: kept cheap pre-flight + Vitest cache pre-warm) | taste |  |
| TASTE-2 Keeping `plugins/soleur/test/c4-count-parity.test.sh` in Phase 4 / AC-7 vs. omitting as already verified in planning (plan-review S-2: kept `< 1 s` verification) | taste |  |
| TASTE-3 Keeping Branch B `bun.sandboxP95Ms <= 2_000 ms` ceiling (verbatim CTO Ruling `T5` clause 2) while routing `2,000–10,000 ms` to CTO `T6` under Branch C (CTO DevEx #2) | taste |  |
| TASTE-4 Classifying this 2-file `knowledge-base/` Phase-B verification PR as `brand_survival_threshold: none` (carrying forward Phase-A's `single-user incident` Threat `T10` controls unmodified) | taste |  |

## Conditional Runtime Gate (Phase 2 — Work Phase Only)

If live uncontended execution (`s9-local-ext4-uncontended`) enters **Branch B** (`bun`-ratio-only denominator edge case) or **Branch C** (any other uncontended failure), `soleur:work` spawns `soleur:engineering:cto` (`Rule on this technical question. Do NOT use AskUserQuestion.`) with the verbatim `s9.warmpool.v1` JSON metrics and appends a binding `T6` row (Class `technical`, Ruling `Ruled by CTO agent, YYYY-MM-DD: <decision> - <rationale>`) directly inside the `## Decision Classes` table above with no blank line separating it from the preceding row and no unescaped pipe characters.
