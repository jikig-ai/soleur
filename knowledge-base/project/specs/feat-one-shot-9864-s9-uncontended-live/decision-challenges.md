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
| T6 Stage-0 Spike S9 (`#9864`) Phase-B uncontended live capture (`s9-local-ext4-uncontended`, SHA-256 `e7601a39...`, `loadavg 3.94->3.97`): Branch B `bun 1.5.0` ratio-only denominator edge case (`9.4x` vs `<= 5.0x` on `23.55 ms` native NVMe denominator, `221.38 ms` sandbox p95, `0` `SIGABRT`/`ENOSYS`) while `gitClone` (`3.3x`/`153.07 ms`), `gitWorkingTreeCycle` (`5.61x`/`135.65 ms`), `S9-1`/`S9-2`/`S9-4`/hardened `S9-5`/`S9-7` all pass verbatim | technical | Ruled by CTO agent, 2026-12-30: Discharge Stage-0 Spike S9 (`#9864`) via append-only CTO Ruling T6 (`Closes #9864` in PR `#15041`), adopting Candidate 3 cold-claim direct LUKS bind for Stage 1 and Candidate 4 `git-data` one-time host hydration + cold-claim for Stage 3 (subject to `ADR-068`/`ADR-119`/`ADR-338` prerequisites), keeping `S9_THRESHOLDS` unmodified, preserving verbatim `5/7` pre-run evaluator output, keeping `requires_cpx32_verification = true` and `ADR-355` at `status: proposed`, and shipping the 2-file quarantined caveat-schema bugfix (`attach-candidates-bench.ts` + `runsc-pin-and-bench.test.ts`) in the same PR - Satisfies CTO T5 clause 2 on uncontended `ext4` (`bun` `221.38 ms` is `45.2x` under `10,000 ms` ceiling and `9.0x` under T5 `2,000 ms` ceiling; `9.4x` ratio is a `23.55 ms` native NVMe denominator artifact vs `~197.83 ms` gVisor `systrap` startup floor), all attach/security gates (`S9-1`/`S9-2`/`S9-4`/hardened `S9-5`/`S9-7`) pass decisively, and `cpx32` target-host parity stays fail-closed via `requires_cpx32_verification = true` and open `#9854`/`#9844`/`#9859`. Dissent: `gitWorkingTreeCycle` (`5.61x` vs `6.0x`) has a tight `6.5%` margin and `run-cpx32-bundled.mjs` does not yet exercise `bun 1.5.0` or `gitWorkingTreeCycle`, so `cpx32` target verification remains mandatory before `ADR-355` exits `proposed` or Stage 1 reaches GA; future Stage-1/2 benchmarks should pair multi-second workloads with absolute latency budgets rather than sub-50 ms native denominators. |

## Conditional Runtime Gate (Phase 2 — Work Phase Only)

If live uncontended execution (`s9-local-ext4-uncontended`) enters **Branch B** (`bun`-ratio-only denominator edge case) or **Branch C** (any other uncontended failure), `soleur:work` spawns `soleur:engineering:cto` (`Rule on this technical question. Do NOT use AskUserQuestion.`) with the verbatim `s9.warmpool.v1` JSON metrics and appends a binding `T6` row (Class `technical`, Ruling `Ruled by CTO agent, YYYY-MM-DD: <decision> - <rationale>`) directly inside the `## Decision Classes` table above with no blank line separating it from the preceding row and no unescaped pipe characters.
