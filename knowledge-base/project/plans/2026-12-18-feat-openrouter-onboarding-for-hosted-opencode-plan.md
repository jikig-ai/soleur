---
title: "feat: OpenRouter onboarding for hosted OpenCode"
date: 2026-12-18
slug: feat-openrouter-hosted-opencode
branch: feat-openrouter-hosted-opencode
issue: 14404
closes: 14404
type: feat
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# OpenRouter onboarding for hosted OpenCode

## Overview

Plan a phased OpenRouter provider onboarding for hosted OpenCode: complete shared customer-production prerequisites, add one fixed-model customer-BYOK route using the existing custody, lease, egress, settings, and audit interfaces, then design Soleur-paid Model 1 managed execution separately. Keep real credentials and customer data behind the existing deny gates throughout planning and synthetic qualification.

## Research Insights

### Premise Validation

- #14404, parent Epic #13980, and dependency #9773 are OPEN with no closing PR references. #14165 and #14216 are MERGED; #14403 is OPEN and draft and authorizes planning/synthetic qualification only.
- Initial collision checks returned exit 10 only for the current PR #14403 with `foreign=none`. The refreshed check still found no duplicate OpenRouter PR, but reported three foreign `test-all.sh` processes in `feat-one-shot-14247-sentry-dataset-errors` (PIDs 4084210, 4084212, 4104984). Those processes are left untouched; affected suites and CI’s required `test` check will be used instead of a competing full battery.
- Code claims were first checked at `5a8e1d872440`, then revalidated at newer `origin/main` `1921819ef80589a824c93931f58918fe2ce57fbf`. The feature branch merged that ref as `efa5f9b24b`; finalization must re-check for newer changes.
- `origin/main` contains the route table, empty env-shape approved set, `collectOpencodeRouteBlockers`, parameterized `createOpencodeByokProviderForUser`, `PROVIDER_CONFIG`, and `/api/services` handlers. `/api/keys` allows only Anthropic/OpenAI. Bounded search found no OpenRouter implementation under `apps/web-platform`.
- ADR-349 is `adopting`: route config is the eligibility chokepoint, proxy-first credential injection is planned/not built, qualification is synthetic-only, and the binary is pinned at v2.5.1. Its divergence record was read; it has no separate Alternatives Considered heading.
- ADR-030 is `accepted`. Approach A and deferred B/C escape hatches were read, plus the 2026-12-14 addendum requiring per-tenant Model-1 keys, leasing, per-call caps, vendor gating, and revocation/rotation. BYOK needs no addendum. A vendor unable to provide equivalent per-tenant attribution keeps Model 1 disabled.

### Property List

1. An approved customer can connect an OpenRouter credential through existing hosted settings after all gates pass.
2. Provider/model/billing eligibility remains default-deny until the exact route and register cell are confirmed.
3. Credentials are encrypted, tenant-scoped, leased per run, and absent from tenant tools, files, argv, and logs.
4. Egress is limited to reviewed hosts and accepted residency/data-class constraints.
5. Usage, cost, errors, eligibility, and cap behavior are observable without a parallel telemetry stack.
6. Model 1 attributes spend and revocation per tenant and enforces the founder’s cap semantics.
7. Connection, rotation, revocation, error, onboarding, and spend-approval flows are complete and honest about current availability.

### Cut List

- **Parallel `/api/keys` write path → customer credential connection:** cut. Generic Connected Services `PROVIDER_CONFIG` + `/api/services` covers it; use one write path only.
- **New key-custody subsystem → encrypted tenant credential storage:** cut. Existing `api_keys` and `createOpencodeByokProviderForUser` cover it; add provider registration, validation, migration, and tests only.
- **New credential-delivery framework → safe per-run injection:** cut. Launcher, lease path, deny census, and gauntlet structure cover it; retain provider-specific evidence and any proven proxy need.
- **New egress-control subsystem → reviewed host/region enforcement:** cut. Route `egressHosts` and reviewed evidence cover it; add OpenRouter hosts and records only.
- **New observability pipeline → usage/eligibility/error visibility:** cut. Existing route-decision events, settings enumeration, and usage translation cover it; wire the missing production sink as shared work and add fixtures.
- **Duplicate wireframe generation → complete UI flows:** cut. The approved 11-screen `.pen` and screenshots cover it; verify against the final plan instead of regenerating.
- **Provider marketplace / full routing engine / automatic failover → no required property:** cut as explicit non-goals.
- **OpenCode binary bump → model compatibility:** conditional only. Keep disabled unless compatibility evidence fails; a bump requires requalification and re-estimation.

### Value-Proposition Measurement

The claimed saving is engineering reuse, not a measured runtime performance saving. Actual hours saved cannot be measured before implementation and remain a hypothesis, not the sole justification for a mechanism. Measure during Phase 1 by comparing actual provider-onboarding time with the 3–5-day increment and logging every new subsystem that proves necessary. Existing interfaces are justified independently by the Property List and Cut List.

### Stack Skills

- `soleur:typescript-node` — matched TypeScript signatures and loaded.
- `soleur:nextjs-react` — detector printed `stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=absent`; loaded. Package versions: Next `~16.4.6`, React `^19.1.0`, React DOM `^19.3.0`; affected router is App Router.
- AI-elements detector printed `AI_CHAT_SCREEN=no reason=no-ai-sdk`; this is credential/settings/onboarding UI, not an AI chat screen, so that skill is not loaded.
- Mastra detector printed `stack=none`; no Mastra skill or privacy preflight applies.
- Flutter, Rust, Elixir, Swift, Kotlin, and PHP signatures were absent. `apps/keyward/host/go.mod` detected Go with no local `stack: go`/`golang` agent. Agent-finder recommended zero installs for #14404 because that module is unrelated to this TypeScript feature; leave Go uncovered for a future Go-specific task.

### Repo Research Map

- **Provider write path:** reuse `lib/types.ts` `Provider`, `server/providers.ts` `PROVIDER_CONFIG`/`SERVICE_PROVIDERS`, `app/api/services/route.ts`, `server/token-validators.ts`, and `server/byok.ts` encrypt/decrypt/zeroize. Keep `app/api/keys/route.ts` untouched if `/api/services` is selected. Candidate migration is `207_openrouter_api_key_provider.sql` plus down/verify/test files; do not edit historical migrations. Expected count transitions: provider config 15→16, service providers 13→14, DB check 16→17, firewall hosts 123→124.
- **Cross-consumer decision:** `PROVIDER_CONFIG` also feeds legacy `agent-runner.ts` service tokens, `agent-env.ts` allowed env vars/system prompt, and sandbox deny census. Decide explicitly whether legacy OpenRouter injection is intended or excluded; `EXCLUDED_FROM_SERVICES_UI` also removes the write path and is not a free exclusion. Update derived census/argv/prompt tests and `infra/cron-egress-allowlist.txt` plus its exact-count test.
- **BYOK lease:** `createOpencodeByokProviderForUser(userId, providerId)` filters tenant/provider/valid rows, decrypts v1/v2, zeroizes plaintext, and issues short mode-locked leases with logout latch. Add direct production-loader, missing/invalid/rotation/delete/logout/no-fallback tests. Lease refresh does not revoke an issued lease or in-flight request.
- **Route/launcher:** frozen route table, branded resolver, exact identity/billing locks, full model string to `-m`, minimal HOME/XDG env, and pinned binary are reusable. Every current route is config-off and every model ID is a fixture. Add one real model/route/register cell/credential shape/exact hosts and initially conservative residency.
- **Second-order sandbox:** derived credential census and branded root checks exist, but no bwrap/OS boundary wraps OpenCode’s own child/tools. Membership is not enforcement. Full #9773 or a CTO-recorded measured equivalent is required before real credentials.
- **Egress:** route host validation and reviewed-record schema exist, but `REVIEWED_OPENCODE_EGRESS_RECORDS` is empty. Direct env-shaped traffic is not endpoint-asserted in the launcher and evidence authorization is not network enforcement. Add exact host evidence and container firewall proof.
- **Settings/UI:** settings GET computes eligibility rows/blockers, but production fact loaders are stubs and the React client ignores `routeEligibility`/context/reason fields. Connected Services needs flag-off gating, remove confirmation, local-vs-provider revocation copy, and dependent-run messaging. Managed onboarding and monthly budget/estimate/written-extension backends do not exist.
- **Usage/cost:** NDJSON→`EngineUsage` translation exists, but no OpenCode WS mapper, `persistTurnCost` caller, per-tenant attribution, or cap accumulator exists. Do not copy Codex’s non-reported-cost-to-zero behavior. Define reported versus estimated/unavailable cost and in-flight accounting before caps.
- **Dispatch/registry:** wrappers and registry shapes exist, but no production caller exists outside tests. New-run binding, continue/cancel/erase, WS delivery, workflow/data-class qualification, and rollout wiring remain. `enabledForNewRuns` and `enabledForExistingRuns` are false; current qualification is synthetic/exploration only and wrappers request `conversation`/`routine`.
- **Caps/residency:** production EU loader always returns true and cap loader false; Model-1 key loader defaults null. Legacy env caps, solo-founder BYOK RPC, and per-conversation cap raising are different scopes, not the ADR-030 per-tenant monthly store.
- **Observability:** full route-decision event shape and optional callback exist, but no production sink is supplied. INFO is dropped by the current Better Stack app-container filter. Choose sink/cardinality and pseudonymization; `tenantId`/`workspaceId` need explicit handling under ADR-029.
- **Binary bump:** update Dockerfile and route-config version/SHA/path together, renew `OPENCODE_ADAPTER_VERSION` and qualification evidence/expiry, re-probe CLI/protocol/provider census/storage roots, and repeat credential/sandbox/egress suites. `EngineBinding` has `adapterVersion` but `EngineSelection` and wrapper provenance do not compare it with the current definition; add/prove existing-run version stickiness before enabling existing runs after a bump.

