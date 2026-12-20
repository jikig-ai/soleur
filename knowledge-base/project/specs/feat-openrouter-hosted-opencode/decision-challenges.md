---
date: 2026-12-19
branch: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
---

# Decision Challenges — OpenRouter hosted OpenCode

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 legacy OpenRouter injection versus OpenCode-only use | technical | Ruled by CTO agent, 2026-12-19: B - Restrict OpenRouter to hosted OpenCode with a dedicated legacy-consumer exclusion; preserve `/api/services` and split legacy injection allowlist from deny census. Never use `EXCLUDED_FROM_SERVICES_UI`. |
| T2 explicit model-config writer versus binary bump and existing-run stickiness | technical | Ruled by CTO agent, 2026-12-19: A - Use a constrained, server-owned, versioned model-config writer on v2.5.1 with binding provenance. Existing-run inference stays disabled until proven; safe cancellation/erasure remains available. No binary bump now. |
| T3 env-shape versus proxy and per-call cap enforcement | technical | Ruled by CTO agent, 2026-12-19: B - Require a credential/inference broker or proxy with atomic per-model-request reservation. Env shape is synthetic-only; per-run checks and customer limits are insufficient. |
| T4 full #9773 versus a measured equivalent | technical | Ruled by CTO agent, 2026-12-19: B - Permit a CTO-recorded measured equivalent only after the complete exact-image real-sandbox matrix passes; full #9773 is mandatory on failure, staleness, or any boundary/credential/egress/lifecycle defect. |
| T5 BYOK cap semantics and authoritative residency source | technical | Ruled by CTO agent, 2026-12-19: A - Default zero until an explicit per-tenant budget exists; require atomic estimated-cost reservation and idempotent settlement for every new model request. Authoritative workspace/organization region required; unknown remains EU and `euEligible=false`. |
| T6 production dispatch lifecycle, sink, alert recipient, pseudonymization, and cost provenance | technical | Ruled by CTO agent, 2026-12-19: A - Require reviewed new-run/lifecycle channels, binding migration, mandatory Better Stack WARN/ERROR + Sentry telemetry, `ops@jikigai.com`, reviewed pseudonymization, and idempotent usage settlement. Sink failure stops new requests. |
| T7 Phase 4 workspaces versus Connect/customer organizations and managed-key broker shape | technical | Ruled by CTO agent, 2026-12-19: B - Select Connect customer organizations with parent billing and per-customer management keys behind strict control-plane/inference brokers, conditionally on CLO L4 and entitlement. No workspaces/key-store fallback or managed processing before approval. |
| T8 measured latency and streaming regression budget | technical | Ruled by CTO agent, 2026-12-19: A - Measure a representative synthetic Segment B basket in the pinned image, then record a versioned baseline-derived budget. No universal numeric threshold is approved. |
| T9 provider visibility policy | operator (brand) | Ruled by operator, 2026-12-19: value-focused UI with required factual model/custody/region/cap/availability/model-change notices; no marketplace or silent dynamic substitution. CPO ratification remains pending. |
| T10 BYOK exception charter | operator (scope) | Operator approved conditional terms, 2026-12-19: up to three named partners, 30 days from first authorized production, day-14 review, existing support with five-business-day offboarding target, evidence/exit rules, and evidence + new approval for Model 1. Production remains blocked. |
| T11 cap promise and overage allocation | operator (money) | Operator approved, 2026-12-19: customer pays OpenRouter directly for all usage, including in-flight/late usage and overage. Soleur default-zero budget stops new requests; no maximum-final-spend promise. CFO review pending. |
| T12 roadmap implementation exception owner and priority | operator (scope) | Operator approved, 2026-12-19: CPO accountable owner, CTO technical co-owner, high-priority named exception; shared residuals are in-flight cleanup. Record any roadmap entry outside this plan; no `roadmap.md` edit here. |
| T13 fixed model candidate | operator (scope) | Ruled by operator, 2026-12-18: `mistralai/mistral-5-flash` is a candidate subject to compatibility, legal, and cost verification, not production approval. CLO L1 currently blocks the hosted route. |
| T14 phased scope | operator (scope) | Reaffirmed by operator, 2026-12-19: keep the current phased plan—fixed-model synthetic/shared/BYOK phases first, then separately approved Model 1. |
| T15 wireframe direction | operator (brand) | Original 11 Solar Forge / dark-gold screens remain `design-target-flag-off`; revised delta must use value-focused UI with CLO/CTO-required notices and cap states. Original artifact stays preserved. |
| T16 definition, constitution, and deviation proposals | operator (scope) | Ruled by operator, 2026-12-18: skip definition edits, constitution promotion, and both deviation proposals. |
| T17 consolidation proposals | operator (scope) | Ruled by operator, 2026-12-18: accept component and README updates; archival deferred until after ship Phase 6. |
| T18 founder-stated check | operator (scope) | Ruled by operator, 2026-12-19: **“No check”**. Verification returned NO-BLOCK; no `founder_check` block is recorded. |
| T19 OpenCode/OpenRouter default versus Claude Code | operator (scope) | User challenge recorded 2026-12-19: “I believe Opencode openrouter should probably be our default routing engine, not claude code.” After clarification, operator kept the current phased plan; this is a future direction challenge, not current scope. |
| T20 Soleur-paid OpenRouter and customer usage fee | operator (money) | User challenge recorded 2026-12-19: “I think Soleur should pay OpenRouter and customer pays Soleur only so we can add a usage fee.” Current BYOK remains customer-direct; any managed version is future Model 1 scope blocked by CLO L4. |
| T21 invisible everywhere and dynamic providers/models | operator (brand) | User challenge recorded 2026-12-19, then resolved for current scope: operator chose value-focused UI + required notices and kept fixed-model phases. Dynamic routing needs a new plan and per-model legal/technical qualification; no silent substitution. |
| T22 external-counsel budget | operator (money) | Ruled by operator, 2026-12-19: **US$0 for now**, separate from token pricing. Custom terms may remain blocked pending a later budget decision. |
| T23 running-web-2 static-allowlist delivery | technical | Ruled by CTO agent, 2026-12-19: Ratify with proof-gate clarification - Select coherent image bake plus existing reviewer-gated web-2 replacement and reject baseline hot delivery. Apply remains held until strict replacement identity, readiness, installed-file, and discriminating probe checks are wired and mutation-tested; the current best-effort boot trail and existence-only bootstrap check are not compliance proof. |
| T24 Connect initial organization/key automation | technical | Ruled by CTO agent, 2026-12-19: Ratify conditionally - Use only a separate protected provisioning control plane triggered by Terraform/CI with non-secret intent/status/IDs, runtime-held parent key, immediate purpose-separated encrypted custody, and short-lived inference leases. Phase 4 implementation and managed processing remain blocked until one-time-key replay/recovery and custody separation pass all required failure injection. |
| T25 estimate envelope after CTO and IaC scope expansion | technical | Ruled by CTO agent, 2026-12-19: Withdraw - The 10–18-day envelope and every component range are withdrawn as confirmed estimates; Phases 1–3 are each UNESTIMATED pending a bottom-up estimate of the finalized unique WBS. The then-current 169-path census establishes scope, not duration, and no revised numeric range is approved. |

