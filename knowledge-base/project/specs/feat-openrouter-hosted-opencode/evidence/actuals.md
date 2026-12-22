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

### §PR B Append-Only Reconciliation, Review/CI Fix Rounds & `D2/PR B` (2026-12-22)

> **Append-only correction note (CTO/CFO audit 2026-12-22):** Per append-only governance, the initial 6 rows above are preserved verbatim and reconciled here for three defects caught in CTO/CFO audit: (1) **8× unit correction** — the initial rows divided minutes by `60` (hours) and mislabeled them `d`; at the WBS 8-hour engineering day (`480m/d`), `2m = 0.004d`, `1.5m = 0.003d`, `3m = 0.006d`; (2) **non-overlapping window apportionment** — the initial `W06` row overlapped `10:10Z–10:17Z` already booked to `W01`–`W04`; below, `10:10Z–10:17Z` is strictly partitioned without double-booking; and (3) **missing post-draft rounds & `D2/PR B`** — adds the `0277aff1d9` 3-seat review-fix + real-SDK canary capture round, the `747c5077fe → 81041ba3e3` CI-fix round, the `T48` candidate swap + outreach withdrawal, and the separate `D2/PR B` review/calibration row (distinguishing active agent execution minutes from wall-clock CI/review elapsed time).

| Package / Round | WBS Baseline | Status | Non-Overlapping Window (UTC) | Active Elapsed | 8h-Day Equiv (`min/480`) | Reconciliation & Calibration Notes | Evidence Anchor |
|---|---|---|---|---|---|---|---|
| W01 (initial impl apportionment) | 1.5–3.0d | Reconciled (PR B) | 2026-12-22T10:10:00Z–10:11:15Z | 1.25m | 0.003d | Apportions impl-only slice out of `10:10–10:12Z` (test slice moved to `W06` below); `$0.00` spend. | `0277aff1d9` |
| W02 (initial impl apportionment) | 1–3d (low-conf; never summed) | Reconciled (PR B) | 2026-12-22T10:12:00Z–10:13:15Z | 1.25m | 0.003d | Apportions impl-only slice out of `10:12–10:14Z`; allowance never summed. | `0277aff1d9` |
| W04 (initial impl apportionment) | 2.0–4.0d | Reconciled (PR B) | 2026-12-22T10:14:00Z–10:14:45Z | 0.75m | 0.002d | Apportions impl-only slice out of `10:14–10:15Z`. | `0277aff1d9` |
| W03 (initial fixture apportionment) | 1.5–3.0d | Reconciled (PR B) | 2026-12-22T10:15:00Z–10:16:15Z | 1.25m | 0.003d | Apportions fixture/register authoring slice out of `10:15–10:17Z`. | `0277aff1d9` |
| W05 (initial docs/C4 correction) | 1–3d (low-conf; never summed) | Reconciled (PR B) | 2026-12-22T10:17:00Z–10:20:00Z | 3.0m | 0.006d | Corrects `~0.04d` → `0.006d` (`3m/480m`); allowance never summed. | `0277aff1d9` |
| W06 (initial test/gate apportionment) | 2.5–4.5d | Reconciled (PR B) | 2026-12-22T10:11:15Z–10:17:00Z (test slices) + 10:20:00Z–10:25:00Z (battery) | 7.5m | 0.016d | Eliminates double-booking with `W01`–`W04`; captures non-overlapping RED/GREEN + 32-suite / 528-test battery + gates. | `0277aff1d9` |
| W01/W02/W04/W06 (3-seat review fixes + SDK canary capture) | Included in W01/W02/W04/W06 | Completed (PR B) | 2026-12-22T10:35:00Z–10:54:00Z | 19.0m (agent+docker capture) | 0.040d | Resolved `8 P1 / 8 P2 / 10 P3` findings (`O_NOFOLLOW`/null-proto JSON/canonical equality/`Object.hasOwn`/`sdk-bash-probe.mjs` parity/real in-image SDK `--capture`+`--verify` at `$0.00` via local stub) + learning file. | `747c5077fe` |
| W04/W06 (CI fix round — census + CodeQL) | Included in W04/W06 | Completed (PR B) | 2026-12-22T21:03:00Z–21:08:00Z (fix+local) + 21:08:00Z–21:27:00Z (CI watch) | 5.0m active / 24.0m wall | 0.010d active (0.050d wall) | Decoupled `opencode-model-config.ts` from `opencode-launcher.ts` (`OpencodeModelConfigRoots` fixing `session-llm-egress-census.test.ts`), cleared CodeQL High alert on `opencode-model-config.test.ts`, verified `CodeQL` + 9,988/9,989 `tenant-integration` tests green. | `81041ba3e3` |
| W03/W05/W06 (CTO T48 candidate swap & outreach withdrawal) | Included in W03/W05/W06 | Completed (PR B) | 2026-12-22T21:38:00Z–21:48:00Z | 10.0m active | 0.021d | Live-verified OpenCode `v2.5.1` offline catalog (341 OpenRouter models) + HuggingFace MIT + OpenRouter `google-vertex/global` ZDR; swapped `mistral-5-flash` → `deepseek/deepseek-v4.1-flash`, withdrew unsent letter, updated ADR-349/register/tests. | PR #14403 post-`81041ba3e3` commit |
| **D2/PR B** (3-seat review + CTO/CLO/CFO readiness & recalibration) | **0.5–1.0 lead-days** (`wbs-estimate.md` D2) | Completed (PR B) | 2026-12-22T10:25:00Z–10:35:00Z + 21:30:00Z–21:38:00Z + 21:48:00Z–21:55:00Z (disjoint from W* windows) | ~25.0m multi-seat agent review | 0.052d agent-elapsed (human/lead wall-clock sign-off bounded within 0.5–1.0d baseline) | Separate `D2/PR B` booking (zero double-counting with `W01`–`W06`): 3-seat PR B code review, CTO/CLO vendor-outreach audit & T48 selection, and CTO/CFO Stage-2 readiness audit + remediation pass (`$0.00` external spend). | `session-state.md`, `decision-challenges.md`, `wbs-estimate.md` |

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