### Candidate File Map

- **Synthetic increment edits:** `lib/types.ts`, `server/providers.ts`, `server/token-validators.ts`, `server/opencode-route-config.ts`, `server/opencode-egress-evidence.ts`, `server/agent-engine-reviewed-definitions.ts` (synthetic only), `infra/cron-egress-allowlist.txt`, `infra/cron-egress-firewall.test.sh`, Connected Services page/content, provider/route/lease/launcher/adapter/runtime/settings/cross-consumer tests, register/routes/design evidence, and C4 sources.
- **Synthetic creates:** migration 207 up/down/verify/test, focused `/api/services` tests, real-sandbox gauntlet evidence, and OpenRouter vendor letter/response evidence.
- **No basic env-shaped edit expected:** `app/api/services/route.ts`, `app/api/keys/route.ts`, `server/opencode-credential-provider.ts` for BYOK, `server/agent-auth-env-vars.ts`, `server/opencode-launcher.ts`, and `diagrams/spec.c4`.
- **Shared production edits:** second-order sandbox launcher/adapter, real EU/cap loaders in `opencode-conversation-dispatch.ts`, reviewed egress records, registry/factory/dispatch and legacy entry points, settings API/client, production route-decision sink, usage/cost persistence and a new OpenCode WS mapper, production-seam and live dispatch/observability/UI/cap suites. Add legacy `agent-runner.ts`/`agent-env.ts` only if excluding legacy injection, and pseudonymization/vector config only if the selected sink requires them.
- **Conditional production creates:** `server/opencode-ws-events.ts`, real credential proxy and tenant-config writer if selected, production sink/op-contract tests, and real-sandbox evidence artifacts.
- **Phase 2:** connect the selected real per-tenant key loader to the branded Model-1 lease, production Model-1/monthly-cap/residency loaders, Model-1/customer qualifications, managed-onboarding UI, and applicable ADR-030/041/272/278/349 plus legal/finance/pricing artifacts. Create the per-tenant key/workspace store and rotation/revocation path, monthly cap/usage ledger migration/tests, managed-key broker/proxy, and monthly budget/estimate/written-extension backend only after architecture selection.

### Institutional Learnings

- **Estimate scope:** start with `capability | reused evidence | provider-specific residual | shared residual`. Separate provider onboarding, shared production enablement, internal compliance, and external waiting. A route row or merged framework is not a production provider; verify the actual consumer path and every deny gate. Label the 1–3-day subset with all assumptions: one write path, pinned-binary compatibility, env-shape gauntlet success, and no proxy or binary bump. Source: `knowledge-base/project/learnings/workflow-issues/2026-12-18-estimate-scope-double-count-hosted-opencode.md` §Solution/§Prevention.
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
- **Candidate model:** `mistralai/mistral-5-flash` is operator-approved as the Phase 1 candidate, subject to compatibility, legal, and cost verification. Current global and EU catalogs list it with tools, structured outputs, reasoning, and price records, but it is absent from the v2.5.1 bundled snapshot. The dated canonical slug returned 404 from global and EU single-model lookups; record actual response `model` and upstream endpoint before pinning. EU+ZDR eligibility is unverified without plan credentials. Sources: https://openrouter.ai/api/v1/model/mistralai/mistral-5-flash, https://openrouter.ai/api/v1/models/mistralai/mistral-5-flash/endpoints, https://eu.openrouter.ai/api/v1/model/mistralai/mistral-5-flash, and https://eu.openrouter.ai/api/v1/models/mistralai/mistral-5-flash/endpoints.
- **OpenRouter routing/retention:** BYOK/shared fallback defaults require separate analysis; a customer OpenRouter key does not pin the upstream provider or prevent shared-capacity spending. ZDR has Safety Retention, tool/plugin, media, CSAM, and opt-in logging exceptions. Key deletion/disabling may propagate for 300 seconds. Sources: https://openrouter.ai/docs/guides/overview/auth/byok.md, https://openrouter.ai/docs/guides/routing/provider-selection.md, https://openrouter.ai/docs/guides/features/zdr.md, and https://openrouter.ai/docs/api/api-reference/api-keys/delete-an-api-key.md.
- **EU routing:** requires Business or Enterprise and `https://eu.openrouter.ai/api/v1`; prompts/completions are processed in Europe, but account, billing, authentication, security, and operational records may remain in the US. BYOK deployment region is primarily the customer’s responsibility and declarations are unverified/cached. Sources: https://openrouter.ai/docs/guides/features/in-region-routing.md and https://openrouter.ai/docs/guides/overview/auth/byok.md.
- **Model 1 inputs:** workspaces isolate keys/settings/budgets, management keys are administrative rather than inference credentials, and workspace budgets allow already-dispatched requests to finish with slight overage. OpenRouter Connect offers separate customer organizations and parent/platform billing but is Beta and manually entitlement-gated. Ordinary Terms restrict resale/competing services; written commercial permission is required. Sources: https://openrouter.ai/docs/guides/features/workspaces.md, https://openrouter.ai/docs/guides/features/workspaces/workspace-budgets.md, https://openrouter.ai/docs/guides/overview/auth/openrouter-connect.md, and https://openrouter.ai/terms.
- **DPA/custody:** the standalone DPA is future-effective **2027-01-10**, not current on 2026-12-18. Obtain the currently executed DPA and EU addendum version. Official sources did not expressly approve Soleur’s exact hosted lease/custody model; written custody permission and customer authorization remain gates. Sources: https://openrouter.ai/data-processing-agreement, https://openrouter.ai/privacy, and https://openrouter.ai/docs/guides/overview/auth/oauth.md.
- **Next.js v16.4.6:** tag docs require auth inside every Route Handler/Server Function. Previous-model Route Handlers are uncached by default; do not add static caching to authenticated settings/key responses. `experimental.staleTimes.dynamic: 30` makes tenant-switch/logout/revocation cache tests mandatory. Run `next typegen` plus `tsc --noEmit` on the installed patch version. Source: Next.js tag `54b876b6b161b0ecda19562eb264bec637e60d6d` Route Handler/auth/caching/typegen docs.
- **Broker before credential release:** synchronously verify actor/tenant lease, key state, exact provider/model/endpoint/CLI digest, register/policy versions, cap reservation, and egress host before decrypting or injecting any credential. Missing, stale, malformed, or unavailable evidence returns a structured denial with no alternate path through environment credentials, saved accounts, plugins, or direct SDK use.
- **Effective census:** enumerate direct API calls, environment variables, saved accounts, project/user/system config, Console connections, plugins, discovery, root defaults, CLI `--model`, agents, and commands. Compare `opencode debug config`, auth/model enumeration, and actual requests with the register; CI fails on unclassified routes or credential sources.
- **Connection-aware exact hosts:** allow only the registered host/port, validate A/AAAA at connect time while preserving hostname/SNI/certificate verification, reject redirects/private destinations/parser disagreements/unapproved regional hosts, and apply identical checks to retries. DNS failure denies rather than widens.
- **No automatic alternate route:** use a concrete model ID, exact `provider.only` endpoint, `allow_fallbacks: false`, and `only`/`ignore` where private endpoints must also be excluded. `order + allow_fallbacks:false` alone is insufficient. The broker rejects an unavailable requested model rather than invoking OpenCode’s newest-model default, Auto Router, latest alias, or unreviewed fallback.
- **Non-destructive credential lifecycle:** write and validate a new key version before atomically promoting it, keep the previous version for bounded rollback, disable the old provider key and observe propagation before permanent deletion. Failed rotation preserves the active key; failed deletion preserves ciphertext/metadata and never reports success. Local deletion is not provider revocation; track local/provider states, confirmation time, propagation deadline, backups, and offboarding completion.
- **Versioned eligibility bundle:** bind exact request model/canonical slug, approved upstream endpoint/region/ZDR, required capabilities, OpenCode version and binary SHA-256, provider-package lock digest, config/policy/API schema versions, fixtures/results/approvals, and next review/retirement date. Never auto-promote catalog entries or Console New models. Qualify actual chat/streaming/tools/structured output/reasoning/error/usage behavior, not metadata alone. Every binary/package/schema/model change triggers full requalification and canary rollback evidence.
- **Cap semantics:** say “stop new requests,” not “maximum final spend.” Use a Soleur global founder cap, per-tenant workspace budget, per-key guardrail, and atomic estimated-cost reservation across app instances. Show settled spend, in-flight count/estimated exposure, possible excluded fees, reset time, and audited cap-increase path. Test concurrency, in-flight completion/reconciliation, overage alerts, multiple instances/tenants, and distinct OpenCode 429, OpenRouter credit 402, budget 403, and rate-limit 429 behavior. A zero cap blocks all new paid requests.
- **Unique WBS ledger:** assign each capability/acceptance criterion one owner and classify existing unchanged / reuse with adaptation / net-new / external dependency. Reuse rows still include adaptation, threat modeling, integration, negative testing, telemetry, and operational evidence. Shared regression suites are counted once; Phase 2 estimates only its delta. Effort sums unique work packages; elapsed schedule follows the critical path and external waits are not summed into person-hours.
- **Evidence before real credentials, then separately before customer data:** signed bundle bound to binary/package/model/register/policy/schema versions, two-tenant negative matrix, invalid/wrong-tenant credentials, failed rotation/deletion, exact-host and DNS/redirect denials, stale discovery/missing register/vendor outage, full model qualification, cap concurrency, local/provider offboarding, redaction markers, rollback, and known-bad canary injection. Any confirmed cross-tenant access, credential disclosure, or unapproved egress stops rollout.
- **Root-cause telemetry:** correlate Soleur route decision, launcher, egress, OpenCode `x-opencode-log-id`, and OpenRouter generation/trace IDs with safe key references only. Distinguish no broker allow, egress denial, 401, credit 402/`limit_source`, budget 403, rate-limit 429, 404/no providers, parameter 400, response model/endpoint mismatch or attempts >1, mid-stream error, and egress-without-generation-record. Missing telemetry yields `UNKNOWN` and blocks the gate; do not sum duplicated/dropped OTLP metrics as a billing ledger.
- **Standards/guidance sources:** NIST SP 800-207, SP 800-218, SP 800-57; OWASP Multi-Tenant Security, Authorization Regression Testing, SSRF Prevention, Secrets Management, and Logging cheatsheets; SLSA artifact verification; Google SRE canary guidance; GAO-20-195G and GAO-16-89G plus NASA WBS Handbook; OpenTelemetry GenAI semantic conventions; official OpenCode/OpenRouter policy, model, budget, rotation, workspace, and logging documentation.

