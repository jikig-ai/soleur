---
feature: feat-opencode-stage3-dark-prep
issue: 14404
related_issues: [13980, 9773, 14514, 14416, 14417, 14491]
branch: feat-opencode-stage3-dark-prep
pr: 14629
date: 2026-12-24
lane: cross-domain
brand_survival_threshold: single-user incident
design_artifact: knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-v2.pen
---

# Feature: Stage-3 Dark Prep (`§Stage-2.5b`) — OpenRouter Hosted OpenCode

## Problem Statement

Stage-1 PR B + Stage-2 PR C (PR `#14403`) and Stage-2.5a dark prerequisites (PR `#14603`) established the dark backend foundation, capacity results (`knowledge-base/engineering/operations/references/opencode-w10-capacity-results.md`), and recalibrated Stage-3 WBS v2.5 (`knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md`) for OpenRouter hosted OpenCode (`#14404`). Live customer-BYOK enablement remains hard-blocked on triggered prerequisite `D7` (`#9773`, per-tenant executor isolation), standalone `OD-08` (`#14514`, financial-claim reconciliation), `D4` (`#14416`, post-`2027-01-10` live public OpenRouter DPA read-back), `#14491`, and separate spend authorizations.

However, four high-value Stage-3 packages (`W38` offboarding state machine & authoritative read-back, `W31` dark-gated customer UI surfaces & WS provenance delta, `W39` internal exception unit economics, and `W40` Segment B BYOK support readiness) require `$0.00` external spend and zero live credentials. Retiring them now in a strictly dark `§Stage-2.5b` slice closes verified architectural gaps (missing read-back RPCs on migrations `208`/`209`/`211`, missing persisted offboarding/legal-hold state, internal `"PR D"` API error leakage, and unparameterized `W31` copy drift against `delta-v2.pen`) while preserving full dark-at-merge isolation.

## Goals

- Deliver **`W38` dark offboarding & authoritative read-back**: additive dark-at-merge migration `212_opencode_offboarding_state.sql` + `STABLE` `SECURITY DEFINER` read-back RPCs across `207`–`211`, reverse-topological `account-delete.ts` integration honoring CLO legal holds, consolidated flag-independent `GET /api/services/opencode/status`, and zero-row-guarded `safe_lifecycle` local teardown routes (`POST .../revoke`, `POST /api/services/opencode/offboard`).
- Deliver **`W31` dark-gated customer UI & WS provenance delta**: all 9 customer UI surfaces and WebSocket refusal/usage-provenance reducer states implementing committed Gate 4 `delta-v2.pen` behind `isOpencodeOpenRouterByokEnabled(organizationId)` (zero OpenRouter DOM when dark), bound to one server-owned copy/policy projection contract with zero hardcoded model/outbox/backup/internal-ID literals and `"PR D"` scrubbed from `broker_validation_not_armed`.
- Deliver **`W39` internal exception unit-economics model**: recomputed live from `knowledge-base/operations/expenses.md` and `opencode-w10-capacity-results.md`, parameterized across `$50/$100/$150/h` shadow labor bands and `$100/$250/$500/mo` `OD-10` two-tier cohort ceiling scenarios (`$0.00` spend authorized), with `OD-06` `<40%` cost-to-serve underwriting and Segment B underwriting warning.
- Deliver **`W40` Segment B BYOK support readiness**: CPO-owned OpenRouter BYOK support runbook (zero-SSH primary probes), 4 placeholder-only customer templates bound to `W38` 4-layer read-back states, Mon–Fri `09:00–18:00 CET/CEST` operational targets (non-SLA), CTO escalation cadence, and dark tabletop + synthetic fixture dry-run evidence.
- Preserve strict dark invariants: `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `$0.00` incremental spend, zero live credentials/OpenRouter calls, `TC_VERSION` (`2.6.2`) and `terms-and-conditions.md` / `sub-processors.md` / Art. 30 registers / `customer-dpa-register.md` / `compliance-posture.md ## Vendor DPA Status` 100% frozen (with operator-confirmed CLO `C1` minimal dark-at-merge DSAR metadata lockstep on `docs/legal/{data-protection-disclosure,gdpr-policy,privacy-policy}.md` + Eleventy mirrors + 3 `LEGAL_DOC_SHAS` entries required by CI `enforce-legal-lockstep`), `#14417` unenrolled, and WBS v2.5 `§Stage-2.5b` accounting conservation.

## Non-Goals

