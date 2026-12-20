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
---

# OpenRouter onboarding for hosted OpenCode

## Overview

Plan a phased OpenRouter provider onboarding for hosted OpenCode: complete shared customer-production prerequisites, add one fixed-model customer-BYOK route using the existing custody, lease, egress, settings, and audit interfaces, then design Soleur-paid Model 1 managed execution separately. Keep real credentials and customer data behind the existing deny gates throughout planning and synthetic qualification.

### Current PR production-effect census (2026-12-20)

- At census time, the staged diff contains eight planning/knowledge-base documents and no `apps/`, `.github/`, `scripts/`, or infrastructure file. Rerun this census after every design/task artifact and every push; do not generalize it to future PRs B–E.
- Exact `on.push` / `merge_group` path evaluation found nine matching workflows (72 file-event rows): `ci.yml`, `codeql-main-alert-gate.yml`, `jump-drain-keeper.yml`, `merge-bypass-audit.yml`, `secret-scan.yml`, `skill-security-scan-corpus.yml`, `skill-security-scan-postmerge.yml`, `tenant-integration.yml`, and `vendor-pin-verify.yml`.
- **Effect:** CI/build/security audits run. `tenant-integration.yml` seeds bot fixtures and applies migrations to **`dev_scheduled`**, which is a dev-environment mutation, not production. No production infrastructure apply or deployment was found in the matched job definitions. Audit workflows can write check-run or issue state; inspect run logs before claiming no outward writes.
- Any future `apps/web-platform/**` change, including tests, can trigger `web-platform-release.yml`; every future infra/path-filter and apply-target graph must be re-evaluated before claiming no production mutation. This planning PR authorizes no apply, deploy, credential, customer data, or production inference.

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

- **Provider write path:** reuse `lib/types.ts` `Provider`, `server/providers.ts` `PROVIDER_CONFIG`/`SERVICE_PROVIDERS`, `server/token-validators.ts`, and `server/byok.ts`, but `app/api/services/route.ts` currently has no OpenCode/OpenRouter rollout or eligibility gate and is a mandatory Phase 1 edit. Keep `app/api/keys/route.ts` unchanged. Migration 207 is new; historical migrations stay immutable. Baseline counts are provider config 15→16, service providers 13→14, DB check 16→17. Firewall baseline is 123 hosts; the production delta is 123→123+N only after the exact host set is measured, not an assumed single host.
- **Cross-consumer ruling:** CTO T1 requires hosted-OpenCode-only use with a dedicated legacy exclusion in `agent-runner.ts`/`agent-env.ts`/`agent-runner-sandbox-config.ts`. Do not use `EXCLUDED_FROM_SERVICES_UI`; split injection allowlist from deny census and update engine-specific availability copy and forged-token/env/argv/prompt/census tests.
- **BYOK lease:** `createOpencodeByokProviderForUser(userId, providerId)` filters tenant/provider/valid rows, decrypts v1/v2, zeroizes plaintext, and issues five-minute mode-locked leases with logout latch. Add direct loader, missing/invalid/rotation/delete/logout/no-fallback tests. Logout/refresh does not revoke issued leases or in-flight work; broker settlement must cover completion, error, cancellation, and logout.
- **Model config/provenance:** no hosted model-config writer exists; the gauntlet currently asserts no `opencode.json`. CTO T2 requires a new constrained writer. `agent-engine-contract.ts`, `opencode-web-runtime.ts`, `opencode-conversation-dispatch.ts`, registry, and persistence lack route/model/config/evidence/binary/package binding fields. Historical SQL 138/141 maps OpenCode to `registry-pending`; create migration 209 rather than editing history.
- **Route/launcher/sandbox:** frozen route table, branded resolver, identity/billing locks, full model `-m`, minimal env, and pinned binary are reusable. Direct spawn does not apply bwrap to second-order tools. CTO T4’s complete measured matrix or full #9773 is required before real credentials.
- **Broker/caps/residency:** current cap is per dispatch, EU loader always true, cap loader false, and no atomic reservation/settlement exists. CTO T3/T5 requires new production broker and cap-ledger interfaces/migration 208, default-zero per-tenant budgets, per-model-request atomic estimated reservation, idempotent settlement, authoritative region source, and `unknown` cost blocking paid requests. Legacy env caps, solo-founder RPC, and per-conversation caps are different scopes.
- **Dispatch/observability:** no production conversation/routine caller exists outside tests; reviewed lifecycle channels refuse OpenCode. Route callbacks are optional, persistence drops usage/cost, default observability logs INFO and swallows sink errors, and Vector admits WARN+. CTO T6 requires mandatory Better Stack WARN/ERROR + Sentry telemetry, `ops@jikigai.com`, pseudonymization, and idempotent per-request/generation settlement.
- **WS/settings/status:** `opencode-ws-events.ts` and its test are absent. `lib/types.ts`, `lib/ws-zod-schemas.ts`, `lib/ws-client.ts`, chat surface/message bubble/status indicator, settings composition page/content, and usage/streaming tests need explicit provenance/status handling; numeric zero is not an unavailable-cost substitute. Settings GET hardcodes synthetic data class and the client omits eligibility/context/reason fields.
- **Egress/web-2 delivery:** fresh-host baking already includes the static allowlist and running web-1 has delivery. The IaC architect ruled on 2026-12-19 that running web-2 must use coherent image bake plus the existing gated `web_host_replace` path, not an extension of `deploy_pipeline_fix_web2`. Phase 2 strengthens bootstrap SHA/mode/owner assertions, strict probes, parity/mutation/affected-path guards, and runbook evidence, then requires green apply plus `fresh_boot_ready` and post-replacement proof. Phase 3 alone adds measured provider hosts. Automated SSH satisfies only “no manual SSH”; it does not satisfy immutable re-provisioning. No literal no-SSH channel is invented.
- **Binary:** CTO T2 selects no bump now. Any later bump updates Dockerfile and route-config version/SHA/path together, renews adapter/evidence versions, and repeats affected qualification and old-binding migration/refusal.

### Candidate File Map