### Community Discovery Results

- Go agent-finder: zero installs. General Go artifacts were irrelevant to #14404; leave the Go stack uncovered for a future Go-specific task.
- Functional-overlap discovery: no trusted end-to-end hosted OpenCode/OpenRouter onboarding artifact found and nothing installed. Optional reference-only candidates were not approved and are skipped.
- Useful reference-only patterns: exact model/endpoint discovery, generation metadata field mapping, credential/host/binary scoping, sentinel substitution, and effective-egress policy tests. These inform qualification design but are not production dependencies or legal evidence.
- Conflicts to avoid: browser `localStorage` key custody, automatic model selection/fallback/downgrading, simplified budget middleware, metadata-fetch failures converted to zero cost, and parallel custody/analytics vendors.
- Prior-art caution: Docker issue #261 reports additive `allowedDomains` surviving a user-selected deny-all policy in another runtime. Soleur must derive and test the **effective** host/binary/credential egress census rather than trusting a declared default-deny flag or kit manifest.
- Plan adjustments: use a concrete model ID rather than a moving latest alias; compare env-shape with proxy/sentinel patterns; evaluate OAuth only as an authorization reference while retaining Soleur custody; map generation metadata into existing route-decision events without collecting generation content; evaluate management APIs/workspaces/limits as Phase 2 inputs while retaining a fresh architecture and estimate.

### C4 and NFR Assessment

- All three C4 files were read in full. `spec.c4` already has the required `system` and `#external` kinds; no new element kind is needed.
- `model.c4` already contains `platform.engine.opencodeEngine` with adapter, launcher, route config, and tenant roots, plus `views.c4` → `opencodeEngineComponents`. It has no OpenRouter external system or inference edge. `views.c4` context/containers currently include Anthropic but not OpenRouter.
- Required architecture deliverables: add an `#external` OpenRouter system and an OpenCode-engine-to-OpenRouter HTTPS inference relationship; include it in context, containers, and `opencodeEngineComponents` so the edge renders; assess ADR-349 and the ADR-030 addendum for amendment; regenerate `model.likec4.json`; run C4 syntax/render/count-parity tests. Baseline `plugins/soleur/test/c4-count-parity.test.sh` passed 13/13 before edits.
- External actors/systems checked: founder/customer (existing), Connected Services dashboard/API (existing), Supabase `api_keys` (existing), OpenCode engine/components (existing), OpenRouter and its upstream model providers (missing), and the customer-direct versus Soleur-managed credential relationships (must be distinguished in descriptions).
- NFR impacts: NFR-001/002/003/004/006 observability and tracing need production sink/in-surface evidence; NFR-007 has no automatic failover by design and must fail closed rather than substitute models; NFR-008 needs latency measurement; NFR-011/013 need provider and real-sandbox tests; NFR-014/016/034/036 need route config, pinned binary, and gated delivery; NFR-017 needs in-flight/cap/shutdown semantics; NFR-026 needs measured TLS/KEX posture with classical fallback; NFR-027 reuses AES-256-GCM/HKDF custody without churn; NFR-040 needs OpenRouter and OpenCode retention/deletion policy; NFR-041 needs exact-host and tenant access control; NFR-029/030 need accurate usage/cost translation.
- Principle alignment: AP-001/007/008/011/012 align through IaC/automation, Doppler where applicable, ADR/C4 updates, and the New Vendor Checklist. AP-020 requires strict external-input validation. AP-021 requires measured—not assumed—vendor and estimate claims. AP-023 requires derived, non-vacuous guard populations. AP-024 requires qualification/verification to remain separate from the enablement act. AP-027 requires a post-deploy anchor for any soak or live verification.

### Research Reconciliation — Spec vs. Codebase

| Spec claim | Current reality | Plan response |
|---|---|---|
| OpenCode native OpenRouter support implies hosted Soleur support | No OpenRouter provider write path, production route, register cell, or qualification evidence exists | Build provider onboarding and evidence; do not treat native support as hosted enablement |
| Merged BYOK framework is production-ready | Engine is flag-off, synthetic-only, customer data is refused, env-shape approved set and reviewed egress records are empty, and no live dispatch/sink exists | Complete shared production residuals before provider enablement |
| Approved candidate means compatible | `mistralai/mistral-5-flash` is absent from the v2.5.1 bundled snapshot and its dated slug returned 404 | Prove refresh/explicit config and actual inference, or budget binary bump and full requalification |
| Generic provider config covers every consumer | Legacy service tokens, agent env, system prompt, sandbox census, and firewall also consume it | Make an explicit legacy-injection decision and update all derived tests/counts |
| Evidence mechanisms mean evidence exists | Reviewed egress records are empty and no production route-decision sink exists | Create provider evidence and wire the production sink before enablement |
| Cap and residency loaders are real | EU loader always returns true, cap loader false, and Model-1 key loader defaults null | Define and implement real cap/residency policy and loaders |
| Approved wireframes mean UI is implemented | Wireframes are design targets; flag-off eligibility, remove confirmation, managed onboarding, monthly budget, and hard-cap extension are missing | Implement against approved screens and run delta review/browser QA |
| ADR target means proxy is built | ADR-349 says proxy-first is planned/not built | Use env shape only after gauntlet proof, or design and qualify a real proxy |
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
- #13021: OPEN; legal pages have a separate supported-tool wording problem. OpenRouter is invisible infrastructure here; do not flip public tool lists or legal marketing claims as a side effect.