- **Per-tenant executor isolation (`D7`, `#9773` OPEN):** Triggered hard prerequisite (`UNESTIMATED; weeks-scale`); requires its own bottom-up WBS and CTO/CFO review before PR D customer-BYOK enablement.
- **Public financial-claim reconciliation (`OD-08`, `#14514` OPEN):** Standalone track owning `brand-guide.md`, `soleur.ai`, `docs/legal/*`, outbound templates, `api-usage-section.tsx`, and `delegation-funded-pane.tsx`.
- **Live OpenRouter credential/sandbox/egress/task-basket qualification (`W27`, `W28`, `W29`, `W30`, `W35`, `#14404`):** Remains held on `D7` (`#9773`), `D4` (`#14416`), and separate test-spend authorization; `W29` stays locked `UNESTIMATED` (`PERF-06`) and `W45` stays locked `UNESTIMATED` (`ARCH-09`).
- **Public legal publication & post-`2027-01-10` DPA verification (`W32`, `W36` live residual, `D4`, `#14416` OPEN):** Frozen: `docs/legal/terms-and-conditions.md`, `docs/legal/sub-processors.md`, `TC_VERSION` (`2.6.2`), Art. 30 registers, `customer-dpa-register.md`, `compliance-posture.md ## Vendor DPA Status`, and live-enablement disclosures (permitted: operator-confirmed CLO `C1` minimal dark-at-merge DSAR metadata lockstep on `data-protection-disclosure.md`, `gdpr-policy.md`, `privacy-policy.md`, their 3 Eleventy mirrors, and their 3 `LEGAL_DOC_SHAS` entries per Goals above).
- **Live CWV field RUM enrollment (`W37` live residual, `#14417` OPEN):** `#14417` remains unenrolled until live post-enablement UI deployment (`earliest=<deploy>+1d`).
- **Prior-session account classification (`#14491` OPEN) & Phase 2 Model 1 (`D9` / `D10-RQ` / `D10-IMP`):** Excluded; Model 1 appears only in isolated non-interactive Frame 12 (`Soleur-Managed Execution (Coming Later / Not Available)`).
- **Pre-enablement `.pen` text errata sync, live-browser WCAG 2.2 AA QA (`N04`), Hetzner `hel1` multi-workspace `W10` soak, exact founder `W39` figure lock, and any spend/monitor arming (`W18`, `OD-09`, `OD-13` `web-2`):** Held until post-`2027-01-10` / `W28` enablement readiness.

## Functional Requirements

### FR1: Dark-Gated Customer UI Surfaces (`W31`)

Wireframe reference: [openrouter-connection-and-managed-onboarding-delta-v2.pen](../../../../product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-v2.pen) (`6ef57ccd…`, 18 frames / 18 Retina PNGs in `knowledge-base/product/design/hosted-opencode/delta-v2-screenshots/`).

- Gate all OpenRouter customer UI mounts server-side in `app/(dashboard)/dashboard/settings/services/page.tsx` (and related settings/chat surfaces) via `isOpencodeOpenRouterByokEnabled(organizationId)`. When false (default dark posture), render **zero** OpenRouter DOM, copy, or client fetches, and keep `PROVIDER_CONFIG.openrouter.rolloutHidden = true` / `CONNECTED_SERVICES_UI_PROVIDERS` (13 visible providers) unchanged.
- Implement the 9 `W31` UI surfaces covering all 18 `delta-v2.pen` states (`01` R1 Unavailable, `02`/`02b`/`02c` two-step connect & 7-boundary inference authorization with Layer 1 uncollapsed notices, `03` version rotation without server-side rollback, `04`/`04b` R2 invalid/unvalidated, `05`/`05b` R3 residency/non-EU refusal, `06` local deletion with immediate ciphertext NULL, `07` R4 revoked/expired/superseded, `08`/`08b` R5 broker/runtime unavailable + `Check saved status`, `09` cohort lifecycle & 4-layer offboarding read-back, `10`/`11`/`11b` R6 cap/overage `A` / `A−R` / `R−A` / `UNKNOWN` / `402` / `429`, and isolated `12` `Soleur-Managed Execution (Coming Later / Not Available)` with zero active CTA).
- Apply `delta-v2.pen` copy errata via server-owned projection (never hardcoded in JSX):
  1. Replace pre-T48 `mistralai/mistral-5-flash` (`-Preview`) copy in Frames `01`/`02`/`02c` with GA MIT `openrouter/deepseek/deepseek-v4.1-flash` pinned strictly to `google-vertex/global` Verified ZDR (`allow_fallbacks: false`, `zdr: true`, `data_collection: "deny"`, zero DeepSeek PRC API, non-EU routing, public OpenRouter in-flight CSAM screening, customer-selected BYOK provider, pre-`2027-01-10` OpenRouter DPA holding notice).
  2. Replace stale `64 MiB` outbox and unverified backup wording in Frames `06`/`09` with `min(7d, 512 MiB)` (`w17-outbox-v2`) and verified `OD-12` 7-day rolling Supabase daily physical backups (`pitr_enabled=false`) + `0` Hetzner backups (`backup_window=null`).