## CTO Rulings — 2026-12-19

Binding technical rulings at HEAD `e817c04382ae3df524c8535b904359a42b642d19`. They select design boundaries only; they do not authorize production, credentials, customer data, or expenditure.

### T1 — Hosted-OpenCode-only credential use

**Decision:** Option B. Add a dedicated legacy-consumer exclusion while preserving Connected Services write/delete and the OpenCode lease. Do not use `EXCLUDED_FROM_SERVICES_UI`. Split the legacy injection allowlist from the deny census: legacy sessions must never receive `OPENROUTER_API_KEY`, while legacy sandboxed tools must still explicitly deny it. Replace “automatically available to your agent sessions” with engine-specific copy.

**Rationale:** legacy registration would decrypt into service tokens, environment, and system-prompt availability, creating an unqualified exposure surface. Deriving the census only from the injection allowlist would create a denial gap.

**Rejected alternatives:** A allows an unreviewed legacy credential/prompt surface; C unnecessarily blocks synthetic write-path work. **Dissent:** none.

### T2 — Explicit config writer and binding provenance

**Decision:** Option A. Build a constrained, server-owned, atomic, schema-versioned model-config writer on v2.5.1. Bind route ID, exact model, config digest/version, evidence-bundle version, binary SHA, and package-lock digest into persisted bindings and recheck on every continuation. Existing-run inference remains disabled on mismatch; authorized cancellation/erasure remains available. No binary bump now.

