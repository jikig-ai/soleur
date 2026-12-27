---
date: 2026-12-21
issue: 14404
pr: 14403
status: gate-4-delta-v2-4-owner-passed-with-conditions
design_artifact: knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-v2.pen
screenshots_dir: knowledge-base/product/design/hosted-opencode/delta-v2-screenshots/
brand_survival_threshold: single-user incident
---

# OpenRouter Hosted OpenCode Wireframes — Gate 4 Revised Design Delta (v2)

> **GATE 4 REVISED DESIGN DELTA (`OD-04`, 2026-12-21).** This net-new design delta revises all 11 historical frames and adds isolated Frame 12 (`Soleur-Managed Execution (Coming Later / Not Available)`) plus 6 critical refusal and authorization states (18 frames / 18 PNGs total) using CLO's locked Gate 4 copy, CFO's canonical cap arithmetic, CTO `T43`–`T46` broker/custody rules, and UX `UX-R1`–`UX-R6` / `DS-13` / `UX-OD04` mechanical fixes. Preserved baseline and 2026-12-18 delta `.pen`/PNG bytes remain untouched as historical non-normative audit records. This artifact does **not** certify browser WCAG 2.2 AA conformance, does **not** lift external `D6` vendor legal blocks (`L1`/`L3`/`L4`), and does **not** authorize PR D customer-BYOK production enablement or real/test credentials.

## Artifact Identity & Preservation Verification

| Artifact | Path | Bytes | Frames / Files | SHA-256 | Status |
|---|---|---:|---|---|---|
| **Gate 4 Delta v2 (current)** | `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-v2.pen` | 342,427 | 18 top-level frames (no top-level `fileToken`) | `6ef57ccd372ae277430d5bf3fa793c243615f370179fcdc398d127dbdf7598ba` | **Gate 4 PASS WITH CONDITIONS** (UX/CPO/CLO/CFO) |
| **Delta v2 PNG exports** | `knowledge-base/product/design/hosted-opencode/delta-v2-screenshots/` | 7,396,127 | 18 PNGs (2880px wide, 2× Retina) | Per-file prefixes below | Exported from saved `.pen` via `@pen.dev/cli` 0.3.13 |
| **Historical baseline (preserved)** | `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.pen` | 108,118 | 11 top-level frames | `2b31fed957dae6922b240ccf7b9b4578a75c3d1416313c838dceed75459f6c43` | Historical / non-normative / untouched |
| **Historical 2026-12-18 delta (preserved)** | `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-2026-12-18.pen` | 123,640 | 11 top-level frames | `824033d4fa434c3b8946acec0209dfadfd000e0929a6a10747880786a5cd5b2a` | Historical / non-normative / untouched |

## Controlling Contracts Applied in Delta v2

1. **Offering separation & approved names (`OD-02`, `OD-03`, `DS-09`, `UX-R6`):**
   - Customer-BYOK surfaces (`01`–`11`, `02b`, `02c`, `04b`, `05b`, `08b`, `11b`) use **`Bring Your Own OpenRouter Key (Design-Partner Exception)`** with zero Phase 4 / Model 1 labels.
   - Managed execution is isolated exclusively to **Frame 12 (`Soleur-Managed Execution (Coming Later / Not Available)`)** with CLO's verbatim L4 holding notice, the key-lifecycle truthfulness distinction, and the `Code de commerce` Art. L123-22 (10-year invoice) vs BYOK (7-year pseudonymized audit/financial) retention separation. Zero implementation map, provisioning, or active CTA appears.
2. **Broker-only custody & T43–T45 compliance (`CLO L2`, `CTO T43`/`T44`/`T45`):**
   - Replaces all superseded five-minute decrypted-lease wording with isolated sibling broker (`soleur-opencode-broker`) per-attempt decryption and placeholder-only runtime delivery.
   - Enforces two-step authorization (`02` Step 1 validation + inactive encrypted storage `24h` TTL ONLY; `02c` Step 2 separate inference instruction across all 7 workspace-content boundaries gating atomic activation).
   - Frames `03`, `06`, and `07` omit automated server-side rollback (`T45` immediate ciphertext clearing on promotion with immutable audit tombstone) and omit `api_keys` projection repair (`T44` single-store `api_key_versions`).
