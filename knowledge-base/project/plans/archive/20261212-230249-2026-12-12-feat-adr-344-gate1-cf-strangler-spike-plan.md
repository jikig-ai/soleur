---
title: "feat(arch): ADR-344 Factory Loop Orchestrator — Gate 1 Cloudflare Strangler Feasibility Spike"
type: feat
priority: p1-high
domain: engineering
date: 2026-12-12
slug: feat-adr-344-gate1-cf-strangler-spike
branch: feat-one-shot-14038-gate1-cf-strangler-spike
issue: 14038
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# feat(arch): ADR-344 Factory Loop Orchestrator — Gate 1 Cloudflare Strangler Feasibility Spike

> **Tracking scope (`Ref #14038` — NOT `Closes #14038`):** Issue `#14038` is a multi-gate `tracking` issue spanning **Gate 1** (1–2 day technical & DPA feasibility spike), **Gate 2** (conformance suite & provisional DR verification before `ADR-344` flips `proposed -> accepted`), and **Gate 3** (51-scenario safety gate before production customer execution). This PR delivers **Gate 1 ONLY** and keeps `#14038` open for Gates 2 and 3.

## Enhancement Summary

**Deepened on:** 2026-12-12
**Sections enhanced:** 11 (Overview, Research Insights, Proposed Solution, Architecture & Files, Phases 1–5, Observability, Encryption Posture, Guard Contract, Scope Check, Acceptance Criteria, Test Scenarios)
**Research & review agents used:** `soleur:engineering:cto` (Rule interface T1–T5), `soleur:legal:clo` (Rule interface L1 + `gdpr-gate`), `soleur:product:cpo` (Plan sign-off), `soleur:operations:coo`, `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:typescript-reviewer`, `soleur:engineering:review:performance-oracle`

### Key Improvements

1. **Consolidated file layout (`27 -> 23` planned files, `single PR` under 25-file threshold) + strict zero-dep `workerd` `tsconfig.json`:** Folded `event-codec.ts` + `tunnel-dispatch.ts` into `workflow.ts`, folded `preload.ts` + `bunfig.toml` into self-installing `test/no-network.ts`, moved `metered-cogs.ts` into `worker/src/`, relocated `probe-health.ts` to `worker/scripts/` (keeping `src/` 100% pure `workerd` ESM), added strict `worker/tsconfig.json` (`lib: ["es2024", "webworker"]`, `types: []`, typechecked via existing `apps/web-platform/node_modules/.bin/tsc`), and kept `scripts/test-all.sh` + `scripts/lib/test-affected-paths.sh` strictly `registration-only`.
2. **Closed 5 critical real-world security & runtime traps:**
   - Authenticated `/v1/main-guard/*` **inside `MainGuardDO.fetch()`** (Worker is not a security boundary); exact `executionEpoch === currentExecutionEpoch` equality (not `<`); 9-field canonical directional HMAC-SHA256 via Web Crypto `crypto.subtle.verify`; streaming `readCapped()` body limit; `±300s` skew window + bounded nonce replay store; auth-before-lookup ordering; signed `repair_lane` attestation + `RollbackClass` enforcement; positive allowlist in `live-staging-smoke.ts` (`66d4f93f...` account + `https://dispatch-staging.soleur.ai`, `redirect: "error"`).
   - Fixed **R2 Lifecycle Rule leading-prefix compatibility** (`v1/forensic-transcripts/${tenantId}/...` -> 30d; `v1/structured-evidence/${tenantId}/...` -> 90d), strict `SEGMENT_ID_RE`, mandatory trailing-`/` Art. 17 prefix purge (preventing `tenant-1` deleting `tenant-10`), multi-page cursor pagination (`pageSize=2` test), and erased-tenant tombstones against queue resurrection.
   - Closed **Workflows runtime semantics**: exact prefix-free bijective codec (`_` -> `__`, `-` -> `_-`, `.` -> `-`, preserving `"stage.completed"` -> `"stage-completed"` and `"approval.spec.approved"` -> `"approval-spec-approved"` with zero collisions), early-callback FIFO buffering before `step.waitForEvent`, duplicate-callback inbox dedup, step-name memoization, explicit non-202 Tunnel status taxonomy (`200`/`401`/`403`/`409`/`429`/`502`/`503`/`504`/`524`), and narrowed timeout exception catch (`isWaitForEventTimeoutError`).
   - Fixed **DO SQLite 2026/2027 published pricing** (`5 GB` included / `$0.20/GB-mo` + `25B` rowsRead `$0.001/M` + `50M` rowsWritten `$1.00/M`), added 1-row `repo_guard_state` schema + unchanged-heartbeat no-op suppression + lazy on-read TTL (`alarmCalls === 0`), added R2 90d `3x` steady-state multiplier, split **G4a** (marginal `<=2.0%` at all `N>=1`) vs **G4b** (amortized `$5/mo` floor, `baseFeeBreakEvenTenants=6` on `$48` Pro net vs `N=1` on `$499`/`$500` Segment B), and fixed DO hibernation trap threshold (`gbSecondsPerDoPerMonth > 10_000` so `K=1` pinned DO never false-passes).
   - Fixed **preflight Check 10 bubblewrap sandbox incompatibility**: switched `discoverability_test.command` to `node apps/factory-orchestrator/worker/scripts/probe-health.ts` (`/usr/bin/node` v26.13.1 verified present on sandbox `PATH`; `bun` is `mise`-only and would exit `127`) with `expected_output: '"status":"ok"'` (eliminating false matches on `"broken"`/`"token"`).
3. **Pure domain ports & CI gate hardening:** Declared provider-agnostic `OrchestratorProvider`, `OrchestratorFactory`, `RepositoryCoordinator`, `ArtifactStore`, `RunStateRepository`, and `CompoundingQueue` in `contracts.ts` (zero Cloudflare types, DIP into `MergeService`), and added `lint-orphan-test-suites.sh`, `lint-dual-lockfile.sh`, `lint-legal-registers.sh`, and `tsc --noEmit` to Quality Gates.

### New Considerations Discovered

- `scripts/lint-legal-registers.sh` (`ALWAYS_ON`) fails on unbackticked `TBD`/`TODO`/`XXX`/`FIXME` in `article-30-register.md` / `compliance-posture.md`, and `guards_providers.py` splits `## Vendor DPA Status` rows strictly on 6 `|` cells — never emit unescaped `|` in columns 5–6.
- `cq-test-fixtures-synthesized-only` (`AGENTS.md`) requires constructing secret-shaped test strings dynamically at runtime (never literal Anthropic or GitHub token prefixes in committed test files) so `gitleaks` / `secret-scan.yml` stays green.
- `cq-regex-unicode-separators-escape-only` (`AGENTS.md`) requires `\x7f`, `\u2028`, `\u2029` escape-only forms in control-char validation regexes.
- `scripts/test-all.sh` runs `bun test` from repo root, where nested `bunfig.toml` files are ignored — every `worker/test/*.test.ts` file MUST import `./no-network.ts` (directly or via `./helpers.ts`) to keep Guard 4 active in CI.

---

## Overview

Execute the bounded 1–2 day **Gate 1 Technical & DPA Feasibility Spike** defined in `ADR-344` (`knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md` §2.3 & §4) and tracked under `#14038` (Ref `#13980`). The spike evaluates whether **Cloudflare Workflows + Durable Objects (EU) + Cloudflare Queues (EU) + Cloudflare R2 (EU)** behind Soleur's `OrchestratorProvider` boundary satisfies five falsifiable feasibility gates — or triggers a clean pivot to the **3-node Hetzner EU Restate** fallback:

1. **Async Cloudflare Tunnel dispatch & Workflows event contract (`ADR-331`):** Worker → Hetzner (`bwrap` + Go `apps/keyward`) async HTTP `202 Accepted` dispatch over Cloudflare Access + directional 9-field HMAC-SHA256 signing, suspending via API-valid `step.waitForEvent("wait-stage-completion", { type: "stage-completed", timeout })`, resuming via `instance.sendEvent({ type: "stage-completed", payload })` with collision-free prefix-free bijective event-type normalization (`^[a-zA-Z0-9_][a-zA-Z0-9-_]*$`, `<=100` chars), and narrowed `try/catch` timeout handling transitioning through `RunStateRepository` to `status: "timed_out"`.
2. **`MainGuardDO` (`jurisdiction: "eu"`) fencing & GitHub `merge_group` tightness (`ADR-344 §1.6`, R21):** Single EU-pinned hibernation-safe Durable Object per `repoId` enforcing authenticated internal RPC, exact monotonic `fencingToken` + `guardEpoch` equality at the sole Soleur-controlled `MergeService`, signed non-deadlocking `repair_lane` + `RollbackClass` enforcement, two-tier merge admission (**Tier 1** GitHub Merge Queue + required `main-guard-admission` Check Run with advisory-safe last-check latch + live DO re-verification + active Andon fail-and-`dequeuePullRequest` preserving `repair_lane` + `LOCKED`-window reconciliation; **Tier 2** serialized direct-merge with fail-closed effective `/rules/branches/{branch}` `merge_queue` preflight refusal).
3. **Cloudflare Queues (EU) + Cloudflare R2 (EU) async `compound_event` / `forensics_batch` pipeline:** EU-jurisdiction-pinned queue consumer (per-message `ack`/`retry`, DLQ, `<=64 KB` envelope cap) and retention-class-first R2 `ArtifactStore` (`v1/forensic-transcripts/${tenantId}/...` -> 30d TTL; `v1/structured-evidence/${tenantId}/...` -> 90d TTL) with linear-time pre-LLM redaction, deterministic `$0` novelty gate, paginated trailing-`/` Art. 17 tenant purge, and erased-tenant write tombstones.
4. **Worst-case 3-retry metered COGS model:** Deterministic calculator stressing Workflows steps/req/CPU/state + DO SQLite (`5 GB` / `$0.20/GB-mo`, `25B` rowsRead, `50M` rowsWritten, hibernation trap) + Queues (`64 KB` chunking, retries, `128 KB` hard cap) + R2 (`$0.0185/GB-mo`, 90d `3x` steady-state storage) + `$5/mo` Workers Paid base under 3-retry storms, including base-subscription `platform_compounding` and `$0` CPU/sandbox billing during multi-day `waiting_approval` waits, split into **G4a** (marginal `<=2.0%` at all `N>=1`) and **G4b** (amortized `$5/mo` floor across `N ∈ {1,5,6,10,20,50}` against Pro `$48` net / Startup `$149` / Scale `$499` / Segment B `$500`).
5. **Full-path CLO / GDPR & DPA gate (`soleur:gdpr-gate`):** Confirm contractual DPA scope and multi-account verification caveats for Workflows, Durable Objects, Queues, and R2; record declared-ahead-of-processing **Article 30 Processing Activity 41 (`PA-41`, `NOT LIVE — Gate 1 spike only`)**, Register Maintenance item 19, and additive `compliance-posture.md` updates (leaving `docs/legal/*` untouched until Gate 3); and emit a falsifiable Gate 1 Go/No-Go feasibility report capped honestly at `CONDITIONAL PASS` until live Cloudflare Workers Paid staging smoke runs at Gate 2 entry (`ADR-166`).

## Problem Statement

Soleur currently maintains **105 operational/hardening files** (`apps/web-platform/infra/*inngest*`) to operate a singleton self-hosted Inngest host (`inngest v1.53.0` / SDK `^4.26.0`, `ADR-100`) with host-local LUKS Redis AOF, hosting **87 Inngest functions** (`~74` internal crons/oneshots vs. `~5–6` customer-facing event paths). Building new customer-facing Factory Loop orchestration onto singleton Inngest would inherit SPOF risk, Redis/LUKS operational overhead, and SSPL 1.0 licensing ambiguity on `<3`-year-old releases; conversely, migrating all `~74` internal crons would stall `#13980` ahead of Partner #1.

