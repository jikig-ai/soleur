---
title: "docs: factory runner ADR — execution engine and runner wire contract (#14326)"
type: docs
date: 2026-12-18
slug: docs-factory-runner-adr-execution-engine
branch: feat-factory-runner-adr-14326
issue: 14326
closes: none
refs: [14326, 14038, 14053, 14327]
priority: p3
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# docs: factory runner ADR — execution engine and runner wire contract

> **Amended at review, 2026-12-18 (PR #14360).** ADR-352 is authoritative wherever this plan differs. Review changed:
> purge is `POST /v1/purge`, carrying only `tenantIdHash` (no raw ID in a URL); nonce rows are pruned at 600 s, not
> kept 30 days, and `erased_tenants` rows are swept at `expires_at`; `runner-unacknowledged` means workspaces gone within 23 h 30 min and `ops` rows within 30 days; the
> `400` cap refusal is signed. The phase text below is kept as planned.

## Overview

This PR is design only. It writes **ADR-352** (provisional number, status `proposed`) for the dedicated Hetzner factory runner. That is the service the ADR-344 Factory Orchestrator Worker sends agent stages to in `hetzner_tunnel` mode. The ADR records the brainstorm decisions D1-D16, their rejected alternatives, the runner side of the wire contract, the credential inventory, and a "PLANNED, not built" list. Alongside it, the PR:

- amends ADR-344 §2.3.1 so each open runner item points to the ADR-352 decision that settles it, while keeping the label "Worker-side contract v0 (proposed)";
- repoints the cutover runbook to ADR-352;
- corrects three C4 relationship descriptions that the decisions make false;
- adds the EC-4 runner limb to the counsel brief, which has not been sent.

Nothing ships besides `knowledge-base/` text and the regenerated C4 JSON: no runner code, Terraform, Worker change, Doppler write, `docs/legal/*` edit or ledger edit. The PR body says `Ref #14326`, not `Closes`, because #14326 also tracks the build.

## Research Reconciliation — Spec vs. Codebase

| Spec / brainstorm claim | Reality (verified 2026-12-18) | Plan response |
|---|---|---|
| D2: runner reads "a Doppler config `dev_factory_runner` … with a config-scoped token", "no credential shared with web hosts" | **Measured 2026-12-18 (secret names only, `doppler secrets --only-names --json`):** the existing branch config `soleur/dev_factory_staging` (77 names) shares **62 non-`DOPPLER_*` names** with the web-platform root `soleur/dev` (65 names), among them `BUTTONDOWN_API_KEY` and `BYOK_DELEGATIONS_ALLOWLIST_ORG_IDS`. Branch configs inherit their root's secrets. A `dev_factory_runner` branch of `soleur/dev` would therefore hand the runner's config-scoped token web-platform secrets, which breaks D2. | ADR-352 D2 is corrected: the runner reads a **root** config in its **own Doppler project** (provisionally `soleur-factory-runner`, one environment `stg`). No inheritance from `soleur/dev`. The Worker-side copies of the dispatch and callback secrets stay in `dev_factory_staging`, which only Terraform reads and for which no machine token is minted. Ruling basis: D2's own property ("no credential shared with web hosts") plus the measurement above. Confirmed by the CTO plan-review seat (2026-12-18), with the shape of `apps/web-platform/infra/infra-app-project.tf` and one shared `random_password` per secret. Separately, `apps/factory-orchestrator/infra/{access,outputs,variables}.tf` call `dev_factory_staging` "isolated" while it inherits 62 dev names. That is a pre-existing wording defect in another subsystem: file an issue (Phase 5), do not fix it here. |
| D11: "the Worker clamps to the same [23 h] in `hetzner_tunnel` mode" | The Worker has no clamp and no 23 h constant. `MAX_STAGE_TIMEOUT_MS = 86_400_000` ("(24h)") in `apps/factory-orchestrator/worker/src/contracts.ts` is enforced by **refusal**: `GuardRefusalError("invalid_envelope_value", 400, "timeoutMs out of bounds")` in `assertMinimalOrchestratorPayload` (`apps/factory-orchestrator/worker/src/contracts.ts`), and again in the workflow `run()` bound check (`apps/factory-orchestrator/worker/src/workflow.ts`) before `step.waitForEvent`. | The ADR states the runner refuses `timeoutMs` above 23 h (400 `stage_timeout_exceeds_runner_cap`). It also lists as **PLANNED** a Worker change that lowers the accepted bound to 23 h in `hetzner_tunnel` mode, keeping the existing refusal semantics rather than clamping. Ruling basis: an existing refusal path is already there, and a silent clamp would change the stage's requested budget without telling the caller. |
| TR4: "register it in the ADR index" | No ADR index is committed. `knowledge-base/INDEX.md` is a gitignored cache built by `scripts/generate-kb-index.sh` (ADR-235). `scripts/check-adr-ordinals.sh` states "ADR INDEX.md does NOT exist". | The file itself is the registration. Cross-references go into ADR-344's `related_adrs` frontmatter, §2.3.1, §2.4 and the runbook. TR4 wording in spec.md is corrected in this PR. |
| D4: the runner "runs the shared golden vectors" | 8 vectors cover all 4 `HMAC_DIRECTIONS`. Every `hmacMaterial` is 20 ASCII bytes, while `runner-tunnel-bridge.ts` enforces a 32-byte minimum on runner credentials. The HMAC primitive itself has no length check. | The ADR keeps D4 as written: the existing vectors test the primitive, and new synthesized `credentialGrade: true` vectors (≥32 B) test credential paths. It says plainly that the existing material is not credential-grade. |
| §2.3.1 open items | Lines ~575-583 list three: response signing, reply binding, `opKey` dedupe. Replay across restarts and purge-before-tombstone order are prose obligations. Log shipping is absent from §2.3.1 and appears only in runbook precondition (vii) and in `model.c4`. Reconcile 410 sits in table row ~557 ("a `410` mapping lands with `#14326`"). | The amendment annotates the 3 listed items. It adds ADR-352 pointers next to the replay, purge, reconcile-410 and log-shipping text, and adds no new obligations. |
| Issue #14326: "Doppler `dev_factory_staging` mirrors" vs D2 `dev_factory_runner` | Both are needed. The Worker's staging config holds the Worker's copy of the dispatch and callback secrets. The runner needs its own config, and per the D2 row above that config cannot be a `soleur/dev` branch. | The ADR names both sides and says which side reads which: the Worker uses `soleur/dev_factory_staging`, and the runner uses the root config of its own project. |
| C4 `factoryRunner -> github` edge: "clones tenant repositories and pushes stage commits with the repository credentials" | Under D1 the v1 synthetic engine makes no network call except the callback. GitHub credentials are a production-authorization gate. | This edge description is corrected in `model.c4` (it would otherwise mislead), and the JSON is regenerated. |
| Spec FR10: counsel brief "if not yet sent" | `knowledge-base/legal/drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md` has `status: draft-ready-for-operator-dispatch`. #14053 records the send as an open operator hold (`L1a-op1`), and no later comment says it was sent. | The EC-4 runner limb goes into the brief under EC-4 item 3 ("Non-R2 residual windows & active-workflow termination"). There is no #14053 comment. |
| Issue scope bullet: "Observable dispatch mode (… `dispatchMode` on `/health`)" | Not in the brainstorm's D1-D16. The cutover runbook's Mode check says the field is "added by #14327 per CTO F4b; #14326's body also lists it, whichever lands first". | Added to ADR-352's PLANNED list as owned by #14327 (CTO F4b), or by the #14326 build PR if that lands first, matching the runbook. |

## Research Insights

**Premise validation (Phase 0.6).**

- #14326, #14327, #14053, #14343 and #14038 are all OPEN.
- `collision-precheck.sh 14326` returned only PR #14360, which is this PR. No foreign runs.
- The highest ADR on `origin/main` is ADR-351, so the next free ordinal is **ADR-352**. It is provisional: `soleur:ship`'s ordinal gate re-checks it before merge.
- Every cited path resolves on the base commit (repo-research Q7): `workflow.ts` (`buildCanonicalHmacInput`, `createCanonicalHmacHeader`, `verifyCanonicalHmacHeader`), `contracts.ts` (`MinimalOrchestratorEnvelope`, `ALLOWED_ENVELOPE_KEYS`), `runner-tunnel-bridge.ts` (`reconcileByOpKey`), the golden-vector fixture, the `agent-runner.ts` imports (`createServiceClient`, `./byok`, `./ws-handler`, `@sentry/nextjs`), `cloud-init-git-data.yml` (cryptsetup LUKS), `vector.toml` (`[sources.host_scripts_journald]`), and `apps/web-platform/infra/ci-deploy.sh` (`node:sqlite` comment).
- The ADR corpus does not reject any proposed mechanism. ADR-349 records opencode as synthetic-only with the flag off, which supports D1's deferral.

**Property List (Phase 0.6b).**

- P1. A reader of the architecture corpus can find, in one document, how the runner executes stages, what it stores, how long, and what it never logs.
- P2. A reader of ADR-344 §2.3.1 can find, for each open runner item, the decision that settles it, and can see that nothing is built yet.
- P3. Counsel reviewing L1a sees the runner's retention and erasure obligations before advising.
- P4. The C4 model does not claim a runner behaviour the design rules out.
- P5. The build PR can be planned from the ADR without re-deriving the design.

**Cut List (Phase 0.6b).**

- ADR index row → P1 → the ADR file itself (no committed index exists).
- New C4 element for the runner's own tunnel → P4 → the `factoryRunner` technology string already names "its own Cloudflare Tunnel + Access app". No new element.
- New C4 `PLANNED` tag → P4 → the existing "PLANNED" title and description convention (10 occurrences). Adding a tag to `spec.c4` changes the model's shape for every view.
- #14053 supplementary comment → P3 → the unsent brief (FR10's own condition).

**Value-proposition measurement (Phase 0.6c).** Not applicable: no cost or performance saving is claimed.

**TR1: origin-side Access JWT validation.** Resolved from provider docs and source:

- The cloudflared per-ingress-rule option is `originRequest.access` with `required: true`, `teamName` and `audTag` (a list).
- The docs say it "Requires `cloudflared` to validate the Cloudflare Access JWT prior to proxying traffic to your origin": https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/configure-tunnels/origin-parameters/
- In the Terraform provider v5 the setting is `cloudflare_zero_trust_tunnel_cloudflared_config` → `config.ingress[].origin_request.access { required, team_name, aud_tag }`. `team_name` and `aud_tag` are required whenever the block is set (provider `docs/resources/zero_trust_tunnel_cloudflared_config.md` and `internal/services/zero_trust_tunnel_cloudflared_config/schema.go`, main branch).
- Source behaviour in `cloudflared` `ingress/middleware/jwtvalidator.go`:
  - a missing header gets 403 `no access token in request`;
  - an `aud` mismatch gets 403;
  - a signature or expiry error appears, from the HTTP/2 path, to surface as 502. The QUIC path was not traced.
- Caveats the ADR must carry as **build-PR verification items**:
  - (a) It is unconfirmed whether a **service-token** Access call (the Worker's machine credential) carries `Cf-Access-Jwt-Assertion` to the origin. If it does not, `required: true` would 403 the Worker, so this must be probed against the staging hostname before it is relied on.
  - (b) Use the per-ingress-rule block, not the top-level default. cloudflared issue #784 reports that the default-level `access` is ignored.
  - (c) Pin the cloudflared version.
- The documented alternative is application-level validation against `https://<team>.cloudflareaccess.com/cdn-cgi/access/certs` with an `aud`/`exp`/`nbf` check (Cloudflare "Validate JWTs" page). Either way, the 9-field HMAC stays the authenticator the runner trusts; the Access check is defence in depth.

**Institutional learnings applied.**

- `2026-07-15-replace-shaped-ops-are-net-zero-on-the-resource-they-exhaust.md`: an ADR corpus once reasoned about a volume that was never created. Every not-yet-built item in ADR-352 carries "PLANNED" in its sentence, not just in a section heading.
- `2026-09-30-the-adr-sentence-i-cited-was-about-another-routine...md`: each cite's paragraph subject is checked, not only that the text exists.
- `2026-05-25-pr1-of-sequenced-legal-disclosures-needs-temporal-qualifiers.md`: legal-facing wording is conditional ("on the merge of the build PR").
- `2026-12-15-ec4-erasure-export-honesty-and-legal-section-heading-grounding.md`: purge is "runner-acknowledged", never "verified", and the tombstone is written first.
- `2026-12-15-cloudflare-access-custom-domain-probe-aliasing-and-r2-lifecycle-order.md`: a bare 401 or 403 does not prove that origin validation works. The build PR's probe must hit a route where a bypassed origin answers differently.
- `2026-12-10-cloudflared-pq-timeout-and-followthrough-api-filters.md`: the vendor unit's `TimeoutStartSec=15` times out on a PQ fallback. This is noted in PLANNED infra.
- `knowledge-base/project/learnings/2026-05-13-re-review-after-fix-catches-new-p1s-and-adr-number-collision.md` and `knowledge-base/project/learnings/workflow-patterns/2026-07-05-adr-renumber-must-sweep-planning-docs-and-scripts-glob-orphan.md`: re-derive the ordinal across all `origin/*` refs before merge, and sweep every artifact for the old number if it is renumbered.
- `knowledge-base/project/learnings/2026-06-16-adr-c4-update-is-a-plan-deliverable-not-a-deferred-issue.md`, `knowledge-base/project/learnings/2026-06-18-c4-impact-requires-reading-all-diagrams-and-enumerating-external-actors.md` and `knowledge-base/project/learnings/2026-06-29-c4-source-edit-requires-regenerate-model-json-orphan-suite.md`: the C4 edit ships here, and `scripts/regenerate-c4-model.sh` is run after it.
- `2026-12-17-the-fix-for-a-narrow-guard-shipped-a-narrow-guard.md`: write any measured counts last.
- `2026-05-16-adr-amendment-required-when-reversing...md`: the ADR-344 amendment ships in the same PR.

**Gates that scan this PR's files.**

- `scripts/lint-infra-no-human-steps.py` scans `decisions/*.md` and plans (lefthook and CI).
- `scripts/check-adr-ordinals.sh` (CI).
- `scripts/markdown-lint.sh` on all `*.md`.
- `c4-model-regenerate` (lefthook, on `*.c4`).
- `lint-encryption-posture.py` does **not** scan `decisions/`.
- No open `code-review` issue names any planned file.

**Conventions.**

- Recent ADRs (349-351) use the frontmatter keys `title`, `status`, `date`, `plan`, `spec`, `issue`, `related`, with the sections Context / Decision / Alternatives Considered / Consequences / References.
- `plugins/soleur/skills/architecture/references/adr-template.md` is stale: it lists `status: active | superseded` and uses "Considered Options". ADR-352 follows the corpus. The stale template is out of scope and is acknowledged below.
- Stack skill: `soleur:typescript-node` is detected (the repo has tsconfig). It does not apply, because this PR writes no code.
- Functional-overlap discovery: 3/3 registries searched, 0 installed. Generic ADR and webhook skills duplicate `soleur:architecture`.

## Implementation Phases

### Phase 1: ADR-352

Create `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md`.

- Frontmatter: `title`, `status: proposed`, `date: 2026-12-18`, `plan` (this file), `spec`, `brainstorm`, `issue: 14326`, `related: [ADR-344, ADR-349, ADR-331, ADR-235]`. Before citing each related ADR, verify its number and subject.
- `##` headings in this exact order (AC1): `Context`, `Decision`, `Obligation matrix`, `PLANNED, not built`, `Credential inventory and first-revoke order`, `Legal posture`, `Alternatives Considered`, `Consequences`, `References`. Under `## Decision`, each of D1-D16 gets its own `### D<n> — <name>` heading (AC2), plus one `### Volume lifecycle`.

1. **`## Context`**
   - Gate 3 is NOT PASSED (PARTIAL), and PA-42 is NOT LIVE.
   - §2.3.1 holds the Worker-side contract v0 (proposed).
   - The cutover is #14327.
   - An **"On `main` today:"** bullet list names only what exists, each with a content anchor. This list is the only place present tense describes the system (AC6b):
     - the Worker-side contract;
     - `MinimalOrchestratorEnvelope` and `ALLOWED_ENVELOPE_KEYS` in `apps/factory-orchestrator/worker/src/contracts.ts`;
     - the golden-vector fixture;
     - `reconcileByOpKey` and the 32-byte credential minimum in `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts`;
     - the 24 h refusal (`MAX_STAGE_TIMEOUT_MS`);
     - `installTenantTombstone`;
     - the `isTenantErased` binding in `apps/factory-orchestrator/worker/src/cf-runtime.ts`;
     - `readDispatchErrorCode` and the `case 503` → `retryable_upstream` mapping in `dispatchStageOverTunnel`.
2. **`## Decision`**, with one `###` per decision:
   - **D1 Engine** (FR1). A thin `apps/factory-runner/` service behind a `StageEngine` interface. The v1 engine is `synthetic` only. Each rejected alternative is listed with file evidence. Extracting the real engine is a production-authorization gate.
   - **D2 Isolation.** Cite the Doppler measurement from the reconciliation table.
     - The runner gets its own Doppler **project** `soleur-factory-runner` with root config `stg`, shaped like `apps/web-platform/infra/infra-app-project.tf` (`doppler_project` + `doppler_environment`, `prevent_destroy`).
     - The Worker-side copies (`dev_factory_staging`) and the runner-side copies of the dispatch and callback secrets read one `random_password`, so a rotation is one apply.
     - The runner root's Terraform holds no `doppler_service_token` and no `data "doppler_secret(s)"`. The build PR decides how the read token is minted so that it never sits in Terraform state, with no hand-mint step. It also checks that its Terraform Doppler token can create a project before apply.
     - The runner fetch agent sets `minVersion: "TLSv1.3"` (PLANNED).
   - **D3 Runtime.**
   - **D4 HMAC module.** A shared `apps/factory-orchestrator/contract/canonical-hmac.ts` (PLANNED). The existing vector material is 20 bytes; `credentialGrade` vectors must be ≥32 B.
   - **D5 Response signing.** Direction `runner-to-worker-response`, signed with `FACTORY_RUNNER_DISPATCH_HMAC_SECRET`. The canonical input uses the request's method and path and echoes the request nonce. The HTTP status and `opKey` (for purge, the tenant hash) are bound in the signed body.
     - Signed responses: dispatch 202, 409 and 410; reconcile 200 and 410; purge 200.
     - An unsigned purge 200 is recorded as `runner-unacknowledged`.
   - **D6 Nonces.**
     - Recovery after volume loss is expected to answer `503 nonce_store_fresh` for 300 s, and ADR-352 names this as expected, not an incident.
     - Purge is exempt from `nonce_store_fresh`, because replaying it is harmless.
   - **D7 State and restart.**
     - At startup the runner sends a signed failure callback with reason `runner_restart_aborted` for each op it aborted.
     - A dispatch matching a completed `(opKey, executionEpoch, stageAttempt)` row is answered 409 `duplicate_in_flight`, and the runner re-sends the stored terminal callback. A new attempt must carry a higher `stageAttempt` or `executionEpoch`.
   - **D8 Storage.**
     - SQLite opens only on the mounted LUKS mapper path, and the mount is checked before the runner listens.
     - If mount or unlock fails, every endpoint answers 503 `state_store_unavailable` and `/health` fails. The runner never creates a database on the root filesystem.
   - **D9 Tenant identifiers.** `tenantIdHash` is pseudonymous personal data (Art. 4(5)).
   - **D10 Purge.** Idempotent. In one transaction it inserts `erased_tenants` (`expires_at = max(existing, now + 30 d)`), aborts the tenant's stages, deletes its workspaces and its `ops` rows, then signs the 200. A tenant with no ops still gets a 200 and a row.
     - The cascade retries for 23 h 30 min and records `runner-acknowledged` or `runner-unacknowledged (bounded by 23 h 30 min)`.
     - The Worker tombstone (`isTenantErased`) is the authority and refuses dispatch before the runner is reached.
     - Reconcile 410 is answered only when an `erased_tenants` row exists.
   - **D11 Lifetime.**
     - The runner refuses a `timeoutMs` over 23 h (400) and kills a stage at `timeoutMs − 60 s`, sending a `timeout` failure callback and deleting the workspace.
     - The sweeper runs at startup and every 15 min. It also deletes `ops` and nonce rows 30 days after completion, whether or not a purge was acknowledged. That is the retention bound for the LUKS-volume rows.
     - The Worker's 23 h bound lands in or before the PR that enables `hetzner_tunnel` against the runner.
   - **D12 Logs** (FR6): field allowlist and exclusions, journald, and the Vector allowlist with its drift fixture.
   - **D13 Admission.**
   - **D14 Infra shape for the build PR**: `origin_request.access { required = true, team_name, aud_tag }` per TR1, with caveats (a)-(c).
   - **D15 Sequencing** (G3): renew the sink PQC exception once before 2027-03-06; reminder around 2027-02-20 on #14327.
   - **D16 PLANNED marking.**
   - **Wire contract** (FR2, FR3), inside D5-D7: one table per endpoint.
     - `/v1/dispatch`: 202 / 409 `stale_execution_epoch` or `duplicate_in_flight` / 410 `tenant_erased` / 429 with `Retry-After` / 503 `nonce_store_fresh` or `state_store_unavailable` / 400 `stage_timeout_exceeds_runner_cap`.
     - Runner error bodies are `{"code":"<reason>"}`. The key is `code`, which `readDispatchErrorCode` reads, not `reason`.
     - `/v1/reconcile`: the four-key echo plus `workspace: present|absent`.
     - Callbacks: direction `runner-to-worker`.
       - On 409, 404 or 410: abort, delete the workspace, no retry.
       - On 400 or 413: abort, no retry, log `callback_rejected`.
       - On 401, 503 or a transport error: retry with a fresh nonce and jittered backoff, bounded by the stage deadline plus 15 min.
       - `ops.callback_state` is `pending`, `delivered` or `abandoned`.
   - **`### Volume lifecycle`.**
     - The LUKS `hcloud_volume` is a separate resource with `delete_protection = true` and `prevent_destroy`. It survives every host replace, including the D3 image-change replace, by detach and re-attach.
     - cloud-init guards `luksFormat` with `isLuks`. An unlock failure fails closed and alerts; it never reformats.
     - If the volume is lost, the D6 fresh-store refusal covers replay, and the Worker tombstone covers erasure.
3. **`## Obligation matrix`.** One table: decision | side (`runner`, `Worker`, `infra`) | status (`PLANNED`) | the §2.3.1 item it closes. It is the single owner of the build items. `## PLANNED, not built` points here and lists only the production gates. Worker rows:
   - D4: extract the HMAC module out of `apps/factory-orchestrator/worker/src/workflow.ts`.
   - D5: verify response signatures on every signed response.
   - D6: replace the terminal `retryable_upstream` handling of 503 with bounded retry plus backoff that covers the 300 s fresh-store window. The 503 status mapping already exists on `main`.
   - D7: bind reconcile replies on `runId`, `executionEpoch`, `stageAttempt` and `opKey`. Accept the `runner_restart_aborted` failure callback reason.
   - D10:
     - map reconcile 410 `tenant_erased` to the cancel path only if `isTenantErased` confirms it, otherwise `probe_error`;
     - check the tombstone on every dispatch attempt, including step retries;
     - record `runner-acknowledged` or `runner-unacknowledged`.
   - D11: lower the accepted `timeoutMs` bound to 23 h in `hetzner_tunnel` mode, landing in or before the enabling PR.
   - Dispatch mapping:
     - 429 with `Retry-After` is retried;
     - 400 `stage_timeout_exceeds_runner_cap` is terminal `failed`;
     - 409 `duplicate_in_flight` waits for the callback.
   - `dispatchMode` on `/health`, owned by #14327, or by the #14326 build PR if that lands first.

   Infra rows: Terraform A1/A2/A3; Better Stack marker and Vector rows; origin Access validation with its service-token probe; encryption-posture ledger rows; Hetzner posture and Article 30 PA-42 edits.
4. **`## PLANNED, not built`** (D16, FR8): "Build items: see Obligation matrix." Production gates: real engine, response-signing enforcement in production, keyward key release, and L1a EC-1..EC-5 extended to the runner.
5. **`## Credential inventory and first-revoke order`** (FR7). Seven credentials in the spec's order, each with holder, reader, and rotation and revoke path.
6. **`## Legal posture`** (FR9). Same Hetzner account; a dedicated project owned by the signing account; EU-only `hel1`/`fsn1`/`nbg1`; no foreign project members; no new sub-processor; Better Stack is an existing recipient. Doc edits land with the build PR, worded "on the merge of PR #N".
7. **`## Alternatives Considered`** (G1). A table of rejected options, each with its reason: repackage `apps/web-platform/server/agent-runner.ts`; a standalone bwrap re-implementation; opencode-launcher as a library today; a `soleur/dev` branch config; unsigned responses; in-memory nonces; workspace on a persistent volume; raw tenant IDs; a 25 h cap; build now instead of renewing the sink exception.
8. **`## Consequences`**:
   - D8's 2 GiB tmpfs and D14's single small host are sized for the synthetic engine. They are re-decided at the real-engine production gate.
   - D2 isolation, the wire contract, and replay and erasure handling do not depend on the engine.
9. **`## References`**: the brainstorm, the spec, the Gate 3 report, the runbook, and the TR1 URLs.

- Citation style:
  - cite **content anchors**, not bare line numbers (`cq-cite-content-anchor-not-line-number`);
  - cite every repository file by its **full repo-relative path**, never by basename.
- Wording rule: every sentence about something not yet built carries "PLANNED" or a future or conditional verb. Present tense is used only in the Context "On `main` today:" list.

### Phase 2: ADR-344 amendment

Edit `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`. Existing Worker-side obligation text is not reworded.

- Frontmatter: add `ADR-352-factory-runner-execution-engine-and-runner-contract` to `related_adrs`.
- On each physical line that holds "runner ADR", add `(ADR-352)` as a parenthetical. Do not change the existing words, and do not put the pointer on the next line, because AC6 greps by line.
- §2.3.1 status line: keep "v0 (proposed)". Add "runner side designed in ADR-352 (proposed, 2026-12-18); ratified when the #14326 build PR merges."
- §2.3.1 table rows on reconcile 410 and response signing: append an ADR-352 pointer.
- Open-items list: annotate each of the 3 bullets with its ADR-352 subsection. All stay open.
- At the replay-across-restart prose and the tombstone-before-purge prose, add ADR-352 pointers.
- Add one line to §2.3.1: "PLANNED Worker-side changes are owned by ADR-352 § Obligation matrix (rows with side `Worker`)." The rows are not copied here.
- §2.4 managed-provider row: repoint to ADR-352, using the same-line parenthetical.

### Phase 3: runbook repoint

Edit `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`:

- Repoint "to be ratified by the #14326 runner ADR" to name ADR-352 (proposed), on the same line.
- Add an ADR-352 D12 Logs pointer to precondition (vii).
- Precondition 1 becomes "**#14326 build PR merged**, with ADR-352 moved from `proposed` to accepted (execution engine, response signing per CTO S4, restart replay property per CTO S7)". Leave the Gate line unchanged.
- Phrase nothing as a human infrastructure step.

The Gate 3 audit report (`knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md`) is a dated point-in-time record and is **not** edited.

### Phase 4: C4 correction

Edit `knowledge-base/engineering/architecture/diagrams/model.c4`. Only the two edges that D1 and D2 falsify change:

- `factoryRunner -> github`: the edge exists only for the real engine, which is a production-authorization gate, and the v1 synthetic engine makes no GitHub call.
- `factoryRunner -> doppler`: replace "its dev-rooted staging Doppler config" with "the root config of its own Doppler project (no `soleur/dev` inheritance), PLANNED (ADR-352)".
- No element, view, or new edge changes. Edges such as GHCR and purge are added by the build PR when they exist (simplicity review).
- Run `bash scripts/regenerate-c4-model.sh` and commit `model.likec4.json`.

C4 completeness: `spec.c4` was read in full. `views.c4` `view containers of platform` already includes every element involved. There are no new human actors, external systems or data stores, because the runner's SQLite is internal to the container. `plugins/soleur/test/c4-count-parity.test.sh` stays green, since the cron, heartbeat and emitter counts are untouched.

### Phase 5: counsel brief, spec, follow-up issue

- `knowledge-base/legal/drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md`: add an EC-4 item 3 "runner limb" covering:
  - the workspace cap (≤23 h 30 min, tmpfs);
  - `erased_tenants` (unsalted SHA-256, 30-day expiry, refreshed on retry without reset);
  - the 30-day `ops` and nonce retention bound;
  - purge as `runner-acknowledged`;
  - the log exclusions.

  It asks counsel whether those windows are acceptable under Art. 17, worded conditionally. The brief's `status` and its send hold are unchanged, and the send hold does not wait on this PR.
- `knowledge-base/project/specs/feat-factory-runner-adr-14326/spec.md`:
  - TR4 index clause becomes "the ADR file is the registration (no committed index, ADR-235); cross-reference from ADR-344 `related_adrs`".
  - TR4 C4 clause becomes "C4 changes are limited to the two edge descriptions D1/D2 falsify".
  - Add one line under FR5: "Corrections to D2, D11 and TR4: see the plan's Research Reconciliation and ADR-352."
- After searching for an existing issue, file one issue (label `deferred-scope-out`, milestone "Post-MVP / Later") about the "isolated" Doppler wording that the measured inheritance contradicts, in:
  - `apps/factory-orchestrator/infra/access.tf`
  - `apps/factory-orchestrator/infra/outputs.tf`
  - `apps/factory-orchestrator/infra/variables.tf`

  > **Disposition changed at work time (2026-12-18):** the `code-simplicity-reviewer` co-sign returned DISSENT. The #14326 build PR edits `apps/factory-orchestrator/infra/` anyway, and whether `dev_factory_staging` should stop inheriting from `soleur/dev` is an isolation decision, not only wording. So no issue was filed; the finding is the "D2 Worker Doppler wording" row of ADR-352 § Obligation matrix, owned by the build PR.

### Phase 6: verification

Run the acceptance-criteria commands below.

## Files to Create

- `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md`

## Files to Edit

- `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`
- `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (regenerated, not hand-edited)
- `knowledge-base/legal/drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md`
- `knowledge-base/project/specs/feat-factory-runner-adr-14326/spec.md`

## Open Code-Review Overlap

None. On 2026-12-18 no open `code-review` issue body named any planned file (the ADR-344 file, the runbook, the counsel brief, `model.c4`, `model.likec4.json`, ADR-352, `factory-runner`).

## Architecture Decision (ADR/C4)

### ADR

- Create **ADR-352** (provisional): the factory runner's execution engine and runner-side wire contract (D1-D16).
- Amend **ADR-344** §2.3.1 and §2.4 with pointers, and add `related_adrs`.
- If the ordinal moves at ship, run `git grep -n 'ADR-352' -- knowledge-base plugins ':!knowledge-base/project/plans/archive'` and `git ls-files | grep ADR-352`. Repoint every hit, including the ADR filename and the ADR-344 `related_adrs` slug, then regenerate `model.likec4.json`.

### C4 views

- Container view (`view containers of platform`): two existing relationship descriptions are corrected (`factoryRunner -> github`, `factoryRunner -> doppler`), because D1 and D2 falsify them. The GHCR and purge edges are added by the build PR when those exist (plan-review simplicity cut).
- No element is added and no view changes.
- The enumeration is in Phase 4.

### Sequencing

ADR-352 is `proposed` and describes the target state. ADR-344 §2.3.1 stays "v0 (proposed)". Both move to accepted or adopting only when the #14326 build PR merges. That is recorded in ADR-352's PLANNED section, not deferred to a new issue.

## Infrastructure (IaC)

### Terraform changes

None in this PR. ADR-352 D14 records the build PR's IaC shape as PLANNED:

- extend `apps/factory-orchestrator/infra/`;
- stages A1, A2 and A3 gated by `var.runner_stage`, never `-target`;
- an `hcloud_server` in a dedicated project, with an `hcloud_firewall` with zero inbound rules;
- `hcloud_volume` (10 GB, LUKS in the guest);
- `cloudflare_zero_trust_tunnel_cloudflared` plus a config with per-ingress `origin_request.access`;
- DNS, the Access app, policy and service token;
- `random_password` for the HMAC secrets;
- Doppler: the root config of the runner's own Doppler project (provisionally `soleur-factory-runner`, environment `stg`), read through a config-scoped token. It must not be a branch of `soleur/dev`, which would inherit 62 web-platform secret names (see the D2 reconciliation row).

### Apply path

For this PR: no apply. For the build PR, ADR-352 records path (a): cloud-init only, on a host that is not yet provisioned. A2 destroys the old host before creating its replacement. The Hetzner project creation and the attended apply remain the #14326 operator holds and are not part of this PR.

### Host fan-out

Not applicable. There is no `terraform_data` SSH provisioner, and the runner has no fleet siblings.

### Distinctness / drift safeguards

A separate Hetzner project, and a separate Doppler **project**, because a branch of `soleur/dev` inherits 62 web-platform secret names (measured, reconciliation table). No `hcloud_network` is shared with the web hosts. All of this is recorded in ADR-352 D2.

### Vendor-tier reality check

None for this PR. The build PR checks the Hetzner smallest shared-vCPU x86 type and its availability in `hel1`.

## Encryption Posture

This PR provisions **no** store and opens **no** connection. The block below records the **designed** posture that ADR-352 commits the build PR to. Every row is PLANNED and gets its live verification in the build PR's plan and ledger rows.

```yaml
at_rest:
  - store: factory-runner hcloud_volume (SQLite ops/nonces/erased_tenants) — PLANNED
    mechanism: luks
    pqc_status: unverified  # LUKS2 aes-xts-plain64 --key-size 512 (256-bit effective); promoted to symmetric-256-grover-safe with symmetric_key_bits: 256 by the build PR's ledger row once device_binding resolves
    evidence: design target ADR-352 Storage (D8); pattern apps/web-platform/infra/cloud-init-git-data.yml "cryptsetup runs HERE"
    defends_against: a seized, RMA'd or snapshotted Hetzner volume read outside the running guest
    does_not_defend: a compromised running host with the volume unlocked; a leaked staging Doppler token that holds the LUKS key (keyward release is a production gate)
    disclosed_as: not-publicly-claimed
    live_verification: unavailable:not built (build PR under #14326)
  - store: factory-runner workspace root (tmpfs 2 GiB) — PLANNED
    mechanism: plaintext-exception
    pqc_status: plaintext-exception
    evidence: design target ADR-352 Storage (D8) — RAM-backed, never written to disk, ≤23 h 30 min lifetime
    defends_against: residue on disk after a stage, an erasure, or a host replace
    does_not_defend: a memory read on a compromised running host; swap if enabled (ADR-352 requires no swap)
    disclosed_as: not-publicly-claimed
    live_verification: unavailable:not built (build PR under #14326)
in_transit:
  - connection: factory-orchestrator Worker -> factory runner (Cloudflare Tunnel + Access) — PLANNED
    enforced_at: design target ADR-352 Infra shape (D14) — origin_request.access required + 9-field HMAC
    tls: TLS 1.3 at the Cloudflare edge; cloudflared QUIC tunnel to the origin host
    min_tls_version: "1.3"
    cert_verification: on
    pqc_kex: hybrid-mlkem
    pqc_evidence: design target — cloudflared TUNNEL_POST_QUANTUM=true as on the existing soleur-cloudflared connector (model.c4 bastion); live KEX signal captured by the build PR
    does_not_defend: a compromised Worker or a leaked dispatch HMAC secret plus a valid Access service token
    disclosed_as: not-publicly-claimed
  - connection: factory runner -> Worker /v1/callbacks/stage — PLANNED
    enforced_at: design target ADR-352 Wire contract (callbacks) — HTTPS to WORKER_ORIGIN + runner-to-worker HMAC
    tls: TLS 1.3 to the Cloudflare edge from Node 24
    min_tls_version: "1.3"  # ADR-352 requires the runner's fetch agent to set minVersion "TLSv1.3" (PLANNED); Node's default floor is TLSv1.2
    cert_verification: on
    pqc_kex: hybrid-mlkem
    pqc_evidence: design target — Node 24 client offering X25519MLKEM768; the build PR records the negotiated group or files a classical-exception
    does_not_defend: a leaked callback HMAC secret
    disclosed_as: not-publicly-claimed
exception:
  justification: the tmpfs workspace is RAM-backed and short-lived, so disk encryption does not apply; its protection is lifetime and host isolation
  tracking_issue: "#14326"
  reevaluate_when: the real (non-synthetic) engine or customer data is admitted (production-authorization gate)
  expires_on: 2027-03-18
```

## Observability

Pure-docs plan: there are no Files-to-Edit under `apps/*/server/`, `apps/*/src/`, `apps/*/infra/` or `plugins/*/scripts/`, and this PR adds no infrastructure surface. The section is skipped per Phase 2.9. ADR-352 D12 records the runner's designed observability: Better Stack via the Vector allowlist with a drift fixture, and the `dispatchMode` field on the Worker's `/health`. All of it is PLANNED for the build PR.

## Operator Holds

None for this PR. The build holds stay on #14326: the Hetzner project and token creation, and the attended apply. #14327 carries the cutover apply holds.

## User-Brand Impact

- **If this lands broken, the user experiences:** no immediate effect, because nothing is deployed. A wrong ADR would lead the build PR to ship a runner that keeps a tenant's workspace or identifier after erasure, logs raw identifiers, or accepts a replayed dispatch. The surfaces at risk are the planned `factory-runner-staging.soleur.ai` `/v1/dispatch`, `/v1/reconcile` and `/v1/tenants/<id>/purge`.
- **If this leaks, the user's data is exposed via:** a design that omits the erased-tenant refusal, the workspace lifetime cap, or the log field allowlist. One erased user's data or identifier would then survive in runner storage or Better Stack.
- **Brand-survival threshold:** `single-user incident`.
- **Threshold decision (challengeable):** carried forward from the brainstorm's framing. One user's surviving data after an Art. 17 request is a brand-ending trust breach, even though only synthetic tenants are admitted today.

CPO sign-off: approved at plan time by the `soleur:product:cpo` plan-review seat on 2026-12-18. That review checked roadmap fit, found no scope creep, and found the User-Brand Impact section concrete. Its one defect, the stale `dev_factory_runner` line in Infrastructure, is fixed. The brief's send hold (#14053 L1a) does not wait on this PR. `soleur:engineering:review:user-impact-reviewer` runs at review.

## Plan Review

Panel on 2026-12-18 (`detect-stack.sh`: `source=plan`, docs-only):
- engineering seats: `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:code-simplicity-reviewer`, and `soleur:product:spec-flow-analyzer` (added because of the single-user-incident threshold);
- named seats: `soleur:engineering:cto` (developer-experience lens) and `soleur:product:cpo`.

Every finding was classified Mechanical and applied. None cut operator-requested scope, added a vendor or cost, or touched data irreversibly, so no `decision-challenges.md` row was written.

- **Cuts (simplicity seat, CTO seat agreeing on the mirror):**
  - the ADR-344 mirror list of Worker rows, replaced by one pointer to the obligation matrix;
  - the separate "Exists on main today" and "Real-engine requirements" sections, folded into Context and Consequences;
  - the separate PLANNED checklist, now the matrix;
  - the ADR-344 log-shipping note;
  - the GHCR edge, purge edge and runner description in C4;
  - the FR5/FR7 spec notes;
  - AC12, which is covered by the ship ordinal gate.
- **Contract fixes (architecture seat):**
  - runner error bodies use the `code` key;
  - the D6 Worker row asks for retry, not just a 503 mapping;
  - new Worker rows for reply binding and reconcile 410;
  - signing inputs;
  - D11 sequencing;
  - the callback rejection policy;
  - an explicit ADR heading order;
  - same-line ADR-344 pointers.
- **Flow gaps (flow-analysis seat):**
  - a fail-closed state store (`state_store_unavailable`);
  - a restart-abort callback, plus completed-op re-dispatch;
  - callback retry and `callback_state`;
  - `ops` retention, and `ops` deletion on purge;
  - purge idempotency and ordering;
  - the full signed-response list;
  - deadline kill;
  - Worker mappings for 429, 400 and 409.
- **CTO rulings:** D2's separate Doppler project and the volume lifecycle are confirmed. Additions: a shared `random_password`, the volume conditions (`delete_protection`, `isLuks` guard, fail closed on unlock failure), the expected 300 s `nonce_store_fresh` window, no Doppler tokens in Terraform state, a check of the Terraform Doppler token's scope, and the follow-up issue widened to three files.
- **CPO:** sign-off approved. Its stale `dev_factory_runner` line is fixed.

## Domain Review

**Domains relevant:** Engineering, Product, Legal (carried forward from the brainstorm's `## Domain Assessments`).

### Engineering

**Status:** reviewed (CTO, brainstorm triad 2026-12-18, reconciled with the CLO rulings)
**Assessment:** A thin separate runner with a synthetic engine, a shared Web-Crypto HMAC module, response signing now, SQLite on a LUKS volume for replay and dedupe, tmpfs workspaces, and a 23 h cap. ADR-first is sound as long as every build item is written as PLANNED. Reconciliation added at plan time: the Worker's 24 h bound is a refusal, not a clamp. The plan keeps the refusal semantics and marks the 23 h Worker change PLANNED.

### Legal

**Status:** reviewed (CLO, brainstorm triad 2026-12-18)
**Assessment:** A separate Hetzner project under the same account does not change processor posture, given the owning account, the EU-only location and no foreign members. The ADR must state workspace lifetime, encrypted storage, the hashed erased-tenant record and the log exclusions. Production needs EC-1..EC-5 extended to the runner. The EC-4 runner limb goes into the unsent brief. `soleur:gdpr-gate` runs at Phase 2.7 (see below).

### Product/UX Gate

**Tier:** none. There is no UI surface; no file in either list matches the UI-surface globs.
**Brainstorm-recommended specialists:** none.

## GDPR Gate (Phase 2.7)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

Run on 2026-12-18 against this plan and the spec FR/TR sections (spec TR3).

- Path scan: 7 planned files examined, 0 matched the canonical regulated-data regex. All files are under `knowledge-base/`.
- Corpus: `last-verified` is 11 days stale, so no staleness banner fired.
- Art. 6, Art. 5(1)(e) and Art. 9: no schema column is introduced, so these checks did not fire.

### `GDPR-Art-17` — runner erasure must have a bound even when purge fails

**Severity:** Important
**Article:** Art. 17, Art. 5(1)(e)
**Location:** plan Phase 1 → ADR-352 "Storage, tenant identifiers, purge and lifetime"
**Pattern matched:** erasure endpoint `/v1/tenants/<id>/purge`
**Why this matters:** D10 calls purge after the tombstone. If the purge call fails or the runner is unreachable, the workspace persists until something else removes it.
**What to do:** ADR-352 must state four things:

- The 23 h 30 min workspace bound and the 15-minute sweeper (D11) are the backstop that ends retention even when purge is never acknowledged.
- The erase cascade records "runner-acknowledged" or "runner-unacknowledged (bounded by 23 h 30 min)".
- Dispatch for an erased tenant is refused by the Worker tombstone before the runner is reached.
- `erased_tenants` stores the unsalted SHA-256 hash. That hash is pseudonymous personal data (Art. 4(5)), kept 30 days for the refusal purpose.

Folded into Phase 1.

### `GDPR-Chapter-V` — runner log export to Better Stack

**Severity:** Suggestion. No new vendor: Better Stack is in `## Vendor DPA Status`, with an AUTO DPA, `Better Stack, Inc.` as the contracting entity, storage in `eu-central-1`, and a Chapter V transfer engaged under EU-US DPF plus SCCs.
**Article:** Art. 44-49
**Location:** plan Phase 1 → ADR-352 "Logs"
**Pattern matched:** log export via Vector to Better Stack
**Why this matters:** runner logs carry `tenantIdHash`, which is pseudonymous personal data, so they are covered by the existing transfer basis.
**What to do:** ADR-352 Legal posture names Better Stack as an existing recipient under its existing DPA. The PA-42 Article 30 recipient entry update stays PLANNED for the build PR.

### Art. 35 DPIA — production gate

**Severity:** Suggestion
**What to do:** ADR-352 PLANNED, under production gates: reconsider an Art. 35 DPIA screening before the real engine processes tenant repositories. The synthetic-only v1 processes no customer personal data.

No `Critical` finding. No `compliance-posture.md` write.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | [brief] "Factory runner ADR (execution engine and runner contract), design-only PR (no code, no terraform, no apply)" | Phase 1 (ADR-352), Phase 2 (ADR-344 amendment) | mapped |
| 2 | [issue #14326] "Brainstorm + ADR for the runner execution engine (reuse web-platform agent stack vs standalone runtime)." | Phase 1 Engine subsection (D1) | mapped |
| 3 | [issue #14326] "Runner service implementing the wire contract recorded in ADR-344 …" | ADR-352 Wire contract (design) + PLANNED list | descoped — justification: operator chose "Design now, build later" (2026-12-18); the build PR implements it |
| 4 | [issue #14326] "Terraform, extending `apps/factory-orchestrator/infra/` …" | ADR-352 Infra shape (D14), PLANNED | descoped — justification: same operator sequencing decision; no Terraform in a design-only PR |
| 5 | [issue #14326] "Encryption-posture ledger rows for the new connections; Access service-token expiry notification coverage." | ADR-352 PLANNED list; plan `## Encryption Posture` (designed) | descoped — justification: ledger edits are build-PR scope per spec Non-Goals |
| 6 | [issue #14326] "Observable dispatch mode (for example a `dispatchMode` field on the Worker `/health` payload)" | ADR-352 PLANNED list | descoped — justification: a Worker code change, build-PR scope |
| 7 | [issue #14326] "Legal follow-through (CLO, 2026-12-17): confirm the runner host is on the same Hetzner account in an EU datacenter and amend the Hetzner posture row; amend the Article 30 PA-42 recipient entry" | ADR-352 Legal posture (FR9); doc edits PLANNED | mapped (posture) / descoped (doc edits) — justification: spec Non-Goals; edits fire on the build PR's merge |
| 8 | [brief] "Then continue ADR-344 Gate 3 follow-through: #14326, #14327, #14053 …" | This plan (#14326); Phase 5 counsel brief (#14053); ADR-352 Sequencing (#14327) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| ADR-352 (Files to Create) | asks 1-2 | asked |
| ADR-344 amendment | — | inferred — justification: spec G2 and the amendment-ships-with-the-decision rule; without it §2.3.1 keeps pointing at a nonexistent "#14326 runner ADR" |
| Runbook repoint | — | inferred — justification: the runbook names "the #14326 runner ADR" as its design source; leaving it unrepointed creates a dangling reference |
| C4 `model.c4` + `model.likec4.json` | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable`; the `factoryRunner -> github` edge text contradicts D1 |
| Counsel brief EC-4 limb | ask 8 ("#14053") | asked |
| spec.md TR4/FR5 correction | — | inferred — justification: the reconciliation table; the spec must not assert an index or a Worker clamp that do not exist |

### Split Assessment

- Subsystems touched: 1 (`knowledge-base`)
- Planned files: 7 | Estimated changed lines: ~550 (ADR ~350, ADR-344 ~25, runbook ~10, C4 source ~10 + regenerated JSON, brief ~20, spec ~5)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

Set once for every check below: `F=knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md`, `A=knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`, `R=knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`. Every check starts with `test -f "$F" || echo MISSING-FILE`, so a missing file cannot pass as "prints nothing".

- [x] AC1. `$F` has frontmatter `status: proposed` and these exact headings. Check: `for h in 'Context' 'Decision' 'Obligation matrix' 'PLANNED, not built' 'Credential inventory and first-revoke order' 'Legal posture' 'Alternatives Considered' 'Consequences' 'References'; do grep -qxF "## $h" "$F" || echo "missing ## $h"; done` prints nothing, and `grep -qxF '### Volume lifecycle' "$F"` succeeds.
- [x] AC2. Each of D1-D16 has its own `###` or `####` heading naming it. Check: `for i in $(seq 1 16); do grep -qE "^### D$i( |$)" "$F" || echo "missing heading D$i"; done` prints nothing.
- [x] AC3. These tokens appear inside the `/v1/dispatch` outcome table (rows under the `/v1/dispatch` heading, extracted with `awk`, then `grep -cF` ≥ 1 each): `` `202` ``, `` `429` ``, `stale_execution_epoch`, `duplicate_in_flight`, `tenant_erased`, `nonce_store_fresh`, `stage_timeout_exceeds_runner_cap`, `state_store_unavailable`. These appear anywhere in `$F` (`grep -cF` ≥ 1 each): `found_running`, `not_found`, `found_completed`, `/v1/purge`, `runner-to-worker-response`, `runner_restart_aborted`, `{"code":`, `isTenantErased`.
- [x] AC4. `$F` names `origin_request.access` with `required`, `team_name` and `aud_tag`, cites `https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/configure-tunnels/origin-parameters/`, and lists the service-token JWT probe as a build-PR verification item.
- [x] AC5. Two checks.
  - Every backticked repository path in `$F` that starts `apps/`, `knowledge-base/`, `scripts/` or `plugins/` exists on `origin/main` (`git cat-file -e origin/main:<path>`), except the planned paths (`apps/factory-runner/`, `apps/factory-orchestrator/contract/canonical-hmac.ts`). Those appear only in sentences that contain "PLANNED".
  - No file is cited by basename: `grep -oE '`[A-Za-z0-9_./-]+\.(ts|tf|yml|toml|sh|json|md)`' "$F" | grep -vE '^`(apps|knowledge-base|scripts|plugins)/'` prints nothing.
- [x] AC6. ADR-344 checks.
  - `grep -c 'Worker-side contract v0 (proposed)' "$A"` ≥ 1.
  - `related_adrs` contains `ADR-352-factory-runner-execution-engine-and-runner-contract`.
  - `grep -F 'runner ADR' "$A" | grep -vc 'ADR-352'` → 0, which also covers the §2.4 managed-provider row.
  - `awk '/^#### 2\.3\.1 /{f=1;next} /^#### 2\.4 /{f=0} f' "$A" | grep -c 'ADR-352'` ≥ 8 (status line, 2 table rows, 3 open items, replay, tombstone), and §2.3.1 contains `ADR-352 § Obligation matrix`.
  - ADR-352's obligation matrix has a `Worker` row for each of D4, D5, D6, D7, D10, D11 (`grep -cE '^\| D(4|5|6|7|10|11) .*\| Worker \|' "$F"` ≥ 6).
- [x] AC6b. Every anchor in ADR-352's Context "On `main` today:" list resolves with `git grep -n '<anchor>' origin/main -- <path>`, at least one hit each. At review, the architecture seat and `soleur:engineering:review:user-impact-reviewer` confirm that no sentence outside that list describes the runner in the present tense as existing.
- [x] AC7. `grep -c 'ADR-352' "$R"` ≥ 1, and `grep -F 'runner ADR' "$R" | grep -vc 'ADR-352'` → 0. Precondition 1 still requires ADR-352 to be accepted.
- [x] AC8. In `model.c4`:
  - the `factoryRunner -> github` edge text contains "production-authorization gate" and no longer claims v1 clones tenant repositories;
  - the `factoryRunner -> doppler` edge names the runner's own Doppler project;
  - no other line of `model.c4` changes (`git diff origin/main -- knowledge-base/engineering/architecture/diagrams/model.c4 | grep -c '^[-+][^-+]'` ≤ 4).

  These pass:
  - `bash plugins/soleur/test/c4-model-freshness.test.sh` (the committed `model.likec4.json` is byte-identical to a fresh render);
  - `bun test plugins/soleur/test/c4-canonical.test.ts`;
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/c4-canonical-mirror.test.ts`;
  - `bash plugins/soleur/test/c4-count-parity.test.sh`.
- [x] AC9. The counsel brief's EC-4 section contains the runner limb (`erased_tenants`, `23 h 30 min`, `runner-acknowledged`), and its frontmatter `status:` is unchanged.
- [x] AC10. Two conditions on `git diff --name-only origin/main...HEAD`.
  - It lists only `knowledge-base/**`, plus `plugins/soleur/skills/**` files whose only change is a compound-routed learning bullet. Each such file is named in the PR body.
  - It lists nothing under `apps/`, `docs/legal/`, `scripts/encryption-posture-ledger.json` or `knowledge-base/legal/article-30-register.md`.
- [x] AC11. These exit 0:
  - `bash scripts/check-adr-ordinals.sh`
  - `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` (the CI form)
  - `bash scripts/markdown-lint.sh` on the changed `.md` files

## Test Scenarios

- `bash scripts/check-adr-ordinals.sh` passes with ADR-352 present. It only detects a same-ordinal duplicate in the working tree. A collision on `main` is caught by the `soleur:ship` ADR-Ordinal Collision Gate and the required `guards-ruleset` `adr-ordinals` member. Headings are AC1's job.
- `bash plugins/soleur/test/c4-model-freshness.test.sh` passes after `scripts/regenerate-c4-model.sh`, and the regenerated JSON is committed.
- The C4 canonical suites accept the two edited relationship descriptions.
- `lint-infra-no-human-steps.py --changed --base origin/main` finds no human-actor-plus-infrastructure-imperative pair.
- A manual read of ADR-352 finds no present-tense claim about the runner outside the Context "On `main` today:" list.

## Dependencies & Risks

- **Ordinal collision:** a sibling PR could claim ADR-352 first. Mitigation: the `soleur:ship` ADR-Ordinal Collision Gate plus the required `guards-ruleset` `adr-ordinals` member. On 2026-12-18 none of the 178 `origin/*` refs carries an ADR-352 file.
- **Service-token JWT unknown (TR1 caveat a):** if Access service-token calls carry no `Cf-Access-Jwt-Assertion`, origin `required: true` would block the Worker. The ADR makes this a build-PR probe and names app-level validation as the fallback, so the design does not depend on the unknown.
- **Present-tense drift:** the main review risk. `soleur:engineering:review:user-impact-reviewer` and the architecture seat check it.
- **Out of scope, acknowledged:** `plugins/soleur/skills/architecture/references/adr-template.md` lists stale status values (`active | superseded`) and the "Considered Options" heading, while the corpus uses `proposed`/`adopting` and "Alternatives Considered". This is a different subsystem and a one-off documentation drift. It is noted here and not fixed in this PR.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6. This one is filled.
- If ADR-352 is renumbered at ship, sweep the plan, spec, tasks, ADR-344, the runbook, `model.c4` and the brief for the old ordinal in the same edit. A count of zero leftover occurrences does not prove the sweep was complete, so read every hit.
- Do not edit the Gate 3 audit report. It is a dated record.
- The C4 edit touches only description strings and adds one edge. Do not add elements or tags.
