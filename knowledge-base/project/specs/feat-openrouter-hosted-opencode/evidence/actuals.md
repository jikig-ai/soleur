---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
ledger_mode: append-only
created: 2026-12-22
wbs_ref: knowledge-base/project/specs/feat-openrouter-hosted-opencode/wbs-estimate.md
---

# Estimated vs. Actual Effort Ledger — OpenRouter Hosted OpenCode

> **Append-only governance (`wbs-estimate.md` / CTO T25 / CFO WBS v2.3):** This ledger is created as a clean shell in Stage-1 PR B with zero fabricated values. Every completed hour/elapsed window is assigned to exactly one package-phase-window destination. Low-confidence allowances (`W02`, `W05`, `W22`) and provisional rows are never summed into a headline total. Corrections are appended, never overwritten.

## §PR B — Stage-1 Flag-Off Synthetic Qualification (`W01`–`W06` + `T46`)

| Package | WBS v2.3 Baseline | Status | Started (UTC) | Completed (UTC) | Measured Actual | Variance & Calibration Notes | Evidence Anchor |
|---|---|---|---|---|---|---|---|
| W01 | 1.5–3.0d (provisional-quantity-based; CFO Stage-1 accepted) | Completed (PR B) | 2026-12-22T10:10Z | 2026-12-22T10:12Z | ~0.03d (2m elapsed agent implementation + RED/GREEN/constraint-gate pass; `$0.00` external spend) | Below provisional human-day range; clean pure-leaf `rolloutHidden` (`T46`), `POST /api/services` fail-closed write-gate, and `opencode-broker-decoy.ts` with zero migrations or W42. TDD caught an over-broad edit in `DELETE /api/services` immediately on first GREEN run. Recalibrate PR C conservatively — PR B had zero DB/IPC/container/live-sandbox friction. | `apps/web-platform/lib/types.ts`, `server/providers.ts`, `components/settings/connected-services-content.tsx`, `app/api/services/route.ts`, `server/opencode-broker-decoy.ts`; 6 suites / 63 tests green + `constraint-gates.sh` exit 0 |
| W02 | 1–3d (CFO low-confidence allowance only; never summed) | Completed (PR B) | 2026-12-22T10:12Z | 2026-12-22T10:14Z | ~0.03d (2m elapsed agent implementation + RED/GREEN; `$0.00` external spend) | Putting `LEGACY_EXCLUDED_SERVICE_PROVIDERS` / `LEGACY_EXCLUDED_SERVICE_ENV_VARS` in dependency-free `agent-auth-env-vars.ts` avoided breaking all 7 `vi.mock("../server/providers")` and 10+ `vi.mock("../server/agent-env")` test factories. Allowance never summed. | `server/agent-auth-env-vars.ts`, `server/agent-env.ts`, `server/agent-runner.ts`, `server/agent-runner-sandbox-config.ts`; 6 suites / 255 tests green |
| W03 | 1.5–3.0d (provisional-quantity-based; CFO Stage-1 accepted) | Completed (PR B) | 2026-12-22T10:15Z | 2026-12-22T10:17Z | ~0.03d (2m elapsed fixture/route/register authoring + raw-output curation; `$0.00` external spend) | Added `opencode-openrouter-byok` (`UNVERIFIED`, non-EU, `openrouter-register#1`) and live append-only `vendor-confirmations/register.md` while keeping archived register read-only and all production routes default-deny. | `server/opencode-route-config.ts`, `vendor-confirmations/register.md`, `evidence/actuals.md` |
| W04 | 2.0–4.0d (provisional-quantity-based; CFO Stage-1 accepted) | Completed (PR B) | 2026-12-22T10:14Z | 2026-12-22T10:15Z | ~0.02d (1.5m elapsed atomic writer implementation + RED/GREEN; `$0.00` external spend) | Self-contained net-new module with zero external deps: strict duplicate-key JSON parser, canonical sorted-key SHA-256 digest, realpath/lstat symlink containment, temp+fsync+0600+rename + rename-failure hook, synthetic plugin integrity schema. | `server/opencode-model-config.ts`, `test/opencode-model-config.test.ts` (6/6 tests green) |
| W05 | 1–3d (CFO low-confidence allowance only; never summed) | Completed (PR B) | 2026-12-22T10:17Z | 2026-12-22T10:20Z | ~0.04d (3m elapsed ADR/C4/docs/draft-letter updates + LikeC4 regen/parity; `$0.00` external spend) | Append-only ADR-349/ADR-272 addenda, C4 `opencodeModelConfig` component + `model.likec4.json` regen + parity checks, `web-platform.md`/`README.md`, and unsent draft `vendor-confirmations/letters/openrouter.md`. Allowance never summed. | `ADR-349`, `ADR-272`, `model.c4`, `views.c4`, `c4-model.md`, `model.likec4.json`, `web-platform.md`, `README.md`, `vendor-confirmations/letters/openrouter.md` |
| W06 | 2.5–4.5d (provisional-quantity-based; CFO Stage-1 accepted) | Completed (PR B) | 2026-12-22T10:10Z | 2026-12-22T10:17Z | ~0.05d (test authoring, RED/GREEN runs, 22-suite PR B battery, typecheck/lint/boundary gates; `$0.00` external spend) | 22 affected suites (474 tests) passed in 21.45s locally; supplies genuine raw results to W03 without duplicating W25 shared production suites. | `test/providers.test.ts`, `test/api-services-openrouter.test.ts`, `test/opencode-broker-decoy.test.ts`, `test/opencode-model-config.test.ts`, `test/opencode-route-config.test.ts`, `test/opencode-credential-provider.test.ts`, `test/opencode-credential-gauntlet.test.ts`, `test/opencode-web-runtime.test.ts`, `test/server/settings-agent-engine-route.test.ts`, `test/agent-env.test.ts`, `test/agent-runner-tools.test.ts`, `test/agent-sandbox-credential-deny.test.ts`, `test/web-egress.test.ts`, `test/components/settings/connected-services-content.test.tsx` |