**Rationale:** CTO’s complete 10,279,915-byte v2.5.1 snapshot check found `candidate_occurrences=0`. Native routing controls make a writer plausible, but catalog metadata and refresh-only enrollment do not prove deterministic inference. Current bindings lack route/model/config/evidence versions, and SQL maps non-Codex/Claude engines to `registry-pending`.

**Rejected alternatives:** B invalidates the pin without a proven compatibility failure; C cannot pin moving alias/canonical behavior and dated lookups returned 404. A bump becomes necessary only if the writer cannot express required controls or measured inference fails, with full requalification and old-binding migration/refusal. **Dissent:** none.

### T3 — Production broker and atomic per-request cap

**Decision:** Option B. Require a credential/inference broker or proxy with atomic per-model-request reservation. Env shape remains synthetic-only. Before decryption/release, synchronously verify actor/tenant lease, key state, exact binary/config digest, model/upstream endpoint, register/policy versions, cap reservation, and egress host. Settlement is idempotent; missing price/cost is `unknown` and blocks new paid requests. No environment, saved-account, plugin, or direct-SDK bypass.

**Rationale:** one dispatch can issue multiple model requests/retries; the current cap is memoized per dispatch and direct env traffic lacks endpoint assertion and atomic cross-instance accounting.

**Rejected alternatives:** A cannot enforce per-request caps/endpoints; C has no proven deployed hook; D creates a silent BYOK exemption. **Dissent:** none.

### T4 — Measured sandbox equivalent

**Decision:** Option B. Permit a written CTO-recorded measured equivalent only after the complete real-sandbox matrix passes on the exact deploy image, binary SHA, kernel, bwrap posture, and config. Required evidence includes deploy identity, actual parent/child/tool census, two-tenant negative matrix and positive controls, same-UID ptrace/process inspection, credential actuals, effective egress/DNS/redirects, lifecycle races, and in-surface telemetry. Record residuals, expiry, and tested rollback.

**Rationale:** the launcher directly spawns OpenCode; branded config and derived census are not OS enforcement, and the real-sandbox arm has not run. #9773 remains OPEN.

**Rejected alternatives:** A is unnecessary only while equivalent proof holds; C is a paper waiver. Full #9773 becomes mandatory on any cross-tenant/parent read, credential visibility, file tools outside boundary, unapproved egress, unexplained race, missing in-surface detection, or stale/different evidence. **Dissent:** none.

### T5 — BYOK cap and residency

**Decision:** Option A. Default to zero until an explicit per-tenant BYOK budget exists. Atomically reserve conservative estimated cost for every new model request across app instances, settle/reconcile idempotently, and preserve reported/estimated/unavailable provenance. UX says “stop new requests” and shows settled spend plus in-flight exposure. Read residency from a reviewed workspace/organization region source; unknown remains EU and `euEligible=false`.

**Rationale:** current loaders are stubs and ADR-041 is solo-founder rolling-hour, not multi-tenant monthly. OpenRouter budgets/customer limits allow in-flight completion and are not Soleur’s atomic boundary. EU hostname does not regionalize account/billing/security/operational records.

**Rejected alternatives:** B lacks Soleur-owned atomic reservation and hides exposure; C fails open. **Dissent:** none. Sizing example only: 100 tenants × 20 runs/day × 10 requests/run = 20,000 requests/day and 40,000 reservation+settlement writes/day (~0.46 writes/s average before retries); measure actual peak concurrency, WAL, and disk I/O before enablement.

### T6 — Dispatch, telemetry, identity, and usage