3. **Progressive disclosure & CLO locked Gate 4 copy (`OD-04`, `CLO L1`/`L2`/`L3`/`L4`):**
   - Frame `02` keeps all 4 required Layer 1 notices uncollapsed pre-action (customer-direct billing & `"stop new requests"` overage, hosted Jikigai broker processing, fixed model & non-EU boundary, two-step authorization) plus CLO's locked L1 (`mistralai/mistral-5-flash` Preview hold + CSAM screening) and L3 (pre-2027-01-10 DPA/SCC hold + EU endpoint caveat) holding notices.
   - Frame `02b` shows Layer 2 expanded (broker-only per-attempt decryption, placeholder-only socket, `15m`/`24h` TTLs, immediate ciphertext clearing, local deletion vs customer-direct OpenRouter revocation `300s` target, backups, transient broker-confined residue, and in-flight CSAM screening).
4. **Canonical CFO cap math & OD-10 authority (`OD-10`, `UX-R6`, `CFO`):**
   - Frame `10` displays UTC calendar-month USD cap (default `$0.00` unconfigured), `"stop new requests"` (never maximum final spend or no automatic overage), customer-direct payment of all usage including dispatched/in-flight/late overage, and explicitly blocked cap adjustment until cohort ceiling & launch gates clear.
   - Frame `11` illustrates synthesized `R = $5.00`, `A = $8.00` → Total Exposure **`$8.00` (`A`)**, Above-Reservation Component **`$3.00` (`A − R`, within `A`, never `$11.00`)**, Remaining Headroom **`−$3.00` (`R − A`)**, Released **`$0.00`**, plus the 4-part `A > R` overage clearance rule.
   - Frame `11b` distinguishes `UNKNOWN` post-dispatch reconciliation holds (never displayed as `$0.00`), Soleur budget `403`, OpenRouter credit `402`, and rate limit `429`.
5. **Truthful read-back, DS-13 non-retry language, & safe owner lifecycle (`UX-R1`–`UX-R5`, `DS-13`):**
   - Frame `01` (`R1`) offers customer-only exits (`View status`, `Return to Connected Services`, `Contact Support`) with zero evaluation shortcut and a complete no-processing boundary.
   - Frames `03`, `04`, `04b`, `07`, and `09` report local, provider, broker/attempt, and in-flight/offboarding dimensions independently as `confirmed`, `partial`, or `unknown` — never claiming "active and unchanged" or "deleted/revoked" without authoritative read-back.
   - Replaces "Retry update" and "Retry health check" with **`Check saved status`** (local read-back only, zero upstream attempt or new reservation).
   - Frames `05` and `05b` separate pre-dispatch zero-dispatch mismatch from post-dispatch `attempts > 1` mismatch (preserving original exposure for single reconciliation) and expose all 5 required controls (`Review binding`, `Cancel`, `Erase`, `Return to Connected Services`, `Contact Support`).
   - Frames `08` and `08b` use the verbatim controlling plain-language pause copy, never instruct the customer to alert ops, never claim alert delivery, and expose all 6 separately named controls (`Check saved status`, `View incident status`, `Cancel run`, `Erase data`, `Return to Connected Services`, `Contact Support`).
6. **Cohort, support & 4-layer offboarding (`OD-05`, `OD-12`):**
   - Frame `09` documents the 30-day per-partner cohort window (day-14 review, auto-exit day 30), existing Segment B operational support targets (`≤ 1 business day` Mon–Fri `09:00–18:00` CET/CEST, `4h` incident updates, `5-business-day` offboarding target — operational targets, not SLAs, never modifying GDPR Art. 33 72h or Art. 12(3) 1-month deadlines), and the 4 independent offboarding read-back layers.
7. **Zero internal IDs or sensitive fixtures in visible customer copy (`UX-OD04`, `cq-test-fixtures-synthesized-only`):**
   - Visible customer copy contains zero internal gate/refusal/ruling IDs (`R1`–`R6`, `OD-01`–`OD-13`, `T43`–`T47`, `L1`–`L4`, `DS-09`, `W01`–`W45`), zero real emails, zero real keys (only `your-openrouter-key-here`), and clearly labeled synthesized example figures.