### Resulting Task Order

1. Live reconciliation and reuse matrix: current SHA, issue/PR states, spec-versus-code table, capability/evidence/residual matrix, normalized plan slug, and explicit operator/CTO/CLO/CPO decisions.
2. Shared OpenCode production residuals: cap and residency loaders/policy, customer-data qualification, #9773 boundary or CTO-recorded equivalent, live conversation/routine callers, production route-decision sink, and every accepted residual above. Estimate and own these independently of OpenRouter.
3. Flag-off synthetic OpenRouter prototype: one selected write path, provider registration, fixed-model route shape, synthesized fixtures, and no real keys/customer data.
4. Provider-specific qualification: pinned-binary compatibility, synthetic decoy/lease/launcher/deny-census/egress/route tests, then real-sandbox credential and exact-host evidence before entering the env-shape approved set or writing reviewed egress records.
5. Parallel legal/vendor track: customer-direct BYOK custody and authorization, upstream routing/fallback, retention/ZDR/deletion/incident/residency evidence, internal compliance person-days, and separate external waiting. Keep Model 1 reseller/DPA/subprocessor/upstream/cap/Gate A review separate.
6. Production BYOK enablement only after every independent gate passes: confirmed register cell, customer qualification, cap/residency policy, credential shape, reviewed egress evidence, live dispatch and observability, legal approvals, deployment and post-deploy verification.
7. Separate Phase 2 architecture and fresh estimate: per-tenant Soleur-owned keys/workspaces, independent revocation/rotation, founder-cap and in-flight semantics, credential delivery, managed onboarding, usage attribution, and full Model 1 legal review.
8. UI delta review and verification: implement against the approved wireframes, re-review changed claims, run browser QA and required Core Web Vitals observability.
9. Measure actuals and archive correctly: compare actual effort with each bucket, sweep corrected figures everywhere, then run reference checks and `archive-kb.sh` in ship Phase 6.45 before merge.

### Open Questions (research not found)

- Actual pinned-binary resolution and inference for `mistralai/mistral-5-flash`, including response `model`, tool/reasoning/streaming/usage behavior, and EU+ZDR eligibility with plan credentials.
- Currently executed OpenRouter DPA/EU addendum, exact hosted-custody permission, customer authorization, and Model 1 reseller/commercial approval.
- Real cap and residency sources, BYOK cap policy, and the acceptable second-order sandbox boundary or CTO-recorded equivalent.
- Live conversation/routine dispatch callers and the production route-decision sink/alert recipient.
- Whether legacy OpenRouter service-token injection is intended or must be excluded.
- Actual engineering hours saved by reuse; measure during Phase 1 rather than claiming them now.
- Current upstream provider/endpoint eligibility for the selected model and region, which can change over time.
- Open code-review overlap results, which are checked after the file lists are drafted in Phase 1.7.5.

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

Epic #13980’s intended Segment B commercial model is Soleur-paid managed execution, with customer BYOK as an exception. The operator selected a phased scope on 2026-12-18: shared OpenCode production enablement and customer BYOK first, then Soleur-paid Model 1. `mistralai/mistral-5-flash` is the approved Phase 1 candidate, subject to compatibility, legal, and cost verification; it is absent from OpenCode v2.5.1’s bundled model snapshot.

## Proposed Solution

Use four independently shippable work packages:

1. **Synthetic OpenRouter increment:** register the provider through one existing write path, add a flag-off route shape and synthetic fixtures, and prove the reuse boundary without real credentials or customer data.
2. **Shared OpenCode production enablement:** complete the second-order sandbox boundary or CTO-recorded equivalent, real cap/residency loaders and policy, live conversation/routine dispatch, production observability and usage/cost persistence, settings/UI projections, and every accepted residual.
3. **OpenRouter production delta:** add provider-specific real-sandbox credential and exact-host evidence, confirm the register cell and real model route, satisfy customer-direct custody/legal requirements, and run a reversible canary only after every independent gate passes.
4. **Soleur-paid Model 1:** select and estimate a separate per-tenant managed-key/workspace, cap, credential-delivery, onboarding, and legal architecture before any implementation.

The implementation reuses encrypted `api_keys` custody, tenant-scoped leases, the OpenCode launcher, derived deny census, exact-host egress evidence, settings enumeration, and route-decision events. It does not create parallel custody, network-control, gauntlet, or telemetry subsystems.

## Technical Approach

### Architecture

- **Eligibility:** `opencode-route-config.ts` remains the single default-deny chokepoint. Route identity includes provider, exact model, and billing mode; a route row or flag flip alone never authorizes customer production use.
- **Credential custody:** existing `api_keys` encryption/RLS and `createOpencodeByokProviderForUser(userId, providerId)` remain authoritative. Model 1 requires a separate real per-tenant key loader and must not fall back to a shared Soleur key.
- **Delivery:** env shape is used only after provider-specific real-sandbox evidence passes and the provider enters the approved set. Proxy shape requires a real credential-injecting proxy and tenant-config writer; setting `proxyBaseUrl` alone is not implementation.
- **Sandbox/egress:** derived census membership is not enforcement. Prove the actual second-order process boundary and effective host/binary/credential egress census, including validation, fallback, upstream providers, and telemetry.
- **Dispatch/observability:** live conversation and routine callers, new-run binding, continue/cancel/erase, adapter-version stickiness, production route-decision sink, and usage/cost persistence are shared prerequisites. Route allowed pre-spawn is not proof of run success.
- **Cap semantics:** the UX and backend say “stop new requests,” not “maximum final spend.” Atomic estimated-cost reservation, in-flight exposure, reconciliation, and audited cap increases are required.
- **UI:** implement the approved flag-off/connect/rotate/error/remove/managed-onboarding/spend-cap screens without a provider marketplace or silent model substitution. Any changed claim receives delta review.

### Implementation Phases

#### Phase 0 — Planning and architecture alignment (current PR #14403)

**Status:** complete.

- Captured the phased brainstorm, spec, research insights, estimate-correction learning, consolidated project docs, and 11 approved wireframes with verification notes.
- Validated issue/PR states, current code and ADRs, the Property List and Cut List, stack skills, C4 models, NFRs, community overlap, and official vendor documentation.
- Merged refreshed `origin/main` `1921819ef80589a824c93931f58918fe2ce57fbf` as `efa5f9b24b`; C4 count-parity baseline passed 13/13.

**Success criteria:** operator scope and candidate are explicit, research coverage is complete, live artifacts remain at stable paths, and no real credential or customer data is used.

#### Phase 1 — Flag-off synthetic OpenRouter increment (PR B)

**Estimated effort:** 2–3 engineering days.

1. Add `openrouter` to the provider union/config/validator and migration 207, using only the generic Connected Services `/api/services` path. Keep `/api/keys` unchanged.
2. Add a synthetic OpenRouter route shape with the candidate model, `OPENROUTER_API_KEY`, billing `byok`, exact synthetic egress hosts, and an UNVERIFIED register cell. Keep the engine flag and customer-data denial unchanged.
3. Decide and test whether legacy OpenRouter service-token injection is intended or excluded; update provider/service/DB/firewall counts and every derived census, argv, prompt, and settings expectation.
4. Add synthetic route, lease, launcher, adapter, runtime, settings, egress, observability, and cross-consumer fixtures. Record synthetic qualification only; do not enter the env-shape approved set or write customer reviewed evidence.
5. Update ADR/C4 sources and regenerate `model.likec4.json`; run affected suites and C4 parity checks.

**Success criteria:** affected synthetic suites and C4 checks pass; count transitions are exact; default-deny posture is unchanged; no real key, customer data, or production enablement occurs.

#### Phase 2 — Shared OpenCode production enablement (PR C)