- Enforce canonical offering names (`OD-02`: `Bring Your Own OpenRouter Key (Design-Partner Exception)` vs `Soleur-Managed Execution (Coming Later / Not Available)`), `"stop new requests"` cap wording (never `"hard cap"` or `"no automatic overage"`), canonical CFO cap math (`A`, `A−R`, `R−A`; never `A+(A−R)`), `null` spend rendered as unavailable (never `$0.00`), and zero internal IDs (`OD-*`, `T*`, `R1`–`R6`, `L1`–`L4`, `W*`, `"PR D"`) in customer-visible DOM or API error messages.

### FR2: WebSocket & Chat Refusal / Usage-Provenance Projections (`W31`)

Wireframe reference: [openrouter-connection-and-managed-onboarding-delta-v2.pen](../../../../product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-v2.pen) (Frames `08`, `10`, `11`, `11b`).

- Extend `apps/web-platform/lib/ws-zod-schemas.ts`, `lib/ws-client.ts`, and `lib/chat-state-machine.ts` to project OpenCode R1–R6 refusal codes, `opencode.usage.v1` provenance metadata (`costProvenance`, `tokensProvenance`, `upstreamAttempts`, `attemptId`, `reservationId`, `usageEventId`), and `UNKNOWN_EXPOSURE` / `cap_check_unavailable` states distinctly from `byok_cap_exceeded`.
- Never treat `W31` UI/WS projections as a second financial authority (`W09` `opencode_usage_events` remains sole financial source of truth).

### FR3: End-to-End Offboarding Completion State Machine & 4-Layer Read-Back (`W38`)

Wireframe reference: [openrouter-connection-and-managed-onboarding-delta-v2.pen](../../../../product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-v2.pen) (Frames `06`, `09`).

- Track workspace offboarding through explicit persisted states (`requested`, `pending`, `confirmed`, `failed`, `unknown`) without requiring an inference grant or decrypting any credential.
- Compose existing `W43` (`revokeOrDeleteLocal` / `readAuthoritative`), `W14`/`W15` (dispatch cancel + tenant-root erase + `account-delete.ts` reverse-FK `anonymise_opencode_*`), and `W09` (`opencode_cap_reservations` settlement verification) to emit independent `confirmed` / `partial` / `unknown` read-back across all 4 layers:
  1. Local ciphertext NULL, grant withdrawal, active lease revocation, and in-flight dispatch cancellation;
  2. Customer-direct OpenRouter key revocation (`300s` propagation target — never marked `confirmed` from local deletion alone absent explicit customer confirmation or `credential_lifecycle`);
  3. Original-attempt cap settlement (zero unsettled `RESERVED` / `DISPATCHED` / `UNKNOWN_EXPOSURE` rows);
  4. Continuing retention & backup posture (7-day verified Supabase physical backups `pitr_enabled=false`, `0` Hetzner backups, `min(7d, 512 MiB)` outbox, 7-year pseudonymized BYOK audit/financial retention distinct from 10-year `Code de commerce` Art. L123-22 managed invoices, and CLO legal-hold pause under GDPR Art. 17(3)(e)).
- Fail closed to `unknown` or `failed` whenever any layer read-back is missing, unsettled, or under active CLO legal hold; never report overall `confirmed` while any layer is `partial`, `unknown`, `failed`, or held.

### FR4: Consolidated `safe_lifecycle` Status Read-Back & Local Teardown (`W38` + `W31`)

- Provide one consolidated flag-independent `GET /api/services/opencode/status?workspaceId=...` read-back route returning `rolloutEnabled`, server-owned policy/copy projections, and non-ciphertext live state (`api_key_versions`, `customer_authorization_grants`, residency policy, cap/exposure summary, and 4-layer offboarding/legal-hold state).
- Provide flag-independent `safe_lifecycle` local teardown endpoints (`POST /api/services/credentials/[apiKeyVersionId]/revoke` and `POST /api/services/opencode/offboard`, alongside existing `POST /api/services/grants/[grantId]/withdraw` and `DELETE /api/services`) so a kill-switch rollback never locks active partners out of revocation or offboarding.
- Enforce a strict zero-row dark-at-merge guard on `safe_lifecycle` mutations: when `rolloutEnabled === false` and the workspace has zero existing OpenCode rows, fail closed (`403`/`404`) with **zero** database writes.