**Decision:** Option A. Require reviewed conversation/routine new-run, continue, cancel, reconcile, resume, and erase channels with caller-workspace authorization and binding checks. Route ALLOW is pre-spawn eligibility only. Emit mandatory callbacks for every route allow/deny and launcher/lease/egress/process-exit/sandbox-internal event. Use existing Better Stack Logs through a dedicated WARN/ERROR marker with Sentry failure mirroring; sink failure stops new requests and alerts. Use `ops@jikigai.com` and prove a known-bad alert is received and acknowledged. Extend ADR-029 or introduce reviewed domain-separated HMAC pseudonymization for tenant/workspace/conversation/routine/run identifiers. Settle usage per request/generation idempotently.

**Rationale:** no production callers exist; persistence drops usage/cost; missing token values can become zero; callbacks are optional; INFO is filtered and sink exceptions swallowed; raw identifiers are present.

**Rejected alternatives:** B leaves blind/optional telemetry and free-unknown cost; C adds a parallel processor without fixing dispatch or sink admission. **Dissent:** none.

### T7 — Conditional Model 1 Connect architecture

**Decision:** Option B, conditional on CLO L4 and Connect entitlement. Select Connect customer organizations with parent billing and per-customer management keys behind strict provisioning control-plane and inference brokers. Parent Connect key stays in the protected control plane; each customer management key is immediately encrypted with existing HKDF-SHA256/AES-256-GCM custody and used only server-side to create workspace-scoped inference keys and `external.user` attribution. Inference receives only short-lived per-tenant leases. Management/inference keys never enter tenant runtimes, logs, argv, or ordinary Terraform state. Rotation/revocation is independent and non-destructive.

**Rationale:** ordinary workspaces retain account-level admin/content visibility. Connect gives stronger isolation but is manual Beta, new-organizations-only, parent-accrued usage, non-transferable credits, and permanently HIPAA-unavailable. Observed Terraform resources do not cover Connect customer organizations/initial management keys.

**Rejected alternatives:** A fails cross-workspace isolation; C has no evidenced equivalent and must not be a silent fallback. No managed processing occurs without written commercial/legal approval. **Dissent:** none.

### T8 — Measured quality/latency/streaming/cost budget

**Decision:** Option A. First measure a representative synthetic Segment B basket in the pinned deployed image: short/long agentic tasks, tools, structured outputs, reasoning, streaming, cancellation, retries, malformed responses, and mid-stream errors. Record task quality, TTFT, end-to-end p50/p75/p95, stalls/throughput, retry rate and `attempts>1`, and cost per successful approved outcome with provenance and in-flight exposure. Version the resulting budget with the model/config/binary/evidence bundle and repeat it as a reversible canary.

**Rationale:** no selected-model baseline exists; catalog metadata proves neither quality nor deployed behavior. Actual response model/endpoint must match and unavailable cost blocks approval.

**Rejected alternatives:** B approves from metadata; C imposes an arbitrary unmeasured universal threshold. Any binary/config/model/endpoint change requires requalification and a new or explicitly revalidated baseline. **Dissent:** none.

## CLO Rulings — 2026-12-19

Read-only legal-posture rulings; draft material requiring professional legal review, not legal advice, an attestation, or vendor confirmation. “Not found” is UNVERIFIED, not proof that an instrument does not exist. Existing Gate A, DPIA, outside-counsel, and Gates C-1–C-9 obligations remain independent.

| Item | Class | Binding posture |
|---|---|---|
| L1 candidate Preview license, ZDR representation, and commercial/model-term coverage | operator (legal-risk) | **Ruled by CLO agent: Option A only; BLOCKED / UNVERIFIED.** Candidate may remain in qualification but no customer credential, content, or production inference is permitted. Missing required evidence makes Option B mandatory: reject and obtain new explicit operator candidate approval. |
| L2 customer-direct custody roles and exact hosted lease permission | operator (legal-risk) | **Ruled by CLO agent: Option A; BLOCKED.** Customer-direct billing does not preserve a non-Jikigai-processor/subprocessor posture. No real key until written role/lifecycle permission, explicit customer authorization, and current contracts are complete. |
| L3 current executed DPA/EU addendum and transition handling | operator (legal-risk) | **Ruled by CLO agent: Option A; BLOCKED.** Obtain account/order-form-specific current instruments and transition confirmation before real credentials/data. Do not rely on the future-effective 2027-01-10 DPA now. Re-review no later than 2027-01-03 and again on the effective date. |
| L4 Model 1 reseller/Connect/commercial permission and customer recharge | operator (legal-risk) | **Ruled by CLO agent: Option A; BLOCKED.** Flag-off architecture design only. No managed processing, recharge, or availability representation without written OpenRouter and Mistral permission and executed architecture-specific terms. |