**Estimated effort:** 5–10 engineering days, owned independently of OpenRouter. Full #9773 instead of a measured equivalent is weeks-scale and outside this range.

1. Implement and prove the real second-order sandbox boundary or obtain a CTO-recorded measured equivalent. Run the real-sandbox gauntlet rather than relying on derived census membership.
2. Implement real EU/residency and cap loaders and decide the BYOK cap policy. Persist an explicit customer data class instead of the synthetic default.
3. Wire live conversation and routine dispatch, new-run binding, continue/cancel/erase, registry workflow/data-class qualification, and persisted adapter-version stickiness.
4. Wire the production route-decision sink and alert recipient, usage/cost persistence, and an OpenCode WS/event mapper with reported-versus-unavailable cost handling and per-tenant attribution.
5. Project real eligibility/context into settings and Connected Services, including flag-off, connect, rotation, failure, removal, and managed-onboarding states.
6. Close every accepted residual: lifecycle cancellation/erasure, explicit data class, tenant-root erase authorization, production ForTest wiring, root-level config census envelope, symmetric routine evidence, and frozen `OpencodeRouteVerdict.route`.
7. Update ADR/NFR/C4 artifacts and run the affected production-seam, dispatch, registry, observability, settings, UI, and C4 suites.

**Success criteria:** every shared gate is independently proven with synthetic data before any provider-specific production enablement. No real credential or customer data is used.

#### Phase 3 — OpenRouter production delta (PR D)

**Estimated effort:** 3–5 engineering days after Phase 2, plus external legal/vendor waiting tracked separately.

1. Run OpenRouter-specific real-sandbox credential and exact-host qualification. Enter the env-shape approved set and write reviewed egress records only after the evidence passes.
2. Confirm the OpenRouter register cell and real fixed-model route; freeze `OpencodeRouteVerdict.route` and prove mutation fails. Complete customer-data qualification and real cap/residency facts.
3. Satisfy customer-direct BYOK custody permission and explicit customer authorization. Verify upstream routing/fallback, retention/ZDR/deletion/incident handling, and residency evidence; keep EU eligibility conservative until the complete data map is accepted.
4. Run a reversible production-like canary with known-good rollback and known-bad alert injection. Complete UI delta review, browser QA, Core Web Vitals observability, and post-deploy verification before expanding enablement.

**Success criteria:** every independent gate passes before real credentials or customer data. Rollback and alert paths are proven, and no unapproved model, provider, endpoint, or credential fallback occurs.

#### Phase 4 — Soleur-paid Model 1 (PR E)

**Estimated effort:** fresh architecture and estimate required before implementation; do not reuse the BYOK increment as a Model 1 estimate.

1. Select the per-tenant attribution and credential-delivery architecture: OpenRouter workspaces versus Connect/customer organizations, key/workspace store, independent revocation/rotation, and proxy/broker shape. Resolve reseller/commercial terms and current DPA before selection.
2. Implement the selected per-tenant Soleur-owned key/workspace store and rotation/revocation path, monthly cap/usage ledger, and real Model-1 loaders only after architecture approval.
3. Implement managed onboarding, monthly budget/estimate/written-extension backend and UI, in-flight exposure disclosure, and usage attribution.
4. Complete Model 1 reseller/terms, current DPA, subprocessor, upstream-provider, residency, cap-overage, Gate A, privacy/mirror, finance, and pricing reviews.

**Success criteria:** a separately reviewed architecture and estimate exist before code, and no managed customer processing occurs until every Model 1 legal and technical gate passes.

### Effort and Schedule Reconciliation

- Phase 1 synthetic prototype: **2–3 engineering days**.
- Phase 2 shared production residuals: **5–10 engineering days**.
- Phase 3 OpenRouter production delta: **3–5 engineering days** after Phase 2.
- **Unique-package total for Phases 1–3: 10–18 engineering days.** The earlier 8–15-day all-in figure is retained only as a historical hypothesis; the unique WBS makes the synthetic package explicit and counts shared regression work once. The 1–3-day best case is a nested subset, not an additional increment.
- BYOK internal legal/compliance: **3–6 person-days** plus review. Model 1 internal legal/compliance: **6–12 person-days** plus specialist review. External legal/vendor waiting is elapsed time, not engineering effort, and is not summed into person-hours.
- A binary bump adds **1–3 days** and invalidates affected qualification. Phase 4 Model 1 engineering requires a fresh estimate after architecture selection.

## Alternative Approaches Considered

| Approach | Pros | Cons | Decision |
|---|---|---|---|
| Customer BYOK only | Smallest provider increment and useful qualification evidence | BYOK is an exception, not Segment B’s managed default; does not satisfy managed onboarding | Rejected as the complete scope; retained as Phase 1–3 |
| Soleur-paid Model 1 only | Matches the current commercial model and managed onboarding | Largest shared engineering/legal scope: per-tenant keys, caps, proxy, reseller/DPA/subprocessor/residency review | Rejected as the first increment; retained as Phase 4 |
| **Phase both (chosen)** | Reuses the framework, produces early synthetic evidence, preserves the managed-product direction, and parallelizes external review | Requires disciplined separation of shared residuals from provider increments and a fresh Phase 4 estimate | **Selected by the operator on 2026-12-18** |
| Install a community OpenRouter/package runtime | Could supply reference examples | No trusted drop-in hosted onboarding artifact; introduces parallel runtime/custody/telemetry and conflicting fallback/custody patterns | Rejected; use reference patterns only, no installs |
| Binary bump first | Might add the candidate to the bundled catalog | Invalidates pin/qualification evidence and existing-run compatibility; candidate may work through refresh/explicit config | Conditional only after compatibility evidence fails; requalify and re-estimate |
| New custody/egress/observability subsystems | Would isolate provider-specific logic | Duplicates existing encrypted custody, route resolver, deny census, egress evidence, settings, and audit interfaces | Rejected by the Mechanism Minimality Gate |

## Files to Edit

Paths repeated across phases are different work packages, not duplicate effort. Conditional paths are called out explicitly and are not baseline scope.

### Phase 1 — Synthetic increment

- `apps/web-platform/lib/types.ts`
- `apps/web-platform/server/providers.ts`
- `apps/web-platform/server/token-validators.ts`
- `apps/web-platform/server/opencode-route-config.ts`
- `apps/web-platform/server/opencode-egress-evidence.ts` — synthetic record shape only
- `apps/web-platform/server/agent-engine-reviewed-definitions.ts` — synthetic qualification only
- `apps/web-platform/infra/cron-egress-allowlist.txt`
- `apps/web-platform/infra/cron-egress-firewall.test.sh`
- `apps/web-platform/components/settings/connected-services-content.tsx` — flag-off gating only
- `apps/web-platform/app/(dashboard)/dashboard/settings/services/page.tsx` — only if server-side gating requires it
- `apps/web-platform/test/providers.test.ts`
- `apps/web-platform/test/token-validators.test.ts`
- `apps/web-platform/test/opencode-route-config.test.ts`
- `apps/web-platform/test/opencode-credential-provider.test.ts`
- `apps/web-platform/test/opencode-credential-gauntlet.test.ts` — synthetic arm only
- `apps/web-platform/test/opencode-launcher.test.ts`
- `apps/web-platform/test/opencode-code-adapter.test.ts`
- `apps/web-platform/test/opencode-web-runtime.test.ts`
- `apps/web-platform/test/server/settings-agent-engine-route.test.ts`
- `apps/web-platform/test/server/settings-agent-engine-opencode-eligibility.test.ts`
- `apps/web-platform/test/components/settings/connected-services-content.test.tsx`
- `apps/web-platform/test/agent-sandbox-credential-deny.test.ts`
- `apps/web-platform/test/agent-runner-query-options.test.ts`
- `apps/web-platform/test/agent-runner-tools.test.ts`
- `apps/web-platform/test/sandbox-credential-deny-argv.test.ts`
- `apps/web-platform/test/web-egress.test.ts`
- `apps/web-platform/test/agent-env.test.ts`
- `apps/web-platform/test/agent-runner-byok-migration.test.ts`
- `apps/web-platform/test/opencode-binary-pin.test.ts` — only if a bump is required
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md`
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/exploration/routes-v0.md`
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/exploration/opencode-adapter-design.md`
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/spec.md`
- `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`
- `knowledge-base/engineering/architecture/decisions/ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/engineering/architecture/diagrams/c4-model.md`
- `knowledge-base/project/components/web-platform.md`
- `knowledge-base/project/README.md`