## 18-PNG Export Inventory

All 18 PNGs live in `knowledge-base/product/design/hosted-opencode/delta-v2-screenshots/`, exported from the saved `.pen` at `2×` Retina scale (`2880px` wide) from `1440px` frames.

| # | Class | Filename | Dimensions | Bytes | SHA-256 Prefix | Traceability |
|---|---|---|---|---:|---|---|
| 01 | Primary | `01-flag-off-unavailable.png` | 2880×1424 | 342,014 | `64c5fed3ba9c` | R1 / UX-R1 / L1+L3 hold |
| 02 | Primary | `02-connect-step1-validation-auth.png` | 2880×2542 | 857,203 | `ff8a3e7228a0` | OD-02 / OD-04 Layer 1 / CLO Step 1 / L1+L3 |
| 03 | State | `02b-connect-layer2-expanded.png` | 2880×1830 | 576,198 | `50995c08e861` | OD-04 Layer 2 / CLO L2 / T43–T45 / CSAM |
| 04 | State | `02c-connect-step2-inference-auth.png` | 2880×2014 | 564,195 | `165d12ffbd43` | ARCH-03 / T36 / T41 Step 2 (7 boundaries) |
| 05 | Primary | `03-rotation-fixed-route.png` | 2880×1606 | 385,636 | `058f42d38530` | T44 / T45 / independent read-back |
| 06 | Primary | `04-key-rejected-readback.png` | 2880×1406 | 363,880 | `32248c300c54` | R2 / UX-R2 / 5-variant matrix |
| 07 | State | `04b-key-rejected-timeout-429.png` | 2880×1238 | 254,944 | `3d1df7c6c770` | R2 timeout / outage / 429 / DS-13 |
| 08 | Primary | `05-route-mismatch-no-substitution.png` | 2880×1282 | 288,559 | `527b2fa3071c` | R3 / UX-R3 pre-dispatch zero-dispatch |
| 09 | State | `05b-route-mismatch-post-dispatch-attempts.png` | 2880×1238 | 296,770 | `b08ecf4c4ed8` | R3 / UX-R3 / DS-13 post-dispatch `attempts > 1` |
| 10 | Primary | `06-local-deletion-confirmation.png` | 2880×1092 | 336,797 | `ff10dfa4651a` | T45 / OD-12 / safe default alertdialog |
| 11 | Primary | `07-lifecycle-operation-failed.png` | 2880×1282 | 346,181 | `3c323f557018` | R4 / UX-R4 / T44–T45 / DS-13 |
| 12 | Primary | `08-safety-check-unavailable.png` | 2880×1238 | 301,051 | `760bf37b6874` | R5 / UX-R5 pre-request fail-closed |
| 13 | State | `08b-safety-check-post-dispatch-pause.png` | 2880×1238 | 313,655 | `eeba8eb4a214` | R5 / UX-R5 post-dispatch & OD-09 truthful alert |
| 14 | Primary | `09-cohort-support-offboarding.png` | 2880×1560 | 515,765 | `9dedf7d3da77` | OD-05 / OD-12 30-day cohort & 4-layer read-back |
| 15 | Primary | `10-byok-budget-and-usage.png` | 2880×1532 | 465,856 | `12db8b76f003` | OD-02 / OD-10 / R6 BYOK monthly cap |
| 16 | Primary | `11-byok-cap-reached-overage.png` | 2880×1350 | 365,088 | `1734a2a00dd2` | R6 / CFO canonical `A` / `A−R` / `R−A` / `A>R` clearance |
| 17 | State | `11b-byok-unknown-cost-402-429-hold.png` | 2880×1450 | 388,311 | `427f95315691` | R6 / UX-R6 UNKNOWN cost / 402 / 429 matrix |
| 18 | Primary | `12-soleur-managed-coming-later.png` | 2880×1466 | 434,024 | `f4c5fe66cc29` | OD-02 / OD-03 / DS-09 / CLO L4 isolated Frame 12 |

## Normative Variant Matrix (All Variants Covered by Browser QA)

Per `OD-04` and `UX-OD04`, near-duplicate variants share structured matrices rather than separate PNGs; every variant below remains a required live-browser QA test case in PR D (`N04`/`F14`/`TS14`):