### L1 Decision and Required Evidence

**Decision:** Option A only. Final candidate approval requires all of: (1) written Mistral confirmation of exact version, Preview/Labs status, and license; (2) an applicable exception or executed commercial license for Soleur’s embedded hosted OpenCode harness and exact customer-BYOK/OpenRouter billing shape, including revenue threshold and flow-downs; (3) executed terms resolving Preview training and ZDR/opt-out conflicts for the exact upstream endpoint, including retention, training, human review, and safety/tool/plugin/media/CSAM/logging exceptions; (4) contractually valid endpoint/region representations, including whether one actual endpoint supports both EU processing and ZDR; (5) complete Mistral/NVIDIA/Nemotron Coalition provenance, license, attribution, and notice bundle; and (6) actual pinned-binary request/response evidence for returned `model`, upstream endpoint, region, ZDR posture, and one-attempt/no-fallback behavior.

Any inference needed for item 6 must use synthetic content and a separately authorized test credential under L2/L3. Those credentials are not currently authorized. OpenRouter’s mere-relaying exception cannot be borrowed for Soleur; catalog tags and `mistral/contributor`, `mistral/zdr`, or `mistral/eu` labels are not guarantees.

**Rationale:** the modified license is not unqualified MIT; Mistral Commercial Terms §4.3 conflicts with a promised no-training/ZDR posture. Public registry inclusion and Mistral’s absence from a public incident list do not prove eligibility. Provenance creates independent attribution/license review.

**Rejected alternatives:** immediate permanent rejection is not selected while executed terms could cure the defects, but becomes mandatory if evidence fails; public catalog tags are rejected as approval evidence. **Dissent:** none.

**Customer/register holding wording:**

> `mistralai/mistral-5-flash` is a Preview candidate, not an approved hosted route. Soleur does not currently represent that its modified license permits this hosted use or that ZDR or no-training treatment applies. Catalog tags and `mistral/zdr` or `mistral/eu` labels are not guarantees, and EU+ZDR is unconfirmed. The route remains unavailable for customer credentials or content unless route-specific license, commercial, attribution, training/retention, endpoint, and actual-response evidence is approved. No substitute model or endpoint will be used.

### L2 Decision and Required Evidence

**Decision:** Option A. Written allocation must cover customer, Jikigai, OpenRouter, Mistral, and any Customer Controllers. A shared Mistral endpoint does not create a direct customer–Mistral relationship or satisfy a direct-provider/conduit exception. Permission must expressly cover validation before encryption, encrypted storage, decryption, tenant-scoped five-minute leases, env/proxy delivery, rotation, revocation, deletion, backups, offboarding, logout with issued leases/in-flight work, provider propagation/deletion delays, verified transient copies including the `plaintext.toString` V8 internment residual, workspace-content transmission, and international transfers.

The customer must have authority over key, content, and transfers and receive exact role, retention, deletion, and upstream-provider terms. Article 28 and Chapter V instruments remain necessary where applicable; current customer and tenant DPA registers record zero executed rows. Avoidable validation/revocation/zeroization defects must be remediated or recorded as measured residuals with accurate notices and CLO/security acceptance. Consent does not cure them. Cross-tenant use, Jikigai-purpose use, and unreviewed fallback are prohibited.

**Rationale:** Jikigai machines store, decrypt, lease, and transmit both credential and workspace content. Current DPD §2.1c itself classifies a Jikigai machine used on user instructions as a processor for that limb. General OAuth encrypted-storage documentation does not approve this exact lifecycle.