## §PR C — Stage-2 Shared Production Enablement (`W42`, `W07`–`W26`, `W41`, `W43`, `W44`)

*(HELD — no rows recorded until Stage-2 recalibration from `§PR B` completes; never record `W45/PR C` rows or hours here.)*

| Package | Recalibrated Baseline | Status | Started (UTC) | Completed (UTC) | Measured Actual | Variance & Calibration Notes | Evidence Anchor |
|---|---|---|---|---|---|---|---|

## §PR D — Stage-3 OpenRouter Production Delta (`W27`–`W40`)

*(HELD — no rows recorded until Stage-3 recalibration from cumulative `§PR B` + `§PR C` and post-CLO/post-D1 inputs completes; never record `W45/PR D` rows or hours here.)*

| Package | Recalibrated Baseline | Status | Started (UTC) | Completed (UTC) | Measured Actual | Variance & Calibration Notes | Evidence Anchor |
|---|---|---|---|---|---|---|---|

## §Ongoing operations — Continuing External Monitoring (`W18`) & Authorized Production Evidence (`D5`)

*(HELD — format `W18/PR D/<window>`, `W18/post-PR D/<window>`, `D5/<window>`.)*

| Package / Window | Baseline | Status | Started (UTC) | Completed (UTC) | Measured Actual | Variance & Calibration Notes | Evidence Anchor |
|---|---|---|---|---|---|---|---|

## §W45-NNNN — Future Conditional Strict-Boot Verification

*(UNESTIMATED / NOT AUTHORIZED — format `W45-NNNN/<authorized-phase>/<window>` only after separate authorization.)*

| Package / Window | Baseline | Status | Started (UTC) | Completed (UTC) | Measured Actual | Variance & Calibration Notes | Evidence Anchor |
|---|---|---|---|---|---|---|---|