`ADR-344 §2.3` solves this via a **Strangler Split** gated across three qualification stages. Before investing Gate 2 conformance engineering effort into Cloudflare Workflows + Durable Objects (EU) + Queues (EU) + R2 (EU), Gate 1 must prove technical contract feasibility, bound the GitHub Merge Queue `LOCKED`-window race, quantify worst-case 3-retry metered COGS (including `MainGuardDO` hibernation, SQLite `rowsWritten`, R2 `3x` steady-state retention, and Queue 64 KB chunk traps), and establish an honest CLO/GDPR/DPA compliance record — without introducing new paid spend, touching production `apps/web-platform/infra/tunnel.tf`, committing unapplied `.tf` files, or mutating `docs/legal/*` prematurely.

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issue `#14038`:** Verified live via `gh issue view 14038 --json state,title,labels,closedByPullRequestsReferences` — `OPEN`, labels `priority/p1-high`, `type/feature`, `domain/engineering`, `tracking`, zero merged closing PRs. Multi-gate tracker: PR `#14050` delivers Gate 1 only (`Ref #14038`).
- **Collision precheck:** `bash "${CLAUDE_PLUGIN_ROOT}/scripts/collision-precheck.sh" 14038` returned `prs=14050 foreign=none` (PR `#14050` is this branch's own draft PR; zero foreign collisions).
- **Cited ADR & brainstorm:** `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md` (`status: proposed`, `brand_survival_threshold: single-user incident`) and archived brainstorm `knowledge-base/project/brainstorms/archive/20261212-173529-2026-12-11-factory-loop-orchestrator-and-workflows-brainstorm.md` both exist and carry CPO/CTO/CMO/CLO assessments aligned with Gate 1.
- **Live GitHub ruleset (`jikig-ai/soleur`):** `gh api repos/jikig-ai/soleur/rulesets/14145388` confirmed `CI Required` enforces `merge_queue` (`grouping_strategy: ALLGREEN`, `max_entries_to_build: 1`, `max_entries_to_merge: 3`, `merge_method: SQUASH`) plus 12 required status checks (`integration_id: 15368`).
- **Existing Cloudflare Worker precedent & toolchains:** `apps/keyward/worker/` runs zero-dependency Cloudflare Worker + SQLite Durable Object tests via `bun test` (`378/378` tests passing in `920–944ms`) with `MemStorage`, `jurisdiction("eu")` call-spy, and `no-network.js`. `/usr/bin/node` (`v26.13.1`, native TS stripping, `49ms` cold start) exists on Check 10's bubblewrap `PATH=/usr/local/bin:/usr/bin:/bin`, whereas `bun` is `mise`-installed outside `/usr/bin`. `apps/web-platform/node_modules/.bin/tsc` (`5.9.3`, supporting `erasableSyntaxOnly`) is installed locally.
- **Cloudflare account & billing reality:** `knowledge-base/operations/expenses.md` confirms three accounts (`legacy 4d5ba6f0` retiring, `Soleur 66d4f93f` owning `soleur.ai` + Tunnel + Access + LB `$5/mo` with NO Workers Paid plan, and `Soleur Keyward ef4cdddb` owning Workers Paid `$5/mo` under Guard 3 strict isolation). `wrangler` is not installed (`which wrangler` absent) and zero `package.json` files reference `wrangler`/`miniflare`/`@cloudflare/workers-types`.
- **Production Tunnel & IaC guardrails:** `apps/web-platform/infra/tunnel.tf` is protected by `deploy_policy_gate` (`tests/scripts/lib/deploy-policy-gate.sh`, closed `access_family_table` for `.deploy`/`.ssh`/`.registry`) and `tunnel-origin-relative-ingress.test.sh`; `scripts/lint-encryption-posture.py` (R7) recursively scans ALL `apps/**/*.tf` and rejects unledgered resource types (`cloudflare_queue`, `cloudflare_workflow` are not in the ledger).
- **Legal register baseline:** `knowledge-base/legal/article-30-register.md` ends at **Processing Activity 40** (`PA-40`) and Register Maintenance item 18 (next ordinals: `PA-41`, item 19). `knowledge-base/legal/compliance-posture.md` lists `Cloudflare Inc` as `AUTO` (verified `2026-03-19` on legacy account only; `scripts/encryption-posture-ledger.json` pins `compliance_posture_key: "Cloudflare Inc"` + `dpa_status: "auto"`). `knowledge-base/legal/data-processing-agreements/` contains `anthropic.md`, `flagsmith.md`, `openai.md` (no `cloudflare.md` snapshot yet).

### Property List & Cut List (Phase 0.6b Mechanism Minimality Gate)

**Property List (observable Gate 1 outcomes):**

1. **P1 (Async dispatch & event normalization):** Worker dispatches a stage over Cloudflare Tunnel with immediate HTTP `202 Accepted` release (`<30s` client timeout, closed non-202 status taxonomy), suspends via `step.waitForEvent("wait-stage-completion", { type: "stage-completed", timeout })` (supporting early-callback FIFO buffering, step-name memoization, and duplicate-callback inbox dedup), normalizes dotted domain event names bijectively without collisions into `^[a-zA-Z0-9_][a-zA-Z0-9-_]*$` (`<=100` chars), resumes on authenticated `instance.sendEvent`, and catches timeout exceptions (`isWaitForEventTimeoutError`) to commit `status: "timed_out"` via `RunStateRepository`.
2. **P2 (Fenced repository coordination & merge-queue tightness):** `MainGuardDO` (`jurisdiction: "eu"`) authenticates internal RPC inside `MainGuardDO.fetch()`, serializes per-`repoId` 1-row state transitions with strictly monotonic `fencingToken` + `guardEpoch`, zero outbound `fetch()`, lazy on-read TTL (`alarmCalls === 0`), signed non-deadlocking `repair_lane` + `RollbackClass` check + `clearAndon` gate, enforces Tier 1 advisory-safe last-check latch + live DO re-verification + active Andon fail-and-`dequeuePullRequest` (preserving `repair_lane` + reconciling `LOCKED`-window merges), and refuses Tier 2 direct-merge fail-closed against `merge_queue`-enforced branches via effective `/rules/branches/{branch}` preflight.
3. **P3 (EU async compounding & GDPR TTL/erasure):** Queues (`jurisdiction: "eu"`, per-message `ack`/`retry`, DLQ, `<=64 KB` cap) and R2 (`jurisdiction: "eu"`, retention-class-first prefixes `v1/forensic-transcripts/` 30d & `v1/structured-evidence/` 90d) process `compound_event` (behind a `$0` deterministic novelty gate + monthly compounding cap degrade) and `forensics_batch` using closed-allowlist orchestrator envelopes, linear-time pre-LLM redaction, strict `SEGMENT_ID_RE`, paginated trailing-`/` Art. 17 tenant purge, and erased-tenant write tombstones.
4. **P4 (Falsifiable worst-case 3-retry COGS bound):** A deterministic cost calculator models worst-case 3-retry runs across Workflows, DO SQLite (`5 GB`/`$0.20/GB-mo`, `rowsRead`, `rowsWritten`, hibernation trap `>10k GB-s/DO`), Queues (`64 KB` chunks, retries, `128 KB` hard limit), R2 (`$0.0185/GB-mo`, 90d `3x` steady-state storage), and `$5/mo` Workers Paid base, verifying **G4a** marginal substrate COGS `<=2.0%` at all `N>=1` across all tiers, reporting **G4b** amortized blended COGS across `N ∈ {1,5,6,10,20,50}` (`baseFeeBreakEvenTenants=6` on `$48` Pro net vs `N=1` on `$499`/`$500` Segment B), and proving `$0.00` CPU/sandbox spend during multi-day `waiting_approval`.
5. **P5 (Honest DPA, Article 30 & Gate 1 verdict):** `article-30-register.md` (`PA-41`, `NOT LIVE`) and `compliance-posture.md` accurately declare the Gate 1 scope, US-importer Chapter V caveats, and pre-Gate-3 conditions without touching `docs/legal/*`; a committed Gate 1 feasibility report records all 5 gates with `CONDITIONAL PASS` (honestly separating local contract verification from the unrun live Cloudflare staging smoke precondition).

**Cut List (mechanisms removed before implementation):**

- `wrangler` / `@cloudflare/vitest-pool-workers` / `workerd` npm toolchain -> P1/P2/P3 contract verification -> **Cut (CTO T1):** covered by zero-dep `bun test` contract harness + strict `tsconfig.json` typecheck; avoids lockfile/`dependency-review`/`workerd` binary churn while live Cloudflare staging smoke runs at Gate 2 entry.
- Separate `event-codec.ts`, `tunnel-dispatch.ts`, `preload.ts`, `bunfig.toml`, `cost-model/` dir, and standalone `guard-mutations.test.ts` -> **Cut / consolidated (Simplicity + TS review):** folded cleanly into `worker/src/{workflow,metered-cogs}.ts`, self-installing `worker/test/no-network.ts`, and `G[1-4]-M*` describe blocks in the 4 domain test files (`27 -> 23` planned files, zero dual-lockfile `bunfig.toml` surface).
- Preview `apps/factory-orchestrator/infra/*.tf` files -> IaC staging readiness -> **Cut (CTO T1/T2):** unapplied `.tf` files under `apps/` break `scripts/lint-encryption-posture.py` (R7) and trigger `infra-validation.yml`; documented instead as a Terraform v5 (`~> 5.30`) staging blueprint in `apps/factory-orchestrator/README.md`.
- Editing `apps/web-platform/infra/tunnel.tf` in Gate 1 -> Tunnel dispatch proof -> **Cut (CTO T4):** blocked by `deploy_policy_gate` closed `access_family_table` and threatens live production `deploy.`/`ssh.`/`registry.` tunnel; covered by isolated HTTP 202 + CF Access + HMAC dispatch contract & in-process `Fetcher` harness.
- Live Cloudflare Workers Paid `$5/mo` purchase & `expenses.md` row -> Live staging execution -> **Cut (CTO T1 + COO):** requires `operator (money)` + `operator (production-mutating)` approvals and creates phantom-row burn drift (`#6453`/`#7309`); deferred to Gate 2 entry precondition.
- Editing `docs/legal/*` & Eleventy mirrors in Gate 1 -> Public privacy disclosure -> **Cut (CLO L1):** zero live personal data flows and substrate is not yet accepted; gated before Gate 3 production execution.

### Research Reconciliation — Spec vs. Codebase

| ADR-344 / `#14038` Claim | Codebase Reality (Verified 2026-12-12) | Plan Response |
|---|---|---|
| Gate 1 verifies live Worker → Hetzner Tunnel dispatch, DO (EU), Queues (EU), and R2 (EU) | Main `Soleur` CF account (`66d4f93f`) has NO Workers Paid plan (`$5/mo` required for Workflows/DO/Queues paid limits); only isolated `Soleur Keyward` (`ef4cdddb`) has Workers Paid and Guard 3 forbids co-location. `wrangler` is not installed. | Build zero-dep Bun contract-verified Worker/Workflow/DO/Queue/R2 + in-process Tunnel harness + opt-in `--live` staging smoke script; cap Gate 1 verdict honestly at `CONDITIONAL PASS` (`ADR-166`) with live staging smoke as Gate 2 entry precondition (CTO T1, T5). |
| Fallback to serialized direct-merge control for high-risk repos (`ADR-344 §1.6`) | `jikig-ai/soleur` ruleset `14145388` enforces `merge_queue` (`max_entries_to_build=1`, `max_entries_to_merge=3`); GitHub rejects direct `mergePullRequest` on `merge_queue`-enforced branches. | Implement Tier 2 direct-merge with fail-closed effective `/rules/branches/{branch}` `merge_queue` preflight refusal; on `merge_queue`-enforced branches require `max_entries_to_build===1 && max_entries_to_merge===1`, last-check latch, and pre-enqueue `ADR-309` `deployment` approval (CTO T3 + SpecFlow 2.7). |
| `ADR-344 §1.8` `(tenantId, projectId, runId)` R2 keys + R2 lifecycle TTL | Cloudflare R2 lifecycle rules match strictly on **leading prefix** (no middle wildcards), so `tenantId`-first keys cannot express distinct 30d vs 90d rules in one bucket. | Use retention-class-first prefixes (`v1/forensic-transcripts/${tenantId}/${projectId}/${runId}/${artifactId}.json` -> 30d; `v1/structured-evidence/${tenantId}/${projectId}/${runId}/${artifactId}.json` -> 90d) and sweep `v1/${cls}/${tenantId}/` with trailing `/` on Art. 17 purge (SpecFlow 3.1 + Security 2.1). |
| `ADR-344 §2.3` references existing R2 buckets / Cloudflare DPA (`AUTO`) | `r2-soleur-account.tf` uses provider `4.52.7` (`WEUR` placement hint only — no `jurisdiction` attribute); `compliance-posture.md` 2026-03-19 DPA check was legacy-account CDN only. | Pin `jurisdiction: "eu"` in Worker bindings & Gate 2 Terraform v5 (`~> 5.30`) blueprint; record legacy-account DPA caveat and pre-Gate-3 `cloudflare.md` snapshot requirement in `PA-41` & `compliance-posture.md` (CLO L1). |
| Model worst-case 3-retry cost against Segment B `<40%` COGS (`ADR-344` cites `44.9–46.4%`) | `knowledge-base/finance/cost-model.md` commits `$49/mo` gross (`$48/mo` Stripe-net) Pro floor; R2 Standard shifts to `$0.0185/GB-mo`; DO SQLite is `5 GB` / `$0.20/GB-mo` + `rowsRead`/`rowsWritten`; `$5/mo` fixed base is `10.42%` of 1 Pro seat at `N=1`. | Split G4 into **G4a** (unsubsidized marginal substrate COGS `<=2.0%` at all `N>=1` = `0.30%` at 100 storm runs on `$48` Pro net) and **G4b** (amortized blended COGS across `N ∈ {1,5,6,10,20,50}` showing `baseFeeBreakEvenTenants=6` on `$48` Pro net vs `N=1` on `$499`/`$500` Segment B, 6.6x cheaper than Restate's `~$32.85/mo` floor) (CTO T5 + Performance Oracle + SpecFlow 4.5). |

### Applicable Institutional Learnings & Verified External Documentation

- **`apps/keyward/worker/` precedent (`ADR-341`, `#13620`):** Zero-dep Worker + SQLite DO runtime tested via `bun test` (`378` tests in `920ms`), `MemStorage` (`holdTransactions`, `failTx`), `jurisdiction("eu")` call-spy, Worker-is-not-security-boundary DO auth, and `no-network` guard.
- **`knowledge-base/project/learnings/2026-03-21-async-webhook-deploy-cloudflare-timeout.md`:** Cloudflare's unconfigurable 120s edge timeout (HTTP 524) requires immediate HTTP `202 Accepted` fire-and-forget + separate Tunnel/Access app/service token per service + Bot Fight Mode HTTP 403 detection.
- **`knowledge-base/project/learnings/2026-11-10-merge-queue-admission-is-not-pr-head-green.md`:** Never conflate `mergeQueueEntry` GraphQL state (`QUEUED`, `AWAITING_CHECKS`, `LOCKED`, `UNMERGEABLE`) with PR head check rollup; ignore non-required advisory check failures in latch evaluation.
- **`knowledge-base/project/learnings/2026-04-17-pii-regex-scrubber-three-invariants` & `2026-05-29-sentry-extra-pii-discipline`:** Hard input byte cap (`256 KB`), linear-time regexes (zero ReDoS backtracking on email scans), never pair `/g` with `.test()`, and never echo offending secret text into `Error.message` or telemetry.
- **Verified Cloudflare 2026/2027 published pricing & limits (Performance Oracle + external docs):**
  - **Workers Paid base:** `$5.00/mo` account-wide.
  - **Workflows:** `500k` steps/mo included (`$0.80/100k` overage); shares `10M` req (`$0.30/M`) & `30M` CPU-ms (`$0.02/M`) pool with Workers; `1 GB-mo` state (`$0.20/GB-mo`, 7d Paid retention); `step.waitForEvent`/`step.sleep` = `$0` CPU; event `type` matches `^[a-zA-Z0-9_][a-zA-Z0-9-_]*$` (max 100 chars); step names memoize per instance; `jurisdiction: "eu"` pins instance execution/state (immutable at creation) while overarching Workflow settings metadata remains global.
  - **Durable Objects (SQLite, `jurisdiction: "eu"`):** `1M` req/mo (`$0.15/M`); `400k` GB-s/mo (`$12.50/M` GB-s active; `$0` hibernated; 1 pinned 128 MB DO = `324,000 GB-s/mo`); **`5 GB`** SQLite storage (`$0.20/GB-mo`); **`25B`** rowsRead (`$0.001/M`); **`50M`** rowsWritten (`$1.00/M`).
  - **Queues (`jurisdiction: "eu"`, immutable at creation):** `1M` ops/mo (`$0.40/M`); `chunks = ceil((payloadBytes + 100) / 65536)`; normal delivery = `3 ops` (`write+read+delete`), `r` retries = `chunks * (3 + r)` (`+3` DLQ); hard message ceiling **`128,000` bytes** (`128 KB`); `$0` egress.
  - **R2 (`jurisdiction: "eu"`, immutable at creation):** `10 GB-mo` storage included (`$0.0185/GB-mo` Standard 2027 rate; `$0` EU surcharge; `$0` egress; 90d TTL = `3x` monthly steady-state storage); `1M` Class A (`$4.50/M`); `10M` Class B (`$0.36/M`); `DeleteObject` & lifecycle TTL expiration = `$0`.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform)

*(Note: Gate 1 creates TypeScript modules solely under `apps/factory-orchestrator/` and touches zero files under `apps/web-platform/`. `soleur:typescript-node` conventions apply strictly: strict `tsconfig.json` with `erasableSyntaxOnly` + `verbatimModuleSyntax` + `noUncheckedIndexedAccess` + `exactOptionalPropertyTypes`, zero `any`/`as`/`!`, explicit `.ts` relative import extensions, `import type`/`export type`, Web Crypto `crypto.subtle` only in `src/`, named exports everywhere except Worker `src/index.ts` `export default`, discriminated unions with exhaustive `never` checks, and concise TSDoc on exports.)*

## Proposed Solution

Implement the Gate 1 feasibility spike as a clean, zero-dependency TypeScript Cloudflare Worker + spike suite under **`apps/factory-orchestrator/worker/`** (sibling to `apps/keyward/`), accompanied by the CLO-drafted legal register updates (`PA-41` in `article-30-register.md` and `compliance-posture.md`) and a falsifiable **Gate 1 Feasibility & Go/No-Go Report** (`knowledge-base/engineering/audits/2026-12-12-adr-344-gate1-cf-strangler-spike-report.md`).

### Binding Technical & Legal Rulings Incorporated

- **CTO Item T1 (2026-12-12):** Zero-dep Bun contract harness (`apps/factory-orchestrator/worker/`) mirroring `apps/keyward/worker/` + opt-in `--live` staging smoke script (unexecuted in PR); NO `apps/**/*.tf` files in Gate 1 (avoids R7 encryption-posture failure and `infra-validation.yml` churn); Terraform v5 (`~> 5.30`) staging blueprint documented in `apps/factory-orchestrator/README.md`.
- **CTO Item T2 (2026-12-12):** Dedicated top-level `apps/factory-orchestrator/` package registered in `scripts/test-all.sh` (`want_bun`, exact 2-space indent below `apps/keyward/worker`) + `scripts/lib/test-affected-paths.sh` (`AFFECTED_APPS_FACTORY_ORCHESTRATOR_WORKER_PATHS`) using the `registration-only` diff shape.
- **CTO Item T3 (2026-12-12):** Two-tier risk-based merge policy — **Tier 1** (`merge_queue` + `main-guard-admission` Check Run with advisory-safe last-check latch + live DO re-verification + active Andon fail-and-`dequeuePullRequest` preserving `repair_lane` + `LOCKED`-window post-merge reconciliation) and **Tier 2** (serialized direct-merge with fail-closed effective `/rules/branches/{branch}` `merge_queue` preflight refusal; on `merge_queue`-enforced branches require `max_entries_to_build===1 && max_entries_to_merge===1`, last-check latch, and pre-enqueue `ADR-309` `deployment` approval).
- **CTO Item T4 (2026-12-12):** Do NOT mutate `apps/web-platform/infra/tunnel.tf`; contract-test the full async Worker → Hetzner HTTP `202 Accepted` + CF Access + directional 9-field HMAC-SHA256 + `Soleur-Op-Key` dispatch & callback flow via in-process `Fetcher` injection; defer dedicated `dispatch-staging.` tunnel + Access app Terraform wiring to Gate 2.
- **CTO Item T5 (2026-12-12):** 5-gate quantitative Go/No-Go scorecard with hard `FAIL -> PIVOT TO RESTATE` triggers (**G4a** marginal substrate COGS `>2.0%`, unmitigable fencing bypass, CLO `BLOCK`); cap Gate 1 verdict honestly at `CONDITIONAL PASS (Gate 1 contract-verified; live Cloudflare staging smoke required as Gate 2 entry precondition)`.
- **CLO Item L1 (2026-12-12):** `CONDITIONAL PASS` for Cloudflare DPA/GDPR at Gate 1 (zero live personal data; synthetic fixtures only; no pivot forced); append `PA-41` (`NOT LIVE — Gate 1 spike only`), Register Maintenance item 19, and Cloudflare Vendor Mapping update in `article-30-register.md`; update `compliance-posture.md` (preserving columns 1–4 verbatim for `lint-encryption-posture.py` parity, zero unescaped `|` in table cells, zero unbackticked `TBD`/`TODO` markers, plus new `#14038` Active Compliance Items row); keep `docs/legal/*` and Eleventy mirrors UNTOUCHED in Gate 1; zero `compliance/critical` issue.
- **CPO Plan Sign-Off (2026-12-12):** `APPROVED WITH CONDITIONS` (Product/UX Gate tier `NONE`, brand-survival threshold `single-user incident` confirmed, `#13980` soft freeze preserved, base-subscription `platform_compounding` + `$0` approval-wait cost verified, `ADR-344` stays `proposed`).

## Technical Approach

### Architecture

```mermaid
flowchart LR
  subgraph CF["Cloudflare Stack (Gate 1 Contract Harness; Staging Target = Soleur Acct 66d4f93f)"]
    W["FactoryOrchestratorWorker\n(Pinned Origin + streaming readCapped + /health)"]
    WF["FactoryRunWorkflow\n(jurisdiction: eu)\nstep.waitForEvent + timeout catch -> RunStateRepository"]
    DO["MainGuardDO\n(jurisdiction: eu, 1-row SQLite, hibernating)\nAuth inside DO + fencingToken + guardEpoch + repair_lane"]
    Q["Cloudflare Queues\n(jurisdiction: eu, <=64 KB)\ncompound_event + forensics_batch + DLQ"]
    R2["Cloudflare R2\n(jurisdiction: eu)\nRetention-prefix ArtifactStore + 30d/90d TTL"]
  end

  subgraph HZ["Hetzner EU Worker (In-Process Fetcher in Gate 1; Dedicated Tunnel in Gate 2)"]
    T["CF Access + 9-field HMAC\nAsync Dispatch Endpoint\n(HTTP 202 <30s; redirect:error)"]
    R["Stage Runner\n(bwrap + keyward)\nPre-LLM Redaction Hop"]
  end

  subgraph GH["GitHub Merge Service (DIP via RepositoryCoordinator)"]
    MS["MergeService\n(Tier 1 Merge Queue + Last-Check Latch\nTier 2 Direct Merge w/ /rules/branches preflight)"]
    MG["GitHub merge_group\nmain-guard-admission Check Run\n+ dequeuePullRequest"]
  end

  W -->|"create / sendEvent (after inbox dedup + epoch===)"| WF
  WF -->|"POST /dispatch (CF-Access + HMAC + Soleur-Op-Key)"| T
  T -->|"HTTP 202 (or closed non-202 taxonomy)"| WF
  T --> R
  R -->|"POST /v1/callbacks/stage (HMAC + ts + nonce + epoch===)"| W
  R -->|"Pre-redacted evidence (<=256 KB)"| R2
  WF -->|"Enqueue <=64 KB pointer"| Q
  Q -->|"Per-msg ack/retry; $0 novelty gate; batch"| R2
  MS <-->|"Authenticated local <5ms DO RPC (zero fetch inside DO)"| DO
  MS -->|"Check Run / enqueue / dequeue"| MG
```

### Files to Create (19 files)

| # | File | Purpose |
|---|---|---|
| 1 | `apps/factory-orchestrator/README.md` | Package overview, scripts, env var contract (names only), Gate 1 contract-vs-live honesty boundary, R2 retention-class-first lifecycle prefix layout, and Terraform v5 (`cloudflare ~> 5.30`) staging blueprint (prose/HCL reference — NO `.tf` under `apps/` in Gate 1 per CTO T1). |
| 2 | `apps/factory-orchestrator/worker/package.json` | `"type": "module"`, `"private": true`, zero `dependencies`/`devDependencies` (mirroring `apps/keyward/worker/package.json`), `"exports": { ".": "./src/index.ts" }`, `"scripts": { "test": "bun test --preload ./test/no-network.ts", "probe:health": "node scripts/probe-health.ts" }`. |
| 3 | `apps/factory-orchestrator/worker/tsconfig.json` | Strict zero-dep `workerd` config (`include: ["src"]`, `target: "es2024"`, `lib: ["es2024", "webworker"]`, `module: "nodenext"`, `types: []`, `strict`, `noUncheckedIndexedAccess`, `exactOptionalPropertyTypes`, `noImplicitOverride`, `noImplicitReturns`, `noFallthroughCasesInSwitch`, `verbatimModuleSyntax`, `erasableSyntaxOnly`, `allowImportingTsExtensions`, `noEmit`). |
| 4 | `apps/factory-orchestrator/worker/src/contracts.ts` | Pure provider-agnostic domain contracts & ports from `ADR-344` (`Stage`, `RunStatus`, `ShipSubstate`, `HealthSignal`, `RepoGuardState`, `RollbackClass`, `AuthorizationLane`, `RunState`, `RunExecutionOwnership`, `ArtifactManifest`, `OrchestratorProvider`, `OrchestratorFactory`, `RepositoryCoordinator`, `ArtifactStore`, `RunStateRepository`, `CompoundingQueue` — ZERO Cloudflare runtime types), strict `SEGMENT_ID_RE = /^[a-z0-9][a-z0-9_-]{0,63}$/`, `CONTROL_OR_SEP_RE = /[\x00-\x1f\x7f\u2028\u2029]/` (`cq-regex-unicode-separators-escape-only`), `unknown` boundary parsers, and closed-allowlist object-rebuilding `assertMinimalOrchestratorPayload()` (Invariant 8 + `<=64 KB` cap + prototype-pollution/unknown-key refusal + defense-in-depth secret/PII scan). |
| 5 | `apps/factory-orchestrator/worker/src/workflow.ts` | Ask #1 cohesive module: (a) prefix-free bijective Cloudflare event codec (`_` -> `__`, `-` -> `_-`, `.` -> `-`, `<=100` chars, `^[a-zA-Z0-9_][a-zA-Z0-9-_]*$`, preserving `"stage.completed"` -> `"stage-completed"` and `"approval.spec.approved"` -> `"approval-spec-approved"`); (b) 9-field directional canonical HMAC-SHA256 signer/verifier via Web Crypto `crypto.subtle.verify`, raw-byte SHA-256, `±300s` timestamp skew, bounded nonce replay store, `redirect: "error"`, `30s` client timeout, closed `DispatchOutcome` non-202 taxonomy (`200`/`401`/`403`/`409`/`429`/`502`/`503`/`504`/`524` + reconcile-by-`Soleur-Op-Key`); (c) `FactoryRunWorkflow`, `CloudflareOrchestratorAdapter` (`implements OrchestratorProvider`), and `CloudflareOrchestratorFactory` (`implements OrchestratorFactory`) with step-name memoization (`"wait-stage-completion"` on attempt 1, suffixed on retries), narrowed `isWaitForEventTimeoutError` catch -> `RunStateRepository` OCC transition to `status: "timed_out"` (`ttl_exceeded`), `cancelRun` distinction, and payload `(stage, stageAttempt, executionEpoch, opKey)` verification. |
| 6 | `apps/factory-orchestrator/worker/src/main-guard-do.ts` | Ask #2a: `MainGuardDO` (`env.MAIN_GUARD.jurisdiction("eu")`) + `CloudflareMainGuardCoordinator` (`implements RepositoryCoordinator`): verifies internal HMAC (`soleur-factory/v1/main-guard`) **inside `MainGuardDO.fetch()`**, single-row `repo_guard_state` schema (zero secondary indexes, zero outbound `fetch()`), unchanged-heartbeat no-op suppression within 75% TTL, atomic `storage.transaction` for monotonic `fencingToken` + `guardEpoch` (both bumped on `tripAndon`), lazy on-read 3-signal SHA+TTL freshness (`degraded`/`unknown`, `<=now`, future skew `>60s`, `ttl<=0`, `deployedSha` lag), signed `repair_lane` attestation + expired repair takeover, `clearAndon` unpause gate, and hibernation-safe design (zero alarms/intervals/WebSockets). |
| 7 | `apps/factory-orchestrator/worker/src/merge-service.ts` | Ask #2b: Sole Soleur-controlled `MergeService` (DIP: accepts provider-agnostic `RepositoryCoordinator`, zero Cloudflare types): **Tier 1** GitHub Merge Queue (`enqueuePullRequest`, `main-guard-admission` Check Run bound to `${mergeGroupSha}:${baseSha}:${prHeadSha}:${policyVersion}:${guardEpoch}:${fencingToken}`, advisory-safe last-check latch checking declared `requiredContexts` then re-verifying `RepositoryCoordinator` live right before posting `success`, active `handleAndonTrip()` sweeping ALL queued non-repair PRs while preserving `activeRepairLease` PR, structured `AndonReconciliationVerdict` handling `LOCKED`-window merges + transient 5xx + conflict ejections); **Tier 2** serialized direct-merge (`expectedHeadOid === reviewPassedSha`) with fail-closed effective `/rules/branches/{branch}` `merge_queue` preflight refusal, Tier 2 serialized-MQ fallback requiring `maxEntriesToBuild === 1 && maxEntriesToMerge === 1` + valid `ADR-309` `deployment` approval, and `RollbackClass` check refusing auto-revert unless `safe_auto_revert`. |
| 8 | `apps/factory-orchestrator/worker/src/compounding-pipeline.ts` | Ask #3: `CloudflareR2ArtifactStore` (`implements ArtifactStore`) + `CloudflareCompoundingQueue` (`implements CompoundingQueue`) + EU queue batch consumer: retention-class-first keys (`v1/forensic-transcripts/${tenantId}/${projectId}/${runId}/${artifactId}.json` -> 30d; `v1/structured-evidence/${tenantId}/...` -> 90d; `v1/stage-manifests/${tenantId}/...` -> 90d), strict `SEGMENT_ID_RE` + cross-tenant read guard, linear-time ReDoS-safe pre-LLM redaction (`<=256 KB` cap, zero `/g`+`.test()`, covering Anthropic/OpenAI/GitHub `bc_ok`/AWS `AKIA\|ASIA`/Stripe/Doppler/Supabase/PEM/`AGE-SECRET-KEY-1`/JWT/headers/URLs/linear `@` email/IPv6-before-IPv4, closed-vocabulary refusal telemetry never echoing secret text), `$0` deterministic novelty gate + monthly compounding budget degrade to batch, per-message `ack`/`retry` + DLQ + `<=64 KB` queue envelope cap, paginated trailing-`/` Art. 17 `purgeTenantArtifacts()` with post-purge empty check, and erased-tenant tombstone refusing queue resurrection. |
| 9 | `apps/factory-orchestrator/worker/src/metered-cogs.ts` | Ask #4: Pure deterministic worst-case 3-retry Cloudflare metered COGS calculator (`CLOUDFLARE_PRICING_2027` `as const`: Workflows steps/shared 10M req/30M CPU-ms/7d state, DO SQLite **`5 GB` / `$0.20/GB-mo` + `25B` rowsRead + `50M` rowsWritten + `400k` GB-s**, Queues `64 KB` chunks `chunks*(3+r)` + `128 KB` hard limit, R2 `$0.0185/GB-mo` + 90d `3x` steady-state multiplier + Class A/B + `$0` deletes, `$5/mo` Workers Paid base, `platform_compounding` base-subscription inclusion, `$0` `waiting_approval` cost), emitting **G4a** (unsubsidized marginal `<=2.0%` at all `N>=1`), **G4b** (amortized blended across `N ∈ {1,5,6,10,20,50}`, `baseFeeBreakEvenTenants`, Restate `~$32.85/mo` comparison), and hibernation (`gbSecondsPerDoPerMonth > 10_000`) + Queue `>64 KB` / `>128 KB` trap flags. |
| 10 | `apps/factory-orchestrator/worker/src/index.ts` | Worker `export default { fetch, queue }`, named exports `FactoryRunWorkflow` & `MainGuardDO`, pinned `WORKER_ORIGIN` check (`404`), flat `switch (url.pathname)` routing (`/health`, `/v1/callbacks/stage`, `/v1/main-guard/*`), streaming `readCapped()` (`64 KB` callback / `16 KB` main-guard), strict auth-before-lookup order, callback idempotency inbox + `409 run_already_terminal` on terminal runs, and allowlisted Sentry-compatible structured error telemetry (`cq-silent-fallback-must-mirror-to-sentry`). |
| 11 | `apps/factory-orchestrator/worker/scripts/probe-health.ts` | Fast (`~60–90ms`), read-only, zero-network Node-erasable TS CLI discoverability probe (`node apps/factory-orchestrator/worker/scripts/probe-health.ts`): installs `no-network` guard, invokes real `worker.fetch(new Request("https://local.invalid/health"))`, asserts HTTP `200` + `status === "ok"`, prints `{"status":"ok","surface":"factory-orchestrator-gate1","mode":"contract-harness"}`, exits `0` (or `1` on failure). |
| 12 | `apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts` | Opt-in `--live` Cloudflare staging smoke harness (`if (import.meta.main)` guard) + exported `assertStagingSmokeSafe()`: strict **positive allowlist** (`66d4f93f7397f196544e9fe84c3557c2` account + `https://dispatch-staging.soleur.ai`, trailing-dot/case normalized, `redirect: "error"`, specific refusal codes for Keyward `ef4cdddb...`, legacy `4d5ba6f0...`, and prod hosts `deploy/ssh/registry/app/deploy-bridge.soleur.ai`). |
| 13 | `apps/factory-orchestrator/worker/test/no-network.ts` | Cast-free self-installing idempotent `fetch` egress guard (module-scoped `installedGuard` reference + `preconnect` stub; imported on line 1 of `helpers.ts` and every `*.test.ts` so repo-root `bun test` stays guarded even without `bunfig.toml`). |
| 14 | `apps/factory-orchestrator/worker/test/helpers.ts` | Deterministic in-memory Cloudflare runtime harness: `MemStorage` (`transaction`, `holdTransactions(n)`, `failTx`, `alarmCalls` spy), injected `Clock` (zero real sleeps), `FakeWorkflowRuntime` (CF event regex, FIFO early-callback buffer, step-name memoization, timeout throw, `cancelRun`, `jurisdiction("eu")` spy), `FakeMainGuardNamespace` (rejecting bare `idFromName` and `id.jurisdiction !== "eu"`), `FakeQueue` (EU spy, per-message `ack`/`retry`, DLQ, `64 KB`/`128 KB` checks), `FakeR2Bucket` (EU spy, `pageSize` pagination, lifecycle TTL evaluator), in-process `Fetcher` `FakeTunnelOrigin` (HTTP 202 + non-202/524 fault injection), `FakeGitHubMergeQueue` (`merge_group`, advisory checks, `LOCKED` race, `dequeuePullRequest`, `/rules/branches` preflight), and 4 shared harness factories. |
| 15 | `apps/factory-orchestrator/worker/test/workflow-tunnel.test.ts` | Ask #1 unit/integration/seeded property tests (<=500 iterations, cached `CryptoKey`s, dynamically synthesized tokens per `cq-test-fixtures-synthesized-only`) + `Guard G3` (`G3-M1..G3-M4`) & `Guard G4` (`G4-M1..G4-M5`, including static check that every `*.test.ts` imports `no-network.ts`) mutation blocks. |
| 16 | `apps/factory-orchestrator/worker/test/main-guard-merge.test.ts` | Ask #2 unit/integration tests (including concurrent `holdTransactions(2)` lease race, `MainGuardDO` internal auth, `alarmCalls === 0` hibernation spy, mixed `[normal, repair, normal]` Andon dequeue, `clearAndon`, `LOCKED`-window reconciliation, Tier 2 serialized-MQ checks) + `Guard G2` (`G2-M1..G2-M7`) mutation block. |
| 17 | `apps/factory-orchestrator/worker/test/compounding-r2.test.ts` | Ask #3 unit/integration tests (retention-class-first 30d/90d TTL, `tenant-1` vs `tenant-10` prefix-collision isolation, `pageSize=2` multi-page Art. 17 purge, erased-tenant resurrection refusal, per-message `ack`/`retry` + DLQ, `$0` novelty gate + monthly cap degrade, ReDoS-safe email/credential redaction, zero secret-echo in telemetry) + `Guard G1` (`G1-M1..G1-M5`) mutation block. |
| 18 | `apps/factory-orchestrator/worker/test/metered-cogs.test.ts` | Ask #4 unit + seeded property tests (importing `./no-network.ts`): G4a unsubsidized marginal `<=2.0%` across all tiers, G4b amortized table across `N ∈ {1,5,6,10,20,50}` (`baseFeeBreakEvenTenants=6` Pro / `1` Seg B), DO SQLite `5 GB`/`rowsRead`/`rowsWritten`, R2 90d `3x` steady-state, `$0` `waiting_approval` delta, DO hibernation trap (`K=1,2,10,20`), and Queue `>64 KB` / `>128 KB` traps. |
| 19 | `knowledge-base/engineering/audits/2026-12-12-adr-344-gate1-cf-strangler-spike-report.md` | Gate 1 Feasibility & Go/No-Go Report (deliberately outside `knowledge-base/legal/audits/` so `lint-legal-registers.sh` Art. 33 scan does not misfire) recording `G1–G5` results, `LOCKED`-window residual analysis, G4a/G4b COGS tables, CLO/DPA summary (`PA-41`) + `gdpr-gate` findings, honest `contract-verified locally; live Cloudflare runtime unverified` ledger, and `CONDITIONAL PASS` decision with Gate 2 preconditions. |

*(Exact file count: **19 created files + 4 edited files = 23 planned files**, cleanly under the 25-file Split Assessment threshold.)*

### Files to Edit (4 files)

| # | File | Change |
|---|---|---|
| 1 | `scripts/test-all.sh` | Single-line `registration-only` addition in `want_bun` directly below `  run_suite "apps/keyward/worker" bun test apps/keyward/worker/` (exact 2 leading spaces, zero deletions): `  run_suite "apps/factory-orchestrator/worker" bun test apps/factory-orchestrator/worker/`. |
| 2 | `scripts/lib/test-affected-paths.sh` | Contiguous G3 block appended directly after the final `)` at EOF: `AFFECTED_APPS_FACTORY_ORCHESTRATOR_WORKER_PATHS=(` with 2-space indented `"apps/factory-orchestrator/"` (trailing `/`) and `"scripts/lib/test-affected-paths.sh"` (self-inclusion). |
| 3 | `knowledge-base/legal/article-30-register.md` | Append CLO-drafted **Processing Activity 41 (`PA-41`, `NOT LIVE — Gate 1 spike only`)**, append `PA-41` to the **Cloudflare Inc** row in `## Vendor / Sub-Processor Mapping`, and append **Register Maintenance item 19** (conditioned on merge of PR `#14050`; zero unbackticked `TBD`/`TODO`/`XXX`/`FIXME`). |
| 4 | `knowledge-base/legal/compliance-posture.md` | Update `last_updated: 2026-12-12`, prepend CLO-drafted merge-conditioned HTML audit comment, append 2026-12-12 Gate 1 scope & caveats to columns 5–6 of the `Cloudflare Inc` row in `## Vendor DPA Status` (preserving columns 1–4 verbatim for `lint-encryption-posture.py` parity; zero unescaped `|` characters in cells; zero unbackticked `TBD`/`TODO`), and append one posture-derived `OPEN` row in `## Active Compliance Items` for `#14038`. |

### Implementation Phases

#### Phase 1: Package Scaffold, Pure Domain Contracts, Registration & TDD RED Foundation
- Create `apps/factory-orchestrator/worker/{package.json,tsconfig.json}`, `src/contracts.ts`, `test/no-network.ts`, and `test/helpers.ts` (including injected `Clock`, `MemStorage` with `holdTransactions`/`failTx`/`alarmCalls`, in-process `Fetcher` fakes, and 4 harness factories).
- Register `apps/factory-orchestrator/worker` in `scripts/test-all.sh` (exact 2-space indent below `apps/keyward/worker`) and `scripts/lib/test-affected-paths.sh` (`AFFECTED_APPS_FACTORY_ORCHESTRATOR_WORKER_PATHS`). Verify immediately: `bash scripts/test-all.sh --print-selection` reports `AFFECTED_RUNNER_IN_SCOPE reason=registration-only` and `fallback=none`, and `bash scripts/lint-orphan-test-suites.sh` exits 0.
- Write failing RED test suites (`cq-write-failing-tests-before`) across all 4 test files (`workflow-tunnel.test.ts`, `main-guard-merge.test.ts`, `compounding-r2.test.ts`, `metered-cogs.test.ts`) including `G1-M*`..`G4-M*` mutation rows and dynamically synthesized secret fixtures (`cq-test-fixtures-synthesized-only`).
- **Estimated effort:** 2–3 hours.

#### Phase 2: Async Tunnel Dispatch & Cloudflare Workflows Event Adapter (Gate 1 Ask #1)
- Implement `apps/factory-orchestrator/worker/src/workflow.ts`:
  - Prefix-free bijective codec (`_` -> `__`, `-` -> `_-`, `.` -> `-`, `<=100` chars, `^[a-zA-Z0-9_][a-zA-Z0-9-_]*$`).
  - Directional 9-field canonical Web Crypto HMAC-SHA256 signer/verifier (`crypto.subtle.verify`), raw-byte SHA-256, `±300s` skew window, bounded nonce store, `redirect: "error"`, `30s` dispatch timeout, closed non-202 `DispatchOutcome` taxonomy (`200`/`401`/`403`/`409`/`429`/`502`/`503`/`504`/`524` + reconcile-by-`Soleur-Op-Key`).
  - `FactoryRunWorkflow`, `CloudflareOrchestratorAdapter`, and `CloudflareOrchestratorFactory` with early-callback FIFO buffering, step-name memoization (`"wait-stage-completion"` on attempt 1), duplicate-callback inbox dedup, payload `(stage, stageAttempt, executionEpoch, opKey)` verification, narrowed `isWaitForEventTimeoutError` catch committing `status: "timed_out"` via `RunStateRepository` OCC, and `cancelRun` distinction.
- Drive `workflow-tunnel.test.ts` (including `G3` & `G4` mutations) RED → GREEN.
- **Estimated effort:** 3–4 hours.

#### Phase 3: `MainGuardDO` (EU) Fencing & GitHub `merge_group` Merge Service (Gate 1 Ask #2)
- Implement `apps/factory-orchestrator/worker/src/main-guard-do.ts` and `apps/factory-orchestrator/worker/src/merge-service.ts`:
  - `MainGuardDO`: internal HMAC auth inside `MainGuardDO.fetch()`, `env.MAIN_GUARD.jurisdiction("eu")`, 1-row `repo_guard_state` schema, zero outbound `fetch()`, unchanged-heartbeat no-op suppression within 75% TTL, atomic `storage.transaction` bumping monotonic `fencingToken` + `guardEpoch` on `tripAndon`, lazy on-read 3-signal SHA+TTL freshness (`alarmCalls === 0`), signed `repair_lane` attestation + expired repair takeover, and `clearAndon` unpause gate.
  - `MergeService` (DIP over `RepositoryCoordinator`): Tier 1 advisory-safe last-check latch + live DO re-verification right before posting `success` + mixed `[normal, repair, normal]` `handleAndonTrip()` dequeue + `AndonReconciliationVerdict` (`LOCKED`-window merge -> post-merge remediation, conflict ejection -> `rebase_required`, transient 5xx -> retryable); Tier 2 direct-merge with fail-closed effective `/rules/branches/{branch}` `merge_queue` preflight refusal, serialized-MQ fallback checking `maxEntriesToBuild === 1 && maxEntriesToMerge === 1` + valid `ADR-309` `deployment` approval, and `RollbackClass` check refusing auto-revert unless `safe_auto_revert`.
- Drive `main-guard-merge.test.ts` (including concurrent `holdTransactions(2)` race and `G2` mutations) RED → GREEN.
- **Estimated effort:** 3–4 hours.

#### Phase 4: Queues (EU) + R2 (EU) Async Compounding Pipeline, Worker Entry & Probes (Gate 1 Ask #3)
- Implement `apps/factory-orchestrator/worker/src/compounding-pipeline.ts`, `src/index.ts`, `scripts/probe-health.ts`, and `scripts/live-staging-smoke.ts`:
  - Retention-class-first R2 keys (`v1/forensic-transcripts/${tenantId}/...` 30d; `v1/structured-evidence/${tenantId}/...` 90d), strict `SEGMENT_ID_RE`, linear-time ReDoS-safe pre-LLM redaction (`<=256 KB` cap, closed-vocabulary refusal telemetry), `$0` novelty gate + monthly cap degrade, per-message `ack`/`retry` + DLQ + `<=64 KB` queue cap, paginated trailing-`/` Art. 17 purge + erased-tenant write tombstones.
  - Worker `index.ts`: pinned `WORKER_ORIGIN`, streaming `readCapped()`, strict auth-before-lookup order, callback dedup + `409 run_already_terminal`, and Sentry-compatible structured error telemetry.
  - Node-erasable `scripts/probe-health.ts` (`node apps/factory-orchestrator/worker/scripts/probe-health.ts` -> `<100ms`, prints `"status":"ok"`) and positive-allowlist `scripts/live-staging-smoke.ts` (`if (import.meta.main)`).
- Drive `compounding-r2.test.ts` (including `G1` mutations) RED → GREEN and verify `tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json` exits 0.
- **Estimated effort:** 3–4 hours.

#### Phase 5: Worst-Case 3-Retry Metered Cost Model, Legal/DPA PA-41 & Gate 1 Report (Gate 1 Asks #4 & #5)
- Implement `apps/factory-orchestrator/worker/src/metered-cogs.ts` using exact 2026/2027 published pricing (DO SQLite `5 GB`/`$0.20`, `25B` rowsRead, `50M` rowsWritten; R2 `$0.0185/GB-mo` + 90d `3x` steady-state; Queues `chunks*(3+r)` + `128 KB` limit; G4a marginal `<=2.0%` + G4b amortized table across `N ∈ {1,5,6,10,20,50}` + hibernation trap `gbSecondsPerDoPerMonth > 10_000`) and drive `metered-cogs.test.ts` RED → GREEN.
- Apply exact CLO-drafted updates to `knowledge-base/legal/article-30-register.md` (`PA-41`, Cloudflare Vendor Mapping, Register Maintenance item 19) and `knowledge-base/legal/compliance-posture.md` (preserving columns 1–4 verbatim, zero unescaped `|`, zero unbackticked `TBD`/`TODO`). Verify `python3 scripts/lint-encryption-posture.py` and `bash scripts/lint-legal-registers.sh` exit 0, and `git diff origin/main -- docs/legal plugins/soleur/docs/pages/legal` is empty.
- Author `apps/factory-orchestrator/README.md` (including Terraform v5 `~> 5.30` staging blueprint with retention-class-first R2 lifecycle prefixes) and `knowledge-base/engineering/audits/2026-12-12-adr-344-gate1-cf-strangler-spike-report.md` (`G1–G5` scorecard, `LOCKED`-window analysis, G4a/G4b COGS tables, CLO/DPA + `gdpr-gate` summary, honest `CONDITIONAL PASS` verdict).
- Run `soleur:gdpr-gate` at work Phase 2 exit (`hr-gdpr-gate-on-regulated-data-surfaces`).
- **Estimated effort:** 2–3 hours.

## Alternative Approaches Considered

| Approach | Evaluation | Disposition |
|---|---|---|
| **Install `wrangler` + `@cloudflare/vitest-pool-workers` (`workerd`) in Gate 1** | Runs local `workerd` runtime, but pulls native binaries + npm lockfile churn into `dependency-review`/`vendor-pin-required` CI gates, violates `ADR-344 §2.4` ("do not introduce additional runtimes"), and still cannot verify live Cloudflare EU jurisdiction or Tunnel edge routing. | **Rejected (CTO T1).** Re-evaluate in Gate 2 only if live staging reveals recurring `workerd`-only serialization bugs. |
| **Purchase Cloudflare Workers Paid (`$5/mo`) & deploy live staging inside Gate 1 PR** | Tests real Cloudflare edge immediately, but blocks Gate 1 on `operator (money)` + `operator (production-mutating)` approvals and risks touching live `soleur-web-platform` tunnel. Reusing `Soleur Keyward` (`ef4cdddb`) is forbidden by Guard 3 (`ADR-341`). | **Deferred to Gate 2 entry precondition (CTO T1/T5 + COO).** Tracked as split operator rows `T1a`/`T1b` in `decision-challenges.md` and `Ref #14038`. |
| **Pivot immediately to 3-node Hetzner EU Restate without running Cloudflare Gate 1** | Eliminates US corporate importer Chapter V transfer, but forfeits managed HA, carries a `~$32.85/mo` fixed floor (6.6x Workers Paid `$5/mo`), and adds 3-node Raft ops + BSL 1.1 license review without evidence that Cloudflare fails any Gate 1 check. | **Rejected as premature (CTO T5 + CLO L1).** Retained as documented fallback behind pure domain ports in `contracts.ts` if Cloudflare fails any hard Gate 1/2 trigger. |
| **Drop GitHub Merge Queue everywhere; use serialized direct-merge only** | Eliminates the `LOCKED`-window race completely, but is rejected by GitHub on any branch with an active `merge_queue` ruleset (including `jikig-ai/soleur` `14145388`) and loses `merge_group` combined CI. | **Rejected (CTO T3).** Adopted two-tier policy instead (Tier 1 last-check latch + Tier 2 direct-merge with fail-closed `/rules/branches` preflight). |

## User-Brand Impact

- **If this lands broken, the user experiences:** A flawed Gate 1 feasibility verdict or broken fencing/redaction/event-normalization contract could admit Cloudflare Workflows into Gate 2/3 with an unmitigated merge-queue race (merging broken code onto Partner #1's `main`), silent workflow hangs on un-caught `waitForEvent` timeouts, runaway DO hibernation or SQLite write billing eroding Segment B margin, or unredacted secrets/PII reaching R2 `ArtifactStore`.
- **If this leaks, the user's data / workflow / money is exposed via:** Unredacted customer repository diffs, credentials, or PII leaking into Cloudflare Workflows/DO/Queues step payloads or un-TTL'd R2 objects (GDPR Art. 33 breach + Chapter V violation); cross-tenant R2 prefix collision (`tenant-1` purging `tenant-10`); stale zombie worker fencing tokens or forged `repair_lane` claims merging unreviewed code into customer `main`; or cross-account credential reuse compromising `Soleur Keyward` LUKS key custody.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Carried forward verbatim from `ADR-344` (`brand_survival_threshold: single-user incident`) and its brainstorm — a single split-brain merge breaking Partner #1's production branch, a single secret/PII leak into Cloudflare logs/R2, or an undisclosed DPA/Chapter V violation is brand-fatal for an AI CTO product selling trust to non-technical founders, so `none` and `aggregate pattern` are indefensible.

*(Per Plan Phase 2.6: `requires_cpo_signoff: true` is set in frontmatter; CPO plan-time sign-off obtained (`APPROVED WITH CONDITIONS` — see `## Domain Review`); `soleur:engineering:review:user-impact-reviewer` will be invoked automatically at review time.)*

## Observability

```yaml
liveness_signal:
  what: "FactoryOrchestratorWorker GET /health endpoint returning HTTP 200 JSON {\"status\":\"ok\",\"surface\":\"factory-orchestrator-gate1\",\"mode\":\"contract-harness\"} (and live-staging mode once deployed in Gate 2)"
  cadence: "per-invocation during Gate 1 contract harness & preflight probe (60s external Sentry/Better Stack monitor deferred to Gate 2 live staging; Better Stack uptime quota is currently 10/10)"
  alert_target: "CI test-bun shard failure & Sentry project web-platform (via OTLP drain / Sentry envelope at Gate 2 live staging)"
  configured_in: "apps/factory-orchestrator/worker/src/index.ts (GET /health) and apps/factory-orchestrator/worker/scripts/probe-health.ts"

error_reporting:
  destination: "Structured JSON error events on Worker telemetry sink (Sentry envelope format matching apps/keyward/worker/src/telemetry.js, zero secrets/PII, cq-silent-fallback-must-mirror-to-sentry); CI test-bun shard stdout/stderr in Gate 1"
  fail_loud: "Non-2xx HTTP status (400/401/403/404/405/409/413/422/503) with closed-vocabulary error reason code (invalid_signature, timestamp_out_of_window, nonce_replay, payload_too_large, stale_execution_epoch, run_already_terminal, stale_fencing_token, repair_lane_unauthorized, merge_queue_direct_merge_refused, unredacted_payload_refused) and structured log event"

failure_modes:
  - mode: "Cloudflare Workflows waitForEvent timeout or unhandled event-type validation error"
    detection: "In-surface Workflow catch block (narrowed via isWaitForEventTimeoutError) emits structured event {event:'workflow_timed_out', runId, stage, normalizedEventType} and commits status='timed_out' via RunStateRepository"
    alert_route: "CI failure in Gate 1; Sentry issue + Persistent AI CTO escalation in Gate 2/3"
  - mode: "Stale fencingToken, forged repair_lane claim, or MainGuardDO Andon trip mid-merge-queue"
    detection: "In-surface MainGuardDO emits {event:'fencing_rejected'|'repair_lane_unauthorized'|'andon_tripped', repoId, presentedToken, currentToken, guardEpoch} and MergeService records AndonReconciliationVerdict"
    alert_route: "CI failure in Gate 1; Sentry alert + P1 Main Guard escalation in Gate 2/3"
  - mode: "Unredacted secret/PII reaching orchestrator payload or R2 ArtifactStore"
    detection: "In-surface assertMinimalOrchestratorPayload & redactAndAssertArtifactPayload fail closed before write and emit {event:'redaction_refusal', surface, patternClass} (never echoing matched secret text)"
    alert_route: "CI failure in Gate 1; Sentry P0 security alert in Gate 2/3"
  - mode: "MainGuardDO hibernation breach (>10k GB-s/DO/mo) or worst-case 3-retry marginal substrate COGS >2.0% of revenue"
    detection: "Cost calculator emits explicit gate verdict {gate:'G4a', pass:false, marginalSubstrateCogsPct, hibernationBreach:true}"
    alert_route: "CI failure + Gate 1 FAIL -> Restate pivot trigger"

logs:
  where: "CI bun test logs in Gate 1; Cloudflare Workers Logs (invocation_logs: false so request bodies are never logged, mirroring apps/keyward/infra/worker.tf) exported via OTLP drain to Better Stack / Sentry in Gate 2/3"
  retention: "GitHub Actions 90-day CI log retention in Gate 1; Better Stack 90-day log retention in Gate 2/3"

discoverability_test:
  command: "node apps/factory-orchestrator/worker/scripts/probe-health.ts"
  expected_output: "\"status\":\"ok\""
```

## Encryption Posture

*(Gate 1 provisions ZERO live cloud stores or `.tf` resources — all runtime verification runs in-memory on synthetic fixtures. Because this plan specifies persistent store architectures and cross-component connections for the Gate 1 design contract and Gate 2 staging blueprint, the target posture is declared explicitly below per ADR-140 / Plan Phase 2.11 without boilerplate; real Terraform resource ledgering in `scripts/encryption-posture-ledger.json` lands atomically with the Gate 2 Terraform v5 root.)*

```yaml
at_rest:
  - store: "cloudflare_r2_bucket.factory_artifact_store_eu (Gate 1 design contract / Gate 2 Terraform v5 resource — NOT provisioned in Gate 1)"
    mechanism: "provider-managed:Cloudflare-R2-SOC2-Type-II"
    evidence: "Cloudflare R2 AES-256-GCM server-side encryption (https://developers.cloudflare.com/r2/reference/data-security/) and AICPA SOC 2 Type II attestation (https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/, retrieved_on: 2026-12-12); matches existing cla_evidence ledger precedent in scripts/encryption-posture-ledger.json"
    defends_against: "Physical disk theft, RMA'd drive recovery, and raw storage-media reads inside Cloudflare EU R2 data centers"
    does_not_defend: "Compromised Cloudflare API/R2 credentials, Cloudflare Inc US corporate legal process under GDPR Chapter V, application-layer mis-scoping across tenants, or residual PII surviving pre-LLM redaction"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:not-provisioned-in-gate1-spike"
  - store: "MainGuardDO SQLite & Cloudflare Workflows EU instance state (Gate 1 design contract / Gate 2 Terraform v5 resource — NOT provisioned in Gate 1)"
    mechanism: "provider-managed:Cloudflare-DO-Workflows-SOC2-Type-II"
    evidence: "Cloudflare Durable Objects & Workflows encrypted at rest under Cloudflare AICPA SOC 2 Type II program (https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/, retrieved_on: 2026-12-12); payload minimized to closed-allowlist opaque IDs/SHAs/counters per apps/factory-orchestrator/worker/src/contracts.ts (Invariant 8)"
    defends_against: "Underlying host disk seizure or unauthenticated raw storage reads at Cloudflare EU data centers"
    does_not_defend: "Compromised Cloudflare Workers deploy token, Cloudflare Inc US corporate/control-plane access, or global Workflow configuration metadata outside EU storage"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:not-provisioned-in-gate1-spike"
  - store: "Cloudflare Queues EU (compound_event / forensics_batch — Gate 1 design contract / Gate 2 Terraform v5 resource — NOT provisioned in Gate 1)"
    mechanism: "provider-managed:Cloudflare-Queues-SOC2-Type-II"
    evidence: "Cloudflare Queues EU-jurisdiction storage encrypted at rest under Cloudflare AICPA SOC 2 Type II program (https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/, retrieved_on: 2026-12-12); message envelopes restricted to <=64 KB closed-allowlist pointers"
    defends_against: "Raw disk exposure of queued message buffers at Cloudflare EU data centers"
    does_not_defend: "Compromised Cloudflare account/binding access, US corporate importer access under Chapter V, or oversized/unredacted payloads if producer-side assertMinimalOrchestratorPayload is bypassed"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:not-provisioned-in-gate1-spike"
in_transit:
  - connection: "FactoryOrchestratorWorker -> Hetzner Worker Async Dispatch Endpoint (via Cloudflare Tunnel + Access in Gate 2; in-process Fetcher in Gate 1)"
    enforced_at: "apps/factory-orchestrator/worker/src/workflow.ts (dispatchStageOverTunnel: enforces https:// scheme outside explicit test-only allowLoopbackHttpForTest, redirect:'error', CF-Access-Client-Id/Secret headers, and directional 9-field Web Crypto HMAC-SHA256 signing)"
    tls: "HTTPS / TLS 1.2+ (Cloudflare edge & cloudflared QUIC/HTTP2 encrypted tunnel; TLS 1.3 preferred)"
    cert_verification: "on"
    does_not_defend: "Compromised CF Access service token + HMAC shared secret simultaneously, TLS termination visibility at Cloudflare edge, or compromised Hetzner host process"
    disclosed_as: "not-publicly-claimed"
  - connection: "Soleur MergeService -> GitHub GraphQL/REST API (main-guard-admission Check Run, enqueuePullRequest, dequeuePullRequest, /rules/branches)"
    enforced_at: "apps/factory-orchestrator/worker/src/merge-service.ts (Gate 1 defines DIP GitHubMergeQueuePort interface verified against FakeGitHubMergeQueue; Gate 2 HTTP client enforces https://api.github.com with GitHub App installation token auth — never PAT per hr-github-app-auth-not-pat)"
    tls: "HTTPS / TLS 1.2+ (TLS 1.3 negotiated by api.github.com)"
    cert_verification: "on"
    does_not_defend: "Compromised GitHub App installation private key or a GitHub-side merge finalized during the residual LOCKED window"
    disclosed_as: "not-publicly-claimed"
```

## Architecture Decision (ADR/C4)

### ADR

- **Governing ADR:** `ADR-344` (`knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`, currently `status: proposed`).
- **Gate 1 disposition:** Gate 1 executes the feasibility spike already mandated by `ADR-344 §2.3` and produces the Gate 1 Feasibility & Go/No-Go Report (`knowledge-base/engineering/audits/2026-12-12-adr-344-gate1-cf-strangler-spike-report.md`). Per `ADR-344 §2.3` and CPO condition #3, `ADR-344` MUST remain `status: proposed` until Gate 2's executable conformance suite and provisional DR verification pass; Gate 1 does NOT create a new ADR or flip `ADR-344` status.

### C4 Views

- **Completeness verification (all 3 `.c4` files read on 2026-12-12):** Inspected `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, and `spec.c4`, and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (`13/13 PASS`).
- **Actor / external system / container enumeration:**
  - *External human actors:* `founder` (already modeled in `model.c4` and included in `views.c4` context/containers; zero new human actors introduced by Gate 1).
  - *External systems / vendors:* `cloudflare`, `github`, `hetzner`, `sentry`, `betterstack`, `doppler` (all already modeled as `#external` in `model.c4` and included in `views.c4` context/containers; zero new vendors).
  - *Containers / data stores:* Gate 1 deploys ZERO live containers, tunnels, buckets, queues, or databases (`apps/factory-orchestrator/worker/` is an offline contract-tested spike package).
  - *Actor↔surface access relationships:* Unchanged in Gate 1 (zero UI routes, zero production traffic).
- **Verdict:** **No C4 impact in Gate 1** (backed by full read of `{model,views,spec}.c4`, actor/system enumeration above, and green `plugins/soleur/test/c4-count-parity.test.sh` `13/13 PASS`). Live Cloudflare Factory containers (`FactoryOrchestratorWorker`, `MainGuardDO`, `ArtifactStore R2 EU`) will be added to `model.c4` + `views.c4` + `model.likec4.json` when Gate 2/3 provisions them and promotes `ADR-344` to `accepted`.

## Guard Contract

### Guard 1 — Orchestrator Zero-Secret/PII Payload & Pre-Redaction Gate (ADR-344 Invariant 8 & §1.8)

**Property.** No unknown envelope field, raw secret, credential token, email address, or unredacted session blob can enter Cloudflare Workflows step state, Durable Object state, Queues messages, or R2 `ArtifactStore` writes.

**Assembly.** Every outbound payload write flows through two structural chokepoints: `assertMinimalOrchestratorPayload()` in `apps/factory-orchestrator/worker/src/contracts.ts` (closed-allowlist object-rebuilder invoked unconditionally inside `CloudflareOrchestratorAdapter`/`FactoryRunWorkflow`, `MainGuardDO`, and `CloudflareCompoundingQueue.enqueue` before every persistence/send call) and `redactAndAssertArtifactPayload()` in `apps/factory-orchestrator/worker/src/compounding-pipeline.ts` (the sole write path into `R2Bucket.put` for `ArtifactStore`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `G1-M1`: Inject dynamically synthesized secret tokens (`sk-ant-...`, rotated `ghs_<APPID>_<JWT>`, `AKIA`/`ASIA`, `dp.st.`, `AGE-SECRET-KEY-1`, PEM header) or email address or unknown extra key (`rawOutput`, `__proto__`) into a `Workflow` `sendEvent` payload or `Queue.send` envelope | RED (`unredacted_payload_refused` / `unknown_envelope_field_refused`, zero bytes written, zero secret chars echoed in telemetry) |
| 2 | `G1-M2`: Bypass `assertMinimalOrchestratorPayload()` on a second write path (`MainGuardDO` health update or `forensics_batch` queue send) after a compliant first write (`workflow.create`) | RED (guard quantifies over all 3 orchestrator surfaces: Workflows, DO, Queues) |
| 3 | `G1-M3`: Attempt to write an unredacted transcript directly through `writeArtifact()` with redaction skipped (`redacted: false`, credential/PII marker, or `>256 KB` payload) | RED (`unredacted_artifact_refused` / `artifact_too_large`, `R2.put` call count remains 0) |
| 4 | `G1-M4`: Inject a no-op guard (`() => ({ ok: true })`) via DI into the suite's malicious-fixture test | RED (meta-mutation proves the harness catches a disabled guard) |
| 5 | `G1-M5`: Submit a non-canonical compliant payload (opaque UUID `tenantId`, numeric retry/spend counters, valid retention-class-first `artifactManifest` R2 key, `<=64 KB`) | PASS (proves guard is not a hard-coded canonical diff stub) |

### Guard 2 — `MainGuardDO` Exact Monotonic Fencing, Authenticated RPC & Merge-Queue Tightness (ADR-344 §1.6 R21)

**Property.** No unauthenticated `MainGuardDO` mutation, merge enqueue, `main-guard-admission` Check Run `success`, forged `repair_lane` bypass, unsafe auto-revert, or Tier 2 direct merge on a `merge_queue`-enforced branch can succeed.

**Assembly.** Every repository lease mutation and merge admission decision flows through two structural chokepoints: `MainGuardDO.fetch()` in `apps/factory-orchestrator/worker/src/main-guard-do.ts` (reached exclusively via `env.MAIN_GUARD.jurisdiction("eu").idFromName(repoId)`, verifying internal HMAC inside the DO itself) and `MergeService` (`enqueueOrMerge()`, `evaluateAdmissionCheckRun()`, `handleAndonTrip()`) in `apps/factory-orchestrator/worker/src/merge-service.ts`, which holds the sole merge authority via `RepositoryCoordinator`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `G2-M1`: Present a stale `fencingToken` (`token = current - 1`, zombie worker after lease expiry) or unauthenticated `/v1/main-guard/*` request | RED (`stale_fencing_token` / `invalid_signature`, zero GitHub or DO state mutations) |
| 2 | `G2-M2`: Reorder `evaluateAdmissionCheckRun()` to post `conclusion: "success"` BEFORE verifying all sibling required `merge_group` checks are green AND re-verifying `RepositoryCoordinator` live (defeating the last-check latch) | RED (order-sensitive test observes `main-guard-admission` posted prematurely while sibling required check is `in_progress` or after Andon tripped) |
| 3 | `G2-M3`: Enqueue `[normal-1, repair-1, normal-2]` and trip `serviceHealth = "unhealthy"` mid-queue | RED unless BOTH `normal-1` and `normal-2` receive failing `main-guard-admission` checks and `dequeuePullRequest` calls while `repair-1` is preserved (catches stop-at-first-entry and repair-dequeue bugs) |
| 4 | `G2-M4`: Call Tier 2 direct `mergePullRequest` on a branch whose `/rules/branches/{branch}` response reports `merge_queue` active (or errors 500), OR attempt Tier 2 serialized-MQ with `maxEntriesToMerge > 1` or missing `ADR-309` `deployment` approval | RED (`merge_queue_direct_merge_refused` / `ruleset_preflight_unavailable` / `merge_queue_not_serialized_for_tier2` / `tier2_deployment_approval_required`, zero `mergePullRequest` calls) |
| 5 | `G2-M5`: Call `env.MAIN_GUARD.idFromName(repoId)` directly without `.jurisdiction("eu")` or with wrong jurisdiction (`"fedramp"`) | RED (`jurisdiction` spy asserts `bareIdFromName.length === 0` and every `get(id)` has `id.jurisdiction === "eu"`) |
| 6 | `G2-M6`: Submit a normal run claiming `lane: "repair"` without a signed `repair_lane` attestation / active repair lease while `normalMergesPaused === true`, OR request auto-revert on `rollbackClass: "forward_fix_only"` | RED (`repair_lane_unauthorized` / `unsafe_auto_revert_refused`, zero GitHub mutations) |
| 7 | `G2-M7`: Submit a non-canonical compliant `repair_lane` hotfix PR holding `activeRepairLease.fencingToken` + signed attestation while `normalMergesPaused === true` and `rollbackClass === "safe_auto_revert"` | PASS (proves repair lane does not deadlock behind normal Andon pause) |

### Guard 3 — Bijective Cloudflare Workflows Event-Type Normalization & Timeout Closure (ADR-344 §2.3)

**Property.** Every domain event name is normalized bijectively into Cloudflare Workflows' strict `^[a-zA-Z0-9_][a-zA-Z0-9-_]*$` (max 100 chars) alphabet with zero collisions while preserving `"stage.completed"` -> `"stage-completed"`, and every `step.waitForEvent` timeout exception (and ONLY timeout exceptions) is caught and transitions the run through `RunStateRepository` to `status: "timed_out"`.

**Assembly.** `normalizeWorkflowEventType()` / `denormalizeWorkflowEventType()` and the narrowed `isWaitForEventTimeoutError` `try/catch` boundary around `step.waitForEvent` in `apps/factory-orchestrator/worker/src/workflow.ts` (sole encoder/catcher used by `FactoryRunWorkflow` and `CloudflareOrchestratorAdapter`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `G3-M1`: Pass a dotted event name (`approval.spec.approved`) directly to `FakeWorkflowRuntime.waitForEvent` / `sendEvent` without normalization, or pass an event whose encoded length exceeds `100` chars | RED (`FakeWorkflowRuntime` / codec throws invalid event type / `event_type_too_long`) |
| 2 | `G3-M2`: Swap codec to naive `.replaceAll(".", "-")` and test colliding pairs (`a.b-c` vs `a-b.c`, `a.-b` vs `a-.b`, `a..b` vs `a-b`) | RED (collision test fails unless single-pass `_ -> __, - -> _-, . -> -` bijection is in place) |
| 3 | `G3-M3`: Remove the `try/catch` around `step.waitForEvent` on timeout OR broaden `catch` to swallow a non-timeout error (`DispatchError`) as `timed_out` | RED (timeout fails unhandled OR non-timeout error is misclassified as `timed_out` instead of rethrown/`failed`) |
| 4 | `G3-M4`: Pass two distinct non-canonical domain events (`approval.deployment.approved` and `ci.infra_fail`) plus `"stage.completed"` through normalize → wait/send → denormalize | PASS (exact round-trip, zero collision, `"stage.completed"` -> `"stage-completed"`, valid CF regex) |

### Guard 4 — Offline Test Network Isolation & Staging Smoke Positive Allowlist

**Property.** Gate 1 `bun test` (from worker dir OR repo root) executes with zero outbound network access, and the opt-in `--live` staging smoke script refuses execution unless explicitly armed with `--live`, allowlisted `Soleur` account `66d4f93f7397f196544e9fe84c3557c2`, and allowlisted `https://dispatch-staging.soleur.ai`.

**Assembly.** `apps/factory-orchestrator/worker/test/no-network.ts` (imported on line 1 of `helpers.ts` and every `worker/test/*.test.ts`, plus `--preload` in `package.json`) and `assertStagingSmokeSafe()` in `apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `G4-M1`: Issue an unmocked `fetch("https://api.cloudflare.com/...")` during `bun test` (including from repo root) or omit `./no-network.ts` import in a `worker/test/*.test.ts` file | RED (`no-network` throws immediately; static import check fails if any test file omits the guard) |
| 2 | `G4-M2`: Run `assertStagingSmokeSafe()` with `CF_ACCOUNT_ID=ef4cdddb9aae42cb52055c99a4e8b912` (or uppercase `EF4CDDDB...`, Keyward) or legacy `4d5ba6f096b2686fbdd404167dd4e125` or arbitrary unallowlisted account | RED (`keyward_account_forbidden` / `legacy_account_forbidden` / `account_not_in_staging_allowlist`) |
| 3 | `G4-M3`: Run `assertStagingSmokeSafe()` targeting `DEPLOY.SOLEUR.AI`, `deploy.soleur.ai.`, `ssh.soleur.ai`, `registry.soleur.ai`, `keyward.soleur-keyward.workers.dev`, `https://dispatch-staging.soleur.ai.evil.example`, `http://dispatch-staging.soleur.ai`, or missing `--live` | RED (`production_tunnel_forbidden` / `host_not_in_staging_allowlist` / `https_required` / `live_flag_required`) |
| 4 | `G4-M4`: Disable `assertStagingSmokeSafe()` in test harness or bypass `redirect: "error"` | RED (harness mutation check fails) |
| 5 | `G4-M5`: Invoke `assertStagingSmokeSafe()` with `--live`, `CF_ACCOUNT_ID=66d4f93f7397f196544e9fe84c3557c2`, and `https://dispatch-staging.soleur.ai` | PASS (admitted for authorized Gate 2 staging smoke) |

## Open Code-Review Overlap

- `scripts/test-all.sh`: `#7942` ("Two mutation batteries in `plugins/soleur/test/` are named `*.mutation.sh` and run in no gate") — **Acknowledge:** unrelated concern scoped to `plugins/soleur/test/*.mutation.sh`; our PR makes only a single-line `registration-only` addition for `apps/factory-orchestrator/worker` in `want_bun` and leaves `#7942` open.
- `apps/factory-orchestrator/**`, `knowledge-base/legal/article-30-register.md`, `knowledge-base/legal/compliance-posture.md`, `scripts/lib/test-affected-paths.sh`: **None.**

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14038] Verify Worker → Hetzner (`bwrap` + Go `apps/keyward`) async dispatch over mTLS/Cloudflare Tunnel (`ADR-331`) using API-valid `step.waitForEvent(\"wait-stage-completion\", { type: \"stage-completed\", timeout })` + `instance.sendEvent({ type: \"stage-completed\", payload })` (hyphenated event `type`, no dots `.`) and explicit timeout exception catch → `status: \"timed_out\"`." | Phase 2 (`workflow.ts`, `workflow-tunnel.test.ts`) + Gate 1 Report G1 | mapped |
| 2 | "[issue #14038] Verify `MainGuardDO` (`jurisdiction: \"eu\"`) exact `fencingToken` enforcement at the single Soleur-controlled merge service + GitHub `merge_group` required `main-guard-admission` Check Run tightness when Main Guard trips mid-queue (document residual race or fall back to serialized direct-merge control for high-risk repos)." | Phase 3 (`main-guard-do.ts`, `merge-service.ts`, `main-guard-merge.test.ts`) + Gate 1 Report G2 | mapped |
| 3 | "[issue #14038] Verify Cloudflare Queues (EU) + Cloudflare R2 (EU) async `compound_event` / `forensics_batch` pipeline with GDPR lifecycle TTL." | Phase 4 (`compounding-pipeline.ts`, `compounding-r2.test.ts`) + Gate 1 Report G3 | mapped |
| 4 | "[issue #14038] Model worst-case metered cost (Workflows steps + DO requests + Queues + R2) under 3-retry loops against Segment B's `<40%` COGS target." | Phase 5 (`src/metered-cogs.ts`, `metered-cogs.test.ts`) + Gate 1 Report G4 | mapped |
| 5 | "[issue #14038] Complete full-path CLO / GDPR & DPA check (`soleur:gdpr-gate`): confirm contractual DPA scope covers Workflows, Durable Objects, Queues, and R2, record Article 30 PA entry, and assess non-EU control-plane/metadata caveats. *(If Cloudflare fails Gate 1, evaluate 3-node Hetzner EU Restate behind `OrchestratorProvider`.)*" | Phase 5 (CLO L1 ruling, `gdpr-gate` advisory report, `article-30-register.md` PA-41 + item 19, `compliance-posture.md` updates, Gate 1 Report G5) | mapped |
| 6 | "[brief] Start #14038: run the 1–2 day Gate 1 Cloudflare Strangler feasibility spike defined in ADR-344 (knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md §2.3 & §4)" | Phases 1–5 + Gate 1 Feasibility & Go/No-Go Report (`2026-12-12-adr-344-gate1-cf-strangler-spike-report.md`); `Ref #14038` (Gates 2–3 stay open) | mapped |
| 7 | "[issue #14038] Gate 2 — Provider Selection & Conformance Qualification & Gate 3 — Production Customer Authorization" | — | descoped — justification: `#14038` is a three-gate tracking issue and the brief explicitly scopes this PR to Gate 1 only (`Ref #14038`, leaving `#14038` open for Gates 2 and 3). |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/factory-orchestrator/worker/src/{contracts,workflow}.ts` + `test/workflow-tunnel.test.ts` | Asks 1, 6 | asked |
| `apps/factory-orchestrator/worker/src/{main-guard-do,merge-service}.ts` + `test/main-guard-merge.test.ts` | Asks 2, 6 | asked |
| `apps/factory-orchestrator/worker/src/compounding-pipeline.ts` + `test/compounding-r2.test.ts` | Asks 3, 6 | asked |
| `apps/factory-orchestrator/worker/src/metered-cogs.ts` + `test/metered-cogs.test.ts` | Asks 4, 6 | asked |
| `knowledge-base/legal/{article-30-register,compliance-posture}.md` (PA-41 + Cloudflare DPA caveats) | Ask 5 | asked |
| `knowledge-base/engineering/audits/2026-12-12-adr-344-gate1-cf-strangler-spike-report.md` | Asks 1–6 | asked |
| `apps/factory-orchestrator/worker/{package.json,tsconfig.json,src/index.ts,test/helpers.ts,test/no-network.ts}` + `apps/factory-orchestrator/README.md` | — | inferred — justification: minimum package, strict `workerd` typecheck (`soleur:typescript-node`), offline test-isolation harness, and Terraform v5 blueprint docs required by CTO rulings T1/T2 to execute Gate 1 deterministically in CI without npm lockfile churn or unapplied `.tf` files. |
| `apps/factory-orchestrator/worker/scripts/probe-health.ts` | — | inferred — justification: required by `hr-observability-as-plan-quality-gate` and preflight Check 10 (`discoverability_test.command` must execute inside bubblewrap `PATH=/usr/local/bin:/usr/bin:/bin` in `<15s` with an allowlisted verb and literal output). |
| `apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts` | — | inferred — justification: required by CTO rulings T1/T5 and `ADR-166` to bridge `CONDITIONAL PASS` to live Cloudflare staging verification at Gate 2 entry while enforcing positive allowlist isolation from Keyward and production tunnel. |
| `scripts/test-all.sh` & `scripts/lib/test-affected-paths.sh` (`registration-only` entry) | — | inferred — justification: required by `scripts/lint-orphan-test-suites.sh` so new `apps/factory-orchestrator/worker/` tests run in CI (`test-bun` shard) without degrading `--affected` (`ADR-242` decision 20). |

### Split Assessment

- Subsystems touched: 3 — `apps/factory-orchestrator`, `knowledge-base`, `scripts`
- Planned files: 23 | Estimated changed lines: ~2,000
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — estimated changed lines (~2,000) exceed the advisory 800-line threshold (while subsystems touched `3 < 4` and planned files `23 <= 25` are both below thresholds). **Single-PR retention justification (Gate 1 atomic feasibility deliverable):** Gate 1 of `#14038` is a cohesive, self-contained 1–2 day feasibility spike whose Go/No-Go verdict report depends on all 5 asks passing together (`G1–G5`), touches ZERO production runtime paths (`apps/web-platform/` and `apps/*/infra/` are untouched), and keeps `scripts/` edits to a `registration-only` diff. Keeping all 23 files in PR `#14050` avoids artificial multi-PR split overhead with zero production blast radius.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (Async Tunnel Dispatch & Workflows Contract — G1):** `apps/factory-orchestrator/worker/src/{contracts,workflow,index}.ts` implements pure domain ports (`OrchestratorProvider`, `OrchestratorFactory`, `RunStateRepository`), prefix-free bijective event-type normalization (`_` -> `__`, `-` -> `_-`, `.` -> `-`, `<=100` chars, `^[a-zA-Z0-9_][a-zA-Z0-9-_]*$`, preserving `"stage.completed"` -> `"stage-completed"` and `"approval.spec.approved"` -> `"approval-spec-approved"`), `step.waitForEvent("wait-stage-completion", { type: "stage-completed", timeout })` (with early-callback FIFO buffering, step-name memoization, and duplicate-callback inbox dedup), `instance.sendEvent({ type: "stage-completed", payload })`, narrowed `isWaitForEventTimeoutError` catch transitioning via `RunStateRepository` to `status: "timed_out"` (`ttl_exceeded`), async HTTP `202 Accepted` dispatch (`30s` timeout, `redirect: "error"`, closed non-202 taxonomy including `403`/`524` + reconcile-by-`Soleur-Op-Key`), 9-field directional Web Crypto HMAC-SHA256 signing (`crypto.subtle.verify`, raw-byte SHA-256, `±300s` skew, bounded nonce store, streaming `readCapped()`, auth-before-lookup), exact `executionEpoch === currentExecutionEpoch`, and `409 run_already_terminal` on late callbacks; verified by `bun test apps/factory-orchestrator/worker/test/workflow-tunnel.test.ts`.
- [ ] **AC-2 (`MainGuardDO` EU Fencing & Merge-Queue Tightness — G2):** `apps/factory-orchestrator/worker/src/{main-guard-do,merge-service}.ts` pins `env.MAIN_GUARD.jurisdiction("eu")`, authenticates internal RPC **inside `MainGuardDO.fetch()`**, uses 1-row `repo_guard_state` SQLite schema with zero outbound `fetch()` + unchanged-heartbeat no-op suppression + lazy on-read 3-signal SHA+TTL freshness (`alarmCalls === 0`), enforces exact monotonic `fencingToken` + `guardEpoch` inside `storage.transaction`, implements signed non-deadlocking `repair_lane` + `RollbackClass` check + `clearAndon` unpause gate, implements Tier 1 advisory-safe last-check latch + live `RepositoryCoordinator` re-verification + mixed `[normal, repair, normal]` `handleAndonTrip()` dequeue + `AndonReconciliationVerdict` (`LOCKED`-window merge reconciliation), and enforces Tier 2 direct-merge fail-closed effective `/rules/branches/{branch}` `merge_queue` preflight refusal + serialized-MQ checks (`maxEntriesToBuild === 1 && maxEntriesToMerge === 1` + valid `ADR-309` `deployment` approval); verified by `bun test apps/factory-orchestrator/worker/test/main-guard-merge.test.ts`.
- [ ] **AC-3 (Queues EU + R2 EU Async Compounding & GDPR TTL — G3):** `apps/factory-orchestrator/worker/src/compounding-pipeline.ts` enforces EU jurisdiction bindings on Queues (per-message `ack`/`retry`, DLQ, `<=64 KB` envelope cap) and R2 (retention-class-first prefixes `v1/forensic-transcripts/${tenantId}/...` 30d & `v1/structured-evidence/${tenantId}/...` 90d), `$0` deterministic novelty gate + monthly compounding budget degrade, `forensics_batch` aggregation, strict `SEGMENT_ID_RE`, closed-allowlist object-rebuilding `assertMinimalOrchestratorPayload()`, linear-time ReDoS-safe pre-LLM redaction (`<=256 KB` cap, closed-vocabulary refusal telemetry never echoing secret text), paginated trailing-`/` Art. 17 `purgeTenantArtifacts()` (`tenant-1` leaves `tenant-10` untouched; `pageSize=2` multi-page verified), and erased-tenant write tombstones refusing queue resurrection; verified by `bun test apps/factory-orchestrator/worker/test/compounding-r2.test.ts`.
- [ ] **AC-4 (Worst-Case 3-Retry Metered Cost Model — G4):** `apps/factory-orchestrator/worker/src/metered-cogs.ts` computes worst-case 3-retry Cloudflare metered costs using verified 2026/2027 published pricing (Workflows steps + shared 10M req/30M CPU-ms pool + 7d state, DO SQLite `5 GB`/`$0.20/GB-mo` + `25B` rowsRead + `50M` rowsWritten + `400k` GB-s, Queues `chunks*(3+r)` + `128 KB` hard cap, R2 `$0.0185/GB-mo` + 90d `3x` steady-state + Class A/B, `$5/mo` Workers Paid base, `platform_compounding` base-subscription inclusion, `$0.00` `waiting_approval` delta), verifying **G4a** unsubsidized marginal substrate COGS `<= 2.0%` at all `N >= 1` across all tiers, reporting **G4b** amortized blended COGS across `N ∈ {1,5,6,10,20,50}` (`baseFeeBreakEvenTenants=6` Pro `$48` net / `N=1` Segment B `$499`/`$500`), and flagging DO hibernation (`gbSecondsPerDoPerMonth > 10_000`) & Queue `>64 KB`/`>128 KB` traps; verified by `bun test apps/factory-orchestrator/worker/test/metered-cogs.test.ts`.
- [ ] **AC-5 (CLO / GDPR / DPA & Article 30 PA-41 — G5):** `knowledge-base/legal/article-30-register.md` carries CLO-drafted `PA-41` (`NOT LIVE — Gate 1 spike only`), additive `Cloudflare Inc` Vendor Mapping update, and Register Maintenance item 19; `knowledge-base/legal/compliance-posture.md` carries the merge-conditioned 2026-12-12 audit comment, additive `Cloudflare Inc` columns 5–6 caveats (preserving columns 1–4 verbatim, zero unescaped `|`, zero unbackticked `TBD`/`TODO`), and `#14038` Active Compliance Items row; `docs/legal/*` and `plugins/soleur/docs/pages/legal/*` remain completely untouched (`git diff origin/main -- docs/legal plugins/soleur/docs/pages/legal` is empty).
- [ ] **AC-6 (Gate 1 Feasibility & Go/No-Go Report):** `knowledge-base/engineering/audits/2026-12-12-adr-344-gate1-cf-strangler-spike-report.md` records the 5-gate scorecard (`G1–G5`), `LOCKED`-window residual race analysis, G4a/G4b worst-case 3-retry COGS tables, CLO/DPA summary + `gdpr-gate` findings, honest `contract-verified locally; live Cloudflare runtime unverified` distinction (`ADR-166`), `CONDITIONAL PASS` verdict, and Gate 2 entry preconditions (`operator (money)` `$5/mo` Workers Paid on `Soleur` account + live staging smoke). `ADR-344` remains `status: proposed`.

### Non-Functional Requirements

- [ ] **NFR-011 (Automated Functional Testability) & Registration:** `apps/factory-orchestrator/worker` is registered in `scripts/test-all.sh` (`want_bun`, exact 2-space indent below `apps/keyward/worker`) and `scripts/lib/test-affected-paths.sh` (`AFFECTED_APPS_FACTORY_ORCHESTRATOR_WORKER_PATHS`) using the `registration-only` diff shape (`bash scripts/test-all.sh --print-selection` reports `AFFECTED_RUNNER_IN_SCOPE reason=registration-only` and `fallback=none`), `bun test apps/factory-orchestrator/worker/` runs in `<1.5s` offline from repo root with every `*.test.ts` guarded by `no-network.ts`, and `apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json` exits 0.
- [ ] **NFR-001 / Observability Discoverability:** `node apps/factory-orchestrator/worker/scripts/probe-health.ts` completes in `<200ms` under `/usr/bin/node` inside the read-only credential-free bubblewrap sandbox and prints stdout containing `"status":"ok"`.
- [ ] **NFR-026 / NFR-027 / Security & Isolation:** All Guard Contract mutation tests (`G1-M1..G1-M5`, `G2-M1..G2-M7`, `G3-M1..G3-M4`, `G4-M1..G4-M5`) pass; `live-staging-smoke.ts` enforces strict positive allowlist (`66d4f93f7397f196544e9fe84c3557c2` + `https://dispatch-staging.soleur.ai`, `redirect: "error"`); zero `.tf` files anywhere under `apps/factory-orchestrator/`; zero edits to `apps/web-platform/infra/tunnel.tf`, `knowledge-base/operations/expenses.md`, or `apps/keyward/`; all secret test fixtures synthesized dynamically (`cq-test-fixtures-synthesized-only`).
- [ ] **NFR Register Assessment:** Evaluated against `knowledge-base/engineering/architecture/nfr-register.md` — Gate 1 touches no live production containers (NFR-001, NFR-011, NFR-026, NFR-027, NFR-040 design contracts validated offline; NFR register status rows stay unchanged until Gate 2/3 live provisioning).

### Quality Gates

- [ ] `bun test apps/factory-orchestrator/worker/` exits 0 (`<1.5s`, zero network calls).
- [ ] `apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json` exits 0.
- [ ] `node apps/factory-orchestrator/worker/scripts/probe-health.ts` exits 0 and prints `"status":"ok"`.
- [ ] `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/lint-dual-lockfile.sh`, `bash scripts/lint-legal-registers.sh`, and `python3 scripts/lint-encryption-posture.py` all exit 0.
- [ ] `bash plugins/soleur/test/c4-count-parity.test.sh` exits 0 (`13/13 PASS`).
- [ ] `npx --no-install markdownlint` exits 0 on all new/edited markdown files.
- [ ] `Ref #14038` (never `Closes #14038`) used across plan, report, and PR body so `#14038` stays open for Gates 2 and 3.

## Domain Review

**Domains relevant:** Engineering (CTO), Legal (CLO), Product (CPO), Operations (COO)

### Engineering (CTO)

**Status:** reviewed (binding technical rulings T1–T5)
**Assessment:** Ruled T1–T5 after verifying `apps/keyward/worker` (`378/378` bun tests in `944ms`), `scripts/test-all.sh` (`registration-only` grammar), `scripts/lib/encryption_posture/infra.py` (R7 `.tf` scan), `apps/web-platform/infra/tunnel.tf` + `deploy-policy-gate.sh`, GitHub ruleset `14145388` (`merge_queue` direct-merge block), and `knowledge-base/finance/cost-model.md` (`$49/mo` floor). Selected zero-dep `apps/factory-orchestrator/worker/` Bun contract harness, two-tier merge admission (Tier 1 last-check latch + Tier 2 direct-merge with fail-closed `merge_queue` preflight), zero edits to `tunnel.tf`, and 5-gate `CONDITIONAL PASS` Go/No-Go bar capping Gate 1 honestly until live Cloudflare staging smoke runs at Gate 2 entry.

### Legal (CLO)

**Status:** reviewed (binding legal posture ruling L1 + `gdpr-gate` advisory run)
**Assessment:** Issued `CONDITIONAL PASS` for Cloudflare DPA/GDPR at Gate 1 (zero live personal data; synthetic fixtures only; no Restate pivot forced at Gate 1). Drafted merge-conditioned `PA-41` (`NOT LIVE — Gate 1 spike only`), Cloudflare Vendor Mapping addendum, Register Maintenance item 19, and `compliance-posture.md` updates (preserving Cloudflare columns 1–4 verbatim for `lint-encryption-posture.py` parity). Ruled `docs/legal/*` and Eleventy mirrors remain UNTOUCHED in Gate 1 with a mandatory pre-Gate-3 publication gate, confirmed zero `compliance/critical` trigger, and armed DPIA-1 + external counsel triggers EC-1 through EC-5 before Gate 3 / first arms-length customer.

### Operations (COO)

**Status:** reviewed
**Assessment:** Verified 3-account Cloudflare topology (`legacy 4d5ba6f0`, `Soleur 66d4f93f`, `Soleur Keyward ef4cdddb`), confirmed hard ban on reusing `Soleur Keyward` (`ADR-341` Guard 3), confirmed zero `expenses.md` edits in Gate 1 (`$0` spend; avoid `#6453`/`#7309` phantom-row drift), confirmed `$5/mo` Workers Paid on `Soleur` account is an `operator (money)` gate before Gate 2 live staging, flagged Better Stack 10/10 uptime monitor cap ($0 headroom), Cloudflare TF v4/v5 coexistence (separate `~> 5.30` root needed in Gate 2), conservative `$0.0185/GB-mo` 2027 R2 rate, and two billing-trap checks (`MainGuardDO` hibernation + pointer-only/64 KB Queue chunks) for the Gate 1 cost model.

### Product (CPO Plan-Time Sign-Off)

**Status:** reviewed (`APPROVED WITH CONDITIONS`; Product/UX Gate Tier: `NONE`)
**Assessment:** Verified `#14038` & `#13980` `OPEN` under `Phase 4: Validate + Scale`. Confirmed Product/UX Gate tier is **`NONE`** (zero user-facing UI surfaces, routes, or founder copy). Approved `brand_survival_threshold: single-user incident` and Gate 1 plan conditioned on: (1) strict 1–2 day timebox preserving `#13980` soft freeze and non-blocking Partner #1 close, (2) cost model covering base-subscription `platform_compounding` + `$0` `waiting_approval` CPU/sandbox cost against `<40%` Segment B COGS, (3) `ADR-344` staying `proposed` until Gate 2 conformance passes, and (4) Wave 3 `workflow_stage`/`retry_reason` telemetry continuity noted for Pilots #1–3.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **[unit]** Given dotted domain events (`stage.completed`, `approval.spec.approved`) and colliding pairs (`a.b-c` vs `a-b.c`, `a.-b` vs `a-.b`, `a..b` vs `a-b`, `a_-b` vs `a_.b`), when encoded via `normalizeWorkflowEventType()` (`_` -> `__`, `-` -> `_-`, `.` -> `-`), then `"stage.completed"` maps to `"stage-completed"`, every encoded string matches `^[a-zA-Z0-9_][a-zA-Z0-9-_]*$` (`<=100` chars), seeded property tests (`<=500` iterations) produce zero collisions, and `denormalizeWorkflowEventType()` round-trips losslessly.
- **[integration]** Given a `FactoryRunWorkflow` dispatching a stage via in-process `FakeTunnelOrigin` with `CF-Access-Client-Id`/`Secret`, `Soleur-Op-Key`, and 9-field directional Web Crypto HMAC-SHA256 (`redirect: "error"`), when the origin returns HTTP `202 Accepted` (including the race where callback fires *before* `step.waitForEvent` starts), then the workflow buffers/consumes the event via `instance.sendEvent({ type: "stage-completed", payload })`, deduplicates duplicate callbacks via inbox, memoizes step names across retries, and catches timeout exceptions (`isWaitForEventTimeoutError`) to commit `status: "timed_out"` (`ttl_exceeded`) via `RunStateRepository` without swallowing non-timeout errors.
- **[unit]** Given non-202 Tunnel responses (`200`, `401`, `403`, `409` dup-in-flight vs stale-epoch, `429`/`502`/`503`/`504`, `524`/client timeout) or callbacks with invalid HMAC, timestamp skew `>300s`, replayed nonce, chunked body `>64 KB`, stale/future `executionEpoch !== currentExecutionEpoch`, or terminal run state, then `tunnel-dispatch`/`index.ts` classifies each branch fail-closed (`401`/`409`/`413`) in strict auth-before-lookup order.
- **[integration]** Given `MainGuardDO` pinned via `env.MAIN_GUARD.jurisdiction("eu")` with internal HMAC auth inside `MainGuardDO.fetch()`, when two concurrent lease requests race via `MemStorage.holdTransactions(2)` or a zombie worker presents `fencingToken = current - 1`, then monotonic `fencingToken` + `guardEpoch` serialize atomically, `alarmCalls === 0`, unchanged heartbeats within 75% TTL perform 0 SQLite writes, and `MainGuardDO` issues zero outbound `fetch()` calls.
- **[integration]** Given Tier 1 PRs `[normal-1, repair-1, normal-2]` in `FakeGitHubMergeQueue` with failing advisory checks and in-progress required sibling checks, when `evaluateAdmissionCheckRun()` runs, then `main-guard-admission` ignores advisory failures, holds `in_progress` until required siblings pass, and re-verifies `RepositoryCoordinator` live before posting `success`; if `serviceHealth` flips `unhealthy` mid-queue, `handleAndonTrip()` fails & dequeues BOTH `normal-1` and `normal-2` while preserving `repair-1` (verified by signed attestation), reconciles any `LOCKED`-window merge into post-merge remediation, and `clearAndon()` unlocks only after fresh 3-signal green + released repair lease.
- **[unit]** Given a Tier 2 `forward_fix_only` change targeting a `merge_queue`-enforced branch (or failing `/rules/branches` preflight), when `MergeService` evaluates direct-merge, then it fails closed (`merge_queue_direct_merge_refused` / `ruleset_preflight_unavailable`), and Tier 2 serialized-MQ fallback refuses unless `maxEntriesToBuild === 1 && maxEntriesToMerge === 1` AND valid `ADR-309` `deployment` approval is bound to `headSha`; auto-revert is refused unless `rollbackClass === "safe_auto_revert"`.
- **[integration]** Given `FakeQueue (jurisdiction: "eu")` and `FakeR2Bucket (jurisdiction: "eu", pageSize: 2)`, when low-risk runs arrive, the `$0` novelty gate skips LLM synthesis (`llmCalls === 0`); when escalations/novel runs arrive, pre-redacted evidence lands under `v1/forensic-transcripts/${tenantId}/...` (30d TTL) and `v1/structured-evidence/${tenantId}/...` (90d TTL); `purgeTenantArtifacts("tenant-1")` deletes all 5+ multi-page objects for `tenant-1`, leaves `tenant-10` 100% intact, and installs an erased-tenant tombstone that drops in-flight queue writes (`msg.ack()`).
- **[unit]** Given worst-case 3-retry storm parameters (`100` WF steps, `100` DO req, `500` rowsRead, `200` rowsWritten, `30` Queue ops, `60` R2 ops, `8 MB` 30d transcript + `2 MB` 90d evidence = `3x` steady-state, `platform_compounding` included, `168h` `waiting_approval`), when evaluated by `calculateMeteredCogs()`, then `waiting_approval` adds `$0.00` CPU/sandbox spend, G4a unsubsidized marginal substrate COGS is `<= 2.0%` (`~0.30%` on `$48` Pro net), G4b reports `baseFeeBreakEvenTenants = 6` (Pro) / `1` (Segment B `$499`/`$500`), and DO hibernation (`K=1,2,10,20` pinned DOs -> `gbSecondsPerDoPerMonth > 10_000`) + Queue `>64 KB` / `>128 KB` traps fire deterministically.
- **[unit]** Given Guard Contract mutations (`G1-M1..G1-M5`, `G2-M1..G2-M7`, `G3-M1..G3-M4`, `G4-M1..G4-M5`), when each mutation runs, then every RED row fails closed and every PASS row succeeds (with zero committed literal secrets per `cq-test-fixtures-synthesized-only` and `\u2028\u2029` escape-only verification per `cq-regex-unicode-separators-escape-only`).

### Edge Cases

- Given `dequeuePullRequest` racing against GitHub auto-ejection ("Pull request is not currently in a merge queue"), `MergeService` re-queries authoritative PR state (`MERGED` -> `merged_in_locked_window_remediate`, `OPEN` + `DIRTY` -> `already_ejected_rebase_needed`, `OPEN` + clean -> `already_ejected_open`, transient 5xx -> `dequeue_failed_retryable`).
- Given a `HealthSignal` with `verdict: "degraded" | "unknown"`, `observedAtIso + ttlSeconds <= now`, future `observedAtIso > now + 60s`, `ttlSeconds <= 0`, or `deployedSha !== currentMainSha` when `!allowPipelinedDeploys`, `MainGuardDO` fails closed.
- Given `assertStagingSmokeSafe()` invoked with uppercase Keyward `EF4CDDDB...`, legacy `4d5ba6f0...`, `DEPLOY.SOLEUR.AI.`, `ssh.soleur.ai`, `https://dispatch-staging.soleur.ai.evil.example`, or `http://dispatch-staging.soleur.ai`, it throws non-zero before any network call.

### Integration Verification (for `soleur:qa`)

- **Local Contract Suite:** `bun test apps/factory-orchestrator/worker/` expects exit 0 (`<1.5s`, zero network calls).
- **Strict TypeScript Check:** `apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json` expects exit 0.
- **Discoverability Probe (Check 10 parity):** `node apps/factory-orchestrator/worker/scripts/probe-health.ts` expects exit 0 (`<200ms`) and stdout containing `"status":"ok"`.
- **Affected Selection & Orphan Parity:** `bash scripts/test-all.sh --print-selection` expects `AFFECTED_RUNNER_IN_SCOPE reason=registration-only` and `fallback=none`; `bash scripts/lint-orphan-test-suites.sh` and `bash scripts/lint-dual-lockfile.sh` expect exit 0.
- **Encryption Posture, Legal Registers & C4 Parity:** `python3 scripts/lint-encryption-posture.py`, `bash scripts/lint-legal-registers.sh`, and `bash plugins/soleur/test/c4-count-parity.test.sh` expect exit 0; `git diff origin/main -- docs/legal plugins/soleur/docs/pages/legal apps/web-platform/infra/tunnel.tf` and `git ls-files 'apps/factory-orchestrator/*.tf' 'apps/factory-orchestrator/**/*.tf'` expect empty output.

## Success Metrics

- All 5 Gate 1 asks verified deterministically in CI (`G1–G5` green on contract, cost model, and CLO/DPA checks) with honest `CONDITIONAL PASS` verdict documented in `knowledge-base/engineering/audits/2026-12-12-adr-344-gate1-cf-strangler-spike-report.md`.
- Zero regressions in existing repo suites, zero new npm dependencies/lockfile churn, zero mutations to live production tunnel or `docs/legal/*`, strict `workerd` `tsc --noEmit` green, and `#14038` cleanly preserved open (`Ref #14038`) with actionable Gate 2 entry preconditions.

## Dependencies & Risks

- **Residual local-vs-`workerd` runtime delta (CTO T1 dissent + `AP-028`):** The zero-dep Bun contract harness cannot prove live `workerd` runtime quirks (exact `waitForEvent` timeout error serialization, Workflows step serialization limits, live CF Access + Bot Fight Mode interaction). **Mitigation:** Honest `CONDITIONAL PASS` cap (`ADR-166`), structural timeout error classification (not fragile `instanceof`), and mandatory live Cloudflare staging smoke (`scripts/live-staging-smoke.ts --live`) as Gate 2 entry precondition once `$5/mo` Workers Paid is authorized on `Soleur` account `66d4f93f...`.
- **GitHub Merge Queue `LOCKED`-window residual race (CTO T3):** GitHub has no atomic CAS on Soleur's `fencingToken` after `main-guard-admission` posts `success`. **Mitigation:** Advisory-safe last-check latch + live DO re-verification narrows the window to seconds; active `dequeuePullRequest` + `AndonReconciliationVerdict` bounds any landed merge; Tier 2 high-risk repos enforce serialized direct-merge (or `max_entries_to_build=1, max_entries_to_merge=1` + pre-enqueue `ADR-309` `deployment` approval on `merge_queue`-enforced branches).
- **Cloudflare multi-account DPA verification gap (CLO L1):** Legacy-account `2026-03-19` DPA check does not cover the `Soleur` account or verify zero Beta/Preview exclusions on Workflows/DO/Queues/R2. **Mitigation:** Recorded in `PA-41` and `compliance-posture.md` as a blocking pre-Gate-3 condition (`knowledge-base/legal/data-processing-agreements/cloudflare.md` snapshot + Service-Specific Terms check).
- **Cloudflare `MainGuardDO` hibernation, SQLite `rowsWritten` & Queue 64 KB chunk traps (COO + Performance Oracle):** Pinning active DOs, multi-row/indexed heartbeat writes, or >64 KB Queue payloads could inflate metered fees. **Mitigation:** 1-row `repo_guard_state` schema, unchanged-heartbeat no-op suppression, lazy on-read TTL (`alarmCalls === 0`), Invariant 8 `<=64 KB` closed-allowlist envelopes (`Guard 1`), and explicit trap assertions in `metered-cogs.ts`.

## References & Research

- Tracking issue: `Ref #14038` (parent Epic `#13980`, draft PR `#14050`)
- Governing ADR: `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`
- Archived brainstorm: `knowledge-base/project/brainstorms/archive/20261212-173529-2026-12-11-factory-loop-orchestrator-and-workflows-brainstorm.md`
- Tunnel & Access ADR: `knowledge-base/engineering/architecture/decisions/ADR-331-tunnel-and-access-gate-live-in-the-zone-owning-account.md`
- Existing Worker/DO precedent: `apps/keyward/worker/` (`ADR-341`, `#13620`)
- Compliance & finance registers: `knowledge-base/legal/article-30-register.md`, `knowledge-base/legal/compliance-posture.md`, `knowledge-base/operations/expenses.md`, `knowledge-base/finance/cost-model.md`, `knowledge-base/engineering/architecture/principles-register.md`
- Learnings cited: `2026-03-21-async-webhook-deploy-cloudflare-timeout.md`, `2026-11-10-merge-queue-admission-is-not-pr-head-green.md`, `2026-06-30-github-merge-queue-adoption-wire-all-ruleset-producers.md`, `2026-04-17-pii-regex-scrubber-three-invariants`, `2026-05-29-sentry-extra-pii-discipline`
- External Cloudflare docs: [Cloudflare Workflows `waitForEvent` / `sendEvent`](https://developers.cloudflare.com/workflows/build/events-and-parameters/), [Cloudflare Workflows Pricing](https://developers.cloudflare.com/workflows/reference/pricing/), [Cloudflare Durable Objects Pricing & Data Location](https://developers.cloudflare.com/durable-objects/platform/pricing/), [Cloudflare Queues Pricing & Jurisdictions](https://developers.cloudflare.com/queues/platform/pricing/), [Cloudflare R2 Data Security & Pricing](https://developers.cloudflare.com/r2/pricing/), [Cloudflare Customer DPA](https://www.cloudflare.com/cloudflare-customer-dpa/)