### Phase 2 — Shared production enablement

- `apps/web-platform/server/opencode-launcher.ts`
- `apps/web-platform/server/opencode-code-adapter.ts`
- `apps/web-platform/server/opencode-conversation-dispatch.ts`
- `apps/web-platform/server/opencode-routine-dispatch.ts`
- `apps/web-platform/server/opencode-egress-evidence.ts`
- `apps/web-platform/server/agent-engine-reviewed-definitions.ts`
- `apps/web-platform/server/agent-engine-registry.ts`
- `apps/web-platform/server/agent-engine-adapter-factory.ts`
- `apps/web-platform/server/agent-engine-dispatch.ts`
- `apps/web-platform/server/agent-engine-route-guard.ts`
- `apps/web-platform/server/ws-handler.ts`
- `apps/web-platform/server/routines/run-routine.ts`
- `apps/web-platform/server/auto-sync-trigger.ts` — only if the entry-point census requires it
- `apps/web-platform/server/support-conversation.ts` — only if the entry-point census requires it
- `apps/web-platform/app/api/dashboard/settings/agent-engine/route.ts`
- `apps/web-platform/components/settings/agent-engine-settings.tsx`
- `apps/web-platform/components/settings/connected-services-content.tsx`
- `apps/web-platform/server/agent-engine-observability.ts`
- `apps/web-platform/server/agent-engine-persistence.ts`
- `apps/web-platform/server/cost-writer.ts`
- `apps/web-platform/server/agent-runner.ts` — only if legacy injection is excluded
- `apps/web-platform/server/agent-env.ts` — only if legacy injection is excluded
- `apps/web-platform/server/userid-pseudonymize.ts` — only if required by the selected sink
- `apps/web-platform/infra/vector.toml` — only if required by the selected sink
- `apps/web-platform/lib/feature-flags/server.ts` — only if a convenience wrapper is reintroduced
- `apps/web-platform/test/opencode-production-seams.test.ts`
- `apps/web-platform/test/opencode-conversation-dispatch.test.ts`
- `apps/web-platform/test/opencode-routine-dispatch.test.ts`
- `apps/web-platform/test/agent-engine-registry.test.ts`
- `apps/web-platform/test/agent-engine-adapter-factory.test.ts`
- `apps/web-platform/test/agent-engine-dispatch.test.ts`
- `apps/web-platform/test/opencode-web-runtime.test.ts`
- `apps/web-platform/test/opencode-code-adapter.test.ts`
- `apps/web-platform/test/opencode-credential-gauntlet.test.ts` — real-sandbox arm
- `apps/web-platform/test/server/settings-agent-engine-route.test.ts`
- `apps/web-platform/test/server/settings-agent-engine-opencode-eligibility.test.ts`
- `apps/web-platform/test/agent-engine-settings.test.tsx`
- `apps/web-platform/test/components/settings/connected-services-content.test.tsx`
- `apps/web-platform/test/agent-engine-observability.test.ts`
- `apps/web-platform/test/server/cost-writer.test.ts`
- `apps/web-platform/test/server/cost-writer-unpriced.test.ts`
- `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`
- `knowledge-base/engineering/architecture/decisions/ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md`
- `knowledge-base/engineering/architecture/decisions/ADR-029-rename-at-boundary-userid-pseudonymisation.md` — conditional on sink identifiers
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/engineering/architecture/nfr-register.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/session-state.md`

### Phase 3 — OpenRouter production delta

- `apps/web-platform/server/opencode-route-config.ts` — confirmed cell/route and frozen verdict
- `apps/web-platform/server/opencode-egress-evidence.ts` — customer reviewed record
- `apps/web-platform/server/agent-engine-reviewed-definitions.ts` — customer qualifications and rollout
- `apps/web-platform/server/opencode-conversation-dispatch.ts` — real customer facts
- `apps/web-platform/app/api/dashboard/settings/agent-engine/route.ts` — explicit customer data class
- `apps/web-platform/components/settings/agent-engine-settings.tsx`
- `apps/web-platform/components/settings/connected-services-content.tsx`
- `apps/web-platform/infra/cron-egress-allowlist.txt` — if not completed in Phase 1
- `apps/web-platform/test/opencode-route-config.test.ts`
- `apps/web-platform/test/opencode-credential-gauntlet.test.ts` — provider real-sandbox evidence
- `apps/web-platform/test/opencode-conversation-dispatch.test.ts`
- `apps/web-platform/test/opencode-routine-dispatch.test.ts`
- `apps/web-platform/test/agent-engine-registry.test.ts`
- `apps/web-platform/test/agent-engine-dispatch.test.ts`
- `apps/web-platform/test/server/settings-agent-engine-route.test.ts`
- `apps/web-platform/test/server/settings-agent-engine-opencode-eligibility.test.ts`
- `apps/web-platform/test/agent-engine-settings.test.tsx`
- `apps/web-platform/test/components/settings/connected-services-content.test.tsx`
- `apps/web-platform/test/agent-engine-observability.test.ts`
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md`
- `knowledge-base/legal/compliance-posture.md`
- `knowledge-base/legal/article-30-register.md`
- `knowledge-base/legal/article-30-2-register.md` — if the processing activity changes
- `knowledge-base/legal/customer-dpa-register.md`
- `knowledge-base/legal/tenant-dpa-register.md` — if tenant-specific instruments are used
- `knowledge-base/legal/data-processing-agreement-template.md`
- `knowledge-base/legal/segment-b-design-partner-agreement-draft.md` — Model 1 / Gate A only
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
- `knowledge-base/engineering/architecture/decisions/ADR-029-rename-at-boundary-userid-pseudonymisation.md` — conditional on sink identifiers
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/session-state.md`

### Phase 4 — Soleur-paid Model 1 (conditional on architecture selection)

- `apps/web-platform/server/opencode-credential-provider.ts` — connect the selected real per-tenant key loader
- `apps/web-platform/server/opencode-conversation-dispatch.ts` — Model-1 key/monthly-cap/residency loaders
- `apps/web-platform/server/agent-engine-reviewed-definitions.ts` — Model-1/customer qualifications
- `apps/web-platform/server/agent-engine-registry.ts`, `agent-engine-adapter-factory.ts`, and `agent-engine-dispatch.ts` — only if the selected architecture changes them
- `apps/web-platform/components/settings/agent-engine-settings.tsx`
- `apps/web-platform/components/settings/connected-services-content.tsx`
- `apps/web-platform/test/opencode-credential-provider.test.ts`
- `apps/web-platform/test/opencode-conversation-dispatch.test.ts`
- `apps/web-platform/test/agent-engine-registry.test.ts`
- `apps/web-platform/test/agent-engine-dispatch.test.ts`
- `apps/web-platform/test/agent-engine-settings.test.tsx`
- `apps/web-platform/test/components/settings/connected-services-content.test.tsx`
- `knowledge-base/engineering/architecture/decisions/ADR-030-multi-tenant-deploy-substrate.md`
- `knowledge-base/engineering/architecture/decisions/ADR-041-byok-cap-enforcement-model.md`
- `knowledge-base/engineering/architecture/decisions/ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md`
- `knowledge-base/engineering/architecture/decisions/ADR-278-opt-in-open-web-egress-via-dedicated-connect-gateway.md` — conditional on proxy/gateway
- `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/engineering/architecture/nfr-register.md`
- `knowledge-base/legal/data-processing-agreement-template.md`
- `knowledge-base/legal/segment-b-design-partner-agreement-draft.md`
- `knowledge-base/legal/compliance-posture.md`
- `knowledge-base/legal/article-30-register.md`
- `knowledge-base/legal/article-30-2-register.md`
- `knowledge-base/legal/customer-dpa-register.md`
- `knowledge-base/legal/tenant-dpa-register.md`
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
- `knowledge-base/operations/expenses.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/session-state.md`

## Files to Create

### Phase 1 — Synthetic increment

- `apps/web-platform/supabase/migrations/207_openrouter_api_key_provider.sql`
- `apps/web-platform/supabase/migrations/207_openrouter_api_key_provider.down.sql`
- `apps/web-platform/supabase/verify/207_openrouter_api_key_provider.sql`
- `apps/web-platform/test/supabase-migrations/207-openrouter-api-key-provider.test.ts`
- `apps/web-platform/test/api-services-openrouter.test.ts`
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/letters/openrouter.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/decision-challenges.md`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — generated, never hand-edited

