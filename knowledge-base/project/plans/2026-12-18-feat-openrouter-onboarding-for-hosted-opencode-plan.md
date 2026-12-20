---
title: "feat: OpenRouter onboarding for hosted OpenCode"
date: 2026-12-18
slug: feat-openrouter-hosted-opencode
branch: feat-openrouter-hosted-opencode
issue: 14404
closes: 14404
type: feat
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
requires_clo_signoff: true
---

# OpenRouter onboarding for hosted OpenCode

> **Consolidated review status — 2026-12-20:** local mechanical validation passes on the exact staged revision; fresh independent reviews and reserved decisions remain pending, and this plan is not implementation-ready. The complete evidence and reserved decisions are in `knowledge-base/project/specs/feat-openrouter-hosted-opencode/review-consolidation-2026-12-20.md`. Earlier numeric estimate totals are withdrawn. The original wireframes and the currently committed delta are historical, non-normative, and must not guide implementation. Reserved decisions OD-01–OD-13 remain open; no production, credential, customer-data, public-claim, design-approval, or enrollment action is authorized.

## Overview

Plan a phased OpenRouter provider onboarding for hosted OpenCode: complete shared customer-production prerequisites, add one fixed-model customer-BYOK route using the existing custody, lease, egress, settings, and audit interfaces, then design Soleur-paid Model 1 managed execution separately. Keep real credentials and customer data behind the existing deny gates throughout planning and synthetic qualification. The CTO-recommended PR B/C/D and D9/D10-RQ/D10-IMP boundaries are proposals pending operator/CPO ratification, not permission to start work.

### Current PR production-effect census (2026-12-20)

- The committed `9f7ec5b713` census contains **39 unique files** (15 Markdown, 2 `.pen`, 22 PNG), all under `knowledge-base/`, and is retained as historical evidence. The current merge-base-plus-staged population contains **40 unique files** (16 Markdown, 2 `.pen`, 22 PNG), also entirely under `knowledge-base/`; 10 files are staged edits and the new consolidated review record accounts for the increase. Merge base is `1921819ef80589a824c93931f58918fe2ce57fbf`. `origin/main` advanced independently to `5c27b395cd5dab30b586298fa2d16b107e3fe50c`, so a two-dot `origin/main` diff includes unrelated main-side deployable files and is not the PR population. The full 123-workflow analysis and actual run evidence are in `review-consolidation-2026-12-20.md` §4.
- For the current 40-file population, static matching gives direct post-merge main push **9 workflows / 360 rows**; current PR **8 enabled workflows / 320 rows** plus **2 `pull_request_target` workflows / 80 rows** (**9 definitions / 360** including `claude-code-review.yml` in REST state `disabled_manually`); merge queue **8 / 320**. Feature-branch `on.push` matches **0** across 34 main-scoped push definitions. Every file matches each listed workflow. These are static expectations for the uncommitted revision, not new run evidence; the earlier 39-file counts remain in the review record.
- **Effect:** the exact deploy pathspec returns zero files against both the current merge-base population and the staged set. No production Terraform/tofu apply, production migration, `web_host_replace`, or deployment job is reachable for this diff on PR, merge queue, or post-merge main-push/release graph; reusable release is expected to decline, `resolve-target` to return `no_release_run`/`should_deploy=false` (or `ci_not_green`), and migrate/deploy to skip. That is not effect-free: PR CLA evidence can attempt a production R2 write; post-merge can mutate `dev_scheduled`, read production secrets, and write production Better Stack telemetry. GitHub checks, comments, issues, board state, and Actions cancellations are separate outward writes. `merge-effect-class.sh` is only an allowlist classifier, not proof of no runtime effect.
- **Current-head actual runs:** 10 runs = **8 success, 2 expected failures**. PR quality guards, secret scan, vendor verification, tenant integration, both apply workflows, cancellation, and CLA evidence succeeded. Both `apply` jobs and `plan_pr` skipped; tenant `tenant-integration` skipped. CI failed only at `draft: full battery owed at ready` (intentional draft-light). CLA Assistant failed because committers must sign; branch commit `954fb55d04` has unsigned null-login `t <t@t>` identity, while current head maps to signed `deruelle`. Every branch commit must be sanctioned before merge.
- At the pushed `9f7ec5b713` head, PR and merge-queue `tenant=false` is confirmed by skipped jobs. Because the PR heavy job skipped, post-merge duplicate-proof coverage cannot be established; main-push detect takes `tenant=true` and makes the dev seed/migration/test job **eligible** to run. The current 40-file static census has the same expected PR/merge-queue skip and main-push eligibility, but no new run has occurred. That is a future **`dev_scheduled`** mutation path, not production and not evidence that a post-merge run happened. This diff supplies no migration file and implies no new PR-specific DDL.
- Every future `apps/web-platform/**`, infrastructure, design, or task artifact requires fresh detect-changes, path-filter, downstream release/workflow-run, and apply-target evaluation before claiming no production mutation. This planning PR authorizes no apply, deploy, credential, customer data, public financial claim, or production inference.

## Research Insights

### Premise Validation

- #14404, parent Epic #13980, and dependency #9773 are OPEN with no closing PR references. #14165 and #14216 are MERGED; #14403 is OPEN and draft and authorizes planning artifacts only—no implementation, credential qualification, customer data, or production action is authorized.
- Initial collision checks returned exit 10 only for the current PR #14403 with `foreign=none`. The refreshed check still found no duplicate OpenRouter PR, but reported three foreign `test-all.sh` processes in `feat-one-shot-14247-sentry-dataset-errors` (PIDs 4084210, 4084212, 4104984). Those processes are left untouched; affected suites and CI’s required `test` check will be used instead of a competing full battery.
- Code claims were first checked at `5a8e1d872440`, then revalidated at newer `origin/main` `1921819ef80589a824c93931f58918fe2ce57fbf`. The feature branch merged that ref as `efa5f9b24b`; finalization must re-check for newer changes.
- `origin/main` contains the route table, empty env-shape approved set, `collectOpencodeRouteBlockers`, parameterized `createOpencodeByokProviderForUser`, `PROVIDER_CONFIG`, and `/api/services` handlers. `/api/keys` allows only Anthropic/OpenAI. Bounded search found no OpenRouter implementation under `apps/web-platform`.
- ADR-349 is `adopting`: route config is the eligibility chokepoint, proxy-first credential injection is planned/not built, qualification is synthetic-only, and the binary is pinned at v2.5.1. Its divergence record was read; it has no separate Alternatives Considered heading.
- ADR-030 is `accepted`. Approach A and deferred B/C escape hatches were read, plus the 2026-12-14 addendum requiring per-tenant Model-1 keys, leasing, per-call caps, vendor gating, and revocation/rotation. BYOK needs no addendum. A vendor unable to provide equivalent per-tenant attribution keeps Model 1 disabled.

### Property List

1. An approved customer can connect an OpenRouter credential through existing hosted settings after all gates pass.
2. Provider/model/billing eligibility remains default-deny until the exact route and register cell are confirmed.
3. Credentials are encrypted and purpose/version scoped; only the sole broker decrypts them after per-attempt grant, tenancy, binding, and cap checks, and they remain absent from tenant tools, files, argv, and logs.
4. Egress is limited to reviewed hosts and accepted residency/data-class constraints, with direct upstream egress denied by enforced networking.
5. Usage, cost, errors, eligibility, and cap behavior are observable without a parallel telemetry stack; mandatory events have a local outbox and independent outage detection.
6. Model 1 attributes spend and revocation per tenant and enforces the founder’s cap semantics only after separate architecture, commercial, and legal approval.
7. Connection, rotation, revocation, error, onboarding, and spend-approval flows are complete and honest about current availability.

### Cut List and Mechanism Register

Row format is **Property/AC → existing primitive → residual gap → mechanism → WBS class / owner**. WBS package classification is authoritative; the Proposed Solution, alternatives, provenance, and estimates must use these same rows. Phase placement remains subject to reserved decision OD-01.

| Property/AC | Existing primitive | Residual gap | Mechanism | WBS class / owner |
|---|---|---|---|---|
| F02 provider write/legacy exclusion | `PROVIDER_CONFIG`, `/api/services`, deny census | OpenRouter shape and server gate missing | Adapt one existing write path | W01 reuse with adaptation / Web platform |
| F01 model config | Launcher and gauntlet | No constrained atomic writer | `opencode-model-config.ts` | W04 net-new / OpenCode engineering |
| F04 canonical binding | `agent_engine_runs`, old bind RPC | No versioned canonical envelope | Nullable expansion + `bind_agent_engine_run_v2`; old RPC preserved during expansion | W07 reuse with adaptation / OpenCode engineering |
| F05 validation/inference broker | Launcher/lease/direct BYOK | No sole validation/execute/settle/read-back boundary | Versioned broker contract + Unix-socket sidecar | W08 net-new / OpenCode engineering |
| F05/F11/Q10 cap ledger and budget writer | Legacy audit/cost projections | No atomic tenant reservation or versioned budget authority | Migration 208 + `opencode-cap-ledger.ts` + budget route | W09 net-new / Data engineering |
| F10 residency/data class | Stub loaders | No persistent authoritative policy store | Provisional migration 211 + residency module/RPC/route | **W11 net-new** / OpenCode engineering |
| F18 customer authorization | Legal-acceptance and delegation patterns | Route/keyPurpose/credentialId/credentialVersion/region/contentScope/grant-bound lease missing | Migration 207 + `customer-authorization.ts` | W42 net-new / Web platform; PR C recommended pending OD-01 |
| Q07 credential lifecycle | `api_keys`, owner DELETE, contained erase | No versioned rotation/provider state/rollback | Provisional migration 210 + `opencode-credential-lifecycle.ts` | W43 net-new, narrowed / Web platform |
| F07 mandatory telemetry | Existing pino/Vector/Sentry path | No host-local durable pre/post outbox | `opencode-telemetry-outbox.ts` | **W17 net-new** / Observability engineering |
| F07 independent outage detection | Dead-man patterns | Better Stack/Sentry self-proof and no independent recipient | Native-GitHub-Actions reader/verdict + Resend + GitHub acknowledgement | W41 net-new / Observability engineering |
| F08 usage/WS projections | Translator/dispatch/WS path | No versioned provenance or complete identity tuple | Adapt existing translator/client/schema with complete consumer census | W19/W20 reuse with adaptation / OpenCode + Frontend |
| Q05B field CWV | `cwv-field-rum-9178.sh` | Tracker wrapper and complete release/scrub/liveness proof | Profile generalization + `openrouter-cwv-field-rum-14417.sh` wrapper | W37 reuse with adaptation / Observability engineering |
| F09 strict boot | Strict reader and test | Call-site and independent no-SSH verdict missing | Adapt reader + independent verifier and future dedicated tracker | W21 reuse with adaptation / Infrastructure; W45 net-new / Observability |
| N01 model basket | Credential gauntlet | No fixed-model actual task/cost basket | `opencode-model-task-basket.test.ts` + versioned runbook | W28 net-new / QA engineering |
| F12 Model 1 | Existing custody patterns | Connect/recovery/commercial proof absent | D9 design → D10-RQ → D10-IMP, pending OD-03 | D9 net-new architecture; D10-RQ/D10-IMP UNESTIMATED / reserved approvers |
| All migrations 207–211 | Historical migration patterns | No single file/rollout owner | W44 owns every up/down/verify/test file and `evidence/rollout-matrix.md` | W44 net-new / Data engineering |

**Explicit cuts and non-baseline boundaries:**

- **Parallel `/api/keys` write path:** cut. Generic Connected Services `PROVIDER_CONFIG` + `/api/services` remains the only provider write path; `/api/keys` is unchanged.
- **Direct production `validateToken` or validation fallback:** cut. Every credential-bearing validation uses the versioned broker operation; PR B permits only deterministic network-free decoys.
- **Another generic legal-acceptance framework:** cut. Reuse server-derived digest, WORM, idempotency, actor derivation, and withdrawal patterns, not the existing tables unchanged. F18’s scoped grant remains necessary.
- **Remote `agent_engine_events` as the host-local outbox:** cut as insufficient. It remains only an idempotent remote projection; the required outbox is host-local durable storage.
- **Existing dead-man feeder as unchanged independent proof:** cut. Better Stack/Sentry cannot prove their own outage; only patterns and harness references are reused.
- **Parallel custody, routing, gauntlet, or analytics stacks:** cut except for the explicitly registered mechanisms above.
- **Editing archived exploration/spec history:** cut. Those files are read-only; current work goes in the current spec/ADR/dated addenda and the new append-only live vendor register.
- **Provider marketplace, full routing engine, automatic failover, or automatic upstream retry:** cut as explicit non-goals. `attempts>1` is a mismatch; a genuinely new operation requires read-back and a new reservation.
- **OpenCode binary bump:** conditional D8 only after failed compatibility evidence and a fresh estimate; Dockerfile/pin-test edits are not W04 baseline.
- **Original wireframes and the currently committed delta as implementation authority:** cut. Both are historical/non-normative/do-not-implement. Preserve their bytes, and revise only after OD-02–OD-05 and CLO wording are settled.

### Value-Proposition Measurement

The claimed saving is engineering reuse, not a measured runtime performance saving. Actual hours saved cannot be measured before implementation and remain a hypothesis, not the sole justification for a mechanism. Record estimated-versus-actual effort and variance by phase in the append-only `evidence/actuals.md` ledger: PR B contains W01–W06 only; W42 and W07–W26/W41/W43/W44 actuals belong to PR C; PR D uses cumulative completed-phase actuals plus W27–W40 deltas; D9/D10-RQ/D10-IMP are calibrated separately. Re-estimate every scope change and never convert file count to days. Log every additional mechanism and require a fresh reuse comparison and estimate. Existing interfaces are justified independently by the Property List and Mechanism Register.

### Stack Skills

- `soleur:typescript-node` — matched TypeScript signatures and loaded.
- `soleur:nextjs-react` — detector printed `stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=absent`; loaded. Package versions: Next `~16.4.6`, React `^19.1.0`, React DOM `^19.3.0`; affected router is App Router.
- AI-elements detector printed `AI_CHAT_SCREEN=no reason=no-ai-sdk`; this is credential/settings/onboarding UI, not an AI chat screen, so that skill is not loaded.
- Mastra detector printed `stack=none`; no Mastra skill or privacy preflight applies.
- Flutter, Rust, Elixir, Swift, Kotlin, and PHP signatures were absent. `apps/keyward/host/go.mod` detected Go with no local `stack: go`/`golang` agent. Agent-finder recommended zero installs for #14404 because that module is unrelated to this TypeScript feature; leave Go uncovered for a future Go-specific task.

### Repo Research Map

- **Provider write path:** reuse `lib/types.ts` `Provider`, `server/providers.ts` `PROVIDER_CONFIG`/`SERVICE_PROVIDERS`, and `server/byok.ts` for custody evidence. Current `app/api/services/route.ts` directly calls `validateToken` and upserts `(user_id,provider)`; that production path is disqualified. CTO’s recommended PR B contains only deterministic decoy shapes and generic safe-lifecycle tests. Production candidate creation, broker validation, operative authorization, and versioned storage move to PR C, with customer UI in PR D pending OD-01/OD-02. Keep `app/api/keys/route.ts` unchanged. W44 owns provisional migrations 207–211 and their files/tests; historical migrations stay immutable. Baseline counts are provider config 15→16, service providers 13→14, DB check 16→17. Firewall baseline is 123 hosts; production delta is 123→123+N only after exact hosts are measured.
- **Cross-consumer ruling:** CTO T1 requires hosted-OpenCode-only use with a dedicated legacy exclusion in `agent-runner.ts`/`agent-env.ts`/`agent-runner-sandbox-config.ts`. Do not use `EXCLUDED_FROM_SERVICES_UI`; split injection allowlist from deny census and update engine-specific availability copy and forged-token/env/argv/prompt/census tests.
- **BYOK lease and identity:** `createOpencodeByokProviderForUser(userId, providerId)` filters tenant/provider/valid rows, decrypts v1/v2, zeroizes plaintext, and issues five-minute mode-locked leases with logout latch. Retain it for custody/synthetic comparison only; production delivers no decrypted key to OpenCode. Existing physical `key_version` is renamed in new contracts as `encryptionEnvelopeVersion`, while rotation uses distinct `credentialId` and monotonic `credentialVersion`; `contentScopeId` is server-derived. Add missing/invalid/rotation/delete/logout/no-fallback and identity-swap tests. The existing primitive’s logout latch does not revoke already issued leases or in-flight work; that limitation is not carried into production. New grant withdrawal invalidates local leases and blocks subsequent processing boundaries while original-attempt broker settlement reconciles completion, error, cancellation, and logout.
- **Model config/provenance:** no hosted model-config writer exists; the gauntlet currently asserts no `opencode.json`. CTO T2 requires a constrained writer. `agent-engine-contract.ts`, `opencode-web-runtime.ts`, `opencode-conversation-dispatch.ts`, registry, and persistence lack route/model/config/evidence/binary/package binding fields. Migration 209 adds nullable binding and `bind_agent_engine_run_v2` while preserving the old RPC during expansion; old-shape reading is display/lifecycle-only. Historical SQL 138/141 remains unchanged. Canonical digests use versioned domain-separated RFC 8785 + SHA-256 profiles, not raw JSONB text or unspecified serialization.
- **Route/launcher/sandbox:** frozen route table, branded resolver, identity/billing locks, full model `-m`, minimal env, and pinned binary are reusable. Direct spawn does not apply bwrap to second-order tools. CTO T4’s complete measured matrix or full #9773 is required before real credentials. The broker socket and per-attempt capability require exact-image proof that tenant tools cannot access them.
- **Broker/caps/residency:** current cap is per dispatch, EU loader always true, cap loader false, and no atomic reservation/settlement exists. CTO requires the versioned sole broker, complete identity tuple, exposure-preserving cap ledger/migration 208, default-zero versioned budget policies and budget route, provisional migration 211 residency policy store and privileged residency route, versioned usage provenance, canonical binding/migration 209, and `unknown` cost blocking new paid requests for the affected tenant. W44 owns migration files and rollout evidence; semantic owners remain separate. Legacy env caps, solo-founder RPC, and per-conversation caps are different scopes.
- **Dispatch/observability:** no production conversation/routine caller exists outside tests; reviewed lifecycle channels refuse OpenCode. Route callbacks are optional, persistence drops usage/cost, default observability logs INFO and swallows sink errors, and Vector admits WARN+. CTO requires mandatory Better Stack WARN/ERROR + Sentry telemetry, `ops@jikigai.com`, pseudonymization, idempotent original-attempt settlement, a host-local durable outbox with distinct pre-reservation/pre-dispatch/post-dispatch ordering, W41 independent GitHub-Actions/Resend/GitHub-verdict outage detection, and W18 continuing quota monitoring. Direct stderr is diagnostic only, not a layer or consumer.
- **WS/settings/status:** no parallel mapper is created. Extend `translateOpencodeRunStream`, `dispatchBoundEngineRunInternal`, `AgentEnginePersistenceRepository.appendEvent`, and the existing WS handler/zod/client path with versioned per-metric provenance and correlation IDs. New projections are OpenCode-specific and additive; legacy branches are preserved with no dual cap writes. PR C adds `lib/types.ts` and censuses at least `server/agent-runner.ts`, `server/cc-dispatcher.ts`, `server/inngest/functions/agent-on-spawn-requested.ts`, `components/settings/api-usage-section.tsx`, `app/(dashboard)/dashboard/settings/billing/page.tsx`, and their direct suites, then repeats structural import/mock censuses rather than treating that list as closed. Numeric zero is valid only when explicitly reported; missing/malformed values become unavailable. Settings GET hardcodes synthetic data class and the client omits eligibility/context/reason fields; explicit `dataClass` is required everywhere.
- **Egress/web-2 delivery:** fresh-host baking already includes the static allowlist and running web-1 has delivery. Running web-2 uses coherent image bake plus existing gated `web_host_replace`, not `deploy_pipeline_fix_web2`. PR C strengthens bootstrap SHA/mode/owner assertions, strict probes, parity/mutation/affected-path guards, and runbook evidence. Report-only strict proof may record/alert but must never itself drain, block, or remove a host from rotation; only a pre-existing independent gate may drain, with separate attribution. Blocking promotion requires a separate later reviewed change after a real PASS. W45 independently verifies through a future dedicated tracker; the strict reader is `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh` and its suite is `apps/web-platform/infra/fresh-host-boot-trail.test.sh`. PR D alone adds measured provider hosts. Automated SSH satisfies only “no manual SSH”; it does not satisfy immutable re-provisioning.
- **Binary:** CTO T2 selects no bump now. Any later bump updates Dockerfile and route-config version/SHA/path together, renews adapter/evidence versions, and repeats affected qualification and old-binding migration/refusal under D8.

### Candidate File Map

- **PR B synthetic (CTO recommendation pending OD-01):** W01–W06 only—provider union/config shapes, deterministic decoy validation port, dedicated legacy exclusion, synthetic route/register/config-writer fixtures, non-secret model-config writer, generic owner DELETE/erase tests, focused synthetic suites, and current ADR/C4 sources. No migration 207, operative W42 writer, customer UI, real credential, customer data, production validation, production flag, or production allowlist change.
- **PR C shared (CTO recommendation pending OD-01):** W42/migration 207 and candidate/grant flow; binding/migration 209; sole broker/cap ledger/migration 208; provisional credential lifecycle/migration 210 and residency/migration 211; W44 migration/rollout ownership; second-order sandbox; reviewed lifecycle callers; host-local outbox and W41 independent detection; W18 quota monitoring; usage/cost persistence and complete consumer censuses; W45 strict-boot independent verification; ADR/NFR/C4 artifacts.
- **PR D provider delta:** customer UI only after OD-01/OD-02/design approval; CLO authorization first, then broker real-sandbox/exact-host/model-basket evidence, confirmed register/route/config/evidence bundle, measured allowlist host delta and counts, customer instruments/disclosures, reversible canary with independent D3 verdict, and post-deploy evidence.
- **D9 / D10-RQ / D10-IMP (pending OD-03):** D9 produces only `model1-architecture.md` and fresh estimates with no provisioning or commercial qualification. D10-RQ is a separately authorized minimal recovery-qualification slice using exact authorized test organization/credential and synthetic content. D10-IMP derives implementation paths and managed enablement only after D9 approval, D10-RQ PASS, BYOK evidence/incident review, written commercial terms, Gate A, a separate production envelope, and explicit operator/CPO/CTO/CLO/CFO approval. No ordinary-workspace or alternate-key-store fallback.

### Institutional Learnings

- **Estimate scope:** start with `capability | reused evidence | provider-specific residual | shared residual`. Separate provider onboarding, shared production enablement, internal compliance, and external waiting. A route row or merged framework is not a production provider; verify the actual consumer path and every deny gate. Label the 1–3-day subset with all assumptions: one write path, pinned-binary compatibility, env-shape gauntlet success, and no proxy or binary bump. CTO T3 later rejected that production assumption and required a broker/proxy, so the subset is historical only. Source: `knowledge-base/project/learnings/workflow-issues/2026-12-18-estimate-scope-double-count-hosted-opencode.md` §Solution/§Prevention.
- **Composite figures:** write each term’s interval and inclusion rule, check overlap, and re-derive from raw rows. After correcting a headline figure, grep for it and derived neighbours across plan, spec, tasks, session state, issue, and PR text. Source: `knowledge-base/project/learnings/2026-11-05-a-new-tool-was-built-for-a-case-the-existing-one-already-handled-and-the-measurement-method-changed-the-mechanism.md` §Problem item 3/§Solution/§Key Insight.
- **Enumerations are snapshots:** re-run source checks behind every existing/missing/remaining claim and include a spec-claim/current-reality/plan-response table. Re-probe dependency PRs and prescribed paths at current HEAD; newly merged dependency work narrows scope. Sources: `best-practices/2026-05-06-umbrella-issue-stale-enumeration-requires-live-reverification.md`, `best-practices/2026-04-15-plan-skill-reconcile-spec-vs-codebase.md`, and `best-practices/2026-05-20-plan-vs-shipped-reality-check-and-octokit-factory-audit.md`.
- **Counts and mechanism claims:** validate numerator and denominator over the same population, distinguish could-not-measure from measured zero, and test actual consumer reachability rather than inferring effectiveness from merged code or tests. Source: `knowledge-base/project/learnings/2026-07-27-instrument-misreports-own-coverage-and-subagent-counts-are-claims.md`.
- **Prior-art/primitive audit:** map capability → existing primitive → automation level → actual gap before estimating. Search functional vocabulary, full paths, ADRs, legal registers, archives, `lib/` helpers, and per-feature working state, not just vendor names or the index. Sources: `2026-07-05-external-framework-brainstorm-audit-existing-primitives-before-greenfield.md`, `2026-07-26-prior-art-sweep-by-function-and-scoped-agent-negatives.md`, and `2026-05-04-plan-precedent-search-must-include-lib-helpers.md`.
- **OpenCode resolver/seams:** count callers of the mechanism, not copies of its predicate; route factory, enumerator, settings, and transport through one resolver with independently defined expected sets. Close every fabrication path to the sink with privately minted, required, frozen branded inputs and runtime rejection of smuggled keys. Sources: `2026-12-14-guard-exists-twice-chokepoint-duplication.md`, `2026-12-15-seam-closure-enumerates-every-fabrication-path.md`, `2026-12-17-opencode-seam-census-ast-and-symmetric-provenance-tests.md`, and `2026-12-16-guard-census-syntactic-shape-envelope-and-fixture-discrimination.md`.
- **Production gate checklist:** track write path, real fixed model/binary compatibility, route row, written register cell, engine/registry enablement, live conversation and routine callers, customer-data qualification, real cap policy/loader, real residency source and accepted route eligibility, provider gauntlet and approved credential shape, reviewed egress record, production route-decision sink and alert recipient, legal/Gate A approvals, and deployment verification independently. Sources: current `opencode-route-config.ts`, `opencode-egress-evidence.ts`, `agent-engine-reviewed-definitions.ts`, `opencode-conversation-dispatch.ts`, and settings `agent-engine/route.ts`.
- **Provider registration:** check `PROVIDER_CONFIG`, `SERVICE_PROVIDERS`, token validators, bare credential names, DB provider checks, RPCs, and every consumer—not only `process.env` or `.env.example`. Update exact registry/service-count assertions and run `test/providers.test.ts` with the registry edit. Compare `/api/services` and `/api/keys` rotation, validation, deletion, and error semantics before selecting one path. Sources: `2026-06-08-plan-grep-provider-registry-not-just-process-env-for-credential-existence.md` and `workflow-patterns/2026-09-22-provider-registry-counts-must-track-provider-additions.md`.
- **Custody/lease boundaries:** reuse `api_keys`, application-layer encryption/HKDF, RLS, and `createOpencodeByokProviderForUser` rather than flat Vault or a new OpenRouter table. Provider identity should structurally select the row and lease accessor; sweep all mocked lease accessors. Eligibility UI must ask for an effective key, not merely a raw row; the runtime lease remains authoritative. Sources: `2026-03-20-supabase-pgsodium-deprecation-vault-limitations.md`, `2026-06-02-two-row-by-provider-credential-and-lease-accessor-rename-sweep.md`, and `2026-05-29-byok-delegation-aware-onboarding-gating.md`.
- **Credential gauntlets:** prove the key reaches only the intended provider and is absent from Bash and other tool subprocesses, `/proc/<pid>/environ` and cmdline, tenant-readable files, argv, logs, and error reports. Include Glob/Grep/LS/file tools, not just bwrap’d Bash. Verify against pinned OpenCode v2.5.1 and the deploy image’s kernel/bwrap posture, and rerun after any binary bump. Sources: `2026-03-29-proc-sandbox-deny-session.md`, `security-issues/bwrap-args-payload-outer-resume-proc-mask-20261009.md`, `security-issues/2026-10-08-file-tool-tier-outside-bwrap-isolation-boundary-is-the-cli-process.md`, and `security-issues/bwrap-masked-proc-drop-not-cover-shim-20261011.md` including their latest addenda/corrections.
- **Exact-host egress:** bind each credential-bearing request to the guard’s output, not an argument’s spelling; reject suffix concatenation and enumerate new files/open-world sinks. Enumerate from the network boundary inward, including validation, model fallback/Auto Router, upstream providers, and operational telemetry. Derive exact hosts from current vendor docs and measured pinned-binary traffic, including validation and fallback. For rotation/revocation/logout, enumerate the entire interval from grant read to resource registration, every await, teardown, and set/clear/abort path. Sources: `2026-09-29-a-source-census-that-checks-the-arguments-name-not-its-binding-and-a-closed-file-list-both-let-guarded-egress-through.md`, `2026-06-10-terraform-remote-exec-gating-and-container-scoped-egress-allowlist.md`, and `2026-11-18-a-revocation-fix-closed-the-window-i-named-not-the-windows-between-grant-read-and-register.md`.
- **Eligibility is a matrix:** assess OpenRouter separately for Soleur-paid Model 1, customer-direct BYOK/Model 2, and pooled subscriptions. Fetch the decisive parent-level clause for the exact embedding shape; where texts conflict, leave the cell UNVERIFIED with a written-confirmation target. Source: `2026-12-14-harness-eligibility-is-a-billing-model-matrix-not-a-vendor-list.md`. Use this newer matrix, not the superseded June Agent SDK credit rationale.
- **Four effort clocks:** keep software engineering days, internal legal/compliance person-days and specialist review, external counsel allowances/budget, and external elapsed waiting separate. Register pattern is sent date → day-7 chase → day-14 gate → outcome; silence leaves the cell UNVERIFIED and route excluded. Create distinct Model 1 and Model 2 OpenRouter cells rather than borrowing another vendor’s cell. Sources: core estimate learning and `vendor-confirmations/register.md` §Track/§Already-decided cells/§Pre-send checklist.
- **DPA and residency evidence:** audit the actual Art. 28(3) matrix, plan-tier applicability, contracting entity, subprocessor list, deletion/return, audit, breach notification, Chapter V mechanism, and processing annex. Treat URL slug, database/ingest cluster, token/account membership, contracting entity, upstream subprocessors, billing/security/operational records, and byte location as separate axes. Sources: `2026-03-11-third-party-dpa-gap-analysis-pattern.md`, `2026-02-21-github-dpa-free-plan-scope-limitation.md`, `2026-12-16-vendor-invoice-entity-check-and-append-only-dpa-status.md`, and `2026-05-15-sentry-dsn-cluster-substring-authoritative-residency.md`.
- **Legal drafts and lockstep:** draft legal artifacts remain drafts until ground-truth regeneration and professional review. Live-check every outbound vendor Terms/DPA URL before pinning `LEGAL_DOC_SHAS`; update canonical docs, Eleventy mirrors, Article 30 register, compliance posture, encryption/subprocessor ledgers, and parity tests in lockstep. Sources: `2026-05-22-dpa-template-pre-draft-and-cross-document-disclosure-drift.md` and `workflow-patterns/2026-12-15-subprocessors-parity-guard-and-shard-registration.md`.
- **Correction claims:** sweep claims and paraphrases repo-wide, not just files or literal tokens; preserve scope qualifiers and review new assertions before new code. Predicted external dates require re-confirmation, not silent permission. Sources: `2026-08-20-my-correction-pr-published-three-new-false-statements.md` and `2026-06-16-external-policy-gated-feature-reframe-spent-gate.md`.
- **Blind-surface observability:** emit the five-field block and, for each blind-surface failure mode, an in-surface structured event whose fields discriminate all competing hypotheses. Trace producer → extractor allowlist → surface registration → log level → journald/Vector filter → sink → reader chain. “The ingest path exists” does not prove reachability or consent. Sources: `best-practices/2026-07-01-blind-surface-needs-structured-probe-before-nth-fix.md`, `workflow-patterns/2026-08-06-an-observability-plan-can-name-a-sink-the-code-cannot-reach.md`, `2026-10-11-a-green-sandbox-probe-and-a-silent-log-were-both-measuring-something-else.md`, `2026-07-01-sandbox-observability-gate-signal-timing-and-affected-users-alert.md`, `2026-09-23-the-alert-i-was-told-paged-routed-to-nobody.md`, and `2026-10-19-the-sinks-have-admission-rules-journald-priority-annotation-alphabet-and-job-ceiling.md`.
- **Pencil/design:** check connector availability before hard-block; avoid built-in aliases such as `R` and use descriptive names such as `Row`; verify rollback and document SHA after every rollback. If `xdg-open` fails, verify artifacts independently and supply exact paths/key screens for explicit approval. Require successful final save with no unresolved refusal marker, and verify source SHA/byte count/frame count, bounds, PNG dimensions, and tracked state. Treat the artifact as `design-target-flag-off`; approval is not production, model, residency, or legal approval. Sources: core estimate learning §Session Errors 9–12 and `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md` §Assumptions and gates/§Verification/§Authoring recovery.
- **Archival:** keep brainstorm/spec/plan paths stable through planning and ship’s live reads. Run `archive-kb.sh` in ship Phase 6.45 after the last `decision-challenges.md`/Operator Holds reads, then commit and push. Discovery is slug match union branch diff union untracked paths; before moving, grep external readers and run affected suites afterward. Sources: core estimate learning §Prevention, `plugins/soleur/skills/archive-kb/SKILL.md`, `2026-08-20-the-channel-was-silent-on-the-path-it-was-built-for.md` §7, and `2026-11-18-a-supersession-note-on-top-does-not-reach-the-line-a-reader-acts-on.md`.

### External Documentation and Best Practices

