---
title: "feat(arch,legal): ADR-344 Gate 2 closeout, EC-4 Art. 17/15 privacy contract, and pre-Gate-3 L1a counsel package"
type: feat
date: 2026-12-15
slug: feat-adr-344-gate2-closeout-and-pre-gate3-l1a-prep
branch: feat-one-shot-14038-14053-gate3-prep
issue: 14038
closes:
related: [13980, 14038, 14050, 14053, 14119, 14213]
lane: cross-domain
priority: p1-high
domain: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(arch,legal): ADR-344 Gate 2 closeout, EC-4 Art. 17/15 privacy contract, and pre-Gate-3 L1a counsel package

## Enhancement Summary

**Deepened on:** 2026-12-15  
**Sections enhanced:** Proposed Solution, Technical Approach, Guard Contract, Observability, Encryption Posture, Domain Review, Acceptance Criteria, Test Scenarios, Scope Check  
**Review & research agents used:** `soleur:engineering:cto` (T1–T4), `soleur:legal:clo` (L1–L4), Local Research & Overlap Analyst, `soleur:product:cpo` (plan-time sign-off), `soleur:product:spec-flow-analyzer`, `soleur:gdpr-gate`, `soleur:engineering:review:security-sentinel`, `deepen-plan §4.45` Verify-the-Negative pass, `soleur:engineering:review:typescript-reviewer`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:code-simplicity-reviewer`

### Key Improvements Applied (All Mechanical)
1. **Closed `dist/dispatch-sink.js` bundle-drift & `GuardRefusalReason` parity traps:** Kept `contracts.ts` strictly erased TypeScript types (dropping YAGNI `GuardRefusalReason` widening that would drift from `main-guard-do.ts` `ALLOWED_GUARD_REFUSAL_REASONS`) and placed runtime constants (`PRIVACY_HMAC_DOMAIN`, `ERASED_TENANT_TOMBSTONE_TTL_MS`, `buildErasedTenantTombstoneKey`) in `compounding-pipeline.ts` so `dist/dispatch-sink.js` stays byte-for-byte unchanged.
2. **Hardened `isTenantErased` fail-closed polarity & `exportTenantManifest` cursor pagination:** Explicitly prohibited reusing `contracts.ts:isTimestampExpiredOrInvalid` (which fails OPEN on malformed timestamps); pinned stateless R2-opaque-safe cursor pagination (`v1:<classIdx>[:<r2Cursor>]`) across alphabetical `ALL_RETENTION_CLASSES` with next-class `limit: 1` peek so `truncated === true` iff `nextCursor !== undefined` and at least one more artifact exists.
3. **Hardened `/v1/privacy/tenants/:tenantId/{erase,export-manifest}` 11-step gate order & telemetry hygiene:** Pinned exact 6-segment `parsePrivacyRoute` (no `decodeURIComponent`, bare `?` + raw dot-segment rejection, empty-secret `503` guard before Web Crypto `importKey`, auth-before-lookup before `503 artifact_bucket_not_configured`, closed-allowlist JSON body parser, `cache-control: no-store` on `jsonResponse()`), sanitized `[\x00-\x1f\x7f\u2028\u2029]` in `telemetry.ts`, and eliminated raw `tenantId` / `url.pathname` leaks from `privacy_auth_refusal`, `tombstone_parse_fail_closed`, and `art17_purge_incomplete`.
4. **Fixed verified codebase anchor mismatches before implementation:** Corrected `cf-adapters.ts` to all **5 sites** of `checkAndRecordNonce` via shared `DurableNonceScope` + `ALLOWED_NONCE_SCOPES`; renumbered `main.test.sh` negative mutations from `M23`/`M24` (already occupied by `M23_empty_dir_floor`..`M27_duplicate_custom_domain`) to **`M28`/`M29`** (`M1..M29`) with unique multi-line block anchors and `seen_lifecycles` / `scan_files({})`; added `test/helpers.ts` (`FakeR2Bucket` default `v1/erased-tenants/` 30d rule) and Dekker v2 tombstone payload update; refreshed stale `connections[]` `pqc_evidence` for `dispatch-staging.soleur.ai`.
5. **Completed CPO plan-time sign-off & GDPR Gate:** CPO sign-off **APPROVED** (all 4 mechanical conditions C1–C4 folded); `soleur:gdpr-gate` returned **PASS** with zero `compliance/critical` findings; `cloudflare.md` explicitly scoped to `PA-42` Factory Orchestrator (never implying `app.soleur.ai` CDN is blocked); `EC-4` counsel brief expanded with non-R2 residual windows (7d Workflows, 24h `CallbackInboxDO`, `MainGuardDO` live metadata), Art. 15(3)/20 metadata-vs-body question, and Art. 6(1)(f) written-LIA trigger.

### New Considerations Discovered
- **Gate 3 key-custody follow-up (`taste`):** Reusing `MAIN_GUARD_INTERNAL_SECRET` with `PRIVACY_HMAC_DOMAIN` is optimal for Gate 2 (zero new Terraform/Doppler secrets), but at Gate 3 before granting `apps/web-platform` production signing access for `account-delete.ts` / `dsar-export.ts`, evaluate minting a dedicated `PRIVACY_HMAC_SECRET` so a compromised web host cannot forge `MainGuardDO` leases.
- **WHATWG `new URL()` dot-segment normalization:** `new URL(".../tenant-1/../tenant-2/erase")` collapses `..` before route matching; Guard 2 Mutation #3 therefore tests percent-encoded traversal `tenant-1%2F..%2Ftenant-2` AND raw dot-segment rejection on `request.url`.

---

> **Tracking scope (`Ref #14038`, `Ref #14053` — NOT `Closes #14038`, NOT `Closes #14053`):** This slice closes out **Gate 2** of `#14038`, closes the **`EC-4`** engineering contract gap (Art. 17 erasure, Art. 15 DSAR export manifest, and 30-day pseudonymous tombstone TTL), flips `dispatch-staging.soleur.ai` to active PQC monitoring, and brings `#14053` **`L1a`** (`EC-1..EC-5`, `DPIA-1`) to **counsel-ready draft status** in-repo. Both `#14038` and `#14053` stay **OPEN** until external counsel sign-off, active-account Cloudflare Service-Specific Terms verification, Gate 3 lockstep `docs/legal/*` publication, and Gate 3 live production runtime (`RunStateRepository` Postgres + Hetzner runner bridge + live DR drill) complete.

## Overview

With PR `#14213` merged on `main` (`62b339c2169f1fc774e65dacb7047785709a61d5`), ADR-344 Gate 2 live staging verification is complete on the main `Soleur` Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`): 28 staging resources live with 0-drift plan, `dispatch-staging.soleur.ai` gated behind Cloudflare Zero Trust Access (HTTP `401` unauthenticated, HTTP `202` accepted on `live-staging-smoke.ts --live`), live `/health` returning HTTP `200`, and `120/120` offline tests covering all `51/51` `ADR-344 §4` conformance scenarios and `7/7` `§2.3` provisional pilot DR drills. On `#14053`, operator gates `T1a` and `T1b` are verified complete; **only `L1a` (pre-Gate-3 legal verification: `EC-1..EC-5` & `DPIA-1`) remains open.**

This plan executes the highest-leverage, strictly bounded next slice ruled by CTO (`T1–T4`) and CLO (`L1–L4`):

1. **Gate 2 Qualification Closeout (`#14038`):** Promote `ADR-344` from `status: proposed` to `status: adopting` (CTO Ruling T2 — keeping `adopting -> accepted` gated on Gate 3 live `RunStateRepository`, Hetzner bridge, live DR drill, and `L1a` clearance per `ADR-166`), commit the formal Gate 2 Qualification Report (`knowledge-base/engineering/audits/2026-12-15-adr-344-gate2-qualification-report.md`), update `/health` surface/mode metadata (`surface: "factory-orchestrator-gate2"`, `mode: "staging-qualified"`), and flip `dispatch-staging.soleur.ai` from `"not-yet-deployed"` to `"active"` in `scripts/encryption-posture-ledger.json` following today's live `X25519MLKEM768` probe (CTO Ruling T4).
2. **`EC-4` Art. 17/15 Worker Privacy Contract & 30-Day Pseudonymous Tombstone Enforcement (`#14038`, `#14053`):** Close the concrete `EC-4` engineering gap so counsel reviews an executable, tested contract rather than prose promises (CTO Ruling T3 + CLO Ruling L2):
   - Bound erased-tenant tombstones to **30 days** (`2_592_000` seconds) with **SHA-256 `tenantIdHash` minimization** (`v1/erased-tenants/<tenantIdHash>.tombstone`, payload `{ tenantIdHash, erasedAtIso, expiresAtIso }` — classified as pseudonymous personal data under GDPR Art. 4(5), never anonymised) enforced both via a new alphabetically first R2 lifecycle rule `erased-tenants-30d` in `apps/factory-orchestrator/infra/storage.tf` (guarded by `main.test.sh` + negative mutations `M28`/`M29`) and via explicit fail-closed runtime `expiresAtIso` validation in `CloudflareR2ArtifactStore.isTenantErased`.
   - Implement `exportTenantManifest(tenantId, options?)` on `ArtifactStore` / `CloudflareR2ArtifactStore` (metadata-only, mandatory trailing-`/` prefix isolation, zero raw artifact bodies, zero tombstone keys, stateless `v1:<classIdx>[:<r2Cursor>]` pagination with `default 1000`, `max 5000`, and next-class `limit: 1` peek).
   - Expose two fail-closed, cross-isolate replay-protected HTTP endpoints on `FactoryOrchestratorWorker` (`worker/src/index.ts`): `POST /v1/privacy/tenants/:tenantId/erase` and `POST /v1/privacy/tenants/:tenantId/export-manifest`, authenticated via `MAIN_GUARD_INTERNAL_SECRET` with dedicated cryptographic HMAC domain `"soleur-factory/v1/privacy"`, direction `"control-plane-to-worker"`, durable `"privacy"` nonce scope in `CallbackInboxDO`, streaming `16 KiB` `readCapped()`, `cache-control: no-store`, and zero query-string allowance.
3. **Pre-Gate-3 `L1a` Counsel-Ready Legal Drafting Package (`#14053`):** Author and commit all five internal draft/evidence artifacts ruled by CLO (`L1–L4`) — keeping `PA-42` honestly **`NOT LIVE` for personal data** and keeping `docs/legal/*`, Eleventy mirrors, `LEGAL_DOC_SHAS`, and `TC_VERSION` (`2.6.2`) **completely untouched** (CLO Ruling L3):
   - `knowledge-base/legal/data-processing-agreements/cloudflare.md` (`EC-1` blocked vendor DPA snapshot, explicitly scoped to `PA-42` Factory Orchestrator)
   - `knowledge-base/legal/audits/2026-12-15-cloudflare-factory-tia-controller-memo.md` (`EC-2` TIA + controller/processor allocation memo)
   - `knowledge-base/legal/audits/2026-12-15-dpia-1-screening-factory-orchestrator-pa42.md` (`EC-3` Art. 35 DPIA-1 screening memo)
   - `knowledge-base/legal/drafts/2026-12-15-pa42-docs-legal-lockstep-draft.md` (`EC-5` staged unpublished `docs/legal/*` redlines + mirror/SHA checklist)
   - `knowledge-base/legal/drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md` (`EC-1..EC-5` operator-ready external counsel questionnaire)
   - Append-only updates to `knowledge-base/legal/article-30-register.md` (`PA-42`, Cloudflare Vendor Mapping, Register Maintenance item 19) and `knowledge-base/legal/compliance-posture.md` (preserving `Cloudflare Inc` columns 1–4 verbatim for `scripts/lint-encryption-posture.py` parity).

## Stack Skills

