---
branch: feat-one-shot-14038-14053-gate3-prep
plan: knowledge-base/project/plans/2026-12-15-feat-adr-344-gate2-closeout-and-pre-gate3-l1a-prep-plan.md
issue: 14038
related: [13980, 14038, 14050, 14053, 14119, 14213]
lane: cross-domain
---

# Tasks: ADR-344 Gate 2 Closeout, EC-4 Art. 17/15 Privacy Contract & Pre-Gate-3 L1a Counsel Package

## Phase 1: EC-4 Privacy Contract, Tombstone Minimization & Worker Endpoints (RED -> GREEN)

- [x] **1.1** Write RED unit and integration tests before implementation:
  - [x] **1.1.1** Create `apps/factory-orchestrator/worker/test/privacy-endpoints.test.ts` (importing `./no-network.ts`) covering `POST /v1/privacy/tenants/:tenantId/erase`, `POST /v1/privacy/tenants/:tenantId/export-manifest`, auth-before-lookup HMAC domain separation (`soleur-factory/v1/privacy` vs `main-guard`/`callback`), cross-isolate `"privacy"` nonce anti-replay across two isolates sharing `CallbackInboxDO`, empty-secret `503`, query-string (`?foo=1` and bare `?`) + raw dot-segment + percent-encoded `tenant-1%2F..%2Ftenant-2` refusal (`404`/`400`), streaming `16 KiB` cap (`413`), unknown-key / `FORBIDDEN_PROTO_KEYS` / invalid `maxItems` / malformed cursor (`400`), `cache-control: no-store` on all statuses, `tenant-1` vs `tenant-10` isolation, idempotent re-erase (`200`), `503 art17_purge_incomplete`, post-auth `503 artifact_bucket_not_configured`, and exact cursor pagination (`count === maxItems`, `count === maxItems + 1`, erased `200`).
  - [x] **1.1.2** Update `apps/factory-orchestrator/worker/test/helpers.ts` to add `{ prefix: "v1/erased-tenants/", maxAgeDays: 30 }` first alphabetically in `FakeR2Bucket` default `lifecycleRules`.
  - [x] **1.1.3** Update `apps/factory-orchestrator/worker/test/compounding-r2.test.ts` Dekker post-put race test to write v2 tombstone (`await buildErasedTenantTombstoneKey("tenant-race")` + `{ tenantIdHash, erasedAtIso, expiresAtIso }`, asserting `0` `tombstone_parse_fail_closed` events) and add RED unit tests for SHA-256 `tenantIdHash` minimization, 30-day expiry (`nowMs >= expiresAtMs` -> `false`), fail-closed corrupt-JSON / missing-`expiresAtIso` / mismatched-`tenantIdHash` tombstones (`true`), 30d lifecycle sweep, and `exportTenantManifest` edge cases.
- [x] **1.2** Update `apps/factory-orchestrator/worker/src/contracts.ts` with pure erased TypeScript types only (`TenantManifestExportOptions`, `TenantManifestArtifactEntry`, `TenantManifestExport`, `ArtifactStore.exportTenantManifest`).
- [x] **1.3** Update `apps/factory-orchestrator/worker/src/workflow.ts` to widen `HmacDirection` with `"control-plane-to-worker"` and guard `opKey`/`executionEpoch` against `CONTROL_OR_SEP_RE` inside `verifyCanonicalHmacHeader`.
- [x] **1.4** Update `apps/factory-orchestrator/worker/src/cf-adapters.ts` to export `DurableNonceScope = "callback" | "main_guard_edge" | "privacy"` + `ALLOWED_NONCE_SCOPES` / `isDurableNonceScope` across all 5 `checkAndRecordNonce` / `CallbackInboxDO.fetch` sites.
- [x] **1.5** Update `apps/factory-orchestrator/worker/src/telemetry.ts` to strip `[\x00-\x1f\x7f\u2028\u2029]` from string tag/extra values inside `buildSentryCompatibleEvent`.
- [x] **1.6** Update `apps/factory-orchestrator/worker/src/compounding-pipeline.ts`:
  - [x] **1.6.1** Export `PRIVACY_HMAC_DOMAIN`, `ERASED_TENANT_TOMBSTONE_TTL_MS` (`30 * 24 * 60 * 60 * 1000`), and `buildErasedTenantTombstoneKey(tenantId)` (calling `assertSegmentId` before SHA-256).
  - [x] **1.6.2** Sort `ALL_RETENTION_CLASSES` alphabetically (`["forensic-transcripts", "stage-manifests", "structured-evidence"]`).
  - [x] **1.6.3** Update `purgeTenantArtifacts` to write `{ tenantIdHash, erasedAtIso, expiresAtIso }` under `v1/erased-tenants/${tenantIdHash}.tombstone` and emit `art17_purge_incomplete` with `extra: { tenantIdHash, deletedCount, pagesScanned }` (never raw `tenantId`).
  - [x] **1.6.4** Update `isTenantErased` with explicit fail-closed JSON/hash/`expiresAtIso` validation (never calling `isTimestampExpiredOrInvalid`), emitting `tombstone_parse_fail_closed` with `extra: { tenantIdHash }` on parse/hash failure.
  - [x] **1.6.5** Implement `exportTenantManifest(tenantId, options?)` with stateless `v1:<classIdx>[:<r2Cursor>]` cursor pagination, `maxItems` validation (`default 1000`, `1..5000`), mandatory trailing `/` prefix, pre-truncation `parts[1] === cls && parts[2] === cleanTenant` guard, next-class `limit: 1` peek, and `exactOptionalPropertyTypes` conditional spreads.