| Registry | Variants Covered | Primary / State PNGs | Required Safe Actions & Truthfulness Rules |
|---|---|---|---|
| **R1 (Unavailable)** | Flag off, legal hold (`L1`/`L3`), ineligible EU workspace | `01` | `View status`, `Return to Connected Services`, `Contact Support`; zero Connect/evaluation shortcut; complete no-processing statement |
| **Connect (2-step)** | Layer 1 collapsed (`02`), Layer 2 expanded (`02b`), Step 1 validation auth (`02`), Step 2 7-boundary inference instruction (`02c`), candidate TTL expiry (`15m`/`24h`) | `02`, `02b`, `02c` | Candidate mint accepts no raw key before Step 1; validation never implies inference consent; atomic activation requires Step 2 and clears superseded ciphertext immediately |
| **R2 (Key rejected)** | Initial connect `401`/invalid, replacement validation failed, runtime `401`/revoked, validation timeout/outage, HTTP `429` rate limit | `04`, `04b` | Never claims "active and unchanged" without local read-back; independent `confirmed`/`partial`/`unknown` states; zero automatic upstream retry; `Check saved status`, `Start fresh validation` (`04`; omitted on `04b` timeout/429 to discourage retry storms), `Remove local key`, `Return`, `Support` |
| **R3 (Route mismatch)** | Pre-dispatch model/endpoint/config/binary/policy mismatch (`05`); post-dispatch response mismatch or `attempts > 1` (`05b`) | `05`, `05b` | Pre-dispatch proves zero dispatch/hold; post-dispatch stops subsequent requests and reconciles original attempt once without claiming zero dispatch; `Review binding`, `Cancel`, `Erase`, `Return`, `Support` |
| **R4 (Lifecycle incomplete)** | Rotation failure, local deletion partial/unknown, customer-direct revocation unknown, offboarding partial | `03`, `06`, `07`, `09` | Zero "Retry update", zero automated server-side rollback (`T45`), zero `api_keys` projection repair (`T44`); independent local/provider/in-flight/propagation/backup/residue read-back; owner delete/cancel/erase remain operable with flags off |
| **R5 (Safety check unavailable)** | Pre-request denial (`08`); post-dispatch mid-stream/settlement/cancellation/erasure partitions across outbox/pino/Vector/DB/sink/recipient (`08b`) | `08`, `08b` | Verbatim pause copy; zero customer ops-alert instruction; zero unverified alert-delivery claim; `Check saved status`, `View incident status`, `Cancel run`, `Erase data`, `Return`, `Support` |
| **R6 (Budget / cap / limits)** | Default `$0` unconfigured (`10`), Soleur budget `403` + `A > R` overage clearance (`11`), `UNKNOWN` pre-dispatch deny / post-dispatch hold, OpenRouter `402` credit limit, `429` rate limit, late/duplicate settlement (`11b`) | `10`, `11`, `11b` | `"Stop new requests"` only; customer pays OpenRouter directly for all usage; canonical `A` exposure / `A − R` component / `R − A` headroom (never `A + (A − R)`); `UNKNOWN` never displayed as `$0.00` |
| **Managed (Coming Later)** | Isolated non-binding commercial hypothesis (`DS-09`) | `12` | Verbatim CLO L4 holding notice; key-lifecycle truthfulness distinction; `Code de commerce` Art. L123-22 (10y) vs BYOK (7y) separation; zero implementation map or active CTA |

## Static Authoring Verification (Not WCAG Browser Certification)

Ran programmatically against the saved `.pen` JSON (`6ef57ccd372ae277430d5bf3fa793c243615f370179fcdc398d127dbdf7598ba`, top-level `fileToken` stripped for `gitleaks` hygiene) and `@pen.dev/cli` layout diagnostics on 2026-12-21:

- **Frame count & layout:** `18` top-level frames (`12` primary + `6` critical states), `LAYOUT_PROBLEMS_COUNT = 0` (zero clipping or overflow reported by `@pen.dev/cli`).
- **Static contrast audit:** `377 / 377` text nodes measured against their nearest filled ancestor container; minimum ratio **`6.24:1`** (`#F87171` on `#2A1515`), `0` failures below `4.5:1`.
- **Target sizing:** All action buttons use `padding: [13, 20]` with `14px` text at `1.3` line-height (`~44px` rendered height, exceeding the WCAG 2.2 AA `24×24 CSS px` minimum).
- **Copy & fixture hygiene:** `0` internal IDs (`OD-*`, `T*`, `R1`–`R6`, `L1`–`L4`, `DS-09`, `ARCH-*`, `PERF-*`, `W*`, `Phase 4`, `Model 1`), `0` raw ARIA/wireframe jargon tokens (`role=`, `aria-`, `44px`, `WCAG`), and `0` real email addresses in visible customer copy; only obvious fake key placeholder `your-openrouter-key-here`.
- **Preservation check:** Baseline `.pen` (`2b31fed957dae6922b240ccf7b9b4578a75c3d1416313c838dceed75459f6c43`) and 2026-12-18 delta `.pen` (`824033d4fa434c3b8946acec0209dfadfd000e0929a6a10747880786a5cd5b2a`) remain byte-identical.
- **Browser QA limitation (`UX-A11Y`):** Static wireframes and PNGs **do not** certify WCAG 2.2 AA conformance, browser keyboard navigation, dialog focus trapping, `aria-describedby` / `aria-disabled` wiring, `role="alert"` / `role="status"` announcements, or `prefers-reduced-motion` behavior. Independent live-browser accessibility and flow verification remains a hard gate on PR D UI implementation.

## 4-Owner Visual & Compliance Review Verdicts (2026-12-21)

All 4 required domain owners independently inspected `openrouter-connection-and-managed-onboarding-delta-v2.pen` (`6ef57ccd372ae277430d5bf3fa793c243615f370179fcdc398d127dbdf7598ba`, identical scene tree after stripping top-level `fileToken`), `openrouter-connection-and-managed-onboarding-delta-v2.md`, and all 18 exported PNGs in `delta-v2-screenshots/` (fixing 1 blocking CFO defect on Frame `11` and 4 blocking UX defects on Frames `04`/`07` plus CLO/CPO/UX polish before final re-verification):

| Owner | Inspected Surfaces | Verdict | Key Downstream PR C / PR D Conditions (Non-Blocking for Gate 4) |
|---|---|---|---|
| **UX Design Lead** | `03`, `04`, `04b`, `05`, `05b`, `07` + SHA checks | **PASS WITH CONDITIONS** | Force-stage 18 PNGs past `.gitignore`; PR D independent live-browser WCAG 2.2 AA & full variant-matrix QA (`UX-A11Y`, `N04`/`F14`/`TS14`, Solar Forge + Solar Radiance); verify Supabase/Hetzner backup window before publishing `≤30d`. |
| **CPO** | `01`, `08`, `08b`, `09`, `12` + text sweep | **PASS WITH CONDITIONS** | Bind live per-partner cohort dates & Layer 4 status on Frame `09` in PR D; strip wireframe handoff notes from production DOM; ship separate `roadmap.md` (`OD-07`) PR before PR C/D; enforce `OD-06` Day-14/Day-30 gates. |
| **CLO** | `02`, `02b`, `02c`, `06` + `09`/`12` cross-check | **PASS WITH CONDITIONS** | External `D6` vendor holds (`L1`/`L3`/`L4`) remain CLOSED (`2027-01-03` L1 keep-vs-swap gate ahead of `2027-01-10` OpenRouter DPA); verify concrete backup window (`OD-12`); render bound model/endpoint & non-EU data class on live `02c`; complete PR D legal doc/mirror/`LEGAL_DOC_SHAS`/Art. 30/DPIA + `#14514` + external-counsel trigger check (`T22`). |
| **CFO** | `10`, `11`, `11b` + `#14514` hygiene check | **PASS WITH CONDITIONS** | Close `OD-08` (`#14514`, OPEN) before PR D enablement; enforce UTC integer minor-unit/`numeric` ledgers & cross-month `A > R` negative-headroom holds until all 4 clearance steps (including explicit written Operator + CFO record) complete; obtain written `W28` two-tier cohort ceiling before Partner #1; uphold `$0.00` spend through PR B and `OD-09`/`OD-13` spend holds. |