### FR5: Parameterized Exception Unit-Economics & Shadow-Labor Model (`W39`)

- Author internal finance/unit-economics artifacts under `knowledge-base/finance/` recomputed live from `knowledge-base/operations/expenses.md` and `knowledge-base/engineering/operations/references/opencode-w10-capacity-results.md`.
- Parameterize shadow-priced labor across `$50` / `$100` / `$150` per hour bands and `OD-10` two-tier USD monthly cohort ceilings across `$100` / `$250` / `$500` monthly scenarios (`$0.00` spend authorized; exact founder lock deferred until `W28` measures live cost per run before Partner #1).
- Encode `OD-06` `<40%` cost-to-serve (`>=60%` net margin at 100% redemption), the Segment B underwriting warning, `attempts>1` mismatch accounting/defect treatment, vendor headroom cliffs (Better Stack `18/23 -> 19/23` heartbeats leaving 1 slot before `+$20/mo`; `10/10` uptime; Sentry `29` declared / `$75/mo` cap; `web-2` `$22.83/mo` `approved-not-billing`; `W10` EBS `WARN` unpromoted), and explicit separation of customer-paid BYOK from Soleur revenue and inference COGS. Zero public financial publication.

### FR6: Segment B BYOK Support Readiness & Dark Dry Run (`W40`)

- Author internal OpenRouter BYOK support runbook under `knowledge-base/engineering/operations/runbooks/` (extending `segment-b-takeover-offboarding.md`, Jean as solo custodian Mon–Fri `09:00–18:00 CET/CEST` under CPO ownership until Paid Partner #2, CTO escalation co-owner, `<=1` business day reply, `4h` incident updates, `5-business-day` offboarding target framed strictly as operational targets — never SLAs and never altering GDPR Art. 33 72h / Art. 12(3) 1-month deadlines).
- Author 4 placeholder-only customer templates under `knowledge-base/support/templates/`: (1) Cohort Activation & Day-14/30 Notice, (2) Cap-Block / `UNKNOWN_EXPOSURE` Notice, (3) Incident & 4h Update, and (4) Offboarding Multi-State Read-Back (bound to `W38` 4-layer `confirmed` / `partial` / `unknown` states).
- Record a dark tabletop + automated synthetic fixture dry run verifying `confirmed`, `provider_failed`, `unknown_exposure`, and `legal_hold` states, CET/CEST holiday routing, CTO escalation triggers, zero-PII/no-overclaim lint, and zero live customer traffic.

## Technical Requirements

### TR1: Additive Dark-at-Merge Migration `212` & `STABLE` Read-Back RPCs

- Author `apps/web-platform/supabase/migrations/212_opencode_offboarding_state.sql`, `212_opencode_offboarding_state.down.sql` (with two-phase empty-table refusal guard), and `apps/web-platform/supabase/verify/212_opencode_offboarding_state.sql` (`Ruled by CTO agent, 2026-12-24`).
- Add persisted offboarding state table(s) + append-only WORM audit table (`opencode_offboarding_events` with dedicated `guard_opencode_offboarding_events_worm()` `SECURITY DEFINER` function, `SET search_path = public, pg_temp`, public-qualified relations per `cq-pg-security-definer-search-path-pin-pg-temp`, `REVOKE ALL` on tables/sequences/functions, `GRANT EXECUTE` to `service_role` only).
- Add narrow `service_role`-only `STABLE` `SECURITY DEFINER` read-back RPCs across `207`–`212` (zero ciphertext columns, zero WAL writes on GET) and wire `readActivePolicy` (`opencode-residency-policy.ts`), `readGrant` (`customer-authorization.ts`), and `opencode-cap-ledger.ts` read-back methods to replace existing `{ data: null, error: null }` stubs.
- Wire `anonymise_opencode_offboarding_state` into `apps/web-platform/server/account-delete.ts` step `3.9997` in reverse topological order (`212 -> 211 -> 209 -> 208 -> 207`), honoring active CLO legal holds (`GDPR Art. 17(3)(e)`).
- Update `test/rls-fuzz/table-grants.ts`, `scripts/check-tom4-rls-posture.sh` (WORM function count parity 25 -> 26 + mutation tests), and internal `knowledge-base/legal/data-processing-agreement-template.md` TOM 7 parity (with `terms-and-conditions.md`, `sub-processors.md`, `TC_VERSION` `2.6.2`, Art. 30 registers, and `customer-dpa-register.md` strictly frozen; minimal CLO `C1` dark-at-merge DSAR metadata lockstep applied to the 3 DSAR disclosure docs + mirrors + 3 `LEGAL_DOC_SHAS` hashes).

### TR2: Auth, Non-Probing Order & Dark Zero-Row Guard

- Every new API route follows the canonical order: CSRF -> `verifiedUserId` -> `readFreshWorkspaceMembershipRole` -> `resolveWorkspaceOrganizationIdFromDb` -> flag check / RPC, emits `Cache-Control: no-store`, derives `organizationId` strictly server-side, and returns zero ciphertext.
- Create/configure/policy-write routes remain gated behind `isOpencodeOpenRouterByokEnabled(organizationId)` (`403 provider_rollout_hidden` when dark).
- `GET /api/services/opencode/status` executes pure `STABLE` reads only (zero WAL writes); `POST .../revoke` and `POST /api/services/opencode/offboard` fail closed (`403`/`404`, zero DB writes) when `rolloutEnabled === false` and the workspace has 0 OpenCode rows.
- CLO legal-hold set/clear is internal `service_role`/operator-only (never customer-callable) and refuses writes for empty dark workspaces.

### TR3: Server-Owned Copy/Policy Projection Contract & Canary Scrub

- Centralize all `W31` model, provider-pin, outbox-cap (`opencode-telemetry-outbox.ts`), backup-window (`OD-12`), and holding-notice copy in one typed server projection module reading directly from `opencode-route-config.ts` and `opencode-telemetry-outbox.ts`.
- Add a deterministic test failing CI if any `W31` JSX file hardcodes model IDs (`mistral-5-flash`, `deepseek-v4.1-flash`), outbox sizes (`64 MiB`, `512 MiB`), or forbidden internal tokens (`OD-`, `PR D`, `R1`–`R6`, `L1`–`L4`, `T43`–`T48`, `W27`–`W45`).
- Scrub `"Broker validation execution requires PR D provider qualification enablement"` in `apps/web-platform/app/api/services/candidates/[credentialId]/route.ts` to plain customer-safe wording without internal stage labels while preserving machine code `broker_validation_not_armed`.

### TR4: UI Primitives, Theme Parity & Browser Observability (`ADR-255` + CWV)

- All `W31` interactive controls use the `Button` primitive (`@layer components`) and `NavLink`/`usePendingRouter` (`ADR-255` ratchets); small gold text (`<=10px`) uses `text-soleur-accent-gold-text`; Solar Radiance `#f4eedf` warning accents use `amber-800` (not `amber-700`) with contrast increasing on hover; parallel SSR queries join via `Promise.all`.
- Field Core Web Vitals observability per `plugins/soleur/skills/plan/references/webapp-cwv-observability.md` is already instrumented via `apps/web-platform` Sentry `browserTracingIntegration` + `tracesSampler` and Stage-2.5a's `scripts/followthroughs/openrouter-cwv-field-rum-14417.sh` (`openrouter-14417-v1` profile); **`#14417` MUST remain unenrolled** in this dark PR until live post-enablement UI deploys (`earliest=<deploy>+1d`).
- Mirror any caught degraded/fallback conditions on new routes to Sentry via `reportSilentFallback` (`cq-silent-fallback-must-mirror-to-sentry`) with pseudonymised actor IDs (`ADR-029`).

### TR5: Mandatory Compliance, Runbook & WBS Gates

- **GDPR gate (`hr-gdpr-gate-on-regulated-data-surfaces`):** Invoke `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit (`W31` and `W38` touch regulated-data surfaces).
- **No-SSH runbooks (`hr-no-ssh-fallback-in-runbooks`):** All `W38`/`W40` runbook primary diagnostic/verification steps use no-SSH probes (DB RPCs, Sentry, Better Stack, GitHub UI/API, read-only Doppler REST) and must pass `scripts/lint-infra-no-human-steps.py`.
- **WBS v2.5 governance (`opencode-stage3-wbs-v2.5.md`):** Record actuals exclusively in a distinct append-only `§Stage-2.5b` window; preserve zero-summing, 45-package conservation (`W01`–`W45`), `W29`/`W45`/`D7` `UNESTIMATED` locks, and non-zero Stage-3 live residuals.
- **Test fixtures (`cq-test-fixtures-synthesized-only`):** Synthesized fixtures only (`@example.com` / `@test.local`, zero real keys or prod UUIDs); zero changes to `OPENCODE_PRODUCTION_ROUTES` (`UNVERIFIED`, fail-closed) or frozen legal files (`terms-and-conditions.md`, `sub-processors.md`, `TC_VERSION 2.6.2`).