- [x] **1.7** Update `apps/factory-orchestrator/worker/src/index.ts`:
  - [x] **1.7.1** Add `"cache-control": "no-store"` to `jsonResponse()` and update `/health` to `{ status: "ok", surface: "factory-orchestrator-gate2", mode: "staging-qualified" }`.
  - [x] **1.7.2** Add `privacyNonceStore` to `WorkerRuntimeState`, add `parsePrivacyRoute(pathname)` (no `decodeURIComponent`), and implement the 11-step fail-closed gate for `POST /v1/privacy/tenants/:tenantId/erase` and `POST /v1/privacy/tenants/:tenantId/export-manifest` with closed-vocabulary `route` telemetry.
- [x] **1.8** Rebuild `apps/factory-orchestrator/worker/dist/{index,dispatch-sink}.js` via `bun apps/factory-orchestrator/worker/scripts/build-worker.ts` (note: `dist/dispatch-sink.js` also picks up the `telemetry.ts` control-char sanitization and `workflow.ts` `opKey`/`executionEpoch` `CONTROL_OR_SEP_RE` hardening cleanly); verified `--check`, `bun test apps/factory-orchestrator/worker/` (`130 pass / 0 fail`), strict `workerd` `tsc --noEmit`, and `node apps/factory-orchestrator/worker/scripts/probe-health.ts`.

## Phase 2: R2 Tombstone Lifecycle HCL, Closed-Set Guard & PQC Ledger Update

- [x] **2.1** Add `erased-tenants-30d` (`prefix = "v1/erased-tenants/"`, `max_age = 2592000`, `type = "Age"`, `enabled = true`) placed first alphabetically in `apps/factory-orchestrator/infra/storage.tf` (`cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu`), preserving `stage-manifests-90d` and `structured-evidence-90d` blocks verbatim.
- [x] **2.2** Update `apps/factory-orchestrator/infra/main.test.sh` `EXPECTED_LIFECYCLE_RULES` with `"erased-tenants-30d": ("v1/erased-tenants/", 2592000)` and add negative mutations `M28_erased_tenants_tombstone_ttl_widened` (unique multi-line `erased-tenants-30d` block anchor) and `M29_erased_tenants_lifecycle_order_drift`; verify `bash apps/factory-orchestrator/infra/main.test.sh` exits `0` (`35 passed, 0 failed`, `M1..M29`).
- [x] **2.3** Update `scripts/encryption-posture-ledger.json`: flip `soleur_endpoints[]` `dispatch-staging.soleur.ai` `probe_status` from `"not-yet-deployed"` to `"active"` (moving `#14038` into `notes` with `2026-12-15` live `X25519MLKEM768` measurement), refresh `connections[]` `dispatch-staging.soleur.ai` `pqc_evidence`, and update `cloudflare_r2_bucket.factory_artifact_store_eu` `evidence` to include `30d v1/erased-tenants/ (erased-tenants-30d)`; run `python3 scripts/lint-encryption-posture.py` and `bash scripts/lint-encryption-posture.test.sh` (`PASS=394 FAIL=0`).

## Phase 3: Gate 2 Qualification Closeout (`ADR-344`, Report & README)