**Rejected alternatives:** customer-direct billing alone is rejected; uploading credentials into a Soleur-controlled organization is outside scope and requires new legal/architecture review. **Dissent:** none.

**Replacement hosted/BYOK role wording for DPD §4.1 and `sub-processors.md` §1:**

> For plugin-local sessions running on the user’s own machine under the user’s own credentials, the AI provider remains the user’s own provider and Jikigai is not part of that inference chain. Hosted Web Platform BYOK is different: Jikigai machines receive, validate, store, decrypt, lease, and use the credential and transmit workspace content even when the customer owns the credential and pays the gateway provider. Credential ownership does not by itself remove Jikigai from the processing chain or create a direct customer relationship with an upstream model provider. The applicable roles, recipients, transfers, retention, and deletion behavior are governed by the enabled route’s written instruments and processing notice.

**Replacement wireframe frame 02 disclosure/custody wording:**

> Your OpenRouter account and billing are customer-direct, but Jikigai still processes the key and workspace content on Jikigai machines. Jikigai sends the key to OpenRouter for validation before encrypted storage, stores it encrypted, decrypts it for tenant-scoped leases of up to five minutes, delivers it only to the approved hosted OpenCode process, and transmits workspace content to OpenRouter and the approved upstream provider. Your OpenRouter relationship does not itself create a direct Mistral relationship. Logout, rotation, local deletion, and provider revocation are distinct; issued leases, in-flight requests, provider propagation, backups, and transient memory residue follow the verified lifecycle notice.

**Explicit authorization checkbox:**

> I confirm that I am authorized to connect this OpenRouter key and submit this workspace’s content. I instruct Jikigai to perform the validation, encrypted storage, decryption, five-minute leasing, approved delivery, and OpenRouter/upstream transmission described above. I have reviewed the current role, retention, deletion, backup, international-transfer, and upstream-provider terms, including the effects of logout, rotation, revocation, and in-flight work. No cross-tenant use, Jikigai-purpose use, unapproved training or retention, or unreviewed fallback is authorized.

### L3 Decision and Transition Handling

**Decision:** Option A. Before real credentials or customer data, obtain each relevant account/order-form stack: current Terms, DPA, EU addendum/election, SCCs or other transfer mechanism, Connect/Enterprise terms, contracting entities, version/effective dates, incorporation method, and order of precedence. Obtain written transition confirmation resolving Ordinary Terms §10.2’s incorporation of “the DPA” while its linked standalone text is future-effective. Current written EU-addendum election requirements must not be replaced early by future Addendum A’s EU-API-submission rule.

The standalone DPA updated 2026-12-02 but effective **2027-01-10** is not current on 2026-12-18 or 2026-12-19. Re-review no later than **2027-01-03**, with another check on **2027-01-10**; prospective application requires account-specific confirmation, not silence or backdating. The follow-through automation and tracker enrollment are plan deliverables, not an operator memory aid.

**Rejected alternatives:** relying on future text now and selectively blending ordinary/Enterprise/Connect/future provisions are rejected. **Dissent:** none.

**Customer holding wording:**

> OpenRouter and EU/in-region routing are unavailable until the account-specific current Terms, DPA, EU election, and transfer safeguards are confirmed. The standalone DPA effective 10 January 2027 will be reviewed for prospective application only and is not represented as current before then. An EU endpoint alone does not make account, billing, authentication, security, operational, or upstream records EU-resident.

### L4 Decision and Required Commercial Terms

**Decision:** Option A. Proceed only after written OpenRouter **and Mistral** commercial permission and executed architecture-specific terms covering the exact managed service and end customers. Terms must resolve Ordinary Terms §7(4), §7(14), §4.4; Enterprise §2.1 and §2.3.7; Connect Beta/manual entitlement and parent billing; Mistral Commercial Terms §2.2(h) and §14.2; resale/sublicensing/assignment/subcontracting; per-tenant attribution/revocation; credit/usage allocation; DPA/SCC and upstream flow-downs; support; liability; Preview/model terms; billing/tax; cap/overage; and offboarding. Customer recharge must be back-to-back with vendor permission and customer MSA/order form/DPA.