### Phase 2 — Shared production enablement

- `apps/web-platform/server/opencode-ws-events.ts`
- `apps/web-platform/test/opencode-real-sandbox-gauntlet.test.ts` — real arm and evidence, distinct from synthetic fixtures
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — regenerated after model/view edits

**Conditional creates, only after the relevant architecture is selected:**

- Real credential-proxy implementation and tenant-config writer if proxy shape is selected.
- Production route-decision sink/op-contract tests and real-sandbox evidence artifacts.

### Phase 3 — OpenRouter production delta

- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/responses/openrouter.md` — only when genuine written response evidence exists; never fabricate it
- `knowledge-base/legal/data-processing-agreements/openrouter.md` — Model 1 vendor onboarding only; BYOK uses the customer-direct disclosure path instead
- Post-deploy verification evidence under `knowledge-base/project/specs/feat-openrouter-hosted-opencode/`

### Phase 4 — Soleur-paid Model 1 (conditional on architecture selection)

- Per-tenant Soleur-owned OpenRouter key/workspace store and rotation/revocation implementation, paths determined by the selected architecture.
- Monthly cap/usage ledger migration, down migration, verify sentinel, and tests, paths determined by the selected ledger design.
- Managed-key broker/proxy and independent per-tenant revocation/rotation path, if required by the selected credential-delivery shape.
- Monthly budget/estimate/written-extension backend and UI support files.
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/model1-architecture.md` — separate Phase 2 architecture and fresh estimate required by FR8.

## Open Code-Review Overlap

Checked 115 unique planned paths against open `code-review` issue bodies using `gh issue list --json` followed by standalone `jq --arg`. Five matches require explicit dispositions; none is folded into this plan.

- `apps/web-platform/lib/types.ts` and `apps/web-platform/server/agent-runner.ts` — **#3242, tool_use raw name field:** **Acknowledge.** The raw-name versus agent-only-channel decision is a contested wire-schema/security design requiring its own threat-model review and dedicated PR. This plan does not alter `tool_use` schemas or emitters.
- `apps/web-platform/server/token-validators.ts` — **#9188, LinkedIn openid-only userinfo probe:** **Acknowledge.** OpenRouter validation will use its own provider-specific endpoint and failure semantics, not LinkedIn’s userinfo retry or organizationalEntityAcls accept arm. The LinkedIn per-app decision remains open and unrelated.
- `apps/web-platform/test/agent-runner-tools.test.ts` — **#3454, expose pdf_metadata as an MCP tool:** **Acknowledge.** Test edits here are limited to OpenRouter census coverage; no PDF metadata tool, schema, sandbox-hook, or directive change is included.
- `apps/web-platform/server/ws-handler.ts` — **#3374, emit slot_reclaimed WS frame:** **Acknowledge.** OpenCode lifecycle work uses existing engine events and does not add a new WS frame or client schema. The separate wedge-state observability design remains open.
- `apps/web-platform/server/ws-handler.ts` — **#2191, clearSessionTimers/jitter/consecutive-failure close:** **Acknowledge.** This plan does not change subscription refresh timers, jitter, or failure-close semantics. Any intersecting teardown edit must preserve those behaviors and keep the refactor in its own PR.

## User-Brand Impact