- [x] **3.1** Amend `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`: flip frontmatter `status: proposed` -> `status: adopting` and update the status banner documenting Gate 1 + Gate 2 completion (`2026-12-15`) and the Gate 3 `adopting -> accepted` acceptance bar (CTO Ruling T2).
- [x] **3.2** Create `knowledge-base/engineering/audits/2026-12-15-adr-344-gate2-qualification-report.md` summarizing Gate 2 offline conformance (`51/51` §4, `7/7` §2.3 DR), live staging receipt (PR `#14213`, 28 resources, 0 drift, Access `401`/`202`, `/health` `200`, `X25519MLKEM768` clean), `EC-4` privacy contract, and Gate 3 exit gates (`#14038`, `#14053` `L1a`).
- [x] **3.3** Update `apps/factory-orchestrator/README.md` to reflect Gate 2 completion, `ADR-344` `status: adopting`, `v1/erased-tenants/${tenantIdHash}.tombstone` (30d TTL), and `POST /v1/privacy/tenants/:tenantId/{erase,export-manifest}`.

## Phase 4: Pre-Gate-3 L1a Counsel-Ready Legal Drafting Package & Register Updates

- [x] **4.1** Create the 5 CLO Ruling L1 legal artifacts (every file carrying explicit `DRAFT — requires external counsel review; PA-42 remains NOT LIVE for personal data` banner, symbol-only code citations with zero line numbers, and zero `DETERMINATION_PATTERN` tokens in `audits/`):
  - [x] **4.1.1** `knowledge-base/legal/data-processing-agreements/cloudflare.md` (`EC-1` blocked snapshot scoped explicitly to `PA-42` Factory Orchestrator, preserving distinction from active `Soleur` account `66d4f93f` CDN/edge-proxy and R2 state roles).
  - [x] **4.1.2** `knowledge-base/legal/audits/2026-12-15-cloudflare-factory-tia-controller-memo.md` (`EC-2` TIA + controller/processor allocation memo, documenting unsalted SHA-256 confirmation-attack vs key-rotation trade-off reinforcing Art. 4(5) pseudonymous classification).
  - [x] **4.1.3** `knowledge-base/legal/audits/2026-12-15-dpia-1-screening-factory-orchestrator-pa42.md` (`EC-3` Art. 35(3) + WP248 + CNIL DPIA-1 screening memo flagging mandatory full-DPIA trigger at multi-tenant Segment B partner scale and naming all 3 residual risks).
  - [x] **4.1.4** `knowledge-base/legal/drafts/2026-12-15-pa42-docs-legal-lockstep-draft.md` (`EC-5` staged unpublished `docs/legal/*` redlines + Eleventy mirror & `LEGAL_DOC_SHAS` & `TC_VERSION` `2.6.2` checklist).
  - [x] **4.1.5** `knowledge-base/legal/drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md` (`EC-1..EC-5` operator-ready counsel brief with deadlines, non-R2 residual windows, Art. 15(3)/20 metadata-vs-body question, Art. 6(1)(f) written-LIA trigger, and `recommended-tools.md` specialist links).
- [x] **4.2** Apply exact CLO Ruling L4 append-only replacement wording to `knowledge-base/legal/article-30-register.md` (Cloudflare Vendor Mapping, `PA-42` with `ADR-344` `status: adopting`, Register Maintenance item 19) and `knowledge-base/legal/compliance-posture.md` (frontmatter `2026-12-15`, header comments, Legal Documents table, `Cloudflare Inc` cols 5–6 preserving cols 1–4 verbatim, Active Compliance Items `#14038` row).

## Phase 5: Affected Verification Gates & Boundary Proof

- [x] **5.1** Run affected local gates:
  - `bun test apps/factory-orchestrator/worker/` (`130 pass / 0 fail`)
  - `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check` (`ok`)
  - `apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json` (`0`)
  - `node apps/factory-orchestrator/worker/scripts/probe-health.ts` (`status: ok`, `surface: factory-orchestrator-gate2`)
  - `bash apps/factory-orchestrator/infra/main.test.sh` (`35 passed, 0 failed`)
  - `python3 scripts/lint-encryption-posture.py && bash scripts/lint-encryption-posture.test.sh` (`PASS`, `394/394`)
  - `bash scripts/lint-legal-registers.sh` (`all assertions passed`)
  - `bash plugins/soleur/test/c4-count-parity.test.sh && bash plugins/soleur/test/infra-validation-detect.test.sh` (`PASS`)
- [x] **5.2** Confirm untouched boundaries (`git diff -- docs/legal/ plugins/soleur/docs/pages/legal/ apps/web-platform/lib/legal/ apps/web-platform/infra/tunnel.tf apps/web-platform/server/inngest/` is empty) and verify CI's required `test` check passes on the pushed head.