Connect technical capability is not permission: parent keys cannot administer customer contents, management keys are substantial administrative credentials, usage accrues to the parent, credits are non-transferable, existing organizations cannot be brought under Connect or nested, and HIPAA remains unavailable during and after Connect. Regulated/HIPAA data is prohibited and no HIPAA representation may be made.

**Rejected alternatives:** technical workspace/key support as permission and selective clause reliance without an architecture-specific amendment are rejected. **Dissent:** none.

**Replacement managed-custody/onboarding wording:**

> Managed execution is not currently available. No Soleur-paid provider key, workspace, Connect organization, customer recharge, or customer content will be used unless executed vendor and customer terms expressly permit the selected architecture. Any future cap stops new requests; already dispatched requests may finish. Fees, taxes, usage attribution, support, liability, data transfers, and offboarding will be stated in the applicable customer order form.

## IaC Rulings — 2026-12-19

Binding infrastructure review by `engineering/infra/terraform-architect`; no apply, dispatch, production write, or legal approval was performed.

### T23 — Web-2 uses image bake plus gated replacement

**Decision:** REVISE / HOLD for the proposed hot-delivery design. Phase 2 must use the existing coherent image bake and reviewer-gated `web_host_replace` path. Do not add the static allowlist to `terraform_data.deploy_pipeline_fix_web2`, its workflow path triggers, or the hot-trigger expected sets. No new Terraform resource, provider, root, or backend is needed for Phases 1–3.

**Required baseline changes:** strengthen `soleur-host-bootstrap.sh` with installed-versus-seed SHA-256, mode `0644`, and `root:root` assertions; classify the file as birth-covered/replace-delivered in `web-host-provisioner-parity.test.sh` and add non-vacuous mutations in `web-host-provisioner-parity-mutation.test.sh` and `fresh-boot-parity.test.sh`; make `cron-egress-postapply-assert.sh` and `cron-egress-enforce-probe.sh` distinguish reviewed drop/timeout from DNS/refusal/infrastructure failure; update both probe implementations and `cron-egress-enforce-probe.test.sh` in lockstep; wire static-only and probe/bootstrap diffs through `scripts/lib/test-affected-paths.sh`; correct `cron-egress-blocked.md`. Phase 2 keeps the host count at 123. Phase 3 alone adds measured exact hosts and derives 123+N.

**Readiness dissent (CTO, partial on present readiness only):** the existing replacement job is the selected vehicle, not proof of compliance. `.github/workflows/apply-web-platform-infra.yml` deliberately has no post-apply proof loop and labels its boot trail best-effort; `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh` exits 0 on skipped web reads and web callers do not enable strict mode; `soleur-host-bootstrap.sh` currently checks only existence for the static allowlist. Apply remains held until strict replacement identity, readiness, installed-file, and discriminating probe checks are wired and mutation-tested.

**Apply/proof/rollback:** publish a coherent image, then use the existing gated web-2 replacement with digest/bootstrap coherence, escrow preflight, exact plan, stock, connector, volume-preservation, and boot-trail contracts. Require green apply plus new-instance `fresh_boot_ready`, installed-file SHA/mode/owner proof, firewall structure, positive/negative in-container probes, and Actions/Sentry evidence. Rollback is a revert plus known-good coherent image and another reviewed replacement, not automatic restoration; a red replacement remains drained. Do not claim zero downtime: live sessions/worktrees can be aborted, origin routing can be stale, and kernel settle adds delay. Read live load-balancer weight rather than inferring it; re-capture the host key and reconcile the origin after replacement.

**Rejected alternatives:** a newly invented no-SSH HTTPS channel, manual SSH, and baseline hot delivery are rejected. The existing automated bridge satisfies only “no manual SSH,” not immutable re-provisioning. A hot-delivery exception requires a separate written CTO reconciliation of drift among `plan-host-fanout.md`, parity-guard headers, the immutable-host rule, and the newer web-2 replacement precedent; it is not the baseline.

### T24 — Connect provisioning and one-time-key recovery