- **OpenCode v2.5.1:** tag evidence confirms provider `openrouter`, `OPENROUTER_API_KEY`, native `@opencode/ai/providers/openrouter`, `openrouter/<full-model-id>` selectors, and `settings.baseURL`. Its schema has no newer generic `discovery` field. Saved accounts take precedence over environment credentials and are stored in SQLite. Discovery filters the existing models.dev catalog every 10 minutes and falls back to an unfiltered catalog on failure; explicit models survive. Default-model fallback must be disabled or proved unreachable for the fixed-model scope. Sources: release `d98c6c183c72d0f9aa66108721b2a27c04936df2` and tag-pinned provider/schema/plugin files.
- **Candidate model:** `mistralai/mistral-5-flash` is operator-approved as the PR B candidate, subject to compatibility, legal, and cost verification. Current global and EU catalogs list it with tools, structured outputs, reasoning, and price records, but it is absent from the v2.5.1 bundled snapshot. The dated canonical slug returned 404 from global and EU single-model lookups; record actual response `model` and upstream endpoint before pinning. EU+ZDR eligibility is unverified without plan credentials. Sources: [global model](https://openrouter.ai/api/v1/model/mistralai/mistral-5-flash), [global endpoints](https://openrouter.ai/api/v1/models/mistralai/mistral-5-flash/endpoints), [EU model](https://eu.openrouter.ai/api/v1/model/mistralai/mistral-5-flash), and [EU endpoints](https://eu.openrouter.ai/api/v1/models/mistralai/mistral-5-flash/endpoints).
- **OpenRouter routing/retention:** BYOK/shared fallback defaults require separate analysis; a customer OpenRouter key does not pin the upstream provider or prevent shared-capacity spending. ZDR has Safety Retention, tool/plugin, media, CSAM, and opt-in logging exceptions. Key deletion/disabling may propagate for 300 seconds. Sources: [BYOK](https://openrouter.ai/docs/guides/overview/auth/byok.md), [provider selection](https://openrouter.ai/docs/guides/routing/provider-selection.md), [ZDR](https://openrouter.ai/docs/guides/features/zdr.md), and [API-key deletion](https://openrouter.ai/docs/api/api-reference/api-keys/delete-an-api-key.md).
- **EU routing:** requires Business or Enterprise and `https://eu.openrouter.ai/api/v1`; prompts/completions are processed in Europe, but account, billing, authentication, security, and operational records may remain in the US. BYOK deployment region is primarily the customer’s responsibility and declarations are unverified/cached. Sources: [in-region routing](https://openrouter.ai/docs/guides/features/in-region-routing.md) and [BYOK](https://openrouter.ai/docs/guides/overview/auth/byok.md).
- **Model 1 inputs:** workspaces isolate keys/settings/budgets, management keys are administrative rather than inference credentials, and workspace budgets allow already-dispatched requests to finish with slight overage. OpenRouter Connect offers separate customer organizations and parent/platform billing but is Beta and manually entitlement-gated. Ordinary Terms restrict resale/competing services; written commercial permission is required. Sources: [workspaces](https://openrouter.ai/docs/guides/features/workspaces.md), [workspace budgets](https://openrouter.ai/docs/guides/features/workspaces/workspace-budgets.md), [OpenRouter Connect](https://openrouter.ai/docs/guides/overview/auth/openrouter-connect.md), and [terms](https://openrouter.ai/terms).
- **DPA/custody:** CLO ruled on 2026-12-19 that customer-direct billing does not remove Jikigai from hosted BYOK processing. The standalone DPA is future-effective **2027-01-10**, not current on 2026-12-18 or 2026-12-19. Obtain written role/lifecycle permission, explicit customer authorization, and the currently executed account-specific DPA/EU/transfer stack before any real or test credential or customer data. Re-review transition no later than 2027-01-03 and again on 2027-01-10 through enrolled follow-through automation. Sources: [DPA](https://openrouter.ai/data-processing-agreement), [privacy](https://openrouter.ai/privacy), [OAuth](https://openrouter.ai/docs/guides/overview/auth/oauth.md), and `knowledge-base/project/specs/feat-openrouter-hosted-opencode/decision-challenges.md` §CLO Rulings.
- **Next.js v16.4.6:** tag docs require auth inside every Route Handler/Server Function. Previous-model Route Handlers are uncached by default; do not add static caching to authenticated settings/key responses. `experimental.staleTimes.dynamic: 30` makes tenant-switch/logout/revocation cache tests mandatory. Run `next typegen` plus `tsc --noEmit` on the installed patch version. Source: Next.js tag `54b876b6b161b0ecda19562eb264bec637e60d6d` Route Handler/auth/caching/typegen docs.
- **Broker before credential release:** synchronously verify actor/tenant lease, key state, exact provider/model/endpoint/CLI digest, register/policy versions, cap reservation, and egress host before broker-only decryption or any upstream request. Missing, stale, malformed, or unavailable evidence returns a structured denial with no alternate path through environment credentials, saved accounts, plugins, direct SDK use, or credential injection into OpenCode.
- **Effective census:** enumerate direct API calls, environment variables, saved accounts, project/user/system config, Console connections, plugins, discovery, root defaults, CLI `--model`, agents, and commands. Compare `opencode debug config`, auth/model enumeration, and actual requests with the register; CI fails on unclassified routes or credential sources.
- **Connection-aware exact hosts:** allow only the registered host/port, validate A/AAAA at connect time while preserving hostname/SNI/certificate verification, reject redirects/private destinations/parser disagreements/unapproved regional hosts, and apply identical checks to retries. DNS failure denies rather than widens.
- **No automatic alternate route:** use a concrete model ID, exact `provider.only` endpoint, `allow_fallbacks: false`, and `only`/`ignore` where private endpoints must also be excluded. `order + allow_fallbacks:false` alone is insufficient. The broker rejects an unavailable requested model rather than invoking OpenCode’s newest-model default, Auto Router, latest alias, or unreviewed fallback.
- **Non-destructive credential lifecycle:** write and validate a new key version before atomically promoting it, keep the previous version for bounded rollback, disable the old provider key and observe propagation before permanent deletion. Failed rotation preserves the active key; failed deletion preserves ciphertext/metadata and never reports success. Local deletion is not provider revocation; track local/provider states, confirmation time, propagation deadline, backups, and offboarding completion.
- **Versioned eligibility bundle:** bind exact request model/canonical slug, approved upstream endpoint/region/ZDR, required capabilities, OpenCode version and binary SHA-256, provider-package lock digest, config/policy/API schema versions, fixtures/results/approvals, and next review/retirement date. Never auto-promote catalog entries or Console New models. Qualify actual chat/streaming/tools/structured output/reasoning/error/usage behavior, not metadata alone. Every binary/package/schema/model change triggers full requalification and canary rollback evidence.
- **Cap semantics:** say “stop new requests,” not “maximum final spend.” Use an authoritative versioned per-tenant budget policy—workspace grain by default and organization grain only by explicit policy—plus any separately approved per-key guardrail and atomic estimated-cost reservation across app instances. Show settled spend, in-flight count/estimated exposure, unknown cost, possible excluded fees, reset time, and audited cap-increase path. Test concurrency, in-flight completion/reconciliation, overage alerts, multiple instances/tenants, and distinct OpenCode 429, OpenRouter credit 402, budget 403, and rate-limit 429 behavior. Default-zero/`UNCONFIGURED` blocks all new paid requests; Model 1 founder caps remain a separate D9/D10-RQ/D10-IMP decision.
- **Unique WBS ledger:** assign each capability/acceptance criterion one owner and classify existing unchanged / reuse with adaptation / net-new / external dependency. Reuse rows still include adaptation, threat modeling, integration, negative testing, telemetry, and operational evidence. Shared regression suites are counted once; PR C estimates only its delta. Effort sums unique work packages; elapsed schedule follows the critical path and external waits are not summed into person-hours.
- **Evidence before real credentials, then separately before customer data:** signed bundle bound to binary/package/model/register/policy/schema versions, two-tenant negative matrix, invalid/wrong-tenant credentials, failed rotation/deletion, exact-host and DNS/redirect denials, stale discovery/missing register/vendor outage, full model qualification, cap concurrency, local/provider offboarding, redaction markers, rollback, and known-bad canary injection. Any confirmed cross-tenant access, credential disclosure, or unapproved egress stops rollout.
- **Root-cause telemetry:** correlate Soleur route decision, launcher, egress, OpenCode `x-opencode-log-id`, and OpenRouter generation/trace IDs with safe key references only. Distinguish no broker allow, egress denial, 401, credit 402/`limit_source`, budget 403, rate-limit 429, 404/no providers, parameter 400, response model/endpoint mismatch or attempts >1, mid-stream error, and egress-without-generation-record. Missing telemetry yields `UNKNOWN` and blocks the gate; do not sum duplicated/dropped OTLP metrics as a billing ledger.
- **Standards/guidance sources:** NIST SP 800-207, SP 800-218, SP 800-57; OWASP Multi-Tenant Security, Authorization Regression Testing, SSRF Prevention, Secrets Management, and Logging cheatsheets; SLSA artifact verification; Google SRE canary guidance; GAO-20-195G and GAO-16-89G plus NASA WBS Handbook; OpenTelemetry GenAI semantic conventions; official OpenCode/OpenRouter policy, model, budget, rotation, workspace, and logging documentation.

### Community Discovery Results

- Go agent-finder: zero installs. General Go artifacts were irrelevant to #14404; leave the Go stack uncovered for a future Go-specific task.
- Functional-overlap discovery: no trusted end-to-end hosted OpenCode/OpenRouter onboarding artifact found and nothing installed. Optional reference-only candidates were not approved and are skipped.
- Useful reference-only patterns: exact model/endpoint discovery, generation metadata field mapping, credential/host/binary scoping, sentinel substitution, and effective-egress policy tests. These inform qualification design but are not production dependencies or legal evidence.
- Conflicts to avoid: browser `localStorage` key custody, automatic model selection/fallback/downgrading, simplified budget middleware, metadata-fetch failures converted to zero cost, and parallel custody/analytics vendors.
- Prior-art caution: Docker issue #261 reports additive `allowedDomains` surviving a user-selected deny-all policy in another runtime. Soleur must derive and test the **effective** host/binary/credential egress census rather than trusting a declared default-deny flag or kit manifest.
- Plan adjustments: use a concrete model ID rather than a moving latest alias; compare env-shape with proxy/sentinel patterns (CTO T3 subsequently required the production broker); evaluate OAuth only as an authorization reference while retaining Soleur custody; map generation metadata into existing route-decision events without collecting generation content; evaluate management APIs/Connect/limits as D9/D10-RQ/D10-IMP inputs while retaining a fresh architecture and estimate.

### C4 and NFR Assessment

- All three C4 files were read in full. `spec.c4` already has the required `system` and `#external` kinds; no new element kind is needed.
- `model.c4` already contains `platform.engine.opencodeEngine` with adapter, launcher, route config, and tenant roots, plus `views.c4` → `opencodeEngineComponents`. It has no OpenRouter external system or inference edge. `views.c4` context/containers currently include Anthropic but not OpenRouter.
- Required architecture deliverables: add an `#external` OpenRouter system and an OpenCode-engine-to-OpenRouter HTTPS inference relationship; include it in context, containers, and `opencodeEngineComponents` so the edge renders; assess ADR-349 and the ADR-030 addendum for amendment; regenerate `model.likec4.json`; run C4 syntax/render/count-parity tests. Baseline `plugins/soleur/test/c4-count-parity.test.sh` passed 13/13 before edits.
- External actors/systems checked: founder/customer (existing), Connected Services dashboard/API (existing), Supabase `api_keys` (existing), OpenCode engine/components (existing), OpenRouter and its upstream model providers (missing), and the customer-direct versus Soleur-managed credential relationships (must be distinguished in descriptions).
- NFR impacts: NFR-001/002/003/004/006 observability and tracing need production sink/in-surface evidence; NFR-007 has no automatic failover by design and must fail closed rather than substitute models; NFR-008 needs latency measurement; NFR-011/013 need provider and real-sandbox tests; NFR-014/016/034/036 need route config, pinned binary, and gated delivery; NFR-017 needs in-flight/cap/lifecycle-close semantics; NFR-026 needs measured TLS/KEX posture with classical fallback; NFR-027 reuses AES-256-GCM/HKDF custody without churn; NFR-040 needs OpenRouter and OpenCode retention/deletion policy; NFR-041 needs exact-host and tenant access control; NFR-029/030 need accurate usage/cost translation.
- Principle alignment: AP-001/007/008/011/012 align through IaC/automation, Doppler where applicable, ADR/C4 updates, and the New Vendor Checklist. AP-020 requires strict external-input validation. AP-021 requires measured—not assumed—vendor and estimate claims. AP-023 requires derived, non-vacuous guard populations. AP-024 requires qualification/verification to remain separate from the enablement act. AP-027 requires a post-deploy anchor for any soak or live verification.

### Research Reconciliation — Spec vs. Codebase

| Spec claim | Current reality | Plan response |
|---|---|---|
| OpenCode native OpenRouter support implies hosted Soleur support | No OpenRouter provider write path, production route, register cell, or qualification evidence exists | Build provider onboarding and evidence; do not treat native support as hosted enablement |
| Merged BYOK framework is production-ready | Engine is flag-off, synthetic-only, customer data is refused, env-shape approved set and reviewed egress records are empty, and no live dispatch/sink exists | Complete shared production residuals before provider enablement |
| Approved candidate means compatible | `mistralai/mistral-5-flash` is absent from the v2.5.1 bundled snapshot and its dated slug returned 404 | Prove refresh/explicit config and actual inference, or budget binary bump and full requalification |
| Generic provider config covers every consumer | Legacy service tokens, agent env, system prompt, sandbox census, and firewall also consume it | Make an explicit legacy-injection decision and update all derived tests/counts |
| Evidence mechanisms mean evidence exists | Reviewed egress records are empty and no production route-decision sink exists | Create provider evidence and wire the production sink before enablement |
| Cap and residency loaders are real | EU loader always returns true, cap loader false, and Model-1 key loader defaults null | Implement authoritative versioned cap/residency/data-class writers and loaders with audit and concurrency controls |
| Customer-direct BYOK avoids Jikigai processing | CLO ruled on 2026-12-19 that Jikigai validates, stores, decrypts, leases, and uses the key and transmits workspace content | Use hosted-BYOK role wording; obtain written role/lifecycle permission, explicit customer authorization, and current instruments before any real or test credential |
| Committed wireframes mean UI is approved or implemented | The original and revised delta are design targets; operator/CPO delta review and implemented UI/browser verification remain pending | Review the committed delta, then implement only after approval and run independent accessibility/flow/browser QA |
| ADR target means proxy is built | ADR-349 says proxy-first is planned/not built | CTO T26/T37 selects one net-new sole inference broker; env shape remains synthetic-only and direct upstream egress is denied |
| Initial main ref is current | `origin/main` advanced to `1921819ef80589a824c93931f58918fe2ce57fbf` | Merged as `efa5f9b24b`; revalidate at finalization and work Phase 0 |
| Plan slug matches branch/spec discovery | Initial slug differed from branch `feat-openrouter-hosted-opencode` | Normalized frontmatter slug to the branch; keep the issue-derived filename and verify Phase 6.45 discovery |

### Accepted Residuals Requiring Owners

From PR #14310 and its session state; these are not completed by the hardening merge and have no deferred tracker to search for:

1. Lifecycle cancellation/erasure refusal remains an enablement blocker alongside #9773 Stage 1.
2. `dataClass` defaults to synthetic; persist an explicit value before customer routes. Settings currently hardcodes synthetic.
3. `eraseOpencodeTenantRoots` lacks caller-workspace authorization. Close this before rotation/revocation/logout/deletion flows.
4. ForTest evidence helper is not wired into wrapper runtime; do not cite it as production evidence.
5. Direct-adapter real-tree census covers six production subdirectories but omits root-level Next.js config TS files. Close it or state the exact envelope.
6. Routine-wrapper missing-reviewed-evidence test row is absent while the conversation arm has it. Add symmetric OpenRouter refusal/evidence tests on both arms.
7. `minted OpencodeRouteVerdict.route` is not frozen at mint. The first confirmed OpenRouter route makes freezing and mutation-proofing an enablement-hardening requirement.

### Guidance to Reconcile Rather Than Copy

- Route-decision comments claim every denial emits an event and Sentry warning, but the callback is optional and several branches emit no warning. Inventory and test actual behavior.
- Consolidated docs call egress evidence and route-decision events shared interfaces; that is true as mechanisms only. Reviewed records are empty and no production sink was found.
- ADR-349 is a target, not implementation evidence. Closed #14182 is a review-residual issue, not proof the credential proxy was built.
- Current deny defaults block cap, customer data, and settings customer context. Adding a route row and flipping a register cell cannot enable it.
- Use the 2026-12-14 billing-model matrix, not superseded June vendor-credit guidance. Use the latest sandbox addenda/corrections, not earlier unqualified bullets.
- Newer Pencil guidance uses `PEN_CLI_KEY`; older files use `PENCIL_CLI_KEY`. Verify the approved artifact by SHA/content and regenerate only after a reviewed scope change. Folder opening is not proof of review; direct paths plus explicit approval are the fallback.
- The OpenRouter learning’s definition/constitution promotions were skipped; it is not a new hard rule. Existing GDPR, observability, UI-wireframe, archival, type-widening, write-boundary, and synthesized-fixture rules remain mandatory independently.
- Dark framework merges are not customer-production legal clearance. Current legal audits keep State-B/C items open.

### Live Dependency and State Register

- #14404 / PR #14403: issue OPEN; PR OPEN and draft; planning artifacts only.
- #13980: OPEN; Legal Gate A applies before any design partner touches production, paid or not. The phased planning exception is not a Gate A waiver.
- #13979: MERGED 2026-12-13. #14274: MERGED 2026-12-17. #14006: CLOSED. The parent body still calls #14274 a draft; re-probe dependencies rather than infer completion.
- #9773: OPEN; full per-tenant executor remains weeks-scale. A smaller measured equivalent requires an explicit CTO record.
- #14165: MERGED 2026-12-15; reusable framework remains flag-off/synthetic-only.
- #14188 / PR #14216: issue CLOSED; PR MERGED 2026-12-15; production dispatch modules and seam closures are reusable, but live end-user routing remains residual.
- #14225 / PR #14310: issue CLOSED; PR MERGED 2026-12-17; structural seams hardened, accepted residuals remain above.
- #14187 / PR #14276: issue CLOSED; PR MERGED 2026-12-17; preserve guard-census fixture/envelope discipline.
- #14220 and #14228: both CLOSED; deny-read production wiring and sandbox/brand hardening are merged.
- #11637: OPEN; PR #13948 MERGED 2026-12-16 dark; #13946 and #9853 OPEN. Credential-broker framework is dark, not State-B/C enabled; non-Jikigai workspaces still require full DPIA, outside-counsel Q-1, and Gates C-1–C-9.
- #10866: OPEN; concerns the ADR-291 operator-side OpenCode harness C4 element. Do not conflate it with hosted `opencodeEngine` or accidentally close it.
- #13021: OPEN; legal pages have a separate supported-tool wording problem. Do not flip public tool lists or legal marketing claims as a side effect; required in-product OpenRouter/model/custody notices remain visible under T9/T40.

### Resulting Task Order

1. Live reconciliation and reuse matrix: current SHA, issue/PR states, spec-versus-code table, capability/evidence/residual matrix, normalized plan slug, and explicit operator/CTO/CLO/CPO decisions.
2. Shared OpenCode production residuals: authoritative cap/residency/data-class writers and loaders, customer-data qualification, #9773 boundary or CTO-recorded equivalent, live conversation/routine callers, production route-decision sink with local outbox and independent dead-man detection, and every accepted residual above. Estimate and own these independently of OpenRouter.
3. Flag-off synthetic OpenRouter prototype: one selected write path, provider registration, fixed-model route shape, synthesized fixtures, and no real keys/customer data.
4. Provider-specific qualification: pinned-binary compatibility, synthetic decoy/lease/launcher/deny-census/egress/route tests, then CLO-authorized real-sandbox broker credential and exact-host evidence before approving the production broker shape or writing reviewed egress records. Env shape remains synthetic-only under CTO T26/T37.
5. Parallel legal/vendor track: customer-direct BYOK custody and authorization, upstream routing/fallback, retention/ZDR/deletion/incident/residency evidence, internal compliance person-days, and separate external waiting. Keep Model 1 reseller/DPA/subprocessor/upstream/cap/Gate A review separate.
6. Production BYOK enablement only after every independent gate passes: confirmed register cell, customer qualification, cap/residency policy, credential shape, reviewed egress evidence, live dispatch and observability, legal approvals, deployment and post-deploy verification.
7. Separate D9 architecture and fresh D10-RQ/D10-IMP estimates: CTO T7’s conditional Connect customer organizations, protected one-time-key recovery and purpose-separated custody, independent revocation/rotation, founder-cap and in-flight semantics, credential delivery, managed onboarding, usage attribution, and full Model 1 legal review.
8. UI delta review and verification: implement against the approved wireframes, re-review changed claims, run browser QA and required Core Web Vitals observability.
9. Measure actuals and archive correctly: compare actual effort with each bucket, sweep corrected figures everywhere, then run reference checks and `archive-kb.sh` in ship Phase 6.45 before merge.

### Open Questions (research not found)

- Actual pinned-binary resolution and inference for `mistralai/mistral-5-flash`, including response `model`, tool/reasoning/streaming/usage behavior, and EU+ZDR eligibility with plan credentials.
- Currently executed OpenRouter DPA/EU addendum, exact hosted-custody permission, customer authorization, and Model 1 reseller/commercial approval.
- Real cap and residency sources, BYOK cap policy, and the acceptable second-order sandbox boundary or CTO-recorded equivalent.
- Which reviewed live conversation/routine callers and independent telemetry path will satisfy the ruled production contracts and produce genuine evidence.
- Actual engineering hours saved by reuse; measure during PR B rather than claiming them now.
- Current upstream provider/endpoint eligibility for the selected model and region, which can change over time.

### Coverage

- Repo research 1–6: answered — Repo Research Map, Candidate File Map, UI gap analysis, and ADR/C4 impacts.
- Learnings research 1–6: answered — Institutional Learnings, Live Dependency and State Register, Accepted Residuals, Guidance to Reconcile, and Resulting Task Order.
- Framework-docs research 1–4 and 6: answered — External Documentation and Best Practices. Question 5: **not found** — the current pre-2027 standalone DPA full text and express hosted-custody permission were not found in the official sources/searches recorded there; carried into Open Questions.
- Best-practices research 1–6: answered — External Documentation and Best Practices, especially broker/census/lifecycle/eligibility/cap/WBS/evidence/telemetry controls.
- Functional-discovery 1–3: answered — Community Discovery Results; no installs and reference-only patterns recorded.
- Agent-finder 1–3: answered — Stack Skills and Community Discovery Results; zero installs for the unrelated Go gap.
- Orchestrator stack/C4 checks 1–4: answered — Stack Skills and C4 and NFR Assessment.

## Problem Statement

OpenCode natively supports OpenRouter, and the hosted adapter was designed to be provider-neutral. The hosted Soleur implementation nevertheless has no OpenRouter provider write path, production route, register cell, or qualification evidence. The merged OpenCode framework is also flag-off and synthetic-only, so provider onboarding requires both a small provider-specific increment and completion of shared customer-production prerequisites.

Epic #13980’s intended Segment B commercial model is Soleur-paid managed execution, with customer BYOK as an exception. The operator selected a phased scope on 2026-12-18: shared OpenCode production enablement and customer BYOK first, then Soleur-paid Model 1. `mistralai/mistral-5-flash` is only the PR B candidate, subject to compatibility, legal, and cost verification; it is absent from OpenCode v2.5.1’s bundled model snapshot and is not an approved hosted route.

## Proposed Solution

Use four independently reviewable work packages; none is authorized merely because this plan exists:

1. **PR B — bounded flag-off synthetic qualification (CTO recommendation pending OD-01):** W01–W06 only: provider/config shapes, deterministic network-free decoy validation, legacy exclusion and deny census, synthetic route/register fixtures, non-secret model-config writer, generic owner DELETE/erase tests, and synthetic suites. No migration 207, operative W42 writer, customer UI, real credential, customer data, production validation, or production flag.
2. **PR C — shared production contracts (HOLD):** W42/migration 207 and candidate/grant flow; binding 209; broker/cap 208; provisional lifecycle 210 and residency 211; W44 migration/rollout ownership; sandbox and live dispatch; host-local outbox, W41 independent outage detection, W18 quota monitoring, W45 strict-boot verification; usage persistence and complete consumer censuses.
3. **PR D — OpenRouter production delta (unapproved):** customer UI only after OD-01/OD-02/design approval; CLO-first provider qualification, confirmed route/register/evidence bundle, measured hosts, customer instruments/disclosures, and a real authorized canary with independent D3 verdict only after every independent gate passes.
4. **D9 → D10-RQ → D10-IMP (CTO recommendation pending OD-03):** D9 authors only `model1-architecture.md` and fresh estimates. D10-RQ is a separately authorized minimal recovery-qualification slice using exact authorized test organization/credential and synthetic content. D10-IMP derives implementation and managed enablement only after D9 approval, D10-RQ PASS, BYOK evidence/incident review, written commercial terms, Gate A, a separate production envelope, and explicit operator/CPO/CTO/CLO/CFO approval.

The implementation reuses encrypted `api_keys` custody, tenant-scoped lease evidence, the OpenCode launcher, derived deny census, exact-host egress evidence, settings enumeration, translator/dispatch persistence, and route-decision events. The complete Mechanism Register above—not an incomplete “only five” list—controls every net-new or adapted mechanism; parallel custody, gauntlet, routing, or analytics subsystems remain rejected.

**Acceptance boundary for every phase:** **Code merge-ready** means the reviewed code, tests, documentation, and required CI evidence satisfy that PR’s limited scope and may be merged with all production flags and credential paths off. **Production-enabled**, deployment, migration apply, real/test credential use, customer data, canary, replacement, rollback, and managed processing each require a separate named authorization and production envelope. Merging code is not approval for any of those actions.

## Technical Approach

### Architecture

- **Eligibility and write path:** `opencode-route-config.ts` remains the default-deny chokepoint. `POST /api/services/candidates` accepts no raw key and no client-authoritative tenant/version fields; the server derives actor/owner/workspace/organization/route/keyPurpose/contentScope and atomically mints opaque `credentialId`, the next monotonic `credentialVersion`, and a short-lived `credential_validation` grant. The existing connect/rotation operation then receives the raw key plus candidate reference, re-reads the grant, and calls `validateOpencodeCredential` through the broker. Successful validation permits non-active encrypted storage only; locked promotion issues a distinct version-bound inference grant. Owner-authorized DELETE/revoke/cancel/reconcile/erase uses independent `safe_lifecycle` authority with flags off and no inference grant or decryption. A route row, hidden card, checkbox, or flag flip never authorizes production.
- **Legacy consumers:** CTO T1 restricts OpenRouter to hosted OpenCode through a dedicated legacy-consumer exclusion. Legacy sessions never receive the key, and the legacy tool deny census explicitly retains `OPENROUTER_API_KEY`; `EXCLUDED_FROM_SERVICES_UI` is not used.
- **Customer authorization boundaries:** migration 207 adds current grants, append-only events, and persistent WORM receipts with deny-all RLS, narrow user-JWT RPCs, `auth.uid()` derivation, `SET search_path = public, pg_temp`, public-qualified relations, full-tuple comparisons, atomic current-grant/event/receipt commits, and unique previous-hash links. Before every boundary, re-read the current grant and complete actor/credential/content tuple: initial content read (`content_read`), repository/content dispatch (`content_dispatch`), prompt/context construction (`prompt_construction`), every tool execution (`tool_execution`), run/binding/usage/content persistence (`persistence`), every telemetry emission (`telemetry`), and every upstream/tool/WS/log transmission (`content_transmission`). Fresh workspace membership and role are revalidated; a stale JWT alone never authorizes new processing. Withdrawal blocks the next boundary and every new transmission while dispatched exposure reconciles. Safe cancellation, local disable, reconciliation, erasure, and pseudonymized `audit_read` remain independently owner/compliance authorized without inference or spending authority; cancellation reads no new prompt content and erasure reads only required identifiers/retention metadata.
- **Credential identity and custody:** use four distinct identity dimensions—`credentialId` (logical credential surviving rotation), monotonic `credentialVersion` (rotation identity), `encryptionEnvelopeVersion` (the existing physical `key_version` decryption/HKDF selector), and server-derived `contentScopeId` from repository installation plus contained-root realpath/digest or authoritative conversation/routine/attachment scope. `dataClass` is classification, not tenancy. Provisional migration 210 retains `api_keys` as the old-app active projection and adds `api_key_versions`, `api_key_leases`, and append-only `api_key_lifecycle_events`; child versions carry ciphertext and `encryptionEnvelopeVersion` with unique `(credentialId,keyPurpose,credentialVersion)`. Leases carry metadata only, never plaintext. Existing `createOpencodeByokProviderForUser` is custody/synthetic evidence, not a production bypass. Version states are `CANDIDATE_UNVALIDATED → VALIDATED_UNSTORED → STORED_INACTIVE → ACTIVE → PREVIOUS_ROLLBACK_ELIGIBLE → RETIRED`, with separate failure/unknown/compromised/revoked/deleted outcomes and independent local/provider states. Rollback requires owner and any independent approver, expected version/rotationId, current grant, unexpired `rollbackUntil`, no compromise/revocation/provider deletion, competing-rotation/in-flight checks, and provider read-back; unknown is `ROLLBACK_UNKNOWN`, never success.
- **Model config and binding provenance:** CTO T2 requires the constrained server-owned atomic versioned writer. Migration 209 adds nullable `agent_engine_runs.binding` and `bind_agent_engine_run_v2` while preserving `bind_agent_engine_run` signature/behavior during expansion; no old-RPC contraction occurs until a separate drained/reviewed change. Stable binding carries run/route/approval/config/evidence/binary/package identity, actor/owner/workspace/organization/budget/repository/content scope, `credentialId`, `keyPurpose`, `dataClass`, and region. Each attempt separately carries `attemptId`, `credentialVersion`, `grantId/grantVersion`, `leaseId`, `reservationId`, `budgetPolicyId/budgetPolicyVersion`, and timestamps. Continuation revalidates stable fields and contained content root, then obtains current authorized versions and a new lease/reservation; settlement always uses the original attempt tuple. `adapter_version` is implementation compatibility only. Old, partial, malformed, future-version, or substituted envelopes refuse inference while safe lifecycle remains available. Canonicalization uses closed-key-set domain prefixes `soleur.opencode.<profile>.v1\0`, RFC 8785 bytes, and lowercase SHA-256; duplicate keys are rejected before JSONB, unknown fields/malformed input/non-finite numbers/negative zero are refused, and identifiers/counts/currency minor units are safe integers.
- **Type contracts:** shared provider/binding/usage changes are OpenCode-specific and additive, preserving every legacy branch with no dual cap writes. PR C adds `lib/types.ts` and complete HTTP/DB/WS runtime-schema narrowing plus `never`, `.kind ===`, and `?.kind ===` censuses with a red unclassified bucket, including at least `server/agent-runner.ts`, `server/cc-dispatcher.ts`, `server/inngest/functions/agent-on-spawn-requested.ts`, `components/settings/api-usage-section.tsx`, `app/(dashboard)/dashboard/settings/billing/page.tsx`, and their direct suites, followed by a fresh structural import/mock census. Unknown JSON/DB/WS values are never repaired by casts or `String(...)` coercion. Before writing code, read the applicable guide in `apps/web-platform/node_modules/next/dist/docs/`. Quality gates run from the app root: `cd apps/web-platform && ./node_modules/.bin/next typegen && ./node_modules/.bin/tsc --noEmit && ./node_modules/.bin/next build` (or `npm run typecheck && npm run build`), plus project lint/format and CI’s required `test` check on the pushed head.
- **Delivery:** `opencode.broker.v1` uses a loopback-only Unix socket at `unix:/run/soleur/opencode-broker/<instance-boot-id>/broker.sock`, parent directory 0700 and socket 0600, with `SO_PEERCRED` pid/uid/gid, instance boot ID, and a random per-attempt capability delivered only in memory. `server/opencode-broker-contract.ts` owns versioned types/codec; `createOpencodeInferenceBroker(deps)` exports exactly `validateOpencodeCredential`, `reserveOpencodeRequest`, `executeOpencodeRequest`, `settleOpencodeRequest`, `readOpencodeAttempt`, and `executeOpencodeProviderOperation`. Consistent with T37’s existing module/factory selection, `server/opencode-inference-broker.ts` is only the composition root for those same six exports, with no independent validation, decryption, cap, retry, or transport logic. `server/opencode-broker-sidecar.ts` owns decryption/upstream I/O; `server/opencode-broker-client.ts` is the only production client and replaces the direct production BYOK default in `createOpencodeWebEngineFactoriesInternal`. OpenCode receives only non-secret `soleur-broker-placeholder-v1` plus socket-delivered grant metadata containing contractVersion, credentialId, credentialVersion, keyPurpose, grantId/grantVersion, leaseId, reservationId, attemptId, runId, routeId, bindingDigest, contentScopeId, dataClass, region, budgetPolicyId/budgetPolicyVersion, capabilityId, and expiresAt. The sidecar re-derives every field; unknown versions/fields/digest mismatch refuse before decryption. Every credential-bearing request, including validation, uses this broker; direct upstream egress is denied by enforced networking, and env shape is synthetic-only. All automatic upstream retries are denied and `attempts>1` is a mismatch; a genuinely new operation requires authoritative read-back, current grant/credential versions, and a new reservation.
- **Cap semantics:** migration 208 creates `opencode_budget_policies`, `opencode_cap_reservations`, `opencode_cap_events`, and `opencode_usage_events`; `server/opencode-cap-ledger.ts` is the only cap authority, with `app/api/admin/opencode-budget/route.ts` as the reviewed privileged writer. Default-zero is `UNCONFIGURED`. For reserved R and known actual A: A<R is over-estimation and releases only verified R−A; A=R releases zero; A>R is under-reservation and retains full A plus incremental exposure A−R and negative headroom −(A−R), releasing nothing and blocking the affected tenant pending authorized reconciliation/policy action. Explicit reported A=0 is valid only with authoritative provenance; unknown A never becomes zero and retains full R in `RECONCILIATION_REQUIRED`. Pre-dispatch budget failure or unknown estimate denies before hold/decryption/dispatch. Post-dispatch 402/429/timeout/unknown actual preserves original `DISPATCHED` exposure and reconciles; only future requests for that tenant are blocked. Allowed transitions are `RESERVED → DISPATCHED/CANCELLED/EXPIRED_UNSENT`, `DISPATCHED → SETTLED/RECONCILIATION_REQUIRED`, and `RECONCILIATION_REQUIRED → SETTLED` only with known evidence; CANCELLED/EXPIRED_UNSENT requires proven non-dispatch and can move to reconciliation if later evidence disproves it. No `DISPATCHED → CANCELLED` exposure erasure or `RECONCILIATION_REQUIRED → DISPATCHED` retry exists. Operation-scoped idempotency keys compare the complete canonical payload/tenancy tuple; identical key/payload returns the original outcome and identical key/different payload conflicts without effect. Late evidence appends corrections to the original reservation/policy period, never the arrival period or display order. `cost-writer.ts` and `api-usage.ts` are projection adapters without numeric clamping; `workspace_engine_settings` remains default-engine selection only; `audit_byok_use` remains legacy forensic WORM with no dual-write cap path. UX says “stop new requests,” never “maximum final spend.”
- **Residency and data class:** provisional migration 211 creates `opencode_residency_policies` and append-only `opencode_residency_policy_events`, with `server/opencode-residency-policy.ts` and `app/api/admin/opencode-residency/route.ts` for the reviewed privileged writer. Records carry organization/workspace scope and grain, region, `euEligible`, `dataClass`, accepted evidence-bundle version, effective interval, creator/approver/evidence, monotonic version, superseded version, status, review-due, and creation time. Activation uses server-derived actor/tenant scope, expected-version locking or serializable transactions, one active policy per tenant/type, full-tuple comparison, and append-only old/new payload hashes. Missing/malformed/absent values resolve to `UNKNOWN` with owner/since/review-due metadata and `euEligible=false`, never synthetic or EU-eligible. Neither residency nor budget overloads default-engine settings or cap events.
- **Dispatch and observability:** reviewed live conversation/routine channels require current membership/role, grant, binding, and content-scope checks at every boundary. The host-local outbox writes `<bootId>.jsonl` under `/var/lib/soleur/opencode/telemetry-outbox/` on each app host’s persistent mounted volume, directory 0700 and files 0600, synchronously fsyncing file and containing directory. Ordering is: (1) route/authentication/grant/binding/route-decision and reservation-request events append before reservation/decryption, with append failure denying either effect; (2) `RESERVED` appends after reservation commit and durable `DISPATCH_INTENT` appends before dispatch commit/send, with unknown commit causing read-back rather than send/resend; (3) upstream response, mid-stream error, process exit, usage actual, cancellation/logout/dispose/restart, and settlement events append as they occur before success acknowledgement or destructive cleanup, with failure preserving exposure, blocking subsequent new requests, and continuing safe reconciliation/cancel/erase. Initial retention design-target is seven days or 64 MiB per host, whichever first, with final limits measured and versioned by W18; reaching a limit blocks new paid requests rather than dropping mandatory events. The synchronous L6 consumer is the broker/request lifecycle worker returning denial or honest `DEGRADED`/unknown to route, WS, and settings. Direct stderr is diagnostic only. W41 uses a separate native-GitHub-Actions scheduler, synthetic writer, independent reader credentials/network, verdict surface, Resend to `ops@jikigai.com`, and dedicated GitHub acknowledgement issue; same-chain alerts are insufficient. W18 owns continuing quota/utilization monitors and leading thresholds. Tag-filtered page calls use literal `null` as `reportSilentFallback`’s first argument and a unique static message per op in a closed registry; every catch/degraded path calls `logger.error` and rethrows or returns an honest degraded response. The five-minute heartbeat remains `design-target` until W41 proves total and partitioned outage handling and the independent human path is authorized.
- **Sandbox and egress:** derived census membership is not enforcement. CTO T4 permits a measured equivalent only after the complete exact-image matrix passes, including proof that tenant tools cannot access the broker socket or per-attempt capability; full #9773 is mandatory on failure or staleness. Reviewed exact hosts are measured across validation, inference, upstream providers, and telemetry with connect-time DNS/A/AAAA, hostname/SNI/certificate and parser checks, and every redirect/private/substituted destination denied. Avoidable validation, revocation, logout, deletion, zeroization, file/log/swap/core residue, cross-tenant access, unapproved egress, or misleading status claims must be remediated and block qualification/rollout; consent or notices do not cure them. Only measured broker-confined, non-tenant-reachable, non-persisted residue with no positive control or confirmed disclosure and no feasible pinned-runtime remediation may be considered for time-bounded written CLO/security acceptance with owner, tracking issue, expiry, re-evaluation trigger, and re-test. Unmeasured posture remains UNVERIFIED/BLOCKED.
- **UI and design authority:** use value-focused screens without a provider marketplace or silent/dynamic substitution. Required factual model, custody, region, cap, availability, and model-change notices remain visible in plain reason/impact/action language; internal gate, vendor, qualification, and verification metadata stays in runbooks/evidence. The original baseline and currently committed delta are historical, non-normative, and do-not-implement; their bytes are preserved. A revised delta is produced only after OD-02–OD-05 and CLO wording are settled, with regenerated `.pen`/PNGs/hashes, operator/CPO/T40 review, and independent keyboard/focus/screen-reader/reduced-motion/target-size/WCAG 2.2 AA browser verification before production expansion.

### Implementation Phases

#### Phase 0 — Planning and architecture alignment (current PR #14403)

**Status:** reviews complete; coordinated revision and reserved operator/CPO/CFO/CLO dispositions are open. No implementation is authorized.

- Captured the phased brainstorm, spec, research insights, estimate-correction learning, consolidated project docs, and original 11 baseline wireframes with verification notes. The original baseline and currently committed delta are now explicitly historical/non-normative/do-not-implement; their bytes and hashes are preserved.
- Validated issue/PR states, current code and ADRs, the Property List and Mechanism Register, stack skills, C4 models, NFRs, community overlap, official vendor documentation, all 123 workflow files, and the complete live financial-claim population.
- Merged refreshed `origin/main` `1921819ef80589a824c93931f58918fe2ce57fbf` as `efa5f9b24b`; C4 count-parity baseline passed 13/13.
- CTO T1–T8/T25/T26–T39, final architecture/reuse/calibration/tracker addenda, and CLO L1–L4 rulings are recorded with operator conditional charter terms, advisory GDPR pass, and founder-check NO-BLOCK outcome. CTO and CFO withdrew all earlier numeric totals; WBS v2.2 is a scope rebuild with no replacement total.
- Current-head CI has 8 successful runs and 2 expected failures: quality guards and other non-CI/CLA checks pass, both apply jobs and tenant heavy job skip, CI stops at intentional draft-light, and CLA remains red on unsigned branch history. The design-note Markdown failure is fixed and verified at `9f7ec5b7138b813331f43ee2e4d2926f56dfb810`.
- Fresh 179-ref migration probe found highest ordinal 206 and no 207–211 claim; provisional 210/211 paths must be reprobed at the last rebase. Pencil recovered with the correct Doppler key and opened the existing delta read-only with 11 frames and unchanged original/delta hashes.

**Current authorization:** CPO’s earlier conditional GO is not effective at this head. PR B requires OD-01 scope ratification and every Phase 0 gate; PR C shared enablement is HOLD; PR D customer BYOK is unapproved; D9 is the only Model 1 artifact that may be considered, while D10-RQ/D10-IMP, recovery qualification, provisioning, recharge, and managed processing remain unapproved. CTO keeps every production flag and credential path off. CLO blocks real/test credentials, customer data, EU-enabled routing, public financial publication, and Model 1. T40, the revised delta, support/budget approvers, independent recipient/actors, roadmap exception, public-claim remediation, and branch-history rewrite remain open.

**Success criteria:** reserved decisions OD-01–OD-13 are explicitly dispositioned; mechanical plan/spec/WBS corrections are committed and re-reviewed; CTO/CFO accept a rebuilt estimate or leave every phase UNESTIMATED; CLO wording and current instruments are resolved; the revised design and independent browser verification are approved; exact file/evidence maps and `tasks.md` are generated; and no real credential, customer data, public claim, or production action occurs.

#### PR B — Flag-off synthetic OpenRouter increment (CTO recommendation pending OD-01)

**Status:** not effective. Operator/CPO must ratify the exact allowlist and every Phase 0 gate before any implementation. No implementation has started.

**Estimate status:** UNESTIMATED. All earlier figures, including the v2.1 PR B 15–29 range, are withdrawn. WBS v2.2 contains W01–W06 only in PR B; W42 is recommended for PR C and has no PR B actuals.

1. Add only deterministic provider union/config shapes and a network-free synthetic `validateOpencodeCredential` port accepting documented decoys. Real credentials are unreachable because the production OpenRouter route/validator is absent or denies before token inspection, validation, encryption, or upsert; broker failure never falls back to direct `validateToken`. Keep `/api/keys` unchanged and make no migration 207 or operative W42 writer part of PR B.
2. Implement CTO T1’s dedicated legacy-consumer exclusion. Split legacy injection allowlist from deny census, preserve explicit `OPENROUTER_API_KEY` denial to legacy tools, and replace generic agent-availability copy with engine-specific copy. Update provider config 15→16, service providers 13→14, DB check 16→17, and every derived argv/prompt/census expectation; make no production firewall change.
3. Add a synthetic OpenRouter route shape with the candidate model, `OPENROUTER_API_KEY`, billing `byok`, synthesized egress fixtures, and an UNVERIFIED register cell. Keep the engine flag, production credential paths, and customer-data denial unchanged. Synthetic grant fixtures are allowed; operative customer-authorization writers are not PR B dependencies.
4. Create the non-secret constrained server-owned model-config writer and synthetic tests required by CTO T2: atomic temp-file-plus-rename, schema/version constraints, approved provider/model/baseURL/routing shape only, no tenant-writable config, saved accounts, plugins, discovery substitution, or default-model fallback. Record the config digest for later binding provenance; do not enable inference. Binary/package changes remain conditional D8, not baseline.
5. Add synthetic route, lease, launcher, adapter, runtime, egress, observability, WS/status, and cross-consumer fixtures plus generic owner DELETE/erase tests that require no W43 schema. Record synthetic qualification only; do not enter any production credential approved set, write customer reviewed evidence, or implement customer-facing UI. Update current ADR/C4 sources and regenerate `model.likec4.json`; run affected suites and C4 parity checks. Record W01–W06 estimated-versus-actual effort and variance in `evidence/actuals.md` §PR B.

**Success criteria:** affected synthetic suites and C4 checks pass; provider/service/DB count transitions are exact; direct production validation and legacy injection cannot bypass the broker/deny boundary; generic owner safe-lifecycle tests pass without W43; default-deny posture is unchanged; no real key, customer data, customer UI, migration 207, operative W42 writer, or production enablement occurs. Code merge-ready does not mean production-enabled.

#### PR C — Shared OpenCode production enablement

**Status:** HOLD — OD-01 scope, CPO shared-enablement approval, CTO production envelope, and every independent legal/technical gate are required before implementation.

**Estimate status:** UNESTIMATED. All earlier figures, including the v2.1 PR C 59–108 range, are withdrawn. PR C contains W42, W07–W26, W41, W43, W44, and shared W45 work; W42 actuals are recorded here, not in PR B. Full #9773 is D7, separately UNESTIMATED and weeks-scale if the measured equivalent fails.

1. Implement and prove the real second-order sandbox boundary or obtain CTO T4’s written measured equivalent after the complete exact-image matrix: deploy identity, process census, two-tenant negatives/positive controls, same-UID inspection, credential actuals, effective egress, lifecycle races, in-surface telemetry, residuals, expiry, and rollback. Include broker socket/per-attempt-capability access by tenant tools and host-root/crash residue. Any positive credential/cross-tenant control stops rollout and invokes full #9773 where applicable.
2. Implement W42’s candidate and authorization flow with W44 owning migration 207 files/tests: server-minted `credentialId` and monotonic `credentialVersion`, short-lived validation grant, broker validation, non-active encrypted storage, locked promotion, and a separate version-bound inference grant. Add persistent WORM receipts, deny-all RLS, narrow user-JWT RPCs with pinned search path and full-tuple checks, atomic grant/event/receipt commits, unique previous-hash links, and fresh membership/role revalidation at every content boundary. PR B uses synthetic grant fixtures only.
3. Integrate the model-config writer with migration 209 semantics under W44: nullable `agent_engine_runs.binding` plus `bind_agent_engine_run_v2`, preserving the old RPC signature/behavior during expansion. Use distinct `credentialId`, `credentialVersion`, `encryptionEnvelopeVersion`, and `contentScopeId`; stable run identity is separate from per-attempt identity. Apply closed-profile RFC 8785 + SHA-256 canonicalization with duplicate-key rejection before JSONB. Old-shape reading is display/lifecycle-only and never authorizes old-shape inference writes. Do not edit historical migrations 138/141.
4. Implement the authoritative `opencode.broker.v1` contract/client/sidecar over the loopback-only Unix socket with OS peer credentials and per-attempt capability. Export exactly `validateOpencodeCredential`, `reserveOpencodeRequest`, `executeOpencodeRequest`, `settleOpencodeRequest`, `readOpencodeAttempt`, and `executeOpencodeProviderOperation`. Replace the direct production BYOK default in `createOpencodeWebEngineFactoriesInternal`; OpenCode receives only `soleur-broker-placeholder-v1` and socket-delivered grant metadata. Deny every automatic upstream retry and every model/provider/endpoint/region/credential substitution; `attempts>1` is a mismatch. A genuinely new operation requires authoritative read-back and a new reservation.
5. Implement migration 208 semantics and `server/opencode-cap-ledger.ts` with `app/api/admin/opencode-budget/route.ts`: default-zero versioned budget policy, complete tenancy tuple, atomic cross-instance reservation, corrected over/under-estimation arithmetic, exclusive T29 transition matrix, operation-scoped idempotency, original-period corrections, versioned usage, and original-attempt settlement. Pre-dispatch unknown estimate denies without a hold; post-dispatch unknown actual retains `DISPATCHED` exposure and blocks only future requests for the affected tenant. `cost-writer.ts` and `api-usage.ts` are projection adapters without clamping or a second cap authority.
6. Implement provisional migration 211 semantics with `server/opencode-residency-policy.ts` and `app/api/admin/opencode-residency/route.ts`: versioned region/data-class policy/events, server-derived privileged authorization, expected-version locking or serializable activation, one active policy per tenant/type, and append-only old/new payload hashes. Missing/malformed values remain `UNKNOWN` with `euEligible=false`, never synthetic or EU-eligible. Do not overload `workspace_engine_settings`.
7. Implement narrowed W43 lifecycle with provisional migration 210 semantics under W44: `api_key_versions`, `api_key_leases`, and append-only `api_key_lifecycle_events`; non-active encrypted candidate, locked competing-rotation recheck, atomic active-pointer promotion, bounded authorized rollback, independent local/provider states, and authoritative read-back. Reuse generic owner DELETE/erase rather than duplicating it in W43. Rollback requires current grant, unexpired deadline, no compromise/revocation/provider deletion, competing/in-flight checks, and provider read-back; unknown is `ROLLBACK_UNKNOWN`. Original attempts settle under their original credentialVersion.
8. Wire reviewed live conversation and routine new-run, continue, cancel, reconcile, resume, and erase channels with caller-workspace authorization, fresh membership/role checks, registry workflow/data-class qualification, and persisted binding/content-scope checks at every content read/dispatch/prompt/tool/persistence/telemetry/transmission boundary. Route ALLOW remains pre-spawn eligibility only; cancellation, reconciliation, and erasure never acquire an inference lease and preserve or close exposure under T29. W38 owns end-to-end offboarding completion states.
9. Implement W17’s host-local durable outbox and W18’s continuing quota monitors, then W41’s independent native-GitHub-Actions reader/verdict path with Resend to `ops@jikigai.com` and a dedicated GitHub acknowledgement issue. Use the three distinct append orderings for pre-reservation, pre-dispatch, and post-dispatch events with synchronous file+directory fsync and measured retention. Existing dead-man components are patterns only; Better Stack/Sentry cannot prove their own outage. Tag-filtered page calls use literal `null` and unique static op messages; every catch/degraded path logs and rethrows or returns honest degraded status. The five-minute heartbeat remains `design-target` until W41 and the independent human path pass.
10. Under W44, deploy migrations 207–211 through additive expand/contract ordering: additive schema first, strict dual-shape readers/writers second, old-shape inference refusal, idempotent reviewed backfill only, and application rollback before any separately approved destructive contraction. Migration 209 preserves the old RPC during expansion; old-app rollback retains expanded schema and requires OpenRouter validation/storage/inference/content flags off while safe owner lifecycle remains available. Prove old-app/new-schema, new-app/new-schema, flag-off rollback, provider DELETE with flags off, active and settled-plus-late down refusal, and rotation races in `evidence/rollout-matrix.md`. Never delete authorization/cap/usage/lifecycle history or narrow provider CHECK while rows exist.
11. Adapt the existing strict boot reader at the `web_host_replace` call site and add installed-file SHA/mode/owner assertions and discriminating probes. W45 independently verifies host ID/name, volume preservation, image origin/digest, recaptured host key, installed files, and replacement-bound anchor through read-only GitHub Actions/Sentry/Hetzner/Cloudflare APIs, with a future dedicated tracker and no SSH. Report-only proof may record/alert but must never itself drain, block, or remove a host from rotation; only a pre-existing independent gate may drain, with separate attribution. Blocking promotion requires a separate later reviewed change after a real PASS. Do not extend hot triggers or claim zero downtime; the shared host count remains 123.
12. Add `lib/types.ts` and complete OpenCode-specific additive usage/status projections with legacy parity and no dual cap writes. Run HTTP/DB/WS runtime-schema and `never` / `.kind ===` / `?.kind ===` censuses over every affected consumer/test, including at least `server/agent-runner.ts`, `server/cc-dispatcher.ts`, `server/inngest/functions/agent-on-spawn-requested.ts`, `components/settings/api-usage-section.tsx`, `app/(dashboard)/dashboard/settings/billing/page.tsx`, and their direct suites, then repeat structural import/mock censuses. Close every accepted residual, update current ADR/NFR/C4 artifacts and the append-only live vendor register, and run affected production-seam, dispatch, registry, broker/ledger, observability, settings, WS/client, UI, delivery, migration, app-rooted typecheck/build, and C4 suites. Record PR C actuals in `evidence/actuals.md` §PR C.

**Success criteria:** every shared gate is independently proven with synthetic data before provider-specific production enablement. Production flags and credential paths remain off pending the separate production envelope; no real credential or customer data is used. Code merge-ready does not mean production-enabled, and report-only proof never drains rotation.

#### PR D — OpenRouter production delta

**Status:** not approved; OD-01/OD-02 scope and design, CPO/customer-BYOK, CTO production, CFO financial publication, and CLO L1–L3 holds remain.

**Estimate status:** UNESTIMATED. All earlier figures, including the v2.1 PR D 25–53 range, are withdrawn. PR D contains W27–W40 and uses cumulative completed PR B/PR C actuals plus provider deltas. External legal/vendor waiting, independent review, requalification, and actual production rollout evidence are separate.

1. Before any real or test credential or customer data, satisfy CLO L1–L3: exact candidate license/commercial/attribution terms, written Jikigai/OpenRouter/Mistral role and lifecycle permission, explicit customer authorization, and current account-specific DPA/EU/transfer instruments. Verify upstream routing/fallback, retention/ZDR/deletion/incident handling, and residency evidence; keep EU eligibility off until the complete data map is accepted. Avoidable defects block qualification; unmeasured residue remains UNVERIFIED rather than accepted by consent.
2. Only after that authorization, run OpenRouter-specific real-sandbox broker credential and exact-host qualification with the separately authorized test credential and synthetic content. Measure CTO T8’s representative task basket in the pinned image and record actual response model/endpoint, exactly one upstream attempt, quality, TTFT, p50/p75/p95 latency, streaming, and cost per successful approved outcome before setting the versioned regression budget. Automatic upstream retries are denied and `attempts>1` invalidates the run. Approve the broker credential shape and write reviewed egress records only after evidence passes; env shape remains synthetic-only.
3. Confirm the OpenRouter register cell and real fixed-model route; freeze `OpencodeRouteVerdict.route` and prove mutation fails. Complete customer-data qualification and real cap/residency facts using the authoritative budget and residency writers. Add only the measured exact production host set to the allowlist and re-derive firewall counts/tests; do not assume a single host or a 123→124 transition.
4. Before any UI implementation, obtain operator/CPO revised-delta approval and T40 visibility/authorization-matrix ratification, including offering names, BYOK versus Model 1 payer/custody, budget approver/extension, support owner/response target/template, and customer-visible versus internal-only facts. After implementation and only after every independent gate passes, run a real authorized canary with known-good rollback and known-bad alert injection under separate writer/verifier/enablement identities. D3 independently reads the complete customer-journey verdict; route liveness is insufficient. Complete independent accessibility/browser QA, field Core Web Vitals observability through the generalized probe plus `openrouter-cwv-field-rum-14417.sh` wrapper, and post-deploy verification before expanding enablement. Record PR D actuals in `evidence/actuals.md` §PR D.

**Success criteria:** legal authorization precedes any real or test credential; every independent gate passes before customer data. Rollback and alert paths are proven, no unapproved model, provider, endpoint, credential fallback, or automatic upstream retry occurs, and code merge-ready is not treated as production-enabled.

#### D9 / D10-RQ / D10-IMP — Soleur-paid Model 1 (CTO recommendation pending OD-03)

**Status:** not approved. Only a future D9 architecture document may be considered. D10-RQ recovery qualification, D10-IMP implementation, provisioning, recharge, and managed processing remain unapproved. Operator/CPO must choose the final substage boundary and whether recovery proof gates all implementation or only managed processing.

**Estimated effort:** D9, D10-RQ, and D10-IMP are separately UNESTIMATED. Do not reuse the BYOK increment or any withdrawn total as a Model 1 estimate.

1. **D9 design only:** compare CTO T7’s conditional Connect customer organizations with ordinary workspaces and protected provisioning options; document parent billing, per-customer management keys, server-side workspace-scoped inference-key creation, `external.user` attribution, and short-lived broker metadata. Ordinary workspaces and alternate key stores are not fallbacks. Author only `model1-architecture.md`, the complete implementation map, and fresh D10-RQ/D10-IMP estimates. No provisioning, credentials, customer data, implementation paths, or commercial qualification is included; related Ask Mapping rows are partial/deferred.
2. **D9 recovery/custody design:** specify a separate protected provisioning control plane triggered by Terraform/CI for initial Connect organization/management-key automation. Terraform handles only non-secret intent/status/IDs; parent and customer keys never enter ordinary Terraform state, plans, outputs, cloud-init, user_data, tenant runtimes, logs, or argv. Specify one-time-key replay/recovery and failure-injection qualification for timeout, 409, 429, 500, response loss, and database-commit failure. Design purpose-separated management/inference metadata within existing encrypted custody using `credentialId`, `keyPurpose`, `credentialVersion`, and `encryptionEnvelopeVersion`, so the current `user_id,provider` upsert cannot overwrite or lease one key type as the other, plus independent non-destructive rotation/revocation. Direct Terraform HTTPS initial-key handling, `sensitive=true`, and dashboard/CLI fallback are rejected.
3. **D10-RQ recovery qualification, separately authorized:** use only the exact authorized test organization/credential and synthetic content to prove vendor-supported replay or replacement recovery, timeout/409/429/500/response-loss/DB-commit behavior, duplicate-creation prevention, immediate encrypted persistence, zeroization/residue, wrong-purpose/cross-customer denial, and rollback. Record genuine results in `evidence/model1-recovery-qualification.md`. Failure blocks D10-IMP; D9 itself provisions nothing and produces no recovery evidence.
4. **D10-IMP implementation and managed enablement:** only after D9 approval, D10-RQ PASS, BYOK evidence/incident review, written commercial terms, Gate A, and explicit operator/CPO/CTO/CLO/CFO approval may a new plan derive implementation paths for the protected control plane, per-tenant store, monthly cap/usage ledger, real Model-1 writers/loaders, managed onboarding, budget/estimate/written-extension backend and UI, in-flight exposure disclosure, and usage attribution. Complete Model 1 reseller/terms, current DPA, subprocessor, upstream-provider, residency, cap-overage, privacy/mirror, finance, tax, support, liability, and pricing reviews in this later stage, not in D9. HIPAA/protected-health data classes remain denied by construction.

**Success criteria:** D9 produces a separately reviewed architecture and fresh estimates without provisioning or commercial qualification. D10-RQ produces genuine separately authorized recovery evidence. D10-IMP begins only after D9, D10-RQ PASS, and a separate production envelope with every legal/technical/commercial gate passed. Screens 09–11 are non-normative until OD-02–OD-05 approval and must never present BYOK customer-direct payment as Soleur-paid Model 1 terms. No managed customer processing or recharge is authorized by this plan.

### Effort and Schedule Reconciliation

- **All earlier numeric ranges are withdrawn.** CTO T25 withdrew the original envelope and component ranges; CTO’s final addendum withdrew the v2.1 **99–190 engineering person-days** and **15–29 / 59–108 / 25–53** phase sums; CFO rejected v2.1 as a complete estimate; and the **25–46** separate-category checksum is also withdrawn. Every phase remains **UNESTIMATED**. No replacement numeric total or schedule is published.
- **Required estimation method:** assign every capability and acceptance criterion one primary delivery package and owner, with required independent acceptance authorities listed separately. Classify each package as existing unchanged, reuse with adaptation, net-new, or external dependency. Estimate adaptation, integration, threat modeling, migrations, positive/negative tests, telemetry, operational evidence, documentation, and review rounds from explicit interfaces, RPCs, test variants, runners, and evidence artifacts. W06 owns PR B tests, W25 owns only shared cross-package production verification, W34 owns only provider cross-package deltas, and W44 owns migration files/tests and the integrated rollout matrix. Never convert file count directly to days or take arbitrary reuse discounts.
- **WBS v2.2 scope evidence:** `knowledge-base/project/specs/feat-openrouter-hosted-opencode/wbs-estimate.md` now contains 45 packages, including W44 migration/rollout ownership and W45 independent strict-boot verification, plus 38 acceptance IDs including Q05C and Q12 support readiness. It distinguishes delivery ownership from acceptance authority, records migration-file ownership separately from semantic ownership, and provides a suite-to-owner matrix. Only explicitly labeled **CFO low-confidence allowance only** row ranges remain as planning evidence; every package affected by the new rulings is UNESTIMATED. No total is computed or approved.
- **Phase-specific actuals:** PR B records W01–W06 estimated-versus-actual effort and variance in `evidence/actuals.md` §PR B. PR C records W42, W07–W26, W41, W43, and W44 actuals in §PR C, including valid/invalid customer-authorization grants; W42 is not a PR B actual. PR D uses cumulative completed PR B/PR C actuals plus W27–W40 deltas. D9/D10-RQ/D10-IMP are calibrated separately from authorized architecture, recovery-qualification, and implementation evidence. Every later phase uses cumulative completed-phase actuals and re-estimates every scope change.
- **Separate estimates:** D1 design, D2 review, D3 independent QA/accessibility/browser/field/canary verification, D4 internal legal/compliance and L2 addendum, D5 actual authorized production evidence, D6 external waiting, D7 full #9773, D8 triggered requalification, D9 architecture, D10-RQ recovery qualification, and D10-IMP implementation are all UNESTIMATED. External waiting is elapsed time, not engineering effort. External-counsel spending remains **US$0 for now**. Public financial-claim remediation is reserved decision OD-08 and requires separate scope and estimate; it is not silently included in W32 or this plan.
- CTO T2 selects no binary bump now. Any later bump, requalification, review, rollout evidence, and existing-run migration requires a fresh estimate under D8. D9/D10-RQ/D10-IMP Model 1 engineering, including initial Connect management-key automation and one-time-key recovery, requires D9 architecture, separately authorized D10-RQ proof, and a fresh D10-IMP estimate.

## Alternative Approaches Considered

| Approach | Pros | Cons | Decision |
|---|---|---|---|
| Customer BYOK only | Smallest provider increment and useful qualification evidence | BYOK is an exception, not Segment B’s managed default; does not satisfy managed onboarding | Rejected as the complete scope; retained as PR B–D |
| Soleur-paid Model 1 only | Matches the current commercial model and managed onboarding | Largest shared engineering/legal scope: per-tenant keys, caps, proxy, reseller/DPA/subprocessor/residency review | Rejected as the first increment; retained as D9/D10-RQ/D10-IMP |
| **Phase both (chosen)** | Reuses the framework, produces early synthetic evidence, preserves the managed-product direction, and parallelizes external review | Requires disciplined separation of shared residuals from provider increments and a fresh D9/D10-RQ/D10-IMP estimates | **Selected by the operator on 2026-12-18** |
| Install a community OpenRouter/package runtime | Could supply reference examples | No trusted drop-in hosted onboarding artifact; introduces parallel runtime/custody/telemetry and conflicting fallback/custody patterns | Rejected; use reference patterns only, no installs |
| Binary bump first | Might add the candidate to the bundled catalog | Invalidates pin/qualification evidence and existing-run compatibility; candidate may work through refresh/explicit config | Conditional only after compatibility evidence fails; requalify and re-estimate |
| Parallel custody/egress/observability subsystems | Would isolate provider-specific logic | Duplicates existing encrypted custody, route resolver, deny census, egress evidence, settings, and audit interfaces | Rejected by the Mechanism Minimality Gate; only mechanisms in the complete Mechanism Register are permitted, with WBS class and owner explicitly assigned |

## Files to Edit

Paths repeated across phases are different work packages, not duplicate effort. Conditional paths are explicitly marked and are not baseline scope. Phase 0 documents belong to current PR #14403 and are excluded from the implementation-WBS path count. PR B/PR C/PR D and D9/D10-RQ/D10-IMP placement is the CTO recommendation pending reserved decisions OD-01/OD-03, not authorization. Archived exploration/spec files are read-only; current changes use current specs, ADRs, dated addenda, and the new append-only live vendor register. Public financial-claim remediation is reserved decision OD-08 and is not silently added to this map.

### Phase 0 — Current planning PR #14403

- `knowledge-base/project/plans/2026-12-18-feat-openrouter-onboarding-for-hosted-opencode-plan.md`
- `knowledge-base/project/brainstorms/2026-12-18-openrouter-hosted-opencode-brainstorm.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/session-state.md`
- `knowledge-base/project/learnings/workflow-issues/2026-12-18-estimate-scope-double-count-hosted-opencode.md`
- `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md`

- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/decision-challenges.md` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/byok-exception-charter.md` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/gdpr-gate-2026-12-19.md` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/architecture-review-2026-12-20.md` — architecture findings and CTO T26–T35 ruling input — existing committed artifact; revise only through the consolidated review
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/wbs-estimate.md` — draft bottom-up package estimate pending CTO/CFO review — existing committed artifact; revise only through the consolidated review
- `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-2026-12-18.pen` — historical/non-normative/do-not-implement delta at `5f3d3cf0b92c5095f52a24e98215f984be417f95`; original baseline and delta bytes remain untouched — existing committed artifact; revise only through the consolidated review after OD-02–OD-05 and CLO wording
- `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/01-flag-off-legal-hold.png` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/02-connect-authorization-hold.png` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/03-rotation-fixed-route-holding.png` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/04-refusal-2-replacement-key-rejected.png` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/05-refusal-3-route-binding-mismatch.png` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/06-local-deletion-confirmation.png` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/07-refusal-4-lifecycle-operation-failure.png` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/08-refusal-5-telemetry-sink-failure.png` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/09-managed-model-1-unavailable.png` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/10-atomic-budget-reservation.png` — existing committed artifact; revise only through the consolidated review
- `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/11-refusal-6-cap-reached.png` — existing committed artifact; revise only through the consolidated review

### PR B — Flag-off synthetic qualification (CTO recommendation pending OD-01)

- `apps/web-platform/lib/types.ts`
- `apps/web-platform/server/providers.ts`
- `apps/web-platform/server/token-validators.ts`
- `apps/web-platform/app/api/services/route.ts` — mandatory server-side write gate
- `apps/web-platform/server/opencode-route-config.ts`
- `apps/web-platform/server/opencode-egress-evidence.ts` — synthetic record shape only
- `apps/web-platform/server/agent-engine-reviewed-definitions.ts` — synthetic qualification only
- `apps/web-platform/server/agent-runner.ts` — dedicated legacy-consumer exclusion
- `apps/web-platform/server/agent-env.ts` — dedicated legacy-consumer exclusion
- `apps/web-platform/server/agent-runner-sandbox-config.ts` — split injection allowlist from deny census
- `apps/web-platform/lib/feature-flags/server.ts` — existing rollout gate used by `/api/services`
- `apps/web-platform/test/providers.test.ts`
- `apps/web-platform/test/token-validators.test.ts`
- `apps/web-platform/test/feature-flags-debug-mode.test.ts` — only if the flag mapping changes; forged `/api/services` behavior belongs in `api-services-openrouter.test.ts`
- `apps/web-platform/test/opencode-route-config.test.ts`
- `apps/web-platform/test/opencode-credential-provider.test.ts`
- `apps/web-platform/test/opencode-credential-gauntlet.test.ts` — synthetic arm only
- `apps/web-platform/test/opencode-launcher.test.ts`
- `apps/web-platform/test/opencode-code-adapter.test.ts`
- `apps/web-platform/test/opencode-web-runtime.test.ts`
- `apps/web-platform/test/server/settings-agent-engine-route.test.ts`
- `apps/web-platform/test/server/settings-agent-engine-opencode-eligibility.test.ts`
- `apps/web-platform/test/agent-sandbox-credential-deny.test.ts`
- `apps/web-platform/test/agent-runner-query-options.test.ts`
- `apps/web-platform/test/agent-runner-tools.test.ts`
- `apps/web-platform/test/sandbox-credential-deny-argv.test.ts`
- `apps/web-platform/test/agent-env.test.ts`
- `apps/web-platform/test/agent-runner-byok-migration.test.ts`
- `apps/web-platform/Dockerfile` — only if CTO later requires a bump
- `apps/web-platform/test/opencode-binary-pin.test.ts` — only if CTO later requires a bump
- `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`
- `knowledge-base/engineering/architecture/decisions/ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/engineering/architecture/diagrams/c4-model.md`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — generated, never hand-edited
- `knowledge-base/project/components/web-platform.md`
- `knowledge-base/project/README.md`

### PR C — Shared production contracts (HOLD)

- `apps/web-platform/server/opencode-launcher.ts`
- `apps/web-platform/server/opencode-code-adapter.ts`
- `apps/web-platform/server/opencode-conversation-dispatch.ts`
- `apps/web-platform/server/opencode-routine-dispatch.ts`
- `apps/web-platform/server/opencode-credential-provider.ts`
- `apps/web-platform/server/opencode-model-config.ts`
- `apps/web-platform/server/opencode-egress-evidence.ts`
- `apps/web-platform/server/opencode-sandbox.ts` — only if the measured matrix identifies a code gap
- `apps/web-platform/server/opencode-web-runtime.ts`
- `apps/web-platform/server/agent-engine-reviewed-definitions.ts`
- `apps/web-platform/server/agent-engine-contract.ts`
- `apps/web-platform/server/agent-engine-registry.ts`
- `apps/web-platform/server/agent-engine-adapter-factory.ts`
- `apps/web-platform/server/agent-engine-dispatch.ts`
- `apps/web-platform/server/agent-engine-route-guard.ts`
- `apps/web-platform/server/agent-engine-data-egress-policy.ts` — only if the measured matrix identifies a policy gap
- `apps/web-platform/server/ws-handler.ts`
- `apps/web-platform/server/routines/run-routine.ts`
- `apps/web-platform/server/auto-sync-trigger.ts` — only if the entry-point census requires it
- `apps/web-platform/server/support-conversation.ts` — only if the entry-point census requires it
- `apps/web-platform/app/api/dashboard/settings/agent-engine/route.ts`
- `apps/web-platform/lib/ws-zod-schemas.ts`
- `apps/web-platform/lib/ws-client.ts`
- `apps/web-platform/server/agent-engine-observability.ts`
- `apps/web-platform/server/agent-engine-persistence.ts`
- `apps/web-platform/server/cost-writer.ts`
- `apps/web-platform/server/api-usage.ts`
- `scripts/encryption-posture-ledger.json` — register broker connection and cap/provenance processing evidence
- `apps/web-platform/server/userid-pseudonymize.ts` — required by CTO T6
- `apps/web-platform/infra/vector.toml` — required WARN/ERROR admission and identifier scrubbing; add opencode-telemetry journald tag and independent failure-marker include/exclude mirrors
- `apps/web-platform/lib/feature-flags/server.ts` — production envelope wiring
- `apps/web-platform/infra/soleur-host-bootstrap.sh` — installed-versus-seed SHA-256, mode 0644, and root:root assertions; add outbox directory/mode and installed-file SHA/mode/owner assertions through immutable host delivery
- `apps/web-platform/infra/cron-egress-postapply-assert.sh` — discriminate enforced drop from DNS/refusal/infrastructure failure
- `apps/web-platform/infra/cron-egress-firewall.test.sh` — generic probe contract; PR C count remains 123
- `apps/web-platform/infra/web-host-provisioner-parity.test.sh` — classify static file as birth-covered/replace-delivered
- `apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh` — non-vacuous fresh-boot coverage mutations
- `apps/web-platform/infra/fresh-boot-parity.test.sh` — pin bootstrap SHA/mode/ownership assertions
- `apps/web-platform/infra/suite-shard-legs.tsv` — only after re-measuring changed suites
- `apps/web-platform/infra/suite-durations.tsv` — only after re-measuring changed suites
- `scripts/lib/test-affected-paths.sh` — static-only and probe/bootstrap classifier coverage
- `.github/workflows/apply-web-platform-infra.yml` — wire strict post-apply replacement identity/readiness proof; current best-effort trail is insufficient
- `apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh` — require strict caller wiring and boot-proof coverage
- `apps/web-platform/test/opencode-production-seams.test.ts`
- `apps/web-platform/test/opencode-conversation-dispatch.test.ts`
- `apps/web-platform/test/opencode-routine-dispatch.test.ts`
- `apps/web-platform/test/opencode-credential-provider.test.ts`
- `apps/web-platform/test/opencode-launcher.test.ts`
- `apps/web-platform/test/opencode-model-config.test.ts`
- `apps/web-platform/test/agent-engine-registry.test.ts`
- `apps/web-platform/test/agent-engine-adapter-factory.test.ts`
- `apps/web-platform/test/agent-engine-dispatch.test.ts`
- `apps/web-platform/test/agent-engine-persistence.test.ts`
- `apps/web-platform/test/opencode-web-runtime.test.ts`
- `apps/web-platform/test/opencode-code-adapter.test.ts`
- `apps/web-platform/test/opencode-credential-gauntlet.test.ts` — real-sandbox arm
- `apps/web-platform/test/agent-sandbox-credential-deny.test.ts`
- `apps/web-platform/test/server/settings-agent-engine-route.test.ts`
- `apps/web-platform/test/server/settings-agent-engine-opencode-eligibility.test.ts`
- `apps/web-platform/test/agent-engine-observability.test.ts`
- `apps/web-platform/test/ws-usage-update.test.ts`
- `apps/web-platform/test/ws-streaming-state.test.ts`
- `apps/web-platform/test/server/cost-writer.test.ts`
- `apps/web-platform/test/server/cost-writer-unpriced.test.ts`
- `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`
- `knowledge-base/engineering/architecture/decisions/ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md`
- `knowledge-base/engineering/architecture/decisions/ADR-029-rename-at-boundary-userid-pseudonymisation.md` — required identifier-boundary extension
- `knowledge-base/engineering/architecture/decisions/ADR-030-multi-tenant-deploy-substrate.md` — per-call broker/cap addendum
- `knowledge-base/engineering/architecture/decisions/ADR-041-byok-cap-enforcement-model.md` — distinguish solo rolling-hour from tenant ledger
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — generated, never hand-edited
- `knowledge-base/engineering/architecture/nfr-register.md`
- `knowledge-base/engineering/operations/runbooks/cron-egress-blocked.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/session-state.md`

- `apps/web-platform/server/index.ts` — wire broker socket lifecycle and boot identity into app startup
- `apps/web-platform/infra/uptime-alerts.tf` — edit existing complementary scheduler-liveness alerts; born paused and separately armed only after approval
- `apps/web-platform/infra/sentry/cron-monitors.tf` — edit existing complementary check-ins; born paused and separately armed only after approval
- `apps/web-platform/test/infra/vector-pii-scrub.test.sh` — add opencode-telemetry tag/scrub parity and mutation coverage
- `apps/web-platform/lib/types.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/server/agent-runner.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/server/cc-dispatcher.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/server/inngest/functions/agent-on-spawn-requested.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/test/api-usage.test.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/test/api-usage-parity.test.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/test/server/api-usage-workflow-rollup.test.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/test/server/api-usage.tenant-isolation.test.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/test/server/cost-writer-leader-marker.test.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/test/server/byok-cost-attribution.test.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/test/server/byok-delegation.atomicity.tenant-isolation.test.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/test/cc-dispatcher-cost.test.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/test/cc-dispatcher.test.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/test/server/inngest/agent-on-spawn-requested-leader-loop.test.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes
- `apps/web-platform/test/sentry-byok-cap-alert-op-contract.test.ts` — required OpenCode-specific additive projection/consumer census with legacy parity and no dual cap writes

### PR D — OpenRouter production delta (unapproved)

- `apps/web-platform/server/opencode-route-config.ts` — confirmed cell/route and frozen verdict
- `apps/web-platform/server/opencode-egress-evidence.ts` — customer reviewed record with config/evidence/adapter versions
- `apps/web-platform/server/opencode-model-config.ts` — approved provider model/config bundle
- `apps/web-platform/server/opencode-inference-broker.ts` — T37 composition root for the same six exports only; provider endpoint/credential/cap qualification with no independent validation/decryption/cap/retry/transport logic
- `apps/web-platform/server/opencode-cap-ledger.ts` — provider estimate/report/reconciliation qualification
- `scripts/encryption-posture-ledger.json` — exact provider connection/host and approved legal anchors
- `scripts/followthroughs/cwv-field-rum-9178.sh` — generalize versioned route/release/scrub/liveness profiles for the #14417 wrapper, with bounded classified errors and the unified 0/1/2/3 exit contract
- `scripts/followthroughs/cwv-field-rum-9178.test.sh` — add OpenRouter route/release/scrub mutations to the existing probe suite
- `apps/web-platform/server/agent-engine-reviewed-definitions.ts` — customer qualifications and rollout
- `apps/web-platform/server/agent-engine-contract.ts` — provider binding bundle
- `apps/web-platform/server/opencode-web-runtime.ts` — provider binding verification
- `apps/web-platform/server/opencode-conversation-dispatch.ts` — real customer facts
- `apps/web-platform/app/api/dashboard/settings/agent-engine/route.ts` — explicit customer data class
- `apps/web-platform/components/settings/agent-engine-settings.tsx`; customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/components/settings/connected-services-content.tsx` — customer UI moved from PR B to PR D under CTO recommendation pending OD-01/OD-02; flag-off and engine-specific availability copy; customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/components/chat/chat-surface.tsx`; customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/components/chat/message-bubble.tsx`; customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/components/chat/status-indicator.tsx`; customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/lib/ws-zod-schemas.ts`
- `apps/web-platform/lib/ws-client.ts`
- `apps/web-platform/infra/cron-egress-allowlist.txt` — measured exact provider host set only
- `apps/web-platform/infra/cron-egress-firewall.test.sh` — re-derived exact host/fleet/verdict counts
- `apps/web-platform/infra/cron-egress-enforce-probe.sh` — measured provider positive endpoint and unapproved negative control
- `apps/web-platform/infra/cron-egress-enforce-probe.test.sh` — provider probe-pair lockstep and retry-on-negative mutations
- `apps/web-platform/infra/cron-egress-postapply-assert.sh` — provider post-replacement proof
- `apps/web-platform/infra/fresh-boot-parity.test.sh` — new coherent-image installed-file proof
- `apps/web-platform/infra/suite-shard-legs.tsv` — only if re-measurement changes assignment
- `apps/web-platform/infra/suite-durations.tsv` — only with a new measured duration
- `apps/web-platform/Dockerfile` — only for a later approved binary/package/baked-script change
- `apps/web-platform/test/opencode-route-config.test.ts`
- `apps/web-platform/test/opencode-model-config.test.ts`
- `apps/web-platform/test/opencode-inference-broker.test.ts`
- `apps/web-platform/test/opencode-cap-ledger.test.ts`
- `apps/web-platform/test/opencode-credential-gauntlet.test.ts` — provider real-sandbox evidence
- `apps/web-platform/test/opencode-conversation-dispatch.test.ts`
- `apps/web-platform/test/opencode-routine-dispatch.test.ts`
- `apps/web-platform/test/agent-engine-registry.test.ts`
- `apps/web-platform/test/agent-engine-dispatch.test.ts`
- `apps/web-platform/test/server/settings-agent-engine-route.test.ts`
- `apps/web-platform/test/server/settings-agent-engine-opencode-eligibility.test.ts`
- `apps/web-platform/test/agent-engine-settings.test.tsx`; customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/test/components/settings/connected-services-content.test.tsx` — customer UI moved from PR B/PR C to PR D under CTO recommendation pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/test/agent-engine-observability.test.ts`
- `apps/web-platform/test/ws-usage-update.test.ts`
- `apps/web-platform/test/ws-streaming-state.test.ts`
- `apps/web-platform/test/web-egress.test.ts`
- `knowledge-base/legal/compliance-posture.md`
- `knowledge-base/legal/article-30-register.md`
- `knowledge-base/legal/article-30-2-register.md` — if the processing activity changes
- `knowledge-base/legal/customer-dpa-register.md`
- `knowledge-base/legal/tenant-dpa-register.md` — if tenant-specific instruments are used
- `knowledge-base/legal/data-processing-agreement-template.md`
- `knowledge-base/legal/segment-b-design-partner-agreement-draft.md` — applicable BYOK/Model 1 Gate A instruments
- `docs/legal/sub-processors.md`
- `docs/legal/privacy-policy.md`
- `docs/legal/data-protection-disclosure.md`
- `docs/legal/gdpr-policy.md`
- `docs/legal/terms-and-conditions.md`
- `docs/legal/acceptable-use-policy.md`
- `plugins/soleur/docs/pages/legal/sub-processors.md`
- `plugins/soleur/docs/pages/legal/privacy-policy.md`
- `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`
- `plugins/soleur/docs/pages/legal/gdpr-policy.md`
- `plugins/soleur/docs/pages/legal/terms-and-conditions.md`
- `plugins/soleur/docs/pages/legal/acceptable-use-policy.md`
- `knowledge-base/finance/cost-model.md`
- `knowledge-base/product/pricing-strategy.md`
- `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`
- `knowledge-base/engineering/architecture/decisions/ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md`
- `knowledge-base/engineering/architecture/decisions/ADR-029-rename-at-boundary-userid-pseudonymisation.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — generated, never hand-edited
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/session-state.md`

- `apps/web-platform/app/(dashboard)/dashboard/settings/services/page.tsx` — server-derived rollout/eligibility props — customer UI moved from PR B to PR D under CTO recommendation pending OD-01/OD-02
- `apps/web-platform/components/settings/settings-content.tsx` — customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/app/(dashboard)/dashboard/settings/page.tsx` — customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/components/settings/api-usage-section.tsx` — customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/app/(dashboard)/dashboard/settings/billing/page.tsx` — customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/test/api-usage-section.test.tsx` — customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved
- `apps/web-platform/test/components/settings/api-usage-breakdown.test.tsx` — customer UI consolidated in PR D pending OD-01/OD-02; backend routes and consumer census preserved

### D9 / D10-RQ / D10-IMP — Model 1 stages (CTO recommendation pending OD-03)

**D9 proposed artifact, not currently authorized:** only `knowledge-base/project/specs/feat-openrouter-hosted-opencode/model1-architecture.md` may be considered after separate D9 approval. D9 compares Connect customer organizations with ordinary workspaces and protected provisioning options, specifies recovery/custody qualification design, and produces fresh D10-RQ/D10-IMP estimates. No provisioning, credentials, customer data, implementation paths, or commercial qualification occurs.

**D10-RQ:** separately authorized minimal recovery qualification using only the exact authorized test organization/credential and synthetic content. Actual vendor-supported recovery proof is recorded only in `evidence/model1-recovery-qualification.md`; failure blocks D10-IMP.

**D10-IMP:** no implementation file list is authorized here. Paths and managed enablement are derived and estimated only after D9 approval, D10-RQ PASS, BYOK evidence/incident review, written commercial terms, Gate A, a separate production envelope, and explicit operator/CPO/CTO/CLO/CFO approval. Operator/CPO must decide whether recovery proof gates all implementation or only managed processing.

## Files to Create

New migration ordinals are provisional. A 2026-12-20 fresh 179-ref `refs/remotes/origin` probe found highest ordinal 206 and no 207–211 claim; recheck every pushed ref at the last rebase before naming files. Evidence artifacts are created only when genuine evidence exists, never as fabricated baseline content. Phase 0 documents belong to current PR #14403 and are excluded from the implementation-WBS path count. Strict-boot probe/suite paths use a future dedicated issue number NNNN only after the deferral triple test, actual deploy timestamp, credentials, and real dry run exist; no placeholder file is created.

### Phase 0 — Current planning PR #14403

- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/tasks.md` — generated after plan review from the finalized plan

- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/review-consolidation-2026-12-20.md` — new consolidated review, workflow, financial-claim, and reserved-decision record
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/vendor-confirmations/register.md` — new append-only live vendor register with UNVERIFIED cells and archived-predecessor link; no fabricated responses

### PR B — Flag-off synthetic qualification (CTO recommendation pending OD-01)

- `apps/web-platform/test/api-services-openrouter.test.ts`
- `apps/web-platform/server/opencode-model-config.ts`
- `apps/web-platform/test/opencode-model-config.test.ts`

- `apps/web-platform/server/opencode-inference-broker.ts` — deterministic network-free synthetic validation port and T37 composition-root shape only; production implementation is PR C
- `apps/web-platform/test/opencode-inference-broker.test.ts` — synthetic decoy validation, direct-validation denial, and no-fallback tests only
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/vendor-confirmations/letters/openrouter.md` — draft only; sending requires separate authorization and genuine recipient review

### PR C — Shared production contracts (HOLD)

- `apps/web-platform/server/opencode-inference-broker.ts` — T37 composition root for the same six exports only; contract/codec, sole client transport, and sidecar I/O remain in their registered modules
- `apps/web-platform/server/opencode-cap-ledger.ts`
- `apps/web-platform/supabase/migrations/208_opencode_request_cap_ledger.sql`
- `apps/web-platform/supabase/migrations/208_opencode_request_cap_ledger.down.sql`
- `apps/web-platform/supabase/verify/208_opencode_request_cap_ledger.sql`
- `apps/web-platform/test/supabase-migrations/208-opencode-request-cap-ledger.test.ts`
- `apps/web-platform/supabase/migrations/209_opencode_binding_provenance.sql`
- `apps/web-platform/supabase/migrations/209_opencode_binding_provenance.down.sql`
- `apps/web-platform/supabase/verify/209_opencode_binding_provenance.sql`
- `apps/web-platform/test/supabase-migrations/209-opencode-binding-provenance.test.ts`
- `apps/web-platform/test/opencode-inference-broker.test.ts` — six-export composition-root behavior, idempotency, read-back, and no-retry tests; contract/transport suites remain separate
- `apps/web-platform/test/opencode-cap-ledger.test.ts`
- `apps/web-platform/test/opencode-production-observability.test.ts`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/shared-sandbox-equivalent.md` — only after a genuine complete matrix and CTO record exist; never fabricate evidence

- `apps/web-platform/server/customer-authorization.ts` — moved from PR B to PR C under CTO recommendation pending OD-01
- `apps/web-platform/test/customer-authorization.test.ts` — moved from PR B to PR C under CTO recommendation pending OD-01
- `apps/web-platform/supabase/migrations/207_openrouter_api_key_provider.sql` — moved from PR B to PR C under CTO recommendation pending OD-01; W44 owns migration files/tests
- `apps/web-platform/supabase/migrations/207_openrouter_api_key_provider.down.sql` — moved from PR B to PR C under CTO recommendation pending OD-01; W44 owns migration files/tests
- `apps/web-platform/supabase/verify/207_openrouter_api_key_provider.sql` — moved from PR B to PR C under CTO recommendation pending OD-01; W44 owns migration files/tests
- `apps/web-platform/test/supabase-migrations/207-openrouter-api-key-provider.test.ts` — moved from PR B to PR C under CTO recommendation pending OD-01; W44 owns migration files/tests
- `apps/web-platform/app/api/services/candidates/route.ts` — new candidate route: no raw key and no client-authoritative tenant/version fields
- `apps/web-platform/server/opencode-broker-contract.ts` — new opencode.broker.v1 types/codec and canonical socket schemas
- `apps/web-platform/server/opencode-broker-client.ts` — new sole production broker client replacing direct BYOK default
- `apps/web-platform/server/opencode-broker-sidecar.ts` — new broker-only decryption and exact upstream I/O
- `apps/web-platform/server/opencode-credential-lifecycle.ts` — new versioned rotation/provider lifecycle and authoritative read-back
- `apps/web-platform/test/opencode-credential-lifecycle.test.ts` — new competing promotion/rollback/unknown-state and original-attempt tests
- `apps/web-platform/server/opencode-residency-policy.ts` — new versioned region/data-class policy writer/loader
- `apps/web-platform/test/opencode-residency-policy.test.ts` — new concurrent writer, stale-version, malformed/unknown, and two-tenant tests
- `apps/web-platform/server/opencode-telemetry-outbox.ts` — new host-local durable synchronous-fsync outbox with pre/post-dispatch ordering
- `apps/web-platform/server/opencode-telemetry-synthetic-writer.ts` — new W41 dedicated synthetic writer through real producer/outbox chain
- `apps/web-platform/app/api/internal/opencode-telemetry-synthetic/route.ts` — new W41 internal synthetic-writer route with dedicated credential
- `apps/web-platform/server/opencode-canonicalization.ts` — new closed-profile RFC 8785 + SHA-256 canonicalization and duplicate-key rejection
- `apps/web-platform/test/opencode-canonicalization.test.ts` — new cross-language canonicalization and malformed-input vectors
- `apps/web-platform/test/fixtures/opencode-canonicalization/` — new synthesized canonicalization vectors only; no real tenant data
- `apps/web-platform/app/api/admin/opencode-budget/route.ts` — new reviewed privileged versioned budget writer
- `apps/web-platform/app/api/admin/opencode-residency/route.ts` — new reviewed privileged versioned residency/data-class writer
- `apps/web-platform/supabase/migrations/210_opencode_credential_lifecycle.sql` — provisional migration 210 up: credential versions/leases/lifecycle events; reprobe before naming
- `apps/web-platform/supabase/migrations/210_opencode_credential_lifecycle.down.sql` — provisional migration 210 down with executable history/exposure refusal
- `apps/web-platform/supabase/verify/210_opencode_credential_lifecycle.sql` — provisional migration 210 verification
- `apps/web-platform/test/supabase-migrations/210-opencode-credential-lifecycle.test.ts` — provisional migration 210 rollout/rollback/RLS tests
- `apps/web-platform/supabase/migrations/211_opencode_residency_policy.sql` — provisional migration 211 up: residency policy/events; reprobe before naming
- `apps/web-platform/supabase/migrations/211_opencode_residency_policy.down.sql` — provisional migration 211 down with history/dependency refusal
- `apps/web-platform/supabase/verify/211_opencode_residency_policy.sql` — provisional migration 211 verification
- `apps/web-platform/test/supabase-migrations/211-opencode-residency-policy.test.ts` — provisional migration 211 writer/rollback/RLS tests
- `apps/web-platform/test/opencode-broker-contract.test.ts` — new broker version/digest/schema negotiation tests
- `apps/web-platform/test/opencode-broker-transport.test.ts` — new Unix-socket peer/capability/direct-BYOK census tests
- `apps/web-platform/test/opencode-usage-provenance.test.ts` — new operation-scoped idempotency and late/correction provenance tests
- `apps/web-platform/test/opencode-observability-op-contract.test.ts` — new closed static-op registry and err=null contract tests
- `apps/web-platform/test/opencode-cap-ledger-capacity.test.ts` — new measured concurrency/WAL/disk/fsync capacity tests
- `scripts/lib/test-affected-paths.sh` — register new broker/outbox/dead-man/quota/strict-boot classifiers
- `.github/workflows/infra-validation.yml` — register new infrastructure and observability suites
- `.github/workflows/scheduled-opencode-telemetry-deadman.yml` — new independent native-GitHub-Actions five-minute/manual dead-man workflow; not armed by plan
- `.github/workflows/scheduled-opencode-telemetry-quota.yml` — new continuing quota/utilization monitor workflow
- `.github/workflows/scheduled-opencode-strict-boot-verdict.yml` — new independent strict-boot verdict workflow; report-only never drains rotation
- `scripts/opencode-telemetry-deadman-writer.sh` — new W41 synthetic writer invoked with dedicated JWT
- `scripts/opencode-telemetry-deadman-reader.sh` — new independent reader with separate read-only credentials and local health read-back
- `scripts/opencode-telemetry-deadman-alert.sh` — new classified Resend verdict delivery using safe bearer transport pattern
- `scripts/opencode-telemetry-deadman.test.sh` — new total/partitioned outage matrix and mutations
- `scripts/opencode-telemetry-quota-monitor.sh` — new continuing read-only quota/utilization monitor
- `scripts/opencode-telemetry-quota-monitor.test.sh` — new quota threshold/429/drop/retention/route-failure mutations
- `knowledge-base/engineering/operations/runbooks/opencode-cap-reconciliation.md` — new cap transition/commit-failure reconciliation runbook
- `knowledge-base/engineering/operations/runbooks/opencode-telemetry-outbox.md` — new host-local outbox operations/retention/failure runbook
- `knowledge-base/engineering/operations/runbooks/opencode-telemetry-deadman.md` — new independent dead-man arming/outage/retirement runbook
- `knowledge-base/engineering/operations/runbooks/opencode-telemetry-quota.md` — new continuing quota/headroom runbook
- `knowledge-base/engineering/operations/runbooks/opencode-production-observability.md` — new layer-cited production failure-mode runbook
- `knowledge-base/engineering/operations/runbooks/opencode-capacity.md` — new measured capacity/fsync/WAL/disk runbook
- `knowledge-base/engineering/operations/runbooks/opencode-scratch-rehearsal.md` — new scratch-only replacement/rollback rehearsal runbook; not production proof
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/actuals.md` — new single append-only PR-specific actuals ledger; no effort duplicated in rollout matrix
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/rollout-matrix.md` — new sole canonical W44 migration/rollout evidence artifact
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/w41-outage-matrix.md` — new genuine W41 total/partitioned outage evidence only after execution
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/telemetry-quota.md` — new genuine expected-versus-live quota/headroom evidence only after measurement
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/strict-boot-verdict.md` — new genuine independent strict-boot evidence only after authorized deploy
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/w42-authorization.md` — new candidate/grant/boundary/withdrawal evidence linked to actuals §PR C

### PR D — OpenRouter production delta (unapproved)

- `knowledge-base/legal/data-processing-agreements/openrouter.md` and applicable customer instruments — exact paths determined by CLO; commit only genuine executed/written evidence
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/candidate-qualification.md` — genuine pinned-image model/task-basket and broker/egress evidence only
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/post-deploy-verification.md` — genuine canary/alert/CWV/post-deploy evidence only
- `scripts/followthroughs/openrouter-dpa-transition-14416.sh` — notify-only probe for dedicated tracker #14416
- `scripts/followthroughs/openrouter-dpa-transition-14416.test.sh` — never-0/never-1 and transition-window mutations

- `apps/web-platform/test/opencode-model-task-basket.test.ts` — new fixed-model task basket with exactly one upstream attempt per operation
- `knowledge-base/engineering/operations/runbooks/opencode-model-task-basket.md` — new versioned model task-basket runner/evidence runbook
- `scripts/followthroughs/openrouter-cwv-field-rum-14417.sh` — new issue-required tracker-named wrapper delegating to shared versioned CWV profile
- `scripts/followthroughs/openrouter-cwv-field-rum-14417.test.sh` — new wrapper suite for unified 0/1/2/3 exit matrix and bounded classified errors
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/offboarding-completion.md` — new genuine offboarding completion evidence only after execution

### D9 / D10-RQ / D10-IMP — Model 1 stages (CTO recommendation pending OD-03)

- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/model1-architecture.md` — D9-only Connect/control-plane architecture, complete implementation map, and fresh D10-RQ/D10-IMP estimates; no provisioning or commercial qualification
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/model1-recovery-qualification.md` — D10-RQ genuine separately authorized recovery evidence only; never fabricated and never produced in D9

**D10-IMP:** no implementation file list or numeric estimate is authorized here. Future paths are derived and reviewed only after D9 approval, D10-RQ PASS, BYOK evidence/incident review, written commercial terms, Gate A, a separate production envelope, and explicit operator/CPO/CTO/CLO/CFO approval. Strict-boot probe paths use a future dedicated issue number NNNN only after the deferral triple test, actual deploy timestamp, credentials, and dry run exist; `opencode-strict-boot-verdict-14404.sh` is withdrawn and no placeholder file is created.

## Open Code-Review Overlap

Checked **241 unique non-Phase-0 file-list census entries**, including conditional paths, against open `code-review` issue bodies on 2026-12-20 using `gh issue list --json` followed by standalone `jq --arg`. This is a raw census, not a baseline implementation count. **Nine unique open issues match across 14 issue-path rows**; none is folded into this plan. Issue states and bodies were re-read before disposition.

- `apps/web-platform/lib/types.ts`, `apps/web-platform/lib/ws-zod-schemas.ts`, `apps/web-platform/server/agent-runner.ts`, and `apps/web-platform/server/cc-dispatcher.ts` — **#3242, tool_use raw name field:** **Acknowledge.** Usage-provenance and legacy-census edits do not re-add raw tool names or alter `tool_use` emitters. The raw-name versus agent-only-channel threat model remains a dedicated decision.
- `apps/web-platform/server/ws-handler.ts`, `apps/web-platform/lib/ws-zod-schemas.ts`, and `apps/web-platform/lib/ws-client.ts` — **#3374, slot_reclaimed WS frame:** **Acknowledge.** This plan extends existing `usage_update` provenance and OpenCode lifecycle mapping; it does not add `slot_reclaimed`, wedge-state recovery, or a new frame family. That separate design remains open.
- `apps/web-platform/lib/ws-client.ts` — **#3280, history-fetch reducer refactor:** **Acknowledge.** Changes are limited to usage/status reduction and preserve history-fetch abort/resume behavior and the hook contract. The architectural reducer refactor remains open and is not smuggled into this feature.
- `apps/web-platform/server/cc-dispatcher.ts` — **#3243, decompose dispatcher into focused modules:** **Acknowledge.** This plan changes only usage/cost projection and consumer-census coverage; it does not decompose orchestration, SDK binding, bash gates, singletons, message maps, or test seams. The large architectural refactor remains open.
- `apps/web-platform/server/token-validators.ts` — **#9188, LinkedIn openid-only userinfo probe:** **Acknowledge.** OpenRouter validation uses the broker’s provider-specific exact endpoint and failure semantics, not LinkedIn’s retry or organizationalEntityAcls accept arm. The LinkedIn per-app decision remains open.
- `apps/web-platform/server/ws-handler.ts` — **#2191, clearSessionTimers/jitter/consecutive-failure close:** **Acknowledge.** This plan does not change subscription refresh timers, jitter, teardown, or failure-close semantics. Intersecting lifecycle edits must preserve those behaviors and keep the refactor separate.
- `apps/web-platform/test/agent-runner-tools.test.ts` — **#3454, expose pdf_metadata as an MCP tool:** **Acknowledge.** Test edits are limited to OpenRouter census coverage; no PDF metadata tool, schema, sandbox hook, or directive change is included.
- `.github/workflows/infra-validation.yml` — **#8735, notify-main-failure misses cancelled jobs:** **Acknowledge.** New suite registration does not alter `notify-main-failure` conditions or claim cancelled-job notification is fixed. Existing notification behavior must be preserved; any cancelled/operator-cancel distinction requires separate review.
- `.github/workflows/infra-validation.yml` — **#7942, unrun `*.mutation.sh` batteries:** **Acknowledge.** Registration edits do not enumerate those batteries, repair their unanchored summary parsing, or claim they run in a gate. The separate mutation-battery issue remains open.

The final map no longer edits `infra/server.tf` or `plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts`, so earlier #2197/#3216 hits are not current overlaps. Their existing mechanisms remain regression references only.

## User-Brand Impact

| Role / artifact | Silent or loud failure vector | User consequence and required control |
|---|---|---|
| **Planning approval and later implementation PRs** | **Silent workflow false-negative:** a later implementation PR inherits an incomplete user-impact baseline and ships one of the failures below while this planning PR is treated as approval. | Missing protections are normalized before a customer is exposed or charged. Every later PR must rerun its own production-effect and user-impact census; this plan’s review is not inherited approval (UI-01). |
| **BYOK `api_keys` token/ciphertext/`credentialId`/`credentialVersion`/`encryptionEnvelopeVersion`, workspace content, and Model 1 parent/management/inference/recovery keys** | **Silent:** cross-tenant key-row selection, validation before encryption, telemetry/crash residue, or wrong-purpose key leasing. **Loud:** a key appears in tools, `/proc`, files, argv, logs, transcripts, session DB, swap, or core artifacts. | One customer’s credential or content is disclosed to another tenant, prompt-injected code, logs, or an unapproved consumer. F02/F05/F06/N03, credential gauntlet, exact-image residue census, and D10-RQ recovery failure injection are blocking (UI-02). |
| **`agent_engine_runs.binding` route/model/endpoint/region/`dataClass` and actual `response.model`, `response.endpoint`, and `attempts`** | **Silent:** saved-account, discovery, default-model, Auto Router, retry/redirect, or stale-runtime-option substitution while the run appears successful. **Loud:** R3 mismatch refusal. | Customer content is processed by an unapproved model, endpoint, or region and billed under false provenance. F01/F04/F10 and TS3/TS7/TS12 require persisted-versus-actual identity and attempt-count matching with no fallback or alternate credential (UI-03). |
| **BYOK customer OpenRouter invoice, `opencode_usage_events.actual_cost`, and `opencode_cap_reservations.in_flight_estimated_exposure`; Model 1 founder-cap exposure separately** | **Silent:** dispatched work finishes or late usage arrives after “stop new requests” while copy implies maximum final spend or hides customer-paid overage. **Loud:** new requests are refused. | A design partner is surprised by overage, or Soleur absorbs spend never authorized. BYOK copy says exactly “stop new requests” and that the customer pays OpenRouter directly for **all usage, including dispatched/in-flight and late-reported usage and any resulting overage**. Expected settlement is distinguished from unauthorized new requests or hidden charges; Model 1 founder caps remain separate (UI-04/FIN-08). |
| **`api_keys.credentialVersion`/localStatus/providerStatus, `dependentRun.state`, and Settings/WS/chat connected/rotated/deleted/revoked/offboarding projections** | **Silent:** response loss, stale cache, partial rotation, or provider propagation causes success to be inferred from a request rather than authoritative read-back. **Loud:** local and provider statuses contradict each other. | A user trusts an inactive key, believes revocation/deletion completed, retries a duplicate operation, or assumes data is gone when it remains. Q07 and R2/R4 require independent local/provider/lease/effective-key `confirmed`/`partial`/`unknown` states; “active” or “unchanged” is used only when proven (UI-05/UX-03). |
| **`usageEvent.cost/tokens.provenance`, displayed `billing.amount`, and unreleased cap-reservation remainder** | **Silent:** missing, malformed, duplicated, or late NDJSON/WS metrics are defaulted or clamped to zero, unavailable values are summed as zero, or post-dispatch unknown actual releases exposure. **Loud:** a `$0` display is followed by an invoice. | The customer is told usage was free or fully settled when cost and exposure are unknown. F05/F08/T32 and TS5/TS9/R6 require per-metric provenance, `unavailable ≠ 0`, exposure retention, and new-request blocking (UI-06). |
| **`conversation.run` cancellation/erasure, `agent_engine_runs.binding`, `api_keys` ciphertext/metadata, backups, and cap reservations** | **Loud:** flag-off state, withdrawn grant, old/malformed/future binding, missing caller-workspace authorization, or destructive down migration refuses cancellation/erasure. **Silent:** in-flight work continues or ciphertext/backups remain while the UI implies closure. | One user cannot stop spending or erase workspace data and may remain exposed indefinitely. F02/F04/F16/Q09 and T30/T33 require a no-inference-grant requested/pending/confirmed/failed/unknown state machine with actual completion, failure/retry, in-flight settlement, retention/legal-hold, backup/residue expiry, and final read-back (UI-07/SF-05). |
| **Every R1–R6 refusal reason, focus target, keyboard exit, and recovery/support control** | **Loud:** a keyboard user is trapped in a dialog/disabled control or given no named exit. **Silent:** a screen reader does not announce the exact reason/status or focus returns to the wrong surface. | An accessible user cannot understand or escape a refusal, potentially submitting a key/content or abandoning cancellation/offboarding. N04/F14/Q08/TS14 require six concrete refusal flows, separately named controls, and independent keyboard/screen-reader verification; R2 subvariants, R3 Erase, R4 rollback/support, R5 cancel/erase/support, and R6 enabled budget review must be represented or explicitly blocked (UI-08/UX-04–UX-10). |
| **Support case/response commitment and offboarding across local ciphertext, provider key, issued leases, in-flight work, propagation, backups, and retention expiry** | **Silent:** an unapproved support owner/response target/template leaves incidents unowned, the five-business-day target is read as a guarantee, or failed/unknown provider deletion is reported complete. **Loud:** the customer cannot obtain help or complete offboarding. | A customer is stranded with continuing charges, a usable credential, or retained content and no truthful escalation path. Q12/W38/W40 require a CPO-approved owner, response target/template, clock/timezone, escalation cadence, and positive/negative offboarding read-back with retention evidence before customer production. Five business days is a target, not an SLA (UI-09/CPO-13). |
| **Managed-onboarding availability and the state of Soleur-paid keys, workspaces, Connect organizations, customer recharge, and customer content** | **Silent:** a D9 architecture, BYOK grant, or design artifact is interpreted as D10-RQ/D10-IMP approval, or “the customer does not manage keys” is represented as “no keys or rotation/revocation exist.” **Loud:** a managed action is refused without a truthful availability explanation. | A prospect believes managed execution is available or that no custodial keys exist, creating unauthorized-processing, recharge, and offboarding-expectation risk. F12 and the T40 matrix require explicit D9 design-only, separately authorized D10-RQ, and D10-IMP boundaries; BYOK evidence never starts Model 1 automatically. Frame 09 states non-approval and key lifecycle explicitly; frames 10–11 require BYOK/Model 1 relabeling or rewrite before approval (UI-10/UX-01/GTM-01). |

- **Brand-survival threshold:** `single-user incident`.
- **Threshold decision (challengeable):** a credential leak, residency violation, unapproved model/provider substitution, misleading financial/status claim, or inaccessible refusal can harm one customer completely; an `aggregate pattern` threshold would understate that concentrated blast radius.
- **Sign-off status:** CPO and `soleur:engineering:review:user-impact-reviewer` sign-off is **withheld** pending the expanded matrix, mechanical corrections, and reserved decisions OD-01–OD-13. The earlier conditional GO is not effective at this head; shared enablement is HOLD and customer BYOK/Model 1 are not approved. Both reviews must be rerun on the revised plan before `soleur:work` and again at implementation review.

## GDPR / Compliance Gate

The 2026-12-19 advisory pass is recorded at `knowledge-base/project/specs/feat-openrouter-hosted-opencode/gdpr-gate-2026-12-19.md`. **This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.** Important findings cover lawful-basis/retention metadata, erasure and caller authorization, current Chapter V instruments, server-side API authorization, lease/logout/offboarding behavior, customer notice/DPIA evidence, and synthesized fixtures. No Critical Art. 9 column-name match was found; regulated/HIPAA workspace content remains prohibited without separate review. CLO L1–L4 blocks remain controlling.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Plan phased OpenRouter onboarding for the hosted OpenCode sandbox." | Phase 0 / PR B–D and D9/D10-RQ/D10-IMP / all work packages | mapped — phase placement pending OD-01/OD-03 |
| 2 | "Phase 1 finishes shared OpenCode production enablement and adds one fixed-model customer-BYOK route." | PR C shared contracts and PR D BYOK delta | mapped — CTO recommendation pending OD-01 |
| 3 | "PR C adds Soleur-paid Model 1 managed execution with per-tenant keys, founder caps, and the required legal/vendor onboarding." | D9 architecture only; D10-RQ recovery qualification and D10-IMP implementation deferred pending fresh estimates and approvals | partial/deferred — no Model 1 implementation or commercial qualification is authorized in D9 |
| 4 | "One fixed OpenRouter model is explicitly selected; no provider marketplace or silent model substitution is introduced." | FR1 and no-fallback qualification | mapped |
| 5 | "Phase 1 reuses the existing encrypted key custody, tenant lease, credential deny census, egress resolver, and route-decision audit framework." | FR2–FR5 and Repo Research Map | mapped |
| 6 | "Synthetic prototype and provider-specific qualification evidence are recorded without real customer keys or data." | PR B–D / synthetic and real-sandbox evidence | mapped |
| 7 | "Customer-direct BYOK custody permission, customer authorization, routing/fallback, retention, and residency evidence are resolved before real keys." | FR6 and PR D legal/vendor track | mapped |
| 8 | "Shared OpenCode production prerequisites and the production observability/dispatch path are completed before customer enablement." | PR C / shared production residuals | mapped |
| 9 | "Phase 2 has a fresh engineering estimate and approved architecture for per-tenant Soleur-owned keys, founder caps, and credential delivery." | D9 / model1-architecture.md and fresh D10-RQ/D10-IMP estimates | partial/deferred — architecture and estimates are not approval; D10-RQ/D10-IMP require OD-03 and separate authorization |
| 10 | "Model 1 reseller/terms, current DPA, subprocessor, upstream-provider, residency, cap, and Gate A requirements are resolved before managed customer processing." | D10-IMP legal/vendor track, not D9 | partial/deferred — commercial qualification is excluded from D9 and remains blocked |
| 11 | "I meant the engineering/integration work" | Effort and Schedule Reconciliation | mapped |
| 12 | "Isn't the scope of BYOK already done for Claude Code, Codex and OpenCode already? why do we need additional work on secure key custody, credential-delivery testing, egress controls, legal/register review, observability," | Repo Research Map and Cut List | mapped |
| 13 | "Phase both" | Implementation Phases and PR boundaries | mapped |
| 14 | "Mistral 5 Flash (Recommended)" | FR1 candidate model and compatibility gate | mapped |
| 15 | "Approve and continue (Recommended)" | FR9 and Visual Design | mapped |
| 16 | "New doc + cross-reference (Recommended)" | Phase 0 learning and cross-references | mapped |
| 17 | "Continue to plan (Recommended)" | Current plan and Research Insights | mapped |
| 18 | "Skip definition edits" | Phase 0 routing outcome | mapped |
| 19 | "No, continue (Recommended)" | Phase 0 constitution outcome | mapped |
| 20 | "Skip both (Recommended)" | Phase 0 deviation outcome | mapped |
| 21 | "Proceed (Recommended)" | Phase 0 consolidation | mapped |
| 22 | "Accept (Recommended)" | Consolidated component and README updates | mapped |
| 23 | "3 partners / 30 days (Recommended)" | BYOK exception charter cohort and duration | mapped — conditional only; production remains blocked |
| 24 | "Customer pays all usage (Recommended)" | BYOK commercial treatment, cap, and overage allocation | mapped — customer-direct payment including in-flight/late usage; CFO review pending |
| 25 | "Existing support / 5 days (Recommended)" | Support channels and offboarding target | mapped — existing Segment B channels, no new SLA; five-business-day target |
| 26 | "Value-focused UI + notices (Recommended)" | Provider/model visibility and required factual notices | mapped — no marketplace or silent dynamic substitution; CPO ratification pending |
| 27 | "CPO owner / high (Recommended)" | Soft-freeze exception owner and priority | mapped — CPO accountable owner, CTO technical co-owner, high priority; roadmap edit outside plan |
| 28 | "Evidence + new approval (Recommended)" | Model 1 start trigger | mapped — BYOK evidence never starts Model 1 automatically |
| 29 | "$0 for now (Recommended)" | External-counsel budget | mapped — US$0 for now, separate from token pricing; custom terms may remain blocked |
| 30 | "Keep current phased plan (Recommended)" | Reaffirmed phased scope | mapped — fixed-model synthetic/shared/BYOK first, then separately approved Model 1 |
| 31 | "No check" | Founder-stated check | mapped — verification returned NO-BLOCK; no founder_check block recorded |
| 32 | "I believe Opencode openrouter should probably be our default routing engine, not claude code" | Future direction challenge T19 | future-challenge only — operator later kept the current phased plan |
| 33 | "I think Soleur should pay OpenRouter and customer pays Soleur only so we can add a usage fee" | Future commercial challenge T20 | future-challenge only — current BYOK remains customer-direct; managed version is blocked by CLO L4 |
| 34 | "I would go with invisible everywhere so we have our customers focus on the business value proposition rather than technical details of which model is being used. In addition, we might use different providers and models depending on the department or/and various parts of the workflow" | Future visibility/routing challenge T21 | future-challenge only — operator chose value-focused UI with required notices and fixed-model phases; dynamic routing needs a new plan |

### Plan-Item Provenance

| Path | Ask mapping | Status / justification |
|---|---|---|
| `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/01-flag-off-legal-hold.png` | asks 15, 17–18 | inferred — justification: committed R1 flag-off/legal-hold design evidence; original baseline preserved |
| `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/02-connect-authorization-hold.png` | asks 15, 17–18 | inferred — justification: committed customer custody/authorization design evidence; CLO wording and disabled state preserved |
| `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/03-rotation-fixed-route-holding.png` | asks 15, 17–18 | inferred — justification: committed fixed-route rotation holding design evidence |
| `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/04-refusal-2-replacement-key-rejected.png` | asks 15, 17–18 | inferred — justification: committed R2 replacement-key rejection evidence with prior state preserved |
| `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/05-refusal-3-route-binding-mismatch.png` | asks 15, 17–18 | inferred — justification: committed R3 model/config/endpoint mismatch evidence with no fallback |
| `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/06-local-deletion-confirmation.png` | asks 15, 17–18 | inferred — justification: committed local-deletion confirmation and focus-trap interaction evidence |
| `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/07-refusal-4-lifecycle-operation-failure.png` | asks 15, 17–18 | inferred — justification: committed R4 lifecycle operation failure evidence with independent local/provider states |
| `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/08-refusal-5-telemetry-sink-failure.png` | asks 15, 17–18 | inferred — justification: committed R5 telemetry/sink failure evidence with independent alert path |
| `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/09-managed-model-1-unavailable.png` | asks 15, 17–18 | inferred — justification: historical non-normative managed-unavailable evidence with CLO L4 wording |
| `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/10-atomic-budget-reservation.png` | asks 15, 17–18 | inferred — justification: committed atomic budget reservation and exposure design evidence |
| `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/11-refusal-6-cap-reached.png` | asks 15, 17–18 | inferred — justification: committed R6 cap-reached evidence with stop-new-request and in-flight/late-usage disclosure |
| `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-2026-12-18.pen` | asks 15, 17–18 | inferred — justification: approved UI direction plus required design-delta/accessibility gate |
| `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md` | asks 15, 17–18 | inferred — justification: approved UI direction plus required design-delta/accessibility gate |
| `knowledge-base/project/brainstorms/2026-12-18-openrouter-hosted-opencode-brainstorm.md` | asks 1–22 | inferred — justification: current planning artifact required by the selected plan workflow |
| `knowledge-base/project/learnings/workflow-issues/2026-12-18-estimate-scope-double-count-hosted-opencode.md` | asks 1–22, especially 16 | asked — operator explicitly selected “New doc + cross-reference” for the estimate-scope learning |
| `knowledge-base/project/plans/2026-12-18-feat-openrouter-onboarding-for-hosted-opencode-plan.md` | asks 1–22 | inferred — justification: current planning artifact required by the selected plan workflow |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/architecture-review-2026-12-20.md` | asks 1–3, 6–8, 11–12 | inferred — justification: architecture review findings and CTO T26–T35 ruling input preserved separately from the canonical decision table |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/byok-exception-charter.md` | asks 1–3, 11–14, 23–34 | asked — operator explicitly approved conditional cohort/duration/commercial/cap/support/visibility/roadmap/Model 1/counsel terms in asks 23–30; earlier challenges in asks 32–34 remain future scope only |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/decision-challenges.md` | asks 11–12, 17 | inferred — justification: technical-ruling recording contract requires the challenges artifact |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/gdpr-gate-2026-12-19.md` | asks 6–8, 10 | inferred — justification: mandatory regulated-data plan gate |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/review-consolidation-2026-12-20.md` | asks 1–34 | asked — consolidated review, complete workflow/financial-claim censuses, and reserved decisions OD-01–OD-13 required by plan review |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/session-state.md` | asks 1–2, 11–13, 16–17 | asked |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md` | asks 1–2, 11–13, 16–17 | asked |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/tasks.md` | asks 1–22 | inferred — justification: post-review task breakdown required by the plan workflow; generated only after review decisions are applied |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/vendor-confirmations/register.md` | asks 1–22 | inferred — justification: CTO DX-08 requires a live append-only vendor register; archived predecessor is read-only and no response is fabricated |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/wbs-estimate.md` | asks 1–3, 11–12 | inferred — justification: CTO T25 requires owner-per-work-package bottom-up estimation with shared suites counted once and separate review/compliance/waiting buckets |
| `apps/web-platform/Dockerfile` | asks 1–2, 14 | inferred — justification: conditional binary/package pin surface required only if later approved |
| `apps/web-platform/app/api/services/route.ts` | asks 2, 4–6, 8 | inferred — justification: server-side write boundary required before provider registration |
| `apps/web-platform/lib/feature-flags/server.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/lib/types.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-reviewed-definitions.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-env.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-runner-sandbox-config.ts` | asks 4–6, 8 | inferred — justification: CTO T1 dedicated legacy exclusion with independent deny census |
| `apps/web-platform/server/agent-runner.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-egress-evidence.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-route-config.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/providers.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/token-validators.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/test/agent-env.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-runner-byok-migration.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-runner-query-options.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-runner-tools.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-sandbox-credential-deny.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/api-services-openrouter.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/feature-flags-debug-mode.test.ts` | asks 2, 4–6, 8 | inferred — justification: conditional only if flag mapping changes; forged `/api/services` behavior is tested in `api-services-openrouter.test.ts`, not duplicated here |
| `apps/web-platform/test/opencode-binary-pin.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-code-adapter.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-credential-gauntlet.test.ts` | asks 2–3, 5–6, 8, 11–12 | asked — existing gauntlet hosts synthetic and CTO T4 real-sandbox/in-surface arms; a separate file is created only for a documented runner limitation |
| `apps/web-platform/test/opencode-credential-provider.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-launcher.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-route-config.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-web-runtime.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/providers.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/sandbox-credential-deny-argv.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/server/settings-agent-engine-opencode-eligibility.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/server/settings-agent-engine-route.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/token-validators.test.ts` | asks 5–6, 8, 11–12 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md` | asks 1–2, 6, 8 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md` | asks 1–2, 6, 8 | asked |
| `knowledge-base/engineering/architecture/diagrams/c4-model.md` | asks 1–2, 6, 8 | asked |
| `knowledge-base/engineering/architecture/diagrams/model.c4` | asks 1–2, 6, 8 | asked |
| `knowledge-base/engineering/architecture/diagrams/model.likec4.json` | asks 1–2, 6, 8 | inferred — justification: generated C4/NFR maintenance is required by the architecture gate for the new external link |
| `knowledge-base/engineering/architecture/diagrams/views.c4` | asks 1–2, 6, 8 | asked |
| `knowledge-base/project/README.md` | ask 22 | asked |
| `knowledge-base/project/components/web-platform.md` | ask 22 | asked |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/vendor-confirmations/letters/openrouter.md` | asks 1–2, 4–6, 8, 11–12, 14 | inferred — justification: consolidated review ruling and exact phase/evidence boundary |
| `.github/workflows/apply-web-platform-infra.yml` | asks 6, 8, 11–12 | inferred — justification: CTO T23 strict post-apply replacement identity/readiness proof loop; current best-effort trail is insufficient |
| `.github/workflows/infra-validation.yml` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated review ruling and exact phase/evidence boundary |
| `.github/workflows/scheduled-opencode-strict-boot-verdict.yml` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; W45/Q05C requires dedicated issue, deferral triple test, actual deploy timestamp, read-only credentials, probe/mutations, and real dry run; report-only never drains rotation |
| `.github/workflows/scheduled-opencode-telemetry-deadman.yml` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `.github/workflows/scheduled-opencode-telemetry-quota.yml` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `apps/web-platform/app/api/admin/opencode-budget/route.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/app/api/admin/opencode-residency/route.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO DIG-10/CSR-04 authoritative versioned residency/data-class store, privileged writer, and UNKNOWN fail-closed behavior |
| `apps/web-platform/app/api/dashboard/settings/agent-engine/route.ts` | asks 4–6, 15 | asked |
| `apps/web-platform/app/api/internal/opencode-telemetry-synthetic/route.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `apps/web-platform/app/api/services/candidates/route.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/infra/cron-egress-firewall.test.sh` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/infra/cron-egress-postapply-assert.sh` | asks 6, 8, 11–12 | inferred — justification: IaC T23 strict post-replacement positive/negative proof |
| `apps/web-platform/infra/fresh-boot-parity.test.sh` | asks 6, 8, 11–12 | inferred — justification: IaC T23 coherent-image bootstrap assertion coverage |
| `apps/web-platform/infra/sentry/cron-monitors.tf` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated review ruling and exact phase/evidence boundary |
| `apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh` | asks 6, 8, 11–12 | inferred — justification: CTO T23 strict caller wiring and boot-proof coverage |
| `apps/web-platform/infra/soleur-host-bootstrap.sh` | asks 6, 8, 11–12 | inferred — justification: IaC T23 installed-versus-seed SHA/mode/ownership proof for immutable replacement |
| `apps/web-platform/infra/suite-durations.tsv` | asks 6, 8, 11–12 | inferred — justification: COO/file-census running-web-2 delivery gap and existing IaC gate |
| `apps/web-platform/infra/suite-shard-legs.tsv` | asks 6, 8, 11–12 | inferred — justification: COO/file-census running-web-2 delivery gap and existing IaC gate |
| `apps/web-platform/infra/uptime-alerts.tf` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated review ruling and exact phase/evidence boundary |
| `apps/web-platform/infra/vector.toml` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh` | asks 6, 8, 11–12 | inferred — justification: IaC T23 non-vacuous birth-coverage mutation proof |
| `apps/web-platform/infra/web-host-provisioner-parity.test.sh` | asks 6, 8, 11–12 | inferred — justification: COO/file-census running-web-2 delivery gap and existing IaC gate |
| `apps/web-platform/lib/ws-client.ts` | asks 4–8, 15 | inferred — justification: CTO T6/T27/T32/T34 status, explicit-data-class, versioned-usage, and independent-telemetry contracts plus approved UI flow requirements |
| `apps/web-platform/lib/ws-zod-schemas.ts` | asks 4–8, 15 | inferred — justification: CTO T6/T27/T32/T34 status, explicit-data-class, versioned-usage, and independent-telemetry contracts plus approved UI flow requirements |
| `apps/web-platform/server/agent-engine-adapter-factory.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-contract.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/server/agent-engine-data-egress-policy.ts` | asks 4–6, 8 | inferred — justification: conditional only on a measured egress-policy gap; existing route/evidence mechanisms are reused first |
| `apps/web-platform/server/agent-engine-dispatch.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-observability.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-persistence.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-registry.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-route-guard.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/api-usage.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T26–T32/T37–T39 sole-broker, cap-ledger, usage, and binding contracts |
| `apps/web-platform/server/auto-sync-trigger.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/cc-dispatcher.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/server/cost-writer.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/customer-authorization.ts` | asks 2, 4–8, 11 | inferred — justification: CTO T36 server-issued customer authorization grant, enforcement, and withdrawal contract; CTO CPO-04 recommends PR C placement pending OD-01 and W44 migration-file ownership |
| `apps/web-platform/server/index.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/server/inngest/functions/agent-on-spawn-requested.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/server/opencode-broker-client.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO DX-04/SEC-01 authoritative opencode.broker.v1 Unix-socket contract and broker-only validation/decryption |
| `apps/web-platform/server/opencode-broker-contract.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO DX-04/SEC-01 authoritative opencode.broker.v1 Unix-socket contract and broker-only validation/decryption |
| `apps/web-platform/server/opencode-broker-sidecar.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO DX-04/SEC-01 authoritative opencode.broker.v1 Unix-socket contract and broker-only validation/decryption |
| `apps/web-platform/server/opencode-canonicalization.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO DIG-07 closed-profile RFC 8785 + SHA-256 canonicalization with duplicate-key rejection before JSONB |
| `apps/web-platform/server/opencode-code-adapter.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-conversation-dispatch.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-credential-lifecycle.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO SEC-06/DIG-02 versioned credential lifecycle, distinct credentialVersion/encryptionEnvelopeVersion, and safe bounded rollback |
| `apps/web-platform/server/opencode-credential-provider.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-launcher.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-model-config.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/server/opencode-residency-policy.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO DIG-10/CSR-04 authoritative versioned residency/data-class store, privileged writer, and UNKNOWN fail-closed behavior |
| `apps/web-platform/server/opencode-routine-dispatch.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-sandbox.ts` | asks 4–6, 8 | inferred — justification: conditional only on a measured sandbox code gap; existing gauntlet and strict reader mechanisms are reused first |
| `apps/web-platform/server/opencode-telemetry-outbox.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `apps/web-platform/server/opencode-telemetry-synthetic-writer.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `apps/web-platform/server/opencode-web-runtime.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/server/routines/run-routine.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/support-conversation.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/userid-pseudonymize.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/ws-handler.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/supabase/migrations/207_openrouter_api_key_provider.down.sql` | asks 1–2, 4–6, 8, 11–12, 14 | asked; CTO CPO-04 recommends PR C placement pending OD-01 and W44 migration-file ownership |
| `apps/web-platform/supabase/migrations/207_openrouter_api_key_provider.sql` | asks 1–2, 4–6, 8, 11–12, 14 | asked; CTO CPO-04 recommends PR C placement pending OD-01 and W44 migration-file ownership |
| `apps/web-platform/supabase/migrations/208_opencode_request_cap_ledger.down.sql` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T26–T32/T37–T39 sole-broker, cap-ledger, usage, and binding contracts |
| `apps/web-platform/supabase/migrations/208_opencode_request_cap_ledger.sql` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T26–T32/T37–T39 sole-broker, cap-ledger, usage, and binding contracts |
| `apps/web-platform/supabase/migrations/209_opencode_binding_provenance.down.sql` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/supabase/migrations/209_opencode_binding_provenance.sql` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/supabase/migrations/210_opencode_credential_lifecycle.down.sql` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; provisional ordinal pending last-rebase probe; W44 owns migration files/tests and semantic owner remains separate |
| `apps/web-platform/supabase/migrations/210_opencode_credential_lifecycle.sql` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; provisional ordinal pending last-rebase probe; W44 owns migration files/tests and semantic owner remains separate |
| `apps/web-platform/supabase/migrations/211_opencode_residency_policy.down.sql` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; provisional ordinal pending last-rebase probe; W44 owns migration files/tests and semantic owner remains separate |
| `apps/web-platform/supabase/migrations/211_opencode_residency_policy.sql` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; provisional ordinal pending last-rebase probe; W44 owns migration files/tests and semantic owner remains separate |
| `apps/web-platform/supabase/verify/207_openrouter_api_key_provider.sql` | asks 1–2, 4–6, 8, 11–12, 14 | asked; CTO CPO-04 recommends PR C placement pending OD-01 and W44 migration-file ownership |
| `apps/web-platform/supabase/verify/208_opencode_request_cap_ledger.sql` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T26–T32/T37–T39 sole-broker, cap-ledger, usage, and binding contracts |
| `apps/web-platform/supabase/verify/209_opencode_binding_provenance.sql` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/supabase/verify/210_opencode_credential_lifecycle.sql` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; provisional ordinal pending last-rebase probe; W44 owns migration files/tests and semantic owner remains separate |
| `apps/web-platform/supabase/verify/211_opencode_residency_policy.sql` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; provisional ordinal pending last-rebase probe; W44 owns migration files/tests and semantic owner remains separate |
| `apps/web-platform/test/agent-engine-adapter-factory.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-engine-dispatch.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-engine-observability.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-engine-persistence.test.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/test/agent-engine-registry.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/api-usage-parity.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/api-usage.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/cc-dispatcher-cost.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/cc-dispatcher.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/customer-authorization.test.ts` | asks 2, 4–8, 11 | inferred — justification: CTO T36 grant scope, direct-RPC/forged-checkbox, idempotency, withdrawal, and in-flight tests; CTO CPO-04 recommends PR C placement pending OD-01 and W44 migration-file ownership |
| `apps/web-platform/test/fixtures/opencode-canonicalization/` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO DIG-07 closed-profile RFC 8785 + SHA-256 canonicalization with duplicate-key rejection before JSONB |
| `apps/web-platform/test/infra/vector-pii-scrub.test.sh` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `apps/web-platform/test/opencode-broker-contract.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO DX-04/SEC-01 authoritative opencode.broker.v1 Unix-socket contract and broker-only validation/decryption |
| `apps/web-platform/test/opencode-broker-transport.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO DX-04/SEC-01 authoritative opencode.broker.v1 Unix-socket contract and broker-only validation/decryption |
| `apps/web-platform/test/opencode-canonicalization.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO DIG-07 closed-profile RFC 8785 + SHA-256 canonicalization with duplicate-key rejection before JSONB |
| `apps/web-platform/test/opencode-cap-ledger-capacity.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/opencode-conversation-dispatch.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-credential-lifecycle.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO SEC-06/DIG-02 versioned credential lifecycle, distinct credentialVersion/encryptionEnvelopeVersion, and safe bounded rollback |
| `apps/web-platform/test/opencode-model-config.test.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/test/opencode-observability-op-contract.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/opencode-production-observability.test.ts` | asks 4–8, 15 | inferred — justification: CTO T6/T27/T32/T34 status, explicit-data-class, versioned-usage, and independent-telemetry contracts plus approved UI flow requirements |
| `apps/web-platform/test/opencode-production-seams.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-residency-policy.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO DIG-10/CSR-04 authoritative versioned residency/data-class store, privileged writer, and UNKNOWN fail-closed behavior |
| `apps/web-platform/test/opencode-routine-dispatch.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-usage-provenance.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/sentry-byok-cap-alert-op-contract.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/server/api-usage-workflow-rollup.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/server/api-usage.tenant-isolation.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/server/byok-cost-attribution.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/server/byok-delegation.atomicity.tenant-isolation.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/server/cost-writer-leader-marker.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/server/cost-writer-unpriced.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/server/cost-writer.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/server/inngest/agent-on-spawn-requested-leader-loop.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/supabase-migrations/207-openrouter-api-key-provider.test.ts` | asks 5–6, 8, 11–12 | asked; CTO CPO-04 recommends PR C placement pending OD-01 and W44 migration-file ownership |
| `apps/web-platform/test/supabase-migrations/208-opencode-request-cap-ledger.test.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T26–T32/T37–T39 sole-broker, cap-ledger, usage, and binding contracts |
| `apps/web-platform/test/supabase-migrations/209-opencode-binding-provenance.test.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 binding-provenance migration and regression coverage |
| `apps/web-platform/test/supabase-migrations/210-opencode-credential-lifecycle.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; provisional ordinal pending last-rebase probe; W44 owns migration files/tests and semantic owner remains separate |
| `apps/web-platform/test/supabase-migrations/211-opencode-residency-policy.test.ts` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; provisional ordinal pending last-rebase probe; W44 owns migration files/tests and semantic owner remains separate |
| `apps/web-platform/test/ws-streaming-state.test.ts` | asks 4–8, 15 | inferred — justification: CTO T6/T27/T32/T34 status, explicit-data-class, versioned-usage, and independent-telemetry contracts plus approved UI flow requirements |
| `apps/web-platform/test/ws-usage-update.test.ts` | asks 4–8, 15 | inferred — justification: CTO T6/T27/T32/T34 status, explicit-data-class, versioned-usage, and independent-telemetry contracts plus approved UI flow requirements |
| `knowledge-base/engineering/architecture/decisions/ADR-029-rename-at-boundary-userid-pseudonymisation.md` | asks 1–2, 6, 8 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-030-multi-tenant-deploy-substrate.md` | asks 3, 9–10 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-041-byok-cap-enforcement-model.md` | asks 3, 9–10 | asked |
| `knowledge-base/engineering/architecture/nfr-register.md` | asks 1–2, 6, 8 | inferred — justification: NFR register is maintained manually alongside generated C4 output for the new external link; it is not a generated file |
| `knowledge-base/engineering/operations/runbooks/cron-egress-blocked.md` | asks 6, 8, 11–12 | inferred — justification: COO/file-census running-web-2 delivery gap and existing IaC gate |
| `knowledge-base/engineering/operations/runbooks/opencode-cap-reconciliation.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; create only when genuine evidence exists; planned artifact is not proof and no baseline content is fabricated |
| `knowledge-base/engineering/operations/runbooks/opencode-capacity.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; create only when genuine evidence exists; planned artifact is not proof and no baseline content is fabricated |
| `knowledge-base/engineering/operations/runbooks/opencode-production-observability.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; create only when genuine evidence exists; planned artifact is not proof and no baseline content is fabricated |
| `knowledge-base/engineering/operations/runbooks/opencode-scratch-rehearsal.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; create only when genuine evidence exists; planned artifact is not proof and no baseline content is fabricated |
| `knowledge-base/engineering/operations/runbooks/opencode-telemetry-deadman.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `knowledge-base/engineering/operations/runbooks/opencode-telemetry-outbox.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `knowledge-base/engineering/operations/runbooks/opencode-telemetry-quota.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/actuals.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; create only when genuine evidence exists; planned artifact is not proof and no baseline content is fabricated |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/rollout-matrix.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; create only when genuine evidence exists; planned artifact is not proof and no baseline content is fabricated |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/shared-sandbox-equivalent.md` | asks 6–10 | inferred — justification: CTO/CLO qualification and post-deploy evidence gate; genuine evidence only |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/strict-boot-verdict.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; W45/Q05C requires dedicated issue, deferral triple test, actual deploy timestamp, read-only credentials, probe/mutations, and real dry run; report-only never drains rotation |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/telemetry-quota.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; create only when genuine evidence exists; planned artifact is not proof and no baseline content is fabricated |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/w41-outage-matrix.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; create only when genuine evidence exists; planned artifact is not proof and no baseline content is fabricated |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/w42-authorization.md` | asks 1–3, 6–8, 11–12, 14–15 | conditional — not baseline; create only when genuine evidence exists; planned artifact is not proof and no baseline content is fabricated |
| `scripts/encryption-posture-ledger.json` | asks 6–8, 11–12 | inferred — justification: mandatory encryption-posture ledger resolution for the new broker connection and cap/provenance processing evidence |
| `scripts/lib/test-affected-paths.sh` | asks 6, 8, 11–12 | inferred — justification: COO/file-census running-web-2 delivery gap and existing IaC gate |
| `scripts/opencode-telemetry-deadman-alert.sh` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `scripts/opencode-telemetry-deadman-reader.sh` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `scripts/opencode-telemetry-deadman-writer.sh` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `scripts/opencode-telemetry-deadman.test.sh` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `scripts/opencode-telemetry-quota-monitor.sh` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `scripts/opencode-telemetry-quota-monitor.test.sh` | asks 1–3, 6–8, 11–12, 14–15 | inferred — justification: CTO CSR-07/OBS-02/T41/OBS-05 host-local outbox, independent outage detection, and continuing quota evidence |
| `apps/web-platform/app/(dashboard)/dashboard/settings/billing/page.tsx` | asks 1–3, 6–8, 11–12, 14–15, 17–18 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/app/(dashboard)/dashboard/settings/page.tsx` | asks 4–8, 15 | inferred — justification: CTO T6/T27/T32/T34 status, explicit-data-class, versioned-usage, and independent-telemetry contracts plus approved UI flow requirements |
| `apps/web-platform/app/(dashboard)/dashboard/settings/services/page.tsx` | asks 4–6, 15 | asked |
| `apps/web-platform/components/chat/chat-surface.tsx` | asks 4–8, 15 | inferred — justification: CTO T6/T27/T32/T34 status, explicit-data-class, versioned-usage, and independent-telemetry contracts plus approved UI flow requirements |
| `apps/web-platform/components/chat/message-bubble.tsx` | asks 4–8, 15 | inferred — justification: CTO T6/T27/T32/T34 status, explicit-data-class, versioned-usage, and independent-telemetry contracts plus approved UI flow requirements |
| `apps/web-platform/components/chat/status-indicator.tsx` | asks 4–8, 15 | inferred — justification: CTO T6/T27/T32/T34 status, explicit-data-class, versioned-usage, and independent-telemetry contracts plus approved UI flow requirements |
| `apps/web-platform/components/settings/agent-engine-settings.tsx` | asks 4–6, 15 | asked |
| `apps/web-platform/components/settings/api-usage-section.tsx` | asks 1–3, 6–8, 11–12, 14–15, 17–18 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/components/settings/connected-services-content.tsx` | asks 4–6, 15 | asked; customer UI consolidated in PR D pending OD-01/OD-02 |
| `apps/web-platform/components/settings/settings-content.tsx` | asks 4–8, 15 | inferred — justification: CTO T6/T27/T32/T34 status, explicit-data-class, versioned-usage, and independent-telemetry contracts plus approved UI flow requirements |
| `apps/web-platform/infra/cron-egress-allowlist.txt` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/infra/cron-egress-enforce-probe.sh` | asks 6, 8, 11–12 | inferred — justification: existing strict probe is reference-only in PR C; PR D adapts only provider endpoint expectations |
| `apps/web-platform/infra/cron-egress-enforce-probe.test.sh` | asks 6, 8, 11–12 | inferred — justification: existing probe-pair suite is reference-only in PR C; PR D adds provider-specific mutations |
| `apps/web-platform/server/opencode-cap-ledger.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T26–T32/T37–T39 sole-broker, cap-ledger, usage, and binding contracts |
| `apps/web-platform/server/opencode-inference-broker.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T26–T32/T37–T39 sole-broker, cap-ledger, usage, and binding contracts |
| `apps/web-platform/test/agent-engine-settings.test.tsx` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/api-usage-section.test.tsx` | asks 1–3, 6–8, 11–12, 14–15, 17–18 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/components/settings/api-usage-breakdown.test.tsx` | asks 1–3, 6–8, 11–12, 14–15, 17–18 | inferred — justification: consolidated CTO/security/data/observability contracts and complete consumer/evidence census with legacy parity |
| `apps/web-platform/test/components/settings/connected-services-content.test.tsx` | asks 4–6, 15 | asked; customer UI consolidated in PR D pending OD-01/OD-02 |
| `apps/web-platform/test/opencode-cap-ledger.test.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T26–T32/T37–T39 sole-broker, cap-ledger, usage, and binding contracts |
| `apps/web-platform/test/opencode-inference-broker.test.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T26–T32/T37–T39 sole-broker, cap-ledger, usage, and binding contracts |
| `apps/web-platform/test/opencode-model-task-basket.test.ts` | asks 1–3, 6–8, 11–12, 14–15, 17–18 | inferred — justification: CTO T8/SEC-08 fixed-model measured task basket with exactly one upstream attempt per operation |
| `apps/web-platform/test/web-egress.test.ts` | asks 5–6, 8, 11–12 | asked |
| `docs/legal/acceptable-use-policy.md` | asks 7, 10 | asked |
| `docs/legal/data-protection-disclosure.md` | asks 7, 10 | asked |
| `docs/legal/gdpr-policy.md` | asks 7, 10 | asked |
| `docs/legal/privacy-policy.md` | asks 7, 10 | asked |
| `docs/legal/sub-processors.md` | asks 7, 10 | asked |
| `docs/legal/terms-and-conditions.md` | asks 7, 10 | asked |
| `knowledge-base/engineering/operations/runbooks/opencode-model-task-basket.md` | asks 1–3, 6–8, 11–12, 14–15, 17–18 | conditional — not baseline; inferred — justification: CTO T8/SEC-08 fixed-model measured task basket with exactly one upstream attempt per operation |
| `knowledge-base/finance/cost-model.md` | asks 3, 9–11 | asked |
| `knowledge-base/legal/article-30-2-register.md` | asks 7, 10 | asked |
| `knowledge-base/legal/article-30-register.md` | asks 7, 10 | asked |
| `knowledge-base/legal/compliance-posture.md` | asks 7, 10 | asked |
| `knowledge-base/legal/customer-dpa-register.md` | asks 7, 10 | asked |
| `knowledge-base/legal/data-processing-agreement-template.md` | asks 7, 10 | asked |
| `knowledge-base/legal/data-processing-agreements/openrouter.md` | asks 3, 9–10 | asked |
| `knowledge-base/legal/segment-b-design-partner-agreement-draft.md` | asks 3, 9–10 | asked |
| `knowledge-base/legal/tenant-dpa-register.md` | asks 7, 10 | asked |
| `knowledge-base/product/pricing-strategy.md` | asks 3, 9–11 | asked |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/candidate-qualification.md` | asks 6–10 | inferred — justification: CTO/CLO qualification and post-deploy evidence gate; genuine evidence only |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/offboarding-completion.md` | asks 1–3, 6–8, 11–12, 14–15, 17–18 | conditional — not baseline; create only when genuine evidence exists; planned artifact is not proof and no baseline content is fabricated |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/post-deploy-verification.md` | asks 6–10 | inferred — justification: CTO/CLO qualification and post-deploy evidence gate; genuine evidence only |
| `plugins/soleur/docs/pages/legal/acceptable-use-policy.md` | asks 7, 10 | asked |
| `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` | asks 7, 10 | asked |
| `plugins/soleur/docs/pages/legal/gdpr-policy.md` | asks 7, 10 | asked |
| `plugins/soleur/docs/pages/legal/privacy-policy.md` | asks 7, 10 | asked |
| `plugins/soleur/docs/pages/legal/sub-processors.md` | asks 7, 10 | asked |
| `plugins/soleur/docs/pages/legal/terms-and-conditions.md` | asks 7, 10 | asked |
| `scripts/followthroughs/cwv-field-rum-9178.sh` | asks 6, 8, 15 | inferred — justification: existing field-CWV probe is generalized for dedicated tracker #14417 rather than duplicated |
| `scripts/followthroughs/cwv-field-rum-9178.test.sh` | asks 6, 8, 15 | inferred — justification: existing probe suite gains OpenRouter route/release/scrub mutations for #14417 |
| `scripts/followthroughs/openrouter-cwv-field-rum-14417.sh` | asks 1–3, 6–8, 11–12, 14–15, 17–18 | inferred — justification: CTO OBS-07/T42 issue-required tracker-named wrapper around shared versioned CWV profile and unified exit matrix |
| `scripts/followthroughs/openrouter-cwv-field-rum-14417.test.sh` | asks 1–3, 6–8, 11–12, 14–15, 17–18 | inferred — justification: CTO OBS-07/T42 issue-required tracker-named wrapper around shared versioned CWV profile and unified exit matrix |
| `scripts/followthroughs/openrouter-dpa-transition-14416.sh` | asks 7, 10 | inferred — justification: CLO L3 transition re-review must be automated on dedicated tracker #14416, not operator memory |
| `scripts/followthroughs/openrouter-dpa-transition-14416.test.sh` | asks 7, 10 | inferred — justification: notify-only never-0/never-1 and bounded-transition mutations for #14416 |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/model1-recovery-qualification.md` | asks 3, 9–10 | conditional — not baseline; create only when genuine evidence exists; planned artifact is not proof and no baseline content is fabricated |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/model1-architecture.md` | asks 3, 9–10 | asked |

### Split Assessment

- Subsystems touched: 6 — apps/web-platform, .github/workflows, scripts, docs, knowledge-base, plugins/soleur
- Planned-path census: **265 unique file-list paths total**, of which **241 are non-Phase-0 entries including conditional paths**. All 265 have exactly one provenance row. This is a raw scope census, not a baseline implementation count, changed-line estimate, or duration proxy. WBS v2.2 supplies the expanded 45-package scope model and 38 acceptance IDs after the final CTO addendum and clarifications; all earlier totals are withdrawn and no replacement total is approved.
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR B bounded synthetic qualification, PR C shared production contracts, PR D OpenRouter production delta, then D9 architecture, separately authorized D10-RQ recovery qualification, and D10-IMP implementation/managed enablement. Phase placement remains pending OD-01/OD-03. Current PR #14403 remains planning artifacts only.

## Acceptance Criteria

### Functional Requirements

- [ ] **F01:** Fixed model/config/binary compatibility and CLO L1 — Delivery: W04 / OpenCode engineering; acceptance: CTO + CLO.
- [ ] **F02:** Server-gated provider write and legacy deny census — Delivery: W01 / Web platform engineering; acceptance: CTO + security engineering.
- [ ] **F03:** Synthetic evidence without real keys/customer data — Delivery: W03 / Web platform engineering; acceptance: CPO + QA engineering.
- [ ] **F04:** Binding migration 209 and existing-run mismatch behavior — Delivery: W07 / OpenCode engineering; acceptance: CTO + data engineering.
- [ ] **F05:** Production broker and atomic cap ledger 208 — Delivery: W09 / Data engineering; acceptance: CTO + CFO + security engineering.
- [ ] **F06:** Second-order sandbox proof — Delivery: W13 / Security engineering; acceptance: CTO + security engineering.
- [ ] **F07:** Live lifecycle and mandatory telemetry — Delivery: W17 / Observability engineering; acceptance: CTO + COO.
- [ ] **F08:** Existing translator/WS/client usage, cost, retry, and in-flight provenance — Delivery: W19 / OpenCode engineering; acceptance: CTO + QA engineering.
- [ ] **F09:** Strict web-2 replacement and boot proof — Delivery: W21 / Infrastructure engineering; acceptance: CTO + COO.
- [ ] **F10:** CLO-first provider qualification and measured hosts — Delivery: W27 / Security engineering; acceptance: CLO + CTO.
- [ ] **F11:** Conditional charter, cap, disclosure, and overage behavior — Delivery: W09 / Data engineering; acceptance: Operator + CPO + CFO + CLO.
- [ ] **F12:** D9 architecture, D10-RQ recovery qualification, and D10-IMP gates — Delivery: D9 / OpenCode architecture; acceptance: Operator + CPO + CTO + CLO + CFO.
- [ ] **F13:** Original baseline preserved and marked non-normative — Delivery: D1 / CPO; acceptance: CPO (mechanical preservation complete; CPO acceptance withheld).
- [ ] **F14:** Revised delta, six refusals, accessibility, and flow review — Delivery: D1 / CPO; acceptance: Operator + CPO + QA engineering.
- [ ] **F15:** ADR/C4/NFR/legal/finance/pricing lockstep — Delivery: W24 / Architecture engineering; acceptance: CTO + CLO + CFO.
- [ ] **F16:** Accepted residuals closed with evidence — Delivery: W26 / OpenCode engineering; acceptance: CTO + security engineering.
- [ ] **F17:** Final unique WBS and bottom-up estimate — Delivery: D2 / CTO; acceptance: CTO + CFO.
- [ ] **F18:** Server-issued customer authorization and withdrawal at every processing boundary — Delivery: W42 / Web platform engineering; acceptance: CTO + CLO + security engineering.

### Non-Functional Requirements

- [ ] **N01:** Measured quality/latency/streaming/cost budget — Delivery: W28 / QA engineering; acceptance: CTO + QA engineering.
- [ ] **N02:** Ledger capacity and hot-path measurement — Delivery: W10 / Data engineering; acceptance: CTO + CFO.
- [ ] **N03:** Security, tenancy, egress, and credential absence — Delivery: W13 / Security engineering; acceptance: CTO + security engineering + CLO.
- [ ] **N04:** WCAG 2.2 AA implementation accessibility — Delivery: D3 / QA engineering; acceptance: CPO + QA engineering + user-impact reviewer.
- [ ] **N05:** Replacement/rollback resilience and rehearsal — Delivery: D5 / Operations engineering; acceptance: COO + CTO + operator.
- [ ] **N06:** NFR register coverage for every affected container/link — Delivery: W24 / Architecture engineering; acceptance: CTO.

### Quality Gates

- [ ] **Q01:** Affected suites, typecheck, build, and required CI check — Delivery: W25 / QA engineering; acceptance: CTO + QA engineering.
- [ ] **Q02:** Documentation links and prescribed CLI verification — Delivery: W32 / Documentation engineering; acceptance: CLO + CPO.
- [ ] **Q03:** Required CPO/CTO/CLO/CFO/user-impact evaluations — Delivery: D2 / CTO; acceptance: All required sign-off roles.
- [ ] **Q04:** Rollback, canary, alert injection, strict-boot verdict, and field CWV — Delivery: W35 / Observability engineering; acceptance: COO + CTO + QA engineering.
- [ ] **Q05A:** Dedicated DPA tracker, probe, directive, and dry run — Delivery: W36 / Compliance engineering; acceptance: CLO + operator.
- [ ] **Q05B:** Dedicated CWV tracker, probe, directive, and dry run — Delivery: W37 / Observability engineering; acceptance: CPO + COO.
- [ ] **Q05C:** Dedicated strict-boot tracker, probe, directive, and dry run; report-only never drains rotation — Delivery: W45 / Observability engineering; acceptance: COO + CTO.
- [ ] **Q06:** Actual effort measured and corrected figures swept — Delivery: D2 / CTO; acceptance: CTO + CFO.
- [ ] **Q07:** Connect/rotate/remove/revoke/delete/offboard persists expected credentialVersion and authoritative read-back; failed or unknown operations never report success — Delivery: W43 / Web platform engineering; acceptance: CTO + security engineering + CPO.
- [ ] **Q08:** Pre-request refusals cause no new decryption/release/dispatch/substitution; post-dispatch failures stop new requests and reconcile exposure exactly once with truthful read-back and safe exits — Delivery: W08 / OpenCode engineering; acceptance: CTO + security engineering + CPO + user-impact reviewer.
- [ ] **Q09:** Cancellation/erasure/offboarding reaches evidence-based requested/pending/confirmed/failed/unknown states without an inference grant, including in-flight, retention, backup, residue, retry, and support behavior — Delivery: W38 / Support engineering; acceptance: CPO + CLO + user-impact reviewer.
- [ ] **Q10:** Authorized budget approval/extension atomically changes policy and all exposure displays; late settlement remains idempotent and customer-paid overage is not hidden — Delivery: W09 / Data engineering; acceptance: Operator + CFO + CPO.
- [ ] **Q11:** A real authorized canary demonstrates the complete customer journey with independent D3 verdict evidence, not only synthetic fixtures or route liveness — Delivery: D3 / QA engineering; acceptance: CPO + COO + user-impact reviewer.
- [ ] **Q12:** CPO-approved support owner, response target/template, clock/timezone, escalation cadence, and truthful offboarding communication are operational before customer publication — Delivery: W40 / CPO support operations; acceptance: CPO + CLO + user-impact reviewer.

## Domain Review

**Domains relevant:** Engineering, Legal, Operations, Finance, Support, Product/UX

### Engineering

**Status:** final CTO addendum and clarifications recorded; coordinated plan/WBS re-review pending
**Assessment:** CTO T1–T8/T25/T26–T39 and the final architecture/reuse/calibration/tracker addenda are binding technical rulings, not production approval. They require broker-only validation and decryption, two-scope candidate grants, distinct `credentialId`/`credentialVersion`/`encryptionEnvelopeVersion`/`contentScopeId`, authoritative budget/residency stores, narrowed versioned lifecycle, W44 migration ownership, host-local outbox ordering, W41 independent outage detection, W45 strict-boot verification, corrected cap arithmetic and idempotency, no automatic upstream retries, and report-only proof that never drains rotation. Production flags and credential paths remain off.

### Legal

**Status:** L1–L4 BLOCKED; L2 addendum and current instruments required
**Assessment:** Hosted BYOK involves Jikigai processing despite customer-direct billing. Candidate license/ZDR/commercial terms, exact role/lifecycle permission, customer authorization, current account-specific DPA/EU/transfer instruments, and Model 1 reseller permission are unresolved. The L2 addendum must supersede raw-key delivery and avoidable-residual acceptance in every sibling artifact. Avoidable validation/revocation/logout/deletion/zeroization defects and unmeasured residue block qualification; consent or notices do not cure them. The advisory GDPR pass is heuristic, not legal approval.

### Operations

**Status:** reviewed; W45 tracker filing and D5 production envelope remain open
**Assessment:** COO/IaC requires coherent image release, gated web-2 replacement, strict installed-file/boot/probe evidence, and no manual SSH or dashboard provisioning. Report-only proof may record/alert but must never itself drain, block, or remove a host from rotation; only a pre-existing independent gate may drain with separate attribution. Blocking promotion requires a separate later reviewed change after a real PASS. W45 needs a future dedicated tracker, probe, credentials, actual deploy timestamp, and real dry run; no issue is filed or enrolled now. D5 actual replacement/canary/rollback requires a separate production envelope.

### Finance

**Status:** WBS v2.1 rejected; v2.2 scope rebuild and customer financial terms pending CFO review
**Assessment:** CFO confirmed v2.1 arithmetic but rejected it as a complete estimate and required targeted re-estimation; CTO subsequently withdrew all totals. The file-list census is now 265 total/241 non-Phase-0 paths, and WBS v2.2 contains 45 packages and 38 acceptance IDs with no replacement total. Operator approved customer-direct payment of **all usage, including dispatched/in-flight and late-reported usage and any resulting overage**, plus US$0 external-counsel spending for now. CFO review is required before any customer financial publication. W39 must price exception-specific internal labor, observability, support, retries, W10/W18 measurements, and upgrade exposure; ledger capacity and quota headroom must be measured.

### Support

**Status:** Q12 added; operational owner/target/template/clock and completion semantics pending CPO
**Assessment:** Operator approved existing Segment B support/incident channels with no new SLA and a five-business-day offboarding target. Q12 now requires a CPO-approved support owner, response target/template, start clock/timezone, escalation/update cadence, and truthful completion versus continuing retention/legal-hold/provider-failure states before customer publication. W38 owns requested/pending/confirmed/failed/unknown offboarding states; local deletion, provider revocation, issued leases, in-flight work, propagation up to 300 seconds, backups, and residue expiry remain distinct. Five business days is a target, not an SLA.

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed with blocking findings; current delta and T40 are not approved
**Agents invoked:** `soleur:product:spec-flow-analyzer`, `soleur:product:cpo`, `soleur:marketing:cmo`, `soleur:product:design:ux-design-lead`, `soleur:engineering:cto`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:user-impact-reviewer`, `soleur:engineering:review:observability-coverage-reviewer`, `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:data-integrity-guardian`, `soleur:finance:cfo`, `soleur:legal:clo`
**Skipped specialists:** advertised `typescript-reviewer` was unavailable; `architecture-strategist` performed the correctness seat with TypeScript/Next.js checklists and direct data-flow inspection. This was not an independent `typescript-reviewer` run.
**Pencil available:** yes — correct Doppler `PENCIL_CLI_KEY` exported as `PEN_CLI_KEY`, adapter startup and `opencode reload` succeeded, and the existing delta opened read-only with 11 top-level frames and unchanged original/delta hashes.

#### Findings

CPO’s earlier conditional GO is not effective at this head; shared enablement is HOLD and customer BYOK/Model 1 are not approved. CPO and user-impact sign-off are withheld. UX-01–UX-12, GTM-01–GTM-08, CPO-01–CPO-15, SF-01–SF-10, and UI-01–UI-10 require mechanical corrections or explicit disposition. The original baseline and currently committed delta are historical, non-normative, and do-not-implement; their bytes are preserved. Frames 10–11 conflate BYOK customer-direct payment with Phase 4/Model 1 labels, frame 02 implies raw-key delivery, frames 04/07 assert unverified active/unchanged state, and safe owner lifecycle actions are incorrectly shown as unavailable. A revised delta is required after OD-02–OD-05 and CLO wording are settled, with regenerated `.pen`/PNGs/hashes and operator/CPO/T40 review. Optional frame 12 and variant-PNG count remain OD-04 decisions. Static PNGs and contrast/bounds measurements do not certify WCAG or browser keyboard/screen-reader behavior; independent implementation/browser verification remains required before production expansion.

## Observability

The discoverability command below was run successfully on 2026-12-19 and returned `307` with exit `0`. It proves only unauthenticated route liveness and `/login` redirect behavior; it does not prove OpenRouter eligibility, inference, cap enforcement, or telemetry. Those properties require the affected behavioral suites and production evidence below.

```yaml
liveness_signal: "Unauthenticated HEAD https://app.soleur.ai/api/dashboard/settings/agent-engine returns 307 /login. design-target only: after W41’s independent native-GitHub-Actions scheduler/synthetic-writer/reader/verdict chain and the separately authorized human path exist and pass total and partitioned outage tests, authenticated synthetic eligibility heartbeats and mandatory OpenCode lifecycle events are evaluated every 5 minutes, with Resend delivery to ops@jikigai.com and a dedicated GitHub acknowledgement issue. No LIVE heartbeat is claimed before that chain and human path exist."
error_reporting: "Destination: host-local durable outbox with synchronous file+directory fsync, then existing Sentry through pino error/reportSilentFallback and the mandatory production sink. fail_loud: the broker/request lifecycle worker is the synchronous L6 consumer and returns denial or honest DEGRADED/unknown to route, WS, and settings; direct stderr is diagnostic only. W41 independently reads non-receipt through separate credentials/network and sends classified Resend verdicts to ops@jikigai.com plus a dedicated GitHub acknowledgement issue. Tag-filtered page calls pass literal null and a unique static op message; every catch/degraded path logs and rethrows or returns honest degraded status. Same-chain events are not independent proof."
failure_modes:
  - mode: "Grant issue/assert/withdraw/receipt failure, stale membership/role, or content-boundary authorization bypass"
    detection: "Layer 2 pino/Sentry grant event and layer 3 Vector WARN marker with op/grantVersion/credentialVersion/contentScopeId/state/outcome/unknownCommit; layer 6 synchronous grant response and in-surface settings grant/read-back status discriminate content_read, content_dispatch, prompt_construction, tool_execution, persistence, telemetry, and content_transmission."
    alert_route: "Layer 2 pino/Sentry, layer 3 Vector/Better Stack, layer 6 grant response, and W41 independent known-bad receipt/acknowledgement; withdrawal blocks the next boundary and every new transmission while safe audit_read remains pseudonymized."
  - mode: "Decrypt/zeroize/lease failure or broker execute failure across upstream 401/402/429/500/timeout/mid-stream"
    detection: "Layer 2 broker event with non-secret credential reference only, layer 3 in-surface sandbox probe, and layer 6 lease/upstream result with attemptId/reservationId/state/outcome; raw key material is prohibited and OpenCode x-opencode-log-id plus OpenRouter generation/trace IDs discriminate status class."
    alert_route: "Layer 2 pino/Sentry, layer 3 Vector/egress marker, and layer 6 broker response; any positive credential control stops rollout and unknown outcome requires authoritative read-back rather than retry."
  - mode: "Database commit failure, response loss, unknown commit, or local outbox append failure"
    detection: "Layer 2 settlement event with unknownCommit=true, layer 3 local-outbox marker, layer 6 honest unknown response, and in-surface reconciliation status. Pre-reservation append failure denies before reservation/decryption; dispatch-intent response loss preserves possible exposure; post-dispatch append failure blocks subsequent new requests while safe reconciliation continues."
    alert_route: "Layer 2 pino/Sentry, layer 3 local outbox, layer 6 synchronous denial, and W41 independent non-receipt; never report success, blindly resend, or zero-settle, and settlement retry uses the original idempotency key after read-back."
  - mode: "Ingest/cardinality/retention/Sentry quota or alert-capacity exhaustion drops mandatory telemetry or CWV"
    detection: "Layer 3 ingest/utilization metrics, layer 2/layer 5 Sentry error/transaction/span/CWV volume and release metrics, expected transaction volume versus live headroom, and layer 6 independent quota verdict; inject 429, dropped events/spans/transactions, retention expiry, and alert-route capacity failure."
    alert_route: "W18 versioned leading-threshold external alerts plus W41 independent non-receipt; any vendor upgrade remains a separate operator/CFO spending decision."
  - mode: "Server write-gate bypass, forged provider write, or cross-tenant key-row selection"
    detection: "Layer 2 pino → Sentry breadcrumb mirror with op=services-write-deny plus layer 6 synchronous webhook response carrying actor/tenant/provider/reason; synthetic direct-forged-route probe must discriminate 401/403/409 from success."
    alert_route: "Layer 2 pino/Sentry and ops@jikigai.com; known-bad write attempt is required before enablement."
  - mode: "Model/config/binding mismatch, existing-run stickiness failure, response-model mismatch, or attempts>1"
    detection: "Layer 2 pino/Sentry route event with routeId/model/configDigest/evidenceVersion/binarySha/attempts and layer 6 structured refusal; OpenCode in-surface adapter event discriminates config, response, endpoint, and retry hypotheses."
    alert_route: "Layer 2 pino/Sentry and layer 3 vector WARN/ERROR marker to Better Stack; mismatch stops new requests."
  - mode: "Cap reservation conflict, unavailable price/cost, late usage, or in-flight exposure"
    detection: "Layer 2 pino/Sentry broker event with reservationId/attemptId/tenant pseudonym/estimateProvenance/inFlightCount/settlementState/unknownCommit; layer 6 broker response distinguishes pre-dispatch budget 403 or unknown estimate from post-dispatch provider 402, rate-limit 429, timeout, and unknown actual, with original-attempt correlation and operation-scoped idempotency."
    alert_route: "Layer 2 pino/Sentry and ops@jikigai.com; pre-dispatch unknown estimate denies without a hold, post-dispatch unknown actual retains DISPATCHED exposure in RECONCILIATION_REQUIRED and blocks only future requests for the affected tenant, and no value settles as zero."
  - mode: "Credential exposure or second-order sandbox boundary failure"
    detection: "In-surface OpenCode process/tool probe emitted from the hosted sandbox with parent/child/tool PID, credentialActuals, file/argv/proc/log/sessionDB census, and tenant pair; shipped through layer 3 vector and layer 2 pino/Sentry, not host-only telemetry."
    alert_route: "Layer 3 vector/Better Stack plus layer 2 Sentry and ops@jikigai.com; any positive credential/cross-tenant control stops rollout."
  - mode: "Unapproved egress, DNS/redirect/parser disagreement, upstream endpoint substitution, or egress without generation record"
    detection: "Layer 2 pino/Sentry egress event with exact host/IP/SNI/cert/result plus in-surface OpenCode x-opencode-log-id and OpenRouter generation/trace IDs; layer 6 denial response distinguishes DNS, refusal, timeout/drop, redirect, and HTTP status."
    alert_route: "Layer 3 vector/Better Stack and layer 2 Sentry; inconclusive network results fail closed and never count as enforcement proof."
  - mode: "Missing production caller, lifecycle refusal, route ALLOW misreported as success, or mandatory sink failure"
    detection: "Layer 2 pino/Sentry dispatch/process-exit/reconcile events with binding version and outcome; in-surface launcher/adapter marker distinguishes pre-spawn allow, spawn failure, mid-stream error, exit, and reconciliation. Outbox/sink failure returns a synchronous L6 denial while W41’s independent GitHub-Actions reader reports non-receipt through Resend and a dedicated GitHub verdict issue; direct stderr is diagnostic only and the failed chain is not used as its own proof."
    alert_route: "Layer 2 pino/Sentry, layer 3 vector/Better Stack, layer 6 synchronous response, and W41 independent Resend/GitHub acknowledgement to ops@jikigai.com; sink failure stops new requests while dispatched exposure and safe lifecycle continue."
  - mode: "Usage/cost dropped, duplicated, late, or projected as free in WS/client status"
    detection: "Layer 2 pino/Sentry settlement event keyed by eventId/generationId/metric/provenance/reservationId/attemptId with reported/estimated/unavailable provenance and correctionOfEventId/correctionSequence; layer 6 WS/schema contract probe compares emitter, mapper, zod schema, reducer, and rendered status, with late evidence assigned to the original reservation/policy period rather than arrival order."
    alert_route: "Layer 2 pino/Sentry and ops@jikigai.com; identical key/payload returns the original outcome, identical key/different payload conflicts without effect, and unavailable values never become zero or release exposure."
  - mode: "Misleading connected/cap/status UI, accessibility refusal dead end, or field Core Web Vitals regression"
    detection: "Layer 5 Sentry release context web-platform@version+sha with browser pageload measurements and scrubbed transaction/span/breadcrumb payloads; layer 6 browser flow probe covers keyboard/focus/errors and all six refusal variants, with independent confirmed/partial/unknown status read-back."
    alert_route: "Layer 5 Sentry release/Web Vitals aggregate p75 review, not a single-session page; generalized CWV profile plus `openrouter-cwv-field-rum-14417.sh` wrapper reads Sentry API without dashboard eyeballing and closes only on exact post-deploy release/route, all five vitals, scrub proof, and positive liveness (exit 0); exits 1/2/3 remain open."
  - mode: "Static allowlist or probe differs between seed, installed host, web-1, and web-2, or replacement boots unhealthy"
    detection: "Layer 6 workflow run log and synchronous bootstrap/postapply response with seedSHA/installedSHA/mode/owner plus strict hostName/hostId/anchor verdict=ready|not_ready|skipped and probeResult; skipped web reads and best-effort output are rejected, and layer 5 Sentry release context ties evidence to the coherent image. W45 independently reads host ID/name, volume identity/preservation, image origin/digest, recaptured host key, installed files, and replacement-bound anchor through read-only GitHub Actions/Sentry/Hetzner/Cloudflare APIs."
    alert_route: "Layer 6 workflow run log plus layer 5 Sentry and the independent W45 verdict surface; green apply without fresh_boot_ready is insufficient. Report-only proof may record/alert but never itself drains, blocks, or removes a host from rotation; only a pre-existing independent gate may drain with separate attribution, and blocking promotion requires a separate later reviewed change after a real PASS."
logs: "Existing Better Stack Logs through a dedicated WARN/ERROR marker that survives infra/vector.toml app_container_warn_filter, plus Sentry errors with release context and the host-local outbox on each app host’s persistent mounted volume (directory 0700, files 0600, synchronous file+directory fsync). Initial outbox retention design-target is seven days or 64 MiB per host, whichever first, with final limits measured and versioned by W18; reaching a limit blocks new paid requests rather than dropping mandatory events. Retention otherwise follows the existing telemetry register and CLO-approved schedule; raw credentials, prompt/content, and raw tenant/workspace/conversation/routine/run identifiers are prohibited."
discoverability_test:
  command: "curl --max-time 10 -sS -I -o /dev/null -w '%{http_code}' https://app.soleur.ai/api/dashboard/settings/agent-engine"
  expected_output: "307"
field_rum: "Existing apps/web-platform/sentry.client.config.ts browserTracingIntegration supplies pageload LCP/CLS/INP/FCP/TTFB; tracesSampler returns 1.0 for sessionStorage soleur.perf-probe=1 and 0.1 otherwise, with beforeSendTransaction/beforeSendSpan/beforeBreadcrumb scrub chains. W18 measures expected transaction volume and live quota headroom continuously before enablement. The generalized CWV profile and issue-required `openrouter-cwv-field-rum-14417.sh` wrapper read vital-bearing pageload transactions through Sentry API with SENTRY_ACTIONS_RO_TOKEN, require exact post-deploy release/route, all five vitals, transaction/span/breadcrumb scrub proof, and positive liveness the old artifact cannot produce, and use bounded classified errors rather than raw body dumps. Exit 0 permits technical closure only after the real sweeper dry run and actual deploy timestamp; exits 1/2/3 leave #14417 open."
```

## Encryption Posture

No plaintext-storage or certificate-verification exception is requested. Any later exception requires justification, tracking issue, reevaluation trigger, and expiry before implementation.

```yaml
at_rest:
  - store: "BYOK inference keys in existing api_keys ciphertext"
    mechanism: "Per-user HKDF-SHA256 domain separation and AES-256-GCM with random 12-byte IV and 128-bit tag in apps/web-platform/server/byok.ts; Supabase storage volumes/backups use provider-managed AES-256 evidence re-verified 2026-12-12 in ADR-345 §Decision 4."
    evidence: "byok encrypt/decrypt/zeroize tests, versioned-envelope/AAD tests, RLS tenant-row tests, W44-owned migration 210 version/active-pointer tests, and Supabase security attestation cited by ADR-345."
    defends_against: "Casual database/backup disclosure and cross-tenant key substitution when credentialId/credentialVersion/contentScopeId binding and RLS remain intact."
    does_not_defend: "Decrypted runtime memory, V8 string internment, authorized-but-malicious tenant tools, service-role compromise, logs/argv, or excessive retention."
    disclosed_as: "docs/legal/privacy-policy.md:User API keys are encrypted using AES-256-GCM before storage (existing encryption claim only); hosted validation/broker-only decryption/grant-metadata delivery details are not-publicly-claimed until CLO approves canonical and mirror anchors."
    live_verification: "Decoy-key census across tools/proc/files/argv/logs/sessionDB/crash artifacts, wrong-tenant and identity-swap negatives, rotation/deletion failure tests, and measured V8 residual record."
  - store: "D9/D10-RQ/D10-IMP customer management keys"
    mechanism: "Purpose-separated `keyPurpose=management`, `credentialId`, monotonic `credentialVersion`, and independent `encryptionEnvelopeVersion` metadata with per-customer HKDF-SHA256 domain separation and AES-256-GCM in existing custody; management keys never enter inference leases, OpenCode, or tenant runtimes. Only placeholder and authenticated grant metadata leave custody."
    evidence: "D9 purpose/version schema and custody/threat design; D10-RQ customer-isolation and wrong-purpose lease denial tests, immediate encrypt-on-receipt tests, rotation/revocation history, and backup/retention review; D10-IMP implementation evidence remains separate."
    defends_against: "Management/inference purpose confusion, cross-customer use, casual ciphertext disclosure, and unbounded previous-version retention."
    does_not_defend: "Control-plane compromise, one-time response loss before encrypted persistence, V8/transient residue, broad management-key privileges, or provider-side copies."
    disclosed_as: "not-publicly-claimed"
    live_verification: "D10-RQ timeout/409/429/500/response-loss/DB-commit failure injection, wrong-purpose and cross-customer negatives, independent rotation/revocation, and retention-expiry proof; missing recovery blocks D10-IMP."
  - store: "D9/D10-RQ/D10-IMP Model 1 inference keys"
    mechanism: "Purpose-separated `keyPurpose=inference`, `credentialId`, monotonic `credentialVersion`, and independent `encryptionEnvelopeVersion` metadata with workspace-scoped HKDF-SHA256 domain separation and AES-256-GCM. Decryption occurs only inside the broker; only placeholder and authenticated grant/lease metadata leave custody. No decrypted management or inference key enters OpenCode, tenant runtimes, environment files, argv, logs, or Terraform state."
    evidence: "D9 workspace/key attribution design; D10-RQ `external.user` mapping tests, short-lived metadata expiry, broker-only decryption tests, and independent rotation/revocation evidence; D10-IMP implementation evidence remains separate."
    defends_against: "Workspace crossover, management-key reuse as inference credential, casual ciphertext disclosure, and stale-version leases."
    does_not_defend: "Broker or host compromise, raw key in tenant tools/env/argv/logs, V8/transient residue, provider-side copies, or excessive retention."
    disclosed_as: "not-publicly-claimed"
    live_verification: "D10-RQ workspace/attribution negatives, stale-version and rotation-during-flight tests, broker/tool/proc/argv/log/sessionDB/crash-artifact census, and retention-expiry proof."
  - store: "Parent Connect control-plane credential"
    mechanism: "Existing `doppler.secrets` protected configuration read only at runtime inside the separate provisioning control plane; never ordinary Terraform variables, state, plans, outputs, cloud-init, user_data, argv, logs, or tenant runtimes."
    evidence: "D9 dedicated-scope/access ledger design, runtime-only read test plan, and non-secret intent/status schema; D10-RQ authorized runtime-only read tests and Terraform state/plan/output/cloud-init/user_data/argv/log scans; D10-IMP implementation evidence remains separate."
    defends_against: "Accidental state/user_data/argv/log disclosure and use outside the protected provisioning control plane."
    does_not_defend: "Control-plane or secret-store compromise, parent-key administrative reach, backup copies, or a malicious provisioning worker."
    disclosed_as: "not-publicly-claimed"
    live_verification: "Scope/permission review, runtime access tests, state/plan/output/user_data/argv/log scans, and non-secret intent/status parity."
  - store: "One-time Connect recovery material"
    mechanism: "Transient memory only until immediate purpose-separated encrypted persistence; no recovery log, plaintext Terraform state, cloud-init, user_data, argv, or tenant runtime copy is permitted."
    evidence: "D9 one-time-response schema, crash-window analysis, and failure-injection qualification design; D10-RQ timeout/409/429/500/response-loss/DB-commit failure injection and zeroization/residual measurements under separate authorization; D10-IMP implementation evidence remains separate."
    defends_against: "Accidental persistent recovery copies and duplicate organization creation after ambiguous outcomes."
    does_not_defend: "Crash after vendor creation before encrypted persistence, V8 string internment, core dumps, provider-side recovery limits, or backups."
    disclosed_as: "not-publicly-claimed"
    live_verification: "D10-RQ failure injection proves vendor-supported replay/replacement recovery or keeps D10-IMP blocked; no dashboard fallback and no stranded-organization claim without evidence."
  - store: "Broker transient capability, grant metadata, and crash copies"
    mechanism: "Memory-only per-attempt capability and authenticated grant metadata with no intentional disk, swap, core-dump, argv, environment-file, or log copy; decryption occurs only inside the broker and no decrypted key is delivered to OpenCode. Exact OS/core-dump posture is measured rather than assumed."
    evidence: "Capability/metadata expiry and broker-only decryption tests plus process/proc/argv/environment/file/log/sessionDB/core-dump crash-artifact census and socket-access negatives."
    defends_against: "Long-lived credential persistence and casual tenant-tool access to short-lived capability or grant metadata."
    does_not_defend: "Host-root compromise, V8 string internment, crash dumps, debugger/ptrace access, provider-side copies, same-UID tenant tools, or swap/core configuration not yet measured."
    disclosed_as: "not-publicly-claimed"
    live_verification: "Expiry/logout/rotation/crash tests and tool/proc/argv/environment/file/log/sessionDB/core-dump census with residuals recorded and rollout stopped on any positive control. Avoidable defects block qualification; only measured broker-confined, non-tenant-reachable, non-persisted residue with no positive control or confirmed disclosure and no feasible pinned-runtime remediation may be considered for time-bounded written CLO/security acceptance with owner, tracking issue, expiry, re-evaluation trigger, and re-test. Unmeasured posture remains UNVERIFIED/BLOCKED."
  - store: "PR C cap/reservation/settlement ledger, authorization, lifecycle, residency, and binding-provenance rows"
    mechanism: "Supabase PostgreSQL provider-managed AES-256 storage/backups per ADR-345 §Decision 4, deny-all RLS with narrowly scoped security-definer RPCs pinning SET search_path = public, pg_temp and public-schema-qualified relations; only non-secret key references and pseudonymous identifiers."
    evidence: "W44-owned migrations 207–211 up/down/verify tests, RLS/ACL negative matrix, RPC search-path inspection, lawful-basis/retention annotations, and Supabase attestation."
    defends_against: "Direct anonymous/authenticated table reads, casual volume/backup disclosure, and tenant cross-reading when RPC/RLS is correct."
    does_not_defend: "Service-role or SQL-injection compromise, excessive telemetry/cardinality, incorrect lawful basis/retention, or raw identifiers deliberately written by a caller."
    disclosed_as: "not-publicly-claimed"
    live_verification: "Two-tenant RLS/RPC negatives, service-role allowlist review, retention/purge probe, and raw-identifier/payload scan."
  - store: "Server-owned opencode.json (non-secret model config only; binding provenance resides in supabase.prd, not a separate local store)"
    mechanism: "Non-secret schema-constrained config only; service-owned 0600 files inside contained tenant roots with atomic temp-file-plus-rename and digest verification. Credential material is rejected by schema."
    evidence: "Writer schema/mode/atomicity/digest tests and launcher realpath/containment tests."
    defends_against: "Tenant modification, partial writes, unreviewed config substitution, and accidental local disclosure of non-secret provenance."
    does_not_defend: "Host-root compromise or a caller that bypasses the writer/schema; it is not a credential vault."
    disclosed_as: "not-publicly-claimed"
    live_verification: "File-mode/owner/digest/rename failure injection and effective-config comparison against the approved bundle."
in_transit:
  - connection: "Browser/API ↔ Soleur, Soleur ↔ Supabase, and existing telemetry shippers"
    tls: "HTTPS/TLS with cert_verification=on under the existing client/posture; exact version and KEX are measured in the deployed image under NFR-026 rather than assumed."
    cert_verification: "on"
    does_not_defend: "Stolen application credentials, broken RLS/authz, SQL injection, compromised accounts, or raw sensitive payloads deliberately emitted."
    disclosed_as: "not-publicly-claimed"
  - connection: "Production inference broker ↔ OpenRouter ↔ approved upstream provider"
    tls: "HTTPS/TLS with exact hostname/SNI/certificate verification, connect-time A/AAAA validation, redirect/private-destination/parser-disagreement denial, and identical checks on retries."
    cert_verification: "on"
    does_not_defend: "A compromised but valid endpoint/account, approved provider processing, credential theft after legitimate decryption, or unreviewed upstream subprocessors."
    disclosed_as: "not-publicly-claimed"
  - connection: "OpenCode ↔ sole production inference broker"
    tls: "Loopback-only Unix socket at unix:/run/soleur/opencode-broker/<instance-boot-id>/broker.sock with parent directory 0700 and socket 0600. Peer verification combines SO_PEERCRED pid/uid/gid, instance boot ID, and a random per-attempt capability delivered only in memory over the socket; client hello and sidecar response negotiate exactly opencode.broker.v1 and its contract digest. No network proxy hop is baseline."
    cert_verification: "not applicable: no network hop baseline; Unix socket requires SO_PEERCRED + instance boot ID + per-attempt capability and exact contract digest. Any future network hop requires a separate CTO ruling and mTLS with cert_verification=on and exact peer identity."
    does_not_defend: "Compromised local process, same-UID tenant tool access to the socket or capability, host-root compromise, or a broker that fails to re-derive and compare every grant/binding/lease/cap/endpoint field."
    disclosed_as: "not-publicly-claimed"
```

D9’s `model1-architecture.md` must specify corresponding `scripts/encryption-posture-ledger.json` row content for customer management keys, Model 1 inference keys, the parent control-plane credential, one-time recovery material, and broker transient capability/grant-metadata/crash handling, with `credentialId`/`keyPurpose`/`credentialVersion`/`encryptionEnvelopeVersion` metadata, KDF/AAD and tenant/content-scope binding, backup/retention, rotation/revocation, zeroization limits, evidence, and disclosure anchors. Actual ledger edits and parity tests occur only in separately authorized D10-RQ recovery qualification and D10-IMP implementation; PR C/D ledger edits cover the production broker connection and cap/provenance evidence.

Before production, every `not-publicly-claimed` row must gain a resolving `docs/legal/<file>:<anchor>` citation in both the canonical file and its `plugins/soleur/docs/pages/legal/` mirror. PR C updates `scripts/encryption-posture-ledger.json` for the broker connection and cap/provenance processing evidence within the existing `supabase.prd` store; PR D adds the exact provider connection/host and approved anchors. The local `opencode.json` contains no credentials or personal data, so it is not a separate ledger store.

## Infrastructure (IaC)

### Terraform changes

- **PR B:** no Terraform, provider, host, firewall, or backend change. Work is application/synthetic configuration only.
- **PR C shared delivery and telemetry hardening:** edit `soleur-host-bootstrap.sh` for outbox directory/mode and installed-file SHA/mode/owner assertions, `cron-egress-postapply-assert.sh`, `cron-egress-firewall.test.sh`, `web-host-provisioner-parity.test.sh`, `web-host-provisioner-parity-mutation.test.sh`, `fresh-boot-parity.test.sh`, `soleur-host-bootstrap-observability.test.sh`, `uptime-alerts.tf`, `sentry/cron-monitors.tf`, `vector.toml`, `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/infra-validation.yml`, `scripts/lib/test-affected-paths.sh`, suite metadata only after measurement, and `cron-egress-blocked.md`. Add the scheduled dead-man/quota/strict-boot workflows through code review, with complementary scheduler-liveness resources born paused and separately armed only after approval. Use the existing strict boot-trail reader/probe implementations unchanged; PR D adapts only provider endpoint expectations. Do not edit `server.tf` delivery resources, `apply-deploy-pipeline-fix.yml` hot triggers, or `ship-deploy-pipeline-fix-gate.test.ts` expected hot sets for the static allowlist.
- **PR D provider delta:** change only `cron-egress-allowlist.txt` content/evidence comments and provider probe expectations. Existing `file()`/`filesha256()` and `local.host_scripts_content_hash` re-derive the coherent image automatically. No HCL resource is manufactured for a hostname.
- **Terraform root/backend/providers:** no new root, provider, or backend is required. `apps/web-platform/infra/main.tf` already provides the existing R2 backend, and every new monitor or host resource must be declared there through Terraform—never vendor-dashboard click-paths, manual SSH, or direct API provisioning. Existing workflows pin Terraform 1.10.5; do not upgrade solely to pursue direct initial-key API handling because one-time response recovery remains disqualifying.
- **Sensitive variables and credentials:** no new ordinary `TF_VAR_*` secret is introduced in PR B–D. D9’s parent Connect key is read at runtime only inside the protected provisioning control plane, not from ordinary Terraform variables/state/plans/outputs/cloud-init/user_data/argv/logs. Customer management/inference keys use existing encrypted custody with `credentialId`/`keyPurpose`/`credentialVersion`/`encryptionEnvelopeVersion` separation; no operator-mint default or new ordinary state variable is allowed. W41/W45 credentials including `OPENCODE_SYNTHETIC_WRITER_JWT`, `OPENCODE_DEADMAN_BETTERSTACK_QUERY_*`, `OPENCODE_DEADMAN_SENTRY_ACTIONS_RO_TOKEN`, `OPENCODE_DEADMAN_RESEND_API_KEY`, and `HCLOUD_TOKEN_READONLY` require separate least-privilege provisioning through Doppler/GitHub App, never PATs, plaintext state, plans, outputs, logs, or this plan. Missing or rejected credentials produce exit 3, never PASS.
- **D9 / D10-RQ / D10-IMP conditional control plane:** Terraform/CI submits non-secret provisioning intent and receives non-secret org/status IDs only. Direct Terraform HTTPS initial-key handling is rejected on pinned 1.10.5 and one-time response risk; `sensitive=true` is not custody. Provider-native Connect resources must be re-probed at the exact pinned version before any alternative is considered. D10-RQ recovery qualification and D10-IMP implementation each require separate authorization and apply envelopes.

### Apply path

- **Selected PR C/D path:** publish a coherent image, use the existing web-1 firewall apply, and use the reviewer-gated `web_host_replace` job in `.github/workflows/apply-web-platform-infra.yml` for web-2. The plan does not dispatch or authorize an apply. Exact dispatch inputs are read from the workflow at implementation rather than invented here.
- **Readiness hold:** the current job deliberately has no post-apply proof loop and labels its boot trail best-effort; web callers do not enable `BOOT_TRAIL_STRICT`, skipped web reads exit 0, and bootstrap checks only file existence. Apply remains held until strict replacement identity, host name/id/anchor readiness, installed-file SHA/mode/owner, and discriminating probe checks are wired in the workflow and `soleur-host-bootstrap.sh`, with call-site mutation evidence in `soleur-host-bootstrap-observability.test.sh` and the existing `apps/web-platform/infra/fresh-host-boot-trail.test.sh`. W45 adds an independent read-only verdict through GitHub Actions, Sentry, Hetzner, and Cloudflare APIs with a future dedicated tracker; no SSH or dashboard-only evidence is accepted.
- **Required preconditions/proof:** digest pin, image/bootstrap coherence, escrow preflight, exact-plan gate, target-type stock, connector guard, volume preservation, green apply, new-instance `fresh_boot_ready`, installed-versus-seed SHA-256/mode `0644`/`root:root`, firewall structure, positive/negative in-container probes, and Actions/Sentry evidence. Green Terraform apply alone is insufficient. W45 independently verifies exact host ID/name, volume identity/preservation, coherent image origin/digest, recaptured host key, installed-file SHA/mode/owner, and replacement-bound run anchor through read-only GitHub Actions, Sentry, Hetzner, and Cloudflare APIs; writer and verifier identities and credentials are distinct.
- **Dark-launch sequence:** strict proof starts as non-blocking report-only instrumentation and must observe a complete PASS on at least one real deploy before a separate later reviewed blocking promotion. Same-deploy validation/promotion and mock-green evidence are prohibited. During report-only observation, the new proof may record and alert but **must not itself drain, block, or remove a host from rotation**. Any drain must come from a pre-existing independent gate, and the evidence must name that gate and signal separately rather than attributing it to the new proof. Record run ID, coherent image digest, replacement host ID, run anchor, strict verdict, installed-file evidence, and probe evidence. Operations/Infrastructure performs the authorized write while W45’s independent read-only verdict surface examines Actions, Sentry, host, volume, origin, and host-key evidence; any origin write is a separate authorized step. A mutation must prove report-only failure leaves the host in rotation and that any pre-existing gate’s independent drain is correctly attributed.
- **Downtime/blast radius:** do not claim zero downtime. Replacement can abort live agent sessions and uncommitted worktrees, leave origin routing stale briefly, and add kernel-settle time before `cloud_init_complete`. Read actual elapsed time and live load-balancer weight; weight 0 may avoid user-plane downtime but not connector, capacity, management-plane, or failed-create risk. A red replacement may be drained only by a pre-existing independent gate, never by the new report-only proof itself.
- **Rollback:** revert the commit, publish/select a known-good coherent image, pass stock/escrow/connector gates again, and perform another reviewed replacement. There is no automatic restoration of the destroyed host; a red replacement may be drained only by a pre-existing independent gate, not by report-only proof. Reconcile load-balancer origin and re-capture the web-2 host key before any later hot-delivery workflow. **This recipe is unexecuted:** before any production replacement, rehearse the revert in a scratch detached worktree, run the required pin/parity/boot gates, and record the exact recipe and evidence. D5 actual replacement/canary/rollback occurs only under a separate production envelope; no rollback success is claimed in this plan.
- **D9 / D10-RQ / D10-IMP:** no apply until D9 architecture approval, Connect entitlement, CLO L4, commercial approval, and separately authorized D10-RQ one-time-key replay/recovery with timeout/409/429/500/response-loss/database-commit failure injection all pass. D10-IMP requires its own later production envelope.

### Host fan-out

- **web-1:** existing `terraform_data.cron_egress_firewall` delivery and apply remain unchanged; the static file is already included.
- **web-2:** `replace-delivered` through coherent image plus gated replacement. Any historical `birth-covered` label applies only to content already present at that birth and cannot cover PR D’s new hosts. Do not add a hot twin.
- **Fresh hosts:** existing `local.host_script_files`, Dockerfile host-script `COPY`, `cloud-init.yml`, and `soleur-host-bootstrap.sh` already bake/install the static file; strengthened assertions prove the installed copy matches the seed.
- **Other fleet siblings:** re-read `var.web_hosts` at implementation and classify every sibling as existing hot twin, role-only with a reason, or replace-delivered. No unclassified host is allowed. `plan-host-fanout.md`’s hot-twin guidance conflicts with the immutable-host rule and newer web-2 precedent; T23 records that drift and requires a separate CTO reconciliation before any hot-delivery exception.

### Distinctness / drift safeguards

- Preserve the existing dev/prd distinct-Supabase-project preflight and do not introduce shared state or credentials between environments.
- `hcloud_server.web` ignores `user_data` changes; running-host configuration therefore requires immutable replacement, not in-place SSH edits. Image digest, bootstrap hash, installed-file hash, and release context must agree.
- Existing R2 state remains encrypted backend storage. D9/D10-RQ/D10-IMP state may contain only non-secret tenant/provisioning/org/grant IDs, `credentialId`, `credentialVersion`, `encryptionEnvelopeVersion`, and status—never parent/management/inference keys, response bodies, or Authorization headers.
- Purpose-separated management/inference metadata using `credentialId`, `keyPurpose`, `credentialVersion`, and `encryptionEnvelopeVersion` prevents the current `user_id,provider` upsert from overwriting or leasing one key type as the other. Rotation creates/validates a new credentialVersion before atomic promotion and revokes the old version only after observed propagation.
- Suite shard legs, durations, parity floors, and host counts change only from measured runs and independently derived sets, never blind increments.

### Vendor-tier reality check

- Connect is Beta and manually entitlement-gated per parent organization; only new customer organizations are supported, with no import/nesting, parent-accrued usage, non-transferable credits, broad customer management keys, and permanent HIPAA unavailability including after leaving Connect.
- Initial customer management keys are returned only once and duplicate creation can return 409. Missing replay/recovery after timeout, response loss, or database-commit failure strands the organization and blocks D10-IMP; dashboard provisioning is not a fallback. D10-RQ must prove vendor-supported recovery before implementation.
- CLO L4 independently requires written OpenRouter and Mistral commercial permission and executed architecture-specific terms. Operator’s US$0-for-now counsel budget may leave custom terms blocked.
- No vendor upgrade or new paid resource is assumed. W18 measures log cardinality/retention and Sentry transaction/Web Vitals quota headroom continuously before enablement; aggregate p75 CWV review does not justify a single-session page. W41/W45 complementary monitors are born paused and separately armed only after approval; any new resource or spending requires a separate operator/CFO decision.

## Architecture Decision (ADR/C4)

### ADR

- **ADR-349:** amend the target architecture with the explicit versioned config writer, authoritative `opencode.broker.v1` Unix-socket contract/client/sidecar, broker-only validation/decryption, env-shape synthetic-only boundary, distinct `credentialId`/`credentialVersion`/`encryptionEnvelopeVersion`/`contentScopeId`, canonical binding, host-local outbox, W41 independent outage detection, and measured-equivalent evidence/expiry/rollback record. Replace the direct production BYOK default; keep status `adopting` until genuine deployed evidence exists.
- **ADR-030:** add the sole production broker, atomic reservation/settlement ledger and corrected exposure arithmetic, authoritative budget and provisional residency stores, reviewed lifecycle channels, W44 migration/rollout ownership, and conditional D9/D10-RQ/D10-IMP Connect control-plane/inference-broker addendum. Distinguish BYOK customer-direct payment from Model 1 commercial terms and use “stop new requests,” never a maximum-final-spend or blast-radius-ceiling promise.
- **ADR-041:** record that its solo-founder rolling-one-hour mechanism and single-click dollar wording are not the multi-tenant monthly ledger or proof of maximum final spend; cross-reference ADR-030’s new tenant reservation/exposure/reconciliation design rather than silently widening the old RPC.
- **ADR-029:** extend the identifier boundary to tenant/workspace/conversation/routine/run/`credentialId`/`contentScopeId` identifiers using reviewed domain-separated HMAC pseudonymization before any emission; raw credentials, prompt content, and raw identifiers remain prohibited, and CLO accepts retention/privacy handling separately.
- **ADR-272:** record CTO T1’s dedicated legacy-consumer exclusion and the split between legacy injection allowlist and explicit tool deny census.
- **ADR-278:** the selected production broker is a loopback Unix socket, not an assumed dedicated Connect gateway. Evaluate a gateway only in D9 if a later approved architecture requires one and record that decision in `model1-architecture.md`.
- **Ordinal control:** these are amendments to existing ADRs, so no new ADR ordinal is assigned here. W44 separately controls provisional migration 207–211 ordinals and files. If review determines a new ADR is required, allocate the next-free ADR ordinal across all pushed refs at implementation and sweep every old ordinal through plan/spec/tasks/decision artifacts in the same edit; migration ordinals are reprobed independently at the last rebase.

### C4 views

All three C4 sources were read during research. `spec.c4` already has the required `system` and `#external` kinds and needs no new kind. Update `model.c4`, `views.c4`, and narrative `c4-model.md` as follows:

- **Context:** add external OpenRouter and approved upstream model-provider systems, the customer/OpenRouter billing relationship, and Jikigai’s distinct hosted processing/custody relationship. Show broker-only decryption and placeholder/grant metadata to OpenCode; do not describe customer-direct billing as no Jikigai processing or as decrypted-key delivery to OpenCode.
- **Container:** add the authoritative broker contract/client/sidecar and explicit model-config/provenance boundary between hosted OpenCode and OpenRouter; show the loopback Unix socket, exact HTTPS upstream inference, cap/residency stores, host-local outbox, and telemetry/egress relationships. Mark them `design-target-flag-off`, not LIVE.
- **Component:** extend `opencodeEngineComponents` with candidate/grant flow, config writer, canonical binding and canonicalization, broker/cap ledger, credential lifecycle, residency policy, host-local outbox, W41 independent reader/verdict, W18 quota monitor, W45 strict-boot verifier, and in-surface probe relationships so every new edge renders in context, container, and component views.
- **D9 / D10-RQ / D10-IMP:** model Connect parent/customer organizations and the protected provisioning control plane only as conditional `adopting` views after D9 recovery/custody design. Show D10-RQ as a separately authorized qualification boundary and D10-IMP as a later implementation boundary; never show management/inference keys in Terraform state, OpenCode, or tenant runtimes.
- Regenerate `model.likec4.json` rather than hand-editing it. Run `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh`; the pre-edit parity baseline was 13/13. Re-read all external actors/systems/relationships after editing, not only the OpenRouter noun.

### Sequencing

ADR/C4 source edits land with the corresponding PR B/PR C/PR D and D9/D10-RQ/D10-IMP work packages, while external edges remain design-target/flag-off until independent production gates pass. Any later `adopting → accepted` or TARGET→LIVE flip triggers a `knowledge-base/legal/` sweep for future-tense mechanism claims and CLO append-only wording. No status flip, report-only drain, or soak closure is automatic; D5 actual replacement/canary/rollback requires a separate production envelope, and any later time-gated soak requires its own enrolled follow-through probe.

## NFR Assessment

| NFR | Impact and required verification | Accountable owner / contributors / phase |
|---|---|---|
| NFR-001/002/003/004/006 | Mandatory route/lifecycle/in-surface telemetry, release correlation, Better Stack admission, Sentry mirroring, alert recipient, and field CWV | Observability engineering / CTO + COO / PR C–D |
| NFR-007 | No automatic failover, automatic upstream retry, or silent model/provider/endpoint substitution; unavailable identity fails closed and `attempts>1` is mismatch | OpenCode engineering / CTO / PR B–D |
| NFR-008 | CTO T8 task basket, TTFT, p50/p75/p95, streaming/quality/cost baseline and versioned regression budget | QA engineering / CTO / PR D |
| NFR-011/013 | Provider qualification and exact-image second-order sandbox/two-tenant negative matrix, including broker socket/capability access | Security engineering / CTO / PR C–D |
| NFR-014/016/034/036 | Explicit config writer, binding provenance, pinned binary, gated image/replacement delivery, and report-only non-draining proof | Infrastructure engineering / CTO + COO / PR B–D |
| NFR-017 | Atomic per-request cap, corrected exposure arithmetic, in-flight completion, late settlement, cancellation/logout/shutdown semantics | Data engineering / CTO / PR C–D |
| NFR-026 | Measure deployed TLS version/KEX/certificate verification and retain reviewed classical fallback only if explicitly approved | Security engineering / CTO / PR D |
| NFR-027 | Reuse HKDF-SHA256/AES-256-GCM custody with distinct credentialVersion/encryptionEnvelopeVersion; measure V8/transient residuals rather than claiming zeroization solves them | Web platform engineering / CTO + CLO / PR C–D10-IMP |
| NFR-029/030 | Preserve reported/estimated/unavailable usage and cost through adapter, ledger, WS schema, reducer, and UI with operation-scoped idempotency and original-period corrections | OpenCode engineering / CTO / PR C–D |
| NFR-040 | OpenRouter/OpenCode/broker/telemetry retention, deletion, backups, offboarding, and DPA transition reviews | CLO / PR D–D10-IMP |
| NFR-041 | Exact-host egress, tenant/content authorization, server write gate, fresh membership/role checks, and independent legacy deny census | Security engineering / CTO / PR B–D |
| Capacity / cost ledger | Measure actual peak concurrent reservations, WAL, disk I/O, fsync latency, retry amplification, outbox multiplicity, and reconciliation lag before enablement | Data engineering / CTO + CFO / PR C–D |
| Browser accessibility/CWV | WCAG 2.2 AA flow/refusal review plus field LCP/CLS/INP/FCP/TTFB with scrubbed payloads, positive liveness, and quota headroom | QA engineering / CPO + COO / PR D |
| Customer authorization boundaries | Two-scope candidate grants, persistent receipts, boundary-by-boundary content authorization, withdrawal, and fresh membership/role revalidation | Web platform engineering / CTO + CLO / PR C–D |
| Canonicalization and idempotency | Closed-profile RFC 8785 + SHA-256, duplicate-key rejection, operation-scoped keys, and original-attempt/original-period settlement | Data engineering / CTO / PR C–D |
| Host-local outbox and independent outage detection | Synchronous durable append ordering, total/partitioned outage matrix, independent Resend/GitHub verdict, and continuing quota monitors | Observability engineering / COO / PR C–D |
| Strict-boot independent verdict | Read-only host/volume/origin/host-key/file proof, future dedicated tracker, and report-only proof that never drains rotation | Observability engineering / COO + CTO / PR C–D and D5 |
| Phase actuals and estimate governance | Append-only phase-specific actuals, package variance, scope-change re-estimation, and no file-count-to-days conversion | CTO / CFO and domain leads / all phases |

Every affected container/link receives an NFR-register row with evidence link, one accountable owner, contributors, verification command, residual/expiry, and required acceptance authority. Delivery ownership does not replace independent CPO/CLO/CFO/CTO/QA/user-impact sign-off. Missing evidence remains UNVERIFIED and blocks the associated enablement rather than being marked compliant by prose.

## Guard Contract

**Implementation rule:** this is a design contract, not a parallel guard runtime. Mutation cases are implemented in the existing production-seam, credential-gauntlet, parity, boot-trail, egress-probe, and follow-through suites. No new guard dispatcher or verification framework is created. Interface names below are the authoritative `opencode.broker.v1` exports selected by CTO DX-04; no alternative export or transport is permitted without a new CTO ruling.

### Guard 1 — Provider write and legacy credential boundary

**Property.** OpenRouter credentials can be connected or rotated only through the authorized server-side services path and are never injected into legacy sessions, while legacy tools retain an explicit independent deny census entry. Owner-authorized delete/revoke/cancel/reconcile/erase remains independent of inference eligibility.

**Assembly.** `POST /api/services/candidates` mints the opaque candidate and validation-scoped grant without raw key material; `/api/services` connect/rotation then calls `validateOpencodeCredential` through the sole broker before non-active encrypted storage and locked promotion. DELETE/lifecycle routes are separate owner-authorized safe-lifecycle chokepoints; `PROVIDER_CONFIG` consumers in `agent-runner.ts`, `agent-env.ts`, and `agent-runner-sandbox-config.ts` are the legacy injection/census assembly; the sole inference broker is the only production validation/decryption/upstream consumer. Discovery is structural over every injection, validation, storage, and tool consumer with a red unclassified bucket, not a snapshot of current provider names. Reverse census: legacy runners and synthetic fixtures are narrow denial cases, cancellation/erasure uses independent safe-lifecycle authority, and **no provider-validation exception exists**—even synthetic validation uses the broker operation and never direct `validateToken`.

**Mutation matrix.**

| Mutation | Expected result |
|---|---|
| Direct forged POST with valid provider shape but no actor/tenant/rollout eligibility | RED — server gate denies before validation/encryption/upsert |
| Direct `validateToken`, forged candidate/grant, or validation redirect bypasses `validateOpencodeCredential` | RED — broker-only validation boundary fails; no raw key is inspected, transmitted, encrypted, stored, or promoted and no direct-validation fallback occurs |
| Owner-authorized DELETE is incorrectly subjected to the inference/rollout gate, or a non-owner DELETE is allowed | RED — safe-lifecycle availability and owner authorization both fail; flags off must not trap owner cleanup |
| Malformed actor/tenant/provider input or unparseable eligibility response | RED — unknown input fails closed rather than defaulting to allow |
| Add a second legacy injection site after a compliant first site | RED — structural census marks the new site unclassified |
| Exclude legacy injection but also remove `OPENROUTER_API_KEY` from the tool deny census | RED — independent denial property fails |
| Guard dispatcher inspects zero write sites and exits 0 | RED — anti-vacuity floor fails |
| Harness `mutate()` becomes a no-op or runs in a subshell that cannot report failure | RED — suite/harness self-check fails, not a false green |

**Harness rows.** A no-op mutation applier and a guard that always denies must both drive the suite RED. **Must-PASS:** a different synthesized tenant with valid eligibility mints a candidate and validation-scoped grant, validates through `validateOpencodeCredential`, stores non-active ciphertext, and receives a separate version-bound inference grant only at locked promotion while every legacy injection/denial expectation remains intact; this noncanonical tenant/order is explicitly allowed. A separate owner-authorized DELETE/cancellation/erasure case remains available with flags off and no inference grant, proving the reverse census does not block safe lifecycle operations.

**Anchor.** Independently reviewed provider registry and rollout policy plus merge-base diff and exact set identity, not only counts. Production evidence also requires the signed route/eligibility bundle; one commit cannot weaken both the guard and its anchor unnoticed.

### Guard 2 — Versioned config and binding provenance

**Property.** Every new or continued inference uses only the exact approved model/config/evidence/binary/package bundle, with no tenant config path, default-model fallback, or unreviewed retry/substitution.

**Assembly.** CTO T2’s constrained server-owned atomic versioned writer is the only config write chokepoint; launcher effective-config read, CTO T39’s canonical persisted binding, registry resolution, conversation/routine continuation, and frozen route verdict are the consumer assembly. Census covers project/user/system config, environment, saved accounts, plugins, discovery, CLI `--model`, agents, and commands with a red unclassified bucket.

**Mutation matrix.**

| Mutation | Expected result |
|---|---|
| Tenant-writable config changes model or `allow_fallbacks` after approval | RED — schema/digest rejects before launch |
| Persisted binding uses the old shape with no route/model/config/evidence fields or contains malformed provenance | RED — old/unknown shape refuses inference while authorized cancellation/erasure remains available |
| Canonical payload contains duplicate keys, unknown fields, unpaired surrogates, non-finite numbers, negative zero, or unsafe integer/currency values | RED — strict parser rejects before JSONB conversion or digest verification; no coercion, clamping, or silent repair occurs |
| Continue a run whose persisted config/evidence/binary digest differs from current approval | RED — binding mismatch refuses inference while cancellation/erasure remains available |
| Add a second config writer after the compliant server-owned writer | RED — write-site census marks it unclassified |
| Route ALLOW holds but actual response model/endpoint differs or `attempts>1` | RED — precondition holds while the inference property fails |
| Provenance dispatcher checks zero bindings and exits 0 | RED — anti-vacuity floor fails |
| Harness mutation helper cannot apply/report its edit | RED — harness self-check fails |

**Harness rows.** Delete the digest comparison in the suite itself and require RED; also require a guard-that-rejects-everything control to fail. **Must-PASS:** a different synthetic run/tenant using the identical approved bundle and a permitted noncanonical config key order succeeds with the same RFC 8785 digest, while cross-language vectors prove key order/whitespace invariance, NFC/NFD distinction, safe-number handling, and duplicate/unknown-field refusal.

**Anchor.** Signed versioned eligibility bundle, independently reviewed route register, binary SHA-256, and provider-package lock digest outside the writer’s own commit. Set identity and versions are compared, not merely a count or self-computed hash.

### Guard 3 — Atomic per-request cap and settlement

**Property.** Every new model request atomically reserves conservative estimated cost before broker-only decryption or upstream attempt and settles idempotently. Pre-request unknown estimate denies; post-dispatch unknown actual retains exposure in `RECONCILIATION_REQUIRED`, blocks future requests for the affected tenant, and alerts independently; unavailable values never become zero.

**Assembly.** CTO T37’s net-new production broker `reserveOpencodeRequest` is the single pre-decryption/pre-request chokepoint and `settleOpencodeRequest` is the settlement export; CTO T38’s cap-ledger RPCs provide cross-instance row locking and the T29 state machine; adapter request/stream-end/error/cancel/logout/read-back paths are the settlement assembly. Every request type and completion path is census-covered with a red unclassified bucket. Automatic upstream retries are forbidden; only local read-back/settlement retries use the original idempotency key.

**Mutation matrix.**

| Mutation | Expected result |
|---|---|
| Two concurrent requests for one tenant exceed budget when the second arrives | RED — exactly one new request is denied atomically across instances |
| Missing price, tokens, or final cost is clamped to zero | RED — pre-request unknown estimate denies before decryption; post-dispatch unknown actual retains exposure in `RECONCILIATION_REQUIRED`, blocks future requests for the affected tenant, and alerts independently; neither settles as zero |
| Reservation/settlement payload is malformed or a ledger response cannot be parsed | RED — unknown input fails closed and no decryption/upstream attempt occurs; uncertain dispatched exposure is retained |
| Any automatic upstream retry is attempted, with or without a new reservation | RED — `attempts>1` is a route/binding mismatch and stops rollout; local read-back/settlement retry instead uses the original idempotency key and is not an upstream attempt |
| Identical generation/reservation ID and identical canonical payload settle twice | MUST-PASS idempotency control — the original outcome returns with no duplicate transition or financial effect; any second effect is RED |
| Same generation/reservation ID arrives with a different canonical payload | RED — ID/payload conflict denies the conflicting effect and alerts; it is not treated as an identical duplicate |
| Cap check moves after broker-only decryption or upstream attempt; observer samples inside that window | RED — lifetime/order property fails, not merely final state |
| Broker dispatcher checks zero requests and exits 0 | RED — anti-vacuity floor fails |
| Harness stub exits without draining input or mutation helper no-ops | RED — suite detects harness failure under ignored SIGPIPE |

**Harness rows.** Remove the atomic RPC lock in the test harness and require RED; make the grader unable to report a mutant and require RED. **Must-PASS:** for reserved R and known actual A, A<R settles A and releases only verified R−A, A=R releases zero, and A>R retains full A plus incremental exposure A−R and negative headroom −(A−R) while blocking the affected tenant; explicit reported A=0 follows the same arithmetic with provenance, unknown A retains full R in `RECONCILIATION_REQUIRED`, and an identical duplicate returns the original outcome without a second financial effect.

**Anchor.** Independently reviewed tenant budget/policy version, database constraints/RLS, and merge-base diff. Ledger self-hashes or aggregate floors alone cannot certify per-tenant set identity or atomicity.

### Guard 4 — Mandatory production and in-surface telemetry

**Property.** Every route allow/deny and launcher/lease/egress/process-exit/sandbox-internal event is synchronously persisted to the host-local durable outbox with discriminating fields and reaches the mandatory safe-identifier sink, or the affected new request stops and an independent human alert fires. Pre-reservation events append before reservation/decryption; `RESERVED` appends after reservation commit and durable `DISPATCH_INTENT` appends before dispatch commit/send, with unknown commit causing authoritative read-back rather than send/resend; post-dispatch lifecycle/settlement events append as they occur before success acknowledgement or destructive cleanup. Append failure preserves exposure and blocks subsequent new requests rather than rewriting history.

**Assembly.** All route callback branches, `createEngineObservability.emit` and its `defaultSink`, launcher/lease/egress/process-exit call sites, OpenCode in-surface adapter probes, host-local outbox on the persistent mounted volume, `infra/vector.toml` `app_container_warn_filter`, pino/Sentry mirror, and `ops@jikigai.com` alert route form the producer→outbox→extractor→filter→sink→reader chain. The broker/request lifecycle worker is the synchronous L6 consumer returning denial or honest `DEGRADED`/unknown; direct stderr is diagnostic only. W41’s separate native-GitHub-Actions scheduler/synthetic writer/credentials/network/reader/verdict path sends Resend to `ops@jikigai.com` and records a dedicated GitHub acknowledgement issue, independently detecting non-receipt and total/partitioned outages; same-chain events cannot prove themselves. Event-type discovery has a red unclassified bucket.

**Mutation matrix.**

| Mutation | Expected result |
|---|---|
| One denial branch removes its callback | RED — branch census finds missing mandatory emission |
| Marker drops from WARN/ERROR to INFO | RED — actual Vector filter prevents sink reachability |
| Sink exception is swallowed and requests continue | RED — fail-loud/stop-new-request property fails |
| Local outbox append fails, or only the failed telemetry chain reports its own outage | RED — the broker/request lifecycle worker returns synchronous L6 denial or honest DEGRADED/unknown and blocks subsequent new requests while W41 independently reports non-receipt through Resend/GitHub; direct stderr is diagnostic only and same-chain proof is insufficient |
| Raw `tenantId`/`workspaceId` appears in an event | RED — pseudonymization boundary fails |
| Event payload is malformed, has an unknown identifier shape, or cannot be parsed by the sink | RED — unknown input fails closed and stops new requests |
| Host log exists but in-surface event lacks fields distinguishing parent/child/tool/credential/egress hypotheses | RED — blind-surface discrimination fails |
| Telemetry dispatcher checks zero events and exits 0 | RED — anti-vacuity floor fails |
| Harness sink no-ops or failable stub exits without draining input | RED — suite detects the harness defect |

**Harness rows.** Break the suite’s sink spy and require RED; prove a sink that rejects every event cannot pass. **Must-PASS:** a different reviewed pseudonymous identifier format and noncanonical event ordering reach the sink with all required fields and no raw identifier, while pre-reservation, dispatch-intent, and post-dispatch events preserve their required append order and unknown commit outcomes remain honest rather than being acknowledged as success.

**Anchor.** Independently reviewed op-contract/alert rule and recipient, actual Vector filter, local-outbox failure evidence, W41 known-bad non-receipt/total/partitioned outage evidence, and a known-bad event received/acknowledged outside the emitting commit. Emission or same-chain alerts alone are not the anchor; the five-minute heartbeat remains `design-target` until W41 passes.

### Guard 5 — Exact-host effective egress

**Property.** Every credential-bearing request uses only reviewed exact hosts, and DNS/refusal/infrastructure ambiguity is never counted as proof of enforcement.

**Assembly.** Route `egressHosts`, reviewed evidence records, synthetic-only `buildOpencodeEnvironment` comparison, `createOpencodeRuntimeLauncher`, sole-broker connection establishment, DNS/A/AAAA/SNI/certificate checks, redirect/retry handling, `cron-egress-resolve.sh` `ALLOWLIST_FILE`, `cron-egress-nftables.sh` `RESOLVE_SCRIPT`/`CIDR_FILE`, and postapply/in-container probes cover validation, inference, fallback, upstream, and telemetry sinks with a red unclassified bucket. Production credential-bearing traffic uses the broker, not direct env-shaped delivery.

**Mutation matrix.**

| Mutation | Expected result |
|---|---|
| Add a second unapproved host after a compliant first host | RED — exact set-identity check fails |
| Allow host through suffix concatenation or parser disagreement | RED — hostname binding fails |
| Count DNS refusal/infrastructure error as an enforced drop | RED — inconclusive result fails closed |
| Host/IP/SNI/certificate input is malformed or a DNS response cannot be parsed | RED — unknown input fails closed and is never treated as reviewed egress |
| Redirect or retry reaches an unapproved destination | RED — identical checks on every hop fail |
| Egress occurs without matching generation/trace evidence | RED — correlation property fails |
| Probe dispatcher checks zero hosts and exits 0 | RED — anti-vacuity floor fails |
| Harness probe stub no-ops or cannot report its edit | RED — harness self-check fails |

**Harness rows.** Remove the negative control from the suite and require RED; make all hosts unacceptable and require the must-PASS control to fail. **Must-PASS:** a reviewed exact hostname with a different synthesized approved IP and noncanonical answer ordering succeeds when certificate/SNI checks pass.

**Anchor.** Independently reviewed vendor evidence plus measured pinned-image traffic and exact set identity/merge-base. Declared default-deny flags or a kit manifest alone are not anchors.

### Guard 6 — Immutable web-2 delivery and boot proof

**Property.** Running web-2 receives the identical reviewed static file only through a coherent image and gated replacement, with installed-file/boot/probe proof. Report-only proof may record and alert but never itself drains, blocks, or removes a host from rotation; any drain comes only from a pre-existing independent gate with separate attribution.

**Assembly.** `local.host_script_files` → Dockerfile host-script bake → cloud-init extraction → `soleur-host-bootstrap.sh` `STAGE=assert` → reviewer-gated `jobs.web_host_replace` strict post-apply proof loop → `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh` with `BOOT_TRAIL_STRICT=1`, exact `BOOT_TRAIL_HOST_NAME`/optional `BOOT_TRAIL_HOST_ID`, and replacement-bound `BOOT_TRAIL_SINCE` → `strict_verdict ready|not_ready|skipped` → installed-file and firewall probes → replacement-bound `fresh_boot_ready`/Actions/Sentry boot trail. web-1’s existing apply is separate; every fleet sibling is census-classified with a red unclassified bucket.

**Mutation matrix.**

| Mutation | Expected result |
|---|---|
| Installed file SHA differs from the coherent seed | RED — byte-identity assertion fails |
| Installed mode/owner differs from `0644 root:root` | RED — bootstrap assertion fails |
| Terraform apply is green but new-instance `fresh_boot_ready` is absent | RED — apply-only proof is rejected |
| Web caller leaves strict mode unset or a skipped web read exits 0 | RED — best-effort/skipped output cannot prove replacement readiness |
| Strict reader receives a missing/non-epoch anchor, wrong host name/id, or unparseable event | RED — unknown input and replacement-identity mismatch fail closed |
| Negative probe returns DNS/refusal/infrastructure error and is counted as enforced drop | RED — inconclusive network result fails |
| Static file is added to web-2 hot triggers without a written CTO exception | RED — immutable-delivery boundary fails |
| Strict proof becomes blocking on its first real deploy without a prior report-only PASS | RED — dark-launch sequence and independent verdict requirement fail |
| Report-only strict proof fails and the new check itself drains or blocks the host | RED — report-only observation must leave the host in rotation; only a separately identified pre-existing independent gate may drain, with separate attribution |
| Delivery dispatcher checks zero hosts and exits 0 | RED — anti-vacuity floor fails |
| Harness mutation/helper no-ops or boot-trail reader cannot fail | RED — harness self-check fails |

**Harness rows.** Remove the boot-trail assertion from the suite and require RED; make report-only proof fail and require the host to remain in rotation, then separately prove that any pre-existing independent gate’s drain is correctly attributed rather than charged to the new proof. **Must-PASS:** a different coherent image digest carrying the same reviewed file content succeeds when stock/escrow/connector/boot/probe evidence is complete.

**Anchor.** Merge-base image digest plus independently reviewed workflow, stock/escrow/connector approvals, and new-instance boot trail outside the delivering commit. A green apply or self-declared hash alone is not the anchor. Operations/Infrastructure performs the authorized write while W45’s independent read-only verdict surface examines Actions, Sentry, host, volume, origin, and host-key evidence through GitHub Actions, Sentry, Hetzner, and Cloudflare APIs with no SSH; known-bad and canary writes likewise use separate authorized actors and independent readers, with no AP-024 waiver granted. Report-only evidence never itself drains rotation.

## Given/When/Then Test Scenarios

Write these failing tests before the corresponding implementation. Fixtures use synthesized tenants, decoy credentials, and synthetic content only. Run affected files through `cd apps/web-platform && npm run test:ci -- <paths>`; infrastructure/probe suites use their existing shell runners, followed by CI’s required `test` check on the pushed head.

| ID | Given | When | Then | Evidence surface |
|---|---|---|---|---|
| TS1 | A synthesized provider shape is valid but actor/tenant/rollout eligibility is absent; separately, an owner requests lifecycle cleanup with flags off | A forged direct POST bypasses the client, a non-owner attempts DELETE, and the owner attempts DELETE/revoke/cancel/reconcile/erase | The POST and non-owner DELETE deny before validation/encryption/upsert/deletion with safe denial telemetry; the owner’s safe lifecycle operations remain available without an inference grant or decryption; `/api/keys` is unchanged | `test/api-services-openrouter.test.ts` |
| TS2 | OpenRouter is registered for hosted OpenCode | Legacy service tokens, env, argv, prompt, and tool census are derived | No legacy injection occurs, `EXCLUDED_FROM_SERVICES_UI` is not used, and legacy tools still explicitly deny the key | `test/agent-env.test.ts`, `test/agent-sandbox-credential-deny.test.ts`, `test/sandbox-credential-deny-argv.test.ts` |
| TS3 | An approved config bundle exists | A tenant edits config, a second writer appears, or a continued binding has an old digest | Atomic schema/digest checks refuse inference; authorized cancellation/erasure still works | `test/opencode-model-config.test.ts`, migration 209 tests, dispatch/registry tests |
| TS4 | Two app instances receive concurrent requests for one default-zero tenant | The second request would exceed budget | Atomic reservation denies exactly one new request; no broker-only decryption or upstream attempt occurs before reservation | `test/opencode-cap-ledger.test.ts`, migration 208 concurrency tests |
| TS5 | Price/tokens/estimate are unavailable before a request, or actual cost becomes unavailable after dispatch | Broker reservation and settlement process the respective pre-request and post-dispatch cases | Pre-request unknown estimate denies before decryption with no hold; post-dispatch unknown actual enters `RECONCILIATION_REQUIRED`, retains exposure, blocks future requests for the affected tenant, and alerts independently; neither settles as zero | `test/opencode-inference-broker.test.ts`, `test/opencode-cap-ledger.test.ts`, `test/server/cost-writer-unpriced.test.ts` |
| TS6 | Two synthesized tenants and positive decoy controls run in the exact image | Parent/child/tool processes, same-UID inspection, files/proc/argv/logs/sessionDB, and lifecycle races are probed through the existing credential gauntlet and in-surface probes | No cross-tenant/parent read or credential visibility occurs; any positive control stops rollout and invokes full #9773 | `test/opencode-credential-gauntlet.test.ts`, `test/opencode-production-observability.test.ts` |
| TS7 | A reviewed host is followed by an unapproved host, suffix variant, redirect, retry, or DNS refusal | Broker and container probes evaluate each hop | Only reviewed exact hosts pass; ambiguity is inconclusive and fails closed, never counted as a drop | `test/web-egress.test.ts`, `infra/cron-egress-enforce-probe.test.sh` |
| TS8 | Route ALLOW precedes spawn and a mandatory outbox/sink then fails | Launch, stream, exit, and reconciliation occur | ALLOW is not called success; the broker/request lifecycle worker returns synchronous L6 denial or honest DEGRADED/unknown and stops subsequent new requests while W41 independently reports non-receipt through Resend and a dedicated GitHub issue to `ops@jikigai.com`; direct stderr is diagnostic only and dispatched exposure reconciles | `test/opencode-production-observability.test.ts`, `test/agent-engine-observability.test.ts` |
| TS9 | Reported, estimated, and unavailable usage arrive late, identically duplicated, or with the same ID and a different payload | Existing NDJSON translation, dispatch/persistence, WS zod parsing, reduction, and rendering run | Provenance survives end to end; unavailable never renders as zero; identical duplicates return the original outcome without duplicate financial effect; ID/payload conflicts alert and create no conflicting effect | `test/opencode-code-adapter.test.ts`, `test/agent-engine-dispatch.test.ts`, `test/ws-usage-update.test.ts`, `test/ws-streaming-state.test.ts` |
| TS10 | A coherent image is applied to web-2 | Bootstrap, strict replacement identity/readiness, boot trail, skipped reads, and positive/negative probes run | Installed SHA/mode/owner match, replacement-bound `fresh_boot_ready` exists, and green apply or skipped exit 0 is insufficient; report-only failure leaves the host in rotation, and only a separately identified pre-existing independent gate may drain with separate attribution | `infra/fresh-boot-parity.test.sh`, `infra/fresh-host-boot-trail.test.sh`, `infra/soleur-host-bootstrap-observability.test.sh`, `infra/web-host-provisioner-parity-mutation.test.sh`, workflow boot-trail evidence |
| TS11 | CLO L1–L3 evidence is missing | Someone attempts real/test credential qualification or customer data | Qualification refuses before credential use; no future DPA is treated as current and no EU route is enabled | Legal gate tests/evidence register; no credential fixture is used |
| TS12 | A separately authorized test credential and synthetic basket become available | Candidate inference returns model/endpoint/retries/latency/streams/cost | Actual identity matches, one attempt is proven, and measured results produce a versioned budget; mismatch invalidates the run | `evidence/candidate-qualification.md`, broker/model-basket suites |
| TS13 | A separately authorized D10-RQ Connect recovery qualification creates an organization but response loss or DB commit failure follows | Timeout, 409, 429, 500, response loss, and commit failure are injected under the D9-specified recovery design | Proven vendor-supported replay/recovery restores encrypted custody without duplicate/stranded orgs; otherwise D10-IMP remains blocked and no dashboard fallback occurs. D9 authors the design only and uses no credential or provisioning | D10-RQ control-plane failure-injection suite specified by `model1-architecture.md` and recorded in `evidence/model1-recovery-qualification.md`; no D9 credential fixture |
| TS14 | All six refusal variants and changed settings/chat screens render in the revised delta approved after OD-02–OD-05, with optional frame 12 only if OD-04 approves it | Keyboard-only, focus, screen-reader labels, errors, reduced motion, and field CWV are evaluated | Every refusal has a usable exit, WCAG 2.2 AA holds, and scrubbed LCP/CLS/INP/FCP/TTFB evidence reaches Sentry through the generalized profile and `openrouter-cwv-field-rum-14417.sh` wrapper | Revised delta `.pen`/screenshots and variant matrices, browser QA, `test/sentry-client-webvitals.test.ts`, CWV follow-through |

## Refusal Registry

The delta and implementation must cover these six variants normatively. Internal IDs are evidence anchors, not customer-facing labels such as “Refusal N of 6.” Copy states the plain reason, impact, and next action without internal gate jargon. Every variant has a keyboard-operable exit and preserves safe cancellation/erasure.

| ID | Trigger and required server effect | Required customer copy and allowed actions | Exit, telemetry, accessibility, and outcome test |
|---|---|---|---|
| R1 — Flag-off / legal hold | Route, credential, customer-data, or legal gate is unresolved: no validation, storage, lease, inference, or content transmission occurs. | State the actual unavailable capability and that no real key or content should be submitted. Offer View status, Return to Connected Services, and Support; do not show a Connect or customer evaluation-example action. | Exit to Connected Services, current status, or Support. Synthetic qualification is operator-only and is not offered as a customer action. Emit safe `route_unavailable` reason without credentials/content. Disabled reason is focusable and announced; Q08 proves no processing and a named exit. |
| R2 — Invalid / rejected key | Distinguish initial-connect rejection, replacement validation failure, runtime rejection, validation timeout/outage, and 429. No replacement success is claimed and no fallback credential is used. | State that the result does not prove the previous key’s current OpenRouter status. Say the previous encrypted version is unchanged only after authoritative local non-promotion read-back; provider, lease, and effective-key states may remain `unknown`. Explain whether corrected-input validation, read-back, rotation, removal, or support is safe; a future retry requires a fresh valid server authorization and successful validation. | Exit to independent local/provider status, rotation, removal, or Support. Telemetry distinguishes 401, validation timeout/outage, and 429. Errors use `role=alert` and focus management; Q08 proves no substitute request and truthful confirmed/partial/unknown states rather than unsupported “active and unchanged” claims. |
| R3 — Model/config/endpoint/binding mismatch | Persisted identity, actual response model/endpoint, config digest, binary/package, policy, or `attempts>1` mismatches: stop inference and all fallback/substitution. Automatic upstream retries are denied. | Show the actual synthesized mismatch category and attempt count, such as “Returned upstream endpoint did not match the approved endpoint; attempts: 2; expected: 1,” with no-success/no-fallback language. Offer separate Review binding, Cancel, Erase, Exit, and Support actions; do not offer an unapproved model or automatic retry. A genuinely new operation requires authoritative read-back and a new reservation. | Exit to binding review, cancellation, erasure, requalification status, or Support. Correlate binding/digest/response/attempt IDs without raw tenancy. Focus moves to the reason and each separately named action; Q08 and TS3/TS12 prove no credential release, alternate request, or automatic upstream retry. |
| R4 — Rotation/removal/provider-revocation failure | Rotation, local deletion, provider disable/revocation/deletion, or offboarding fails or has unknown/partial outcome. No success is claimed without authoritative read-back. | Distinguish confirmed failure, partial completion, and unknown outcome. Show saved ciphertext/credentialVersion, provider, lease/effective-key, dependent-run, in-flight, propagation, backup, and residue states independently as `confirmed`, `partial`, or `unknown`, plus when read-back, bounded rollback, or support is required. Never claim active, unchanged, deleted, rotated, or revoked without evidence. | Exit to authoritative local/provider status, bounded rollback before its recorded deadline, read-back, or Support. Telemetry records operation ID, credentialVersion, local/provider state, and propagation deadline. Confirmation dialog traps and returns focus; Q07/Q08 prove truthful read-back and no false success. |
| R5 — Telemetry/sink failure | Mandatory outbox, pino, Vector, Better Stack, Sentry, database, or alert-recipient path is degraded. Pre-request failure denies before reservation/decryption; post-dispatch failure preserves exposure and blocks subsequent new requests while safe reconciliation/cancel/erase continues. | Say “New work is paused because a required safety check is unavailable. Already-started work may still finish; its status and usage are shown separately.” Do not tell the customer to alert ops or claim an alert was delivered. Offer separate health, incident status, cancellation, erasure, Support, and Exit actions. | Exit to health/incident status, cancellation, erasure, Support, or Exit. W41 independent dead-man evidence records alert delivery as `confirmed`, `unconfirmed`, or `unknown`; in-flight exposure reconciles exactly once. Live-region health status and keyboard exit are tested during pre-spawn, mid-stream, settlement, cancellation, and erasure failures across outbox/pino/Vector/database/sink/recipient partitions. |
| R6 — Cap reached / cost unavailable | Distinguish Soleur budget 403, OpenRouter credit 402, OpenRouter/OpenCode/other rate-limit 429, pre-request unknown estimate, post-dispatch unknown actual, and late/duplicate settlement. Pre-request denial admits no hold or dispatch; post-dispatch exposure is retained and only future requests for the affected tenant are blocked. | Say “stop new requests,” never maximum final spend, and state the actual reason, such as provider credit exhausted. Show settled spend, in-flight count/estimated exposure, UNKNOWN cost, an actual synthesized reset timestamp or `UNKNOWN`, possible excluded fees, late usage, and customer-paid overage separately. For BYOK, state that the customer pays OpenRouter directly for all usage, including dispatched/in-flight and late-reported usage and any resulting overage; do not present those terms as Model 1 terms. Offer separate View usage, Review explicit budget/extension, Support, and Exit actions. Soleur’s ledger records each request once; reconciliation updates Soleur’s records, not OpenRouter’s invoice. | Exit to usage, authorized budget review, reset status, Support, or Exit. Telemetry distinguishes budget 403, provider credit 402, each 429 class, pre-request unknown estimate, post-dispatch `RECONCILIATION_REQUIRED`, and late/duplicate correction. Q10 proves any authorized extension atomically updates policy and all displays; late settlement remains idempotent and negative headroom clearance requires the reserved approver. |

## Status, Degraded-Mode, and Interaction Contracts

- **Independent status dimensions:** project credential-row validity, effective lease, route eligibility, dependent-run state, local deletion, provider revocation, offboarding, and telemetry health independently through settings/WS/chat with authoritative read-back and an explicit `unknown` state. Never infer “connected,” “unchanged,” “stopped,” or “revoked” solely from a request’s success or failure response.
- **Structured errors and retry policy:** define reason codes and idempotency behavior for 401, 402, 403, 404, 409, 429, 500, timeout, DNS/redirect, mid-stream failure, concurrency, response loss, and unknown commit outcome. Copy states that automatic upstream retry is always denied and `attempts>1` is a mismatch. Local read-back/settlement retry uses the original idempotency key after authoritative read-back and is not an upstream attempt; a genuinely new operation is allowed only after the prior attempt is terminal or reconciled, with current grant/credential versions and a new reservation. Test concurrent rotation/removal/budget approval and response-loss/read-back cases; duplicate submissions never create duplicate effects.
- **Degraded-mode journey matrix:** for environment credentials, saved accounts, plugins, discovery substitution, default models, Auto Router, direct SDK use, and legacy injection, show the denied alternative, prove no request or credential release, and provide a safe action/exit/support path. Synthetic env shape remains visibly non-production and unreachable to customers. Primary and fallback/degraded paths are separate user journeys, not only technical negative tests.
- **Per-screen interaction specification:** for the revised delta approved after OD-02–OD-05, record entry trigger, tab order, Enter/Space behavior, visible focus, initial focus/trap/inert background/Escape/return focus for removal confirmation, accessible names/descriptions, live-region/`role=alert` and focus management for errors/refusals, accessible disabled reasons, reduced motion, contrast, and target size. Use reusable layouts plus normative R2/R3/R4/R5/R6 variant matrices; optional frame 12 and any additional variant PNGs require OD-04 approval. The original baseline and currently committed delta are non-normative. Static PNGs and contrast checks do not certify WCAG or keyboard/screen-reader behavior; independent implementation and browser verification are required.

## Visibility and Authorization Matrix — Proposed for Operator/CPO/CFO/CLO Ratification

This matrix implements the operator’s earlier value-focused-UI decision without hiding required notices. It is **pending OD-02 and the other reserved approvals** and does not authorize dynamic routing, public financial claims, or production processing. Internal “Model 1/Model 2” labels are not customer-facing AI model names; OD-02 must choose clear offering names.

| Surface | Visible customer information | Authorization and lifecycle boundary | Internal-only information |
|---|---|---|---|
| Connected Services / BYOK | OpenRouter and the Preview candidate’s unapproved status, including exact version/Labs status, modified-license and embedded-hosted-use uncertainty, training/retention/human-review/ZDR/opt-out exceptions, provenance/attribution, endpoint/region/EU+ZDR uncertainty, and the statement that Soleur does not currently represent no-training or ZDR treatment as applicable. Future-conditional broker validation/storage/decryption/content processing, region, cap, availability, and model-change notices; no marketplace or promotional campaign. | Server-minted candidate/`credentialId`/monotonic `credentialVersion` and short-lived validation grant precede raw-key receipt; broker validation precedes non-active encrypted storage; locked promotion issues a separate version-bound inference grant. Every content read/dispatch/prompt/tool/persistence/telemetry/transmission boundary rechecks the current grant and full tuple with fresh membership/role. Withdrawal blocks the next boundary and new transmissions while dispatched exposure reconciles; safe delete/revoke/cancel/erase remains available. Automatic upstream retries are denied. | CTO/CLO/CPO gate IDs, detailed approval metadata, internal refusal IDs, catalog-tag analysis, and qualification evidence stay in runbooks/evidence rather than customer copy. |
| Hosted run and status | Approved exact model/endpoint only after qualification, exactly one upstream attempt and no automatic retry, data class/region, reported/estimated/unavailable cost, settled spend, in-flight exposure, UNKNOWN cost, actual reset timestamp or `UNKNOWN`, possible excluded fees, late usage, and BYOK customer-paid overage. Soleur’s ledger records each request once; reconciliation updates Soleur’s records, not OpenRouter’s invoice. | Stable persisted binding and current signed approval bundle govern identity; each new operation revalidates stable fields and obtains current credential/grant versions, a new lease, and a new reservation after authoritative read-back. Every attempt requires grant, complete tenancy tuple, atomic reservation, and independent telemetry health. Runtime substitution and `attempts>1` are refused. Unknown status is shown as `confirmed`, `partial`, or `unknown`, never connected, unchanged, or zero-cost by default. | Raw tenant identifiers, credential material, prompt/content payloads, internal digest inputs, socket capabilities, and detailed incident hypotheses remain restricted to reviewed telemetry/evidence surfaces. |
| D9 / D10-RQ / D10-IMP managed onboarding | Managed execution is currently unavailable. D9 architecture, this design, and any BYOK evidence, qualification, grant, or authorization do not approve D10-RQ or D10-IMP, managed processing, recharge, or customer content. In a future managed flow, the customer would not paste or manage keys; Jikigai would store, rotate, and revoke them, and those operations would still exist. Payment, recharge, credits, taxes, fees, refunds, overage, support, and liability are `UNCONFIRMED` until executed vendor terms and the customer order form permit them. | D9 is design/estimate only with no provisioning or commercial qualification. D10-RQ is a separately authorized minimal recovery-qualification slice using exact authorized test organization/credential and synthetic content. D10-IMP begins only after D9, D10-RQ PASS, BYOK evidence/incident review, written commercial terms, Gate A, and explicit operator/CPO/CTO/CLO/CFO approval. BYOK grants never imply Model 1 approval. | Connect beta/entitlement details, parent-key custody architecture, recovery failure analysis, and commercial negotiation evidence remain in architecture/legal artifacts. |
| Support and offboarding | Existing Segment B support channels, local versus provider revocation/deletion states, issued leases, in-flight work, propagation up to 300 seconds as a target rather than guarantee, backups, transient residue, and retention expiry. | Owner-authorized delete/revoke/cancel/reconcile/erase remains available with flags off and no inference grant. W38 records requested/pending/confirmed/failed/unknown states and confirms completion only when every required local/provider/in-flight/retention/backup/residue check is confirmed or evidenced not applicable. Q12 requires CPO-approved owner, response target/template, start clock/timezone, and escalation/update cadence before publication. Five-business-day offboarding is a target, not an SLA; failed or unknown operations never report success. | Internal incident/approval metadata and gate checklists remain in support runbooks rather than customer-facing copy. |
| Budget authority | Default-zero `UNCONFIGURED`, policy version, tenant type/ID/grain, currency/limit/period, settled spend, held exposure, reconciliation state, region/data class, effective/review-due/last-updated times, actual reset timestamp or `UNKNOWN`, and possible excluded fees. | Only the reviewed privileged budget writer in `app/api/admin/opencode-budget/route.ts` may activate or extend policy, using server-derived actor/tenant scope, expected-version locking or serializable activation, one active policy per tenant/type, and append-only old/new payload hashes. OD-10 must name founder-versus-Soleur approvers, independent approval/version/reset/overage rules, and negative-headroom clearance; clients never supply authoritative tenant IDs or approver identity. | Approval metadata, evidence bundles, internal approver identities, and negotiation details remain in restricted finance/architecture artifacts. |
| Synthetic qualification | Synthesized tenant/content markers, decoy credentials, fixed candidate status, and explicit non-production labeling. Synthetic qualification is operator-only and is not offered as a customer action or recovery path. | No customer grant, real credential, customer content, production flag, production validation, or production inference is used. Synthetic env shape and the deterministic decoy broker port are unreachable to customers and never fall back to a real provider. | Detailed gauntlet fixtures, mutation matrices, internal gate IDs, and approval checklists remain in evidence artifacts. |
| Public financial claims | No public edit is authorized by this plan. The complete claim census records existing “hard cap,” “no automatic overage,” “never above,” and “stops in-flight billing” wording that must be substantiated or remediated before reuse. | OD-08 requires an explicit choice among a separate remediation plan, expansion of #14404, or substantiation of existing claims, with fresh scope/estimate and operator/CPO/CFO/CLO review plus CTO review for ADR edits. Current planning artifacts do not authorize public pages, outreach, battlecards, roadmap, or legal-copy changes. | The complete path/anchor inventory and review evidence remain in `review-consolidation-2026-12-20.md` §5 rather than becoming new customer copy by default. |

## Task Design

```yaml
tasks:
  - task: openrouter-dpa-transition
    trigger: "Dedicated follow-through tracker on the existing daily sweeper from 2027-01-03T00:00:00Z; the notify-only probe distinguishes the pre-effective review from the 2027-01-10 effective-date review."
    services: "Reads committed account/order-form instrument evidence and official vendor terms through authenticated read-only repository/vendor probes; writes only a bounded verdict comment on the dedicated tracker."
    next: "Nothing automatic. ACTION REQUIRED routes to CLO/operator; the probe never exits 0 or 1 and never closes a legal tracker."
    human_reentry: "CLO/operator records both reviews, closes the tracker, and removes its follow-through label; any missing instrument keeps production blocked."
    dedupe: "One dedicated tracker per account/order-form stack with an immutable instrument-version/effective-date key; the transition window is bounded and the label is removed after human closure rather than running an indefinite watch."
    source_dedupe: "not a ticket source"
  - task: openrouter-cwv
    trigger: "Dedicated tracker #14417 on the existing daily sweeper at deploy+1d, with the probe window pinned strictly after the exact deploy timestamp."
    services: "Reads Sentry vital-bearing pageload transactions using SENTRY_ACTIONS_RO_TOKEN through the generalized versioned profile and `scripts/followthroughs/openrouter-cwv-field-rum-14417.sh` wrapper plus committed release/scrub evidence; writes a bounded technical verdict comment."
    next: "Exit 0 closes only on exact post-deploy release/route, all five LCP/CLS/INP/FCP/TTFB vitals, transaction/span/breadcrumb scrub proof, and positive liveness the old artifact cannot produce. Exit 1 = FAIL/regression, exit 2 = transient/not yet, exit 3 = CANNOT ESTABLISH; all leave the tracker open and route action to CPO/COO. Raw body dumps are prohibited."
    human_reentry: "CPO/COO can redirect, hold, or close the tracker and remove its label; a single-session vital never pages."
    dedupe: "Immutable release+route+deploy-timestamp key, start= strictly after deploy, and event-ID precheck prevent duplicate transactions or an old artifact from satisfying the probe."
    source_dedupe: "not a ticket source"
  - task: opencode-telemetry-deadman
    trigger: "Independent native-GitHub-Actions schedule every 5 minutes plus manual dispatch of `scheduled-opencode-telemetry-deadman.yml`; no dependence on Inngest or the web watchdog clock."
    services: "Runs the dedicated synthetic writer through the real producer/outbox chain, then an independent reader with separate credentials/network and local health read-back. Sends classified Resend verdicts to ops@jikigai.com and records a dedicated GitHub acknowledgement issue."
    next: "No automatic enablement or closure. Missing heartbeats, rising local denial counters, and known-bad non-receipt produce independent verdicts; simultaneous GHA/Resend outage remains a residual requiring an operator-accepted external human path."
    human_reentry: "A comment on the dedicated `ci/opencode-telemetry-deadman` issue followed by `gh workflow run scheduled-opencode-telemetry-deadman.yml`; arming requires two consecutive complete synthetic PASS observations and a known-bad human-path test."
    dedupe: "failureClass+instanceId+slot across issue title and Resend subject; retirement requires a reviewed replacement monitor already armed and observed."
    source_dedupe: "not a ticket source"
    markers: "state=armed; state=fired failure=<class>; state=outcome verdict=<pass|fail|unknown>; state=disarmed reason=<reviewed-retirement>"
  - task: opencode-telemetry-quota
    trigger: "Scheduled `scheduled-opencode-telemetry-quota.yml` plus manual dispatch after the measured baseline exists."
    services: "Uses read-only Better Stack and Sentry APIs to measure ingest rate, cardinality, retention consumption, Sentry error/transaction/span/CWV volume, alert capacity, expected transaction volume, and live headroom."
    next: "Versioned leading warning/critical thresholds alert before hard quota exhaustion; 429, dropped events/spans/transactions, retention expiry, and alert-route capacity failure remain visible. No vendor upgrade is automatic."
    human_reentry: "COO/CFO reviews measured headroom and any separate upgrade decision; W41 independently proves non-receipt rather than owning quota measurement."
    dedupe: "metric+thresholdVersion+observationWindow across monitor output and evidence/telemetry-quota.md."
    source_dedupe: "not a ticket source"
  - task: opencode-strict-boot-verdict
    trigger: "Future dedicated tracker on the daily sweeper at earliest=<actual-deploy>+1d in full ISO-8601 UTC, plus manual dispatch of `scheduled-opencode-strict-boot-verdict.yml`. Issue filing is held until the deferral triple test and six-month plausibility are verified."
    services: "Uses read-only GitHub Actions, Sentry, Hetzner, and Cloudflare APIs to verify replacement-bound run anchor, exact host ID/name, volume identity/preservation, coherent image origin/digest, recaptured host key, installed-file SHA-256/mode/owner, and fresh_boot_ready. No SSH or dashboard-only evidence."
    next: "Exit 2 = NOT YET when no qualifying deploy/window exists; exit 3 = CANNOT ESTABLISH for credential, identity, skipped, truncated, or unreadable evidence; exit 5 = ACTION REQUIRED when a real report-only PASS is ready for separate promotion review or a real FAIL needs remediation. Never exit 0 or 1; the sweeper never auto-closes the tracker or promotes blocking behavior. Report-only proof never drains rotation."
    human_reentry: "COO comment followed by workflow dispatch; COO closes the tracker and removes follow-through only after accepting evidence. Any later blocking promotion requires a separate CTO-reviewed change."
    dedupe: "hostId+deployTimestamp+proofVersion across workflow and tracker; retirement requires COO closure, label removal, and a link to the separate promotion decision."
    source_dedupe: "not a ticket source"
    markers: "state=report_only; state=outcome outcome=<pass|fail|unknown>; state=disarmed reason=<coo-accepted-retirement>"
    enrollment_gate: "After dedicated issue number NNNN is assigned, rename probe/suite to opencode-strict-boot-verdict-NNNN.sh and .test.sh, land workflow credential wiring, update plan/tasks/WBS, and record actual deploy timestamp. Add HCLOUD_TOKEN_READONLY to scheduled-followthrough-sweeper.yml before enrollment; GH_TOKEN, SENTRY_ACTIONS_RO_TOKEN, CF_API_TOKEN, and CF_ACCOUNT_ID are already wired. Missing/rejected credentials produce exit 3. Credential provisioning is a separate operator action and is not approved here."
```

## Follow-Through Enrollment

- **Separate trackers are mandatory.** The sweeper honors only the first directive in an issue body, and legal transition, CWV, strict-boot, and dead-man closure have different verdict contracts. Do not put any of these directives on #14404 or share a tracker between them.
- **Tracker record verified 2026-12-20:** DPA tracker **#14416** and CWV tracker **#14417** are OPEN with automated priority/type/domain triage labels, but their bodies explicitly confirm no `follow-through` label or directive; both remain deliberately **unenrolled** until their probes land, the plan/tasks carry the exact paths, and the real sweeper dry run succeeds. #14416’s tracker-named DPA probe matches the plan. CTO T42 now selects the shared versioned CWV profile plus issue-required `openrouter-cwv-field-rum-14417.sh` wrapper and suite, resolving the naming conflict technically; #14417’s body and the plan must still be aligned before enrollment.
- **DPA probe:** dedicated tracker **#14416**, probe `scripts/followthroughs/openrouter-dpa-transition-14416.sh`; earliest `2027-01-03T00:00:00Z`; notify-only exit 2 = NOT YET, 3 = CANNOT ESTABLISH, 5 = ACTION REQUIRED, never 0/1. It checks current account-specific instruments and transition evidence again on 2027-01-10. Its suite pins the never-0/never-1 invariant, bounded comments, credential refusal, and human closure. Legal judgement cannot be automated.
- **CWV probe:** dedicated tracker **#14417**, using the generalized `scripts/followthroughs/cwv-field-rum-9178.sh` profile behind `scripts/followthroughs/openrouter-cwv-field-rum-14417.sh` and its wrapper suite; earliest `<actual-deploy>+1d` in full ISO-8601 UTC; `secrets=SENTRY_ACTIONS_RO_TOKEN`, already wired in `.github/workflows/scheduled-followthrough-sweeper.yml`. Exit 0 requires exact post-deploy release/route, all five LCP/CLS/INP/FCP/TTFB vitals, transaction/span/breadcrumb scrub proof, and positive liveness the old artifact cannot produce; exit 1 = FAIL/regression, exit 2 = transient/not yet, exit 3 = CANNOT ESTABLISH, and all leave the tracker open. Pin `start=` strictly after deploy and replace raw body dumps with bounded classified errors. `test/sentry-client-webvitals.test.ts` remains existing evidence and is edited only if sampler behavior changes. Before enrollment, update #14417 to name the shared implementation plus wrapper and exact route/release/liveness expectations, then dry-run the real sweeper and inspect the actual `exit=` line/output tail.
- **Strict-boot verdict:** no dedicated issue exists yet and none may be filed until the deferral triple test, including approximately six-month plausibility, is verified. The required future title is `follow-through: OpenRouter strict-boot report-only verdict and promotion review`, with initial labels `priority/p2-medium`, `type/chore`, `domain/engineering`, and `meta/machinery`. COO/Operations engineering owns technical closure with CPO consulted on user impact; a separate CTO-reviewed change is required for blocking promotion. After number NNNN is assigned, use `scripts/followthroughs/opencode-strict-boot-verdict-NNNN.sh` and `.test.sh`, `.github/workflows/scheduled-opencode-strict-boot-verdict.yml`, and `evidence/strict-boot-verdict.md`. `opencode-strict-boot-verdict-14404.sh` is withdrawn and no placeholder is created. Exit 2 = NOT YET, 3 = CANNOT ESTABLISH, 5 = ACTION REQUIRED, never 0/1; the sweeper never auto-closes or promotes. Add `HCLOUD_TOKEN_READONLY` to `scheduled-followthrough-sweeper.yml` before enrollment as a separate operator action; missing/rejected credentials produce exit 3. Q05C/W45 remains UNESTIMATED.
- **Independent dead-man acknowledgement:** the dedicated `ci/opencode-telemetry-deadman` issue and Resend recipient are technical recommendations only, not authorized actors or recipients. OD-09 requires operator/CPO authorization of people, credentials, recipient, and blast radius before arming. Arming additionally requires two consecutive complete synthetic PASS observations and a known-bad human-path test; simultaneous GHA/Resend outage remains a residual requiring an operator-accepted external human path. No issue, label, directive, or monitor is armed by this plan.
- **All directives** are unfenced at column 0 with full ISO timestamps. Dry-run the real sweeper on the branch with `gh workflow run scheduled-followthrough-sweeper.yml --ref <branch> -f dry_run=true`, arm a watch in the same turn, and read the tracker’s actual `exit=` line/output tail. Fixture suites alone are insufficient.
- Probe headers state credential posture and retirement references. Failable stubs drain input and suites run with SIGPIPE ignored. No probe uses the retired personal Sentry credential, `: "${VAR:?}"`, unbounded `/events/` reads, raw response-body dumps, or dashboard eyeballing.
