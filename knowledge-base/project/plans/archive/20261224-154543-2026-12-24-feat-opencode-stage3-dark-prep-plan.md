---
title: "feat: Stage-3 dark prep (§Stage-2.5b) for OpenRouter hosted OpenCode"
type: feat
date: 2026-12-24
slug: feat-opencode-stage3-dark-prep
branch: feat-opencode-stage3-dark-prep
issue: 14404
related_issues: [13980, 9773, 14514, 14416, 14417, 14491]
priority: p1-high
domain: cross-domain
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat: Stage-3 dark prep (§Stage-2.5b) for OpenRouter hosted OpenCode

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Overview

This plan defines the strictly dark, `$0.00`-incremental-spend Stage-3 preparation slice (`§Stage-2.5b`, Ref `#14404`, PR `#14629`) retiring four unblocked work packages from `knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md` while runtime flags remain off (`FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`), zero live OpenRouter keys or inference calls occur, `#14417` stays unenrolled, and commercial/sub-processor/Art. 30 legal baselines (`docs/legal/terms-and-conditions.md`, `TC_VERSION 2.6.2`, `docs/legal/sub-processors.md`, `article-30-register.md`, `article-30-2-register.md`, `customer-dpa-register.md`, and `compliance-posture.md ## Vendor DPA Status`) remain 100% frozen:

1. **`W38` — End-to-End Offboarding State Machine & Authoritative Read-Back:** Additive dark-at-merge migration `212_opencode_offboarding_state.sql` (plus `.down.sql`, `verify`, `test/supabase-migrations/212-opencode-offboarding-state.test.ts`, `table-grants.ts`, `targets.ts`, `dsar-export-allowlist.ts`, `check-tom4-rls-posture.sh` 25 -> 26 WORM parity, internal DPA Schedule 4 TOM 4/TOM 7/TOM 17 parity, and operator-confirmed PR `#14403`-style dark-at-merge DSAR metadata lockstep across `docs/legal/{data-protection-disclosure,gdpr-policy,privacy-policy}.md` required by CI `enforce-legal-lockstep`), 6 narrow `service_role`-only `STABLE` `SECURITY DEFINER` read-back RPCs across `208`–`212` (zero ciphertext, zero WAL writes on GET, cross-month UTC hold reporting; reusing migration `207`'s existing 20-column `service_role` `SELECT` grant on `api_key_versions`), 3 mutating/atomic RPCs including CLO `GDPR Art. 17(3)(e)` legal-hold pause at `account-delete.ts` step `1.1` (covering all 14 `users`-FK tables across `207`–`212` before any destructive step) plus atomic `pg_advisory_xact_lock`-guarded reverse-topological anonymisation (`212 -> 211 -> 209 -> 208 -> 207`), consolidated flag-independent `GET /api/services/opencode/status`, and zero-row-guarded `safe_lifecycle` local teardown routes (`POST /api/services/credentials/[apiKeyVersionId]/revoke`, `POST /api/services/opencode/offboard`).
2. **`W31` — Dark-Gated Customer UI Surfaces & WebSocket Provenance Delta:** Flag-off implementation of the 9 customer settings UI surfaces (7 modular settings files sharing one `<OpencodeNoticeCard>` primitive across the 3 static-notice cards) plus 1 chat refusal banner reusing `<ErrorCard>` covering all 18 frames of committed Gate 4 `openrouter-connection-and-managed-onboarding-delta-v2.pen` (`342,427` bytes, SHA-256 `6ef57ccd…`, untouched per CTO Item 2), driven by a unified server-evaluated `rolloutEnabled || presence.hasAnyRows` predicate (rendering **zero** OpenRouter DOM and zero client fetches when `!rolloutEnabled && !presence.hasAnyRows`, and a minimal `safe_lifecycle_only` teardown/read-back recovery view when `!rolloutEnabled && presence.hasAnyRows`), backed by a single server-owned copy/policy projection contract (with General-register Layer-4/route-binding copy and `code`-based API error mapping), scrubbing `"PR D"` from `broker_validation_not_armed` in `candidates/[credentialId]/route.ts`, and extending `lib/types.ts`, `lib/ws-zod-schemas.ts`, `lib/ws-client.ts`, `lib/chat-state-machine.ts`, `components/chat/chat-surface.tsx`, and `components/chat/workflow-lifecycle-bar.tsx` to preserve `opencode.usage.v1` provenance (React 19 StrictMode-safe pure sticky lattice `unavailable > estimated > reported` + bounded `seenUsageEventIds` dedup) and 7 distinct OpenCode refusal states.
3. **`W39` — Parameterized Exception Unit-Economics & Shadow-Labor Model:** Internal finance model recomputed live from `knowledge-base/operations/expenses.md` and `opencode-w10-capacity-results.md` across `$50/$100/$150/h` shadow labor bands and `$100/$250/$500/mo` `OD-10` cohort-ceiling scenarios (`$0.00` spend authorized; exact founder lock held until `W28`).
4. **`W40` — Segment B BYOK Support Readiness & Dark Dry Run:** Internal OpenRouter BYOK support runbook (zero-SSH primary probes per `hr-no-ssh-fallback-in-runbooks`), four placeholder-only customer templates bound to `W38` 4-layer read-back states (operator-only preambles kept strictly outside fenced customer message blocks, canonical `Say / Never say` tables, team voice `"we"` / `"the Soleur team"`, explicit `UTC` + `CET/CEST` timezones, Art. 33 72h 24/7 STOP banner, Art. 12(4) `legal_hold` variant with `"Jikigai operates Soleur"` attribution), CTO escalation matrix, and dark tabletop plus automated synthetic fixture dry-run evidence.

**Production merge effect disclosure:** Merging this PR into `main` triggers two push-filtered workflows:

- `.github/workflows/web-platform-release.yml` (matched by `apps/web-platform/**`): applies additive dark-at-merge migration `212_opencode_offboarding_state.sql` and deploys the web container with `FLAG_OPENCODE_OPENROUTER_BYOK=0` and `FLAG_OPENCODE_ENGINE=0`.
- `.github/workflows/deploy-docs.yml` (matched by `plugins/soleur/docs/**` from the CLO `C1` legal mirror alignment): runs the Eleventy build + Playwright critical-CSS gate and publishes the updated legal mirror pages to Cloudflare Pages.

Merging executes **zero** Terraform applies (`apps/web-platform/infra/*.tf` untouched), **zero** monitor arming, **zero** live OpenRouter outbound calls, and **`$0.00`** incremental spend.

## Research Reconciliation — Spec vs. Codebase

| Spec / Brief Claim | Verified Codebase Reality (`origin/main`) | Plan Response |
|---|---|---|
| Migration `210` cited informally as runtime egress enforcement | Migration `210` on `origin/main` is `210_opencode_binding_provenance.sql`; latest migration across all `refs/remotes/origin/*` is `211_opencode_request_cap_ledger.sql`. | Pin exact filename `210_opencode_binding_provenance.sql`; confirmed `212_opencode_offboarding_state.sql` is free across all remote refs (re-verified against `origin/main` at rebase/ship). |
| Brainstorm assumed zero edits to `docs/legal/*` alongside editing `dsar-export-allowlist.ts` | `.github/workflows/pr-quality-guards.yml:172` (`enforce-legal-lockstep`) hard-fails CI whenever `apps/web-platform/server/dsar-export-allowlist.ts` changes unless `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` and `knowledge-base/legal/compliance-posture.md` are updated in the same PR; `data-protection-disclosure.md:21` and `gdpr-policy.md` §6.1.b currently list `11` dark RPC-only tables across `207`–`211`. | Per CLO Condition `C1` (operator-confirmed at Plan Review; exact PR `#14403` dark-at-merge precedent): apply minimal dark-at-merge DSAR metadata alignment (`11 -> 13` excluded tables, `207`–`212`, `anonymise_opencode_all_with_legal_hold_guard`, dark Art. 17(3)(e) hold, phrased as `"zero rendered customer UI while flags remain off and tables remain empty"` with zero offering/model/UI GTM terms per CMO `F1`) across those 3 docs + 3 Eleventy mirrors + 3 `LEGAL_DOC_SHAS` entries + `compliance-posture.md` top comment + companion internal v1 audit (`2026-12-counsel-review-14404-stage25b.md`). Keep `terms-and-conditions.md`, `TC_VERSION 2.6.2`, `sub-processors.md`, Art. 30 registers, `customer-dpa-register.md`, and `## Vendor DPA Status` 100% frozen. |
| Migration `212` requires updating `table-grants.ts`, `check-tom4-rls-posture.sh`, and internal DPA TOM 7 | Verified five lockstep census gates for any new `workspace_id`/`users`-FK table: `test/rls-fuzz/table-grants.ts` (all 3 catalog objects: 2 tables + 1 identity sequence), `test/rls-fuzz/targets.ts` (`EXCLUDED`), `server/dsar-export-allowlist.ts` (`DSAR_TABLE_EXCLUSIONS`), `scripts/check-tom4-rls-posture.sh` (`SHAPE_IV` + Assertion 17 `25 -> 26` + `check-tom4-rls-posture.test.sh`), and internal `knowledge-base/legal/data-processing-agreement-template.md` (TOM 4 `12 -> 14`, TOM 7 `25 -> 26` WORM + `6 -> 7` mutable dark tables, TOM 17 Art. 17(3)(e) note). | Include all five census updates plus TOM 17 `12-month -> 10-year` Art. L123-22 fix (`CLO N1`) as explicit Phase 1 deliverables. |
| `ws-zod-schemas.ts` needs `opencode.usage.v1` provenance + R1–R6 refusal extensions | `ws-zod-schemas.ts` already parses the 8 `opencode.usage.v1` provenance fields (`upstreamAttempts: z.literal(1)`), **but** `lib/ws-client.ts` drops all 8 fields in `case "usage_update"`, `components/chat/chat-surface.tsx` gates all 3 cost badges on `totalCostUsd > 0`, and `components/chat/workflow-lifecycle-bar.tsx` renders `~${cumulativeCostUsd.toFixed(4)}`. | Keep existing `usageUpdateSchema` intact; export `OPENCODE_REFUSAL_ERROR_CODES` in `lib/types.ts` and spread into `lib/ws-zod-schemas.ts`; implement pure StrictMode-safe `reduceUsageUpdate` (sticky lattice `unavailable > estimated > reported` + bounded `seenUsageEventIds` + `reconcileCost` preservation) in `ws-client.ts`; propagate `costProvenance` through `lib/chat-state-machine.ts` into `workflow-lifecycle-bar.tsx` and `chat-surface.tsx`. |
| `OPENCODE_OBSERVABILITY_OP_REGISTRY` tracks PR C OpenCode fallbacks | `test/opencode-observability-op-contract.test.ts` enforces exact bidirectional equality between every `reportSilentFallback(null, { feature, op })` call in `OPENCODE_SERVER_FILES` and `OPENCODE_OBSERVABILITY_OP_REGISTRY` (currently 25 pairs). | Funnel all W38 OpenCode fallbacks through `server/opencode-offboarding.ts`, register every new `feature:op` pair in `OPENCODE_OBSERVABILITY_OP_REGISTRY`, and add `server/opencode-offboarding.ts` to `OPENCODE_SERVER_FILES`. |
| `model.c4` and `nfr-register.md` reflect Stage-2.5a state | Both `knowledge-base/engineering/architecture/diagrams/model.c4` (`opencodeOutbox`) and `knowledge-base/engineering/architecture/nfr-register.md` (`NFR-049`) still say `64 MiB` (stale vs Stage-2.5a `512 MiB` `w17-outbox-v2`) and list migrations `207-211`. | Fix `64 MiB -> 512 MiB` and update `207-211 -> 207-212` + W38/W31 dark status in both files in Phase 5 (keeping `c4-count-parity.test.sh` 13/13 green). |
| `ResponsiveModal` vs Frame `06` safe-default `alertdialog` | `apps/web-platform/components/ui/responsive-modal.tsx` hardcodes `role="dialog"` (line 171) and focuses the first focusable child (line 103 — mobile sticky Close button). | Extend `ResponsiveModal` with backwards-compatible `role?: "dialog" \| "alertdialog"` (default `"dialog"`) and React 19 `initialFocusRef?: RefObject<HTMLElement \| null>` prioritized ahead of `FOCUSABLE_SELECTOR` via a latest-ref inside `[open, mounted]` (`UX C2`, `TS #9`). |
| `delta-v2.pen` (`2026-12-21`) contains `mistralai/mistral-5-flash` and `64 MiB`/unverified backup copy | `opencode-route-config.ts` (`2026-12-22`, T48) exports `modelId: "openrouter/deepseek/deepseek-v4.1-flash"` (with `google-vertex/global` documented in comment) and `opencode-telemetry-outbox.ts` exports `OPENCODE_OUTBOX_DEFAULT_MAX_BYTES` (`512 MiB`); `2026-12-23-od12-backup-window-verification-14404.md` proves 7d Supabase (`pitr_enabled=false`) and 0 Hetzner backups. | Keep `delta-v2.pen` untouched in this dark PR (one text-only `.pen` sync held post-`2027-01-10` per CTO Item 2). `server/opencode-ui-copy-projection.ts` reads `OPENCODE_PRODUCTION_ROUTES` and `OPENCODE_OUTBOX_DEFAULT_MAX_BYTES` and owns the verified `google-vertex/global` / `7d` / OD-12 backup policy descriptors. |
| `server-only` package & `test/repo-wide-suites.ts` | `server-only` is NOT installed in `apps/web-platform/package.json` (`.dependency-cruiser.cjs` enforces the `^server/` boundary); any Vitest file reading `knowledge-base/` must be listed in `apps/web-platform/test/repo-wide-suites.ts` (`test/repo-wide-containment.test.ts`). | Omit `import "server-only"` (rely on `.dependency-cruiser.cjs`); register `"test/opencode-w40-support-dry-run.test.ts"` in `REPO_WIDE_SUITES`. |

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs verified live via `gh`:** `#14404` (OPEN, milestone `Phase 4: Validate + Scale`, labels `priority/p1-high`, `type/feature`, `domain/product`), `#13980` (OPEN), `#9773` (OPEN, `D7` hard prerequisite), `#14514` (OPEN, `OD-08`), `#14416` (OPEN, post-`2027-01-10` DPA gate), `#14417` (OPEN, CWV RUM — remains unenrolled), `#14491` (OPEN, CLO L2). Draft PR `#14629` is OPEN on branch `feat-opencode-stage3-dark-prep` (HEAD `5cadd3438c`).
- **Collision pre-check (`collision-precheck.sh 14404`):** Only open PR referencing `#14404` is this branch's own draft PR `#14629`. Five unrelated `test-all.sh` PIDs in sibling worktrees were reported with zero duplicate `#14404` work.
- **Cited files & remote migration ordinals verified:** Migration `210` confirmed as `210_opencode_binding_provenance.sql`; `211_opencode_request_cap_ledger.sql` is the highest migration across all `refs/remotes/origin/*` refs, confirming `212_opencode_offboarding_state.sql` is free.
- **ADR corpus verified:** `ADR-349`, `ADR-041`, `ADR-029`, `ADR-140`, `ADR-255`, and `ADR-259`. Zero proposed mechanisms conflict with rejected ADR alternatives.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. Authorized server callers can read non-ciphertext OpenCode credential, residency, grant, cap/exposure (including cross-month UTC open holds), and 4-layer offboarding/legal-hold state with zero WAL writes on GET (`W38` + `W31`).
2. Workspace offboarding persists `requested` / `pending` / `confirmed` / `failed` / `unknown` state, tracks 300-second customer-direct OpenRouter revocation checkpoints with explicit customer confirmation/failure actions, enforces CLO `GDPR Art. 17(3)(e)` legal-hold pause across all 14 `users`-FK tables before destructive `account-delete.ts` steps AND atomically via `pg_advisory_xact_lock` at anonymisation, and never reports `confirmed` while any of the 4 layers is incomplete (`W38`).
3. Kill-switch rollback (`FLAG_OPENCODE_OPENROUTER_BYOK=0`) never traps active partners out of UI or API read-back/local teardown (`safe_lifecycle`), while dark workspaces with 0 OpenCode rows render 0 OpenRouter DOM, execute 0 client fetches, and fail closed on mutations with 0 DB writes (`W38` + `W31`).
4. When enabled, all 9 `W31` settings surfaces + 1 chat refusal banner and 18 `delta-v2.pen` states render from a single server-owned copy/policy projection contract with zero hardcoded model/outbox/backup/internal-ID literals in JSX, zero stale/banned `OD-08` claims in server projection, paired Solar Forge/Solar Radiance AA contrast tokens, `ADR-255` primitives, and zero `"PR D"` API leaks (`W31`).
5. WebSocket client and chat UI preserve `opencode.usage.v1` provenance via a pure StrictMode-safe sticky lattice (`unavailable > estimated > reported`) + `seenUsageEventIds` dedup across all 4 chat surfaces including `WorkflowLifecycleBar`, and render 7 OpenCode refusal states distinctly without `$0.00` lies or `DS-13` Reconnect buttons (`W31`).
6. Internal `W39` unit economics are recomputed live from `expenses.md` and `opencode-w10-capacity-results.md` across parameterized shadow-labor (`$50/$100/$150/h`) and `OD-10` ceiling (`$100/$250/$500/mo`) bands at `$0.00` spend (`W39`).
7. Internal `W40` support runbook (zero-SSH primary probes), 4 placeholder-only customer templates bound to `W38` 4-layer states, and automated synthetic fixture dry-run evidence exist with zero live customer traffic (`W40`).

**Cut List (mechanisms rejected before design or cut in Plan Review):**

- Separate per-domain `GET /api/services/opencode/{credentials,residency,grants,budget,offboarding}` routes -> Property 1 -> Covered by one consolidated `GET /api/services/opencode/status` route backed by `STABLE` read-back RPCs.
- Direct `service_role` table `GRANT SELECT` on `208`/`209`/`211`/`212` tables -> Property 1 -> Rejected to preserve TOM 4 shape (iv) RPC-only isolation (`check-tom4-rls-posture.sh` & `table-grants.ts`).
- Redundant `read_opencode_credential_versions_for_workspace` RPC -> Property 1 -> Cut in Plan Review (`code-simplicity` mechanical): migration `207` already grants `service_role` column-level `SELECT` on the 20 non-ciphertext columns of `api_key_versions`, and `opencode-credential-lifecycle.ts:555` already reads `API_KEY_VERSIONS_NON_CIPHERTEXT_COLUMNS`.
- Separate `read_opencode_authorization_grant` + `list_opencode_authorization_grants_for_workspace` RPCs & standalone `anonymise_opencode_offboarding_state` RPC -> Properties 1–2 -> Consolidated in Plan Review (`code-simplicity` taste, operator-approved): collapsed into one `read_opencode_authorization_grants(p_workspace_id uuid, p_grant_id uuid DEFAULT NULL)` and inlined migration-212 anonymisation `UPDATE`s into `anonymise_opencode_all_with_legal_hold_guard` (11 RPCs -> 9 RPCs).
- Three bespoke static-notice card files (`opencode-route-mismatch-card.tsx`, `opencode-safety-pause-card.tsx`, `opencode-managed-coming-later-card.tsx`) & bespoke refusal alert markup -> Property 4 -> Consolidated in Plan Review (`code-simplicity` taste, operator-approved): share one `<OpencodeNoticeCard>` primitive across Frames `05`/`05b`, `08`/`08b`, and `12`, and reuse `<ErrorCard>` (fixing `text-red-300 -> text-red-700 dark:text-red-400` once) inside `<OpencodeRefusalBanner>`.
- Bespoke edit to `components/settings/delete-account-dialog.tsx` -> Property 2 -> Cut in Plan Review (`code-simplicity` mechanical): line 136 already renders `result.error` verbatim inside `<p role="alert">` with `Cancel` active.
- New `soleur:ai-elements` / Vercel AI SDK chat rewrite -> Property 5 -> Rejected because `apps/web-platform` uses a custom WebSocket reducer (`ws-client.ts` + `chat-surface.tsx`, `AI_CHAT_SCREEN=no reason=no-ai-sdk`).
- Modifying `openrouter-connection-and-managed-onboarding-delta-v2.pen` in this dark PR -> Property 4 -> Covered by the server-owned copy/policy projection contract; one text-only `.pen` errata sync stays parked post-`2027-01-10` per CTO Item 2 ruling.

### Stack Detector & Discovery Decisions (Phase 1.5 / 1.5b / 1.6)

- `soleur:typescript-node`: matched (`apps/web-platform/tsconfig.json`, `typescript: ^5.7.0`).
- `soleur:nextjs-react`: matched (`stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=present`, `next: ~16.4.6`, `react: ^19.1.0`, App Router `app/`).
- `soleur:mastra`: `stack=none` (not matched).
- `soleur:ai-elements`: detector output `AI_CHAT_SCREEN=no reason=no-ai-sdk`; W31 extends the existing custom WebSocket chat reducer (`ws-client.ts`) rather than introducing AI SDK / AI Elements — excluded per `ai-elements/SKILL.md` out-of-scope rule while preserving its progress/error-clarity contract.
- Community discovery / functional overlap: `apps/keyward/host/go.mod` is outside scope; zero external community skills overlap Soleur's domain-specific W38/W31/W39/W40 work.
- External research (Phase 1.6): skipped — strong local context with direct reference patterns across migrations `207`–`211`, `connected-services-content.tsx`, `ws-client.ts`, `cost-model.md`, and `segment-b-takeover-offboarding.md`.

### Verified Codebase Anchors & Institutional Learnings

- **Migrations `207`–`211` & RLS/WORM/DSAR census gates:** `migrations/207`–`211`, `test/rls-fuzz/table-grants.ts`, `test/rls-fuzz/targets.ts`, `server/dsar-export-allowlist.ts`, `scripts/check-tom4-rls-posture.sh` (`22/22` PASS in `0.561s`, `25` WORM functions), `scripts/check-tom4-rls-posture.test.sh`, `.github/workflows/pr-quality-guards.yml:172` (`enforce-legal-lockstep`).
- **Learnings applied:** `REVOKE ALL ON FUNCTION ... FROM PUBLIC, anon, authenticated` (`2026-07-10-supabase-default-privileges-defeat-revoke-from-public.md`); never check `current_user = 'service_role'` inside WORM triggers (`2026-05-18-worm-trigger-bypass-role-check-fails-under-postgrest-routing.md`); `SET search_path = public, pg_temp` + drift-proof `(to_jsonb(NEW) - 'actor_user_id') = (to_jsonb(OLD) - 'actor_user_id')` WORM carve-out + `to_regclass` FK preconditions (`2026-05-25-art17-cascade-deadlock-and-worm-trigger-carveout.md`); explicit `REVOKE ALL ON SEQUENCE` (`2026-12-23-opencode-pr-c-rpc-auth-sequence-revokes-and-tmpfs-benchmark-trap.md`); `OPENCODE_OBSERVABILITY_OP_REGISTRY` bidirectional parity (`test/opencode-observability-op-contract.test.ts`); explicit `workspaceId` hashing (`2026-12-22-fail-closed-freeze-dual-bundle-globals-tombstones-and-pii-boundaries.md`); explicit `latch()` and `AbortSignal.timeout(PENDING_WATCHDOG_MS)` in `usePendingAction` (`2026-09-27-resolution-is-not-terminality-and-a-zombie-episode-can-kill-the-retry.md`); synchronous `Promise.all` on SSR fetches (`2026-12-22-not-eligible-reconnect-banner-swr-waterfall-and-contrast.md`); preserving historical dated review notes in `cost-model.md` (`2026-06-16-recurring-vendor-expense-ledger-gate-and-cost-model-refresh.md`).
- **Existing API routes & `"PR D"` canary:** `apps/web-platform/app/api/services/candidates/[credentialId]/route.ts:137` returns `"Broker validation execution requires PR D provider qualification enablement"` (`code: "broker_validation_not_armed"`).
- **UI, WS, & Theme Ratchets:** `scripts/check-button-primitive-sweep.sh` (`NATIVE_BUTTON_BASELINE=52`), `scripts/check-nav-channel-sweep.sh`, `test/light-theme-tokenization.test.tsx`, Solar Forge / Solar Radiance verified AA contrast pairs (`text-soleur-accent-gold-text` `5.26:1` on `#f4eedf`, `text-amber-800 dark:text-amber-400` `6.13:1`, `text-red-700 dark:text-red-400` `5.59:1`, `text-emerald-800 dark:text-emerald-400` `6.64:1`, `text-soleur-text-secondary` `6.76:1`/`4.93:1`).
- **Architecture, Finance & Support baselines:** `plugins/soleur/test/c4-count-parity.test.sh` passes `13/13`; live `expenses.md` verified (`$380.74/mo` fixed COGS floor, `>=$939.85/mo` R&D floor, Better Stack `18/23 -> 19/20` heartbeats, `10/10` uptime, `4 GB/mo` Logs PAYG, Sentry `29` declared / `$75/mo` cap, `web-2` `$22.83/mo` `approved-not-billing`, `W10` EBS `WARN` `p99=344.913ms`); `knowledge-base/support/templates/git-data-unavailable-tester-message.md` defines the canonical Say/Never-Say template contract.

## Problem Statement

Stage-1 PR B + Stage-2 PR C (PR `#14403`) and Stage-2.5a dark prerequisites (PR `#14603`) delivered the dark OpenCode backend substrate, capacity benchmarks, and WBS v2.5 recalibration for `#14404`. Live customer-BYOK enablement remains hard-blocked on triggered `D7` (`#9773`), standalone `OD-08` (`#14514`), post-`2027-01-10` CLO OpenRouter DPA verification (`#14416`), `#14491`, and live spend authorizations.

Four high-leverage Stage-3 packages (`W38`, `W31`, `W39`, `W40`) require `$0.00` external spend and zero live credentials, and retiring them dark now closes four verified gaps: (1) missing `STABLE` read-back RPCs on migrations `208`/`209`/`211`, (2) missing persisted offboarding/300s-checkpoint/CLO legal-hold state and `safe_lifecycle` teardown routes, (3) an internal `"PR D"` label leak in `candidates/[credentialId]/route.ts`, WS provenance dropping/suppression, and unparameterized `delta-v2.pen` copy drift, and (4) absent `W39` exception unit economics and `W40` Segment B OpenRouter BYOK support templates/runbook.

## Proposed Solution

Execute a unified, strictly dark `§Stage-2.5b` slice (`FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`, `$0.00` spend, `TC_VERSION 2.6.2` frozen) in five sequential phases (committed strictly at phase boundaries):

1. **Phase 1 (`W38` DB, Read-Back RPCs, Legal-Hold Erasure & Census/Legal Lockstep):** Additive migration `212_opencode_offboarding_state.sql` (+ `.down.sql`, `verify`, `test/supabase-migrations/212-opencode-offboarding-state.test.ts`), 6 `STABLE` read-back RPCs (`RETURNS SETOF` for nullable rows) + 3 mutating/atomic RPCs (`pg_advisory_xact_lock` in deterministic `ORDER BY workspace_id ASC`), server service wiring (`opencode-offboarding.ts`, `opencode-residency-policy.ts`, `customer-authorization.ts`, `opencode-cap-ledger.ts`, `opencode-credential-lifecycle.ts`, `opencode-telemetry-outbox.ts`), `account-delete.ts` legal-hold pre-check at **step `1.1`** (strict `typeof data === "boolean"`, covering all 14 `users`-FK tables, with `"Jikigai operates Soleur"` attribution) + atomic `pg_advisory_xact_lock`-guarded reverse-FK anonymisation at step `3.9997` (`212 -> 211 -> 209 -> 208 -> 207`), all five census gates (`table-grants.ts` [3 catalog objects], `targets.ts`, `dsar-export-allowlist.ts`, `check-tom4-rls-posture.sh` + `.test.sh`, internal DPA TOM 4/7/17), and operator-confirmed CLO `C1` dark-at-merge DSAR metadata lockstep (`docs/legal/{data-protection-disclosure,gdpr-policy,privacy-policy}.md` using `"zero rendered customer UI while flags remain off and tables remain empty"`, 3 Eleventy mirrors, 3 `LEGAL_DOC_SHAS` entries, `compliance-posture.md` top comment, companion internal v1 audit `2026-12-counsel-review-14404-stage25b.md`).
2. **Phase 2 (`W38` + `W31` Consolidated Read-Back, `safe_lifecycle` API & Copy Projection):** Consolidated `GET /api/services/opencode/status` (`x-soleur-workspace-id` header, minimal customer DTO stripping raw user IDs/HMACs/legal-hold reason/ref, dark short-circuit when `!rolloutEnabled && !hasAnyRows`), zero-row-guarded `safe_lifecycle` local teardown routes (`POST /api/services/credentials/[apiKeyVersionId]/revoke` with SQL tenant-pin + T44 `mode` + `await context.params`, `POST /api/services/opencode/offboard` with owner role + live-version/active-grant Layer-1 filtering + Layer-2 customer checkpoint actions), `SlidingWindowCounter` rate limiting, HTTP-only route exports + Zod v4 `z.strictObject` parsing, server-owned copy/policy projection (`server/opencode-ui-copy-projection.ts` with General-register Layer-4/route-binding copy and `code`-based API error mapping), and `"PR D"` scrub in `candidates/[credentialId]/route.ts`.
3. **Phase 3 (`W31` Dark-Gated Customer UI & WS Provenance Delta):** Two-stage fail-closed `Promise.all` server gate in `dashboard/settings/services/page.tsx` via `rolloutEnabled || presence.hasAnyRows` (0 OpenRouter DOM when dark+empty; `safe_lifecycle_only` recovery controls when dark+non-empty), `ResponsiveModal` `role="alertdialog"` + React 19 `initialFocusRef` extension, `ErrorCard` AA contrast fix (`text-red-300 -> text-red-700 dark:text-red-400`), 7 modular settings components (including shared `<OpencodeNoticeCard>`) + `<OpencodeRefusalBanner>` (reusing `<ErrorCard>`) covering all 18 `delta-v2.pen` frames using `ADR-255` primitives and AA light/dark contrast tokens, expanded static+runtime copy/claim/contrast/OD-02/compliance-claim guard test (stripping JS/TS comments before internal-ID scans while keeping strict zero-tolerance on rendered DOM & live projection output), and WS schema/reducer/chat provenance & 7-code refusal updates (`reduceUsageUpdate` pure StrictMode-safe lattice + `chat-state-machine.ts` + `workflow-lifecycle-bar.tsx`).
4. **Phase 4 (`W39` Unit Economics & `W40` Support Readiness):** Live-recomputed parameterized `W39` model (`knowledge-base/finance/opencode-byok-exception-unit-economics.md`) + `cost-model.md` cross-link, `W40` no-SSH support runbook (`knowledge-base/engineering/operations/runbooks/opencode-byok-support.md`), 4 placeholder-only customer templates under `knowledge-base/support/templates/`, and dark tabletop + automated synthetic fixture dry-run test/evidence registered in `apps/web-platform/test/repo-wide-suites.ts`.
5. **Phase 5 (Architecture, WBS v2.5 Accounting & Verification Gates):** `ADR-349` Stage-2.5b addendum, `model.c4` + `nfr-register.md` updates (`64 MiB -> 512 MiB`, `207-212`), distinct `§Stage-2.5b` actuals window in `opencode-stage3-wbs-v2.5.md`, and full touched verification gates.

## Technical Approach

### Architecture

#### 1. Migration `212_opencode_offboarding_state.sql` Schema, WORM Trigger & RPC Contract

```mermaid
erDiagram
    workspaces ||--o| opencode_offboarding_states : "workspace_id (UNIQUE, RESTRICT)"
    organizations ||--o{ opencode_offboarding_states : "organization_id (RESTRICT)"
    users ||--o{ opencode_offboarding_states : "requested_by_user_id (NULLABLE, RESTRICT)"
    opencode_offboarding_states ||--o{ opencode_offboarding_events : "offboarding_state_id (WORM, RESTRICT)"
    users ||--o{ opencode_offboarding_events : "actor_user_id (NULLABLE, RESTRICT)"
```

- **File headers & preconditions:** File-level `-- LAWFUL_BASIS:` and `-- RETENTION:` headers (matching `211_opencode_request_cap_ledger.sql`), plus `DO $$` `to_regclass` FK preconditions for `organizations`, `workspaces`, `users`, `api_key_versions`, `opencode_residency_policies`, `customer_authorization_grants`, `opencode_budget_policies`, `opencode_cap_reservations`, `opencode_usage_events`.
- **Tables (both `ENABLE ROW LEVEL SECURITY`, NEVER `FORCE`, zero RLS policies, `REVOKE ALL ON TABLE|SEQUENCE ... FROM PUBLIC, anon, authenticated, service_role`, `-- soleur:no-data-api:` sentinels for both tables AND `opencode_offboarding_events_id_seq`, inline `-- LAWFUL_BASIS:` on EVERY column, and explicit `-- RETENTION:` on BOTH tables):**
  1. `public.opencode_offboarding_states` (`-- RETENTION: active/held lifecycle + 90-day post-completion/post-release operational window before pre-enablement purge job; zero rows while dark`):
     - `id uuid PK`, `organization_id uuid NOT NULL FK RESTRICT`, `workspace_id uuid NOT NULL UNIQUE FK RESTRICT`.
     - `requested_by_user_id uuid NULL FK RESTRICT` (`-- LAWFUL_BASIS: Art. 6(1)(b)/(c) GDPR offboarding request; Art. 17 anonymisable`), `requested_by_pseudonym_hmac text NULL` (`-- LAWFUL_BASIS: Art. 6(1)(f) & Art. 17(3)(b)/(e) GDPR ADR-029 pseudonymised accountability`).
     - `overall_status text NOT NULL DEFAULT 'requested' CHECK (IN ('requested','pending','confirmed','failed','unknown'))`, `layer1_local_state`, `layer2_provider_state` (`DEFAULT 'unknown'`), `layer3_settlement_state`, `layer4_retention_state` (each `text NOT NULL CHECK (IN ('pending','confirmed','partial','unknown','failed'))`).
     - `provider_revocation_target_at timestamptz NULL`, `provider_revocation_confirmed_at timestamptz NULL`.
     - Legal-hold columns (`-- LAWFUL_BASIS: Art. 6(1)(c)/(f) GDPR & Art. 17(3)(e) legal-claims preservation`):
       - `legal_hold_active boolean NOT NULL DEFAULT false`
       - `legal_hold_reason_code text NULL CHECK (IS NULL OR IN ('litigation_hold','regulatory_inquiry','dispute_preservation','clo_hold'))`
       - `legal_hold_reference_id text NULL CHECK (IS NULL OR legal_hold_reference_id ~ '^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$')` *(opaque matter reference only; forbids whitespace, `@`, and narrative PII)*
       - `legal_hold_set_at timestamptz NULL`, `legal_hold_released_at timestamptz NULL`
     - `payload_sha256 text NOT NULL CHECK (~ '^[0-9a-f]{64}$')`, `requested_at`, `updated_at`, `completed_at`.
     - Fail-closed SQL `CHECK` constraints:
       - `opencode_offboarding_confirmed_guard_chk`: `overall_status <> 'confirmed' OR (legal_hold_active = false AND layer1_local_state = 'confirmed' AND layer2_provider_state = 'confirmed' AND layer3_settlement_state = 'confirmed' AND layer4_retention_state = 'confirmed' AND completed_at IS NOT NULL)`.
       - `opencode_offboarding_legal_hold_chk`: `(legal_hold_active = false AND (legal_hold_released_at IS NULL OR legal_hold_set_at IS NULL OR legal_hold_released_at >= legal_hold_set_at)) OR (legal_hold_active = true AND legal_hold_reason_code IS NOT NULL AND legal_hold_reference_id IS NOT NULL AND legal_hold_set_at IS NOT NULL AND legal_hold_released_at IS NULL)`.
  2. `public.opencode_offboarding_events` (`-- RETENTION: 7 years pseudonymised per OD-12 / French Code civil Art. 2224 & LPF Art. L102 B; zero rows while dark`; `REVOKE ALL ON SEQUENCE public.opencode_offboarding_events_id_seq FROM PUBLIC, anon, authenticated, service_role`):
     - `id bigint GENERATED ALWAYS AS IDENTITY PK`, `offboarding_state_id uuid NOT NULL FK RESTRICT`, `organization_id uuid NOT NULL FK RESTRICT`, `workspace_id uuid NOT NULL FK RESTRICT`, `actor_user_id uuid NULL FK RESTRICT`, `actor_pseudonym_hmac text NULL`, `event_type text NOT NULL CHECK (IN ('OFFBOARDING_REQUESTED','LOCAL_TEARDOWN_RECORDED','PROVIDER_CHECKPOINT_RECORDED','PROVIDER_REVOCATION_FAILED','SETTLEMENT_CHECKED','LEGAL_HOLD_SET','LEGAL_HOLD_RELEASED','OFFBOARDING_CONFIRMED','OFFBOARDING_FAILED','ART17_ANONYMISED'))`, `overall_status text NOT NULL CHECK (IN ('requested','pending','confirmed','failed','unknown'))`, `payload_sha256 text NOT NULL CHECK (~ '^[0-9a-f]{64}$')`, `created_at timestamptz NOT NULL DEFAULT now()`.
- **WORM trigger function (`25 -> 26` parity):**
  - `public.guard_opencode_offboarding_events_worm()` (`SECURITY DEFINER SET search_path = public, pg_temp`, `REVOKE ALL ... FROM PUBLIC, anon, authenticated, service_role`, `ERRCODE = '42501'`, `app.worm_bypass = '1'` + `NEW.actor_user_id IS NULL` + `(to_jsonb(NEW) - 'actor_user_id') = (to_jsonb(OLD) - 'actor_user_id')`).
  - Trigger `opencode_offboarding_events_worm` (`BEFORE UPDATE OR DELETE ON public.opencode_offboarding_events`).
- **RPC Auth & Grant Rule (ALL 9 RPCs below):** Every RPC uses `LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp`, begins with `IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION ... USING ERRCODE = '42501'; END IF;`, AND explicitly executes `REVOKE ALL ON FUNCTION ... FROM PUBLIC, anon, authenticated;` followed by `GRANT EXECUTE ON FUNCTION ... TO service_role;` (never relying on `auth.uid()` alone, because `anon` has `auth.uid() IS NULL`).
- **`STABLE` `SECURITY DEFINER` read-back RPCs (6 total, `provolatile = 's'`, zero ciphertext, zero WAL writes; nullable single-row RPCs use `RETURNS SETOF` so PostgREST returns `[]` on 0 rows rather than a truthy all-null tuple — TS unwraps `Array.isArray(data) ? (data[0] ?? null) : null` + `typeof row.id === "string"`):**
  1. `public.read_opencode_workspace_presence(p_workspace_id uuid) RETURNS jsonb STABLE` — checks all 8 operational/ledger parent tables across `207`–`212` (`api_key_versions`, `api_key_leases`, `opencode_residency_policies`, `customer_authorization_grants`, `opencode_budget_policies`, `opencode_cap_reservations`, `opencode_usage_events`, `opencode_offboarding_states`).
  2. `public.read_opencode_active_residency_policy(p_workspace_id uuid) RETURNS SETOF public.opencode_residency_policies STABLE` (`LIMIT 1`).
  3. `public.read_opencode_authorization_grants(p_workspace_id uuid, p_grant_id uuid DEFAULT NULL) RETURNS SETOF public.customer_authorization_grants STABLE` — tenant-pinned (`WHERE workspace_id = p_workspace_id AND (p_grant_id IS NULL OR id = p_grant_id)`), serving both single-grant read-back (`p_grant_id` set) and full workspace listing (`p_grant_id IS NULL`).
  4. `public.read_opencode_cap_status(p_workspace_id uuid, p_billing_period_yyyymm text) RETURNS jsonb STABLE` — returns active `opencode_budget_policies` row, current-UTC-period canonical CFO `A` / `A−R` / `R−A` totals (`sum(actual_micro_usd)`, `sum(above_reservation_micro_usd)`, `sum(headroom_delta_micro_usd)`), current-period `overageAboveMonthlyCapMicroUsd` (`GREATEST(0, current_period_effective_exposure - monthly_cap_micro_usd)` for `A > R` budget display without bricking Layer 3 on settled historical rows), AND **cross-period** unsettled/unknown counts (`crossPeriodUnsettledCount` for `status IN ('RESERVED','DISPATCHED')`, `crossPeriodUnknownExposureCount` for `status = 'UNKNOWN_EXPOSURE'`) across ALL billing periods (`SpecFlow H6`, `Arch F4`).
  5. `public.read_opencode_offboarding_state(p_workspace_id uuid) RETURNS SETOF public.opencode_offboarding_states STABLE` (`LIMIT 1`).
  6. `public.has_active_opencode_legal_hold_for_user(p_user_id uuid) RETURNS boolean STABLE` — covers **all 14 `users`-FK tables across `207`–`212`** plus `workspace_members` and `workspace_id = p_user_id` (`opencode_offboarding_states.requested_by_user_id`, `opencode_offboarding_events.actor_user_id`, `api_key_versions.credential_owner_user_id`, `api_key_leases.actor_user_id`, `api_key_lifecycle_events.actor_user_id`, `opencode_residency_policies.updated_by`, `opencode_residency_events.actor_user_id`, `customer_authorization_grants.actor_user_id`, `customer_authorization_events.actor_user_id`, `customer_authorization_receipts.actor_user_id`, `opencode_budget_policies.updated_by`, `opencode_cap_reservations.actor_user_id`, `opencode_cap_events.actor_user_id`, `opencode_usage_events.actor_user_id` — `Arch F1`).
  *(Note: workspace credential version listing uses migration `207`'s existing 20-column non-ciphertext `service_role` `SELECT` grant via `opencode-credential-lifecycle.ts:listWorkspaceVersions` querying `API_KEY_VERSIONS_NON_CIPHERTEXT_COLUMNS` — no redundant RPC needed.)*
- **Mutating `SECURITY DEFINER` RPCs (3 total, `VOLATILE`, `service_role` only; all acquire `PERFORM pg_advisory_xact_lock(hashtext('opencode_offboarding:' || v_ws_id::text))` over candidate `workspace_id`s in deterministic `ORDER BY workspace_id ASC` before checking/mutating state to close phantom-INSERT TOCTOU and multi-workspace AB-BA deadlocks — `Arch F2`):**
  1. `public.upsert_opencode_offboarding_state(...) RETURNS public.opencode_offboarding_states` — acquires workspace advisory lock, enforces `public.is_workspace_owner(p_workspace_id, p_actor_user_id)` (`CLO C5`), verifies `(organization_id, workspace_id)` ownership, preserves original `requested_at` / `provider_revocation_target_at` on idempotent re-request, refuses `confirmed` while `legal_hold_active = true` or any layer != `confirmed`, and appends WORM `opencode_offboarding_events`.
  2. `public.set_opencode_legal_hold(p_organization_id uuid, p_workspace_id uuid, p_hold_active boolean, p_reason_code text, p_reference_id text, p_actor_pseudonym_hmac text, p_payload_sha256 text) RETURNS public.opencode_offboarding_states` — internal CLO/service-role only (never customer-callable), acquires workspace advisory lock, verifies `EXISTS (SELECT 1 FROM public.workspaces WHERE id = p_workspace_id AND organization_id = p_organization_id)`, refuses empty dark workspaces (`42501`) when `hasAnyRows = false`, forces `overall_status = 'pending'` & `completed_at = NULL` when setting hold, and appends WORM `LEGAL_HOLD_SET`/`LEGAL_HOLD_RELEASED`.
  3. `public.anonymise_opencode_all_with_legal_hold_guard(p_user_id uuid) RETURNS integer` — **single atomic Postgres transaction** invoked at `account-delete.ts` step `3.9997` that collects all candidate `workspace_id`s across all 14 `users`-FK tables in `ORDER BY workspace_id ASC`, acquires `pg_advisory_xact_lock` per workspace, re-asserts `NOT public.has_active_opencode_legal_hold_for_user(p_user_id)` (refusing with `42501` `opencode_legal_hold_active` if true), runs the inlined migration-212 anonymisation `UPDATE`s (`opencode_offboarding_states.requested_by_user_id = NULL` and `opencode_offboarding_events.actor_user_id = NULL` bracketed by `PERFORM set_config('app.worm_bypass', '1', true); ... PERFORM set_config('app.worm_bypass', '', true);` — `Arch F3`), and then runs `anonymise_opencode_cap_ledger` -> `anonymise_opencode_customer_authorization` -> `anonymise_opencode_residency_policy` -> `anonymise_opencode_credential_lifecycle` (`212 -> 211 -> 209 -> 208 -> 207`).
- **`account-delete.ts` integration (`CLO C7` / `SpecFlow B2` / `CPO C5` / `CMO F5` / `TS #5`):**
  - **Step `1.1`** (immediately after email confirmation in step `1`, strictly BEFORE step `1.2` `readOtherMembers` and step `1.3` `recordWorkspaceTreeErasureRequestWithRetry`): call `service.rpc("has_active_opencode_legal_hold_for_user", { p_user_id: userId })`. Strictly narrow `if (holdErr || typeof holdActive !== "boolean")` fail-closed (emitting `reportSilentFallback(null, { feature: "account-delete", op: "opencode-legal-hold-check", ... })` and returning `{ success: false, error: "Account deletion could not be verified right now. Please try again." }`). If `holdActive === true`, emit `reportSilentFallback(null, { feature: "account-delete", op: "opencode-legal-hold-pause", ... })` and return `{ success: false, error: "Self-serve account deletion is temporarily paused due to an active legal preservation hold (GDPR Art. 17(3)(e)). Contact legal@jikigai.com (Jikigai operates Soleur) to request review or erasure of non-held personal data. Under GDPR Art. 12(4), you may also lodge a complaint with a supervisory authority (such as the CNIL) or seek a judicial remedy." }` (rendered verbatim in existing `DeleteAccountDialog` `<p role="alert">` with `Cancel` active; zero `legal_hold_reason_code` or `legal_hold_reference_id` leakage, 0 destructive steps, 0 `auth.admin.deleteUser`).
  - **Step `3.9997`**: call `service.rpc("anonymise_opencode_all_with_legal_hold_guard", { p_user_id: userId })`, keeping happy-path `{ success: true }` unchanged.

#### 2. Next.js Rendering, Client Boundaries & Non-Probing API Order (`soleur:nextjs-react`)

- **Framework versions:** `next: ~16.4.6`, `react: ^19.1.0`, App Router (`apps/web-platform/app/`). Client/server import boundaries are enforced statically over `^server/` by `apps/web-platform/.dependency-cruiser.cjs` (do **not** use `import "server-only"`, which is not installed in `apps/web-platform/package.json`). Shared serializable DTO/copy interfaces live in `apps/web-platform/lib/opencode-ui-types.ts`.
- **Two-stage fail-closed SSR in `apps/web-platform/app/(dashboard)/dashboard/settings/services/page.tsx` (`TS #6`, `CPO C1`, `SpecFlow B1`):**
  - Dynamic RSC (`cookies()` via `createClient()`), zero cross-request cache.
  - **Stage 1:** `Promise.all([apiKeysQuery, resolveActiveWorkspace(user.id, service).catch(() => ({ ok: false as const, reason: "db-error" as const }))])` — `apiKeysQuery` never rejects due to workspace/OpenCode errors.
  - **Stage 2 (only when `active.ok`):** `Promise.all([resolveWorkspaceOrganizationIdFromDb(active.workspaceId).then((orgId) => (orgId ? isOpencodeOpenRouterByokEnabled(orgId).catch(() => false) : false)).catch(() => false), readOpencodeWorkspacePresence(active.workspaceId).catch(() => EMPTY_PRESENCE), readFreshWorkspaceMembershipRoleFromDb(user.id, active.workspaceId).catch(() => ({ ok: false as const, code: "MEMBERSHIP_UNKNOWN" as const }))])` (mirroring failures via `reportSilentFallback(null, ...)` in `server/opencode-offboarding.ts`, keeping the 13 Connected Services cards always rendered).
  - Visibility matrix:
    - `!rolloutEnabled && !presence.hasAnyRows` (100% of dark zero-row workspaces): renders **zero** OpenRouter DOM, **zero** client fetches, and the exact 13 `CONNECTED_SERVICES_UI_PROVIDERS` cards (`PROVIDER_CONFIG.openrouter.rolloutHidden === true` untouched).
    - `!rolloutEnabled && presence.hasAnyRows` (active partner during emergency kill-switch rollback): mounts `<OpencodeByokSettingsSection mode="safe_lifecycle_only" ... />` showing ONLY Frame `01` unavailable notice (zero Connect/Configure CTAs), `Check saved status`, local key revoke/delete (Frame `06`), grant withdrawal, and 4-layer offboarding panel (Frame `09`).
    - `rolloutEnabled === true`: mounts `<OpencodeByokSettingsSection mode="full" ... />` (role-scoped for `owner` vs `member` vs `credential_owner`).
- **New Route Handlers (`export const dynamic = "force-dynamic"`, HTTP-only exports per `cq-nextjs-route-files-http-only-exports`, `Cache-Control: no-store`, Zod v4 `z.strictObject` body parsing, `SlidingWindowCounter` rate limit, all `reportSilentFallback` calls routed through `server/opencode-offboarding.ts` so `opencode-observability-op-contract.test.ts` stays bidirectionally green):**
  1. `GET /api/services/opencode/status` (reads `x-soleur-workspace-id` UUID header):
     - Order: `verifiedUserId` (401) -> `statusLimiter.isAllowed` (429) -> validate `x-soleur-workspace-id` UUID (400) -> `readFreshWorkspaceMembershipRoleFromDb` (403, non-probing BEFORE org/flag lookup) -> `resolveWorkspaceOrganizationIdFromDb` (403) -> `Promise.all([isOpencodeOpenRouterByokEnabled(orgId), readOpencodeWorkspacePresence(workspaceId)])`.
     - **Fail-closed presence error (`Arch F5`):** If `readOpencodeWorkspacePresence` errors, return `503 { error: "Status could not be confirmed.", code: "opencode_status_unavailable" }` (`Cache-Control: no-store`) — never silently coerce to `200 { hasAnyRows: false }`.
     - **Dark short-circuit (`CLO C4`):** If `!rolloutEnabled && !presence.hasAnyRows`, return `200 { rolloutEnabled: false, hasAnyRows: false, policyProjection: null, status: null }` immediately with **0** additional RPCs and **0** OpenRouter copy leakage.
     - Otherwise execute pure `STABLE` reads and return a **minimal customer DTO (`AP-01`)** stripping `requested_by_user_id`, `requested_by_pseudonym_hmac`, `actor_user_id`, `actor_pseudonym_hmac`, `legal_hold_reason_code`, and `legal_hold_reference_id`, exposing only `viewerRole`, per-version `canDeleteLocal`/`canRevokeLocal`, boolean `legalHoldActive`, cross-period cap/hold status, 4-layer offboarding states, and `buildOpencodeUiCopyProjection()`.
  2. `POST /api/services/credentials/[apiKeyVersionId]/revoke`:
     - Uses Next.js 16.4 async params (`context: { params: Promise<{ apiKeyVersionId: string }> }`, `await context.params`).
     - Order: `validateOrigin`/`rejectCsrf` -> `verifiedUserId` (401) -> `revokeLimiter.isAllowed` (429) -> validate `apiKeyVersionId` UUID + Zod `z.strictObject({ workspaceId: z.uuid(), mode: z.enum(["revoke_local", "delete_local"]) })` (400) -> `readFreshWorkspaceMembershipRoleFromDb` (403, non-probing) -> `resolveWorkspaceOrganizationIdFromDb` (403) -> `readOpencodeWorkspacePresence` (503 fail-closed on RPC error if `!rolloutEnabled`) -> `assertSafeLifecycleAllowed({ rolloutEnabled, presence })` (403 `provider_rollout_hidden`, 0 DB writes when dark+empty) -> tenant-pinned version check (`id = apiKeyVersionId AND workspace_id = workspaceId AND organization_id = organizationId`, 404 if absent) -> `revokeOrDeleteLocal` (preserving T44 SQL role enforcement) -> return independent read-back (`localState`, `providerState: "unknown"`).
  3. `POST /api/services/opencode/offboard`:
     - Order: `validateOrigin`/`rejectCsrf` -> `verifiedUserId` (401) -> `offboardLimiter.isAllowed` (429) -> Zod `z.strictObject({ workspaceId: z.uuid(), action: z.enum(["start", "confirm_provider_revoked", "report_provider_failed", "recheck"]) })` (400) -> `readFreshWorkspaceMembershipRoleFromDb` -> require `membership.role === "owner"` (403) -> `resolveWorkspaceOrganizationIdFromDb` (403) -> `readOpencodeWorkspacePresence` (503 fail-closed on RPC error if `!rolloutEnabled`) -> `assertSafeLifecycleAllowed({ rolloutEnabled, presence })` (403 `provider_rollout_hidden`, 0 DB writes when dark+empty) -> on `start`, filter Layer-1 teardown strictly to **live** credential versions (`status IN ('CANDIDATE_UNVALIDATED','STORED_INACTIVE','ACTIVE')`, avoiding SQLSTATE `22023` on terminal rows) and **active** grants (`status === 'ACTIVE'`, avoiding overwriting `EXPIRED`/`CONSUMED` grants — `Arch F4`) -> evaluate Layer-3 cross-period settlement + Layer-4 retention/legal-hold posture -> persist via `upsert_opencode_offboarding_state`.
  4. `POST /api/services/candidates/[credentialId]/route.ts:137`: scrub `"Broker validation execution requires PR D provider qualification enablement"` -> `"Credential validation is not enabled for this workspace yet."`, preserving `code: "broker_validation_not_armed"` and HTTP `503`.
  *(Note: existing `POST /api/services/grants/[grantId]/withdraw/route.ts` is intentionally untouched in this slice — it already fails closed with `403` and 0 DB writes via migration `209` RPC when no grant exists.)*

#### 3. Explicit 18-Frame -> `W31` Component Mapping, `ADR-255` & WCAG 2.2 AA Contrast Contract

| Frames (`delta-v2.pen`) | Component File (`"use client"` leaf) | Key Flows, Accessibility & Exit Contracts |
|---|---|---|
| `01` (R1 Unavailable / L1+L3 hold / kill-switch) | `components/settings/opencode/opencode-byok-settings-section.tsx` | Orchestrates `full` vs `safe_lifecycle_only` mode; `View status`, `Return to Connected Services` (collapses sub-panel & focuses heading when already on `/dashboard/settings/services`), `Contact Support` (`mailto:hello@soleur.ai`); zero Connect CTA; failed `Check saved status` clears stale green badges and shows `"Status could not be confirmed"`. |
| `02`, `02b`, `02c`, `04`, `04b` (2-step Connect, Layer 2, R2 Rejection) | `components/settings/opencode/opencode-connect-wizard.tsx` | Layer 1 (4 notices + L1/L3 hold) uncollapsed pre-action; Layer 2 (`02b`) toggled via `<Button type="button" aria-expanded aria-controls>` -> `role="region"`; key input `type="password"`, `autoComplete="off"`, `spellCheck={false}`, `data-sentry-mask`, placeholder `your-openrouter-key-here`, zero storage persistence, cleared on submit/error/unmount; all 7 Step-2 checkboxes default unchecked; handles no-repo-connected state, `503 broker_validation_not_armed` holding state, `15m`/`24h` TTL expiry reset; `04b` (timeout/429) omits `Start fresh validation` (`DS-13`). |
| `03`, `04`, `04b`, `07` (Rotation, Runtime R2, R4 Lifecycle Failed) | `components/settings/opencode/opencode-rotation-status-card.tsx` | Role-scoped (`canRevokeLocal` / `canDeleteLocal`), zero server-side rollback (`T45`), zero `"Retry update"` (`DS-13`), `Check saved status` local read-back only, independent local/provider/lease/effective-key badges. |
| `05`, `05b` (R3 Pre/Post-Dispatch Route Mismatch & `attempts>1`) | `components/settings/opencode/opencode-notice-card.tsx` (shared `<OpencodeNoticeCard variant="route_mismatch">`) | All 5 separately named controls wired to concrete targets: `Review binding` (scrolls/focuses binding/residency status), `Cancel` (invokes optional `onCancelRun` or renders truthfully disabled when no run is active), `Erase` (opens delete/offboarding flow), `Return to Connected Services` (collapses panel & focuses heading), `Contact Support` (`mailto:hello@soleur.ai`); General-register route-binding copy from projection (`CMO F3`). |
| `06`, `07` (Confirm Local Key Deletion / Partial Read-Back) | `components/settings/opencode/opencode-delete-dialog.tsx` | Built on extended `ResponsiveModal` (`role="alertdialog"`, `closeOnBackdrop={false}`, React 19 `initialFocusRef` pinned to `Cancel` safe default ahead of mobile Close button, in-flight `ADR-255` modal lock, `modal` prop on buttons, `AbortSignal.timeout(PENDING_WATCHDOG_MS)`), displays post-delete `local: deleted`, `provider: unknown` + 300s OpenRouter revocation notice. |
| `08`, `08b` (R5 Safety Check Unavailable Pre/Post-Dispatch) | `components/settings/opencode/opencode-notice-card.tsx` (shared `<OpencodeNoticeCard variant="safety_pause">`) | All 6 separately named controls wired to concrete targets: `Check saved status` (re-reads `GET /api/services/opencode/status`), `View incident status` (projection-provided status URL or inline status timestamp + `mailto:hello@soleur.ai` fallback — zero dead `#` link), `Cancel run` (invokes optional `onCancelRun` or disabled when idle), `Erase data` (opens delete/offboarding flow), `Return to Connected Services`, `Contact Support`; never claims alert delivery. |
| `09`, `07` (Cohort, Support & 4-Layer Offboarding) | `components/settings/opencode/opencode-offboarding-panel.tsx` | 30-day cohort window, Mon–Fri `09:00–18:00 CET/CEST` non-SLA operational support notice, independent 4-layer badges, Layer-2 customer actions (`Confirm OpenRouter key revoked` / `Report revocation issue`), plain-language General-register Layer-4 continuing-retention copy (7d Supabase / 0 Hetzner / `512 MiB` outbox / 7y pseudonymized audit; `CMO F3`), and explicit Art. 12(4) `legal_hold` pause banner linking `legal@jikigai.com` (`Jikigai operates Soleur`, `CMO F5`). |
| `10`, `11`, `11b` (R6 BYOK Budget, Overage, UNKNOWN/402/429) | `components/settings/opencode/opencode-budget-panel.tsx` | UTC calendar-month USD cap (default `$0.00`), `"stop new requests"` plain-language copy, canonical CFO `A` / `A−R` / `R−A` math with General-register labels (`"Usage above reservation"`, `"Remaining headroom"`), 4-part `A > R` clearance rule, cross-month open holds, `"Spend unavailable"` for `null`/`unavailable` (never `$0.00`), distinct Soleur `403` vs OpenRouter `402` vs `429`, blocked control paired with `aria-describedby`. |
| `12` (Soleur-Managed Execution Coming Later) | `components/settings/opencode/opencode-notice-card.tsx` (shared `<OpencodeNoticeCard variant="managed_coming_later">`) | Isolated `aria-labelledby` region, verbatim `CLO L4` holding notice, **zero** active CTA and **zero** public prices (`CMO F2`), 10-year `Code de commerce` Art. L123-22 vs 7-year BYOK retention distinction. |
| Chat runtime (`01`, `04`, `05`, `07`, `08`, `10`, `11`, `11b`) | `components/chat/opencode-refusal-banner.tsx` (reusing `components/ui/error-card.tsx`) + `chat-surface.tsx` + `workflow-lifecycle-bar.tsx` | Reuses `<ErrorCard>` (`text-red-300 -> text-red-700 dark:text-red-400` fixed once in `error-card.tsx`) with exhaustive `const _exhaustive: never` switch over `OpencodeRefusalErrorCode` and zero `DS-13` `onRetry={reconnect}` button; pure `reduceUsageUpdate` sticky lattice (`unavailable > estimated > reported`) + bounded `seenUsageEventIds` (StrictMode-safe, resets on conversation switch, preserved across `reconcileCost`); removes `totalCostUsd > 0` suppression when `costProvenance === "unavailable"` across all 4 chat surfaces including `WorkflowLifecycleBar` (`costProvenance` added to `WorkflowLifecycleState` `"active"` arm). |

- **7 Exact WS OpenCode Refusal `WSErrorCode` Literals (`export const OPENCODE_REFUSAL_ERROR_CODES = [...] as const` in `lib/types.ts`, spread into `errorSchema.errorCode` in `lib/ws-zod-schemas.ts`):**
  `opencode_unavailable` (R1), `opencode_credential_rejected` (R2), `opencode_route_mismatch` (R3), `opencode_lifecycle_incomplete` (R4), `opencode_safety_check_unavailable` (R5), `opencode_byok_cap_exceeded` (R6 / `402`), `opencode_unknown_exposure` (R6 `UNKNOWN_EXPOSURE` hold).
  - **WS reducer contract (`lib/ws-client.ts`):** Keep WebSocket open (no `teardown()`), dispatch `mark_last_user_unanswered` for pre-dispatch refusals (`opencode_unavailable`, `opencode_credential_rejected`, `opencode_route_mismatch`, `opencode_safety_check_unavailable`, `opencode_byok_cap_exceeded`), set structured `lastError` with `action: { label: "View status", href: "/dashboard/settings/services" }`, and **`return` early** (zero duplicate raw `Error: ...` assistant bubble). Widen `sendMessage` clear at `ws-client.ts:2248` to `isAuthModeErrorCode(prev.code) || isOpencodeRefusalErrorCode(prev.code)`; never render `onRetry={reconnect}` on `<OpencodeRefusalBanner>`.
- **AA Contrast & `ADR-255` Tokens (`UX C4–C6`):**
  - `text-soleur-accent-gold-text` (`5.26:1` on `#f4eedf`) on **all** normal gold text (`<=16px`) + `hover:text-soleur-text-primary`; `text-soleur-text-secondary` (never `text-soleur-text-muted`) on load-bearing disclosures; paired `text-amber-800 dark:text-amber-400`, `text-red-700 dark:text-red-400`, `text-emerald-800 dark:text-emerald-400`; `<Button type="button" ...>`, `loading={pending}`, `loadingLabel` without trailing `…`, `min-h-11`, `<NavLink>` / `usePendingRouter`, `<span className="sr-only"> (opens in new tab)</span>`.

### Files to Create

- `apps/web-platform/supabase/migrations/212_opencode_offboarding_state.sql`
- `apps/web-platform/supabase/migrations/212_opencode_offboarding_state.down.sql`
- `apps/web-platform/supabase/verify/212_opencode_offboarding_state.sql`
- `apps/web-platform/server/opencode-offboarding.ts`
- `apps/web-platform/server/opencode-ui-copy-projection.ts`
- `apps/web-platform/lib/opencode-ui-types.ts`
- `apps/web-platform/app/api/services/opencode/status/route.ts`
- `apps/web-platform/app/api/services/credentials/[apiKeyVersionId]/revoke/route.ts`
- `apps/web-platform/app/api/services/opencode/offboard/route.ts`
- `apps/web-platform/components/settings/opencode/opencode-byok-settings-section.tsx`
- `apps/web-platform/components/settings/opencode/opencode-connect-wizard.tsx`
- `apps/web-platform/components/settings/opencode/opencode-rotation-status-card.tsx`
- `apps/web-platform/components/settings/opencode/opencode-notice-card.tsx`
- `apps/web-platform/components/settings/opencode/opencode-delete-dialog.tsx`
- `apps/web-platform/components/settings/opencode/opencode-offboarding-panel.tsx`
- `apps/web-platform/components/settings/opencode/opencode-budget-panel.tsx`
- `apps/web-platform/components/chat/opencode-refusal-banner.tsx`
- `apps/web-platform/test/supabase-migrations/212-opencode-offboarding-state.test.ts`
- `apps/web-platform/test/opencode-offboarding-state.test.ts`
- `apps/web-platform/test/api-opencode-safe-lifecycle.test.ts`
- `apps/web-platform/test/components/settings/opencode-byok-surfaces.test.tsx`
- `apps/web-platform/test/opencode-ui-copy-guard.test.ts`
- `apps/web-platform/test/opencode-ws-provenance-client.test.tsx`
- `apps/web-platform/test/opencode-w40-support-dry-run.test.ts`
- `knowledge-base/legal/audits/2026-12-counsel-review-14404-stage25b.md`
- `knowledge-base/finance/opencode-byok-exception-unit-economics.md`
- `knowledge-base/engineering/operations/runbooks/opencode-byok-support.md`
- `knowledge-base/engineering/operations/references/opencode-w40-dark-dry-run-evidence.md`
- `knowledge-base/support/templates/opencode-byok-cohort-activation-and-day14-30.md`
- `knowledge-base/support/templates/opencode-byok-cap-block-and-unknown-exposure.md`
- `knowledge-base/support/templates/opencode-byok-incident-and-4h-update.md`
- `knowledge-base/support/templates/opencode-byok-offboarding-multistate-readback.md`

### Files to Edit

- `apps/web-platform/server/opencode-residency-policy.ts`
- `apps/web-platform/server/customer-authorization.ts`
- `apps/web-platform/server/opencode-cap-ledger.ts`
- `apps/web-platform/server/opencode-credential-lifecycle.ts`
- `apps/web-platform/server/opencode-telemetry-outbox.ts`
- `apps/web-platform/server/account-delete.ts`
- `apps/web-platform/server/dsar-export-allowlist.ts`
- `apps/web-platform/app/api/services/candidates/[credentialId]/route.ts`
- `apps/web-platform/app/(dashboard)/dashboard/settings/services/page.tsx`
- `apps/web-platform/components/ui/error-card.tsx` (`text-red-300 -> text-red-700 dark:text-red-400` AA contrast fix for `<OpencodeRefusalBanner>` reuse)
- `apps/web-platform/components/ui/responsive-modal.tsx`
- `apps/web-platform/lib/types.ts`
- `apps/web-platform/lib/ws-zod-schemas.ts`
- `apps/web-platform/lib/ws-client.ts`
- `apps/web-platform/lib/chat-state-machine.ts`
- `apps/web-platform/components/chat/chat-surface.tsx`
- `apps/web-platform/components/chat/workflow-lifecycle-bar.tsx`
- `apps/web-platform/lib/legal/legal-doc-shas.ts` (3 dark-at-merge DSAR metadata hashes only — `TC_VERSION 2.6.2` untouched)
- `apps/web-platform/test/rls-fuzz/table-grants.ts` (all 3 catalog objects: 2 tables + 1 sequence)
- `apps/web-platform/test/rls-fuzz/targets.ts`
- `apps/web-platform/test/opencode-observability-op-contract.test.ts`
- `apps/web-platform/test/light-theme-tokenization.test.tsx`
- `apps/web-platform/test/repo-wide-suites.ts` (register `test/opencode-w40-support-dry-run.test.ts` in `REPO_WIDE_SUITES`)
- `apps/web-platform/test/helpers/account-delete-ledger-fakes.ts` (add `OPENCODE_LEGAL_HOLD_RPC` / `OPENCODE_LEGAL_HOLD_CLEAR = { data: false, error: null }`)
- `apps/web-platform/test/account-delete.test.ts`
- `apps/web-platform/test/account-delete-workspace-tree-erasure-request.test.ts`
- `apps/web-platform/test/account-delete-git-data-ledger.test.ts`
- `apps/web-platform/test/account-delete-git-data-ledger-arming.test.ts`
- `apps/web-platform/test/server/account-delete-sentry-mirror.test.ts`
- `apps/web-platform/test/customer-authorization.test.ts` (update 3 `readGrant` mocks to tenant-pinned `(workspaceId, grantId)`)
- `apps/web-platform/test/opencode-cap-ledger.test.ts` (add `readCapStatus` to `OpencodeCapLedgerDb` mock fixtures)
- `apps/web-platform/test/opencode-credential-lifecycle.test.ts` (add `listWorkspaceVersions` to `OpencodeCredentialLifecycleDb` mock fixtures)
- `scripts/check-tom4-rls-posture.sh`
- `scripts/check-tom4-rls-posture.test.sh`
- `docs/legal/data-protection-disclosure.md` (CLO C1 minimal dark-at-merge DSAR metadata `11 -> 13` tables / `207-212` only)
- `docs/legal/gdpr-policy.md` (CLO C1 minimal dark-at-merge DSAR metadata `11 -> 13` tables / `207-212` only)
- `docs/legal/privacy-policy.md` (CLO C1 minimal dark-at-merge DSAR metadata `11 -> 13` tables / `207-212` only)
- `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` (Eleventy mirror parity for CLO C1)
- `plugins/soleur/docs/pages/legal/gdpr-policy.md` (Eleventy mirror parity for CLO C1)
- `plugins/soleur/docs/pages/legal/privacy-policy.md` (Eleventy mirror parity for CLO C1)
- `knowledge-base/legal/compliance-posture.md` (dated top-of-file HTML comment conditioned on PR `#14629` merge; `## Vendor DPA Status` untouched)
- `knowledge-base/legal/data-processing-agreement-template.md` (Schedule 4 TOM 4 `12 -> 14`, TOM 7 `25 -> 26` WORM + `6 -> 7` mutable dark tables + `2026-12-24` Custodian Metadata note, TOM 17 Art. 17(3)(e) note + `12-month -> 10-year` Art. L123-22 fix)
- `knowledge-base/project/specs/feat-opencode-stage3-dark-prep/spec.md` (brief dated CLO `C1` reconciliation note aligning DSAR metadata lockstep with `TC_VERSION 2.6.2` freeze)
- `knowledge-base/finance/cost-model.md`
- `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/nfr-register.md`
- `knowledge-base/engineering/operations/references/opencode-stage3-wbs-v2.5.md`

### Implementation Phases

#### Phase 1: `W38` Database, `STABLE` Read-Back RPCs, Legal-Hold Erasure & Census/Legal Lockstep

- Author `212_opencode_offboarding_state.sql` (per-column `-- LAWFUL_BASIS:`, table-level `-- RETENTION:`, opaque regex on `legal_hold_reference_id`, `opencode_offboarding_confirmed_guard_chk`, `opencode_offboarding_legal_hold_chk`, `guard_opencode_offboarding_events_worm`, 6 `STABLE` read-back RPCs using `RETURNS SETOF` for nullable rows including `read_opencode_authorization_grants(p_workspace_id, p_grant_id DEFAULT NULL)` and all 14 `users`-FK tables in `has_active_opencode_legal_hold_for_user`, 3 mutating/atomic RPCs using `pg_advisory_xact_lock` in `ORDER BY workspace_id ASC` with migration-212 anonymisation `UPDATE`s + `set_config('app.worm_bypass', '', true)` reset inlined in `anonymise_opencode_all_with_legal_hold_guard`, explicit `REVOKE ALL ... FROM PUBLIC, anon, authenticated` + `GRANT EXECUTE ... TO service_role`), `.down.sql` (two-phase empty-table refusal guard), `verify/212_opencode_offboarding_state.sql`, and `test/supabase-migrations/212-opencode-offboarding-state.test.ts` (parity with `207`–`211`).
- Author `server/opencode-offboarding.ts` (no `import "server-only"`) and wire real `STABLE` RPC reads (`SETOF` unwrap + `typeof row.id === "string"`) into `opencode-residency-policy.ts`, `customer-authorization.ts` (tenant-pinned `(workspaceId, grantId)` via `read_opencode_authorization_grants`), `opencode-cap-ledger.ts` (cross-period unsettled/unknown counts), and `opencode-credential-lifecycle.ts` (`listWorkspaceVersions` via migration `207`'s 20-column `service_role` `SELECT` grant); register all new `feature:op` entries in `OPENCODE_OBSERVABILITY_OP_REGISTRY`; update DB mocks in `customer-authorization.test.ts`, `opencode-cap-ledger.test.ts`, and `opencode-credential-lifecycle.test.ts`.
- Update `account-delete.ts` (`has_active_opencode_legal_hold_for_user` at **step `1.1`** with strict `typeof holdActive !== "boolean"` fail-closed guard + Art. 12(4) pause message including `"Jikigai operates Soleur"` attribution; `anonymise_opencode_all_with_legal_hold_guard` at step `3.9997`), update `test/helpers/account-delete-ledger-fakes.ts` + sibling `account-delete*.test.ts` suites, update all five census files (`table-grants.ts` [3 objects], `targets.ts`, `dsar-export-allowlist.ts`, `check-tom4-rls-posture.sh` + `.test.sh`, internal DPA TOM 4/7/17), and apply operator-confirmed CLO `C1` dark-at-merge DSAR metadata lockstep (`docs/legal/{data-protection-disclosure,gdpr-policy,privacy-policy}.md` phrased as `"zero rendered customer UI while flags remain off and tables remain empty"` with zero offering/model/UI GTM terms, 3 Eleventy mirrors, 3 `LEGAL_DOC_SHAS` entries, `compliance-posture.md` top comment, `2026-12-counsel-review-14404-stage25b.md`, plus `spec.md` CLO `C1` reconciliation note).
- **Phase 1 exit verification (run before Phase 2):** `bash apps/web-platform/scripts/lint-migration-api-grants.sh --from-pr-diff`, `bash apps/web-platform/scripts/lint-migration-fk-preconditions.sh`, `bash scripts/check-tom4-rls-posture.sh`, `bash scripts/check-tom4-rls-posture.test.sh`, `bash apps/web-platform/scripts/check-tc-document-sha.sh`, `bash scripts/lint-legal-mirror-drift-baseline.sh`, and Vitest on `test/supabase-migrations/212-opencode-offboarding-state.test.ts`, `opencode-offboarding-state.test.ts`, `account-delete*.test.ts`, `server/account-delete-sentry-mirror.test.ts`, `customer-authorization.test.ts`, `opencode-cap-ledger.test.ts`, `opencode-credential-lifecycle.test.ts`, `opencode-observability-op-contract.test.ts`, `dsar-allowlist-completeness.test.ts`, `legal-doc-consistency.test.ts`, `legal-doc-shas-guard.test.ts`.

#### Phase 2: `W38` + `W31` Consolidated Read-Back, `safe_lifecycle` API & Copy Projection

- Author `lib/opencode-ui-types.ts` and `server/opencode-ui-copy-projection.ts` (reading `OPENCODE_PRODUCTION_ROUTES` and `OPENCODE_OUTBOX_DEFAULT_MAX_BYTES`, owning verified `google-vertex/global` / `7d` / OD-12 backup descriptors in General-register plain language including Layer-4 retention & route-binding copy, and providing `code`-based API error mapping).
- Author `GET /api/services/opencode/status`, `POST /api/services/credentials/[apiKeyVersionId]/revoke` (`await context.params`), and `POST /api/services/opencode/offboard` (live-version/active-grant Layer-1 filtering, Layer-2 customer checkpoint actions) with HTTP-only exports, Zod v4 `z.strictObject`, `SlidingWindowCounter`, `Cache-Control: no-store`, fail-closed `503` on presence-RPC error, and dark zero-row short-circuit/refusal.
- Scrub `"PR D"` from `apps/web-platform/app/api/services/candidates/[credentialId]/route.ts:137` preserving `code: "broker_validation_not_armed"` and HTTP `503`.
- **Phase 2 exit verification:** `api-opencode-safe-lifecycle.test.ts` and `test/api-services-candidates.test.ts`.

#### Phase 3: `W31` Dark-Gated Customer UI Surfaces & WebSocket Provenance Delta

- Gate `app/(dashboard)/dashboard/settings/services/page.tsx` via two-stage fail-closed `Promise.all` + `rolloutEnabled || presence.hasAnyRows` (0 OpenRouter DOM when dark+empty; `safe_lifecycle_only` recovery controls when dark+non-empty).
- Update `components/ui/error-card.tsx` (`text-red-300 -> text-red-700 dark:text-red-400`) and extend `components/ui/responsive-modal.tsx` (`role?: "dialog" | "alertdialog"`, React 19 `initialFocusRef?: RefObject<HTMLElement | null>` prioritized ahead of mobile sticky Close via latest-ref inside `[open, mounted]`).
- Implement the 7 modular settings surfaces under `components/settings/opencode/*` (sharing `<OpencodeNoticeCard>` across Frames `05`/`05b`, `08`/`08b`, and `12`) + `components/chat/opencode-refusal-banner.tsx` (reusing `<ErrorCard>`) covering all 18 `delta-v2.pen` frames with `ADR-255` primitives, `opencode-connect-wizard.tsx` credential input hygiene, concrete Frame `05`/`08` handlers, `"Jikigai operates Soleur"` legal-hold attribution, and paired light/dark AA contrast tokens.
- Extend `lib/types.ts` (`OPENCODE_REFUSAL_ERROR_CODES`), `lib/ws-zod-schemas.ts`, `lib/ws-client.ts` (pure StrictMode-safe `reduceUsageUpdate` sticky lattice + bounded `seenUsageEventIds` + `reconcileCost` preservation + widened `sendMessage` clear), `lib/chat-state-machine.ts` (`WorkflowLifecycleState.costProvenance`), `components/chat/chat-surface.tsx`, and `components/chat/workflow-lifecycle-bar.tsx`.
- Add `opencode-byok-surfaces.test.tsx`, `opencode-ui-copy-guard.test.ts` (stripping JS/TS comments before internal-ID source scans while enforcing zero-tolerance on rendered DOM & live projection output, `OD-02` offering-isolation, and `brand-guide.md` banned compliance claims), `opencode-ws-provenance-client.test.tsx`, and register new UI files in `test/light-theme-tokenization.test.tsx`.
- **Phase 3 exit verification:** `check-button-primitive-sweep.sh`, `check-nav-channel-sweep.sh`, and Vitest on `opencode-byok-surfaces.test.tsx`, `connected-services-content.test.tsx`, `opencode-ui-copy-guard.test.ts`, `opencode-ws-provenance-client.test.tsx`, `light-theme-tokenization.test.tsx`, `ws-zod-schemas.test.ts`, `ws-usage-update.test.ts`, `ws-client*.test.ts*`, `chat-state-machine*.test.ts`, `chat-surface*.test.tsx`.

#### Phase 4: `W39` Parameterized Unit Economics & `W40` Support Readiness

- Recompute via Python and author `knowledge-base/finance/opencode-byok-exception-unit-economics.md` live from `expenses.md` and `opencode-w10-capacity-results.md`, and append a dated cross-link note in `cost-model.md` (preserving all historical dated review notes verbatim).
- Author `knowledge-base/engineering/operations/runbooks/opencode-byok-support.md` (zero-SSH primary probes, CET/CEST business hours, CTO escalation, holiday posture, non-SLA operational targets explicitly subordinate to GDPR Art. 33 72h 24/7 & Art. 12(3)/(4) 1-month deadlines, 30-day cohort clock) and all 4 placeholder-only templates under `knowledge-base/support/templates/` (keeping operator-only preambles such as the Art. 33 72h STOP banner and internal guidance strictly outside fenced customer message blocks, adding canonical `Say / Never say` tables to each template, and including `"Jikigai operates Soleur"` beside `legal@jikigai.com` in the `legal_hold` variant).
- Implement `opencode-w40-support-dry-run.test.ts`, register `"test/opencode-w40-support-dry-run.test.ts"` in `apps/web-platform/test/repo-wide-suites.ts` (`REPO_WIDE_SUITES`), and record dark dry-run evidence in `knowledge-base/engineering/operations/references/opencode-w40-dark-dry-run-evidence.md`.
- **Phase 4 exit verification:** `opencode-w40-support-dry-run.test.ts`, `test/repo-wide-containment.test.ts`, `scripts/lint-infra-no-human-steps.py --changed --base origin/main`, and `apps/web-platform/scripts/lint-fixture-content.mjs`.

#### Phase 5: Architecture, WBS v2.5 Accounting & Verification Gates

- Re-verify migration `212` ordinal against freshly fetched `origin/main`; update `ADR-349` (Stage-2.5b addendum), `model.c4`, `nfr-register.md`, and `opencode-stage3-wbs-v2.5.md` (append distinct `§Stage-2.5b` actuals window).
- Run `cd apps/web-platform && npx next typegen && ./node_modules/.bin/tsc --noEmit && npm run lint && npm run build`, `c4-count-parity.test.sh`, `test/c4-code-syntax.test.ts`, `test/c4-render.test.ts`, and local affected gate (`bash scripts/test-all.sh --affected`, noting exit `4` if a sibling worktree holds the lock — CI runs sharded `VITEST_SHARD=1/2` and `2/2` on the pushed head).

## Open Code-Review Overlap

Checked 113 open `code-review` issues via `gh issue list --label code-review --state open --json number,title,body --limit 200` against all planned edited files (3 matches on `ws-zod-schemas.ts` / `ws-client.ts`):

- **#3374** (`review: emit slot_reclaimed WS frame so agent clients can react in-band to ledger-divergence recovery`): **Acknowledge** — unrelated conversation-slot reclamation protocol; outside Stage-3 dark prep scope.
- **#3280** (`review: refactor useWebSocket history-fetch into reducer-driven state machine`): **Acknowledge** — unrelated history-fetch refactor in `ws-client.ts`; kept separate to avoid inflating this PR's diff.
- **#3242** (`review: tool_use WS event lacks raw name field for agent consumers (Ref #3235)`): **Acknowledge** — unrelated `tool_use` event schema change; outside Stage-3 dark prep scope.

## Alternative Approaches Considered

| Approach | Summary | Why Rejected |
|---|---|---|
| **Two-PR Split (Code `W38`+`W31`; Non-Code `W39`+`W40`)** | Split migration/UI into one PR and finance/support into a second PR. | Doubles review/CI turnaround and decouples `W40` multi-state template dry-run tests from `W38` state contracts; all 4 packages are dark and `$0.00` spend. |
| **Foundation-First (Defer `W31` UI until post-`2027-01-10`)** | Ship `W38`+`W39`+`W40` now and hold `W31` UI until after OpenRouter DPA verification. | Leaves the largest engineering package (`W31`, `4.0–7.5d`) on the post-`2027-01-10` critical path; the server-owned copy projection contract already eliminates JSX copy churn across `2027-01-10`. |
| **Direct `GRANT SELECT` to `service_role` on `208`/`209`/`211`/`212`** | Grant table-level `SELECT` instead of `STABLE` `SECURITY DEFINER` RPCs. | Weakens TOM 4 shape (iv) RPC-only table isolation and risks accidental ciphertext or cross-tenant reads; narrow `STABLE` RPCs preserve zero table privileges. |

*(All out-of-scope pre-enablement gates — `D7` `#9773`, `OD-08` `#14514`, `D4` `#14416`, `W37` live `#14417`, CLO L2 `#14491`, and live `W27`–`W30`/`W32`/`W35`/`W18` under `#14404` — are already tracked in open GitHub issues; no untracked deferrals exist.)*

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - Premature exposure of unapproved OpenRouter UI or dark-mode DOM leakage on `/dashboard/settings/services` for zero-row dark workspaces while `FLAG_OPENCODE_OPENROUTER_BYOK=0`, or stranding an active partner without teardown UI during an emergency kill-switch flip.
  - Misleading offboarding completion (`confirmed` reported while customer OpenRouter key revocation, cross-month cap settlement, or CLO legal hold is still open), or destructive workspace/git-data deletion running before an Art. 17(3)(e) legal-hold check pauses erasure.
  - Misleading financial display (`$0.00` or `~$0.0000` shown for `costProvenance: "unavailable"`, `"hard cap"` overclaim, stale `mistral-5-flash`/`64 MiB` copy, or `DS-13` retry/reconnect storms) or internal `"PR D"` / `OD-*` / `R1`–`R6` tokens exposed in customer DOM or API errors.
- **If this leaks, the user's data / workflow / money is exposed via:**
  - Unintended DB writes on dark zero-row workspaces via `safe_lifecycle` endpoints, cross-tenant IDOR on credential revocation or grant reads, or leaking raw user IDs, HMAC pseudonyms, or confidential `legal_hold_reason_code`/`legal_hold_reference_id` metadata on `GET /api/services/opencode/status`.
  - Silent bypass of a CLO `GDPR Art. 17(3)(e)` legal hold during `account-delete.ts` erasure (either via missing table coverage across `207`–`212`, late step placement, or phantom-INSERT TOCTOU race), destroying legally preserved records.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Any single partner experiencing leaked credentials, false offboarding confirmation, silent legal-hold destruction, or misleading spend-cap enforcement is a brand-ending trust and regulatory failure (carried forward from brainstorm & `#5175`; CPO plan-time sign-off obtained with conditions folded into this plan; `soleur:engineering:review:user-impact-reviewer` required at PR review).

## Observability

Field Core Web Vitals (`webapp-cwv-observability.md`, `ADR-259`) are already instrumented in `apps/web-platform/sentry.client.config.ts` (`Sentry.browserTracingIntegration()` + `tracesSampler` 0.1 floor / 1.0 probe + 4-hook scrub chain) and `scripts/followthroughs/openrouter-cwv-field-rum-14417.sh` (`openrouter-14417-v1`, 10% real-session sampling stays well inside Sentry `jikigai-eu` `$75/mo` shared PAYG cap). Because `W31` ships strictly dark (`FLAG_OPENCODE_OPENROUTER_BYOK=0`), `#14417` remains **unenrolled** until live post-enablement deploy (`earliest=<deploy>+1d`).

```yaml
liveness_signal:
  what: "OPENCODE_OBSERVABILITY_OP_REGISTRY static contract + check-tom4-rls-posture.sh 26-WORM invariant + Sentry browserTracingIntegration (0.1 tracesSampler floor) with #14417 CWV wrapper staged unenrolled until live deploy"
  cadence: "per-PR CI + per-request Sentry error/fallback mirror + 10% pageload RUM sampling once flag-on"
  alert_target: "Sentry project web-platform (jikigai-eu, SENTRY_DSN) and GitHub CI required checks"
  configured_in: "apps/web-platform/server/opencode-telemetry-outbox.ts, apps/web-platform/sentry.client.config.ts, scripts/check-tom4-rls-posture.sh, scripts/followthroughs/openrouter-cwv-field-rum-14417.sh"

error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (reportSilentFallback with literal null + ADR-029 pseudonymised actor/workspace hashes)"
  fail_loud: "HTTP 403 provider_rollout_hidden on dark zero-row mutations; HTTP 429 on rate-limit breach; HTTP 500/503 JSON with Cache-Control: no-store and Sentry reportSilentFallback on RPC/status errors; explicit account-delete abort at step 1.1 (and atomic step 3.9997 pg_advisory_xact_lock guard) on active legal hold"

failure_modes:
  - mode: "Read-back STABLE RPC error or schema drift across migrations 207-212"
    detection: "reportSilentFallback(null, { feature: 'opencode-offboarding', op: 'read-*' }) mirrored to Sentry + HTTP 503 status response; verify/212_opencode_offboarding_state.sql returns bad=1"
    alert_route: "Sentry web-platform issue alert + CI migration verify failure"
  - mode: "Account deletion attempted while CLO GDPR Art. 17(3)(e) legal hold is active or hold check RPC fails/returns non-boolean"
    detection: "has_active_opencode_legal_hold_for_user at step 1.1 (and advisory-locked re-check at step 3.9997 across all 14 users-FK tables) aborts before any destructive op and emits reportSilentFallback(null, { feature: 'account-delete', op: 'opencode-legal-hold-pause' | 'opencode-legal-hold-check' })"
    alert_route: "Sentry web-platform + legal@jikigai.com operational review"
  - mode: "Dark-at-merge safe_lifecycle route receives write for zero-row workspace while flag off"
    detection: "Zero-row guard refuses with HTTP 403 provider_rollout_hidden and 0 DB writes; logged with hashed workspaceId prefix"
    alert_route: "Sentry web-platform anomaly filter + Better Stack pino WARN+ stream (level >= 40)"
  - mode: "W31 JSX or server copy projection introduces hardcoded model/outbox/backup/internal-ID literal, banned OD-08 claim, unprefixed light-failing status class, or raw native <button>"
    detection: "opencode-ui-copy-guard.test.ts and scripts/check-button-primitive-sweep.sh fail CI"
    alert_route: "GitHub required CI check failure"

logs:
  where: "Better Stack Logs Europe (eu-central-1a, Vector pino WARN+ stream level >= 40, 4 GB/mo PAYG) and Sentry web-platform events (eu.sentry.io, zero raw PII/secrets per ADR-029)"
  retention: "Better Stack Logs 90 days; Sentry 90 days; Postgres WORM opencode_offboarding_events 7 years pseudonymised"

discoverability_test:
  command: "bash scripts/check-tom4-rls-posture.sh"
  expected_output: "PASS"
```

## Architecture Decision (ADR/C4)

### ADR

- **Amend `ADR-349` (`knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`):** Append a dated `2026-12-24` Stage-2.5b addendum recording: (1) additive dark-at-merge migration `212_opencode_offboarding_state.sql` and 6 `STABLE` `SECURITY DEFINER` read-back RPCs across `208`–`212`, (2) CLO `GDPR Art. 17(3)(e)` legal-hold pause at `account-delete.ts` step `1.1` + atomic `pg_advisory_xact_lock`-guarded reverse-topological anonymisation (`212 -> 211 -> 209 -> 208 -> 207`), (3) unified `rolloutEnabled || presence.hasAnyRows` dark vs `safe_lifecycle` API+UI boundary, and (4) single server-owned `W31` copy/policy projection contract.

### C4 views

Reviewed all three C4 files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) in full plus `plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS):

- **External human actors:** `founder` (Workspace Owner) — already modeled; no new external human actor introduced while dark.
- **External systems / vendors:** `openrouter` remains dark/zero-traffic (`FLAG_OPENCODE_OPENROUTER_BYOK=0`, zero live calls); `supabase`, `sentry`, `betterstack`, `flagsmith` already modeled.
- **Containers / components touched:** `platform.engine.opencodeEngine.opencodeControlPlane` (update prose from `migrations 207-211` to `migrations 207-212`, adding `opencode_offboarding_states`, WORM `opencode_offboarding_events`, `STABLE` read-back RPCs, and CLO legal-hold pause) and `platform.engine.opencodeEngine.opencodeOutbox` (fix stale `64 MiB` prose -> `512 MiB` `w17-outbox-v2`). `views.c4` (`opencodeEngineComponents` L3 view) and `spec.c4` already include all 8 `opencodeEngine` components and need zero structural edits; `c4-count-parity.test.sh` (13/13) and `c4-code-syntax.test.ts` / `c4-render.test.ts` must remain green.

### Sequencing

- `ADR-349` remains `status: adopting` until live Stage-3 PR D enablement completes (`D7` `#9773`, `OD-08` `#14514`, post-`2027-01-10` `#14416`).

## Encryption Posture

Migration `212_opencode_offboarding_state.sql` adds two metadata/audit tables (`opencode_offboarding_states`, `opencode_offboarding_events`) inside the existing `supabase.prd` PostgreSQL cluster (zero ciphertext columns, zero new volumes, zero new network endpoints).

```yaml
at_rest:
  - store: "supabase.prd (public.opencode_offboarding_states, public.opencode_offboarding_events)"
    mechanism: "provider-managed:supabase-postgres-aes256"
    evidence: "scripts/encryption-posture-ledger.json#supabase.prd (AES-256 symmetric storage encryption on eu-west-1; zero credential ciphertext stored in migration 212)"
    defends_against: "Physical disk theft or raw EBS media compromise at the AWS eu-west-1 storage layer"
    does_not_defend: "Compromised service_role credentials, SQL injection inside SECURITY DEFINER RPCs, or unauthorized Supabase dashboard access"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:named SOC 2 attestation formalization pending; tracked #6911"
in_transit:
  - connection: "web-platform server -> Supabase Postgres/PostgREST (migration 212 STABLE & mutating RPCs)"
    enforced_at: "apps/web-platform/lib/supabase/service.ts:createServiceClient"
    tls: "HTTPS TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "Compromised service_role JWT or rogue server-side code running inside the web-platform container"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — TOM 4 / TOM 7 RLS & WORM Parity (`scripts/check-tom4-rls-posture.sh`)

**Property.** Every zero-policy RLS-enabled table in migrations `001`–`212` is classified in `SHAPE_IV`/`NOT_CUSTOMER_DATA`, and every live WORM trigger function (`26` total including `guard_opencode_offboarding_events_worm`) matches a live trigger and internal DPA Schedule 4 TOM 7 citation.

**Assembly.** `scripts/check-tom4-rls-posture.sh` replays all up-migrations (`apps/web-platform/supabase/migrations/*.sql`, excluding `.down.sql`), `knowledge-base/legal/data-processing-agreement-template.md`, and legal corpus files; tested by `scripts/check-tom4-rls-posture.test.sh` (mutation harness) and anchored by CI required check `test`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop trigger `opencode_offboarding_events_worm` in temp migration copy | RED (Assertion 17 WORM table/trigger parity fails) |
| 2 | Rename `guard_opencode_offboarding_events_worm` without updating DPA TOM 7 | RED (Assertion 17 / Assertion 21 fails) |
| 3 | Add a second unclassified zero-policy table in migration `212` after compliant `opencode_offboarding_states` | RED (Assertion 3 unclassified zero-policy table fails) |
| 4 | Break dispatch by truncating migration directory scan to 0 files | RED (Assertion 17 count != 26 and `FLOOR` check fails) |
| 5 | Suite harness mutation: invert exit-code check in `check-tom4-rls-posture.test.sh` `MB-18` | RED (self-check harness fails) |
| 6 | Non-canonical must-PASS input: add a benign comment-only SQL line inside `212_opencode_offboarding_state.sql` | PASS (comments stripped cleanly, 26/26 WORM parity holds) |

**Anchor.** Independent triple-lock across three distinct artifacts: SQL migration `212`, `scripts/check-tom4-rls-posture.sh` (`FLOOR` + `26` pin), and CLO-reviewed `knowledge-base/legal/data-processing-agreement-template.md` TOM 4/TOM 7, enforced by merge-base CI review.

### Guard 2 — `W31` Copy Projection, Claim & Light-Contrast Guard (`apps/web-platform/test/opencode-ui-copy-guard.test.ts`)

**Property.** No `W31` JSX component hardcodes model IDs or outbox/backup sizes, and no `W31` component, `server/opencode-ui-copy-projection.ts` source or runtime output, or OpenCode API error path contains stale model/outbox literals (`mistral-5-flash`, `64 MiB`, `PITR`), forbidden internal IDs (`OD-*`, `PR D`, `R1`–`R6`, `L1`–`L4`, `T43`–`T48`, `W27`–`W45` — checked after stripping JS/TS comments in source while keeping strict zero-tolerance on rendered DOM & live `buildOpencodeUiCopyProjection()` output), banned `OD-08`/`brand-guide` claims (`"hard cap"`, `"no automatic overage"`, `"never above"`, `"fully autonomous"`, `"24/7"`, `"automatic rollback"`, `"SOC 2 certified"`, `"ISO 27001"`, `"HIPAA compliant"`, `"GDPR certified"`), `OD-02` offering-isolation violations (`Phase 4`/`Model 1`/`Soleur-Managed` in Frames `01`–`11`, or CTAs/public prices in Frame `12`), or unprefixed light-failing status classes (`text-(red|amber|green|emerald)-400`, `text-amber-700`).

**Assembly.** `opencode-ui-copy-guard.test.ts` dynamically walks `apps/web-platform/components/settings/opencode/` (`walkDir`, asserting JSX count >= 7) plus `components/chat/opencode-refusal-banner.tsx` (JSX rule: zero model/size literals + zero forbidden tokens/claims/classes), plus `server/opencode-ui-copy-projection.ts` (comment-stripped source + unstripped live `buildOpencodeUiCopyProjection()` output: zero stale literals, internal IDs, `OD-02` leaks, or banned `OD-08`/compliance claims), plus `app/api/services/candidates/[credentialId]/route.ts`, `app/api/services/opencode/status/route.ts`, `app/api/services/credentials/[apiKeyVersionId]/revoke/route.ts`, and `app/api/services/opencode/offboard/route.ts` (total scanned files >= 13).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Inject literal `"mistral-5-flash"` or `"deepseek-v4.1-flash"` into `opencode-connect-wizard.tsx` | RED |
| 2 | Inject `"hard cap"`, `"SOC 2 certified"`, or `"PR D"` into `buildOpencodeUiCopyProjection()` runtime output or `app/api/services/opencode/offboard/route.ts` | RED |
| 3 | Inject bare `text-red-400` or `text-amber-700` into `opencode-notice-card.tsx` | RED |
| 4 | Point directory walk at an empty directory (0 files discovered) | RED (`expect(scannedFiles.length).toBeGreaterThanOrEqual(13)` fails) |
| 5 | Suite harness mutation: pass a known-dirty string (`"OD-08 / hard cap / SOC 2 certified / 64 MiB / PR D / text-red-400"`) through the exported matcher helper | RED (positive matcher self-test fails if regex is weakened) |
| 6 | Non-canonical must-PASS input: JSX with a comment referencing `// R3 route mismatch` consuming `projection.boundModelLabel` with `text-amber-800 dark:text-amber-400` and `"Bring Your Own OpenRouter Key (Design-Partner Exception)"` | PASS |

**Anchor.** Authoritative model/outbox constants live in `server/opencode-route-config.ts` and `server/opencode-telemetry-outbox.ts` (`server/opencode-ui-copy-projection.ts` owns the verified `google-vertex/global` / `7d` / OD-12 backup descriptors); the guard walks the real component directory tree and evaluates live `buildOpencodeUiCopyProjection()` output in Vitest CI.

### Guard 3 — Dark-at-Merge Zero-Row `safe_lifecycle` Write Guard (`server/opencode-offboarding.ts` + `api-opencode-safe-lifecycle.test.ts`)

**Property.** When `FLAG_OPENCODE_OPENROUTER_BYOK=0` (`rolloutEnabled === false`) and `read_opencode_workspace_presence(workspaceId).hasAnyRows === false`, `GET /api/services/opencode/status` short-circuits with zero OpenRouter copy/RPCs and every `safe_lifecycle` mutation route (`POST .../revoke`, `POST /api/services/opencode/offboard`) refuses with HTTP `403 provider_rollout_hidden` and executes zero mutating DB RPCs; any presence-RPC error fails closed (`503`, zero DB writes on API; `hasAnyRows = false` on SSR preserving the 13 cards).

**Assembly.** Single chokepoint helper `assertSafeLifecycleAllowed({ rolloutEnabled, presence })` in `apps/web-platform/server/opencode-offboarding.ts`, invoked after auth + fresh membership + org resolution and strictly before any mutating RPC in `app/api/services/credentials/[apiKeyVersionId]/revoke/route.ts` and `app/api/services/opencode/offboard/route.ts`, plus the matching server predicate in `app/api/services/opencode/status/route.ts` and `app/(dashboard)/dashboard/settings/services/page.tsx`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reorder `upsert_opencode_offboarding_state` BEFORE `assertSafeLifecycleAllowed` in `offboard/route.ts` | RED (spy asserts 0 mutating RPC calls before refusal — order-sensitive window test) |
| 2 | Bypass guard on the second route (`credentials/[apiKeyVersionId]/revoke/route.ts`) while keeping `offboard/route.ts` guarded | RED (both routes asserted in parameterized test table) |
| 3 | Return `policyProjection` on `GET /api/services/opencode/status` when `!rolloutEnabled && !hasAnyRows`, or return `200` on presence-RPC error | RED (asserts `policyProjection === null` on dark+empty and `503` on RPC error) |
| 4 | Suite harness mutation: omit `expect(mutatingRpcSpy).not.toHaveBeenCalled()` on dark zero-row call | RED (guard unit test explicitly asserts helper returns `{ allowed: false, code: "provider_rollout_hidden" }`) |
| 5 | Non-canonical must-PASS input: `rolloutEnabled === false` AND `presence.hasAnyRows === true` (active partner during emergency kill-switch rollback) | PASS (local teardown and `safe_lifecycle_only` UI execute and return independent read-back) |

**Anchor.** Checked at SQL (`read_opencode_workspace_presence` across all 8 parent tables in `207`–`212`), TypeScript route handler, and RSC page layers, verified by `api-opencode-safe-lifecycle.test.ts` and `opencode-byok-surfaces.test.tsx`.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[brief] /soleur:plan #14404 - Stage-3 dark prep (§Stage-2.5b: W38 + W31 + W39 + W40, $0.00 spend, flags off)." | Overview, Phases 1–5 | mapped |
| 2 | "[brief] migration 212 + STABLE read-back RPCs + W38 offboarding & zero-row-guarded safe_lifecycle" | Phase 1, Phase 2, Migration `212`, `server/opencode-offboarding.ts`, `status`/`revoke`/`offboard` routes | mapped |
| 3 | "[brief] W31 dark-gated 9 UI surfaces & server copy projection + \"PR D\" scrub" | Phase 2 (`opencode-ui-copy-projection.ts`, `candidates/[credentialId]/route.ts`), Phase 3 (`components/settings/opencode/*`, `ws-*`, `chat-surface.tsx`, `workflow-lifecycle-bar.tsx`) | mapped |
| 4 | "[brief] W39 parameterized unit economics" | Phase 4 (`knowledge-base/finance/opencode-byok-exception-unit-economics.md`, `cost-model.md`) | mapped |
| 5 | "[brief] W40 support runbook/4 templates/dark dry run" | Phase 4 (`opencode-byok-support.md`, 4 templates, `opencode-w40-support-dry-run.test.ts`, dry-run evidence) | mapped |
| 6 | "[brief] Open planning questions: (1) exact migration 212 schema/RPC signatures & check-tom4-rls-posture.sh 25->26 WORM parity; (2) CLO review of internal DPA Schedule 4 TOM 7 parity & N3-equivalent dark-at-merge safe_lifecycle sign-off (zero edits to docs/legal/* or TC_VERSION 2.6.2); (3) exact W31 component/WS reducer file plan preserving ADR-255 and Solar Radiance contrast tokens." | Technical Approach §§1–3, Research Reconciliation (CLO C1 reconciliation keeping `TC_VERSION 2.6.2` frozen while satisfying CI `enforce-legal-lockstep`), Files to Create/Edit, Domain Review | mapped |
| 7 | "[issue #14404] One fixed OpenRouter model is explicitly selected; no provider marketplace or silent model substitution is introduced." | Phase 2 (`opencode-ui-copy-projection.ts` reading `OPENCODE_PRODUCTION_ROUTES`), Phase 3 (`opencode-notice-card.tsx` route-mismatch variant, `opencode-ui-copy-guard.test.ts`) | mapped |
| 8 | "[issue #14404] Phase 1 reuses the existing encrypted key custody, tenant lease, credential deny census, egress resolver, and route-decision audit framework." | Phase 1 (`STABLE` read-back RPCs over `208`–`211` + `207` 20-col `SELECT`, zero parallel credential store) | mapped |
| 9 | "[issue #14404] Synthetic prototype and provider-specific qualification evidence are recorded without real customer keys or data." | — | descoped — justification: Live OpenRouter synthetic qualification (`W27`/`W28`/`W29`/`W30`/`W35`) is explicitly held out of `§Stage-2.5b` on `D7` (`#9773`), `D4` (`#14416`), and separate test-spend approval (`$0.00` dark prep confirmed by operator on `2026-12-24`). |
| 10 | "[issue #14404] Customer-direct BYOK custody permission, customer authorization, routing/fallback, retention, and residency evidence are resolved before real keys." | Phase 1–3 (W38 4-layer read-back, W31 two-step 7-boundary authorization & residency UI); post-`2027-01-10` live DPA read-back held in `#14416` | mapped |
| 11 | "[issue #14404] Shared OpenCode production prerequisites and the production observability/dispatch path are completed before customer enablement." | — | descoped — justification: Shared backend shipped in PR `#14403` / Stage-2.5a PR `#14603`; remaining live prerequisites (`D7` `#9773`, `OD-08` `#14514`, live `W18`/`W35`) remain tracked and held outside this dark `$0.00` slice. |
| 12 | "[issue #14404] Phase 2 has a fresh engineering estimate and approved architecture for per-tenant Soleur-owned keys, founder caps, and credential delivery." | Phase 3 (isolated Frame 12 `Coming Later / Not Available` only); live Phase 2 `D9`/`D10-RQ`/`D10-IMP` held | descoped — justification: Phase 2 / Model 1 implementation is explicitly excluded from `§Stage-2.5b` per `spec.md` Non-Goals and operator scope confirmation (`2026-12-24`). |
| 13 | "[issue #14404] Model 1 reseller/terms, current DPA, subprocessor, upstream-provider, residency, cap, and Gate A requirements are resolved before managed customer processing." | — | descoped — justification: Live Model 1 / public OpenRouter legal publication (`W32`), `OD-08` (`#14514`), and Gate A live enablement are excluded in this dark prep slice (`TC_VERSION 2.6.2`, `terms-and-conditions.md`, `sub-processors.md`, Art. 30 registers frozen). |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 1: Migration `212` (`.sql`, `.down.sql`, `verify`, `test/supabase-migrations/212-opencode-offboarding-state.test.ts`) + 6 `STABLE` read-back RPCs + 3 mutating/atomic RPCs + `server/opencode-offboarding.ts` + service read-back wiring + `account-delete.ts` step `1.1` & `3.9997` + sibling mock test updates | Asks 1, 2, 6 (`"migration 212 + STABLE read-back RPCs + W38 offboarding & zero-row-guarded safe_lifecycle"`, `"exact migration 212 schema/RPC signatures"`) | asked |
| Phase 1 census & CLO `C1` DSAR legal lockstep (`table-grants.ts`, `targets.ts`, `dsar-export-allowlist.ts`, `check-tom4-rls-posture.sh` + `.test.sh`, `opencode-observability-op-contract.test.ts`, internal DPA TOM 4/7/17, plus 3 dark-at-merge DSAR docs + 3 Eleventy mirrors + 3 `LEGAL_DOC_SHAS` + `compliance-posture.md` comment + `2026-12-counsel-review-14404-stage25b.md` + `spec.md` reconciliation note) | Ask 6 (`"check-tom4-rls-posture.sh 25->26 WORM parity; (2) CLO review of internal DPA Schedule 4 TOM 7 parity"`) | asked + inferred — justification: `dsar-allowlist-completeness.test.ts`, `rls-fuzz`, and required CI check `enforce-legal-lockstep` (`.github/workflows/pr-quality-guards.yml:172`) hard-fail unless `dsar-export-allowlist.ts` and the 3 dark-at-merge DSAR metadata docs + mirrors + `compliance-posture.md` update in lockstep (CLO Condition `C1`, exact PR `#14403` precedent; `TC_VERSION 2.6.2` stays frozen). |
| Phase 2: `GET /api/services/opencode/status`, `POST .../revoke`, `POST /api/services/opencode/offboard`, `server/opencode-ui-copy-projection.ts`, `lib/opencode-ui-types.ts`, `candidates/[credentialId]/route.ts` `"PR D"` scrub | Asks 2, 3, 6 (`"zero-row-guarded safe_lifecycle"`, `"server copy projection + \"PR D\" scrub"`) | asked |
| Phase 3: `dashboard/settings/services/page.tsx` (`rolloutEnabled \|\| presence.hasAnyRows`), `ErrorCard` AA contrast fix, `ResponsiveModal` `alertdialog`/`initialFocusRef`, 7 `W31` settings components (with shared `<OpencodeNoticeCard>`) + `opencode-refusal-banner.tsx`, `lib/types.ts` / `ws-zod-schemas.ts` / `ws-client.ts` / `chat-state-machine.ts` / `chat-surface.tsx` / `workflow-lifecycle-bar.tsx`, `light-theme-tokenization.test.tsx`, `opencode-ui-copy-guard.test.ts` | Asks 3, 6 (`"W31 dark-gated 9 UI surfaces"`, `"exact W31 component/WS reducer file plan preserving ADR-255 and Solar Radiance contrast tokens"`) | asked (plus `error-card.tsx`, `responsive-modal.tsx`, and `workflow-lifecycle-bar.tsx` inferred — justification: required by `<ErrorCard>` reuse + AA contrast, UX C2 Frame `06` `alertdialog`, and SpecFlow B3 `~$0.0000` leak fix) |
| Phase 4: `W39` `opencode-byok-exception-unit-economics.md` + `cost-model.md` cross-link; `W40` `opencode-byok-support.md` + 4 templates + `opencode-w40-support-dry-run.test.ts` + `repo-wide-suites.ts` + dry-run evidence | Asks 4, 5 (`"W39 parameterized unit economics"`, `"W40 support runbook/4 templates/dark dry run"`) | asked (plus `repo-wide-suites.ts` inferred — justification: mandatory CI containment gate `test/repo-wide-containment.test.ts`) |
| Phase 5: `ADR-349` Stage-2.5b addendum, `model.c4` + `nfr-register.md` (`64 MiB -> 512 MiB`, `207-212`), `opencode-stage3-wbs-v2.5.md` `§Stage-2.5b` window | — | inferred — justification: mandatory `plan` Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`) for migration `212` / `safe_lifecycle` boundary and WBS v2.5 conservation rule |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `plugins/soleur`, `scripts`, `knowledge-base` (plus 3 `docs/legal/` DSAR metadata files required by CI `enforce-legal-lockstep`)
- Planned files: 80 (32 create, 48 edit) | Estimated changed lines: ~4,500
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — boundary seam `PR 1 (Code: W38 DB/API/DSAR lockstep + W31 dark UI/WS)` vs `PR 2 (Non-Code: W39 unit economics + W40 support runbook/templates/dry run)`. **Retaining single PR per explicit operator decision (`2026-12-24` brainstorm Approach 1, re-confirmed at Plan Review)** with strict phase-boundary commits (`Phase 1` -> `Phase 5`) preserving a clean cherry-pick seam if review or merge-queue contention spikes.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-W38-1 (Migration `212` & `STABLE` Read-Back RPCs):** `apps/web-platform/supabase/migrations/212_opencode_offboarding_state.sql`, `.down.sql` (two-phase empty-table refusal guard), `verify/212_opencode_offboarding_state.sql`, and `test/supabase-migrations/212-opencode-offboarding-state.test.ts` exist; both new tables have RLS enabled (never forced), zero RLS policies, `REVOKE ALL` on tables/sequences from all API roles, per-column `-- LAWFUL_BASIS:` and table-level `-- RETENTION:` headers, opaque regex CHECK on `legal_hold_reference_id`, `opencode_offboarding_confirmed_guard_chk`, and `opencode_offboarding_legal_hold_chk`; all 6 `STABLE` read-back RPCs (`provolatile = 's'`, `RETURNS SETOF` for nullable rows) and 3 mutating/atomic RPCs (`pg_advisory_xact_lock` in `ORDER BY workspace_id ASC`, migration-212 anonymisation `UPDATE`s + `set_config('app.worm_bypass', '', true)` reset inlined in `anonymise_opencode_all_with_legal_hold_guard`) revoke from `PUBLIC, anon, authenticated`, grant only to `service_role`, return zero ciphertext, and perform zero WAL writes on GET; `has_active_opencode_legal_hold_for_user` covers all 14 `users`-FK tables across `207`–`212`; `read_opencode_cap_status` reports cross-month UTC open holds; `read_opencode_authorization_grants(p_workspace_id, p_grant_id DEFAULT NULL)` is tenant-pinned on `p_workspace_id`; `listWorkspaceVersions` reads migration `207`'s 20 non-ciphertext columns.
- [ ] **AC-W38-2 (TOM 4/7/17, RLS, DSAR & Legal Lockstep Parity):** `table-grants.ts` (all 3 catalog objects), `targets.ts`, `dsar-export-allowlist.ts`, `OPENCODE_OBSERVABILITY_OP_REGISTRY` + `opencode-observability-op-contract.test.ts`, `scripts/check-tom4-rls-posture.sh` (`SHAPE_IV` + 26 WORM functions/tables) + `check-tom4-rls-posture.test.sh`, internal `knowledge-base/legal/data-processing-agreement-template.md` (TOM 4 `12 -> 14`, TOM 7 `25 -> 26` WORM + `6 -> 7` mutable dark tables + `2026-12-24` Custodian Metadata entry, TOM 17 Art. 17(3)(e) + `10-year` Art. L123-22 fix), and operator-confirmed CLO `C1` minimal dark-at-merge DSAR metadata alignment (`docs/legal/{data-protection-disclosure,gdpr-policy,privacy-policy}.md` phrased as `"zero rendered customer UI while flags remain off and tables remain empty"` with zero offering/model/UI GTM terms, 3 Eleventy mirrors, 3 `LEGAL_DOC_SHAS` entries, `compliance-posture.md` top comment, `2026-12-counsel-review-14404-stage25b.md`) are updated in lockstep; `git diff --quiet origin/main...HEAD -- docs/legal/terms-and-conditions.md docs/legal/sub-processors.md knowledge-base/legal/article-30-register.md knowledge-base/legal/article-30-2-register.md knowledge-base/legal/customer-dpa-register.md` exits `0` and `TC_VERSION` remains `"2.6.2"`.
- [ ] **AC-W38-3 (CLO Legal Hold & Reverse-FK `account-delete.ts`):** `account-delete.ts` runs `has_active_opencode_legal_hold_for_user` at **step `1.1`** (strictly before step `1.2` / `1.3` destructive steps), fails closed on RPC error/throw OR non-boolean `data` (`typeof holdActive !== "boolean"`), and when `true` emits `reportSilentFallback`, executes 0 destructive ops / 0 `anonymise_opencode_*` / 0 `auth.admin.deleteUser`, and returns the Art. 12(4)-compliant plain-language pause message (zero `legal_hold_reason_code`/`legal_hold_reference_id` leakage, naming `legal@jikigai.com` with `"Jikigai operates Soleur"`, CNIL/supervisory authority, and judicial remedy); when `false`, step `3.9997` calls atomic `anonymise_opencode_all_with_legal_hold_guard` (`pg_advisory_xact_lock` + `212 -> 211 -> 209 -> 208 -> 207`) strictly before `auth.admin.deleteUser`, preserving `{ success: true }`.
- [ ] **AC-W38-4 (Consolidated Read-Back & Zero-Row-Guarded `safe_lifecycle`):** `GET /api/services/opencode/status` (`x-soleur-workspace-id` header), `POST /api/services/credentials/[apiKeyVersionId]/revoke` (`await context.params`, SQL tenant-pinned + T44 `mode`), and `POST /api/services/opencode/offboard` (owner role + live-version/active-grant Layer-1 filter + Layer-2 checkpoint actions) enforce HTTP-only exports, Zod v4 `z.strictObject`, rate limiting, canonical non-probing order, fail-closed `503` on presence-RPC error, and `Cache-Control: no-store`; when `FLAG_OPENCODE_OPENROUTER_BYOK=0` and `hasAnyRows === false`, GET short-circuits with `policyProjection: null` / 0 extra RPCs and mutations return `403 provider_rollout_hidden` with 0 DB writes; when `hasAnyRows === true`, kill-switch rollback never blocks read-back or local teardown; GET DTO strips raw user IDs, HMAC pseudonyms, `legal_hold_reason_code`, and `legal_hold_reference_id`; local deletion never marks `layer2_provider_state` as `confirmed`.
- [ ] **AC-W31-1 (Strict Dark Containment & Kill-Switch UI Parity):** In `dashboard/settings/services/page.tsx` (two-stage fail-closed `Promise.all`): when `!rolloutEnabled && !presence.hasAnyRows`, zero OpenRouter DOM, zero client OpenRouter fetches, exactly 13 `CONNECTED_SERVICES_UI_PROVIDERS` cards, and `PROVIDER_CONFIG.openrouter.rolloutHidden === true`; when `!rolloutEnabled && presence.hasAnyRows`, mounts `safe_lifecycle_only` recovery view (zero Connect/Configure CTA); workspace/presence resolve failure falls back cleanly without breaking the 13 cards.
- [ ] **AC-W31-2 (9+1 Surfaces, 18 Frames, Copy/Claim/Contrast Guard & `"PR D"` Scrub):** All 18 `delta-v2.pen` frames are rendered via the 7 mapped settings components (sharing `<OpencodeNoticeCard>`) + `<OpencodeRefusalBanner>` (reusing `<ErrorCard>` with `text-red-700 dark:text-red-400`) driven strictly from `server/opencode-ui-copy-projection.ts` (`openrouter/deepseek/deepseek-v4.1-flash` on `google-vertex/global` Verified ZDR, `512 MiB` / `7d` outbox, 7d Supabase `pitr_enabled=false` & 0 Hetzner backups, General-register plain-language labels including Layer-4 retention/route-binding copy and `code`-based API error mapping, canonical `OD-02` offering names & offering-isolation, `"stop new requests"`, canonical CFO `A` / `A−R` / `R−A`, `unavailable` != `$0.00`, Frame `04b` omitting `Start fresh validation`, Frame `06` `ResponsiveModal` `role="alertdialog"` with `Cancel` initial focus ahead of mobile Close, concrete Frame `05`/`08` handlers, Frame `09` `"Jikigai operates Soleur"` legal-hold attribution, Frame `12` zero active CTA and zero public prices); `opencode-ui-copy-guard.test.ts` scans JSX + projection source/runtime output + `candidates/[credentialId]/route.ts` + 3 new `W38` routes (stripping JS/TS comments for internal-ID source scans, strict zero-tolerance on rendered DOM & live output, asserting `OD-02` offering-isolation and `brand-guide.md` banned compliance claims) and passes; `"PR D"` is scrubbed from `candidates/[credentialId]/route.ts:137` (`code: "broker_validation_not_armed"` preserved).
- [ ] **AC-W31-3 (WS Provenance Lattice & 7-Code Refusal Parity):** `lib/types.ts` (`OPENCODE_REFUSAL_ERROR_CODES`), `lib/ws-zod-schemas.ts`, `lib/ws-client.ts` (pure StrictMode-safe `reduceUsageUpdate` sticky lattice `unavailable > estimated > reported`, bounded `seenUsageEventIds`, conversation-switch reset, `reconcileCost` preservation, widened `sendMessage` clear), `lib/chat-state-machine.ts`, `components/chat/chat-surface.tsx`, `components/chat/workflow-lifecycle-bar.tsx`, and `components/chat/opencode-refusal-banner.tsx` render `"Spend unavailable"` even when `totalCostUsd === 0` across all 4 chat surfaces including `WorkflowLifecycleBar` (never `$0.00` or `~$0.0000`), and handle all 7 OpenCode refusal codes with keep-socket-open, early `return`, zero `DS-13` Reconnect button, and non-stranding composer UX.
- [ ] **AC-W39-1 (Parameterized Unit Economics):** `knowledge-base/finance/opencode-byok-exception-unit-economics.md` is recomputed live via Python from `expenses.md` and `opencode-w10-capacity-results.md` across `$50/$100/$150/h` shadow labor and `$100/$250/$500/mo` `OD-10` scenarios (`$0.00` spend authorized), encoding `OD-06` `<40%` cost-to-serve / `>=60%` net margin at 100% redemption, Segment B underwriting warning, `attempts>1` treatment, vendor cliffs, `W10` EBS `WARN` unpromoted, and customer-paid BYOK excluded from Soleur revenue/COGS; `cost-model.md` appends a dated cross-link note preserving all historical dated review notes verbatim.
- [ ] **AC-W40-1 (Support Runbook, 4 Templates & Dark Dry Run):** `knowledge-base/engineering/operations/runbooks/opencode-byok-support.md` (zero-SSH primary probes, CET/CEST operational targets framed non-SLA and subordinate to GDPR Art. 33 72h 24/7 & Art. 12(3)/(4) 1-month deadlines, CTO escalation, 30-day cohort clock) and all 4 placeholder-only templates under `knowledge-base/support/templates/` (operator-only preambles kept strictly outside fenced customer message blocks, canonical `Say / Never say` tables, team voice `"we"`/`"the Soleur team"`, explicit `UTC` + `CET/CEST` timezones, Art. 33 72h STOP banner in Template 3 preamble, Art. 12(4) `legal_hold` variant with `"Jikigai operates Soleur"` attribution in Template 4) exist; `opencode-w40-support-dry-run.test.ts` is registered in `test/repo-wide-suites.ts` and passes alongside `opencode-w40-dark-dry-run-evidence.md`.
- [ ] **AC-GOV-1 (Architecture, WBS v2.5 & Zero Spend):** `ADR-349` addendum, `model.c4`, `nfr-register.md` (`64 MiB -> 512 MiB`, `207-212`), and distinct `§Stage-2.5b` actuals window in `opencode-stage3-wbs-v2.5.md` are committed preserving zero-summing, 45-package conservation, `W29`/`W45`/`D7` `UNESTIMATED` locks, non-zero Stage-3 live residuals, `$0.00` spend, `#14417` unenrolled, and `OPENCODE_PRODUCTION_ROUTES` `UNVERIFIED`.

### Non-Functional Requirements

- [ ] **NFR-UI-1 (`ADR-255` & AA Contrast Parity):** `apps/web-platform/scripts/check-button-primitive-sweep.sh`, `apps/web-platform/scripts/check-nav-channel-sweep.sh`, and `apps/web-platform/test/light-theme-tokenization.test.tsx` pass with zero new raw `<button>` tags, zero raw `next/link` imports, `text-soleur-accent-gold-text` on all normal gold text (`<=16px`) + `hover:text-soleur-text-primary`, `text-soleur-text-secondary` on load-bearing disclosures, and paired `text-amber-800 dark:text-amber-400` / `text-red-700 dark:text-red-400` / `text-emerald-800 dark:text-emerald-400`.
- [ ] **NFR-SEC-1 (No-SSH & Fixture Hygiene):** `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` and `node apps/web-platform/scripts/lint-fixture-content.mjs` pass; all new `reportSilentFallback` calls pass literal `null` and hash `workspaceId`/`userId` per `ADR-029`.
- [ ] **NFR-ARCH-1 (C4 & NFR Register):** `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13), `test/c4-code-syntax.test.ts`, and `test/c4-render.test.ts` pass; `NFR-049` updated cleanly.

### Quality Gates

- [ ] `cd apps/web-platform && npx next typegen && ./node_modules/.bin/tsc --noEmit && npm run lint && npm run build` passes.
- [ ] Migration, RLS & Legal lints pass: `bash apps/web-platform/scripts/lint-migration-api-grants.sh --from-pr-diff`, `bash apps/web-platform/scripts/lint-migration-fk-preconditions.sh`, `bash scripts/check-tom4-rls-posture.sh`, `bash scripts/check-tom4-rls-posture.test.sh`, `bash apps/web-platform/scripts/check-tc-document-sha.sh`, `bash scripts/lint-legal-mirror-drift-baseline.sh`.
- [ ] Touched Vitest suites pass: `cd apps/web-platform && ./node_modules/.bin/vitest run test/supabase-migrations/212-opencode-offboarding-state.test.ts test/opencode-*.test.ts* test/api-opencode-*.test.ts test/api-services-candidates.test.ts test/customer-authorization.test.ts test/components/settings/opencode-byok-surfaces.test.tsx test/components/settings/connected-services-content.test.tsx test/account-delete*.test.ts test/server/account-delete-sentry-mirror.test.ts test/light-theme-tokenization.test.tsx test/providers.test.ts test/dsar-allowlist-completeness.test.ts test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts test/repo-wide-containment.test.ts test/ws-zod-schemas.test.ts test/ws-usage-update.test.ts test/ws-client*.test.ts* test/chat-state-machine*.test.ts test/chat-surface*.test.tsx test/c4-code-syntax.test.ts test/c4-render.test.ts`.
- [ ] Local affected gate (`bash scripts/test-all.sh --affected`; CI runs full sharded `VITEST_SHARD=1/2` and `2/2` on the pushed head).
- [ ] `soleur:gdpr-gate` runs at plan Phase 2.7 (completed — 0 Critical) and work Phase 2 exit; `soleur:engineering:review:user-impact-reviewer` runs at PR review; `soleur:ship` Phase 5.5 Counsel-Review Gate verifies CLO `C1` DSAR lockstep.

## Test Scenarios

### Acceptance Tests (RED phase targets)

1. **`[unit]` Migration `212` & offboarding state invariants (`test/supabase-migrations/212-opencode-offboarding-state.test.ts` + `opencode-offboarding-state.test.ts`):** Verify migration `212` SQL posture (RLS enabled not forced, zero policies, table/sequence/function revokes, `RETURNS SETOF`, `pg_advisory_xact_lock`, `app.worm_bypass` reset, 14-table legal-hold coverage, `.down.sql` empty-table refusal); given an active `opencode_offboarding_states` row with `layer2_provider_state = "pending"` or `legal_hold_active = true`, when `upsert_opencode_offboarding_state` attempts `overall_status = "confirmed"`, then the transition fails closed and never reports `confirmed`; given a prior-month unsettled `UNKNOWN_EXPOSURE` reservation, when `read_opencode_cap_status` runs on the 1st of the next UTC month, then `crossPeriodUnknownExposureCount >= 1` and Layer 3 never reads `confirmed`; given a settled `A > R` overage row, Layer 3 is not permanently bricked.
2. **`[unit]` Legal-hold erasure pause at step `1.1` & atomic step `3.9997` (`account-delete.test.ts` + sibling suites):** Given `has_active_opencode_legal_hold_for_user` returns `true` (or non-boolean `0`/`null`, or RPC error), when `deleteAccount(userId, email)` runs, then it aborts at step `1.1` (before step `1.2`/`1.3` erasure ledgering, storage purges, or `auth.admin.deleteUser`), emits `reportSilentFallback`, and on active hold returns the Art. 12(4) pause message with zero `legal_hold_reason_code`/`legal_hold_reference_id` leakage; given `{ data: false, error: null }`, step `3.9997` calls `anonymise_opencode_all_with_legal_hold_guard` strictly before `auth.admin.deleteUser` and returns `{ success: true }`.
3. **`[unit]` Zero-row dark-at-merge guard, tenant-pinning, live-row filtering & kill-switch reachability (`api-opencode-safe-lifecycle.test.ts`):** Given `rolloutEnabled = false` and `hasAnyRows = false`, `GET /api/services/opencode/status` (`x-soleur-workspace-id`) returns `policyProjection: null` with 0 extra RPCs and `POST .../revoke` / `POST /api/services/opencode/offboard` return `403 provider_rollout_hidden` with `0` mutating RPCs; given presence-RPC error, returns `503`; given cross-workspace `apiKeyVersionId` or non-owner `member` on `offboard`, returns `403`/`404`; given `rolloutEnabled = false` and `hasAnyRows = true` with mixed terminal/live versions and expired/active grants, `offboard` revokes only live versions and active grants without hitting `22023`, and GET DTO strips `requested_by_user_id`, `*_pseudonym_hmac`, `legal_hold_reason_code`, and `legal_hold_reference_id`.
4. **`[unit]` Dark UI containment, kill-switch recovery & 18-frame enabled render (`opencode-byok-surfaces.test.tsx`, `connected-services-content.test.tsx`):** Given `!rolloutEnabled && !hasAnyRows`, 0 OpenRouter nodes and 13 Connect buttons render; given `!rolloutEnabled && hasAnyRows`, `safe_lifecycle_only` renders teardown/read-back with 0 Connect CTAs; given SSR workspace/presence error, 13 Connect buttons still render cleanly; given `rolloutEnabled = true`, all 18 frames render server-projected copy, Frame `04b` omits `Start fresh validation`, Frame `06` mounts `role="alertdialog"` with `Cancel` focused ahead of mobile Close, Frame `02` clears key input on submit/error/unmount with 7 unchecked checkboxes, and Frame `12` has 0 active CTAs.
5. **`[unit]` Static + runtime copy/claim/contrast guard & `"PR D"` scrub (`opencode-ui-copy-guard.test.ts`):** Walks `components/settings/opencode/` (7 files), `opencode-refusal-banner.tsx`, `opencode-ui-copy-projection.ts` (comment-stripped source + unstripped live `buildOpencodeUiCopyProjection()` output), `candidates/[credentialId]/route.ts`, and the 3 new `W38` routes, asserting zero hardcoded JSX model/size literals, zero stale/forbidden tokens, zero `OD-02` offering-isolation violations, zero banned `OD-08`/compliance claims, zero unprefixed `-400`/`amber-700` status classes, and customer-safe `503 broker_validation_not_armed` response.
6. **`[unit]` WS StrictMode-safe sticky provenance lattice & 7-code refusal reducer (`opencode-ws-provenance-client.test.tsx`):** Given turn 1 `costProvenance: "unavailable"` (`totalCostUsd: 0`) followed by turn 2 `costProvenance: "reported"` (`totalCostUsd: 0.10`), pure `reduceUsageUpdate` retains `"unavailable"` (StrictMode double-invoke idempotent), deduplicates replayed `usageEventId`, preserves `"unavailable"` across `reconcileCost`, and resets cleanly on conversation switch; all 4 chat surfaces including `WorkflowLifecycleBar` render `"Spend unavailable"` (never `$0.00` or `~$0.0000`); all 7 OpenCode refusal codes keep socket open, suppress raw error bubble fall-through, clear on next `sendMessage`, and omit `DS-13` Reconnect button.
7. **`[unit]` `W40` support dry run (`opencode-w40-support-dry-run.test.ts`):** Verifies `confirmed`, `provider_failed`, `unknown_exposure`, and `legal_hold` (Art. 12(4)) flows, Art. 33 72h STOP banner in Template 3, team voice (`"we"`/`"the Soleur team"`), explicit `UTC` + `CET/CEST` timezones, CET/CEST holiday routing, CTO escalation triggers, and zero PII / zero internal IDs / zero `OD-08` overclaims; `repo-wide-containment.test.ts` passes.
8. **`[integration]` TOM 4/7 & RLS/WORM parity (`scripts/check-tom4-rls-posture.sh`, `scripts/check-tom4-rls-posture.test.sh`):** All assertions pass at 26 WORM functions / 26 ledgers; mutating `guard_opencode_offboarding_events_worm` drives the gate RED.

### Property-Based & Edge Cases

- **`[unit]` Property test (`fast-check` in `opencode-offboarding-state.test.ts`):** Over arbitrary `(layer1, layer2, layer3, layer4, legalHoldActive)` tuples, the evaluator NEVER emits `overallStatus === "confirmed"` unless all four layers are `"confirmed"` AND `legalHoldActive === false`.
- **`[unit]` Property test (`opencode-ws-provenance-client.test.tsx`):** Over arbitrary turn sequences containing at least one `costProvenance: "unavailable"` event with any `totalCostUsd >= 0`, `reduceUsageUpdate` NEVER collapses back to `"reported"`/`"estimated"` and the formatter NEVER outputs `$0.00` or `~$0.0000`.
- **`[unit]` Edge case — non-probing order:** Calling `GET /api/services/opencode/status`, `POST .../revoke`, or `POST /api/services/opencode/offboard` as an authenticated non-member returns `403` before `resolveWorkspaceOrganizationIdFromDb` or `isOpencodeOpenRouterByokEnabled` is invoked.
- **`[unit]` Edge case — `.down.sql` two-phase refusal:** `212_opencode_offboarding_state.down.sql` refuses drop when either `opencode_offboarding_states` or `opencode_offboarding_events` has `>= 1` row.

## Domain Review

**Domains relevant:** Product, Legal, Engineering, Finance, Operations, Support, Marketing *(Sales omitted — zero outbound pipeline or public pricing launch in this `$0.00` dark prep slice)*

**Brainstorm-recommended specialists:** `soleur:product:spec-flow-analyzer` (covered by UX Gate), `soleur:product:design:ux-design-lead` (covered by UX Gate), `soleur:legal:clo` (invoked in Phase 2.5 for Open Q2), `soleur:gdpr-gate` (invoked in Phase 2.7 — 0 Critical).

### Legal (CLO — Phase 2.5 Open Q2 Review)

**Status:** reviewed
**Assessment:** **APPROVE WITH CONDITIONS (`C1`–`C8` + `N1`, all folded into this plan).** Identified critical CI/disclosure conflict (`C1`): editing `dsar-export-allowlist.ts` triggers required CI `enforce-legal-lockstep` (`.github/workflows/pr-quality-guards.yml:172`), resolved via PR `#14403`-style minimal dark-at-merge DSAR metadata alignment (`11 -> 13` excluded tables across `207`–`212`) on `docs/legal/{data-protection-disclosure,gdpr-policy,privacy-policy}.md`, 3 Eleventy mirrors, 3 `LEGAL_DOC_SHAS` entries, `compliance-posture.md` top comment, and companion internal v1 audit `2026-12-counsel-review-14404-stage25b.md`, while keeping `terms-and-conditions.md`, `TC_VERSION 2.6.2`, `sub-processors.md`, Art. 30 registers, `customer-dpa-register.md`, and `## Vendor DPA Status` 100% frozen. Approved TOM 4 (`12 -> 14`), TOM 7 (`25 -> 26` WORM + `6 -> 7` mutable dark tables), TOM 17 (dark Art. 17(3)(e) + `10-year` L123-22 fix), N3-equivalent `safe_lifecycle` with dark `GET /status` short-circuit (`C4`) & owner/tenant binding (`C5`), opaque `legal_hold_reference_id` regex (`C6`), step `1.1` legal-hold check + Art. 12(4) notice (`C7`), and `W31` runtime projection guard + `W40` Art. 33 STOP / Art. 12(4) `legal_hold` templates (`C8`).

### Engineering, Finance, Operations, Support, Marketing (Brainstorm + Scoped Advisor + Plan Review Panel)

**Status:** reviewed
**Assessment:** Brainstorm domain assessments carried forward verbatim (3 binding CTO rulings; CFO `$0.00` spend + parameterized `W39` + WBS v2.5 `§Stage-2.5b` conservation; COO no-SSH runbooks + OD-12 backup grounding; Support `W40` templates/dry run; CMO `OD-02` offering names & `#14514` isolation). Scoped Advisor Consult (`pro`) + 5-seat Plan Review panel (`code-simplicity-reviewer`, `typescript-reviewer`, `architecture-strategist`, `cto`, `cmo`; all Standing Panel Check 1 PASS) resolved all 15 mechanical findings inline plus 4 operator-approved Taste refinements (9 RPCs collapsing grant read-back & inlining migration-212 anonymisation; `<ErrorCard>` + `<OpencodeNoticeCard>` UI primitive reuse; dedicated `212-opencode-offboarding-state.test.ts` + Guard 2 comment stripping; CMO `F1`–`F5` copy/offering-isolation/compliance-claim/template-fencing/`Jikigai operates Soleur` hardening) and confirmed both User-Challenge calls (CLO `C1` minimal DSAR lockstep; single PR with phase-boundary commits).

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed
**Agents invoked:** `soleur:product:spec-flow-analyzer`, `soleur:product:cpo`, `soleur:product:design:ux-design-lead`
**Skipped specialists:** none
**Pencil available:** yes *(committed `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-v2.pen` verified on disk: `342,427` bytes, SHA-256 `6ef57ccd…`, 18 frames / 18 Retina PNGs; untouched per CTO Item 2 ruling)*

#### Findings

- **CPO (Phase 2.5 & Phase 2.6 `single-user incident` Sign-Off):** **APPROVE WITH CONDITIONS (`C1`–`C5`, all folded):** kill-switch `safe_lifecycle_only` UI parity + fail-closed workspace resolution (`C1`), sticky chat provenance lattice + removing `totalCostUsd > 0` suppression + `usageEventId` dedup (`C2`), extending copy guard to `opencode-ui-copy-projection.ts` + banned `OD-08` claims + General-register plain copy (`C3`), `"we"`/`"the Soleur team"` voice & `UTC`+`CET/CEST` timezones in `W40` templates (`C4`), and customer-safe Art. 12(4) legal-hold error copy (`C5`).
- **UX Design Lead:** **PASS WITH CONDITIONS (`C1`–`C6`, all folded):** verified committed `delta-v2.pen` (`342,427` bytes), explicit 18-frame ownership including `01`/`04`/`04b`/`07` (`C1`), `ResponsiveModal` `role="alertdialog"` + `initialFocusRef` for Frame `06` (`C2`), Layer 2 `<Button aria-expanded>` & R3/R5 named control sets (`C3`), `text-soleur-accent-gold-text` across all normal gold text `<=16px` + `text-soleur-text-secondary` for disclosures (`C4`), paired light/dark red/amber/emerald classes with static guard (`C5`), and complete `ADR-255` primitive wiring (`C6`).
- **SpecFlow Analyzer:** Identified 4 blocking flow gaps (`B1`–`B4`) and 6 high-priority edge cases (`H1`–`H6`) — all folded.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains placeholder tokens, or omits the threshold fails `deepen-plan` Phase 4.6; verified populated (`single-user incident`, CPO sign-off obtained).
- **CLO `C1` Legal Lockstep Exception (Operator-Confirmed at Plan Review):** The brainstorm originally assumed zero edits to `docs/legal/*`; CLO and `.github/workflows/pr-quality-guards.yml:172` (`enforce-legal-lockstep`) proved that adding migration `212`'s two `users`-FK tables to `dsar-export-allowlist.ts` requires minimal PR `#14403`-style dark-at-merge DSAR metadata updates to `docs/legal/{data-protection-disclosure,gdpr-policy,privacy-policy}.md` (phrased as `"zero rendered customer UI while flags remain off and tables remain empty"`, plus 3 Eleventy mirrors, 3 `LEGAL_DOC_SHAS` entries, `compliance-posture.md` comment, and `2026-12-counsel-review-14404-stage25b.md`). `terms-and-conditions.md`, `TC_VERSION 2.6.2`, `sub-processors.md`, Art. 30 registers, `customer-dpa-register.md`, and `## Vendor DPA Status` remain 100% untouched.
- **Migration `212` ordinal:** Verified free across all `refs/remotes/origin/*` on `2026-12-24`; re-verify against `origin/main` at rebase/ship in case a sibling PR claims `212`.

## References & Research

- Brainstorm: [2026-12-24-opencode-stage3-dark-prep-brainstorm.md](../../brainstorms/2026-12-24-opencode-stage3-dark-prep-brainstorm.md)
- Spec: [spec.md](../../specs/feat-opencode-stage3-dark-prep/spec.md)
- Wireframe (Gate 4): [openrouter-connection-and-managed-onboarding-delta-v2.pen](../../../product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-v2.pen)
- WBS v2.5: [opencode-stage3-wbs-v2.5.md](../../../engineering/operations/references/opencode-stage3-wbs-v2.5.md)
- W10 Capacity Results: [opencode-w10-capacity-results.md](../../../engineering/operations/references/opencode-w10-capacity-results.md)
- Live OD-12 Backup Proof: [2026-12-23-od12-backup-window-verification-14404.md](../../../legal/audits/2026-12-23-od12-backup-window-verification-14404.md)
- Issue `#14404` | Draft PR `#14629` | Related `#13980`, `#9773`, `#14514`, `#14416`, `#14417`, `#14491`