**Decision:** conditional separate protected provisioning control plane triggered by Terraform/CI. Terraform/CI submits non-secret intent and receives only non-secret status/org identifiers. The parent Connect key is read at runtime inside the protected control plane, never from ordinary Terraform variables/state/plans/outputs/cloud-init/user_data/argv/logs. Returned customer management keys immediately enter existing HKDF-SHA256/AES-256-GCM custody; inference keys receive separate purpose/version metadata and short-lived broker leases. Ordinary state contains only non-secret IDs, versions, and status.

**Critical recovery gate:** initial customer management keys are returned only once, duplicate creation can return 409, and the parent key cannot administer customer contents. A crash after vendor creation but before encrypted persistence can strand the organization. Phase 4 is disqualified unless vendor-supported replay/recovery or a proven replacement-key path exists and failure injection covers timeout, 409, 429, 500, response loss, and database-commit failure. No dashboard fallback is permitted.

**Custody adaptation:** do not call the current `/api/services` upsert unchanged: its `user_id,provider` row shape and the inference-BYOK loader cannot distinguish management from inference purposes or versions. Add purpose-separated metadata within existing custody so one key type cannot overwrite or be leased as the other. Raw tokens never enter tenant runtimes.

**Rejected alternatives:** provider-native Connect resources are unverified and must be re-probed at the pinned version; direct Terraform HTTPS initial-key handling is disqualified on pinned Terraform 1.10.5 (write-only arguments require 1.11+) and one-time response risk; `sensitive=true` only redacts display and does not remove state; unmanaged dashboard/CLI provisioning, ordinary workspaces, and alternate key stores are rejected. Connect remains manual Beta, new-organizations-only, parent-billed, non-nested, and permanently HIPAA-unavailable. CLO L4 independently blocks managed processing and recharge.

### T25 — Estimate envelope withdrawn

**Decision:** Ruled by CTO agent, 2026-12-19: Withdraw. The 10–18-day envelope and the 2–3/5–10/3–5 component ranges are withdrawn as confirmed estimates. Phases 1–3 are each **UNESTIMATED** pending a bottom-up estimate of the finalized unique work-breakdown structure. The then-current 169-path census establishes scope, not duration; no revised numeric range is approved.

**Required estimation rule:** assign each capability and acceptance criterion one owner and one unique work package; classify existing unchanged, reuse with adaptation, net-new, or external dependency; estimate adaptation, integration, threat modeling, migrations, positive/negative tests, telemetry, operational evidence, and documentation; count shared suites once and later phases only their deltas; sum unique packages for engineering person-days and derive elapsed schedule from the critical path; recalibrate from Phase 1 actuals and after any binary, model, package, host, or recovery-scope change. Never convert file count directly to days.

**Separate estimates:** design, plan/domain/architecture review, QA/accessibility/browser verification, internal legal/compliance, external legal/vendor waiting, full #9773, triggered requalification, and production rollout evidence. External waiting is elapsed time, not engineering effort.

**Rejected alternatives:** retaining 10–18 or 8–15 as commitments, carrying forward component ranges as confirmed, treating path count as a duration proxy, or hiding review/QA/compliance/waiting/requalification inside engineering effort. **Dissent:** none.

## Domain Review Dispositions — 2026-12-19

| Reviewer | Disposition |
|---|---|
| CTO | T1–T8 ruled as above; production flags and credential paths remain off pending evidence, CPO/CLO/CFO approvals, and production envelope. |
| CLO | L1–L4 ruled blocked as above; earlier assumptions that customer-direct BYOK avoids Jikigai processing are withdrawn. |
| CPO | Conditional GO only for flag-off synthetic work after plan gates; shared enablement HOLD; customer BYOK and Model 1 not approved. |
| CFO | CTO T25 withdrew the 10–18-day envelope and every component range; all phases are UNESTIMATED pending bottom-up WBS estimation. Design/review/QA/requalification and other exclusions remain separate. |
| COO | Initial management-key automation is missing; web-2 hot delivery for `cron-egress-allowlist.txt` must be fixed through the existing IaC/delivery path before production. |
| SpecFlow / UX | Revised flows, six refusal variants, accessibility, honest custody/cap/availability copy, and a committed delta `.pen` are required before implementation. Original baseline remains preserved. |