- **Phase 1 synthetic:** provider registration and mandatory `/api/services` server gate; dedicated legacy exclusion; synthetic route/register/config-writer fixtures; migration 207; focused API/config/census/settings tests; ADR/C4 sources. No production allowlist or credential approved-set change.
- **Phase 2 shared:** config/binding provenance and migration 209; production broker/cap ledger and migration 208; second-order sandbox; reviewed lifecycle callers; mandatory observability/pseudonymization; usage/cost persistence; WS mapper/client/status/settings projections; fresh-boot/probe/parity hardening plus coherent-image and gated web-2 replacement evidence; ADR/NFR/C4 artifacts.
- **Phase 3 provider delta:** CLO authorization first, then broker real-sandbox/exact-host/model-basket evidence, confirmed register/route/config/evidence bundle, measured allowlist host delta and counts, customer instruments/disclosures, reversible canary and post-deploy evidence.
- **Phase 4 Model 1:** CTO T7’s conditional Connect customer organizations, protected initial-management-key automation, encrypted per-customer management keys, server-side inference-key creation/attribution, independent rotation/revocation, and fresh architecture/estimate. No ordinary-workspace or alternate-key-store fallback.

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
- **Candidate model:** `mistralai/mistral-5-flash` is operator-approved as the Phase 1 candidate, subject to compatibility, legal, and cost verification. Current global and EU catalogs list it with tools, structured outputs, reasoning, and price records, but it is absent from the v2.5.1 bundled snapshot. The dated canonical slug returned 404 from global and EU single-model lookups; record actual response `model` and upstream endpoint before pinning. EU+ZDR eligibility is unverified without plan credentials. Sources: [global model](https://openrouter.ai/api/v1/model/mistralai/mistral-5-flash), [global endpoints](https://openrouter.ai/api/v1/models/mistralai/mistral-5-flash/endpoints), [EU model](https://eu.openrouter.ai/api/v1/model/mistralai/mistral-5-flash), and [EU endpoints](https://eu.openrouter.ai/api/v1/models/mistralai/mistral-5-flash/endpoints).
- **OpenRouter routing/retention:** BYOK/shared fallback defaults require separate analysis; a customer OpenRouter key does not pin the upstream provider or prevent shared-capacity spending. ZDR has Safety Retention, tool/plugin, media, CSAM, and opt-in logging exceptions. Key deletion/disabling may propagate for 300 seconds. Sources: [BYOK](https://openrouter.ai/docs/guides/overview/auth/byok.md), [provider selection](https://openrouter.ai/docs/guides/routing/provider-selection.md), [ZDR](https://openrouter.ai/docs/guides/features/zdr.md), and [API-key deletion](https://openrouter.ai/docs/api/api-reference/api-keys/delete-an-api-key.md).
- **EU routing:** requires Business or Enterprise and `https://eu.openrouter.ai/api/v1`; prompts/completions are processed in Europe, but account, billing, authentication, security, and operational records may remain in the US. BYOK deployment region is primarily the customer’s responsibility and declarations are unverified/cached. Sources: [in-region routing](https://openrouter.ai/docs/guides/features/in-region-routing.md) and [BYOK](https://openrouter.ai/docs/guides/overview/auth/byok.md).
- **Model 1 inputs:** workspaces isolate keys/settings/budgets, management keys are administrative rather than inference credentials, and workspace budgets allow already-dispatched requests to finish with slight overage. OpenRouter Connect offers separate customer organizations and parent/platform billing but is Beta and manually entitlement-gated. Ordinary Terms restrict resale/competing services; written commercial permission is required. Sources: [workspaces](https://openrouter.ai/docs/guides/features/workspaces.md), [workspace budgets](https://openrouter.ai/docs/guides/features/workspaces/workspace-budgets.md), [OpenRouter Connect](https://openrouter.ai/docs/guides/overview/auth/openrouter-connect.md), and [terms](https://openrouter.ai/terms).
- **DPA/custody:** CLO ruled on 2026-12-19 that customer-direct billing does not remove Jikigai from hosted BYOK processing. The standalone DPA is future-effective **2027-01-10**, not current on 2026-12-18 or 2026-12-19. Obtain written role/lifecycle permission, explicit customer authorization, and the currently executed account-specific DPA/EU/transfer stack before any real or test credential or customer data. Re-review transition no later than 2027-01-03 and again on 2027-01-10 through enrolled follow-through automation. Sources: [DPA](https://openrouter.ai/data-processing-agreement), [privacy](https://openrouter.ai/privacy), [OAuth](https://openrouter.ai/docs/guides/overview/auth/oauth.md), and `knowledge-base/project/specs/feat-openrouter-hosted-opencode/decision-challenges.md` §CLO Rulings.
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
- Plan adjustments: use a concrete model ID rather than a moving latest alias; compare env-shape with proxy/sentinel patterns (CTO T3 subsequently required the production broker); evaluate OAuth only as an authorization reference while retaining Soleur custody; map generation metadata into existing route-decision events without collecting generation content; evaluate management APIs/Connect/limits as Phase 4 inputs while retaining a fresh architecture and estimate.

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
| Cap and residency loaders are real | EU loader always returns true, cap loader false, and Model-1 key loader defaults null | Define and implement real cap/residency policy and loaders |
| Customer-direct BYOK avoids Jikigai processing | CLO ruled on 2026-12-19 that Jikigai validates, stores, decrypts, leases, and uses the key and transmits workspace content | Use hosted-BYOK role wording; obtain written role/lifecycle permission, explicit customer authorization, and current instruments before any real or test credential |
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
4. Provider-specific qualification: pinned-binary compatibility, synthetic decoy/lease/launcher/deny-census/egress/route tests, then CLO-authorized real-sandbox broker credential and exact-host evidence before approving the production broker shape or writing reviewed egress records. Env shape remains synthetic-only under CTO T3.
5. Parallel legal/vendor track: customer-direct BYOK custody and authorization, upstream routing/fallback, retention/ZDR/deletion/incident/residency evidence, internal compliance person-days, and separate external waiting. Keep Model 1 reseller/DPA/subprocessor/upstream/cap/Gate A review separate.
6. Production BYOK enablement only after every independent gate passes: confirmed register cell, customer qualification, cap/residency policy, credential shape, reviewed egress evidence, live dispatch and observability, legal approvals, deployment and post-deploy verification.
7. Separate Phase 4 architecture and fresh estimate: CTO T7’s conditional Connect customer organizations, protected one-time-key recovery and purpose-separated custody, independent revocation/rotation, founder-cap and in-flight semantics, credential delivery, managed onboarding, usage attribution, and full Model 1 legal review.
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

- **Eligibility:** `opencode-route-config.ts` remains the single default-deny chokepoint, and `/api/services` needs its own server-side actor/tenant/rollout write gate before provider registration. Route identity includes provider, exact model, and billing mode; a route row, hidden client card, or flag flip alone never authorizes production.
- **Legacy consumers:** CTO T1 restricts OpenRouter to hosted OpenCode through a dedicated legacy-consumer exclusion. `/api/services` remains available, legacy sessions never receive the key, and the legacy tool deny census explicitly retains `OPENROUTER_API_KEY`; `EXCLUDED_FROM_SERVICES_UI` is not used.
- **Credential custody:** existing `api_keys` encryption/RLS and `createOpencodeByokProviderForUser(userId, providerId)` remain authoritative for BYOK. Model 1 conditionally uses CTO T7’s Connect customer organizations and per-customer management keys behind control-plane/inference brokers, with no workspaces or alternate-key-store fallback and no keys in ordinary Terraform state.
- **Model config/provenance:** CTO T2 requires a constrained, server-owned, atomic, versioned model-config writer on v2.5.1. Persist route/model/config/evidence/binary/package digests and recheck them on continuation. Existing-run inference refuses mismatches; authorized cancellation/erasure remains available.
- **Delivery:** CTO T3 requires a credential/inference broker or proxy for production. Env shape is synthetic-only. The broker verifies lease, key state, exact binary/config/model/endpoint/register/policy/egress evidence and atomic cap reservation before decrypting or releasing a credential; no alternate environment, saved-account, plugin, or direct-SDK path exists.
- **Sandbox/egress:** derived census membership is not enforcement. CTO T4 permits a measured equivalent only after the complete exact-image real-sandbox matrix passes; full #9773 is mandatory on failure or staleness. Reviewed exact hosts are measured across validation, inference, fallback, upstream providers, and telemetry.
- **Dispatch/observability:** CTO T6 requires reviewed live conversation/routine lifecycle channels, binding-provenance checks, mandatory Better Stack WARN/ERROR and Sentry telemetry, domain-separated pseudonymization, idempotent usage settlement, and `ops@jikigai.com` alert acknowledgement. Route ALLOW is not run success; sink failure stops new requests.
- **Cap semantics:** CTO T5 defaults every tenant to zero until an explicit budget exists. Atomic estimated-cost reservation occurs before every new model request, with idempotent settlement/reconciliation and in-flight exposure. UX says “stop new requests,” never “maximum final spend”; unknown cost blocks paid requests. Residency comes from an authoritative workspace/organization source; unknown remains EU and `euEligible=false`.
- **UI:** use value-focused screens without a provider marketplace or silent/dynamic model substitution. Required factual model, custody, region, cap, availability, and model-change notices remain visible. The original baseline is preserved and any changed claim receives delta/accessibility/flow review.

### Implementation Phases

#### Phase 0 — Planning and architecture alignment (current PR #14403)

**Status:** in progress — planning and authorization holds are open.

- Captured the phased brainstorm, spec, research insights, estimate-correction learning, consolidated project docs, and original 11 approved baseline wireframes with verification notes.
- Validated issue/PR states, current code and ADRs, the Property List and Cut List, stack skills, C4 models, NFRs, community overlap, and official vendor documentation.
- Merged refreshed `origin/main` `1921819ef80589a824c93931f58918fe2ce57fbf` as `efa5f9b24b`; C4 count-parity baseline passed 13/13.
- CTO T1–T8 and CLO L1–L4 rulings, operator conditional charter terms, the advisory GDPR pass, and the founder-check NO-BLOCK outcome are recorded. The required design delta, remaining plan gate sections/file map and WBS re-estimation, sharp-edges verification, plan review, and tasks generation are incomplete.

**Current authorization:** CPO’s conditional GO applies only to flag-off synthetic work after the plan gates pass; it is not approval to start `work` now. Shared enablement is HOLD, and customer BYOK/Model 1 are not approved. CTO keeps every production flag and credential path off. CLO blocks real credentials, customer data, EU-enabled routing, and Model 1.

**Success criteria:** operator scope and candidate are explicit, research and domain coverage are complete, all required rulings and plan gates are recorded, the revised design delta is verified, live artifacts remain at stable paths, and no real credential or customer data is used.

#### Phase 1 — Flag-off synthetic OpenRouter increment (PR B)

**Status:** conditional CPO GO only after Phase 0 plan gates and required synthetic-scope sign-offs pass; no implementation has started.

**Estimated effort:** 2–3 engineering days, excluding separately owned design/review/QA work.

1. Add `openrouter` to the provider union/config/validator and migration 207 only through `/api/services`. Add a server-side actor/tenant/rollout/eligibility write gate using the existing feature-flag mechanism before validation, encryption, upsert, or deletion; keep `/api/keys` unchanged. Prove direct forged requests cannot bypass the gate.
2. Implement CTO T1’s dedicated legacy-consumer exclusion. Split legacy injection allowlist from deny census, preserve explicit `OPENROUTER_API_KEY` denial to legacy tools, and replace generic agent-availability copy with engine-specific copy. Update provider config 15→16, service providers 13→14, DB check 16→17, and every derived argv/prompt/census expectation; make no production firewall change in this phase.
3. Add a synthetic OpenRouter route shape with the candidate model, `OPENROUTER_API_KEY`, billing `byok`, synthesized egress fixtures, and an UNVERIFIED register cell. Keep the engine flag, production credential paths, and customer-data denial unchanged.
4. Create the constrained server-owned model-config writer and synthetic tests required by CTO T2: atomic temp-file-plus-rename, schema/version constraints, approved provider/model/baseURL/routing shape only, no tenant-writable config, saved accounts, plugins, discovery substitution, or default-model fallback. Record the config digest for later binding provenance; do not enable inference.
5. Add synthetic route, lease, launcher, adapter, runtime, settings, egress, observability, WS/status, and cross-consumer fixtures. Record synthetic qualification only; do not enter any production credential approved set or write customer reviewed evidence. Update ADR/C4 sources and regenerate `model.likec4.json`; run affected suites and C4 parity checks.

**Success criteria:** affected synthetic suites and C4 checks pass; provider/service/DB count transitions are exact; the server write gate and legacy exclusion cannot be bypassed; default-deny posture is unchanged; no real key, customer data, or production enablement occurs.

#### Phase 2 — Shared OpenCode production enablement (PR C)

**Status:** HOLD — CPO shared-enablement approval and CTO production envelope are required before implementation.

**Estimated effort:** 5–10 engineering days, owned independently of OpenRouter. Full #9773 instead of a measured equivalent is weeks-scale and outside this range.

1. Implement and prove the real second-order sandbox boundary or obtain CTO T4’s written measured equivalent after the complete exact-image matrix: deploy identity, process census, two-tenant negatives/positive controls, same-UID inspection, credential actuals, effective egress, lifecycle races, in-surface telemetry, residuals, expiry, and rollback. Full #9773 is mandatory on any failure or stale evidence.
2. Integrate the CTO T2 model-config writer with the launcher and add binding-provenance migration 209 plus route/model/config/evidence/binary/package digest checks in contract, persistence, registry, conversation/routine dispatch, and web runtime. Existing-run inference refuses mismatches; authorized cancellation/erasure remains available. Do not edit historical migrations 138/141.
3. Implement CTO T3/T5’s production inference broker and cap ledger migration 208: default-zero explicit per-tenant budgets, atomic estimated-cost reservation before every model request across instances, idempotent settlement/reconciliation, in-flight exposure, and `unknown` cost blocking paid requests. Add authoritative workspace/organization residency loaders and persist an explicit customer data class.
4. Wire reviewed live conversation and routine new-run, continue, cancel, reconcile, resume, and erase channels with caller-workspace authorization, registry workflow/data-class qualification, and persisted binding-version checks. Route ALLOW remains pre-spawn eligibility only.
5. Wire mandatory production telemetry through existing Better Stack/Sentry surfaces: dedicated WARN/ERROR marker that survives Vector filtering, Sentry failure mirroring, domain-separated pseudonymization under ADR-029, `ops@jikigai.com` alert routing, and known-bad receipt/acknowledgement. Sink failure stops new requests and is itself observable. Add the OpenCode WS/event mapper and preserve reported/estimated/unavailable usage and cost provenance through client/status projections.
6. Project real eligibility/context and effective-key/dependent-run state into settings, Connected Services, and chat status, including flag-off, connect, rotation, failure, removal, cap, and managed-onboarding states. Preserve unavailable cost as `unknown`, never zero.
7. Close the shared running-web-2 static-allowlist gap through CTO T23’s compliant baseline: strengthen fresh-boot installed-versus-seed SHA-256/mode/ownership assertions, strict positive/negative probes, parity/mutation/affected-path guards, and runbook evidence. Before any apply, wire the strict post-apply proof loop in `.github/workflows/apply-web-platform-infra.yml` and strict host name/id/anchor verdicts in `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh`; the current best-effort trail, skipped-read exit 0, and existence-only bootstrap check are not compliance proof. Publish a coherent image and use the existing reviewer-gated `web_host_replace` workflow only after those checks are mutation-tested. Do **not** extend `terraform_data.deploy_pipeline_fix_web2` or its hot-trigger sets. Require green apply plus replacement-bound `fresh_boot_ready`, installed-file proof, firewall probes, and Actions/Sentry evidence. Rollback is a revert plus known-good image and another reviewed replacement; a red replacement remains drained. Do not claim zero downtime or infer live load-balancer weight. Add no OpenRouter host in this shared phase and keep the count at 123.
8. Close every accepted residual: lifecycle cancellation/erasure, explicit data class, tenant-root erase authorization, production ForTest wiring, root-level config census envelope, symmetric routine evidence, and frozen `OpencodeRouteVerdict.route`.
9. Update ADR/NFR/C4 artifacts and run the affected production-seam, dispatch, registry, broker/ledger, observability, settings, WS/client, UI, delivery, and C4 suites.

**Success criteria:** every shared gate is independently proven with synthetic data before provider-specific production enablement. Production flags and credential paths remain off pending the separate production envelope; no real credential or customer data is used.

#### Phase 3 — OpenRouter production delta (PR D)

**Status:** not approved; CPO/customer-BYOK, CTO production, and CLO L1–L3 holds remain.

**Estimated effort:** 3–5 engineering days after Phase 2, plus separately estimated review/requalification and external legal/vendor waiting.

1. Before any real or test credential or customer data, satisfy CLO L1–L3: exact candidate license/commercial/attribution terms, written Jikigai/OpenRouter/Mistral role and lifecycle permission, explicit customer authorization, and current account-specific DPA/EU/transfer instruments. Verify upstream routing/fallback, retention/ZDR/deletion/incident handling, and residency evidence; keep EU eligibility off until the complete data map is accepted.
2. Only after that authorization, run OpenRouter-specific real-sandbox broker credential and exact-host qualification with the separately authorized test credential and synthetic content. Measure CTO T8’s representative task basket in the pinned image and record actual response model/endpoint, one-attempt behavior, quality, TTFT, p50/p75/p95 latency, streaming/retries, and cost per successful approved outcome before setting the versioned regression budget. Approve the broker credential shape and write reviewed egress records only after evidence passes; env shape remains synthetic-only.
3. Confirm the OpenRouter register cell and real fixed-model route; freeze `OpencodeRouteVerdict.route` and prove mutation fails. Complete customer-data qualification and real cap/residency facts. Add only the measured exact production host set to the allowlist and re-derive firewall counts/tests; do not assume a single host or a 123→124 transition.
4. Run a reversible production-like canary with known-good rollback and known-bad alert injection only after every independent gate passes. Complete UI delta review, accessibility/browser QA, field Core Web Vitals observability, and post-deploy verification before expanding enablement.

**Success criteria:** legal authorization precedes any real or test credential; every independent gate passes before customer data. Rollback and alert paths are proven, and no unapproved model, provider, endpoint, or credential fallback occurs.

#### Phase 4 — Soleur-paid Model 1 (PR E)

**Status:** not approved; operator scope, CPO, CTO architecture, CLO L4, CFO commercial, and Gate A holds remain. Flag-off architecture design only.

**Estimated effort:** fresh architecture and estimate required before implementation; do not reuse the BYOK increment as a Model 1 estimate.

1. Implement only CTO T7’s conditional Connect customer-organization architecture after CLO L4, Connect entitlement, and operator approval: parent billing, per-customer management keys, protected provisioning control plane, server-side workspace-scoped inference-key creation, `external.user` attribution, and short-lived inference leases. Ordinary workspaces and alternate key stores are not fallbacks.
2. Design and estimate a separate protected provisioning control plane triggered by Terraform/CI for initial Connect organization/management-key automation. Terraform handles only non-secret intent/status/IDs; parent and customer keys never enter ordinary Terraform state, plans, outputs, cloud-init, user_data, tenant runtimes, logs, or argv. Prove one-time-key replay/recovery before implementation: timeout, 409, 429, 500, response loss, and database-commit failure must not strand an organization. Add purpose-separated management/inference metadata within existing encrypted custody so the current `user_id,provider` upsert cannot overwrite or lease one key type as the other; prove independent non-destructive rotation/revocation. Direct Terraform HTTPS initial-key handling, `sensitive=true`, and dashboard/CLI fallback are rejected.
3. Implement the approved per-tenant store, monthly cap/usage ledger, real Model-1 loaders, managed onboarding, budget/estimate/written-extension backend and UI, in-flight exposure disclosure, and usage attribution only after architecture and commercial approval.
4. Complete Model 1 reseller/terms, current DPA, subprocessor, upstream-provider, residency, cap-overage, Gate A, privacy/mirror, finance, tax, support, liability, and pricing reviews. HIPAA/protected-health data classes remain denied by construction.

**Success criteria:** a separately reviewed Connect/control-plane architecture and complete estimate exist before code, and no managed customer processing or recharge occurs until every Model 1 legal and technical gate passes.

### Effort and Schedule Reconciliation

- **CTO T25 withdrew the 10–18-day envelope and every component range as confirmed estimates.** Phases 1, 2, and 3 are each **UNESTIMATED**. The earlier 8–15-day figure and the 2–3/5–10/3–5 component ranges are withdrawn history only; no revised numeric range is approved.
- **Required estimation method:** assign every capability and acceptance criterion one owner and one unique work package; classify existing unchanged, reuse with adaptation, net-new, or external dependency; estimate adaptation, integration, threat modeling, migrations, positive/negative tests, telemetry, operational evidence, and documentation; count shared suites once and later phases only their deltas; sum unique packages for engineering person-days and derive elapsed schedule from the critical path. Recalibrate from Phase 1 actuals and after any binary, model, package, host, or recovery-scope change. Never convert file count directly to days.
- **Draft WBS evidence:** `knowledge-base/project/specs/feat-openrouter-hosted-opencode/wbs-estimate.md` packages the work into P1–P25 and computes **57–104 engineering person-days**, plus **18–31 person-days** of separately named design/review/QA/compliance/rollout packages. Confidence is low and CTO/CFO review is pending; this draft does **not** change the UNESTIMATED status or authorize a schedule.
- **Separate estimates:** design-delta completion, plan/domain/architecture review, QA/accessibility/browser verification, internal legal/compliance, external legal/vendor waiting, full #9773, triggered requalification, and production rollout evidence. External waiting is elapsed time, not engineering effort. Earlier 3–6/6–12 internal-compliance figures are also unconfirmed hypotheses, not approved ranges. Operator-approved external-counsel spending remains **US$0 for now**.
- CTO T2 selects no binary bump now. Any later bump, requalification, review, rollout evidence, and existing-run migration requires a fresh estimate; the earlier 1–3-day mechanics figure is withdrawn history. Phase 4 Model 1 engineering, including initial Connect management-key automation and one-time-key recovery, requires a fresh architecture and estimate.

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

Paths repeated across phases are different work packages, not duplicate effort. Conditional paths are called out explicitly and are not baseline scope. Phase 0 documents belong to current PR #14403 and are excluded from the implementation-WBS path count.

### Phase 0 — Current planning PR #14403

- `knowledge-base/project/plans/2026-12-18-feat-openrouter-onboarding-for-hosted-opencode-plan.md`
- `knowledge-base/project/brainstorms/2026-12-18-openrouter-hosted-opencode-brainstorm.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/spec.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/session-state.md`
- `knowledge-base/project/learnings/workflow-issues/2026-12-18-estimate-scope-double-count-hosted-opencode.md`
- `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md`

### Phase 1 — Synthetic increment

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
- `apps/web-platform/components/settings/connected-services-content.tsx` — flag-off and engine-specific availability copy
- `apps/web-platform/app/(dashboard)/dashboard/settings/services/page.tsx` — server-derived rollout/eligibility props
- `apps/web-platform/test/providers.test.ts`
- `apps/web-platform/test/token-validators.test.ts`
- `apps/web-platform/test/feature-flags-debug-mode.test.ts`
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
- `apps/web-platform/test/agent-env.test.ts`
- `apps/web-platform/test/agent-runner-byok-migration.test.ts`
- `apps/web-platform/Dockerfile` — only if CTO later requires a bump
- `apps/web-platform/test/opencode-binary-pin.test.ts` — only if CTO later requires a bump
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md`
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/exploration/routes-v0.md`
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/exploration/opencode-adapter-design.md`
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/spec.md`
- `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`
- `knowledge-base/engineering/architecture/decisions/ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/engineering/architecture/diagrams/c4-model.md`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — generated, never hand-edited
- `knowledge-base/project/components/web-platform.md`
- `knowledge-base/project/README.md`

### Phase 2 — Shared production enablement

- `apps/web-platform/server/opencode-launcher.ts`
- `apps/web-platform/server/opencode-code-adapter.ts`
- `apps/web-platform/server/opencode-conversation-dispatch.ts`
- `apps/web-platform/server/opencode-routine-dispatch.ts`
- `apps/web-platform/server/opencode-credential-provider.ts`
- `apps/web-platform/server/opencode-model-config.ts`
- `apps/web-platform/server/opencode-egress-evidence.ts`
- `apps/web-platform/server/opencode-sandbox.ts`
- `apps/web-platform/server/opencode-web-runtime.ts`
- `apps/web-platform/server/agent-engine-reviewed-definitions.ts`
- `apps/web-platform/server/agent-engine-contract.ts`
- `apps/web-platform/server/agent-engine-registry.ts`
- `apps/web-platform/server/agent-engine-adapter-factory.ts`
- `apps/web-platform/server/agent-engine-dispatch.ts`
- `apps/web-platform/server/agent-engine-route-guard.ts`
- `apps/web-platform/server/agent-engine-data-egress-policy.ts`
- `apps/web-platform/server/ws-handler.ts`
- `apps/web-platform/server/routines/run-routine.ts`
- `apps/web-platform/server/auto-sync-trigger.ts` — only if the entry-point census requires it
- `apps/web-platform/server/support-conversation.ts` — only if the entry-point census requires it
- `apps/web-platform/app/api/dashboard/settings/agent-engine/route.ts`
- `apps/web-platform/components/settings/agent-engine-settings.tsx`
- `apps/web-platform/components/settings/connected-services-content.tsx`
- `apps/web-platform/components/settings/settings-content.tsx`
- `apps/web-platform/app/(dashboard)/dashboard/settings/page.tsx`
- `apps/web-platform/components/chat/chat-surface.tsx`
- `apps/web-platform/components/chat/message-bubble.tsx`
- `apps/web-platform/components/chat/status-indicator.tsx`
- `apps/web-platform/lib/ws-zod-schemas.ts`
- `apps/web-platform/lib/ws-client.ts`
- `apps/web-platform/server/agent-engine-observability.ts`
- `apps/web-platform/server/agent-engine-persistence.ts`
- `apps/web-platform/server/cost-writer.ts`
- `apps/web-platform/server/api-usage.ts`
- `scripts/encryption-posture-ledger.json` — register broker connection and cap/provenance processing evidence
- `apps/web-platform/server/userid-pseudonymize.ts` — required by CTO T6
- `apps/web-platform/infra/vector.toml` — required WARN/ERROR admission and identifier scrubbing
- `apps/web-platform/lib/feature-flags/server.ts` — production envelope wiring
- `apps/web-platform/infra/soleur-host-bootstrap.sh` — installed-versus-seed SHA-256, mode 0644, and root:root assertions
- `apps/web-platform/infra/cron-egress-postapply-assert.sh` — discriminate enforced drop from DNS/refusal/infrastructure failure
- `apps/web-platform/infra/cron-egress-enforce-probe.sh` — strict generic positive/negative proof
- `apps/web-platform/infra/cron-egress-enforce-probe.test.sh` — probe-pair lockstep and inconclusive-result mutations
- `apps/web-platform/infra/cron-egress-firewall.test.sh` — generic probe contract; Phase 2 count remains 123
- `apps/web-platform/infra/web-host-provisioner-parity.test.sh` — classify static file as birth-covered/replace-delivered
- `apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh` — non-vacuous fresh-boot coverage mutations
- `apps/web-platform/infra/fresh-boot-parity.test.sh` — pin bootstrap SHA/mode/ownership assertions
- `apps/web-platform/infra/suite-shard-legs.tsv` — only after re-measuring changed suites
- `apps/web-platform/infra/suite-durations.tsv` — only after re-measuring changed suites
- `scripts/lib/test-affected-paths.sh` — static-only and probe/bootstrap classifier coverage
- `.github/workflows/apply-web-platform-infra.yml` — wire strict post-apply replacement identity/readiness proof; current best-effort trail is insufficient
- `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh` — require strict host name/id/anchor verdicts; skipped web reads are not readiness
- `apps/web-platform/infra/fresh-host-boot-trail.test.sh` — strict-mode, host-identity, deadline, and skipped-read mutations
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
- `apps/web-platform/test/agent-engine-settings.test.tsx`
- `apps/web-platform/test/components/settings/connected-services-content.test.tsx`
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

### Phase 3 — OpenRouter production delta

- `apps/web-platform/server/opencode-route-config.ts` — confirmed cell/route and frozen verdict
- `apps/web-platform/server/opencode-egress-evidence.ts` — customer reviewed record with config/evidence/adapter versions
- `apps/web-platform/server/opencode-model-config.ts` — approved provider model/config bundle
- `apps/web-platform/server/opencode-inference-broker.ts` — provider endpoint/credential/cap qualification
- `apps/web-platform/server/opencode-cap-ledger.ts` — provider estimate/report/reconciliation qualification
- `scripts/encryption-posture-ledger.json` — exact provider connection/host and approved legal anchors
- `apps/web-platform/server/agent-engine-reviewed-definitions.ts` — customer qualifications and rollout
- `apps/web-platform/server/agent-engine-contract.ts` — provider binding bundle
- `apps/web-platform/server/opencode-web-runtime.ts` — provider binding verification
- `apps/web-platform/server/opencode-conversation-dispatch.ts` — real customer facts
- `apps/web-platform/app/api/dashboard/settings/agent-engine/route.ts` — explicit customer data class
- `apps/web-platform/components/settings/agent-engine-settings.tsx`
- `apps/web-platform/components/settings/connected-services-content.tsx`
- `apps/web-platform/components/chat/chat-surface.tsx`
- `apps/web-platform/components/chat/message-bubble.tsx`
- `apps/web-platform/components/chat/status-indicator.tsx`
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
- `apps/web-platform/test/opencode-ws-events.test.ts`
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
- `apps/web-platform/test/ws-usage-update.test.ts`
- `apps/web-platform/test/ws-streaming-state.test.ts`
- `apps/web-platform/test/sentry-client-webvitals.test.ts`
- `apps/web-platform/test/web-egress.test.ts`
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md`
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

### Phase 4 — Soleur-paid Model 1 (conditional on CLO L4, Connect entitlement, and a fresh estimate)

- `apps/web-platform/server/opencode-credential-provider.ts` — Connect per-customer management/inference lease loader
- `apps/web-platform/server/opencode-inference-broker.ts` — Model-1 attribution and per-request cap enforcement
- `apps/web-platform/server/opencode-conversation-dispatch.ts` — Model-1 key/monthly-cap/residency loaders
- `apps/web-platform/server/agent-engine-reviewed-definitions.ts` — Model-1/customer qualifications
- `apps/web-platform/server/agent-engine-registry.ts` — only if the selected architecture changes it
- `apps/web-platform/server/agent-engine-adapter-factory.ts` — only if the selected architecture changes it
- `apps/web-platform/server/agent-engine-dispatch.ts` — only if the selected architecture changes it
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

New migration ordinals are provisional. A 2026-12-19 `git fetch origin --prune` plus all-`refs/remotes/origin` tree probe found highest ordinal 206 and no 207–209 claim; recheck every pushed ref at the last rebase before implementation. Phase 0 documents belong to current PR #14403 and are excluded from the implementation-WBS path count.

### Phase 0 — Current planning PR #14403

- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/decision-challenges.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/byok-exception-charter.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/gdpr-gate-2026-12-19.md`
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/wbs-estimate.md` — draft bottom-up package estimate pending CTO/CFO review
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/tasks.md` — generated after plan review from the finalized plan
- `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-2026-12-18.pen` — required revised delta; original baseline remains untouched

### Phase 1 — Synthetic increment

- `apps/web-platform/supabase/migrations/207_openrouter_api_key_provider.sql`
- `apps/web-platform/supabase/migrations/207_openrouter_api_key_provider.down.sql`
- `apps/web-platform/supabase/verify/207_openrouter_api_key_provider.sql`
- `apps/web-platform/test/supabase-migrations/207-openrouter-api-key-provider.test.ts`
- `apps/web-platform/test/api-services-openrouter.test.ts`
- `apps/web-platform/server/opencode-model-config.ts`
- `apps/web-platform/test/opencode-model-config.test.ts`
- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/letters/openrouter.md` — draft only; sending requires separate authorization and genuine recipient review

### Phase 2 — Shared production enablement

- `apps/web-platform/server/opencode-inference-broker.ts`
- `apps/web-platform/server/opencode-cap-ledger.ts`
- `apps/web-platform/server/opencode-ws-events.ts`
- `apps/web-platform/supabase/migrations/208_opencode_request_cap_ledger.sql`
- `apps/web-platform/supabase/migrations/208_opencode_request_cap_ledger.down.sql`
- `apps/web-platform/supabase/verify/208_opencode_request_cap_ledger.sql`
- `apps/web-platform/test/supabase-migrations/208-opencode-request-cap-ledger.test.ts`
- `apps/web-platform/supabase/migrations/209_opencode_binding_provenance.sql`
- `apps/web-platform/supabase/migrations/209_opencode_binding_provenance.down.sql`
- `apps/web-platform/supabase/verify/209_opencode_binding_provenance.sql`
- `apps/web-platform/test/supabase-migrations/209-opencode-binding-provenance.test.ts`
- `apps/web-platform/test/opencode-inference-broker.test.ts`
- `apps/web-platform/test/opencode-cap-ledger.test.ts`
- `apps/web-platform/test/opencode-ws-events.test.ts`
- `apps/web-platform/test/opencode-production-observability.test.ts`
- `apps/web-platform/test/opencode-in-surface-telemetry.test.ts`
- `apps/web-platform/test/opencode-real-sandbox-gauntlet.test.ts` — real arm and evidence, distinct from synthetic fixtures
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/shared-sandbox-equivalent.md` — only after a genuine complete matrix and CTO record exist; never fabricate evidence

### Phase 3 — OpenRouter production delta

- `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/responses/openrouter.md` — only when genuine written response evidence exists; never fabricate it
- `knowledge-base/legal/data-processing-agreements/openrouter.md` and applicable customer instruments — exact paths determined by CLO; commit only genuine executed/written evidence
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/candidate-qualification.md` — genuine pinned-image model/task-basket and broker/egress evidence only
- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/post-deploy-verification.md` — genuine canary/alert/CWV/post-deploy evidence only
- `scripts/followthroughs/openrouter-dpa-transition-14416.sh` — notify-only probe for dedicated tracker #14416
- `scripts/followthroughs/openrouter-dpa-transition-14416.test.sh` — never-0/never-1 and transition-window mutations
- `scripts/followthroughs/openrouter-cwv-14417.sh` — field-CWV probe for dedicated tracker #14417
- `scripts/followthroughs/openrouter-cwv-14417.test.sh` — positive-liveness/window/scrub mutations

### Phase 4 — Soleur-paid Model 1 (conditional on CLO L4, Connect entitlement, and a fresh estimate)

- `knowledge-base/project/specs/feat-openrouter-hosted-opencode/model1-architecture.md` — Phase 4 Connect/control-plane architecture, complete file map, and fresh estimate required by FR8. PR E implementation paths are derived and reviewed in that artifact rather than guessed here.

## Open Code-Review Overlap

Checked 174 unique implementation paths (Phase 0 documents excluded) against open `code-review` issue bodies on 2026-12-20 using `gh issue list --json` followed by standalone `jq --arg`. Six unique open issues match across 10 issue-path rows; none is folded into this plan. Issue states and bodies were re-read before disposition.

- `apps/web-platform/lib/types.ts`, `apps/web-platform/lib/ws-zod-schemas.ts`, and `apps/web-platform/server/agent-runner.ts` — **#3242, tool_use raw name field:** **Acknowledge.** Usage-provenance and legacy-census edits do not re-add raw tool names or alter `tool_use` emitters. The raw-name versus agent-only-channel threat model remains a dedicated decision.
- `apps/web-platform/server/ws-handler.ts`, `apps/web-platform/lib/ws-zod-schemas.ts`, and `apps/web-platform/lib/ws-client.ts` — **#3374, slot_reclaimed WS frame:** **Acknowledge.** This plan extends the existing `usage_update` provenance and OpenCode lifecycle mapping; it does not add `slot_reclaimed`, wedge-state recovery, or a new frame family. That separate design remains open.
- `apps/web-platform/lib/ws-client.ts` — **#3280, history-fetch reducer refactor:** **Acknowledge.** Changes are limited to usage/status reduction and preserve history-fetch abort/resume behavior and the hook contract. The architectural reducer refactor remains open and is not smuggled into this feature.
- `apps/web-platform/server/token-validators.ts` — **#9188, LinkedIn openid-only userinfo probe:** **Acknowledge.** OpenRouter validation uses its own provider-specific endpoint and failure semantics, not LinkedIn’s retry or organizationalEntityAcls accept arm. The LinkedIn per-app decision remains open.
- `apps/web-platform/server/ws-handler.ts` — **#2191, clearSessionTimers/jitter/consecutive-failure close:** **Acknowledge.** This plan does not change subscription refresh timers, jitter, or failure-close semantics. Intersecting lifecycle edits must preserve those behaviors and keep the refactor separate.
- `apps/web-platform/test/agent-runner-tools.test.ts` — **#3454, expose pdf_metadata as an MCP tool:** **Acknowledge.** Test edits are limited to OpenRouter census coverage; no PDF metadata tool, schema, sandbox hook, or directive change is included.

The final map no longer edits `infra/server.tf` or `plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts`, so earlier #2197/#3216 hits are not current overlaps. Their existing mechanisms remain regression references only.

## User-Brand Impact

- **If this lands broken, the user experiences:** their hosted OpenCode session fails closed with `ROUTE_UNAVAILABLE`, silently runs a different model or provider than the route promised, shows a connected credential while dependent runs are paused, or incurs a quality/cost surprise on work they trusted Soleur to run.
- **If this leaks, the user's [data / workflow / money] is exposed via:** a tenant OpenRouter key reaching OpenCode’s Bash tools, `/proc`, tenant-readable files, argv, logs, transcripts, or session database and being exfiltrated by prompt-injected code; EU tenant code reaching a residency-ineligible provider or upstream endpoint; or spend exceeding the founder’s cap because in-flight requests completed after the cap was reached.
- **Brand-survival threshold:** `single-user incident`.
- **Threshold decision (challengeable):** a credential leak, residency violation, unapproved model/provider substitution, or cap breach harms one founder completely; an `aggregate pattern` threshold would understate that concentrated blast radius.
- **Sign-off:** CPO sign-off is required at plan time before `soleur:work` begins. The 2026-12-19 CPO decision is conditional GO only for flag-off synthetic work after plan gates; shared enablement is HOLD and customer BYOK/Model 1 are not approved. `soleur:engineering:review:user-impact-reviewer` must also sign off before work under the single-user-incident threshold and will be invoked again at review time.

## GDPR / Compliance Gate

The 2026-12-19 advisory pass is recorded at `knowledge-base/project/specs/feat-openrouter-hosted-opencode/gdpr-gate-2026-12-19.md`. **This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.** Important findings cover lawful-basis/retention metadata, erasure and caller authorization, current Chapter V instruments, server-side API authorization, lease/logout/offboarding behavior, customer notice/DPIA evidence, and synthesized fixtures. No Critical Art. 9 column-name match was found; regulated/HIPAA workspace content remains prohibited without separate review. CLO L1–L4 blocks remain controlling.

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

| `knowledge-base/project/plans/2026-12-18-feat-openrouter-onboarding-for-hosted-opencode-plan.md` | asks 1–22 | inferred — justification: current planning artifact required by the selected plan workflow |
| `knowledge-base/project/brainstorms/2026-12-18-openrouter-hosted-opencode-brainstorm.md` | asks 1–22 | inferred — justification: current planning artifact required by the selected plan workflow |
| `knowledge-base/project/learnings/workflow-issues/2026-12-18-estimate-scope-double-count-hosted-opencode.md` | asks 1–22 | inferred — justification: current planning artifact required by the selected plan workflow |
| `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md` | asks 15, 17–18 | inferred — justification: approved UI direction plus required design-delta/accessibility gate |
| `apps/web-platform/app/api/services/route.ts` | asks 2, 4–6, 8 | inferred — justification: server-side write boundary required before provider registration |
| `apps/web-platform/server/agent-runner-sandbox-config.ts` | asks 4–6, 8 | inferred — justification: CTO T1 dedicated legacy exclusion with independent deny census |
| `apps/web-platform/test/feature-flags-debug-mode.test.ts` | asks 2, 4–6, 8 | inferred — justification: server-side write boundary required before provider registration |
| `apps/web-platform/Dockerfile` | asks 1–2, 14 | inferred — justification: conditional binary/package pin surface required only if later approved |
| `apps/web-platform/server/opencode-model-config.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/server/opencode-sandbox.ts` | asks 4–6, 8 | inferred — justification: CTO T4/T6 sandbox and egress evidence boundary |
| `apps/web-platform/server/opencode-web-runtime.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/server/agent-engine-contract.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/server/agent-engine-data-egress-policy.ts` | asks 4–6, 8 | inferred — justification: CTO T4/T6 sandbox and egress evidence boundary |
| `apps/web-platform/components/settings/settings-content.tsx` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `apps/web-platform/app/(dashboard)/dashboard/settings/page.tsx` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `apps/web-platform/components/chat/chat-surface.tsx` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `apps/web-platform/components/chat/message-bubble.tsx` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `apps/web-platform/components/chat/status-indicator.tsx` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `apps/web-platform/lib/ws-zod-schemas.ts` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `apps/web-platform/lib/ws-client.ts` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `apps/web-platform/server/api-usage.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T3/T5 atomic per-request broker and reservation/settlement ruling |
| `apps/web-platform/infra/web-host-provisioner-parity.test.sh` | asks 6, 8, 11–12 | inferred — justification: COO/file-census running-web-2 delivery gap and existing IaC gate |
| `apps/web-platform/infra/suite-shard-legs.tsv` | asks 6, 8, 11–12 | inferred — justification: COO/file-census running-web-2 delivery gap and existing IaC gate |
| `apps/web-platform/infra/suite-durations.tsv` | asks 6, 8, 11–12 | inferred — justification: COO/file-census running-web-2 delivery gap and existing IaC gate |
| `scripts/lib/test-affected-paths.sh` | asks 6, 8, 11–12 | inferred — justification: COO/file-census running-web-2 delivery gap and existing IaC gate |
| `apps/web-platform/test/opencode-model-config.test.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/test/agent-engine-persistence.test.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/test/ws-usage-update.test.ts` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `apps/web-platform/test/ws-streaming-state.test.ts` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `knowledge-base/engineering/operations/runbooks/cron-egress-blocked.md` | asks 6, 8, 11–12 | inferred — justification: COO/file-census running-web-2 delivery gap and existing IaC gate |
| `apps/web-platform/server/opencode-inference-broker.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T3/T5 atomic per-request broker and reservation/settlement ruling |
| `apps/web-platform/server/opencode-cap-ledger.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T3/T5 atomic per-request broker and reservation/settlement ruling |
| `apps/web-platform/test/opencode-inference-broker.test.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T3/T5 atomic per-request broker and reservation/settlement ruling |
| `apps/web-platform/test/opencode-cap-ledger.test.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T3/T5 atomic per-request broker and reservation/settlement ruling |
| `apps/web-platform/test/opencode-ws-events.test.ts` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/byok-exception-charter.md` | asks 1–3, 11–14 | inferred — justification: operator-approved conditional exception charter required by scope review |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/gdpr-gate-2026-12-19.md` | asks 6–8, 10 | inferred — justification: mandatory regulated-data plan gate |
| `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-2026-12-18.pen` | asks 15, 17–18 | inferred — justification: approved UI direction plus required design-delta/accessibility gate |
| `apps/web-platform/supabase/migrations/208_opencode_request_cap_ledger.sql` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T3/T5 atomic per-request broker and reservation/settlement ruling |
| `apps/web-platform/supabase/migrations/208_opencode_request_cap_ledger.down.sql` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T3/T5 atomic per-request broker and reservation/settlement ruling |
| `apps/web-platform/supabase/verify/208_opencode_request_cap_ledger.sql` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T3/T5 atomic per-request broker and reservation/settlement ruling |
| `apps/web-platform/test/supabase-migrations/208-opencode-request-cap-ledger.test.ts` | asks 1–3, 6–8, 11–12 | inferred — justification: CTO T3/T5 atomic per-request broker and reservation/settlement ruling |
| `apps/web-platform/supabase/migrations/209_opencode_binding_provenance.sql` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/supabase/migrations/209_opencode_binding_provenance.down.sql` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/supabase/verify/209_opencode_binding_provenance.sql` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 explicit config writer and binding-provenance ruling |
| `apps/web-platform/test/supabase-migrations/209-opencode-binding-provenance.test.ts` | asks 1–2, 4–6, 8, 14 | inferred — justification: CTO T2 binding-provenance migration and regression coverage |
| `apps/web-platform/test/opencode-production-observability.test.ts` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `apps/web-platform/test/opencode-in-surface-telemetry.test.ts` | asks 4–8, 15 | inferred — justification: CTO T6 status/telemetry projection and approved UI flow requirements |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/shared-sandbox-equivalent.md` | asks 6–10 | inferred — justification: CTO/CLO qualification and post-deploy evidence gate; genuine evidence only |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/candidate-qualification.md` | asks 6–10 | inferred — justification: CTO/CLO qualification and post-deploy evidence gate; genuine evidence only |
| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/post-deploy-verification.md` | asks 6–10 | inferred — justification: CTO/CLO qualification and post-deploy evidence gate; genuine evidence only |
| `scripts/followthroughs/openrouter-dpa-transition-14416.sh` | asks 7, 10 | inferred — justification: CLO L3 transition re-review must be automated on dedicated tracker #14416, not operator memory |
| `scripts/followthroughs/openrouter-dpa-transition-14416.test.sh` | asks 7, 10 | inferred — justification: notify-only never-0/never-1 and bounded-transition mutations for #14416 |
| `scripts/followthroughs/openrouter-cwv-14417.sh` | asks 6, 8, 15 | inferred — justification: field-CWV positive-liveness probe required on dedicated tracker #14417 |
| `scripts/followthroughs/openrouter-cwv-14417.test.sh` | asks 6, 8, 15 | inferred — justification: deploy-window/scrub/liveness mutations for #14417 |

| `apps/web-platform/infra/soleur-host-bootstrap.sh` | asks 6, 8, 11–12 | inferred — justification: IaC T23 installed-versus-seed SHA/mode/ownership proof for immutable replacement |
| `apps/web-platform/infra/cron-egress-postapply-assert.sh` | asks 6, 8, 11–12 | inferred — justification: IaC T23 strict post-replacement positive/negative proof |
| `apps/web-platform/infra/cron-egress-enforce-probe.sh` | asks 6, 8, 11–12 | inferred — justification: IaC T23 enforced-drop versus inconclusive-network discrimination |
| `apps/web-platform/infra/cron-egress-enforce-probe.test.sh` | asks 6, 8, 11–12 | inferred — justification: IaC T23 probe-pair lockstep and anti-vacuity mutations |
| `apps/web-platform/infra/web-host-provisioner-parity-mutation.test.sh` | asks 6, 8, 11–12 | inferred — justification: IaC T23 non-vacuous birth-coverage mutation proof |
| `apps/web-platform/infra/fresh-boot-parity.test.sh` | asks 6, 8, 11–12 | inferred — justification: IaC T23 coherent-image bootstrap assertion coverage |

| `apps/web-platform/test/sentry-client-webvitals.test.ts` | asks 6, 8, 15 | inferred — justification: browser changes require field-CWV sampler/scrub verification and follow-through |

| `scripts/encryption-posture-ledger.json` | asks 6–8, 11–12 | inferred — justification: mandatory encryption-posture ledger resolution for the new broker connection and cap/provenance processing evidence |

| `.github/workflows/apply-web-platform-infra.yml` | asks 6, 8, 11–12 | inferred — justification: CTO T23 strict post-apply replacement identity/readiness proof loop; current best-effort trail is insufficient |
| `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh` | asks 6, 8, 11–12 | inferred — justification: CTO T23 strict host name/id/anchor verdicts; skipped web reads cannot prove readiness |
| `apps/web-platform/infra/fresh-host-boot-trail.test.sh` | asks 6, 8, 11–12 | inferred — justification: CTO T23 strict-mode and skipped-read mutation coverage |
| `apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh` | asks 6, 8, 11–12 | inferred — justification: CTO T23 strict caller wiring and boot-proof coverage |

| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/tasks.md` | asks 1–22 | inferred — justification: post-review task breakdown required by the plan workflow; generated only after review decisions are applied |

| `knowledge-base/project/specs/feat-openrouter-hosted-opencode/wbs-estimate.md` | asks 1–3, 11–12 | inferred — justification: CTO T25 requires owner-per-work-package bottom-up estimation with shared suites counted once and separate review/compliance/waiting buckets |

### Split Assessment

- Subsystems touched: 6 — apps/web-platform, .github/workflows, scripts, docs, knowledge-base, plugins/soleur
- Planned paths: 174 unique implementation paths, plus Phase 0-only documents (184 unique file-list paths total); changed-line and engineering-day estimates require bottom-up estimation after CTO T1–T8/T25, the file census, and IaC T23/T24. CTO T25 withdrew the earlier ~3,500-line/10–18-day figures and every component range
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR B synthetic increment, PR C shared production enablement, PR D OpenRouter production delta, PR E separately estimated Model 1. Current PR #14403 remains planning artifacts only.

## Acceptance Criteria

### Functional Requirements

- [ ] Fixed model and binary compatibility are recorded through the explicit versioned config writer and route/model/config/evidence/binary/package binding provenance; CLO L1 evidence is complete or the candidate is rejected and explicitly re-approved by the operator.
- [ ] One server-gated `/api/services` provider write path is tested against direct forged writes; `/api/keys` is unchanged and CTO T1’s legacy exclusion preserves an independent explicit deny census.
- [ ] Synthetic prototype evidence is committed without real keys or customer data, and default-deny posture is unchanged.
- [ ] Binding-provenance migration 209 and existing-run mismatch/refusal tests pass while authorized cancellation/erasure remains available.
- [ ] Production broker and cap-ledger migration 208 prove default-zero explicit tenant budgets, atomic cross-instance per-model-request reservation, idempotent settlement/reconciliation, in-flight exposure, and `unknown` cost blocking paid requests.
- [ ] The second-order sandbox boundary passes CTO T4’s complete measured matrix or full #9773; stale or failed evidence disables the route.
- [ ] Reviewed live conversation/routine lifecycle channels and mandatory Better Stack WARN/ERROR + Sentry telemetry are proven, including pseudonymization, in-surface discrimination, `ops@jikigai.com` known-bad acknowledgement, and sink-failure stop-new-request behavior.
- [ ] OpenCode WS mapper and client/status projections preserve reported/estimated/unavailable usage, cost, retries, and in-flight state; unavailable values never become zero.
- [ ] Shared web-2 evidence uses coherent image bake plus gated replacement, a strict post-apply proof loop, replacement-bound host identity/readiness, installed-file SHA/mode/owner proof, `fresh_boot_ready`, strict firewall probes, and Actions/Sentry reads; best-effort trails and skipped exit 0 are rejected, hot-delivery files are not extended, and the Phase 2 host count remains 123.
- [ ] CLO L1–L3 authorization precedes any real or test credential; provider broker real-sandbox, exact-host, model-basket, and customer-data evidence then passes, with only measured 123+N hosts added in Phase 3.
- [ ] BYOK exception charter and disclosure requirements are approved; cap wording is “stop new requests,” with atomic reservation, in-flight exposure, late usage, and customer-paid overage behavior disclosed.
- [ ] Phase 4 has a separately estimated Connect/control-plane architecture, proven one-time-key recovery, purpose-separated encrypted management/inference custody, no keys in Terraform state, and all Model 1 legal gates resolved before managed processing.
- [x] Original 11-frame `.pen` baseline and screenshots are committed and preserved.
- [ ] Required revised delta `.pen`, screenshots, six refusal variants, accessibility review, and flow review are committed.
- [ ] ADR, C4, NFR, legal, finance, and pricing artifacts are updated in lockstep and C4 syntax/render/count-parity checks are green.
- [ ] Every accepted residual has an owner and closure evidence: lifecycle cancellation/erasure, explicit data class, tenant-root erase authorization, production ForTest wiring, root-config census envelope, symmetric routine evidence, and frozen verdict route.
- [ ] The final unique WBS and owner-per-work-package bottom-up engineering estimate are committed; CTO T25’s withdrawn envelope and every component range remain UNESTIMATED until that work exists.

### Non-Functional Requirements

- [ ] Performance: CTO T8’s representative synthetic basket records quality, TTFT, p50/p75/p95 latency, streaming stalls/throughput, retries/`attempts>1`, and cost per successful approved outcome before a versioned regression budget is approved.
- [ ] Capacity: measure actual peak concurrent reservations, database WAL, and disk I/O before enablement; the illustrative 40,000 writes/day example is not treated as observed traffic.
- [ ] Security: prove two-tenant isolation, exact-host egress, fail-closed behavior on missing/stale evidence, and absence of credentials from Bash/tools, `/proc`, tenant files, argv, logs, transcripts, session DB, and crash artifacts.
- [ ] Accessibility: changed UI meets WCAG 2.2 AA for labels, keyboard operation, visible focus, confirmation dialogs, errors, and reduced motion; all six refusal variants preserve a usable exit.
- [ ] Resilience: replacement/rollback evidence states actual downtime and blast radius, preserves required volumes, reconciles load-balancer origin/host key, leaves a failed replacement drained, and includes a scratch-worktree revert rehearsal with required pin/parity/boot gates; no unexecuted rollback recipe is claimed as proven.
- [ ] NFR register assessment is completed for every affected container/link and every evidence gap has an owner and verification task.

### Quality Gates

- [ ] Affected suites selected from the diff pass using the verified package runner (`cd apps/web-platform && npm run test:ci -- <affected-paths>`), typecheck passes with `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit`, and CI’s required `test` check passes on the pushed head. Any concurrent-suite avoidance is an execution choice, not an acceptance condition.
- [ ] Documentation links, prescribed paths, and every CLI invocation are verified against local help, source, or official references before user-facing publication.
- [ ] Required CPO, CTO production-envelope, CLO, CFO, and review-time `soleur:engineering:review:user-impact-reviewer` evaluations are complete; operator conditional terms alone do not clear them.
- [ ] Rollback, known-good canary, known-bad alert injection, and post-deploy field Core Web Vitals evidence are proven before enablement expands.
- [ ] Dedicated DPA-transition and CWV follow-through trackers, scripts named for their actual tracker numbers, directives, and dry-run sweeper evidence are enrolled; legal closure remains a human judgement.
- [ ] Actual effort is measured against the unique WBS and all corrected figures are swept through plan, spec, tasks, session state, issue, and PR text.

## Domain Review

**Domains relevant:** Engineering, Legal, Operations, Finance, Support, Product/UX

### Engineering

**Status:** reviewed
**Assessment:** CTO T1–T8 are binding design rulings, not production approval. Hosted-OpenCode-only credential use, explicit config/provenance, production broker and per-request ledger, measured sandbox evidence, mandatory telemetry, conditional Connect architecture, and measured task-basket approval are required. Terraform architect T23/T24 additionally requires immutable web-2 replacement and one-time-key recovery proof. Production flags and credential paths remain off.

### Legal

**Status:** reviewed
**Assessment:** CLO L1–L4 are BLOCKED. Hosted BYOK involves Jikigai processing despite customer-direct billing. Candidate license/ZDR/commercial terms, exact role/lifecycle permission, customer authorization, current account-specific DPA/EU/transfer instruments, and Model 1 reseller permission are unresolved. The advisory GDPR pass found Important lawful-basis, retention, erasure, Chapter V, API, lifecycle, and notice gaps and no Critical Art. 9 column-name match. This is not legal approval.

### Operations

**Status:** reviewed
**Assessment:** COO and IaC review require fresh-boot/probe/parity hardening, coherent image release, gated web-2 replacement, post-apply Actions/Sentry evidence, and no manual SSH or dashboard provisioning. Initial Connect management-key automation is missing and remains a Phase 4 recovery-gated design task. Existing web-2 automated SSH is not treated as immutable delivery.

### Finance

**Status:** reviewed
**Assessment:** CFO found stale estimates and unestimated review/requalification work. CTO T25 withdrew the 10–18-day envelope and every component range; all phases are UNESTIMATED and the final path count is being revalidated before bottom-up estimation. Operator approved customer-direct payment of all usage including in-flight/late overage and US$0 external-counsel spending for now; CFO review is required before customer financial publication. Ledger peak concurrency/WAL/disk I/O and Sentry/log quota headroom must be measured.

### Support

**Status:** reviewed
**Assessment:** Operator approved existing Segment B support/incident channels with no new SLA and a five-business-day offboarding target. Support owner, response target, and customer communication template still require CPO approval. Local deletion, provider revocation, issued leases, in-flight work, and propagation up to 300 seconds must be distinguished in support copy.

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed (partial)
**Agents invoked:** `soleur:product:spec-flow-analyzer`, `soleur:product:cpo`, `soleur:product:design:ux-design-lead`
**Skipped specialists:** none — delta production is in recovery, not skipped
**Pencil available:** hard-blocked at present (Node spawn `ENOENT`; automated `pencil-setup --auto` recovery was started and its final verdict is pending)

#### Findings

CPO gives conditional GO only for flag-off synthetic work after plan gates; shared enablement is HOLD and customer BYOK/Model 1 are not approved. Operator chose value-focused UI with required factual notices, not invisible-everywhere or silent dynamic routing. The original 11-frame baseline is preserved. Revised frames 02–11, six refusal variants, CLO hosted-custody wording, broker/cap/in-flight states, accessibility/keyboard/focus/error review, and complete entry/exit/refusal flows remain mandatory before implementation. No delta `.pen` is claimed until a confirmed save, frame count, SHA, and screenshots exist.

## Observability

The discoverability command below was run successfully on 2026-12-19 and returned `307` with exit `0`. It proves only unauthenticated route liveness and `/login` redirect behavior; it does not prove OpenRouter eligibility, inference, cap enforcement, or telemetry. Those properties require the affected behavioral suites and production evidence below.

```yaml
liveness_signal: "Unauthenticated HEAD https://app.soleur.ai/api/dashboard/settings/agent-engine returns 307 /login; authenticated synthetic eligibility heartbeats and mandatory OpenCode lifecycle events are evaluated every 5 minutes in the existing Better Stack/Sentry alert surfaces, with ops@jikigai.com as human recipient."
error_reporting: "Destination: existing Sentry through pino error/reportSilentFallback and mandatory production sink; fail_loud: sink failure stops new requests, emits an independent WARN/ERROR event, and pages ops@jikigai.com. Exceptions are not swallowed."
failure_modes:
  - mode: "Server write-gate bypass, forged provider write, or cross-tenant key-row selection"
    detection: "Layer 2 pino → Sentry breadcrumb mirror with op=services-write-deny plus layer 6 synchronous webhook response carrying actor/tenant/provider/reason; synthetic direct-forged-route probe must discriminate 401/403/409 from success."
    alert_route: "Layer 2 pino/Sentry and ops@jikigai.com; known-bad write attempt is required before enablement."
  - mode: "Model/config/binding mismatch, existing-run stickiness failure, response-model mismatch, or attempts>1"
    detection: "Layer 2 pino/Sentry route event with routeId/model/configDigest/evidenceVersion/binarySha/attempts and layer 6 structured refusal; OpenCode in-surface adapter event discriminates config, response, endpoint, and retry hypotheses."
    alert_route: "Layer 2 pino/Sentry and layer 3 vector WARN/ERROR marker to Better Stack; mismatch stops new requests."
  - mode: "Cap reservation conflict, unavailable price/cost, late usage, or in-flight exposure"
    detection: "Layer 2 pino/Sentry broker event with reservationId/tenant Pseudonym/estimateProvenance/inFlightCount/settlementState; layer 6 broker response distinguishes budget 403, provider 402, rate-limit 429, and unknown-cost denial."
    alert_route: "Layer 2 pino/Sentry and ops@jikigai.com; unavailable cost blocks paid requests and never settles as zero."
  - mode: "Credential exposure or second-order sandbox boundary failure"
    detection: "In-surface OpenCode process/tool probe emitted from the hosted sandbox with parent/child/tool PID, credentialActuals, file/argv/proc/log/sessionDB census, and tenant pair; shipped through layer 3 vector and layer 2 pino/Sentry, not host-only telemetry."
    alert_route: "Layer 3 vector/Better Stack plus layer 2 Sentry and ops@jikigai.com; any positive credential/cross-tenant control stops rollout."
  - mode: "Unapproved egress, DNS/redirect/parser disagreement, upstream endpoint substitution, or egress without generation record"
    detection: "Layer 2 pino/Sentry egress event with exact host/IP/SNI/cert/result plus in-surface OpenCode x-opencode-log-id and OpenRouter generation/trace IDs; layer 6 denial response distinguishes DNS, refusal, timeout/drop, redirect, and HTTP status."
    alert_route: "Layer 3 vector/Better Stack and layer 2 Sentry; inconclusive network results fail closed and never count as enforcement proof."
  - mode: "Missing production caller, lifecycle refusal, route ALLOW misreported as success, or mandatory sink failure"
    detection: "Layer 2 pino/Sentry dispatch/process-exit/reconcile events with binding version and outcome; in-surface launcher/adapter marker distinguishes pre-spawn allow, spawn failure, mid-stream error, exit, and reconciliation. Sink failure emits an independent layer 3 vector WARN/ERROR marker."
    alert_route: "Layer 2 pino/Sentry, layer 3 vector/Better Stack, and ops@jikigai.com; sink failure stops new requests."
  - mode: "Usage/cost dropped, duplicated, late, or projected as free in WS/client status"
    detection: "Layer 2 pino/Sentry settlement event keyed by request/generation/reservation ID with reported/estimated/unavailable provenance; layer 6 WS/schema contract probe compares emitter, mapper, zod schema, reducer, and rendered status."
    alert_route: "Layer 2 pino/Sentry and ops@jikigai.com; idempotency or provenance mismatch blocks settlement and enablement."
  - mode: "Misleading connected/cap/status UI, accessibility refusal dead end, or field Core Web Vitals regression"
    detection: "Layer 5 Sentry release context web-platform@version+sha with browser pageload measurements and scrubbed transaction/span/breadcrumb payloads; layer 6 browser flow probe covers keyboard/focus/errors and all six refusal variants."
    alert_route: "Layer 5 Sentry release/Web Vitals aggregate p75 review, not a single-session page; CWV follow-through reads Sentry API without dashboard eyeballing."
  - mode: "Static allowlist or probe differs between seed, installed host, web-1, and web-2, or replacement boots unhealthy"
    detection: "Layer 6 workflow run log and synchronous bootstrap/postapply response with seedSHA/installedSHA/mode/owner plus strict hostName/hostId/anchor verdict=ready|not_ready|skipped and probeResult; skipped web reads and best-effort output are rejected, and layer 5 Sentry release context ties evidence to the coherent image."
    alert_route: "Layer 6 workflow run log plus layer 5 Sentry and ops@jikigai.com; green apply without fresh_boot_ready is insufficient and a red replacement remains drained."
logs: "Existing Better Stack Logs through a dedicated WARN/ERROR marker that survives infra/vector.toml app_container_warn_filter, plus Sentry errors with release context. Retention follows the existing telemetry register and CLO-approved schedule; raw credentials, prompt/content, and raw tenant/workspace/conversation/routine/run identifiers are prohibited."
discoverability_test:
  command: "curl --max-time 10 -sS -I -o /dev/null -w '%{http_code}' https://app.soleur.ai/api/dashboard/settings/agent-engine"
  expected_output: "307"
field_rum: "Existing apps/web-platform/sentry.client.config.ts browserTracingIntegration supplies pageload LCP/CLS/INP/FCP/TTFB; tracesSampler returns 1.0 for sessionStorage soleur.perf-probe=1 and 0.1 otherwise, with beforeSendTransaction/beforeSendSpan/beforeBreadcrumb scrub chains. Measure route-specific quota headroom before enablement. The dedicated tracker-assigned CWV probe named in Follow-Through Enrollment must read vital-bearing pageload transactions through Sentry API with SENTRY_ACTIONS_RO_TOKEN, prove the new release emitted them, and avoid dashboard-only verification."
```

## Encryption Posture

No plaintext-storage or certificate-verification exception is requested. Any later exception requires justification, tracking issue, reevaluation trigger, and expiry before implementation.

```yaml
at_rest:
  - store: "Existing api_keys BYOK ciphertext and Phase 4 management/inference key custody"
    mechanism: "Per-user HKDF-SHA256 domain separation and AES-256-GCM with random 12-byte IV and 128-bit tag in apps/web-platform/server/byok.ts; Supabase storage volumes/backups use provider-managed AES-256 evidence re-verified 2026-12-12 in ADR-345 §Decision 4."
    evidence: "byok encrypt/decrypt/zeroize tests, versioned-envelope/AAD tests, RLS tenant-row tests, and Supabase security attestation cited by ADR-345."
    defends_against: "Casual database/backup disclosure and cross-tenant key substitution when tenant binding and RLS remain intact."
    does_not_defend: "Decrypted runtime memory, V8 string internment, authorized-but-malicious tenant tools, service-role compromise, logs/argv, or excessive retention."
    disclosed_as: "docs/legal/privacy-policy.md:User API keys are encrypted using AES-256-GCM before storage (existing encryption claim only); hosted validation/lease/delivery details are not-publicly-claimed until CLO approves canonical and mirror anchors."
    live_verification: "Decoy-key census across tools/proc/files/argv/logs/sessionDB/crash artifacts, wrong-tenant negatives, rotation/deletion failure tests, and measured V8 residual record."
  - store: "New Phase 2 cap/reservation/settlement ledger and binding-provenance rows"
    mechanism: "Supabase PostgreSQL provider-managed AES-256 storage/backups per ADR-345 §Decision 4, deny-all RLS with narrowly scoped security-definer RPCs pinning SET search_path = public, pg_temp and public.-qualified relations; only non-secret key references and pseudonymous identifiers."
    evidence: "Migration 208/209 up/down/verify tests, RLS/ACL negative matrix, RPC search-path inspection, lawful-basis/retention annotations, and Supabase attestation."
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
  - connection: "OpenCode ↔ production broker/proxy"
    tls: "Prefer in-process capability or loopback-only Unix socket with peer credential; any network proxy hop requires mTLS with cert_verification=on and exact peer identity. No plaintext remote hop is approved."
    cert_verification: "on for every network hop; loopback Unix socket uses peer-credential verification instead"
    does_not_defend: "Compromised local process, tenant tool access to the socket, or a broker that fails to verify lease/cap/endpoint evidence."
    disclosed_as: "not-publicly-claimed"
```

Before production, every `not-publicly-claimed` row must gain a resolving `docs/legal/<file>:<anchor>` citation in both the canonical file and its `plugins/soleur/docs/pages/legal/` mirror. Phase 2 updates `scripts/encryption-posture-ledger.json` for the broker connection and cap/provenance processing evidence within the existing `supabase.prd` store; Phase 3 adds the exact provider connection/host and approved anchors. The local `opencode.json` contains no credentials or personal data, so it is not a separate ledger store.

## Infrastructure (IaC)

### Terraform changes

- **Phases 1–3:** no new Terraform resource, provider, root, or backend is required. `apps/web-platform/infra/main.tf` already provides the existing R2 backend. Phase 1 is application/synthetic configuration only.
- **Phase 2 shared delivery hardening:** edit `soleur-host-bootstrap.sh`, `cron-egress-postapply-assert.sh`, `cron-egress-enforce-probe.sh` and its test, `cron-egress-firewall.test.sh`, `web-host-provisioner-parity.test.sh`, `web-host-provisioner-parity-mutation.test.sh`, `fresh-boot-parity.test.sh`, `scripts/fresh-host-boot-trail.sh`, `fresh-host-boot-trail.test.sh`, `soleur-host-bootstrap-observability.test.sh`, `.github/workflows/apply-web-platform-infra.yml`, `scripts/lib/test-affected-paths.sh`, suite metadata only after measurement, and `cron-egress-blocked.md`. Do not edit `server.tf` delivery resources, `apply-deploy-pipeline-fix.yml` hot triggers, or `ship-deploy-pipeline-fix-gate.test.ts` expected hot sets for the static allowlist.
- **Phase 3 provider delta:** change only `cron-egress-allowlist.txt` content/evidence comments and provider probe expectations. Existing `file()`/`filesha256()` and `local.host_scripts_content_hash` re-derive the coherent image automatically. No HCL resource is manufactured for a hostname.
- **Providers/version pins:** no new provider or version pin in Phases 1–3. Existing workflows pin Terraform 1.10.5; do not upgrade solely to pursue direct initial-key API handling because one-time response recovery remains disqualifying.
- **Sensitive variables:** no new `TF_VAR_*` secret is introduced in Phases 1–3. Phase 4’s parent Connect key is read at runtime only inside the protected provisioning control plane, not from ordinary Terraform variables/state/plans/outputs/cloud-init/user_data/argv/logs. Customer management/inference keys use existing encrypted custody with purpose/version separation; no operator-mint default or new ordinary state variable is allowed.
- **Phase 4 conditional control plane:** Terraform/CI submits non-secret provisioning intent and receives non-secret org/status IDs only. Direct Terraform HTTPS initial-key handling is rejected on pinned 1.10.5 and one-time response risk; `sensitive=true` is not custody. Provider-native Connect resources must be re-probed at the exact pinned version before any alternative is considered.

### Apply path

- **Selected Phase 2/3 path:** publish a coherent image, use the existing web-1 firewall apply, and use the reviewer-gated `web_host_replace` job in `.github/workflows/apply-web-platform-infra.yml` for web-2. The plan does not dispatch or authorize an apply. Exact dispatch inputs are read from the workflow at implementation rather than invented here.
- **Readiness hold:** the current job deliberately has no post-apply proof loop and labels its boot trail best-effort; web callers do not enable `BOOT_TRAIL_STRICT`, skipped web reads exit 0, and bootstrap checks only file existence. Apply remains held until strict replacement identity, host name/id/anchor readiness, installed-file SHA/mode/owner, and discriminating probe checks are wired in the workflow, `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh`, and `soleur-host-bootstrap.sh`, with mutation evidence in `fresh-host-boot-trail.test.sh` and `soleur-host-bootstrap-observability.test.sh`.
- **Required preconditions/proof:** digest pin, image/bootstrap coherence, escrow preflight, exact-plan gate, target-type stock, connector guard, volume preservation, green apply, new-instance `fresh_boot_ready`, installed-versus-seed SHA-256/mode `0644`/`root:root`, firewall structure, positive/negative in-container probes, and Actions/Sentry evidence. Green Terraform apply alone is insufficient.
- **Downtime/blast radius:** do not claim zero downtime. Replacement can abort live agent sessions and uncommitted worktrees, leave origin routing stale briefly, and add kernel-settle time before `cloud_init_complete`. Read actual elapsed time and live load-balancer weight; weight 0 may avoid user-plane downtime but not connector, capacity, management-plane, or failed-create risk.
- **Rollback:** revert the commit, publish/select a known-good coherent image, pass stock/escrow/connector gates again, and perform another reviewed replacement. There is no automatic restoration of the destroyed host; a red replacement remains drained. Reconcile load-balancer origin and re-capture the web-2 host key before any later hot-delivery workflow. **This recipe is unexecuted:** before any production replacement, rehearse the revert in a scratch detached worktree, run the required pin/parity/boot gates, and record the exact recipe and evidence. No rollback success is claimed in this plan.
- **Phase 4:** no apply until Connect entitlement, CLO L4, commercial approval, and one-time-key replay/recovery with timeout/409/429/500/response-loss/database-commit failure injection all pass.

### Host fan-out

- **web-1:** existing `terraform_data.cron_egress_firewall` delivery and apply remain unchanged; the static file is already included.
- **web-2:** `replace-delivered` through coherent image plus gated replacement. Any historical `birth-covered` label applies only to content already present at that birth and cannot cover Phase 3’s new hosts. Do not add a hot twin.
- **Fresh hosts:** existing `local.host_script_files`, Dockerfile host-script `COPY`, `cloud-init.yml`, and `soleur-host-bootstrap.sh` already bake/install the static file; strengthened assertions prove the installed copy matches the seed.
- **Other fleet siblings:** re-read `var.web_hosts` at implementation and classify every sibling as existing hot twin, role-only with a reason, or replace-delivered. No unclassified host is allowed. `plan-host-fanout.md`’s hot-twin guidance conflicts with the immutable-host rule and newer web-2 precedent; T23 records that drift and requires a separate CTO reconciliation before any hot-delivery exception.

### Distinctness / drift safeguards

- Preserve the existing dev/prd distinct-Supabase-project preflight and do not introduce shared state or credentials between environments.
- `hcloud_server.web` ignores `user_data` changes; running-host configuration therefore requires immutable replacement, not in-place SSH edits. Image digest, bootstrap hash, installed-file hash, and release context must agree.
- Existing R2 state remains encrypted backend storage. Phase 4 state may contain only non-secret tenant/provisioning/org/grant IDs, key versions, and status—never parent/management/inference keys, response bodies, or Authorization headers.
- Purpose-separated management/inference metadata prevents the current `user_id,provider` upsert from overwriting or leasing one key type as the other. Rotation creates/validates a new version before atomic promotion and revokes the old version only after observed propagation.
- Suite shard legs, durations, parity floors, and host counts change only from measured runs and independently derived sets, never blind increments.

### Vendor-tier reality check

- Connect is Beta and manually entitlement-gated per parent organization; only new customer organizations are supported, with no import/nesting, parent-accrued usage, non-transferable credits, broad customer management keys, and permanent HIPAA unavailability including after leaving Connect.
- Initial customer management keys are returned only once and duplicate creation can return 409. Missing replay/recovery after timeout, response loss, or database-commit failure strands the organization and blocks Phase 4; dashboard provisioning is not a fallback.
- CLO L4 independently requires written OpenRouter and Mistral commercial permission and executed architecture-specific terms. Operator’s US$0-for-now counsel budget may leave custom terms blocked.
- No new Better Stack/Sentry resource is assumed. Measure log cardinality/retention and Sentry transaction/Web Vitals quota headroom before enablement; aggregate p75 CWV review does not justify a single-session page.

## Architecture Decision (ADR/C4)

### ADR

- **ADR-349:** amend the target architecture with CTO T2/T3/T4’s explicit versioned config writer, production broker/proxy, env-shape synthetic-only boundary, binding provenance, and measured-equivalent evidence/expiry/rollback record. Keep status `adopting` until genuine deployed evidence exists; the existing target is not implementation proof.
- **ADR-030:** add the per-tenant production broker, atomic reservation/settlement ledger, authoritative residency source, reviewed lifecycle channels, and conditional Connect control-plane/inference-broker addendum. Distinguish BYOK from Model 1 without weakening either cap boundary.
- **ADR-041:** record that its solo-founder rolling-one-hour mechanism is not the multi-tenant monthly ledger; cross-reference ADR-030’s new tenant reservation/settlement design rather than silently widening the old RPC.
- **ADR-029:** extend the identifier boundary to tenant/workspace/conversation/routine/run identifiers using reviewed domain-separated HMAC pseudonymization before any emission; CLO accepts retention/privacy handling separately.
- **ADR-272:** record CTO T1’s dedicated legacy-consumer exclusion and the split between legacy injection allowlist and explicit tool deny census.
- **ADR-278:** evaluate only if the selected production broker uses a dedicated Connect gateway; record the decision in `model1-architecture.md` rather than assuming a gateway exists.
- **Ordinal control:** these are amendments to existing ADRs, so no new ordinal is assigned here. If review determines a new ADR is required, allocate the next-free ordinal across all pushed refs at implementation and sweep every old ordinal through plan/spec/tasks/decision artifacts in the same edit.

### C4 views

All three C4 sources were read during research. `spec.c4` already has the required `system` and `#external` kinds and needs no new kind. Update `model.c4`, `views.c4`, and narrative `c4-model.md` as follows:

- **Context:** add external OpenRouter and approved upstream model-provider systems, the customer/OpenRouter billing relationship, and Jikigai’s distinct hosted processing/custody relationship. Do not describe customer-direct billing as no Jikigai processing.
- **Container:** add the production inference broker and explicit model-config/provenance boundary between hosted OpenCode and OpenRouter; show exact HTTPS inference and telemetry/egress relationships. Mark them `design-target-flag-off`, not LIVE.
- **Component:** extend `opencodeEngineComponents` with config writer, binding provenance, broker/cap ledger, mandatory observability, and in-surface probe relationships so every new edge renders in context, container, and component views.
- **Phase 4:** model Connect parent/customer organizations and the protected provisioning control plane only as a conditional `adopting` view after T24 recovery design; never show management keys in Terraform state or tenant runtimes.
- Regenerate `model.likec4.json` rather than hand-editing it. Run `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh`; the pre-edit parity baseline was 13/13. Re-read all external actors/systems/relationships after editing, not only the OpenRouter noun.

### Sequencing

ADR/C4 source edits land with the corresponding synthetic/shared work packages, while external edges remain design-target/flag-off until independent production gates pass. Any later `adopting → accepted` or TARGET→LIVE flip triggers a `knowledge-base/legal/` sweep for future-tense mechanism claims and CLO append-only wording. No status flip or soak closure is automatic; any later time-gated soak requires its own enrolled follow-through probe.

## NFR Assessment

| NFR | Impact and required verification | Owner / phase |
|---|---|---|
| NFR-001/002/003/004/006 | Mandatory route/lifecycle/in-surface telemetry, release correlation, Better Stack admission, Sentry mirroring, alert recipient, and field CWV | CTO + COO / Phase 2–3 |
| NFR-007 | No automatic failover or silent model/provider substitution; unavailable model/endpoint fails closed | CTO / Phase 1–3 |
| NFR-008 | CTO T8 task basket, TTFT, p50/p75/p95, streaming/retry/quality/cost baseline and versioned regression budget | CTO / Phase 3 |
| NFR-011/013 | Provider qualification and exact-image second-order sandbox/two-tenant negative matrix | CTO / Phase 2–3 |
| NFR-014/016/034/036 | Explicit config writer, binding provenance, pinned binary, gated image/replacement delivery | CTO + COO / Phase 1–3 |
| NFR-017 | Atomic per-request cap, in-flight completion, late settlement, cancellation/logout/shutdown semantics | CTO / Phase 2–3 |
| NFR-026 | Measure deployed TLS version/KEX/certificate verification and retain reviewed classical fallback only if explicitly approved | CTO + security / Phase 3 |
| NFR-027 | Reuse HKDF-SHA256/AES-256-GCM custody; measure V8/transient residuals rather than claiming zeroization solves them | CTO + CLO / Phase 2–4 |
| NFR-029/030 | Preserve reported/estimated/unavailable usage and cost through adapter, ledger, WS schema, reducer, and UI | CTO / Phase 2–3 |
| NFR-040 | OpenRouter/OpenCode/broker/telemetry retention, deletion, backups, offboarding, and DPA transition reviews | CLO / Phase 3–4 |
| NFR-041 | Exact-host egress, tenant authorization, server write gate, and independent legacy deny census | CTO / Phase 1–3 |
| Capacity / cost ledger | Measure actual peak concurrent reservations, WAL, disk I/O, retry amplification, and reconciliation lag before enablement | CTO + CFO / Phase 2–3 |
| Browser accessibility/CWV | WCAG 2.2 AA flow/refusal review plus field LCP/CLS/INP/FCP/TTFB with scrubbed payloads and quota headroom | CPO + COO / Phase 3 |

Every affected container/link receives an NFR-register row with evidence link, owner, verification command, and residual/expiry. Missing evidence remains UNVERIFIED and blocks the associated enablement rather than being marked compliant by prose.

## Guard Contract

### Guard 1 — Provider write and legacy credential boundary

**Property.** OpenRouter credentials can be written only through the authorized server-side services path and are never injected into legacy sessions, while legacy tools retain an explicit independent deny census entry.

**Assembly.** `/api/services` POST/DELETE is the write chokepoint; `PROVIDER_CONFIG` consumers in `agent-runner.ts`, `agent-env.ts`, and `agent-runner-sandbox-config.ts` are the legacy injection/census assembly; the OpenCode lease is a separate authorized consumer. Discovery is structural over every injection site and tool consumer with a red unclassified bucket, not a snapshot of current provider names. Reverse census: legacy runners, provider validation, synthetic fixtures, and cancellation/erasure are classified as narrow denial or safe-lifecycle exceptions; no caller receives widened credentials to satisfy the gate.

**Mutation matrix.**

| Mutation | Expected result |
|---|---|
| Direct forged POST with valid provider shape but no actor/tenant/rollout eligibility | RED — server gate denies before validation/encryption/upsert |
| Malformed actor/tenant/provider input or unparseable eligibility response | RED — unknown input fails closed rather than defaulting to allow |
| Add a second legacy injection site after a compliant first site | RED — structural census marks the new site unclassified |
| Exclude legacy injection but also remove `OPENROUTER_API_KEY` from the tool deny census | RED — independent denial property fails |
| Guard dispatcher inspects zero write sites and exits 0 | RED — anti-vacuity floor fails |
| Harness `mutate()` becomes a no-op or runs in a subshell that cannot report failure | RED — suite/harness self-check fails, not a false green |

**Harness rows.** A no-op mutation applier and a guard that always denies must both drive the suite RED. **Must-PASS:** a different synthesized tenant with valid eligibility can connect through `/api/services` and lease through OpenCode while every legacy injection/denial expectation remains intact; this noncanonical tenant/order is explicitly allowed. Authorized cancellation/erasure also remains available without an inference grant, proving the reverse census does not block safe lifecycle operations.

**Anchor.** Independently reviewed provider registry and rollout policy plus merge-base diff and exact set identity, not only counts. Production evidence also requires the signed route/eligibility bundle; one commit cannot weaken both the guard and its anchor unnoticed.

### Guard 2 — Versioned config and binding provenance

**Property.** Every new or continued inference uses only the exact approved model/config/evidence/binary/package bundle, with no tenant config path, default-model fallback, or unreviewed retry/substitution.

**Assembly.** The server-owned writer’s required `writeOpencodeModelConfig` export is the only config write chokepoint; `readOpencodeEffectiveConfig` in the launcher, persisted binding, registry resolution, conversation/routine continuation, and frozen route verdict are the consumer assembly. Census covers project/user/system config, environment, saved accounts, plugins, discovery, CLI `--model`, agents, and commands with a red unclassified bucket.

**Mutation matrix.**

| Mutation | Expected result |
|---|---|
| Tenant-writable config changes model or `allow_fallbacks` after approval | RED — schema/digest rejects before launch |
| Persisted binding uses the old shape with no route/model/config/evidence fields or contains malformed provenance | RED — old/unknown shape refuses inference while authorized cancellation/erasure remains available |
| Continue a run whose persisted config/evidence/binary digest differs from current approval | RED — binding mismatch refuses inference while cancellation/erasure remains available |
| Add a second config writer after the compliant server-owned writer | RED — write-site census marks it unclassified |
| Route ALLOW holds but actual response model/endpoint differs or `attempts>1` | RED — precondition holds while the inference property fails |
| Provenance dispatcher checks zero bindings and exits 0 | RED — anti-vacuity floor fails |
| Harness mutation helper cannot apply/report its edit | RED — harness self-check fails |

**Harness rows.** Delete the digest comparison in the suite itself and require RED; also require a guard-that-rejects-everything control to fail. **Must-PASS:** a different synthetic run/tenant using the identical approved bundle and a permitted noncanonical config key order succeeds with the same digest.

**Anchor.** Signed versioned eligibility bundle, independently reviewed route register, binary SHA-256, and provider-package lock digest outside the writer’s own commit. Set identity and versions are compared, not merely a count or self-computed hash.

### Guard 3 — Atomic per-request cap and settlement

**Property.** Every new model request atomically reserves conservative estimated cost before credential release and settles idempotently, while unavailable price/token/cost remains `unknown` and never becomes zero.

**Assembly.** The production broker’s required `reserveOpencodeRequest` export is the single pre-decryption/pre-request chokepoint and `settleOpencodeRequest` is the settlement export; cap-ledger RPCs provide cross-instance row locking; adapter request/retry/stream-end/error/cancel/logout paths are the settlement assembly. Every request type and completion path is census-covered with a red unclassified bucket.

**Mutation matrix.**

| Mutation | Expected result |
|---|---|
| Two concurrent requests for one tenant exceed budget when the second arrives | RED — exactly one new request is denied atomically across instances |
| Missing price, tokens, or final cost is clamped to zero | RED — paid request denies and alerts as `unknown` |
| Reservation/settlement payload is malformed or a ledger response cannot be parsed | RED — unknown input fails closed and no credential is released |
| Retry emits without a new atomic reservation | RED — second request member is unaccounted |
| Same generation/reservation settles twice | RED — idempotency constraint rejects duplicate settlement |
| Cap check moves after credential release; observer samples inside that window | RED — lifetime/order property fails, not merely final state |
| Broker dispatcher checks zero requests and exits 0 | RED — anti-vacuity floor fails |
| Harness stub exits without draining input or mutation helper no-ops | RED — suite detects harness failure under ignored SIGPIPE |

**Harness rows.** Remove the atomic RPC lock in the test harness and require RED; make the grader unable to report a mutant and require RED. **Must-PASS:** an under-budget request whose reported actual cost differs from its conservative estimate settles once and releases only the reconciled remainder; this noncanonical estimate/actual pair is allowed.

**Anchor.** Independently reviewed tenant budget/policy version, database constraints/RLS, and merge-base diff. Ledger self-hashes or aggregate floors alone cannot certify per-tenant set identity or atomicity.

### Guard 4 — Mandatory production and in-surface telemetry

**Property.** Every route allow/deny and launcher/lease/egress/process-exit/sandbox-internal event reaches the mandatory safe-identifier sink with discriminating fields, or new requests stop and a human alert fires.

**Assembly.** All route callback branches, `createEngineObservability.emit` and its `defaultSink`, launcher/lease/egress/process-exit call sites, OpenCode in-surface adapter probes, `infra/vector.toml` `app_container_warn_filter`, pino/Sentry mirror, and `ops@jikigai.com` alert route form one producer→extractor→filter→sink→reader chain. Event-type discovery has a red unclassified bucket.

**Mutation matrix.**

| Mutation | Expected result |
|---|---|
| One denial branch removes its callback | RED — branch census finds missing mandatory emission |
| Marker drops from WARN/ERROR to INFO | RED — actual Vector filter prevents sink reachability |
| Sink exception is swallowed and requests continue | RED — fail-loud/stop-new-request property fails |
| Raw `tenantId`/`workspaceId` appears in an event | RED — pseudonymization boundary fails |
| Event payload is malformed, has an unknown identifier shape, or cannot be parsed by the sink | RED — unknown input fails closed and stops new requests |
| Host log exists but in-surface event lacks fields distinguishing parent/child/tool/credential/egress hypotheses | RED — blind-surface discrimination fails |
| Telemetry dispatcher checks zero events and exits 0 | RED — anti-vacuity floor fails |
| Harness sink no-ops or failable stub exits without draining input | RED — suite detects the harness defect |

**Harness rows.** Break the suite’s sink spy and require RED; prove a sink that rejects every event cannot pass. **Must-PASS:** a different reviewed pseudonymous identifier format and noncanonical event ordering reach the sink with all required fields and no raw identifier.

**Anchor.** Independently reviewed op-contract/alert rule and recipient, actual Vector filter, and a known-bad event received/acknowledged outside the emitting commit. Emission alone is not the anchor.

### Guard 5 — Exact-host effective egress

**Property.** Every credential-bearing request uses only reviewed exact hosts, and DNS/refusal/infrastructure ambiguity is never counted as proof of enforcement.

**Assembly.** Route `egressHosts`, reviewed evidence records, `buildOpencodeEnvironment` and `createOpencodeRuntimeLauncher`, broker connection establishment, DNS/A/AAAA/SNI/certificate checks, redirect/retry handling, `cron-egress-resolve.sh` `ALLOWLIST_FILE`, `cron-egress-nftables.sh` `RESOLVE_SCRIPT`/`CIDR_FILE`, and postapply/in-container probes cover validation, inference, fallback, upstream, and telemetry sinks with a red unclassified bucket.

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

**Property.** Running web-2 receives the identical reviewed static file only through a coherent image and gated replacement, with installed-file/boot/probe proof or a drained failed replacement.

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
| Delivery dispatcher checks zero hosts and exits 0 | RED — anti-vacuity floor fails |
| Harness mutation/helper no-ops or boot-trail reader cannot fail | RED — harness self-check fails |

**Harness rows.** Remove the boot-trail assertion from the suite and require RED; make the replacement fail before create and require the drained-state control to pass. **Must-PASS:** a different coherent image digest carrying the same reviewed file content succeeds when stock/escrow/connector/boot/probe evidence is complete.

**Anchor.** Merge-base image digest plus independently reviewed workflow, stock/escrow/connector approvals, and new-instance boot trail outside the delivering commit. A green apply or self-declared hash alone is not the anchor.

## Given/When/Then Test Scenarios

Write these failing tests before the corresponding implementation. Fixtures use synthesized tenants, decoy credentials, and synthetic content only. Run affected files through `cd apps/web-platform && npm run test:ci -- <paths>`; infrastructure/probe suites use their existing shell runners, followed by CI’s required `test` check on the pushed head.

| ID | Given | When | Then | Evidence surface |
|---|---|---|---|---|
| TS1 | A synthesized provider shape is valid but actor/tenant/rollout eligibility is absent | A direct POST/DELETE bypasses the client | Server denies before validation/encryption/upsert/delete and emits safe denial telemetry; `/api/keys` is unchanged | `test/api-services-openrouter.test.ts`, `test/feature-flags-debug-mode.test.ts` |
| TS2 | OpenRouter is registered for hosted OpenCode | Legacy service tokens, env, argv, prompt, and tool census are derived | No legacy injection occurs, `EXCLUDED_FROM_SERVICES_UI` is not used, and legacy tools still explicitly deny the key | `test/agent-env.test.ts`, `test/agent-sandbox-credential-deny.test.ts`, `test/sandbox-credential-deny-argv.test.ts` |
| TS3 | An approved config bundle exists | A tenant edits config, a second writer appears, or a continued binding has an old digest | Atomic schema/digest checks refuse inference; authorized cancellation/erasure still works | `test/opencode-model-config.test.ts`, migration 209 tests, dispatch/registry tests |
| TS4 | Two app instances receive concurrent requests for one default-zero tenant | The second request would exceed budget | Atomic reservation denies exactly one new request; no credential is released before reservation | `test/opencode-cap-ledger.test.ts`, migration 208 concurrency tests |
| TS5 | Price, tokens, or final cost is unavailable | Broker and settlement process the request | State is `unknown`, paid request stops, alert fires, and nothing settles as zero | `test/opencode-inference-broker.test.ts`, `test/server/cost-writer-unpriced.test.ts` |
| TS6 | Two synthesized tenants and positive decoy controls run in the exact image | Parent/child/tool processes, same-UID inspection, files/proc/argv/logs/sessionDB, and lifecycle races are probed | No cross-tenant/parent read or credential visibility occurs; any positive control stops rollout and invokes full #9773 | `test/opencode-real-sandbox-gauntlet.test.ts`, `test/opencode-in-surface-telemetry.test.ts` |
| TS7 | A reviewed host is followed by an unapproved host, suffix variant, redirect, retry, or DNS refusal | Broker and container probes evaluate each hop | Only reviewed exact hosts pass; ambiguity is inconclusive and fails closed, never counted as a drop | `test/web-egress.test.ts`, `infra/cron-egress-enforce-probe.test.sh` |
| TS8 | Route ALLOW precedes spawn and a mandatory sink then fails | Launch, stream, exit, and reconciliation occur | ALLOW is not called success; sink failure stops new requests and independent WARN/ERROR reaches `ops@jikigai.com` | `test/opencode-production-observability.test.ts`, `test/agent-engine-observability.test.ts` |
| TS9 | Reported, estimated, and unavailable usage arrive late or duplicated | NDJSON translation, settlement, WS mapping, zod parsing, reduction, and rendering run | Provenance and idempotency survive end to end; unavailable never renders as zero and duplicates settle once | `test/opencode-ws-events.test.ts`, `test/ws-usage-update.test.ts`, `test/ws-streaming-state.test.ts` |
| TS10 | A coherent image is applied to web-2 | Bootstrap, strict replacement identity/readiness, boot trail, skipped reads, and positive/negative probes run | Installed SHA/mode/owner match, replacement-bound `fresh_boot_ready` exists, and green apply or skipped exit 0 is insufficient; failure remains drained | `infra/fresh-boot-parity.test.sh`, `infra/fresh-host-boot-trail.test.sh`, `infra/soleur-host-bootstrap-observability.test.sh`, `infra/web-host-provisioner-parity-mutation.test.sh`, workflow boot-trail evidence |
| TS11 | CLO L1–L3 evidence is missing | Someone attempts real/test credential qualification or customer data | Qualification refuses before credential use; no future DPA is treated as current and no EU route is enabled | Legal gate tests/evidence register; no credential fixture is used |
| TS12 | A separately authorized test credential and synthetic basket become available | Candidate inference returns model/endpoint/retries/latency/streams/cost | Actual identity matches, one attempt is proven, and measured results produce a versioned budget; mismatch invalidates the run | `evidence/candidate-qualification.md`, broker/model-basket suites |
| TS13 | Connect creates an organization but response loss or DB commit failure follows | Timeout, 409, 429, 500, response loss, and commit failure are injected | Proven replay/recovery restores encrypted custody without duplicate/stranded orgs; otherwise Phase 4 remains blocked and no dashboard fallback occurs | Phase 4 control-plane failure-injection suite required by `model1-architecture.md` |
| TS14 | All six refusal variants and changed settings/chat screens render | Keyboard-only, focus, screen-reader labels, errors, reduced motion, and field CWV are evaluated | Every refusal has a usable exit, WCAG 2.2 AA holds, and scrubbed LCP/CLS/INP/FCP/TTFB evidence reaches Sentry | Delta `.pen`/screenshots, browser QA, `test/sentry-client-webvitals.test.ts`, CWV follow-through |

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
    trigger: "Separate dedicated follow-through tracker on the existing daily sweeper at deploy+1d, with the probe window pinned strictly after the exact deploy timestamp."
    services: "Reads Sentry vital-bearing pageload transactions using SENTRY_ACTIONS_RO_TOKEN plus committed release/scrub evidence; writes a technical verdict comment and closes only on proven PASS."
    next: "Sweeper closes the technical tracker only when the new release emits all required vitals with scrubbed payloads; regression or missing liveness leaves it open and routes action to CPO/COO."
    human_reentry: "CPO/COO can redirect, hold, or close the tracker and remove its label; a single-session vital never pages."
    dedupe: "Immutable release+route+deploy-timestamp key, start= strictly after deploy, and event-ID precheck prevent duplicate transactions or an old artifact from satisfying the probe."
    source_dedupe: "not a ticket source"
```

## Follow-Through Enrollment

- **Separate trackers are mandatory.** The sweeper honors only the first directive in an issue body, and legal transition versus technical CWV closure have different verdict contracts. Do not put both directives on #14404.
- **Tracker record verified 2026-12-19:** DPA tracker **#14416** is OPEN with no labels; CWV tracker **#14417** is OPEN with no labels. Exact probe/mutation paths are now recorded in Files to Create. Both issues are deliberately **unenrolled** until their probes land, the plan/tasks carry the exact paths, and the real sweeper dry run succeeds.
- **DPA probe:** dedicated tracker **#14416**, probe `scripts/followthroughs/openrouter-dpa-transition-14416.sh`; earliest `2027-01-03T00:00:00Z`; notify-only exit 2 = NOT YET, 3 = CANNOT ESTABLISH, 5 = ACTION REQUIRED, never 0/1. It checks current account-specific instruments and transition evidence again on 2027-01-10. Its suite pins the never-0/never-1 invariant, bounded comments, credential refusal, and human closure. Legal judgement cannot be automated.
- **CWV probe:** dedicated tracker **#14417**, probe `scripts/followthroughs/openrouter-cwv-14417.sh`; earliest `<actual-deploy>+1d` in full ISO-8601 UTC; `secrets=SENTRY_ACTIONS_RO_TOKEN`, already wired in `.github/workflows/scheduled-followthrough-sweeper.yml`. Exit 0 only when the new release emits LCP/CLS/INP/FCP/TTFB with scrubbed payloads and positive liveness that the old artifact cannot produce; exit 1 for a measured regression; exit 2 for transient/missing liveness. Pin `start=` strictly after deploy and cap response size/time.
- Both directives are unfenced at column 0 with full ISO timestamps. Dry-run the real sweeper on the branch with `gh workflow run scheduled-followthrough-sweeper.yml --ref <branch> -f dry_run=true`, arm a watch in the same turn, and read the tracker’s actual `exit=` line/output tail. Fixture suites alone are insufficient.
- Probe headers state credential posture and retirement references. Failable stubs drain input and suites run with SIGPIPE ignored. No probe uses the retired personal Sentry credential, `: "${VAR:?}"`, unbounded `/events/` reads, or dashboard eyeballing.