- **If this lands broken, the user experiences:** their hosted OpenCode session fails closed with `ROUTE_UNAVAILABLE`, silently runs a different model or provider than the route promised, shows a connected credential while dependent runs are paused, or incurs a quality/cost surprise on work they trusted Soleur to run.
- **If this leaks, the user's [data / workflow / money] is exposed via:** a tenant OpenRouter key reaching OpenCode’s Bash tools, `/proc`, tenant-readable files, argv, logs, transcripts, or session database and being exfiltrated by prompt-injected code; EU tenant code reaching a residency-ineligible provider or upstream endpoint; or spend exceeding the founder’s cap because in-flight requests completed after the cap was reached.
- **Brand-survival threshold:** `single-user incident`.
- **Threshold decision (challengeable):** a credential leak, residency violation, unapproved model/provider substitution, or cap breach harms one founder completely; an `aggregate pattern` threshold would understate that concentrated blast radius.
- **Sign-off:** CPO sign-off is required at plan time before `soleur:work` begins. The brainstorm CPO assessment is carried forward, and the Product/UX gate must confirm it for this plan. `soleur:engineering:review:user-impact-reviewer` will be invoked at review time.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Plan phased OpenRouter onboarding for the hosted OpenCode sandbox." | Phases 0–4 / all work packages | mapped |
| 2 | "Phase 1 finishes shared OpenCode production enablement and adds one fixed-model customer-BYOK route." | Phases 2–3 / shared enablement and BYOK delta | mapped |
| 3 | "Phase 2 adds Soleur-paid Model 1 managed execution with per-tenant keys, founder caps, and the required legal/vendor onboarding." | Phase 4 / Model 1 architecture and implementation | mapped |
| 4 | "One fixed OpenRouter model is explicitly selected; no provider marketplace or silent model substitution is introduced." | FR1 and no-fallback qualification | mapped |
| 5 | "Phase 1 reuses the existing encrypted key custody, tenant lease, credential deny census, egress resolver, and route-decision audit framework." | FR2–FR5 and Repo Research Map | mapped |
| 6 | "Synthetic prototype and provider-specific qualification evidence are recorded without real customer keys or data." | Phases 1–3 / synthetic and real-sandbox evidence | mapped |
| 7 | "Customer-direct BYOK custody permission, customer authorization, routing/fallback, retention, and residency evidence are resolved before real keys." | FR6 and Phase 3 legal/vendor track | mapped |
| 8 | "Shared OpenCode production prerequisites and the production observability/dispatch path are completed before customer enablement." | Phase 2 / shared production residuals | mapped |
| 9 | "Phase 2 has a fresh engineering estimate and approved architecture for per-tenant Soleur-owned keys, founder caps, and credential delivery." | Phase 4 / model1-architecture.md | mapped |
| 10 | "Model 1 reseller/terms, current DPA, subprocessor, upstream-provider, residency, cap, and Gate A requirements are resolved before managed customer processing." | Phase 4 legal/vendor track | mapped |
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

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/lib/types.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/providers.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/token-validators.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-route-config.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-egress-evidence.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-reviewed-definitions.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/infra/cron-egress-allowlist.txt` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/infra/cron-egress-firewall.test.sh` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/components/settings/connected-services-content.tsx` | asks 4–6, 15 | asked |
| `apps/web-platform/app/(dashboard)/dashboard/settings/services/page.tsx` | asks 4–6, 15 | asked |
| `apps/web-platform/test/providers.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/token-validators.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-route-config.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-credential-provider.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-credential-gauntlet.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-launcher.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-code-adapter.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-web-runtime.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/server/settings-agent-engine-route.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/server/settings-agent-engine-opencode-eligibility.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/components/settings/connected-services-content.test.tsx` | asks 4–6, 15 | asked |
| `apps/web-platform/test/agent-sandbox-credential-deny.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-runner-query-options.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-runner-tools.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/sandbox-credential-deny-argv.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/web-egress.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-env.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-runner-byok-migration.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-binary-pin.test.ts` | asks 5–6, 8, 11–12 | asked |
| `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md` | asks 1–2, 11–13, 16–17 | asked |
| `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/exploration/routes-v0.md` | asks 1–2, 11–13, 16–17 | asked |
| `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/exploration/opencode-adapter-design.md` | asks 1–2, 11–13, 16–17 | asked |
| `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/spec.md` | asks 1–2, 11–13, 16–17 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md` | asks 1–2, 6, 8 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md` | asks 1–2, 6, 8 | asked |
| `knowledge-base/engineering/architecture/diagrams/model.c4` | asks 1–2, 6, 8 | asked |
| `knowledge-base/engineering/architecture/diagrams/views.c4` | asks 1–2, 6, 8 | asked |
| `knowledge-base/engineering/architecture/diagrams/c4-model.md` | asks 1–2, 6, 8 | asked |
| `knowledge-base/project/components/web-platform.md` | ask 22 | asked |
| `knowledge-base/project/README.md` | ask 22 | asked |
| `apps/web-platform/server/opencode-launcher.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-code-adapter.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-conversation-dispatch.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/opencode-routine-dispatch.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-registry.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-adapter-factory.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-dispatch.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-route-guard.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/ws-handler.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/routines/run-routine.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/auto-sync-trigger.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/support-conversation.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/app/api/dashboard/settings/agent-engine/route.ts` | asks 4–6, 15 | asked |
| `apps/web-platform/components/settings/agent-engine-settings.tsx` | asks 4–6, 15 | asked |
| `apps/web-platform/server/agent-engine-observability.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-engine-persistence.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/cost-writer.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-runner.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/agent-env.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/server/userid-pseudonymize.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/infra/vector.toml` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/lib/feature-flags/server.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/test/opencode-production-seams.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-conversation-dispatch.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/opencode-routine-dispatch.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-engine-registry.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-engine-adapter-factory.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-engine-dispatch.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-engine-settings.test.tsx` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/agent-engine-observability.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/server/cost-writer.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/server/cost-writer-unpriced.test.ts` | asks 5–6, 8, 11–12 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-029-rename-at-boundary-userid-pseudonymisation.md` | asks 1–2, 6, 8 | asked |
| `knowledge-base/engineering/architecture/nfr-register.md` | asks 1–2, 6, 8 | inferred — justification: generated C4/NFR maintenance is required by the architecture gate for the new external link |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md` | asks 1–2, 11–13, 16–17 | asked |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/session-state.md` | asks 1–2, 11–13, 16–17 | asked |
| `knowledge-base/legal/compliance-posture.md` | asks 7, 10 | asked |
| `knowledge-base/legal/article-30-register.md` | asks 7, 10 | asked |
| `knowledge-base/legal/article-30-2-register.md` | asks 7, 10 | asked |
| `knowledge-base/legal/customer-dpa-register.md` | asks 7, 10 | asked |
| `knowledge-base/legal/tenant-dpa-register.md` | asks 7, 10 | asked |
| `knowledge-base/legal/data-processing-agreement-template.md` | asks 7, 10 | asked |
| `knowledge-base/legal/segment-b-design-partner-agreement-draft.md` | asks 3, 9–10 | asked |
| `docs/legal/sub-processors.md` | asks 7, 10 | asked |
| `docs/legal/privacy-policy.md` | asks 7, 10 | asked |
| `docs/legal/data-protection-disclosure.md` | asks 7, 10 | asked |
| `docs/legal/gdpr-policy.md` | asks 7, 10 | asked |
| `docs/legal/terms-and-conditions.md` | asks 7, 10 | asked |
| `docs/legal/acceptable-use-policy.md` | asks 7, 10 | asked |
| `plugins/soleur/docs/pages/legal/sub-processors.md` | asks 7, 10 | asked |
| `plugins/soleur/docs/pages/legal/privacy-policy.md` | asks 7, 10 | asked |
| `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` | asks 7, 10 | asked |
| `plugins/soleur/docs/pages/legal/gdpr-policy.md` | asks 7, 10 | asked |
| `plugins/soleur/docs/pages/legal/terms-and-conditions.md` | asks 7, 10 | asked |
| `plugins/soleur/docs/pages/legal/acceptable-use-policy.md` | asks 7, 10 | asked |
| `knowledge-base/finance/cost-model.md` | asks 3, 9–11 | asked |
| `knowledge-base/product/pricing-strategy.md` | asks 3, 9–11 | asked |
| `apps/web-platform/server/opencode-credential-provider.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-030-multi-tenant-deploy-substrate.md` | asks 3, 9–10 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-041-byok-cap-enforcement-model.md` | asks 3, 9–10 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-278-opt-in-open-web-egress-via-dedicated-connect-gateway.md` | asks 3, 9–10 | asked |
| `knowledge-base/operations/expenses.md` | asks 3, 9–10 | asked |
| `apps/web-platform/supabase/migrations/207_openrouter_api_key_provider.sql` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/supabase/migrations/207_openrouter_api_key_provider.down.sql` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/supabase/verify/207_openrouter_api_key_provider.sql` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/test/supabase-migrations/207-openrouter-api-key-provider.test.ts` | asks 5–6, 8, 11–12 | asked |
| `apps/web-platform/test/api-services-openrouter.test.ts` | asks 5–6, 8, 11–12 | asked |
| `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/letters/openrouter.md` | asks 1–2, 11–13, 16–17 | asked |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/decision-challenges.md` | asks 11–12, 17 | inferred — justification: technical-ruling recording contract requires the challenges artifact |
| `knowledge-base/engineering/architecture/diagrams/model.likec4.json` | asks 1–2, 6, 8 | inferred — justification: generated C4/NFR maintenance is required by the architecture gate for the new external link |
| `apps/web-platform/server/opencode-ws-events.ts` | asks 1–2, 4–6, 8, 11–12, 14 | asked |
| `apps/web-platform/test/opencode-real-sandbox-gauntlet.test.ts` | asks 2–3, 6–10 | inferred — justification: conditional architecture or safety gate required by ADR-349/ADR-030 and the accepted residuals; not baseline scope |
| `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/responses/openrouter.md` | asks 2–3, 6–10 | inferred — justification: conditional architecture or safety gate required by ADR-349/ADR-030 and the accepted residuals; not baseline scope |
| `knowledge-base/legal/data-processing-agreements/openrouter.md` | asks 3, 9–10 | asked |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/model1-architecture.md` | asks 3, 9–10 | asked |

### Split Assessment

- Subsystems touched: 4 — apps/web-platform, docs, knowledge-base, plugins/soleur
- Planned files: 115 | Estimated changed lines: ~3,500 (rough per-file estimate across all phases)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR B synthetic increment, PR C shared production enablement, PR D OpenRouter production delta, PR E separately estimated Model 1. Current PR #14403 remains planning artifacts only.

## Acceptance Criteria

### Functional Requirements

- [ ] Fixed model and binary compatibility are recorded, including actual response `model`, upstream endpoint, tool/reasoning/streaming behavior, and usage/cost fields.
- [ ] One provider write path and the OpenRouter route/register/egress records are implemented and tested; no second write path or provider marketplace is introduced.
- [ ] Synthetic prototype evidence is committed without real keys or customer data, and default-deny posture is unchanged.
- [ ] Shared OpenCode production prerequisites and live conversation/routine dispatch and observability wiring are complete.
- [ ] Provider-specific real-sandbox credential and egress evidence passes before real credentials or entry into the approved set.
- [ ] BYOK written custody permission, customer authorization, upstream routing/fallback, retention, deletion, and residency requirements are satisfied.
- [ ] Phase 2 has a separately estimated managed-key/cap/proxy architecture and all Model 1 legal gates are resolved before managed processing.
- [x] Required `.pen` wireframes and screenshots are committed.
- [ ] Affected test and observability evidence is committed, including production sink and in-surface root-cause discrimination.
- [ ] Every accepted residual has an owner and closure evidence: lifecycle cancellation/erasure, explicit data class, tenant-root erase authorization, production ForTest wiring, root-config census envelope, symmetric routine evidence, and frozen verdict route.
- [ ] The legacy OpenRouter injection decision is documented and all derived provider/service/DB/firewall/census counts and tests pass.
- [ ] ADR, C4, NFR, legal, finance, and pricing artifacts are updated in lockstep and C4 parity checks are green.

### Non-Functional Requirements

- [ ] Performance: record selected-model latency and streaming baselines and agree any regression budget with CTO before enablement; no unmeasured performance claim is made.
- [ ] Security: prove two-tenant isolation, exact-host egress, fail-closed behavior on missing/stale evidence, and absence of credentials from Bash/tools, `/proc`, tenant files, argv, logs, transcripts, and crash artifacts.
- [ ] Accessibility: changed UI meets WCAG 2.2 AA for labels, keyboard operation, visible focus, confirmation dialogs, errors, and reduced motion.
- [ ] NFR register assessment is completed for every affected container/link and every evidence gap has an owner and verification task.

### Quality Gates

- [ ] Affected suites and CI’s required `test` check pass on the pushed head; no competing full battery is run alongside the sibling worktree processes.
- [ ] Documentation links and every prescribed CLI invocation are verified against local help or official sources before user-facing publication.
- [ ] Required CPO and CLO sign-offs and review-time `soleur:engineering:review:user-impact-reviewer` evaluation are complete.
- [ ] Rollback, known-good canary, and known-bad alert injection are proven before enablement expands.
- [ ] Actual effort is measured against the unique WBS and all corrected figures are swept through plan, spec, tasks, session state, issue, and PR text.
