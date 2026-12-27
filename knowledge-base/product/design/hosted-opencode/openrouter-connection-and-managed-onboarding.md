---
date: 2026-12-18
delta_updated: 2026-12-20
issue: 14404
pr: 14403
status: historical-non-normative-do-not-implement
delta_review: withheld-original-and-current-delta-are-historical
brand_survival_threshold: single-user incident
---

# OpenRouter hosted OpenCode wireframes — historical design record

> **HISTORICAL / NON-NORMATIVE / DO NOT IMPLEMENT.** The original baseline `.pen` and `screenshots/`, and the currently committed delta `.pen` and `delta-2026-12-18-screenshots/`, are preserved bytes for audit and design history only. Neither artifact is approved, current, or implementation authority. The remainder of this note records how those artifacts were authored and reviewed; it does not certify their copy, accessibility, custody model, billing presentation, or production readiness. A future revised delta requires OD-02–OD-05 and CLO wording, revision of all 11 existing frames, regenerated artifacts/hashes, operator/CPO review, and independent browser verification. Frame 12, variant-PNG count, and information density remain OD-04 decisions and are not approved.

## Artifact identity and review status

- **Delta source:** `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-2026-12-18.pen`
- **Delta screenshots:** `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/`
- **Starting point:** the existing saved delta with SHA-256 `7f88bfe87214e35398d494989099cfca3e45033e2c84a9334c2fc74ec47882f4` (123,658 bytes, 11 frames). No duplicate design was created.
- **Historical delta:** SHA-256 `824033d4fa434c3b8946acec0209dfadfd000e0929a6a10747880786a5cd5b2a`; **123,640 bytes**; **11 top-level frames**; no top-level `fileToken`.
- **Status:** `historical-non-normative-do-not-implement`. The earlier `design-target-flag-off` label is retained only as history. This is not production availability, legal approval, an operator/CPO approval claim, or a current design target. Operator/CPO delta review is withheld.
- **Original baseline:** `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.pen` remains SHA-256 `2b31fed957dae6922b240ccf7b9b4578a75c3d1416313c838dceed75459f6c43`, **108,118 bytes**, **11 top-level frames**. Its screenshots remain byte-identical; see [Preservation verification](#preservation-verification). The original baseline and screenshots are **historical/non-normative/do-not-implement**.
- **Current delta:** the delta `.pen` and all 11 delta PNGs are also **historical/non-normative/do-not-implement**. Their hashes and measurements below are historical evidence only and do not certify a future revision or WCAG conformance.

The original baseline and its `screenshots/` directory are preserved separately. The historical delta reuses the existing 11 frame IDs and the Solar Forge dark-gold card system; frames 02–11 were revised in place. Historical screens 09–11 used **Phase 4 / Model 1** labels, which are not approved offering names and must not be reused without OD-02. Filename identifiers containing `refusal` or `cap` are artifact names only; visible customer copy uses plain reasons and next actions.

### Controlling supersession for this historical note

The plan, spec, `decision-challenges.md` final addenda, and `review-consolidation-2026-12-20.md` control over every conflicting statement below. In particular:

- Any wording that says Jikigai delivers a decrypted key to OpenCode, uses tenant-scoped five-minute leases as the production delivery shape, or treats env/proxy delivery as approved is **superseded**. Production validation and decryption occur only through the sole `opencode.broker.v1` contract/client/sidecar running in sibling container `soleur-opencode-broker` (`UID/GID 1002:1002`, dedicated `OPENCODE_BROKER_ENCRYPTION_KEY` never injected into `soleur-web-platform`, T43), with a separate OS worker process per validation/provider operation and per inference attempt. OpenCode receives only `soleur-broker-placeholder-v1` and authenticated metadata/capabilities through the reviewed broker socket channel. `api_key_versions` is the sole store for OpenRouter credentials with no `api_keys` projection (T44); automated server-side rollback of stored prior keys is disabled while `credential_lifecycle` is excluded (T45). The existing lease accessor and launcher credential derivation are custody/synthetic comparison evidence only.
- Any wording that asserts a previous key is “active and unchanged,” or that local/provider/lease/effective-key state is known without authoritative read-back, is **superseded**. States must be independently reported as `confirmed`, `partial`, or `unknown`; failed or unknown operations never report success.
- Any wording that treats validation success as inference consent or locked promotion without a distinct current customer inference instruction is **superseded**. Non-active storage precedes that instruction; atomic ACTIVE promotion and the version-bound `inference` grant/receipt follow it. Credential-bearing provider administration requires separate `credential_lifecycle` authorization or direct customer administration; local non-credential `safe_lifecycle` remains independent.
- Any wording that presents BYOK customer-direct payment as Model 1 terms, or puts BYOK budget/cap flows under an unapproved Phase 4/Model 1 label, is **superseded**. BYOK and Model 1 require separate offering, payer, custody, commercial, and authorization decisions under OD-02/OD-03.
- Any wording that offers a customer synthetic evaluation example, tells the customer to alert ops, promises an alert was delivered, or treats static PNG/contrast/bounds measurements as accessibility approval is **superseded**. Synthetic qualification is operator-only; W41 is reuse-with-adaptation with exactly one synthetic producer and thin clients, and any independent alert delivery record remains proposed pending OD-09 with recipient/actors unapproved and nothing armed. Independent browser verification remains required.
- D9 uses exactly **“D9 architecture/options comparison and D10-RQ/D10-IMP estimation inputs and assumptions only; no implementation map, implementation paths, provisioning, credentials, customer data, commercial qualification, or authorized file list.”** Any `model1-architecture.md` is only a conditional proposed container, not an authorized file list or implementation instruction; D9 executes no recovery or provisioning.
- The cap promise is **“stop new requests,” never “maximum final spend.”** For reserved R and known actual A, A<R settles A and releases only verified R−A; A=R settles A and releases zero; and A>R retains actual exposure A, releases zero, records A−R only as the above-reservation component **within A, not additional exposure**, and records headroom R−A = −(A−R), while blocking future requests for the affected tenant. `A+(A−R)` is forbidden; for R=5,A=8, exposure=8, component=3, headroom=-3, not 11. Unknown pre-dispatch estimates deny without a hold; unknown post-dispatch actuals retain exposure for reconciliation and never become zero or trigger blind retry. Automatic upstream retries are denied and `attempts>1` is a mismatch.

These markers do not modify the preserved `.pen` or PNG bytes and do not approve a revised design.

## Designer-only authorization and scope notes

These details were intentionally moved out of visible customer copy during the final taste correction:

- CPO conditional GO applies only to flag-off synthetic work after plan gates; shared enablement is HOLD. Customer BYOK and Model 1 are not approved. **[HISTORICAL/SUPERSEDED: CPO’s earlier conditional GO is not effective at this head; CPO and user-impact sign-off are withheld.]**
- CTO production flags and credential paths are OFF. CLO L1–L4 are BLOCKED. Production checks are still unresolved.
- `Refusal 1 of 6` and the other R1–R6 labels are designer registry identifiers, not customer-facing copy. The visible screens say what happened, why, and what the customer can do next.
- The customer promise is exactly **“stop new requests.”** It is not a spending-ceiling promise. Dispatched requests may finish; late usage and customer-paid overage may occur.
- CLO L4 managed-unavailable wording is retained: **“Managed execution is not currently available. No Soleur-paid provider key, workspace, Connect organization, customer recharge, or customer content will be used unless executed vendor and customer terms expressly permit the selected architecture. Connect architecture and one-time-key recovery are unproven.”** **[HISTORICAL/SUPERSEDED: proposed wording only pending OD-02/OD-03/CLO; only managed unavailability and the key-lifecycle distinction are current requirements.]**
- Managed onboarding distinguishes **the customer does not paste or manage keys** from **no keys exist and no rotation/revocation occurs**. A future managed flow would have Jikigai handle key storage, rotation, and revocation; those operations are not claimed to be nonexistent.
- `mistralai/mistral-5-flash` remains a Preview candidate, not an approved hosted route. Catalog tags and `mistral/zdr` or `mistral/eu` labels are not guarantees; EU+ZDR is unconfirmed. No substitute model or endpoint is used.
- Customer-direct OpenRouter billing does not remove Jikigai from processing. Jikigai validates before encryption, stores encrypted, decrypts for tenant-scoped leases up to five minutes, delivers only to the approved hosted OpenCode process/broker, and transmits workspace content to OpenRouter/the approved upstream. The customer’s OpenRouter relationship does not itself create a direct Mistral relationship. **[HISTORICAL/SUPERSEDED: production validation/decryption is sole-broker-sidecar-only; no decrypted key or production five-minute lease is delivered to OpenCode, which receives only the placeholder and authenticated metadata/capabilities through the reviewed broker socket channel.]**
- Logout, rotation, local deletion, provider revocation, issued leases, in-flight work, propagation, backups, and transient memory residue are distinct. Provider revocation may propagate up to 300 seconds as a target, not a verified guarantee.
- Production shape is a credential/inference broker or proxy with atomic per-model-request reservation and idempotent settlement. Environment-variable delivery is example-only, not an enforcement path. **[HISTORICAL/SUPERSEDED: the authoritative shape is the six-export opencode.broker.v1 loopback Unix-socket contract/client/sidecar, with no network proxy hop or direct production BYOK default.]** Settled spend, in-flight count/estimated exposure, UNKNOWN cost, reset time, possible excluded fees, late usage, and customer-paid overage remain visible. UNKNOWN is never displayed as zero.
- Credential inputs contain only the obvious fake placeholder `your-openrouter-key-here` or masked bullets. Dollar amounts and request counts are synthesized examples, not prices, customer data, or real credentials.

## Screens and historical PNGs

All PNGs were exported from the historical saved delta at **3× scale** from 1440px frames. Every file is non-empty and **4320px wide**. Total PNG size: **5,545,320 bytes**.

| # | Historical filename | Dimensions | Bytes |
|---|---|---:|---:|
| 01 | `01-flag-off-legal-hold.png` | 4320×1797 | 295,524 |
| 02 | `02-connect-authorization-hold.png` | 4320×3369 | 1,086,723 |
| 03 | `03-rotation-fixed-route-holding.png` | 4320×2115 | 408,099 |
| 04 | `04-refusal-2-replacement-key-rejected.png` | 4320×1650 | 281,864 |
| 05 | `05-refusal-3-route-binding-mismatch.png` | 4320×1581 | 336,669 |
| 06 | `06-local-deletion-confirmation.png` | 4320×1482 | 313,412 |
| 07 | `07-refusal-4-lifecycle-operation-failure.png` | 4320×1404 | 323,272 |
| 08 | `08-refusal-5-telemetry-sink-failure.png` | 4320×1869 | 453,052 |
| 09 | `09-managed-model-1-unavailable.png` | 4320×2457 | 722,193 |
| 10 | `10-atomic-budget-reservation.png` | 4320×2304 | 696,071 |
| 11 | `11-refusal-6-cap-reached.png` | 4320×2388 | 628,441 |

Screen purposes, in order, are **historical illustrations only and non-normative/do-not-implement**. All 11 existing frames require separate revision after OD-02–OD-05 and CLO wording; the Phase 4 / Model 1 labels below are unapproved and must not be reused:

1. **Currently unavailable — OpenRouter:** current unavailability, no real key/customer content, and a return action.
2. **Connect with custody and authorization:** customer-direct billing versus Jikigai processing, model/region holding, lifecycle distinctions, and unavailable explicit authorization.
3. **Rotation and route checks:** example-only rotation, current-key preservation, exact route checks, and no substitution.
4. **Key rejected — current key preserved:** rejected replacement with no custody change and no fallback.
5. **Route mismatch — no substitution:** model/config/endpoint/binary/policy mismatch or repeated attempt stops new requests.
6. **Confirm local deletion:** safe confirmation and local-versus-provider lifecycle explanation.
7. **Update failed — local and provider state:** failed rotation/removal/revocation without a false state transition.
8. **Telemetry unavailable — requests stopped:** fail-closed telemetry behavior and health recovery.
9. **Phase 4 / Model 1 — Managed onboarding unavailable:** managed unavailability and the distinction between customer key management and the existence/lifecycle of keys.
10. **Phase 4 / Model 1 — Budget and usage:** default-zero explicit per-tenant budget, atomic reservation, UNKNOWN cost, reset/fees, and late usage.
11. **Phase 4 / Model 1 — Usage budget reached:** stop new requests while dispatched/in-flight and late usage may still settle.

## R1–R6 refusal registry

The registry below is historical designer/verification documentation, not visible customer copy and not implementation authority. “Allowed actions” describes only the preserved illustrated flow, which is historical/non-normative/do-not-implement; a separate revised delta after OD-02–OD-05 and CLO wording must supply every rejection variant, truthful read-back, and safe owner recovery. None of these controls is approved or enabled in production by this historical note.

### R1 — Current unavailability / legal and production hold

- **Screen / trigger:** Frame 01, `01-flag-off-legal-hold.png`; a customer opens hosted OpenCode or attempts to connect while the route is unavailable.
- **Server effect:** no real credential or customer content is accepted; no inference, lease, dispatch, or fallback occurs. Designer context: CPO conditional GO is limited to flag-off synthetic work after plan gates; shared enablement is HOLD; CTO production flags/credential paths are OFF; CLO L1–L4 are BLOCKED. **[HISTORICAL/SUPERSEDED: the earlier CPO conditional GO is not effective at this head; no synthetic implementation is authorized while OD-01 and the other holds remain.]**
- **Customer copy:** “OpenRouter hosted OpenCode is not available for customer use right now. Do not add a real key or customer content.” The screen gives a return action and disclaims marketplace, campaign, hidden routing, and automatic substitution.
- **Allowed actions / exit / recovery:** Return to Connected Services; continue only with the explicitly authorized evaluation example. No real-key recovery or provider substitution is offered. **[HISTORICAL/SUPERSEDED: synthetic qualification is operator-only and is not a customer action or recovery path; customer exits are Connected Services, current status, and Support.]**
- **Telemetry:** record an availability denial with a non-sensitive reason code; never log the key or workspace content. Production requires the reviewed Better Stack WARN/ERROR and Sentry mirror path; synthetic authoring does not claim a production event was emitted.
- **Accessibility:** availability is text plus `role=status`; disabled Connect has an accessible disabled reason and is not activated. Return to Connected Services has a visible name, focus indicator, and 44px target.
- **Outcome test:** attempting real key/content produces no credential write, lease, inference, or fallback; the denial is announced, focus reaches Return, and any production deny event contains no secret payload.

### R2 — Invalid or rejected replacement key

- **Screen / trigger:** Frame 04, `04-refusal-2-replacement-key-rejected.png`; OpenRouter rejects a replacement during rotation.
- **Server effect:** the current encrypted key and custody version remain unchanged; no replacement is saved. New requests for the affected route stop. No fallback credential, model, or endpoint is used. **[HISTORICAL/SUPERSEDED: non-promotion and prior ciphertext state require authoritative local read-back; provider/lease/effective-key states may remain unknown.]**
- **Customer copy:** “OpenRouter did not accept the replacement key in this example. The current key remains active and unchanged; no new key is saved.” **[HISTORICAL/SUPERSEDED: never claim the prior key is active or unchanged without evidence; report confirmed/partial/unknown states independently and do not claim replacement success.]**
- **Allowed actions / exit / recovery:** Cancel or Return to Connected Services. Retry is unavailable in the example; a future validation retry requires corrected input, fresh valid server authorization, and successful broker validation, followed by non-active storage and a distinct customer inference instruction before any promotion. Automatic upstream retry remains denied. Focus returns to the rotation trigger/current-key status. **[HISTORICAL/SUPERSEDED: current copy must offer independent local/provider status, safe rotation/removal, read-back, and Support rather than implying active/unchanged state or a simple retry.]**
- **Telemetry:** record validation failure and route denial with a non-sensitive reason and custody version; never record key material. Mirror the production failure through the reviewed telemetry path.
- **Accessibility:** `role=alert` / assertive live region for the rejection; initial focus moves to the error heading, then Cancel/Return. Retry exposes its disabled reason. Error text is not conveyed by color alone and targets are at least 44px.
- **Outcome test:** injected rejection leaves the current key/custody version byte-for-byte unchanged, creates no new lease or dispatch, announces the error, and returns focus without claiming success.

### R3 — Model, configuration, endpoint, or attempt mismatch

- **Screen / trigger:** Frame 05, `05-refusal-3-route-binding-mismatch.png`; returned model/upstream endpoint/config/binary/policy differs from the expected route, or `attempts>1` is detected.
- **Server effect:** stop new requests; existing-run inference remains disabled on mismatch. No silent/dynamic provider or model substitution, automatic failover, or Soleur-paid key fallback occurs. Cancellation/erasure remains available.
- **Customer copy:** “The returned model, upstream endpoint, configuration, binary, or policy version does not match the expected route, or more than one attempt was detected. Stop new requests.”
- **Allowed actions / exit / recovery:** Review configuration (read-only), Cancel, or Return to Connected Services. A new route/model requires a new review; focus returns to the originating run/status surface. **[HISTORICAL/SUPERSEDED: the future revised flow must offer separately named Review binding, Cancel, Erase, Exit, and Support actions, with authoritative original-attempt read-back and no automatic retry or unapproved model.]**
- **Telemetry:** record route denial with binding/config/evidence versions and attempt count using reviewed pseudonymization; mirror through Better Stack/Sentry without workspace content.
- **Accessibility:** assertive `role=alert`, focus on the mismatch summary, then Review configuration or Return. Accessible names describe the exact reason; no success live region is emitted.
- **Outcome test:** separate mismatch and `attempts>1` fixtures each produce zero dispatch and zero fallback, preserve the binding, announce the reason, and return focus to the originating run. **[HISTORICAL/SUPERSEDED: only pre-dispatch binding mismatch proves zero dispatch; post-response or `attempts>1` mismatch stops subsequent requests/fallback and reconciles the existing original attempt exactly once without claiming zero dispatch.]**

### R4 — Rotation, removal, or provider-revocation failure

- **Screen / trigger:** Frame 07, `07-refusal-4-lifecycle-operation-failure.png`; rotation, local removal, or provider revocation fails.
- **Server effect:** no state transition is claimed. Local encrypted custody remains connected/unchanged unless a confirmed local deletion actually completed; OpenRouter provider state may remain active. Issued leases, in-flight work, propagation up to 300 seconds, backups, and transient memory residue require separate handling. **[HISTORICAL/SUPERSEDED: local ciphertext/credentialVersion, provider, lease/effective-key, dependent-run, in-flight, propagation, backup, and residue states are independent confirmed/partial/unknown dimensions established only by authoritative read-back.]**
- **Customer copy:** “Rotation, local removal, or provider revocation did not complete in this example.” The screen says not to claim deletion or revocation succeeded.
- **Allowed actions / exit / recovery:** Retry update (example recovery), review provider state independently, or Return to Connected Services. No automatic delete/revoke or fallback occurs; focus returns to the originating operation. **[HISTORICAL/SUPERSEDED: “Retry update” is replaced by authoritative read-back, bounded rollback before its recorded deadline where authorized, safe owner recovery, and Support. Credential-bearing provider administration requires `credential_lifecycle` or direct customer administration; local `safe_lifecycle` remains available.]**
- **Telemetry:** record operation type, failure, and independent local/provider outcomes without credentials or content; alert through the reviewed failure path.
- **Accessibility:** `role=alert` for the failure and separate `role=status` regions for local/provider state. Focus moves to the error, then Retry update or Return; disabled reasons and 44px targets are explicit. **[HISTORICAL/SUPERSEDED: future focus order must name read-back, bounded rollback, safe owner recovery, and Support controls rather than “Retry update.”]**
- **Outcome test:** injected failure never produces a false removed/rotated/revoked state, preserves accurate independent status, and returns focus without implying provider propagation completed.

### R5 — Mandatory telemetry or sink failure

- **Screen / trigger:** Frame 08, `08-refusal-5-telemetry-sink-failure.png`; the mandatory Better Stack WARN/ERROR + Sentry telemetry/sink path fails.
- **Server effect:** stop new requests before dispatch, lease, or decryption for a new request; alert `ops@jikigai.com`. Already dispatched/in-flight work is disclosed separately and is not represented as erased or successfully completed. No fallback route or silent failure is allowed. **[HISTORICAL/SUPERSEDED: any W41 recipient/actor/alert route is proposed only pending OD-09 and nothing is armed; pre-request failure denies before reservation/decryption, while post-dispatch failure preserves exposure and blocks only subsequent new requests for the affected tenant.]**
- **Customer copy:** “The telemetry service could not be reached. Stop new requests and alert [ops@jikigai.com](mailto:ops@jikigai.com).” **[HISTORICAL/SUPERSEDED: do not tell the customer to alert ops or claim delivery. Say new work is paused because a required safety check is unavailable; already-started work may finish and is shown separately. W41 records alert delivery as confirmed/unconfirmed/unknown.]**
- **Allowed actions / exit / recovery:** Retry health check, View incident status, or Return to Connected Services. New requests remain stopped until the reviewed sink/alert path is healthy and the failure is acknowledged; focus returns to the health trigger or Connected Services. **[HISTORICAL/SUPERSEDED: future copy must offer separate health, incident status, cancellation, erasure, Support, and Exit actions without telling the customer to alert ops or claiming delivery; any health recheck is local read-back, not an upstream retry.]**
- **Telemetry:** sink failure is fail-closed and alerts `ops@jikigai.com`; do not claim delivery when the sink failed. Record only non-sensitive admission/failure metadata through the available local failure path. **[HISTORICAL/SUPERSEDED: recipient/actors remain OD-09; W41 has exactly one synthetic producer and thin clients, and no alert route is currently approved or armed.]**
- **Accessibility:** assertive `role=alert` and focus on the telemetry error, then health recovery/Return. Health status uses a live region; the illustrated combined action must be implemented as separately named Retry health check and Return controls, each with a 44px target. **[HISTORICAL/SUPERSEDED: the revised flow must separately name health, incident status, cancellation, erasure, Support, and Exit controls with safe keyboard/focus behavior.]**
- **Outcome test:** a known-bad sink blocks every new paid request and produces an acknowledged ops alert, with no lease/dispatch/success event. Recovery requires both a healthy sink and acknowledgement. **[HISTORICAL/SUPERSEDED: pre-request failure denies before reservation/decryption; post-dispatch failure preserves exposure and blocks only subsequent requests for the affected tenant while safe reconciliation/cancel/erase continues. Independent recipient/actors remain OD-09.]**

### R6 — Budget reached, UNKNOWN cost, or late settlement

- **Screen / trigger:** Frame 11, `11-refusal-6-cap-reached.png`; an explicit per-tenant budget is reached, cost is UNKNOWN, or late usage settles.
- **Server effect:** atomic reservation denies new model requests. Already dispatched requests may finish; idempotent settlement and late usage may exceed displayed settled spend. The customer pays OpenRouter directly for all usage, including dispatched/in-flight and late-reported usage/overage. No automatic extension, substitute model/endpoint, Soleur-paid key, or silent overage occurs.
- **Customer copy:** “Budget reached: stop new requests.” The screen preserves settled spend, in-flight estimated exposure, UNKNOWN cost, reset time, possible excluded fees, late usage, and customer-paid overage.
- **Allowed actions / exit / recovery:** View usage or Return to Connected Services; budget review is unavailable in the example. A future explicit reviewed budget change or the next reviewed reset is required; focus returns to the budget trigger.
- **Telemetry:** record reservation denial, idempotent settlement, late usage, and cost provenance; UNKNOWN is never converted to zero. Mirror through the reviewed usage/telemetry path.
- **Accessibility:** assertive `role=alert` for stop new requests and a polite live region for subsequent usage updates. Focus starts on the budget alert, then View usage/Return; disabled budget review has an accessible reason and all targets are at least 44px.
- **Outcome test:** budget-reached and UNKNOWN fixtures admit zero new requests; in-flight/late fixtures settle once with accurate exposure and customer-paid overage, with no automatic extension or fallback. **[HISTORICAL/SUPERSEDED: governed by plan `§Refusal Registry — R6`, OD-02/OD-10, and CFO canonical cap exposure A / headroom R−A; BYOK direct-payment terms are separate from Model 1, and budget review requires OD-10 authority/writer contract before enablement.]**

## Per-screen interaction specifications

### Shared interaction and accessibility contract

These are historical design hypotheses, not current implementation authority or claims about the static images. They become requirements only for a separate revised delta approved after OD-02–OD-05 and CLO wording and any later separately authorized implementation; all 11 existing frames require revision, with frame 12, variant-PNG count, and density reserved under OD-04:

- **Names and descriptions:** every control has a visible accessible name; icon-only controls require `aria-label`. Inputs have persistent labels and `aria-describedby` for instructions/errors. Status is never conveyed by color alone.
- **Disabled reasons:** unavailable controls use `aria-disabled="true"` and `aria-describedby` pointing to the visible reason. They are exposed in reading order but cannot be activated. Operable tab order includes only controls that can act; disabled controls remain available to screen-reader browse mode.
- **Focus:** a highly visible focus indicator uses a 2px outline with 2px offset and at least 3:1 contrast against adjacent colors. Focus order follows the reading/task order, not canvas coordinates.
- **Errors/refusals:** error summaries use `role="alert"` or `aria-live="assertive"`; routine status/usage updates use `role="status"` / `aria-live="polite"`. Focus moves to the error summary once, then to the first allowed action. Never announce success for a refused/failed operation.
- **Reduced motion:** no animation is required. Honor `prefers-reduced-motion: reduce` by removing nonessential movement, parallax, and animated progress; any essential transition is short, opacity-only, and does not move focus unexpectedly.
- **Contrast:** normal text targets at least 4.5:1; large text and meaningful UI/focus indicators target at least 3:1. The final saved JSON audit measured every text pair at **6.24:1 or higher**.
- **Target size:** interactive targets are **44×44 CSS px** where space permits and never below **24×24 CSS px** or the WCAG spacing equivalent. Disabled controls retain readable labels and reasons.
- **Static-image limitation:** **static PNGs do not certify WCAG, browser keyboard behavior, focus trapping, screen-reader announcements, or target behavior in a running application.** Independent implementation and browser verification with keyboard and screen-reader testing remains required.

### 01 — Currently unavailable / OpenRouter

- **Entry trigger:** Connected Services → LLM Providers → OpenRouter while hosted OpenCode is unavailable.
- **Tab order:** page heading (initial reading position) → Return to Connected Services. Disabled Connect is browse-only with its reason; it is not an activation stop.
- **Enter/Space:** Return activates Connected Services. Disabled Connect does nothing and exposes “Connect unavailable” through its description.
- **Focus / errors:** initial focus is the page heading; availability uses `role=status`. An attempted unavailable connection uses `role=alert`, then focus moves to Return. Return restores focus to the OpenRouter row.
- **Names / disabled / motion / targets:** accessible name “Return to Connected Services”; disabled reason “Hosted OpenCode is not enabled for customer runs.” Reduced-motion contract, measured contrast contract, and 44px targets apply.

### 02 — Connect with custody and authorization

- **Entry trigger:** a customer opens the OpenRouter connection details while the route is unavailable.
- **Tab order:** in a future enabled flow, key field → authorization checkbox → Validate/save → Return. In the current example, only Return is operable; the key field, checkbox, and Key submission unavailable control are browse-only with descriptions.
- **Enter/Space:** a future enabled checkbox toggles only after current terms are available; Validate/save activates only after valid input and authorization. Return activates Connected Services. Disabled controls never submit.
- **Focus / errors:** initial focus is the connection heading. Validation/authorization errors use `role=alert`, focus the error summary, and then the relevant field or Return. Closing the example returns focus to the OpenRouter row.
- **Names / disabled / motion / targets:** the key input is named “OpenRouter API key”; the checkbox is named “Customer authorization” and described by the complete custody/terms notice. Disabled reasons state that current terms are incomplete and a checkbox is not a lawful-basis cure. Shared reduced-motion, contrast, and 44px requirements apply. **[HISTORICAL/SUPERSEDED: candidate mint accepts no raw key or client-authoritative tenant/version/scope fields; current `credential_validation` is asserted before any raw-body read, validation leads only to non-active storage, and a distinct customer inference instruction is required before atomic ACTIVE promotion/inference grant. A checkbox alone never supplies inference or `credential_lifecycle` authority.]**

### 03 — Rotation and route checks

- **Entry trigger:** Rotate on an existing connection example.
- **Tab order:** replacement key field → Validate/replace → Cancel/Return → Remove. In the current example, only Return is operable; the other controls expose their unavailable reasons in reading order.
- **Enter/Space:** a future Validate/replace validates before changing custody; Cancel/Return leaves the current key unchanged. Disabled rotation/removal controls do not act. **[HISTORICAL/SUPERSEDED: “unchanged” is claimed only after authoritative version-row/projection read-back; provider/lease/effective-key states may remain unknown, and rotation requires a new validation grant and distinct inference instruction.]**
- **Focus / errors:** initial focus is the replacement field in an enabled flow, or the example heading in the current unavailable flow. Validation errors use `role=alert` and focus the error before Return; closing restores focus to Rotate.
- **Names / disabled / motion / targets:** replacement input and route-check status have explicit labels/descriptions. “Rotation unavailable” and “Remove unavailable” are programmatic disabled reasons. Shared motion, contrast, and target rules apply.

### 04 — Key rejected / current key preserved

- **Entry trigger:** replacement validation returns an invalid/rejected key result (R2).
- **Tab order:** error summary → Cancel/Return → Retry unavailable (browse-only). The masked replacement is reading-order context, not an active input in this example.
- **Enter/Space:** Cancel/Return preserves the current key and returns to Connected Services. Retry does not activate and announces its unavailable reason. **[HISTORICAL/SUPERSEDED: prior key state is reported only after authoritative local read-back as confirmed/partial/unknown.]**
- **Focus / errors:** initial focus is the `role=alert` rejection heading, then Cancel/Return. Exit returns focus to the rotation trigger and current-key status; no success message is emitted.
- **Names / disabled / motion / targets:** accessible error name “The replacement key was not accepted”; description states that the current key is unchanged and no fallback is used. Shared reduced-motion, contrast, and 44px requirements apply. **[HISTORICAL/SUPERSEDED: current copy must not say unchanged/active without authoritative read-back and must distinguish initial-connect, replacement, runtime, timeout/outage, and 429 variants with safe exits.]**

### 05 — Route mismatch / no substitution

- **Entry trigger:** exact route binding mismatch or `attempts>1` (R3).
- **Tab order:** error summary → Review configuration → Cancel/Return. Review configuration is read-only and does not select another provider/model.
- **Enter/Space:** Review configuration opens binding details; Cancel/Return exits to the originating run/status or Connected Services. No fallback action exists.
- **Focus / errors:** initial focus is the assertive mismatch alert, then Review configuration. Closing details returns focus to Review configuration; exiting returns to the originating run/status.
- **Names / disabled / motion / targets:** alert and button names include the mismatch/attempt reason; no success live region is used. Shared reduced-motion, contrast, and 44px requirements apply.

### 06 — Confirm local deletion

- **Entry trigger:** Remove on a connection example.
- **Initial focus and trap:** focus starts on **Keep key / cancel**, the safe default. The dialog has `role=alertdialog`, `aria-modal=true`, an accessible name “Delete only Jikigai's encrypted copy?”, and a description linking the lifecycle warning. Tab is trapped inside the dialog; the background is inert.
- **Tab order:** Keep key / cancel → Delete locally (only when enabled in a future approved flow) → dialog close. In this example Delete unavailable is browse-only with its reason and cannot be activated.
- **Enter/Space / Escape / return focus:** Enter/Space on Keep key / cancel closes without deletion. Escape closes without deletion. Future Delete requires the enabled confirmation action. Every close path returns focus to the original Remove trigger.
- **Errors:** a failed deletion uses `role=alert`, moves focus to the failure summary, and keeps the dialog/recovery action available; it never shows a deleted state.
- **Names / disabled / motion / targets:** Keep key / cancel and Delete locally have distinct accessible names and descriptions. Local deletion versus provider revocation is explicit. Shared reduced-motion, contrast, and 44px requirements apply.

### 07 — Update failed / local and provider state

- **Entry trigger:** rotation, local removal, or provider revocation fails (R4).
- **Tab order:** error summary → Retry update → review provider state → Return. Retry is an example recovery action only; it never triggers a fallback. **[HISTORICAL/SUPERSEDED: revised order must use read-back, bounded rollback, safe owner recovery, and Support rather than “Retry update.”]**
- **Enter/Space:** Retry update rechecks the same operation; review provider state opens independent provider status; Return exits to Connected Services. **[HISTORICAL/SUPERSEDED: any recheck is authoritative read-back, not blind retry; provider administration requires `credential_lifecycle` or direct customer administration.]**
- **Focus / errors:** initial focus is the `role=alert` failure summary, then Retry update or Return. Local and provider status use separate `role=status` regions. Exit restores focus to the originating operation. **[HISTORICAL/SUPERSEDED: future focus must move through truthful version-row/projection/local/provider states and separately named safe recovery controls.]**
- **Names / disabled / motion / targets:** controls distinguish Retry update, provider state, and Return; any unavailable action exposes its reason. Shared reduced-motion, contrast, and 44px requirements apply. **[HISTORICAL/SUPERSEDED: controls must instead distinguish read-back, bounded rollback, safe owner recovery, and Support.]**

### 08 — Telemetry unavailable / requests stopped

- **Entry trigger:** mandatory telemetry/sink health check fails (R5).
- **Tab order:** error summary → Retry health check → View incident status → Return to Connected Services. The illustrated combined action must be implemented as these separately named controls. **[HISTORICAL/SUPERSEDED: revised order must separately name health, incident status, cancellation, erasure, Support, and Exit.]**
- **Enter/Space:** Retry health check rechecks only the sink; View incident status opens read-only incident details; Return exits. New requests remain stopped until health and acknowledgement are confirmed. **[HISTORICAL/SUPERSEDED: any recheck is local read-back, not upstream retry; acknowledgement requires the separately authorized OD-09 path and is not claimed now.]**
- **Focus / errors:** initial focus is the assertive telemetry alert, then Retry health check. Incident details return focus to View incident status; Return restores the originating health/status trigger. Health updates use `role=status`. **[HISTORICAL/SUPERSEDED: future focus must preserve safe cancellation/erasure/Support/Exit and must not direct the customer to alert ops.]**
- **Names / disabled / motion / targets:** each action has a distinct accessible name and the stop reason is programmatic description text. Shared reduced-motion, contrast, and 44px requirements apply. **[HISTORICAL/SUPERSEDED: recipient/actors remain proposed pending OD-09; no W41 alert route is approved or armed.]**

> **HISTORICAL / SUPERSEDED LABELS:** frames 09–11 conflate BYOK customer-direct payment with unapproved Phase 4 / Model 1 labels. They are historical/non-normative/do-not-implement and require BYOK/Model 1 separation in a separate revised delta; D9 remains architecture/options and estimation inputs only.

### 09 — Phase 4 / Model 1 managed onboarding unavailable

- **Entry trigger:** Connected Services → Phase 4 / Model 1 managed onboarding information.
- **Tab order:** managed-availability heading → Return to Connected Services. No managed key/content action is operable in the current example.
- **Enter/Space:** Return activates Connected Services. No key creation, recharge, Connect organization, rotation, or revocation action is implied.
- **Focus / errors:** initial focus is the managed-availability heading; availability uses `role=status`. An attempted managed action uses `role=alert`, then focus moves to the explanation/Return.
- **Names / disabled / motion / targets:** accessible description states both that the customer does not paste or manage keys and that keys/rotation/revocation are not thereby nonexistent. Disabled reason: “Managed execution is not currently available.” Shared motion, contrast, and 44px requirements apply.

### 10 — Phase 4 / Model 1 budget and usage

- **Entry trigger:** Budget/usage from the Phase 4 / Model 1 information surface.
- **Tab order:** budget heading → Exit → Set budget unavailable (browse-only). In a future enabled flow: explicit budget input → Set budget → Exit.
- **Enter/Space:** Exit returns to Connected Services. Set budget does not activate in the example and announces the default-zero/unavailable reason. A future enabled action requires an explicit per-tenant amount and atomic reservation.
- **Focus / errors:** initial focus is the budget heading. UNKNOWN cost or reservation failure uses `role=alert` and focuses the usage error; settled/in-flight updates use `role=status`. Exit restores the budget trigger.
- **Names / disabled / motion / targets:** settled spend, in-flight estimated exposure, UNKNOWN cost, reset time, and possible excluded fees have explicit labels/descriptions. UNKNOWN is never announced as zero. Shared reduced-motion, contrast, and 44px requirements apply.

### 11 — Phase 4 / Model 1 usage budget reached

- **Entry trigger:** explicit budget reached, UNKNOWN cost, or late settlement (R6).
- **Tab order:** budget alert → View usage / exit → Budget review unavailable (browse-only).
- **Enter/Space:** View usage opens usage details; exit returns to Connected Services. Budget review does not activate and announces that review is unavailable in the example. No automatic extension occurs.
- **Focus / errors:** initial focus is the assertive “Budget reached: stop new requests” alert, then View usage / exit. Usage details return focus to View usage; late updates use a polite live region and never erase the stop alert.
- **Names / disabled / motion / targets:** usage controls expose settled spend, in-flight estimated exposure, UNKNOWN cost, reset time, possible excluded fees, late usage, and customer-paid overage. Shared reduced-motion, contrast, and 44px requirements apply.

## Verification

### Final copy and design checks

> **HISTORICAL / NON-APPROVABLE EVIDENCE ONLY:** the following scans, bounds, contrast, and save results describe the preserved delta at that time. They do not establish current copy correctness, CLO/CPO approval, production readiness, or WCAG conformance. All 11 existing frames require separate revision; frame 12, variant-PNG count, and density remain OD-04 decisions.

- Final visible-text scan: **138 text nodes**, **zero hits** for `Refusal 1 of 6`, `CPO conditional GO`, `CTO production flags`, `CLO L1-L4`, `plan gates`, `production checks are still unresolved`, Phase 2, spending-ceiling wording, or synthetic-refusal registry labels.
- Required model, custody, region, availability, model-change, budget, UNKNOWN-cost, reset/fee, late-usage, and customer-paid-overage notices are present. Phase 4 / Model 1 and the managed-key distinction are present.
- Final measured-bounds audit after the last copy edit: **107 frames / 138 text nodes**, no Pencil `c.problems` clipping and no direct parent-bound violations. Containers were resized/restacked rather than clipping content.
- Final read-only contrast audit of the saved JSON: **138/138 text nodes**, minimum **6.24:1** (`#F87171` on `#2A1515`), **0 below AA**, **0 unaudited**. This does not certify browser focus appearance or screen-reader behavior.
- Final Pencil save succeeded. No `REFUSED save:` or `NOT PERSISTED:` marker remains unresolved.

### Preservation verification

- Original `.pen` re-check after all delta work: SHA-256 `2b31fed957dae6922b240ccf7b9b4578a75c3d1416313c838dceed75459f6c43`, **108,118 bytes**, **11 frames**.
- Original screenshots: **11 files**, byte-identical before and after. The aggregate SHA-256 of sorted `filename:file-sha256` rows is `39685d4c577acb0ceea1a6e2177db876a5b7dfa3a4b5760ff89e556c5bf88fde` in both checks.
- Original baseline screenshots were not edited, renamed, or exported over. Only the sibling `delta-2026-12-18-screenshots/` directory was written.

### Post-save and repository checks

- Post-save gate: `POST-SAVE GATE OK sha256=824033d4fa434c3b8946acec0209dfadfd000e0929a6a10747880786a5cd5b2a size=123640 children=11 fileToken=false`.
- `git diff --check` on the design paths is clean; `git diff --cached --check` is run again after exact staging and before commit.
- **PNG ignore rule:** `.gitignore:108` contains the blanket `*.png` rule. It was reviewed and **not edited**. Only the 11 exact intended PNG paths listed above are staged with `git add -f`; no plan/spec/WBS/other files are included.
- Historical delta commit message: `design: add verified OpenRouter connection delta`. The design-note Markdown CI fix was subsequently pushed as `9f7ec5b7138b813331f43ee2e4d2926f56dfb810`; UX verified that it changed no `.pen` bytes. Neither commit approves the historical artifacts.

## Authoring recovery

- The existing delta was scaffolded separately in commit `2b58016f6e87e823a62019c32d2cd13794793047` with only the requested delta path. The final work resumed that same file at SHA-256 `7f88bfe87214e35398d494989099cfca3e45033e2c84a9334c2fc74ec47882f4`; no duplicate design was created.
- On resume, two attempts to reopen the existing file failed before any edit with this exact adapter error:

  `open failed: [pencil-adapter] pen exited before it was ready (code=null signal=null error=spawn /home/jean/.local/share/mise/installs/node/26.15.0/bin/node ENOENT)`

  Both failures left the file untouched; its hash was re-checked after each failure. The read-only dependency check initially reported missing `PEN_CLI_KEY`; the already-authorized Doppler `soleur/dev` key was loaded without printing its value. The headless Tier 0 check then passed and adapter drift returned `OK`.
- `opencode reload` returned `Configuration reloaded`. The same delta then opened successfully with **11 top-level nodes**, and the immediate post-open check remained `7f88bfe87214e35398d494989099cfca3e45033e2c84a9334c2fc74ec47882f4`, **123,658 bytes**—no collapse or duplicate document.
- All subsequent copy batches and the final save returned `OK`/`Saved` without a refusal marker. The final top-level `fileToken` was removed only after the last save/export, followed by the successful post-save gate above.
- Earlier baseline history retained for context: the original baseline authoring block had rolled back when helper `R` collided with Pencil’s Replace alias; it was renamed to `Row` and replayed. That history is not a refusal in this delta.

## Remaining verification and review limits

- Static PNGs and JSON measurements do **not** certify WCAG, browser keyboard operation, focus trapping, screen-reader announcements, or production accessibility. Independent browser verification of a separate revised delta and any later implementation is required, including every rejection variant, per-screen tab orders, dialog trap/Escape/return-focus behavior, live regions, disabled reasons, reduced motion, contrast, and target sizes. All 11 existing frames require revision; frame 12, variant-PNG count, and density remain OD-04 decisions.
- Operator/CPO delta review is withheld. This artifact is `historical-non-normative-do-not-implement`; it does not approve customer BYOK, D9/D10-RQ/D10-IMP, real credentials, customer content, production flags, public financial claims, tracker enrollment, or expenditure.
- The repository’s blanket `*.png` rule remains unchanged as instructed. Exact intended PNGs are force-staged explicitly so they are not silently omitted; future exports need the same deliberate path review.