- `soleur:typescript-node` (matched `apps/factory-orchestrator/worker/tsconfig.json`; zero-dep strict `workerd` TypeScript, `bun test`, `tsc --noEmit`)
- `soleur:nextjs-react` (`stack=nextjs; dirs=apps/web-platform` — detected repo-wide; this PR does NOT edit `apps/web-platform/`, so Next.js/React edits are out of scope)

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub Issues & PRs verified live (`2026-12-15`):** `#14038` (`OPEN`), `#14053` (`OPEN`, with `T1a` verified `2026-12-13` and `T1b` verified `2026-12-15`; ONLY `L1a` open), `#13980` (`OPEN`, Milestone `Phase 4: Validate + Scale`). PR `#14213` merged (`2026-12-15T18:14:34Z`, `62b339c2169f1fc774e65dacb7047785709a61d5`); PR `#14050` merged (`9f262d3ed3`).
- **Collision Pre-Check:** `collision-precheck.sh 14053` and `14038` reported only PR `#14236` (this branch's own PR `feat-one-shot-14038-14053-gate3-prep`), `foreign=none`.
- **Correction caught by CLO live check:** Current `TC_VERSION` in `apps/web-platform/lib/legal/tc-version.ts` is **`2.6.2`** (bumped `2026-12-13` by PR `#14128` / `#14087`), NOT `2.6.1`. All 2026-12-15 legal records cite `2.6.2`.
- **Live read-only PQC verification:** `bash scripts/probe-pqc-compliance.sh --host dispatch-staging.soleur.ai` exited `0` (`pqc-provider-probe verdict: clean backend=openssl targets=1 regressions=0 errors=0`). In `scripts/lib/pqc_probe/evaluate.py`, leaving `"probe_status": "not-yet-deployed"` on a DNS-resolved live host flags `newly_live` drift in ledger mode; flipping to `"active"` resolves active staleness.
- **Current test & lint baseline on `main`:** `bun test apps/factory-orchestrator/worker/` (`120 pass / 0 fail`, `2,312` assertions in `274ms`); `bash scripts/lint-legal-registers.sh` (`11/11 PASS`); `python3 scripts/lint-encryption-posture.py` (`28 stores, 30 connections, 0 failing -> PASS`); `bash plugins/soleur/test/c4-count-parity.test.sh` (`13/13 PASS`).
- **Code-level gaps verified in `apps/factory-orchestrator/`:**
  - `worker/src/compounding-pipeline.ts` writes `v1/erased-tenants/${cleanTenant}.tombstone` with raw `tenantId` and no TTL; `isTenantErased()` checks only `obj !== null`.
  - `worker/test/compounding-r2.test.ts` hardcodes `"v1/erased-tenants/tenant-race.tombstone"` and `{ tenantId, erasedAtIso }` in the Dekker post-put race test; BOTH key and body must migrate to v2 SHA-256 tombstone format (`await buildErasedTenantTombstoneKey("tenant-race")` + `{ tenantIdHash, erasedAtIso, expiresAtIso }`), asserting zero `tombstone_parse_fail_closed` events.
  - `worker/test/helpers.ts` `FakeR2Bucket` default `lifecycleRules` lacks `{ prefix: "v1/erased-tenants/", maxAgeDays: 30 }`.
  - `worker/src/cf-adapters.ts` hardcodes the `DurableCallbackInboxPort` / `CallbackInboxDO` nonce scope union to `"callback" | "main_guard_edge"` across **5 sites** (`DurableCallbackInboxPort.checkAndRecordNonce`, `DoStorageCallbackInbox.checkAndRecordNonce`, `createDurableNonceStoreAdapter`, `CallbackInboxDO.fetch`, `CloudflareDurableCallbackInboxClient.checkAndRecordNonce`).
  - `worker/src/index.ts` has no privacy routes, `jsonResponse()` omits `cache-control: no-store`, and `/health` returns `surface: "factory-orchestrator-gate1", mode: "contract-harness"` (zero tests assert those two string values; `probe-health.ts` checks `status === "ok"` only).
  - `worker/src/telemetry.ts` copies `extra` string values without stripping `\x00-\x1f\x7f\u2028\u2029`.
  - `infra/storage.tf` defines 3 lifecycle rules (`forensic-transcripts-30d`, `stage-manifests-90d`, `structured-evidence-90d`) and NO `erased-tenants-30d` rule. `infra/main.test.sh` enforces exact equality with `EXPECTED_LIFECYCLE_RULES`, strict alphabetical sorting by `id`, `seen_lifecycles == 1`, and already defines mutations `M1..M27`.

### Property List & Cut List (Phase 0.6b Mechanism Minimality Gate)

**Property List (observable outcomes required):**
1. **P1 (Honest Gate 2 Closeout):** Gate 2 offline conformance (`51/51` §4, `7/7` §2.3 DR) and live staging receipts (28 resources, 0 drift, Access `401`/`202`, `/health` `200`) are durably documented in a Gate 2 Qualification Report and reflected in `ADR-344` (`status: adopting`, preserving Gate 3 acceptance gates per `ADR-166`).
2. **P2 (Live PQC Regression Monitoring):** `dispatch-staging.soleur.ai` is enrolled as `probe_status: "active"` in `scripts/encryption-posture-ledger.json` with zero `newly_live` drift, refreshed `in_transit.pqc_evidence`, and updated R2 lifecycle evidence.
3. **P3 (Executable `EC-4` Privacy Contract & Bounded Tombstone Retention):** Erased-tenant tombstones contain only SHA-256 `tenantIdHash`, `erasedAtIso`, and `expiresAtIso` with a hard **30-day** ceiling enforced both in R2 lifecycle (`erased-tenants-30d`, alphabetically first in `storage.tf` + `main.test.sh` `M28`/`M29`) and at runtime (`isTenantErased` fail-closed on corrupt JSON); `FactoryOrchestratorWorker` exposes fail-closed HMAC-authenticated `POST /v1/privacy/tenants/:tenantId/erase` and `POST /v1/privacy/tenants/:tenantId/export-manifest` ready for Gate 3 `account-delete.ts` / DSAR wiring.
4. **P4 (Counsel-Ready `L1a` Package with Honest Non-Activation):** All five `EC-1..EC-5` / `DPIA-1` internal draft artifacts and append-only register/posture updates are committed, `scripts/lint-legal-registers.sh` and `scripts/lint-encryption-posture.py` pass with 0 errors, and `docs/legal/*`, Eleventy mirrors, `LEGAL_DOC_SHAS`, and `TC_VERSION` (`2.6.2`) remain untouched until Gate 3.

**Cut List (mechanisms rejected before design or during Plan Review):**
- *Dedicated `PRIVACY_HMAC_SECRET` Cloudflare Worker secret binding + Doppler secret* -> **CUT for Gate 2**: `verifyCanonicalHmacHeader` (`worker/src/workflow.ts`) already signs `domain` + `direction` + `method` + `path` + `timestamp` + `nonce` + `opKey` + `executionEpoch` + `bodyHash`. Reusing `MAIN_GUARD_INTERNAL_SECRET` with dedicated `domain: "soleur-factory/v1/privacy"` and `direction: "control-plane-to-worker"` buys full cryptographic domain separation with zero new Terraform secret bindings or Doppler secret drift. *(Gate 3 follow-up note: evaluate minting a dedicated `PRIVACY_HMAC_SECRET` before granting `apps/web-platform` production signing access.)*
- *Widening `GuardRefusalReason` in `contracts.ts` for `"art17_purge_incomplete"` / `"artifact_bucket_not_configured"`* -> **CUT at Plan Review (YAGNI)**: neither is thrown via `GuardRefusalError`, and widening would drift from `main-guard-do.ts` `ALLOWED_GUARD_REFUSAL_REASONS`.
- *Placing runtime constants in `contracts.ts`* -> **CUT at Plan Review**: `dispatch-sink.ts` imports runtime helpers from `contracts.ts`; keeping `contracts.ts` type-only and exporting runtime privacy constants from `compounding-pipeline.ts` keeps `dist/dispatch-sink.js` byte-for-byte unchanged.
- *Gate 3 Supabase Postgres `RunStateRepository` migrations, `ADR-309` extensions, and `apps/web-platform/infra/tunnel.tf` Hetzner bridge* -> **CUT** (CTO T1 Option A): deferred to Gate 3 PR after `L1a` counsel clearance.
- *C4 diagram (`model.c4`/`views.c4`) container additions* -> **CUT** (CTO T4 Option 4A): deferred to Gate 3 production cutover.
- *Premature edits to `docs/legal/*`, Eleventy mirrors, `LEGAL_DOC_SHAS`, `TC_VERSION`* -> **CUT** (CLO L3): `PA-42` remains `NOT LIVE` for personal data.
- *Live cloud IaC mutation on `apps/factory-orchestrator/infra/` in this PR* -> **CUT** (CTO T1/T3): live staging sync remains gated on explicit per-command authorization per `hr-menu-option-ack-not-prod-write-auth` before agent execution.

### Precedent-Diff & Verify-the-Negative Summary (Deepen-Plan §§4.4, 4.45)

- **Precedent-Diff (`index.ts` & `dispatch-sink.ts`):** Aligned `/v1/privacy/tenants/:tenantId/{erase,export-manifest}` with `/v1/callbacks/stage` (`index.ts`) and `/v1/dispatch` (`dispatch-sink.ts`): `"cache-control": "no-store"` on `jsonResponse()`, empty-secret `503` guard before Web Crypto `importKey`, streaming `16 KiB` `readCapped()`, auth-before-lookup before `503 artifact_bucket_not_configured`, and closed-allowlist JSON body checks rejecting `FORBIDDEN_PROTO_KEYS`.
- **Verify-the-Negative (`§4.45`):** Audited 18 negative claims against worktree files. 15 confirmed cleanly; 3 contradictions caught and fixed directly in this deepened plan (`telemetry.ts` `\u2028`/`\u2029` + raw `tenantId`/`route` leak; `main.test.sh` `M23`/`M24` -> `M28`/`M29` and `seen_lifecycles`/`scan_files({})`; `cf-adapters.ts` 5 sites of `checkAndRecordNonce`).

### Applicable Institutional Learnings & Conventions

- `2026-12-15-cloudflare-access-custom-domain-probe-aliasing-and-r2-lifecycle-order.md`: R2 lifecycle rules MUST be sorted alphabetically by `id` (`erased-tenants-30d` before `forensic-transcripts-30d`); NEVER import shared helpers from `worker/src/index.ts`.
- `2026-12-12-cloudflare-worker-redaction-isolation-and-review-fixes.md`: Use lexicographic key cursors (`key > cursor`) in paginated R2 fakes; use low-entropy synthetic secrets (`synthSecret()`); test `export default.fetch` across sequential calls.
- `2026-12-09-hosted-tier-parked-draft-privacy-and-erasure-overclaim-bypassed-sentence-regex.md`: Never claim `"legal ... complete"` while external counsel review remains open.
- `2026-08-04-the-pr-that-fixed-unmeasured-claims-shipped-three-of-them.md` (`ADR-166`): Never claim live verification for offline harness tests or NDA-gated attestations.
- `2026-10-23-pr-plan-skip-sentinel-and-four-review-defect-classes.md`: `apps/factory-orchestrator/infra/.pr-plan-skip` skips `terraform-plan` in CI while keeping offline `validate` + `main.test.sh` active.
- `scripts/lint-legal-registers.sh` Assertion (c): Zero `DETERMINATION_PATTERN` tokens (`Art. 33`, `Article 33`, `4(12)`, `33(5)`) inside `knowledge-base/legal/audits/` memos; place breach-clause counsel questions in `data-processing-agreements/cloudflare.md` and `drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md`.
- `knowledge-base/project/glossary.md`: Use settled terms (`Register`, `WORM`, `Run`/`Trigger`/`Runner`/`Task`).

### Open Code-Review Overlap (Phase 1.7.5)

None — queried `gh issue list --label code-review --state open --limit 200` against all planned edit paths; 0 matches.

## Decisions & Rulings (CTO & CLO)

Persisted in `knowledge-base/project/specs/feat-one-shot-14038-14053-gate3-prep/decision-challenges.md`:

- **T1 (technical):** Ruled by CTO agent, 2026-12-15: Option A (Gate 2 closeout + Pre-Gate-3 `L1a` counsel-ready package + `EC-4` Worker privacy contract & `storage.tf` tombstone TTL).
- **T2 (technical):** Ruled by CTO agent, 2026-12-15: Option 2B (flip `ADR-344` `proposed -> adopting`, keeping `adopting -> accepted` gated on Gate 3 live `RunStateRepository`, Hetzner bridge, live DR drill, and `L1a` clearance).
- **T3 (technical):** Ruled by CTO agent, 2026-12-15: Option 3A (full Worker Art. 17/15 endpoints + bounded tombstone TTL + `erased-tenants-30d` in `storage.tf` + `main.test.sh` HCL guard/mutations, deferring live staging apply to agent execution after explicit per-command authorization or Gate 3).
- **T4 (technical):** Ruled by CTO agent, 2026-12-15: Option 4A (flip `dispatch-staging.soleur.ai` `probe_status` to `"active"` in `scripts/encryption-posture-ledger.json`; defer C4 `model.c4`/`views.c4` additions to Gate 3).
- **L1 (operator: legal-risk):** Ruled by CLO agent, 2026-12-15: Option L1-A — author and commit all five `L1a` counsel-ready draft/evidence artifacts with strict `NOT LIVE` / `DRAFT — requires external counsel review` banners and `lint-legal-registers.sh` Assertion (c) hygiene.
- **L2 (operator: legal-risk):** Ruled by CLO agent, 2026-12-15: Option L2-A — bound erased-tenant tombstones to **30 days** (`2_592_000`s, `erased-tenants-30d`) storing SHA-256 `tenantIdHash` + `erasedAtIso` + `expiresAtIso` only (classified as pseudonymous Art. 4(5) personal data, never anonymised), dual-enforced via R2 lifecycle and fail-closed runtime `isTenantErased`, under Art. 6(1)(c) with Art. 6(1)(f) fallback routed to external counsel.
- **L3 (operator: legal-risk):** Ruled by CLO agent, 2026-12-15: Keep `docs/legal/*`, Eleventy mirrors, `LEGAL_DOC_SHAS`, and `TC_VERSION` (`2.6.2`) completely untouched while `PA-42` remains synthetic staging only (`NOT LIVE` for personal data).
- **L4 (operator: legal-risk):** Ruled by CLO agent, 2026-12-15: Apply append-only merge-conditioned replacement wording to `article-30-register.md` and `compliance-posture.md` (preserving `Cloudflare Inc` cols 1–4 verbatim).

## Proposed Solution & Technical Approach

### Files to Create (7)

1. `knowledge-base/engineering/audits/2026-12-15-adr-344-gate2-qualification-report.md` — Formal Gate 2 Qualification Report recording offline conformance (`51/51` §4 scenarios, `7/7` §2.3 DR targets, `workflow-validator.ts`), live staging receipt (28 resources on `Soleur` `66d4f93f`, 0-drift plan, Access `401`/`202` smoke, `/health` `200`, `X25519MLKEM768` PQC clean), `ADR-344` `proposed -> adopting` rationale (CTO T2), and explicit Gate 3 exit gates (`#14038`, `#14053` `L1a`).
2. `apps/factory-orchestrator/worker/test/privacy-endpoints.test.ts` — Unit & integration test suite (importing `./no-network.ts`) covering `POST /v1/privacy/tenants/:tenantId/erase`, `POST /v1/privacy/tenants/:tenantId/export-manifest`, auth-before-lookup HMAC domain separation (`soleur-factory/v1/privacy` vs `main-guard` / `callback` domain rejection), durable cross-isolate `"privacy"` nonce anti-replay across two isolates, empty-secret `503`, query-string (`?foo=1` and bare `?`) & raw dot-segment & percent-encoded `tenant-1%2F..%2Ftenant-2` refusal, streaming `16 KiB` body cap, unknown-key / `FORBIDDEN_PROTO_KEYS` / invalid `maxItems` / malformed cursor `400` refusal, `cache-control: no-store` on all responses, `tenant-1` vs `tenant-10` prefix isolation, idempotent re-erase (`200` refreshing `expiresAtIso`), `503 art17_purge_incomplete`, `503 artifact_bucket_not_configured` (strictly post-auth), and multi-page cursor pagination (`count === maxItems` -> `truncated: false`, `count === maxItems + 1` -> `truncated: true` + `nextCursor`, zero phantom final page, erased `200` short-circuit).
3. `knowledge-base/legal/data-processing-agreements/cloudflare.md` — `EC-1` blocked Cloudflare DPA & Service-Specific Terms evidence snapshot (`customer_content_status: blocked`, `clo_disposition: pending-external-counsel`, explicitly scoped to **PA-42 Factory Orchestrator** — distinguishing it from existing active `Soleur` account `66d4f93f` CDN/edge-proxy and R2 state roles whose billing profile was confirmed `2026-12-13` as Jikigai, France).
4. `knowledge-base/legal/audits/2026-12-15-cloudflare-factory-tia-controller-memo.md` — `EC-2` Chapter V Transfer Impact Assessment (*Schrems II* / EDPB 01/2020) & Controller/Processor allocation memo (code-verified data-flow table, symbol citations only, unsalted SHA-256 tombstone confirmation-attack vs rotation-safety note reinforcing Art. 4(5) classification, zero `DETERMINATION_PATTERN` tokens).
5. `knowledge-base/legal/audits/2026-12-15-dpia-1-screening-factory-orchestrator-pa42.md` — `EC-3` Art. 35(3) + WP248 rev.01 (9 criteria) + CNIL list DPIA-1 screening memo (mirroring `2026-06-11-dpia-screening-operator-inbox-triage.md`, flagging mandatory full-DPIA trigger at multi-tenant Segment B partner scale, naming all 3 residual risks, zero `DETERMINATION_PATTERN` tokens).
6. `knowledge-base/legal/drafts/2026-12-15-pa42-docs-legal-lockstep-draft.md` — `EC-5` staged unpublished lockstep redlines for `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, Eleventy mirror parity checklist, `LEGAL_DOC_SHAS` repin checklist, and `tc-version-bump-policy.md` check (`TC_VERSION` `2.6.2`).
7. `knowledge-base/legal/drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md` — `EC-1..EC-5` operator-ready external counsel engagement questionnaire with target decision deadlines, verified-vs-unverified evidence matrix, non-R2 residual windows (7d Workflows, 24h `CallbackInboxDO`, live `MainGuardDO` repo metadata), Art. 15(3)/20 metadata-only vs body-export question, written-LIA trigger if Art. 6(1)(f) is chosen over Art. 6(1)(c), and `recommended-tools.md` (`#vendor-msa-review`, `#dsar-request`) specialist links.

### Files to Edit (16)

1. `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md` — Flip frontmatter `status: proposed` -> `status: adopting`, update status banner explaining Gate 1 + Gate 2 completion (`2026-12-15`) and the two-step `proposed -> adopting -> accepted` Gate 3 acceptance bar (CTO Ruling T2).
2. `apps/factory-orchestrator/worker/src/contracts.ts` — Add **pure erased TypeScript types only** (zero runtime constants so `dist/dispatch-sink.js` stays byte-identical): `TenantManifestExportOptions`, `TenantManifestArtifactEntry`, `TenantManifestExport`, and `exportTenantManifest(tenantId: string, options?: TenantManifestExportOptions): Promise<TenantManifestExport>` on `ArtifactStore`.
3. `apps/factory-orchestrator/worker/src/workflow.ts` — Widen `HmacDirection` union with `"control-plane-to-worker"` (and reject `CONTROL_OR_SEP_RE` in `opKey`/`executionEpoch` inside `verifyCanonicalHmacHeader`).
4. `apps/factory-orchestrator/worker/src/cf-adapters.ts` — Export `DurableNonceScope = "callback" | "main_guard_edge" | "privacy"` + `ALLOWED_NONCE_SCOPES` / `isDurableNonceScope` and apply across all **5 sites**: `DurableCallbackInboxPort.checkAndRecordNonce`, `DoStorageCallbackInbox.checkAndRecordNonce`, `createDurableNonceStoreAdapter`, `CallbackInboxDO.fetch`, and `CloudflareDurableCallbackInboxClient.checkAndRecordNonce`.
5. `apps/factory-orchestrator/worker/src/telemetry.ts` — Sanitize `[\x00-\x1f\x7f\u2028\u2029]` in string tag/extra values inside `buildSentryCompatibleEvent` to prevent Unicode line-separator log injection.
6. `apps/factory-orchestrator/worker/src/compounding-pipeline.ts` —
   - Export runtime constants `PRIVACY_HMAC_DOMAIN = "soleur-factory/v1/privacy"`, `ERASED_TENANT_TOMBSTONE_TTL_MS = 30 * 24 * 60 * 60 * 1000`, and `async function buildErasedTenantTombstoneKey(tenantId: string)` (validating `assertSegmentId` before SHA-256 hashing).
   - Order `ALL_RETENTION_CLASSES` alphabetically: `["forensic-transcripts", "stage-manifests", "structured-evidence"]`.
   - Update `purgeTenantArtifacts` to write `{ tenantIdHash, erasedAtIso, expiresAtIso }` (`nowMs + ERASED_TENANT_TOMBSTONE_TTL_MS`) under `v1/erased-tenants/${tenantIdHash}.tombstone`; on `!verifiedEmpty`, emit `art17_purge_incomplete` with `extra: { tenantIdHash, deletedCount, pagesScanned }` (never raw `tenantId`).
   - Update `isTenantErased` with **explicit fail-closed parser** (NEVER calling `isTimestampExpiredOrInvalid`): parse JSON inside `try/catch`, verify `isRecord(parsed)`, `parsed["tenantIdHash"] === expectedHash`, `typeof parsed["expiresAtIso"] === "string"`, `length <= 64`, `!CONTROL_OR_SEP_RE.test(expiresAtIso)`, and `Number.isFinite(Date.parse(expiresAtIso))`; on ANY mismatch or parse error, emit `tombstone_parse_fail_closed` (`surface: "r2_artifact_store"`, `extra: { tenantIdHash }`, never raw `tenantId`) and return **`true` (fail closed)**; return `false` ONLY when `this.nowMs() >= expiresAtMs`.
   - Implement `exportTenantManifest(tenantId, options?)`: validate `cleanTenant = assertSegmentId`, `maxItems` (default `1000`, integer `1..5000`, fail closed `400 invalid_envelope_value`), and optional stateless cursor `v1:<classIdx>[:<r2Cursor>]` (`length <= 1024`, `!CONTROL_OR_SEP_RE`, `^v1:([0-2])(?::(.+))?$`, fail closed `400 invalid_envelope_value`); if `isTenantErased` -> return `{ schemaVersion: "1.0", tenantId: cleanTenant, erased: true, artifacts: [], truncated: false }`; enumerate per retention class with mandatory trailing `/` prefix, verify every `obj.key` matches `!CONTROL_OR_SEP_RE && R2_ARTIFACT_KEY_RE` and `parts.length === 6 && parts[1] === cls && parts[2] === cleanTenant` (throwing `GuardRefusalError("cross_tenant_read_refused", 403)` before any slice/return), peek subsequent classes with `limit: 1` when `artifacts.length === maxItems` and `!page.truncated` so `truncated === true` iff `nextCursor !== undefined` and at least one more object exists (using `exactOptionalPropertyTypes` conditional spread for `nextCursor`).
7. `apps/factory-orchestrator/worker/src/index.ts` —
   - Add `"cache-control": "no-store"` to `jsonResponse()`.
   - Update `/health` response to `{ status: "ok", surface: "factory-orchestrator-gate2", mode: "staging-qualified" }`.
   - Add `privacyNonceStore: BoundedNonceStore` to `WorkerRuntimeState`.
   - Add `parsePrivacyRoute(pathname)` (strict 6-segment split, NO `decodeURIComponent`, matching `/v1/privacy/tenants/<rawTenantId>/(erase|export-manifest)`) and unified 11-step fail-closed privacy gate:
     1. Origin pinning (`404 origin_not_found`)
     2. `parsePrivacyRoute(url.pathname)` + reject `url.search !== "" || request.url.includes("?")` + reject raw `/../` or `/./` dot segments before `?` (`404 not_found`)
     3. `request.method !== "POST"` (`405 method_not_allowed`)
     4. Empty `MAIN_GUARD_INTERNAL_SECRET` guard (`503 privacy_not_configured`, before Web Crypto `importKey`)
     5. Streaming `readCapped(request, 16 * 1024)` (`413 payload_too_large` + `privacy_payload_refusal` telemetry)
     6. Auth-before-lookup `verifyCanonicalHmacHeader` (`domain: PRIVACY_HMAC_DOMAIN`, `direction: "control-plane-to-worker"`, `method: "POST"`, `path: url.pathname`, `opKey: request.headers.get("soleur-op-key") ?? ""`, `executionEpoch: request.headers.get("x-soleur-execution-epoch") ?? "0"`, durable `"privacy"` nonce scope) -> `401` + `privacy_auth_refusal` telemetry (`surface: "privacy_api"`, closed-vocabulary `extra: { route: "privacy_erase" | "privacy_export_manifest" }`, NEVER `url.pathname` or `:tenantId`)
     7. `assertSegmentId(rawTenantId, "tenantId")` (`400 invalid_segment_id`)
     8. Closed-allowlist JSON body parser (empty bytes -> `{}`; reject invalid JSON, non-plain objects, `FORBIDDEN_PROTO_KEYS`, unknown keys -> `400 invalid_envelope_value`; `/erase` allows `{}` only; `/export-manifest` allows optional `maxItems` and `cursor` only)
     9. `env.artifactBucket === undefined` (`503 artifact_bucket_not_configured`, strictly post-auth)
     10. Execute `CloudflareR2ArtifactStore` inside `try/catch (GuardRefusalError)` mapping `err.reason` / `err.statusCode` without echoing `err.message`.
     11. `/erase` returns `200 { status: "erased", tenantId, deletedCount, pagesScanned, verifiedEmpty: true, tombstoneInstalled: true }` (including idempotent repeat calls) or `503 { status: "incomplete", reason: "art17_purge_incomplete", tenantId, deletedCount, pagesScanned, verifiedEmpty: false, tombstoneInstalled: true }`; `/export-manifest` returns `200` with `TenantManifestExport` (both active and `erased: true`).
8. `apps/factory-orchestrator/worker/dist/index.js` — Deterministic rebuild via `bun apps/factory-orchestrator/worker/scripts/build-worker.ts` (verify `dist/dispatch-sink.js` stays byte-identical via `git diff` + `--check`).
9. `apps/factory-orchestrator/worker/test/helpers.ts` — Add `{ prefix: "v1/erased-tenants/", maxAgeDays: 30 }` first alphabetically in `FakeR2Bucket`'s default `lifecycleRules`.
10. `apps/factory-orchestrator/worker/test/compounding-r2.test.ts` — Update Dekker post-put race test to write v2 tombstone (`await buildErasedTenantTombstoneKey("tenant-race")` + `{ tenantIdHash, erasedAtIso, expiresAtIso }`, asserting `0` `tombstone_parse_fail_closed` events) and add unit tests for SHA-256 `tenantIdHash` minimization, 30-day expiry (`nowMs >= expiresAtMs` -> `false`), fail-closed corrupt-JSON / missing-`expiresAtIso` / mismatched-`tenantIdHash` tombstone (`true`), `FakeR2Bucket` 30d lifecycle sweep, and `exportTenantManifest` edge cases.
11. `apps/factory-orchestrator/infra/storage.tf` — Add `id = "erased-tenants-30d"` (`enabled = true`, `prefix = "v1/erased-tenants/"`, `delete_objects_transition.condition = { max_age = 2592000, type = "Age" }`) placed **first alphabetically** in `cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu` (leaving `stage-manifests-90d` and `structured-evidence-90d` blocks verbatim for `M16`).
12. `apps/factory-orchestrator/infra/main.test.sh` — Add `"erased-tenants-30d": ("v1/erased-tenants/", 2592000)` to `EXPECTED_LIFECYCLE_RULES` and add negative mutations **`M28_erased_tenants_tombstone_ttl_widened`** (multi-line block anchor on `erased-tenants-30d` changing `2592000 -> 7776000`) and **`M29_erased_tenants_lifecycle_order_drift`** (swapping `erased-tenants-30d` after `forensic-transcripts-30d`), expanding matrix to `M1..M29`.
13. `apps/factory-orchestrator/README.md` — Update overview/layout/R2 prefix docs to reflect Gate 2 completion, `ADR-344` `status: adopting`, `v1/erased-tenants/${tenantIdHash}.tombstone` (30d TTL), and `POST /v1/privacy/tenants/:tenantId/{erase,export-manifest}`.
14. `scripts/encryption-posture-ledger.json` — Flip `soleur_endpoints[]` entry `dispatch-staging.soleur.ai` from `probe_status: "not-yet-deployed"` to `probe_status: "active"` (moving `#14038` into `notes` with `2026-12-15` live `X25519MLKEM768` measurement); refresh stale `"awaiting live staging probe"` phrasing on `connections[]` `dispatch-staging.soleur.ai` `in_transit.pqc_evidence` (preserving `pqc_kex: "classical-exception"` and `pqc_exception`); update `cloudflare_r2_bucket.factory_artifact_store_eu` `evidence` to include `30d v1/erased-tenants/ (erased-tenants-30d)`.
15. `knowledge-base/legal/article-30-register.md` — Apply exact CLO Ruling L4 drafted replacement wording for Cloudflare Vendor Mapping, `PA-42` (referencing `ADR-344` `status: adopting`), and Register Maintenance item 19.
16. `knowledge-base/legal/compliance-posture.md` — Apply exact CLO Ruling L4 drafted replacement wording (frontmatter `last_updated: 2026-12-15`, header comments, Legal Documents table, `Cloudflare Inc` cols 5–6 preserving cols 1–4 verbatim, Active Compliance Items `#14038` row).

### Implementation Phases

#### Phase 1: `EC-4` Privacy Contract, Tombstone Minimization & Worker Endpoints (RED -> GREEN)
1. Write failing tests in `apps/factory-orchestrator/worker/test/privacy-endpoints.test.ts` and extend `apps/factory-orchestrator/worker/test/compounding-r2.test.ts` + `test/helpers.ts` (`FakeR2Bucket` 30d `v1/erased-tenants/` rule).
2. Implement changes in `contracts.ts` (pure types), `workflow.ts`, `cf-adapters.ts` (all 5 `checkAndRecordNonce` sites via `DurableNonceScope`), `telemetry.ts` (control/separator stripping), `compounding-pipeline.ts`, and `index.ts` (11-step privacy gate + `cache-control: no-store` + `/health` Gate 2 metadata).
3. Rebuild `worker/dist/index.js` via `bun apps/factory-orchestrator/worker/scripts/build-worker.ts`; verify `dist/dispatch-sink.js` is unchanged, `--check` passes, `bun test apps/factory-orchestrator/worker/` passes, strict `workerd` `tsc --noEmit` passes, and `node apps/factory-orchestrator/worker/scripts/probe-health.ts` prints `"status":"ok"`.

#### Phase 2: R2 Tombstone Lifecycle HCL, Closed-Set Guard & PQC Ledger Update
1. Add `erased-tenants-30d` first alphabetically in `apps/factory-orchestrator/infra/storage.tf`.
2. Update `EXPECTED_LIFECYCLE_RULES` and add `M28`/`M29` in `apps/factory-orchestrator/infra/main.test.sh`; run `bash apps/factory-orchestrator/infra/main.test.sh`.
3. Update `scripts/encryption-posture-ledger.json` (`soleur_endpoints[]`, `connections[].in_transit.pqc_evidence`, and `factory_artifact_store_eu` `evidence`); run `python3 scripts/lint-encryption-posture.py` and `bash scripts/lint-encryption-posture.test.sh`.

#### Phase 3: Gate 2 Qualification Closeout (`ADR-344`, Report & README)
1. Update `ADR-344` frontmatter `status: adopting` and status banner (CTO T2).
2. Author `knowledge-base/engineering/audits/2026-12-15-adr-344-gate2-qualification-report.md` and update `apps/factory-orchestrator/README.md`.

#### Phase 4: Pre-Gate-3 `L1a` Counsel-Ready Legal Drafting Package & Register Updates
1. Author the 5 CLO Ruling L1 artifacts (`data-processing-agreements/cloudflare.md`, `audits/2026-12-15-cloudflare-factory-tia-controller-memo.md`, `audits/2026-12-15-dpia-1-screening-factory-orchestrator-pa42.md`, `drafts/2026-12-15-pa42-docs-legal-lockstep-draft.md`, `drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md`) using code-verified data-flow tables, symbol-only citations (zero line numbers), explicit `NOT LIVE` / `DRAFT — requires external counsel review` banners, and zero `DETERMINATION_PATTERN` tokens in `audits/`.
2. Apply exact CLO Ruling L4 replacement wording to `knowledge-base/legal/article-30-register.md` and `knowledge-base/legal/compliance-posture.md` (preserving `Cloudflare Inc` cols 1–4 verbatim).
3. Verify `bash scripts/lint-legal-registers.sh`, `python3 scripts/lint-encryption-posture.py`, `bash plugins/soleur/test/c4-count-parity.test.sh`, `bash plugins/soleur/test/infra-validation-detect.test.sh`, and confirm `git diff -- docs/legal/ plugins/soleur/docs/pages/legal/ apps/web-platform/lib/legal/ apps/web-platform/infra/tunnel.tf apps/web-platform/server/inngest/` is empty.

## User-Brand Impact

- **If this lands broken, the user experiences:** (a) A broken Art. 17 erasure or Art. 15 DSAR export contract on `FactoryOrchestratorWorker` (`erase`/`export-manifest`) or a fail-open tombstone expiry bug would block compliant GDPR deletion or allow truncated/incomplete DSAR exports when Gate 3 activates; (b) inaccurate legal register wording claiming `PA-42` is live or counsel-cleared would misstate Soleur's legal posture to regulators and Segment B design partners.
- **If this leaks, the user's data is exposed via:** (a) Cross-tenant prefix confusion (`tenant-1` matching `tenant-10`), percent-encoded path traversal, or missing auth-before-lookup on `/v1/privacy/tenants/:tenantId/{erase,export-manifest}` leaking another tenant's artifact manifest or triggering unauthorized erasure; (b) raw `tenantId` stored indefinitely in `v1/erased-tenants/` tombstones or echoed in `privacy_auth_refusal` / `tombstone_parse_fail_closed` / `art17_purge_incomplete` Sentry telemetry; (c) unverified `dispatch-staging.soleur.ai` TLS KEX regression going undetected if left `not-yet-deployed` in the PQC ledger.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Cross-tenant privacy/erasure boundaries, Cloudflare DPA/Chapter V legal posture, and `scripts/encryption-posture-ledger.json` are customer-trust and regulatory-survival surfaces where a single-tenant failure or false compliance claim causes irreversible brand damage (`single-user incident`, matching Gate 1/2 and `ADR-344`). `requires_cpo_signoff: true` is satisfied by CPO plan-time sign-off (`APPROVED` with conditions C1–C4 folded); `soleur:engineering:review:user-impact-reviewer` will run at review time.

## Target-User Impact

Segment B design partners (non-technical founders and small teams delegating production software delivery to Soleur's Persistent AI CTO) depend on verifiable GDPR Art. 15/17 data-subject rights, bounded retention, and honest sub-processor disclosures before entrusting customer repositories to the ADR-344 Factory Orchestrator. Closing the `EC-4` erasure/export contract and delivering a complete, counsel-ready `L1a` legal package removes the remaining internal engineering and drafting blockers to Gate 3 legal sign-off without prematurely exposing customer data or violating `#13980`'s soft freeze.

## Infrastructure (IaC)

### Terraform changes
- **Existing root:** `apps/factory-orchestrator/infra/` (`cloudflare ~> 5.30`, `doppler ~> 1.21`, `random ~> 3.6`; R2 state backend `soleur-terraform-state`, key `factory-orchestrator/terraform.tfstate` on Soleur account `66d4f93f7397f196544e9fe84c3557c2`).
- **Modified resources:**
  - `apps/factory-orchestrator/infra/storage.tf`: add `erased-tenants-30d` rule (`prefix = "v1/erased-tenants/"`, `max_age = 2592000`, `type = "Age"`, `enabled = true`) placed first alphabetically in `cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu`.
  - `apps/factory-orchestrator/infra/worker.tf` (indirect via `content_sha256 = filesha256(local.worker_dist_file)`): picks up rebuilt `apps/factory-orchestrator/worker/dist/index.js` on the next staged IaC deployment (`dist/dispatch-sink.js` stays byte-identical).
- **New sensitive variables:** None (privacy endpoints reuse existing `MAIN_GUARD_INTERNAL_SECRET` with cryptographic domain separation `soleur-factory/v1/privacy` — zero new Doppler or Terraform secrets).

### Apply path
- **Path:** Deferred in-place staging IaC update (automated agent execution of live cloud apply on `apps/factory-orchestrator/infra/` is **NOT** executed in this PR; it awaits explicit per-command go-ahead per `hr-menu-option-ack-not-prod-write-auth` before agent execution, or bundles into the Gate 3 cutover deployment). Zero downtime and zero blast radius: staging serves zero customer traffic (`PA-42` `NOT LIVE`), and R2 lifecycle rules + Worker script uploads update in place with `0` destroyed.

### Host fan-out
- Not applicable — zero `terraform_data` SSH provisioners and zero Hetzner fleet hosts touched (`apps/web-platform/infra/` is untouched).

### Distinctness / drift safeguards
- `apps/factory-orchestrator/infra/.pr-plan-skip` keeps CI `infra-validation.yml` running offline `validate` (`terraform fmt -check`, `terraform validate`, `bash main.test.sh`) without requiring live Cloudflare credentials on PRs.
- `apps/factory-orchestrator/infra/main.test.sh` enforces closed-set `EXPECTED_LIFECYCLE_RULES` exact match, alphabetical `id` sorting (`erased-tenants-30d` -> `forensic-transcripts-30d` -> `stage-manifests-90d` -> `structured-evidence-90d`) to prevent Cloudflare R2 API response-order drift, and `build-worker.ts --check` bundle parity.
- State stays in `soleur-terraform-state` on `Soleur` account `66d4f93f7397f196544e9fe84c3557c2` (never `Soleur Keyward` `ef4cdddb9aae42cb52055c99a4e8b912`, never retiring legacy account `4d5ba6f0`).
- **Staged convergence commands (execute ONLY after explicit per-command operator authorization `G3-op1`):**
  - Plan: `doppler run -p soleur -c prd_terraform -- terraform -chdir=apps/factory-orchestrator/infra plan -input=false`
  - Apply (when authorized): `doppler run -p soleur -c prd_terraform -- terraform -chdir=apps/factory-orchestrator/infra apply -input=false`

### Vendor-tier reality check
- Cloudflare R2 Paid and Workers Paid are already active on `Soleur` account `66d4f93f7397f196544e9fe84c3557c2` (`#14053` `T1a` verified `2026-12-13`). R2 supports up to 1,000 lifecycle rules per bucket; this change moves from 3 to 4 rules (`$0` incremental cost).

## Observability

```yaml
liveness_signal:
  what: "FactoryOrchestratorWorker GET /health HTTP 200 JSON (status=ok, surface=factory-orchestrator-gate2, mode=staging-qualified) + weekly PQC TLS 1.3 X25519MLKEM768 probe on dispatch-staging.soleur.ai"
  cadence: "per-request probe via worker/scripts/probe-health.ts (offline CI/Check 10) and weekly scheduled pqc-provider-probe workflow (live staging endpoint)"
  alert_target: "CI required check failure (offline) and GitHub action-required issue / Sentry via pqc-provider-probe (live PQC regression)"
  configured_in: "apps/factory-orchestrator/worker/src/index.ts (GET /health), apps/factory-orchestrator/worker/scripts/probe-health.ts, scripts/encryption-posture-ledger.json (soleur_endpoints[dispatch-staging.soleur.ai])"

error_reporting:
  destination: "Cloudflare Workers Logs (`observability.logs.enabled = true`, `invocation_logs = false` in `apps/factory-orchestrator/infra/worker.tf`) receiving structured Sentry-compatible JSON emitted by `apps/factory-orchestrator/worker/src/telemetry.ts` (`createDefaultSentrySink` -> `console.error/warn/info`); privacy & erasure emitters emit closed-vocabulary route/reason codes and `tenantIdHash` only (zero raw `tenantId`, URL path, or secret echo). Direct Sentry SDK / Better Stack Logpush shipping lands at Gate 3 cutover."
  fail_loud: "HTTP 400 (invalid_segment_id / unknown_envelope_field_refused / prototype_pollution_refused / invalid_envelope_value), HTTP 401 (invalid_signature / timestamp_out_of_window / nonce_replay), HTTP 403 (cross_tenant_read_refused), HTTP 404 (origin_not_found / not_found), HTTP 405 (method_not_allowed), HTTP 410 (tenant_erased on /v1/callbacks/stage), HTTP 413 (payload_too_large), HTTP 500 (internal_error), HTTP 503 (privacy_not_configured / artifact_bucket_not_configured / art17_purge_incomplete) with JSON { reason } and cache-control: no-store"

failure_modes:
  - mode: "Unauthorized or replayed call to /v1/privacy/tenants/:tenantId/{erase,export-manifest} or cross-domain HMAC reuse"
    detection: "In-surface Worker auth-before-lookup gate emits privacy_auth_refusal structured telemetry event (reason, surface=privacy_api, extra.route in {privacy_erase, privacy_export_manifest} — never url.pathname or raw tenantId) before any R2 read/write"
    alert_route: "Cloudflare Workers Logs (observability.logs); direct Sentry/Better Stack forwarding (Layer 1 / Layer 2) wires at Gate 3 cutover"
  - mode: "Art. 17 purgeTenantArtifacts leaves residual R2 objects or hits per-call maxPages budget"
    detection: "In-surface CloudflareR2ArtifactStore.purgeTenantArtifacts emits art17_purge_incomplete (level=error, surface=r2_artifact_store, extra: { tenantIdHash, deletedCount, pagesScanned } — no raw tenantId) and HTTP endpoint returns 503 { status: incomplete, reason: art17_purge_incomplete, verifiedEmpty: false }"
    alert_route: "Cloudflare Workers Logs (observability.logs) + caller pending-erasure redrive (Gate 3 PA-39 pattern)"
  - mode: "Corrupt, hash-mismatched, or unparseable erased-tenant tombstone JSON in R2, or cross-tenant R2 key read"
    detection: "In-surface CloudflareR2ArtifactStore.isTenantErased fails closed (returns true) emitting tombstone_parse_fail_closed (tenantIdHash only); assertCanonicalTenantKey emits cross_tenant_read_refused before returning 403"
    alert_route: "Cloudflare Workers Logs (observability.logs)"
  - mode: "R2 lifecycle rule order or TTL drift in apps/factory-orchestrator/infra/storage.tf"
    detection: "CI infra-validation.yml offline validate job runs apps/factory-orchestrator/infra/main.test.sh closed-set HCL guard + M1..M35 mutation matrix"
    alert_route: "GitHub Actions CI (Layer 6 — PR blocking check failure)"
  - mode: "TLS 1.3 X25519MLKEM768 regression on live dispatch-staging.soleur.ai"
    detection: "scripts/probe-pqc-compliance.sh --ledger scripts/encryption-posture-ledger.json active endpoint probe"
    alert_route: "GitHub Actions scheduled PQC workflow (Layer 6) -> GitHub action-required issue"

logs:
  where: "Cloudflare Workers observability logs (observability.logs.enabled = true, invocation_logs = false in apps/factory-orchestrator/infra/worker.tf so request bodies/headers are never logged) + sanitized structured JSON telemetry events emitted by createDefaultSentrySink"
  retention: "Cloudflare Workers Paid default real-time log retention (invocation_logs disabled; privacy/erasure emitters log opaque tenantIdHash & closed-vocabulary codes only); R2 artifacts and tombstones bounded by 30d/90d lifecycle rules"

discoverability_test:
  command: node apps/factory-orchestrator/worker/scripts/probe-health.ts
  expected_output: '"status":"ok"'
```

*Observability layer citation (`hr-observability-layer-citation`):* Canonical Soleur 7-layer stack — Layer 1 (Sentry) and Layer 2 (Better Stack) are NOT yet directly wired to `apps/factory-orchestrator` in Gate 2 synthetic staging (runtime Worker events emit JSON to Cloudflare Workers Logs via `observability.logs` with `invocation_logs = false`, and Gate 3 cutover wires direct Layer 1/Layer 2 shipping); Layer 6 (GitHub Actions CI) executes offline `probe-health.ts`, `bun test`, `main.test.sh`, and the scheduled `scripts/probe-pqc-compliance.sh` live TLS 1.3 `X25519MLKEM768` check against `dispatch-staging.soleur.ai`. Zero SSH commands required.

## Architecture Decision (ADR/C4)

### ADR
- **Amend `ADR-344`** (`knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`): flip frontmatter `status: proposed` -> `status: adopting` and update the status banner to record Gate 1 (`CONDITIONAL PASS`, PR `#14050`) + Gate 2 completion (`51/51` §4 conformance, `7/7` §2.3 offline DR drills, 28 live staging resources on `Soleur` account `66d4f93f` with 0-drift plan and Access `401`/`202` smoke via PR `#14213`), clarifying the two-step `proposed -> adopting -> accepted` gate (CTO Ruling T2: `accepted` waits for Gate 3 live `RunStateRepository`, Hetzner bridge, live DR drill, and `#14053` `L1a` closure). No new ADR ordinal is minted.

### C4 views
- **No C4 edit in this PR (CTO Ruling T4 Option 4A), backed by full 3-file read (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and green `bash plugins/soleur/test/c4-count-parity.test.sh` (`13/13 PASS`):**
  - *(a) External human actors checked:* `founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser` — no new human actor interacts with the synthetic-only Gate 2 staging Worker.
  - *(b) External systems/vendors checked:* `cloudflare`, `doppler`, `github`, `sentry`, `betterstack` — all already modeled in `model.c4` and `views.c4`; `model.c4` already documents `factory-orchestrator` Terraform state on the `Soleur` Cloudflare account.
  - *(c) Containers/data stores checked:* `apps/factory-orchestrator/infra/` is currently a synthetic-only staging harness (`ALLOWED_SYNTHETIC_STAGING_TENANT_ID`, stub `runRepo`, disposable `dispatch-sink.tf`) with zero production traffic from `platform.webapp`; adding it to production `containers` view now would misrepresent live topology. Full C4 container/edge modeling (`platform.infra.factoryOrchestrator`, `MainGuardDO`, EU R2/Queues) is a mandatory deliverable of the Gate 3 production cutover PR.
  - *(d) Actor↔surface access relationships checked:* Unchanged (`app.soleur.ai` does not route to `factory-orchestrator` yet).
  - *(e) Derived cardinalities:* `bash plugins/soleur/test/c4-count-parity.test.sh` ran green (`13 passed, 0 failed`); zero workflow/agent/monitor counts move in this PR.

### Sequencing
- `ADR-344` moves to `status: adopting` now; `adopting -> accepted` and C4 container modeling land together in Gate 3 once `L1a` closes and live Postgres + Hetzner runner wiring ships.

## Encryption Posture

```yaml
at_rest:
  - store: cloudflare_r2_bucket.factory_artifact_store_eu
    mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II
    evidence: "apps/factory-orchestrator/infra/storage.tf resource cloudflare_r2_bucket.factory_artifact_store_eu (jurisdiction = eu, location = weur) + cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu (30d v1/erased-tenants/ erased-tenants-30d, 30d v1/forensic-transcripts/, 90d v1/stage-manifests/, 90d v1/structured-evidence/); Cloudflare R2 AES-256-GCM attestation at https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/ retrieved_on 2026-12-13; tombstone keys/bodies contain SHA-256 tenantIdHash + timestamps only (compounding-pipeline.ts buildErasedTenantTombstoneKey)"
    defends_against: "Physical-media compromise in Cloudflare EU infrastructure and unbounded storage of erased-tenant identifiers past 30 days"
    does_not_defend: "A leaked R2/Workers API token, an application-layer read via the bound Worker, or Cloudflare US corporate importer Chapter V posture (pre-Gate-3 L1a verification tracked on #14053); provider-managed keys are not customer-held keys"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed at-rest encryption; SOC 2 Type II report is NDA-gated"

in_transit:
  - connection: "factory-orchestrator / staging-smoke -> dispatch-staging.soleur.ai"
    enforced_at: "apps/factory-orchestrator/worker/src/workflow.ts dispatchStageOverTunnel + apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts + apps/factory-orchestrator/worker/src/dispatch-sink.ts"
    tls: "TLS 1.3 (X25519MLKEM768 live-measured 2026-12-15 via scripts/probe-pqc-compliance.sh --host dispatch-staging.soleur.ai; min TLS 1.2 enforced by Cloudflare edge)"
    cert_verification: "on"
    does_not_defend: "Compromised Cloudflare Access service token or leaked FACTORY_DISPATCH_HMAC_SECRET; edge TLS terminates at Cloudflare before Worker execution"
    disclosed_as: not-publicly-claimed
  - connection: "control-plane -> FactoryOrchestratorWorker /v1/privacy/tenants/:tenantId/{erase,export-manifest} (design-time contract; ledger connections[] entry lands at Gate 3 when apps/web-platform caller exists for Guard 3 enforced_at resolution)"
    enforced_at: "apps/factory-orchestrator/worker/src/index.ts buildWorkerHandler (/v1/privacy/tenants/*) + apps/factory-orchestrator/worker/src/workflow.ts verifyCanonicalHmacHeader (domain=soleur-factory/v1/privacy, direction=control-plane-to-worker)"
    tls: "HTTPS origin pinning (WORKER_ORIGIN) + Cloudflare edge TLS 1.2+/1.3; directional 9-field HMAC-SHA256 + durable nonce replay protection"
    cert_verification: "on"
    does_not_defend: "Compromised MAIN_GUARD_INTERNAL_SECRET held by both control plane and Worker (Gate 3 evaluates minting dedicated PRIVACY_HMAC_SECRET before granting apps/web-platform signing access); edge TLS terminates at Cloudflare"
    disclosed_as: not-publicly-claimed
```

*(No `exception` block needed: zero `plaintext-exception` stores and zero `cert_verification: off` connections introduced; pre-existing `pqc_exception` on `dispatch-staging.soleur.ai` in `scripts/encryption-posture-ledger.json` remains valid with `expires_on: 2027-03-06` and `tracking_issue: #14038`.)*

## Guard Contract

### Guard 1 — R2 Erased-Tenant Tombstone Lifecycle & Closed-Set HCL Guard (`apps/factory-orchestrator/infra/main.test.sh`)

**Property.** `cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu` declares exactly the four enabled `Age` lifecycle rules — including `erased-tenants-30d` (`v1/erased-tenants/`, `max_age = 2592000`) — in strict alphabetical `id` order, with zero drift against `EXPECTED_LIFECYCLE_RULES`.

**Assembly.** Every `cloudflare_r2_bucket_lifecycle` resource block parsed from all `*.tf` files in `apps/factory-orchestrator/infra/` flows through `scan_files()` in `apps/factory-orchestrator/infra/main.test.sh`, which parses `rules[]`, builds `found[rid] = (prefix, age)` and `rule_ids`, and asserts exact dict equality `found == EXPECTED_LIFECYCLE_RULES`, uniqueness `len(set(rule_ids)) == len(rule_ids)`, strict alphabetical sort `rule_ids == sorted(rule_ids)`, and non-vacuity via `seen_lifecycles == 1` plus the `MUTATIONS` (`M1..M29`) harness.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Widen `erased-tenants-30d` `max_age` in `storage.tf` from `2592000` (30d) to `7776000` (90d) anchored uniquely on the `erased-tenants-30d` rule block (`M28_erased_tenants_tombstone_ttl_widened`) | RED (`lifecycle rule mismatch`) |
| 2 | Reorder `erased-tenants-30d` after `forensic-transcripts-30d` in `storage.tf` (`M29_erased_tenants_lifecycle_order_drift`) | RED (`must be sorted alphabetically by id`) |
| 3 | Add a second non-compliant lifecycle rule after a compliant `erased-tenants-30d` (or delete `erased-tenants-30d` while keeping the other 3 rules) | RED |
| 4 | Guard own-dispatch / vacuity mutation: invoke `scan_files({})` with zero `.tf` files (`M23_empty_dir_floor`) -> must report `"floor: scanned 0 .tf files"` / `seen_lifecycles == 0` rather than passing vacuously | RED |
| 5 | Harness mutation: replace `EXPECTED_LIFECYCLE_RULES` comparison in `main.test.sh` with a no-op -> `M28` and `M29` negative mutation self-tests must fail (`did not trigger expected violation`) | RED |
| 6 | Non-canonical must-PASS input: `storage.tf` with extra benign HCL comments / whitespace reformatted via `terraform fmt` keeping all 4 alphabetical rules intact | GREEN |

### Guard 2 — Worker Privacy Endpoint Auth-Before-Lookup, Domain Separation & Replay Guard (`apps/factory-orchestrator/worker/src/index.ts` & `cf-adapters.ts`)

**Property.** No HTTP request to `/v1/privacy/tenants/:tenantId/erase` or `/v1/privacy/tenants/:tenantId/export-manifest` can execute any R2 read, list, write, or delete without first passing origin pinning, strict 6-segment route matching (no `decodeURIComponent`), empty-query/raw-dot-segment rejection, `POST` method check, non-empty secret guard, `16 KiB` streaming body cap, and directional `PRIVACY_HMAC_DOMAIN` HMAC-SHA256 verification backed by a cross-isolate `"privacy"` nonce replay store.

**Assembly.** Every HTTP request enters `buildWorkerHandler().fetch()` in `apps/factory-orchestrator/worker/src/index.ts`, which dispatches `/v1/privacy/tenants/*` through a single `parsePrivacyRoute()` + unified 11-step privacy gate invoking `readCapped(request, PRIVACY_MAX_BYTES)` and `verifyCanonicalHmacHeader({ domain: PRIVACY_HMAC_DOMAIN, direction: "control-plane-to-worker", nonceStore: privacyNonceStore, ... })` (backed by `CallbackInboxDO` `"privacy"` scope via `DurableNonceScope` across all 5 `cf-adapters.ts` sites when `env.durableInbox` is configured) **before** validating `tenantId`, parsing JSON, checking `env.artifactBucket`, or constructing `CloudflareR2ArtifactStore`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Replay a valid `MAIN_GUARD_HMAC_DOMAIN` (`worker-to-do`) or `CALLBACK_HMAC_SECRET` (`runner-to-worker`) signature against `/v1/privacy/tenants/tenant-1/erase` | RED (HTTP `401 invalid_signature`, `0` R2 calls) |
| 2 | Replay an identical valid privacy request (same nonce) across two separate Worker isolate handlers sharing `CallbackInboxDO` | RED (second call HTTP `401 nonce_replay`, `0` R2 calls on replay) |
| 3 | Reorder / traversal check: send unauthenticated request with percent-encoded traversal (`tenant-1%2F..%2Ftenant-2`), raw dot-segment (`/../`), bare `?` / query string (`?tenant=tenant-2`), or `>16 KiB` chunked body -> must fail before any `artifactBucket` method is invoked (spy count === `0`) | RED (HTTP `401`/`404`/`413`, `0` R2 calls) |
| 4 | Add a second privacy route (`/v1/privacy/tenants/:tenantId/export-manifest`) after a compliant `/erase` route and probe it without HMAC auth -> must also refuse fail-closed | RED (HTTP `401`, `0` R2 calls) |
| 5 | Guard own-dispatch / vacuity mutation: stub `verifyCanonicalHmacHeader` to return `{ ok: true }` -> bad-signature & cross-domain tests in `privacy-endpoints.test.ts` must fail | RED |
| 6 | Non-canonical must-PASS input: valid HMAC-signed `POST /v1/privacy/tenants/tenant-alt-99/export-manifest` with `{ "maxItems": 50 }` body and distinct nonce/timestamp within `±300s` | GREEN (HTTP `200`, `cache-control: no-store`) |

### Guard 3 — Tombstone Pseudonymization, 30-Day Fail-Closed Expiry & Art. 15 Prefix-Isolation Guard (`apps/factory-orchestrator/worker/src/compounding-pipeline.ts`)

**Property.** Erased-tenant tombstones never persist a raw `tenantId` in R2 keys or JSON bodies, expire deterministically at 30 days (failing closed on malformed JSON, mismatched `tenantIdHash`, or unparseable `expiresAtIso`), and `exportTenantManifest(tenantId)` never returns objects belonging to another tenant (`tenant-1` vs `tenant-10`), tombstone objects, or raw artifact bodies.

**Assembly.** All tombstone writes, reads, and DSAR manifest listings flow exclusively through `CloudflareR2ArtifactStore` (`buildErasedTenantTombstoneKey`, `purgeTenantArtifacts`, `isTenantErased`, `exportTenantManifest`) in `apps/factory-orchestrator/worker/src/compounding-pipeline.ts`, using `assertSegmentId` + SHA-256 `tenantIdHash`, `ERASED_TENANT_TOMBSTONE_TTL_MS`, explicit fail-closed timestamp parsing (never `isTimestampExpiredOrInvalid`), and mandatory trailing-`/` prefixes `v1/${cls}/${cleanTenant}/` verified by `R2_ARTIFACT_KEY_RE` and `parts[1] === cls && parts[2] === cleanTenant` prior to any slice/return.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Inspect raw R2 storage map after `purgeTenantArtifacts("tenant-secret-42")`: assert no key or value under `v1/erased-tenants/` contains substring `"tenant-secret-42"` | RED if raw `tenantId` leaks |
| 2 | Advance clock `nowMs` past `erasedAtMs + 30d` (valid expiry -> `isTenantErased === false`), AND write corrupt JSON / missing `expiresAtIso` / mismatched `tenantIdHash` under `buildErasedTenantTombstoneKey(t)` -> `isTenantErased` MUST fail closed (`true`) and emit `tombstone_parse_fail_closed` with `tenantIdHash` only | RED if expiry ignored OR corrupt JSON fails open |
| 3 | Seed `tenant-1` AND `tenant-10` artifacts across all 3 retention classes + tombstone; call `exportTenantManifest("tenant-1")` -> must return only `tenant-1` metadata (zero `tenant-10` keys, zero tombstone keys, zero `content` bodies) | RED if prefix lacks trailing `/` or exposes bodies/tombstones |
| 4 | Guard own-dispatch / vacuity mutation: inject a malformed R2 fake that returns a `tenant-2` key for `v1/structured-evidence/tenant-1/` -> `exportTenantManifest("tenant-1")` must throw `GuardRefusalError("cross_tenant_read_refused", 403)` rather than silently returning it | RED |
| 5 | Non-canonical must-PASS input: `exportTenantManifest("tenant-clean-empty")` for a non-erased tenant with 0 artifacts returns `{ schemaVersion: "1.0", tenantId: "tenant-clean-empty", erased: false, artifacts: [], truncated: false }` | GREEN |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] Review #14053 L1a acceptance criteria and #14038 Gate 3 prerequisites, then plan and execute the next scoped slice." | Phases 1–4, CTO T1–T4, CLO L1–L4 | mapped |
| 2 | "[issue #14053 L1a] Authorize verifying Cloudflare DPA & Service-Specific Terms on the active `Soleur` account" | Phase 4 (`data-processing-agreements/cloudflare.md` blocked snapshot + `counsel-brief-14053-ec1-ec5.md` EC-1 verification checklist); live dashboard attestation & external counsel sign-off stay operator-only on `#14053` | mapped |
| 3 | "[issue #14053 L1a] completing DPIA-1 screening" | Phase 4 (`audits/2026-12-15-dpia-1-screening-factory-orchestrator-pa42.md` + `article-30-register.md` / `compliance-posture.md`) | mapped |
| 4 | "[issue #14053 L1a] engaging external counsel on items EC-1 through EC-5" | Phase 4 (`drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md` + `audits/2026-12-15-cloudflare-factory-tia-controller-memo.md` + Phases 1–2 `EC-4` Worker/R2 contract); actual counsel retention & fee approval stay `operator (legal-risk)` on `#14053` | mapped |
| 5 | "[issue #14053 L1a] publishing lockstep updates to public legal notices" | Phase 4 (`drafts/2026-12-15-pa42-docs-legal-lockstep-draft.md` staged unpublished redline); actual `docs/legal/*` publication is **descoped — justification: CLO Ruling L3 forbids publishing public notices while PA-42 remains NOT LIVE for personal data (synthetic staging only); staged draft publishes in lockstep at Gate 3 activation** | descoped — justification: CLO Ruling L3 forbids publishing public notices while PA-42 remains NOT LIVE for personal data (synthetic staging only); staged draft publishes in lockstep at Gate 3 activation |
| 6 | "[issue #14038 Gate 2] Gate 2 — Provider Selection & Conformance Qualification (Before `ADR-344` `proposed` -> `accepted`)" | Phase 3 (`2026-12-15-adr-344-gate2-qualification-report.md`, `ADR-344` `status: proposed -> adopting` per CTO Ruling T2, `/health` Gate 2 metadata, `README.md`) | mapped |
| 7 | "[issue #14038 Gate 3] All applicable safety-critical acceptance scenarios in `ADR-344 §4` passing before authorizing customer production execution" | Phases 1–2 (`EC-4` Art. 17/15 privacy contract + PQC active monitoring); live Gate 3 Postgres `RunStateRepository`, Hetzner Tunnel bridge (`tunnel.tf`), and live DR drill are **descoped — justification: CTO Ruling T1 Option A defers Gate 3 production runtime wiring until `L1a` counsel package (`EC-1..EC-5`) clears to avoid mutating production `tunnel.tf`/DB surfaces ahead of counsel review** | descoped — justification: CTO Ruling T1 Option A defers Gate 3 production runtime wiring until `L1a` counsel package (`EC-1..EC-5`) clears to avoid mutating production `tunnel.tf`/DB surfaces ahead of counsel review |
| 8 | "[issue #14038 Gate 3] Keep `~74` legacy internal Inngest crons untouched (zero big-bang rewrite)" | Preserved across all phases — zero edits under `apps/web-platform/server/inngest/` or `apps/web-platform/infra/*inngest*` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 1: `contracts.ts`, `workflow.ts`, `cf-adapters.ts`, `telemetry.ts`, `compounding-pipeline.ts`, `index.ts`, `dist/index.js`, `privacy-endpoints.test.ts`, `compounding-r2.test.ts`, `helpers.ts` | "Review #14053 L1a acceptance criteria and #14038 Gate 3 prerequisites, then plan and execute the next scoped slice" + asks 4 & 7 (`EC-4` tombstone retention & Art. 15/17 DSAR export/erasure contract) | asked |
| Phase 2: `apps/factory-orchestrator/infra/storage.tf`, `apps/factory-orchestrator/infra/main.test.sh` | asks 1 & 4 (`EC-4` R2 lifecycle ceiling for `v1/erased-tenants/` + closed-set HCL guard per CTO T3 & CLO L2) | asked |
| Phase 2: `scripts/encryption-posture-ledger.json` (`dispatch-staging.soleur.ai` `not-yet-deployed -> active`, `pqc_evidence` refresh, R2 lifecycle evidence) | — | inferred — justification: CTO Ruling T4 & `scripts/lib/pqc_probe/evaluate.py` enforce `newly_live` drift detection on live DNS endpoints (`dispatch-staging.soleur.ai` deployed by PR #14213 and measured clean today) and `lint-encryption-posture.py` requires accurate R2 lifecycle evidence |
| Phase 3: `ADR-344`, `2026-12-15-adr-344-gate2-qualification-report.md`, `apps/factory-orchestrator/README.md` | ask 6 ("Gate 2 — Provider Selection & Conformance Qualification") & ask 1 | asked |
| Phase 4: `cloudflare.md`, `2026-12-15-cloudflare-factory-tia-controller-memo.md`, `2026-12-15-dpia-1-screening-factory-orchestrator-pa42.md`, `2026-12-15-pa42-docs-legal-lockstep-draft.md`, `2026-12-15-counsel-brief-14053-ec1-ec5.md` | asks 2, 3, 4, 5 (`#14053` `L1a` `EC-1..EC-5` & `DPIA-1`) | asked |
| Phase 4: `article-30-register.md`, `compliance-posture.md` | — | inferred — justification: CLO Ruling L4 requires updating declared-ahead-of-processing `PA-42` and Register Maintenance item 19 so legal registers honestly reflect Gate 2 live synthetic-only staging (PR #14213) and the newly committed `L1a` draft/evidence files |

### Split Assessment

- Subsystems touched: 3 — `apps/factory-orchestrator`, `knowledge-base`, `scripts`
- Planned files: 23 (7 created, 16 edited) | Estimated changed lines: ~1,200 (~400 TypeScript/HCL/JSON + ~800 markdown legal/audit drafts)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — boundary is (PR 1) Gate 2 closeout + `EC-4` Worker/R2 privacy contract + PQC ledger vs. (PR 2) `L1a` counsel-ready legal drafting package; **kept as a single PR with rationale:** subsystem count (`3 < 4`) and file count (`23 <= 25`) are within thresholds, the line-count overage is solely prose in the 5 self-contained legal draft documents, and CLO Ruling L2/L4 binds the legal records directly to the exact code/HCL symbols (`erased-tenants-30d`, `buildErasedTenantTombstoneKey`, `exportTenantManifest`, `/v1/privacy/tenants/:tenantId/{erase,export-manifest}`) shipped in Phases 1–2 so every symbol citation is live-verified on HEAD in one atomic PR.

## Acceptance Criteria

### Functional Requirements
- [ ] **AC-1 (`ADR-344` status & Gate 2 report):** `ADR-344` frontmatter is updated to `status: adopting` with an accurate Gate 1/2 status banner explaining the Gate 3 `adopting -> accepted` bar, and `knowledge-base/engineering/audits/2026-12-15-adr-344-gate2-qualification-report.md` records all Gate 2 offline & live staging evidence (PR `#14213`, 28 resources, 0 drift, Access `401`/`202`, `/health` `200`, `X25519MLKEM768` clean).
- [ ] **AC-2 (`EC-4` 30-day pseudonymous tombstones):** `CloudflareR2ArtifactStore.purgeTenantArtifacts(tenantId)` writes `v1/erased-tenants/<tenantIdHash>.tombstone` containing `{ tenantIdHash, erasedAtIso, expiresAtIso }` (`30` days = `2_592_000_000` ms) with zero raw `tenantId` in key or body; `isTenantErased(tenantId)` returns `true` before expiry, `false` at/after `expiresAtIso`, and **fails closed (`true`)** on malformed JSON, mismatched `tenantIdHash`, or missing/invalid `expiresAtIso` (emitting `tombstone_parse_fail_closed` with `tenantIdHash` only).
- [ ] **AC-3 (`EC-4` Art. 15 DSAR manifest export):** `CloudflareR2ArtifactStore.exportTenantManifest(tenantId, options?)` enumerates metadata only across alphabetical `["forensic-transcripts", "stage-manifests", "structured-evidence"]` with mandatory trailing `/` prefixes, pre-truncation `parts[1] === cls && parts[2] === cleanTenant` cross-tenant check, zero raw artifact bodies, zero tombstone keys, `erased: true` short-circuit, and stateless `v1:<classIdx>[:<r2Cursor>]` pagination (`default 1000`, integer `1..5000`, exact next-class `limit: 1` peek so `truncated === true` iff `nextCursor !== undefined` and >= 1 more artifact exists).
- [ ] **AC-4 (`EC-4` Worker HTTP privacy endpoints):** `FactoryOrchestratorWorker` (`worker/src/index.ts`) serves `POST /v1/privacy/tenants/:tenantId/erase` and `POST /v1/privacy/tenants/:tenantId/export-manifest` enforcing the 11-step fail-closed gate (origin `404`, strict 6-segment `parsePrivacyRoute` without `decodeURIComponent` + empty query/bare `?`/raw dot-segment reject `404`, `POST` only `405`, empty-secret guard `503`, streaming `16 KiB` cap `413`, auth-before-lookup `PRIVACY_HMAC_DOMAIN` `control-plane-to-worker` HMAC-SHA256 with cross-isolate `"privacy"` nonce scope across all 5 `cf-adapters.ts` sites `401` + closed-vocabulary `route` telemetry, `assertSegmentId` `400`, closed-allowlist JSON body parser `400`, post-auth `503 artifact_bucket_not_configured`, `503 art17_purge_incomplete` when `!verifiedEmpty`, idempotent re-erase `200`, erased `/export-manifest` `200`, and `cache-control: no-store` on all responses).
- [ ] **AC-5 (R2 tombstone lifecycle HCL & closed-set guard):** `apps/factory-orchestrator/infra/storage.tf` declares `erased-tenants-30d` (`v1/erased-tenants/`, `max_age = 2592000`) **first alphabetically** in `cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu`; `apps/factory-orchestrator/infra/main.test.sh` pins all 4 rules in `EXPECTED_LIFECYCLE_RULES`, passes `M1..M29` negative mutations (including `M28_erased_tenants_tombstone_ttl_widened` and `M29_erased_tenants_lifecycle_order_drift`), and passes `build-worker.ts --check` parity with `dist/dispatch-sink.js` byte-identical.
- [ ] **AC-6 (PQC ledger, telemetry & `/health` metadata):** `scripts/encryption-posture-ledger.json` sets `dispatch-staging.soleur.ai` `probe_status: "active"`, refreshes `connections[]` `pqc_evidence` for `dispatch-staging.soleur.ai`, and updates `factory_artifact_store_eu` `evidence` to list `30d v1/erased-tenants/`; `telemetry.ts` strips `[\x00-\x1f\x7f\u2028\u2029]` from tag/extra strings; `worker/src/index.ts` `/health` returns `status: "ok"`, `surface: "factory-orchestrator-gate2"`, `mode: "staging-qualified"`.
- [ ] **AC-7 (`L1a` counsel-ready legal package):** All 5 artifacts (`data-processing-agreements/cloudflare.md` explicitly scoped to `PA-42`, `audits/2026-12-15-cloudflare-factory-tia-controller-memo.md`, `audits/2026-12-15-dpia-1-screening-factory-orchestrator-pa42.md`, `drafts/2026-12-15-pa42-docs-legal-lockstep-draft.md`, `drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md`) are committed with explicit `DRAFT — requires external counsel review; PA-42 remains NOT LIVE for personal data` banners, symbol-only code citations (zero line numbers), and zero `DETERMINATION_PATTERN` tokens in `audits/`.
- [ ] **AC-8 (Legal registers & untouched boundaries):** `knowledge-base/legal/article-30-register.md` and `knowledge-base/legal/compliance-posture.md` carry the exact CLO Ruling L4 updates with `Cloudflare Inc` columns 1–4 preserved verbatim; `git diff -- docs/legal/ plugins/soleur/docs/pages/legal/ apps/web-platform/lib/legal/ apps/web-platform/infra/tunnel.tf apps/web-platform/server/inngest/` is completely empty.

### Non-Functional Requirements & Quality Gates
- [ ] `bun test apps/factory-orchestrator/worker/` exits `0` (all existing 120 tests + new privacy/tombstone tests passing under `./no-network.ts`).
- [ ] `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check` exits `0` (rebuilding both `dist/index.js` and `dist/dispatch-sink.js` cleanly because `dispatch-sink.ts` transitively imports shared `telemetry.ts` & `workflow.ts` control-char hardening; zero privacy/R2/DO leakage into `dispatch-sink.js`).
- [ ] `apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json` exits `0`.
- [ ] `node apps/factory-orchestrator/worker/scripts/probe-health.ts` prints JSON containing `"status":"ok"` and `"surface":"factory-orchestrator-gate2"` and exits `0`.
- [ ] `bash apps/factory-orchestrator/infra/main.test.sh` exits `0` (`0 failed`, including `M1..M29`).
- [ ] `python3 scripts/lint-encryption-posture.py` and `bash scripts/lint-encryption-posture.test.sh` exit `0`.
- [ ] `bash scripts/lint-legal-registers.sh` exits `0` (0 unresolved markers, 0 unwaived `DETERMINATION_PATTERN` hits).
- [ ] `bash plugins/soleur/test/c4-count-parity.test.sh` and `bash plugins/soleur/test/infra-validation-detect.test.sh` exit `0`.

## Domain Review

**Domains relevant:** Engineering, Legal, Product (single-user-incident CPO sign-off required; zero UI surface touched)

### Engineering (CTO)
**Status:** reviewed (Rulings T1–T4 recorded 2026-12-15)
**Assessment:** Approved Option A scoped slice, `ADR-344` `proposed -> adopting` two-step gate, full `EC-4` Worker + `storage.tf` tombstone lifecycle contract, and `dispatch-staging.soleur.ai` active PQC enrollment while deferring Gate 3 Postgres/Hetzner bridge and C4 edits to Gate 3.

### Legal (CLO)
**Status:** reviewed (Rulings L1–L4 recorded 2026-12-15)
**Assessment:** Approved 5-artifact `L1a` counsel-ready drafting package, 30-day SHA-256 `tenantIdHash` tombstone ceiling (`Art. 4(5)` pseudonymous, fail-closed on corrupt JSON, `Art. 6(1)(c)` with `Art. 6(1)(f)` fallback), untouched `docs/legal/*` / `TC_VERSION` `2.6.2` posture, and exact append-only register/posture wording.

### Product (CPO — single-user-incident sign-off)
**Status:** reviewed — **APPROVED** (2026-12-15; all 4 mechanical conditions C1–C4 folded into deepened plan)
**Assessment:** Aligned with Segment B `#13980` Phase 4 soft freeze (zero off-ICP work, zero UI changes, zero live user blast radius). Delivers an inspectable `EC-4` Art. 15/17 contract with exact cursor pagination and unblocks external counsel handoff (`#14053` `L1a`).

### GDPR / Compliance Gate (`soleur:gdpr-gate`)
**Status:** reviewed — **PASS** (2026-12-15; advisory — not legal advice; zero `compliance/critical` findings)
**Assessment:** Zero Art. 9 triggers; `PA-42` remains `NOT LIVE` for personal data; `docs/legal/*` untouched; telemetry PII/log-injection fixes and `EC-4` non-R2 residual window disclosures folded into the plan.

## Test Scenarios

### Unit Tests (`unit`)
- **T1 (`unit`):** Given a tenant `"tenant-secret-42"`, when `CloudflareR2ArtifactStore.purgeTenantArtifacts("tenant-secret-42")` runs, then the tombstone is written at `v1/erased-tenants/<sha256>.tombstone`, neither key nor JSON body contains `"tenant-secret-42"`, JSON carries `{ tenantIdHash, erasedAtIso, expiresAtIso }` with `expiresAtMs - erasedAtMs === 2_592_000_000`, `isTenantErased` returns `true`, and `FakeR2Bucket.applyLifecycleRules()` reaps it at `30` days.
- **T2 (`unit`):** Given an installed tombstone, when `nowMs` advances to `expiresAtMs` (`+30d`), then `isTenantErased` returns `false`; and given corrupted JSON, missing `expiresAtIso`, invalid `expiresAtIso`, or mismatched `tenantIdHash` under `buildErasedTenantTombstoneKey(t)`, `isTenantErased` fails closed (`true`) and emits `tombstone_parse_fail_closed` with `tenantIdHash` only (zero raw `tenantId`).
- **T3 (`unit`):** Given artifacts for both `"tenant-1"` and `"tenant-10"` across all 3 retention classes, when `exportTenantManifest("tenant-1")` runs, then only `"tenant-1"` metadata entries are returned in alphabetical retention-class order (zero `"tenant-10"` keys, zero tombstone keys, zero raw `content` fields); if a hostile R2 fake injects a `"tenant-2"` key under `"tenant-1"`'s prefix, `exportTenantManifest` throws `GuardRefusalError("cross_tenant_read_refused", 403)` before any truncation.
- **T4 (`unit`):** Given `"tenant-1"` with 3 artifacts across 2 retention classes, when `exportTenantManifest("tenant-1", { maxItems: 3 })` runs, then `artifacts.length === 3`, `truncated === false`, and `nextCursor === undefined`; when `exportTenantManifest("tenant-1", { maxItems: 2 })` runs, then `artifacts.length === 2`, `truncated === true`, `nextCursor` is defined, and passing `{ maxItems: 2, cursor: page1.nextCursor }` returns the remaining 1 artifact with `truncated === false` and `nextCursor === undefined` (zero duplicates, zero skips, zero phantom final page); invalid `maxItems` (`0`, `-1`, `1.5`, `5001`) or malformed `cursor` throws `GuardRefusalError("invalid_envelope_value", 400)`; once erased, `exportTenantManifest("tenant-1")` returns `{ schemaVersion: "1.0", tenantId: "tenant-1", erased: true, artifacts: [], truncated: false }`.

### Integration Tests (`integration`)
- **T5 (`integration`):** Given two independent `FactoryOrchestratorWorker` isolates wired to one `CallbackInboxDO`, when a valid `PRIVACY_HMAC_DOMAIN` (`control-plane-to-worker`) `POST /v1/privacy/tenants/tenant-1/erase` executes on isolate 1, then isolate 1 returns HTTP `200` (`cache-control: no-store`, `status: "erased"`, `verifiedEmpty: true`, `tombstoneInstalled: true`), replaying the identical request on isolate 2 returns HTTP `401` (`nonce_replay`, `cache-control: no-store`) with zero R2 calls, and a fresh signed repeat `/erase` on `"tenant-1"` returns HTTP `200` idempotently (refreshing `expiresAtIso`).
- **T6 (`integration`):** Given an unauthorized or malformed request (missing signature, `MAIN_GUARD_HMAC_DOMAIN` cross-domain signature, wrong direction `worker-to-do`, skewed timestamp `>300s`, query string `?foo=1` or bare `?`, percent-encoded traversal `tenant-1%2F..%2Ftenant-2`, raw dot-segment `/../`, `GET` method, chunked body `>16 KiB`, empty `MAIN_GUARD_INTERNAL_SECRET`, or unknown JSON body key `{ "dryRun": true }` / `FORBIDDEN_PROTO_KEYS`) to either `/v1/privacy/tenants/:tenantId/erase` or `/v1/privacy/tenants/:tenantId/export-manifest`, when dispatched to `export default.fetch`, then the Worker fails closed (`400`/`401`/`404`/`405`/`413`/`503`, `cache-control: no-store`) with zero R2 calls (`r2CallCount === 0`) and closed-vocabulary telemetry (never echoing `url.pathname` or raw `tenantId`).
- **T7 (`integration`):** Given an R2 bucket fake whose post-purge verification still finds a residual key, when authenticated `POST /v1/privacy/tenants/tenant-1/erase` runs, then the Worker returns HTTP `503` (`cache-control: no-store`, `status: "incomplete"`, `reason: "art17_purge_incomplete"`, `verifiedEmpty: false`) and emits `art17_purge_incomplete` telemetry with `tenantIdHash` only.
- **T8 (`integration`):** Given `apps/factory-orchestrator/infra/storage.tf` and `main.test.sh`, when `bash apps/factory-orchestrator/infra/main.test.sh` runs, then `terraform fmt`, `terraform validate`, bundle parity (`index.js` + `dispatch-sink.js`), closed-set HCL guard (`4` alphabetical rules), and all negative mutations `M1..M29` pass (`0 failed`).
- **T9 (`integration`):** Deterministic CLI verification commands:
  - `bun test apps/factory-orchestrator/worker/` -> `0 fail`
  - `node apps/factory-orchestrator/worker/scripts/probe-health.ts` -> prints `"status":"ok"` and `"surface":"factory-orchestrator-gate2"`
  - `python3 scripts/lint-encryption-posture.py` -> `PASS`
  - `bash scripts/lint-legal-registers.sh` -> `all assertions passed`
  - `bash scripts/probe-pqc-compliance.sh --host dispatch-staging.soleur.ai` -> `verdict: clean`

## Dependencies & Risks

- **Pending live staging sync (non-blocking for this PR):** Rebuilding `worker/dist/index.js` and adding `erased-tenants-30d` to `storage.tf` creates a small pending in-place update against the live staging Cloudflare stack until explicit per-command go-ahead authorizes agent-run staging convergence (or Gate 3 cutover). Mitigated: staging is strictly synthetic-only (`PA-42` `NOT LIVE`), `.pr-plan-skip` isolates CI plan runs, `dist/dispatch-sink.js` stays unchanged, and `main.test.sh` verifies full HCL + bundle parity offline.
- **External counsel re-calibration risk (`EC-1..EC-5`):** External counsel may adjust tombstone TTL (`30d`), lawful basis (`Art. 6(1)(c)` vs `6(1)(f)`), or require a full DPIA before Partner #1. Mitigated: TTL is a single constant (`ERASED_TENANT_TOMBSTONE_TTL_MS` + `erased-tenants-30d`) and all 5 legal drafts explicitly carry `DRAFT — requires external counsel review` banners with `PA-42` held `NOT LIVE`.
- **Operator-only authorizations remaining OPEN on `#14053` / `#14038` after this PR merges:**
  1. `L1a-op1` (`operator: legal-risk`): Active-account Cloudflare Service-Specific Terms GA/Beta verification on `Soleur` account `66d4f93f` + external counsel retention/review of `drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md` (`EC-1..EC-5`).
  2. `G3-op1` (`operator: production-mutating`): Explicit per-command go-ahead for agent-executed staging IaC convergence (`erased-tenants-30d` + rebuilt Worker bundle), followed by Gate 3 production cutover PR (Postgres `RunStateRepository`, Hetzner Tunnel bridge, lockstep `docs/legal/*` publication, and live DR drill).

## References

- Tracking issues: `#14038` (ADR-344 Gate 1–3), `#14053` (`L1a` pre-Gate-3 legal verification), `#13980` (Segment B ICP Waves 1–4)
- Governing ADR: `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`
- Prior Gate 1/2 PRs: `#14050` (`9f262d3ed3`), `#14119`, `#14213` (`62b339c216`)
- Decision challenges: `knowledge-base/project/specs/feat-one-shot-14038-14053-gate3-prep/decision-challenges.md`
