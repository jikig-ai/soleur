---
title: "feat: Wave 3B PR 5 (#14421, #14420) and cron-repo-binding-recheck Sentry routing"
type: feat
priority: p2-medium
domain: engineering
date: 2026-12-25
slug: feat-wave-3b-pr5-lint-advisories-cron-routing
branch: feat-one-shot-14421-14420-wave3b-pr5-cron-routing
lane: cross-domain
issue: 14421
closes: 14421
related_issues: [14421, 14420, 13980, 14378]
related_prs: [14683, 14324, 12293]
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat: Wave 3B PR 5 (#14421, #14420) and cron-repo-binding-recheck Sentry routing

## Enhancement Summary

**Deepened on:** 2026-12-25
**Sections enhanced:** Overview, Technical Approach, Implementation Phases 1–4, User-Brand Impact, Observability, Encryption Posture, Infrastructure (IaC), Acceptance Criteria, Test Scenarios, Rollback (new), Dependencies & Risks, and paired `tasks.md`
**Research & review agents used:** Verify-the-Negative & Citation/Rule-ID Auditor, Security Sentinel (`security-sentinel`), Data Integrity & Compliance Auditor (`data-integrity-guardian` + `legal-compliance-auditor`), Observability & Deployment Verifier (`observability-coverage-reviewer` + `deployment-verification-agent`), Test Design & User-Impact Deepener (`test-design-reviewer` + `pattern-recognition-specialist` + `user-impact-reviewer`)

### Key Improvements

1. **Compliance & schema parity fixes:** Completed `## Encryption Posture` with required ADR-343 `in_transit` fields (`min_tls_version`, `pqc_kex`, `pqc_evidence`, `disclosed_as: "not-publicly-claimed"`), added `bash scripts/lint-legal-registers.sh` to Phase 4 / AC-10, and documented all 8 legal-lint script invariants (`check-pa-22.sh`, `lint-legal-registers.sh` HTML-comment scan, `guards_providers.py` comment closure, `legal-doc-consistency.test.ts` RCS regex).
2. **Observability & deployment hardening:** Corrected logger-layer citations (`github-on-event.ts` Inngest `ctx.logger.warn` → Vector non-JSON passthrough; `agent-on-spawn-requested.ts` `leader_class_disabled` → `reportSpawnDeadLetter` paging `ActiveMembers`; Better Stack source `2457081` = `soleur-inngest-vector-prd`), added structured `logger.warn("scope.grant.retired_class_rejected")` in `grant/route.ts`, upgraded `discoverability_test` to pipe-free `jq` scoped to `cron-monitor-failure.detectorIds`, fixed the post-merge curl to stdin-config (ADR-280, zero token on argv), and added `## Rollback` with all 5 Sentry IaC invariants.
3. **Security, accuracy & test precision:** Fixed the stale `HTTP 410 on /send` contradiction in `## Infrastructure (IaC)`, narrowed AC-6 honestly around `resolve-installation` ordering, corrected `ADR-036` `key-rotate.yml` automation scope (`owner_step_pending` for GitHub App webhook alignment), closed the `kb-archive-exempt` TOCTOU window with a pre-merge exact-set check on final `HEAD`, added `Object.prototype.hasOwnProperty.call` in `isKnownGitHubActionClass`, corrected 6 exact line ranges (notably `tool-surface.test.ts` `L39-45` so `L46` `"knowledge.kb_drift"` is never touched), and surfaced all 3 pre-Partner-#1 UI edge cases directly in `## User-Brand Impact`.

### New Considerations Discovered

- `GitHubCard` (`components/dashboard/today-card.tsx`) overrides `useActionSend`'s `no_scope_grant` copy to point at `Settings -> Scope grants` (a dogfood-only loop for legacy `cve-*`/`secret-scan-*` drafts, safely discardable via `/discard`; gated before Partner `#1` by Follow-up 1).
- `public.grant_action_class` RPC (`063_post_workspace_rpc_repair.sql`) does not enforce retired classes in SQL, while runtime execution remains 100% fail-closed via `isDenied()` / `isGranted()`, webhook drops, Inngest deadletter, and `!leaderModule`.
- Both `sentry-audit-gate.yml` (advisory PR check) and `apply-sentry-infra.yml` (pre-apply audit step) emit the expected non-blocking Class A `::warning::` (`exit 0`) for `cron-repo-binding-recheck` until `terraform apply` runs on merge.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Wave 3B PR 5 lands on `origin/main` after PR `#14683` (`c49b1b0049`, which closed `#14379` and `#14378` and materialized `cron-repo-binding-recheck` in Sentry). This plan combines three explicitly requested, tightly bounded deliverables while keeping all external holds (`#14580`, `#14380`, Anthropic ZDR before `2026-12-28`, and Gate A DPA / `P-4`) tracked and untouched:

1. **`#14421` — Remediate legacy infra-lint prose debt:** Resolve all 10 pre-existing findings reported by `python3 scripts/lint-infra-no-human-steps.py` across four legacy documents (`2026-05-12-feat-bg-readiness-concurrency-hardening-plan.md`, `2026-05-18-feat-soleur-ai-uptime-alerting-plan.md`, `ADR-036`, and `ADR-038`) using narrow, dated `<!-- lint-infra-ignore start: ... -->` … `<!-- lint-infra-ignore end -->` regions plus dated superseding notes where CI automation has since landed — without weakening the linter or moving path-pinned legacy plans.
2. **`#14420` (Ref `#13980`) — Retire inactive ops-only GitHub advisory routines (`repository_advisory`, `secret_scanning_alert`):** Per CTO binding ruling, restoring `repository_advisory` or `secret_scanning_alert` webhook/API handling without widening `soleur-customer` permissions or adding a cross-App credential fallback is technically impossible (GitHub requires `repository_advisories: read` and `secret_scanning_alerts: read`). This PR removes dead `security.cve_alert` Inngest dispatch and leader-prompt execution, fail-closes both new grants (`POST /api/scope-grants/grant` → `410 action_class_retired` with structured `logger.warn`) and runtime grant resolution (`isDenied()` / `isGranted()` → `null` before Supabase, which also fail-closes `POST /api/dashboard/today/[id]/send` via its existing `isGranted()` gate with `403 no_active_grant` and zero WORM `action_sends` writes) while preserving historical WORM audit rendering and revocation (`ACTION_CLASSES` / `ACTION_CLASS_COPY` pure-copy update + `/api/scope-grants/revoke`), updates ADR-036, ADR-350, `inngest-luks-cutover-6894.md`, and the 4 internal `knowledge-base/legal/` records (conditioned on merge), touches zero `.tsx` files and zero `docs/legal/*` files, and uses **`Ref #14420`** (not `Closes #14420`) until explicit owner scope approval is recorded.
3. **Two-PR Sentry cron-monitor routing follow-up (`#14378` PR 2, Ref `#13980`):** Move `sentry_cron_monitor.cron_repo_binding_recheck` from `local.cron_monitor_alert_unrouted` into `sentry_alert.cron_monitor_failure.monitor_ids` in `apps/web-platform/infra/sentry/cron-monitor-alerts.tf`, update `apps/web-platform/infra/sentry/alert-reference.json` with live-verified detector ID `"2970385"` (25 → 26 detectors), and update `cron-monitors.tf` and `apps/web-platform/infra/sentry/README.md` in strictly **declared** tense.

## Research Insights

### Premise Validation (Phase 0.6)

- **PR `#14683` (`c49b1b00491ab85a5f238f7a30b1852ef5952c1a`, merged `2026-12-25T18:15:28Z`):** Confirmed MERGED; closed `#14379` and `#14378`; added `sentry_cron_monitor.cron_repo_binding_recheck` (`apps/web-platform/infra/sentry/cron-monitors.tf:1045-1055`) and listed it in `local.cron_monitor_alert_unrouted` (`apps/web-platform/infra/sentry/cron-monitor-alerts.tf:71`).
- **Live Sentry verification (read-only via Doppler `prd_terraform` `SENTRY_IAC_AUTH_TOKEN`):** Confirmed `cron-repo-binding-recheck` monitor is live and `active` (`id: "211cc446-c55a-435e-b3dc-a0f2ed90abf7"`), its `monitor_check_in_failure` detector ID is **`"2970385"`** (`workflowIds: []`, `latestGroup: null`), and live `cron-monitor-failure` workflow (`id: "1297055"`, `enabled: true`) currently binds `25` detectors (max `"2607514"`).
- **Target issues:** `#14421` (`OPEN`, `Phase 4: Validate + Scale`, `priority/p3-low`, `type/chore`), `#14420` (`OPEN`, `Phase 4: Validate + Scale`, `priority/p2-medium`, `type/feature`), `#13980` (`OPEN`, `Phase 4: Validate + Scale`, `domain/product`).
- **External holds verified live:** `#14580` (`OPEN`, `action-required`, `decision-challenge`), `#14380` (`OPEN`, `action-required`, `decision-challenge`). **Premise note on `#14422`:** GitHub issue `#14422` itself was `CLOSED` by PR `#14517` (which shipped the empty Gate-A binding substrate with `gate-a-binding-records.json = []`); the live **Gate A DPA / `P-4` hold** remains open (`customer-dpa-register.md` has `0` signed rows, `article-30-2-register.md` keeps `P-4` `RESERVED`, `GitHub Inc` stays `PENDING`, Anthropic ZDR stays `unsigned` ahead of `2026-12-28`). All four external holds remain untouched.
- **Collision pre-check:** `collision-precheck.sh` for `#14421` and `#14420` hit only this branch's own draft PR `#14704` (`feat-one-shot-14421-14420-wave3b-pr5-cron-routing`, `isDraft: true`); `#13980` returned `exit=0`. Zero foreign collisions.
- **Linter baseline (`python3 scripts/lint-infra-no-human-steps.py`):** Exited `1` with exactly 10 findings across the 4 named files:
  - `knowledge-base/project/plans/2026-05-12-feat-bg-readiness-concurrency-hardening-plan.md`: L269
  - `knowledge-base/project/plans/2026-05-18-feat-soleur-ai-uptime-alerting-plan.md`: L58, L223, L267, L310, L312, L317
  - `knowledge-base/engineering/architecture/decisions/ADR-036-github-app-webhook-as-second-multi-source-ingress.md`: L50
  - `knowledge-base/engineering/architecture/decisions/ADR-038-team-workspace-multi-user-organizations-and-workspace-members.md`: L25, L126
- **Path-pin check on the 2 legacy plans:** `2026-05-12-feat-bg-readiness-concurrency-hardening-plan.md` is explicitly pinned at `scripts/lib/test-affected-paths.sh:3314` (and comments in `session-state.sh`, `session-state.test.sh`, `lease-protects-active.test.sh`); `2026-05-18-feat-soleur-ai-uptime-alerting-plan.md` is cited at `apps/web-platform/infra/uptime-alerts.tf:10`. Neither file may be moved or archived. Because `scripts/ci-kb-archive-gate.sh` (the `kb-archive` member of `guards-ruleset`) flags any modified live file under `knowledge-base/project/plans/`, PR `#14704` must archive its own plan/spec dir at ship time AND carry the verified live GitHub label `kb-archive-exempt` (`SOLEUR_SKIP_KB_ARCHIVE_GATE=1` locally on `gh pr merge`).
- **ADR corpus check:** Reviewed `ADR-036`, `ADR-038`, `ADR-350`, `ADR-042`, `ADR-031`. No proposed mechanism collides with a rejected alternative; ADR-350 explicitly rejects widening `soleur-customer` permissions or adding cross-App fallback.

### Property List & Cut List (Phase 0.6b)

**Property List (discrete observable outcomes):**

1. Full-scan `python3 scripts/lint-infra-no-human-steps.py` exits `0` without weakening the linter or breaking path pins on the 4 legacy documents (`#14421`).
2. Inactive `repository_advisory` and `secret_scanning_alert` (`security.cve_alert`) dispatch/leader execution code is retired cleanly without widening `soleur-customer` permissions, adding cross-App fallback, tripping `cron-github-app-drift-guard`, or breaking historical WORM audit rendering or grant revocation (`#14420`).
3. New `scope_grants` authorizations for `security.cve_alert` fail closed (`410 action_class_retired`), while existing grants remain revocable and `ACTION_CLASS_COPY` accurately describes the retired status without touching `.tsx` UI files (`#14420`).
4. Internal compliance records (`article-30-register.md`, `PA-22.md`, `anthropic.md`, `compliance-posture.md`), `ADR-036`, `ADR-350`, and `inngest-luks-cutover-6894.md` reflect the retirement honestly (merge-conditioned where append-only), with zero edits to `docs/legal/*`, `LEGAL_DOC_SHAS`, `TC_VERSION`, or external holds (`#14420`).
5. `sentry_cron_monitor.cron_repo_binding_recheck` is declared routed in `sentry_alert.cron_monitor_failure.monitor_ids` (removed from `local.cron_monitor_alert_unrouted`), with `alert-reference.json` updated (`"2970385"`, 26 detectors), declared-tense prose in `cron-monitors.tf` and `README.md`, and all Sentry/C4 parity gates green (`#14378` PR 2 follow-up).

**Cut List (mechanisms cut before research/design):**

- *New polling / public GHSA advisory scanner* → does not cover private repo `repository_advisory` or `secret_scanning_alert` without widening customer App permissions; violates `#14420` constraint and `#13980` soft freeze → **Cut**.
- *Removing `security.cve_alert` from `ACTION_CLASSES` / `ACTION_CLASS_COPY` or editing `.tsx` UI components* → breaks historical WORM `humanTitle()` rendering + `/api/scope-grants/revoke`, and trips `wg-ui-feature-requires-pen-wireframe` while `Scope Grants` is already slated for `FR2b` Partner Mode removal → **Cut** (deferred to a tracked pre-Partner-#1 follow-up issue).
- *Removing `repository_advisories`/`secret_scanning_alerts` from `apps/web-platform/infra/github-app-manifest.json`* → trips `cron-github-app-drift-guard` `permission_unexpected_grant` while live `soleur-ai` retains those grants (same precedent as `#8714` `packages: read`) → **Cut** (tracked separately for future live ops-App cleanup).
- *Editing `sentry-monitors-audit.sh` or `model.c4` for `cron_repo_binding_recheck` routing* → declared cron monitor count stays `32` (`c4-count-parity.test.sh` 13/13 and `sentry-monitors-audit.test.sh` T25 already green at `32`) → **Cut**.

### Key Institutional Learnings Applied

- `workflow-patterns/2026-11-07-a-routing-change-is-declared-until-the-apply-and-the-prose-must-say-so.md` (PR `#12293`): Write pre-apply cron-routing prose strictly in **declared** tense, never settled tense; confirm post-apply via `detectorIds | index("2970385") != null`.
- `2026-10-11-two-pr-rule-monitor-routing-recipe.md`: Exact 4-move PR 2 routing recipe (`cron-monitor-alerts.tf` + `alert-reference.json` with `jq -S` canonicality); note expected pre-apply Class A `::warning::` on merge run.
- `2026-12-25-repo-binding-recheck-await-with-signal-and-sentry-rule-guards.md` (PR `#14683`): Grep `vi.mock(...)` stubs across `apps/web-platform/test/` whenever touching shared server modules; keep `_cron-shared.ts` untouched.
- `security-issues/2026-12-21-null-repo-binding-bypass-and-review-round-hardening.md` (PR `#14324`): Keep `reportSilentFallback` payloads plain `{ name, message }`; keep `/api/webhooks/github-customer` pre-DB drop invariants intact.
- `workflow-patterns/2026-07-04-human-in-the-loop-infra-steps-are-an-automation-bug-not-a-runbook-step.md` & `2026-11-19-a-verdict-covers-only-the-checks-that-ran-and-every-quoted-command-owes-its-required-inputs.md`: Use narrow dated `<!-- lint-infra-ignore start: ... -->` … `<!-- lint-infra-ignore end -->` comments; run `lint-infra-no-human-steps.py` explicitly because `core.hooksPath=/dev/null` disables lefthook in worktrees.

### Stack & Runtime Facts Verified

- `apps/web-platform/package.json`: `next: "~16.4.6"`, `react: "^19.1.0"`, `typescript: "^5.7.0"` (App Router `apps/web-platform/app/api/scope-grants/grant/route.ts`, dynamic `export const dynamic = "force-dynamic"`, zero new routes, zero new Client Components, zero new Server Functions).
- Built-in stack detectors: `detect-nextjs-react.sh` → `stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=present`; `detect-mastra.sh` → `stack=none`; `tsconfig.json` present → `soleur:typescript-node` + `soleur:nextjs-react`.
- Verified GitHub labels: `kb-archive-exempt`, `domain/engineering`, `domain/product`, `priority/p2-medium`, `priority/p3-low`, `type/chore`, `type/feature`, `deferred-scope-out`, `action-required`, `decision-challenge`.
- External research decision (Phase 1.6): Skipped — all GitHub App permission/event constraints, live Sentry detector/workflow state, linter regex internals, and legal register contracts were verified directly against repository code and live read-only Sentry API.

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --limit 200` across all 31 planned file paths (including `is-granted.ts`) with standalone `jq --arg path` and found zero matches.

## Problem Statement / Motivation

1. **Legacy infra-lint debt (`#14421`):** Full-scan `python3 scripts/lint-infra-no-human-steps.py` currently fails with 10 pre-existing violations across 4 historical files. Three are pure lexical false positives (`2026-05-12` Risk #5 abnormal-exit note; `ADR-038` lines 25 and 126 describing automated bwrap mounts), and seven are historical May 2026 prose already superseded by automated CI workflows (`apply-sentry-infra.yml` full-root uptime+cron auto-apply; `key-rotate.yml` / `scripts/key-rotate.sh`). Leaving full-scan red hides future debt and forces every contributor to interpret 10 known failures.
2. **Inactive ops-only GitHub advisory routines (`#14420`, Ref `#13980`):** Since Wave 3B PR 2 (`#14324`, ADR-350), `/api/webhooks/github` verifies and drops every ops delivery, and `/api/webhooks/github-customer` subscribes only to `issues`, `pull_request`, `push`, and `workflow_run`. Dead `security.cve_alert` code still sits in `github-on-event.ts`, `github-event-strategies.ts`, and `leader-prompts/security.cve_alert.ts`; `POST /api/scope-grants/grant` still allows writing dead `security.cve_alert` grant rows; `ACTION_CLASS_COPY` still advertises active CVE handling; and internal legal records (`article-30-register.md`, `PA-22.md`, `anthropic.md`) still describe `security.cve_alert` as active.
3. **Unrouted cron monitor (`#14378` PR 2 follow-up):** PR `#14683` created `sentry_cron_monitor.cron_repo_binding_recheck` in `local.cron_monitor_alert_unrouted` under the two-PR rule (`#8630`). The monitor is now live in Sentry (`detectorIds` `"2970385"`), so missed or failed check-ins currently open an issue that emails nobody until PR 2 moves it into `sentry_alert.cron_monitor_failure.monitor_ids`.

## Proposed Solution

Execute three cleanly partitioned, verifiable phases in one PR (`#14704`) following the CTO binding rulings (`decision-challenges.md`), CLO legal boundaries, and CPO product guardrails:

- **Workstream A (`#14421`):** Wrap each of the 10 flagged lines in narrow, dated `<!-- lint-infra-ignore start: 2026-12-25 (#14421) — ... -->` … `<!-- lint-infra-ignore end -->` comments at the files' existing paths, add concise dated superseding context notes in `2026-05-18-feat-soleur-ai-uptime-alerting-plan.md` and `ADR-036`, and leave `scripts/lint-infra-no-human-steps.py` untouched.
- **Workstream B (`#14420`, Ref `#13980`):** Explicitly retire `repository_advisory` / `secret_scanning_alert` (`security.cve_alert`) runtime dispatch and leader execution without widening `soleur-customer` permissions, adding ops fallback, editing `github-app-manifest.json`, editing `.tsx` components, or touching `docs/legal/*`. Retain `security.cve_alert` in `ACTION_CLASSES` and `ACTION_CLASS_COPY` for WORM audit readability and revocation, block new grants at `POST /api/scope-grants/grant` with HTTP `410` `{ error: "action_class_retired" }`, update `ACTION_CLASS_COPY["security.cve_alert"].description` (pure copy), amend `ADR-036`, `ADR-350`, `inngest-luks-cutover-6894.md`, and the 4 internal `knowledge-base/legal/` files (merge-conditioned), and file two tracked follow-up issues (UI hiding pre-Partner-#1; live ops-App permission cleanup on `soleur-ai`).
- **Workstream C (`cron_repo_binding_recheck` Sentry routing):** Move `cron_repo_binding_recheck` from `local.cron_monitor_alert_unrouted` into `sentry_alert.cron_monitor_failure.monitor_ids` (`LC_ALL=C` sorted), append `"2970385"` into `alert-reference.json` (`25 -> 26` detectors, `jq -S` canonical), and update `cron-monitors.tf` and `infra/sentry/README.md` in strictly declared tense.

## Technical Approach

### Architecture & Invariants

1. **Fail-closed `security.cve_alert` retirement boundaries:**
   - **Webhook ingress (already enforced, unchanged):** `/api/webhooks/github` verifies and drops all ops deliveries (`app/api/webhooks/github/route.ts`); `/api/webhooks/github-customer` drops `repository_advisory` and `secret_scanning_alert` pre-binding and pre-DB (`server/webhooks/github-customer-pipeline.ts` `CUSTOMER_GITHUB_EVENT_TABLE`).
   - **Inngest event consumer (`server/inngest/functions/github-on-event.ts`):** Removing `{ event: "security.cve_alert" }` from `triggers` and removing `"security.cve_alert"` from `GITHUB_EVENT_STRATEGIES` ensures any replayed `security.cve_alert` payload deadletters deterministically at `schema-gate` (`unknown_action_class=security.cve_alert`) with zero DB writes and zero BYOK leases.
   - **Leader-prompt runtime (`server/inngest/leader-prompts/` & `server/inngest/functions/agent-on-spawn-requested.ts`):** Deleting `leader-prompts/security.cve_alert.ts` and removing `"security.cve_alert"` from `LeaderActionClass` and `LEADER_PROMPTS` causes `agentOnSpawnRequestedHandler` (`agent-on-spawn-requested.ts`) to fail closed via its existing `!leaderModule` guard (`failure_reason: "leader_class_disabled"`) with zero Anthropic or GitHub API calls.
   - **Scope-grant write & resolution boundaries (`server/scope-grants/action-class-map.ts`, `server/scope-grants/is-granted.ts`, `app/api/scope-grants/grant/route.ts`):** Export `RETIRED_ACTION_CLASSES: ReadonlySet<ActionClass> = new Set(["security.cve_alert"])` and `isRetiredActionClass(ac: ActionClass): boolean` (with TSDoc; zero imports / zero `process.env`, preserving `.dependency-cruiser.cjs` D4 value-safe invariant and avoiding the 8 Vitest files that mock `@/server/scope-grants/is-granted` without `importOriginal`). In `server/scope-grants/is-granted.ts`, compose `isDenied(actionClass: ActionClass)` to return `ACTION_CLASS_DENYLIST.has(actionClass) || isRetiredActionClass(actionClass)` (keeping `ACTION_CLASS_DENYLIST: ReadonlySet<ActionClass>` and `isDenied(actionClass: ActionClass)` signatures intact for `test/lint/action-class-typed-literals.test.ts` and documenting emergency denylist vs permanent retirement); because `isGranted()` short-circuits `if (isDenied(actionClass)) return null;` before Supabase, pre-existing historical grant rows (or any direct PostgREST `public.grant_action_class` RPC insert, which has no SQL retired-class check in migration `063`) never authorize active dispatch, AND `POST /api/dashboard/today/[id]/send` (`send/route.ts:378-385`, after `if (existing)` replay handling and before `writeActionSend`/`enqueueAgentSpawn`) already fails closed on both fresh drafts and `case "replay"` with `403 { error: "no_active_grant", action_class: actionClass }` — zero WORM `action_sends` writes and zero CTO pages with zero edits to `send/route.ts` (note: on `GitHubCard`, `DENY_REASON_COPY.no_scope_grant` points to `Settings -> Scope grants`; historical drafts remain discardable via `/discard`, and Follow-up 1 cleans up the UI before Partner `#1`). In `POST /api/scope-grants/grant`, import `isRetiredActionClass` directly from `action-class-map.ts` (never re-exported from `is-granted.ts`), emit a structured `logger.warn({ action_class: actionClass, userId }, "scope.grant.retired_class_rejected")` via `@/server/logger` (level 40 clears `vector.toml` WARN+ filter; `userId` auto-pseudonymized to `userIdHash`), and return `NextResponse.json({ error: "action_class_retired" }, { status: 410 })` immediately after `isKnownActionClass(actionClass)`. Leave `POST /api/scope-grants/revoke` admitting all `ACTION_CLASSES` so historical grants remain revocable. Keep `ACTION_CLASSES` (16 entries) and `ACTION_CLASS_COPY` intact so `humanTitle("security.cve_alert")` never trips `warnSilentFallback` on historical WORM `audit_sections` / `template_authorizations` / `today-card` records.
   - **Ops App manifest parity (`apps/web-platform/infra/github-app-manifest.json`):** Untouched so `cron-github-app-drift-guard` does not emit `permission_unexpected_grant` while live `soleur-ai` retains those grants (same precedent as `#8714` `packages: read`).
2. **NFR Register Impact (`knowledge-base/engineering/architecture/nfr-register.md`):**
   - `NFR-003` (Service-Level Monitoring): Strengthened once `apply-sentry-infra.yml` applies the `cron_repo_binding_recheck` route (`cron-monitor-failure` emails org members on missed/failed daily binding rechecks).
   - `NFR-024` / `NFR-041` (Attack Prevention / Link-Level Access Control): Strengthened by removing dead `security.cve_alert` trigger/leader code and fail-closing `POST /api/scope-grants/grant` with HTTP `410` for retired classes while preserving `soleur-customer` least-privilege boundaries.
   - Zero regressions across all 50 registered NFRs.

### Implementation Phases

#### Phase 1: Workstream A — Remediate 10 Legacy Infra-Lint Findings (`#14421`)

1. **`knowledge-base/project/plans/2026-05-12-feat-bg-readiness-concurrency-hardening-plan.md`:**
   - Wrap line 269 (Risk #5 abnormal-exit lease note) in a paired `<!-- lint-infra-ignore start: 2026-12-25 (#14421) — false-positive lexical co-occurrence in Risk #5 describing abnormal-exit lease recovery, not a human-run infra step; path pinned by scripts/lib/test-affected-paths.sh -->` … `<!-- lint-infra-ignore end -->` region. Keep the file at its exact path.
2. **`knowledge-base/project/plans/2026-05-18-feat-soleur-ai-uptime-alerting-plan.md`:**
   - Insert a concise dated historical callout under the top heading noting that `.github/workflows/apply-sentry-infra.yml` now full-root auto-applies both cron and uptime monitors and ADR-328 moved marketing-site uptime to Better Stack (verify zero `ACTOR_RES` + `IMPERATIVE_RES` co-occurrence across adjacent non-blank lines — even across blank lines — in the new callout text).
   - Wrap 5 tight regions covering all 6 flagged lines — `L58`, `L223`, `L267`, `L310–L312` (adjacent non-blank pair), and `L317` — in paired `<!-- lint-infra-ignore start: 2026-12-25 (#14421) — historical May 2026 plan prose superseded by full-root apply-sentry-infra.yml (ADR-328); path pinned by apps/web-platform/infra/uptime-alerts.tf -->` … `<!-- lint-infra-ignore end -->` regions. Keep the file at its exact path.
3. **`knowledge-base/engineering/architecture/decisions/ADR-036-github-app-webhook-as-second-multi-source-ingress.md`:**
   - Wrap line 50 only (tight inline wrap directly above and below L50 with no blank lines, verified `markdownlint` `MD032` exit `0`) in `<!-- lint-infra-ignore start: 2026-12-25 (#14421) — historical May 2026 consequence superseded for Terraform random_id replacement, Doppler sync, and redeploy by .github/workflows/key-rotate.yml and scripts/key-rotate.sh (ADR-317; GitHub App webhook-secret alignment stays owner_step_pending) -->` … `<!-- lint-infra-ignore end -->`. Do not alter existing headings or historical decision prose (cited by `article-30-register.md` PA-17).
   - Append a concise dated `## Amendment 2026-12-25 — automated webhook-secret rotation & advisory routine retirement (#14421, Ref #14420)` section (with blank lines around the heading for `MD022`, backticks around any URL/path for `MD034`, and single trailing newline for `MD047`) noting: (a) Terraform `random_id` replacement, Doppler sync, and redeploy for webhook secrets are automated via `.github/workflows/key-rotate.yml` and `scripts/key-rotate.sh` (ADR-317, superseding the historical `terraform apply -replace=...` command), while GitHub App-side webhook secret alignment remains an explicit `owner_step_pending` step (`ops-github-app-webhook-align.sh` / `bootstrap-customer-github-app.sh --stage webhook-align`); (b) customer webhook ingress moved to `/api/webhooks/github-customer` (ADR-350) and the `repository_advisory` / `secret_scanning_alert` (`security.cve_alert`) routines are retired under `#14420` (pending explicit owner approval to close `#14420`). Ensure the new amendment prose introduces zero `STRONG_ACTOR_RE` + `IMPERATIVE_RES` co-occurrences across same or adjacent non-blank lines.
4. **`knowledge-base/engineering/architecture/decisions/ADR-038-team-workspace-multi-user-organizations-and-workspace-members.md`:**
   - Wrap lines 25 and 126 individually (tight wrap above and below each standalone paragraph, verified `markdownlint` exit `0`) in `<!-- lint-infra-ignore start: 2026-12-25 (#14421) — false-positive lexical co-occurrence describing automated bwrap sandbox mounts, not a human-run infra step -->` … `<!-- lint-infra-ignore end -->`. Do not alter existing headings or historical decision prose (cited by `article-30-register.md` PA-20).
5. **Phase 1 verification:** Run full-scan `python3 scripts/lint-infra-no-human-steps.py` (expect exit `0`, zero findings), `bash scripts/lint-infra-no-human-steps.test.sh` (all cases green), and `npx --no-install markdownlint -c .markdownlint.json` on `ADR-036` and `ADR-038` (note `.markdownlintignore` excludes `knowledge-base/project/`).

#### Phase 2: Workstream B — Retire Inactive `security.cve_alert` / Advisory Routines (`#14420`, Ref `#13980`)

1. **Remove dead Inngest dispatch & event strategy:**
   - `apps/web-platform/server/inngest/functions/github-event-strategies.ts`: remove `"security.cve_alert"` from `GitHubActionClass` union and `GITHUB_EVENT_STRATEGIES`; remove `"security"` from `OwningDomain` (verified solely referenced by `github-on-event.ts` and `github-event-strategies.test.ts`); switch `isKnownGitHubActionClass` from `s in GITHUB_EVENT_STRATEGIES` to `Object.prototype.hasOwnProperty.call(GITHUB_EVENT_STRATEGIES, s)` (preventing prototype-chain hits like `"toString"` / `"constructor"`); update header/field docstrings (`4` → `3`, drop `security`).
   - `apps/web-platform/server/inngest/functions/github-on-event.ts`: remove `{ event: "security.cve_alert" }` from `triggers`, remove `case "security.cve_alert"` from `deriveSourceRef` and `extractRawPreview`, and update file header / `deriveSourceRef` doc comments (`3 active GitHub event classes`; `security.cve_alert` retired under `#14420`). Keep `byok-audit-writer-sweep` and `resolveKeyOwnerThenLease` intact (`byok-lease-mode-wiring.test.ts` parity) and ensure zero unused imports/vars (`test/eslint-config.test.ts` ratchet).
2. **Remove dead leader prompt & clean spawn comments:**
   - Delete `apps/web-platform/server/inngest/leader-prompts/security.cve_alert.ts`.
   - `apps/web-platform/server/inngest/leader-prompts/constants.ts`: remove `"security.cve_alert"` from `LeaderActionClass`.
   - `apps/web-platform/server/inngest/leader-prompts/index.ts`: remove `securityCveAlert` import and `"security.cve_alert"` map entry; update comment at `L53` (`Exactly 5 classes` → `4`).
   - `apps/web-platform/server/inngest/functions/agent-on-spawn-requested.ts`: remove stale `cve` / `security.cve_alert` comment references (`L445-447` and `L1034`). Keep the existing `!leaderModule` fail-closed guard (`failure_reason: "leader_class_disabled"`) unchanged (optionally harden lookup with `Object.prototype.hasOwnProperty.call(LEADER_PROMPTS, actionClass)`).
3. **Fail-close grants & runtime `isGranted()` + pure-copy description update (ZERO `.tsx` edits):**
   - `apps/web-platform/server/scope-grants/action-class-map.ts`: keep `"security.cve_alert"` in `ACTION_CLASSES`, `ACTION_CLASS_DEFAULTS`, and `ACTION_CLASS_CATEGORY` (preserving WORM audit/revoke compatibility); export `RETIRED_ACTION_CLASSES: ReadonlySet<ActionClass> = new Set(["security.cve_alert"])` and `export function isRetiredActionClass(ac: ActionClass): boolean` with TSDoc (zero imports / zero `process.env`).
   - `apps/web-platform/server/scope-grants/is-granted.ts`: import `isRetiredActionClass` from `./action-class-map` (do NOT re-export it) and compose `isDenied(actionClass: ActionClass)` to return `ACTION_CLASS_DENYLIST.has(actionClass) || isRetiredActionClass(actionClass)` (keeping `isDenied(actionClass: ActionClass)` and `ACTION_CLASS_DENYLIST: ReadonlySet<ActionClass>` signatures intact for `test/lint/action-class-typed-literals.test.ts`, and adding a concise comment distinguishing temporary emergency denylist vs permanent retirement). Because `isGranted()` checks `if (isDenied(actionClass)) return null;` before Supabase, `POST /api/dashboard/today/[id]/send` (`send/route.ts:378-385`) also fails closed automatically on fresh and replay drafts with `403 no_active_grant` (zero WORM `action_sends` writes, zero edits to `send/route.ts`).
   - `apps/web-platform/app/api/scope-grants/grant/route.ts`: import `isRetiredActionClass` directly from `@/server/scope-grants/action-class-map` and `logger` from `@/server/logger`; immediately after `isKnownActionClass(actionClass)`, when `isRetiredActionClass(actionClass)` is true, emit `logger.warn({ action_class: actionClass, userId }, "scope.grant.retired_class_rejected")` and return `NextResponse.json({ error: "action_class_retired" }, { status: 410 })`. Keep `app/api/scope-grants/revoke/route.ts` unchanged.
   - `apps/web-platform/lib/messages/action-class-copy.ts`: update **only** `ACTION_CLASS_COPY["security.cve_alert"].description` to `"Retired: GitHub advisory and secret-scanning routines are inactive under the least-privilege customer GitHub App."` (113 chars ≤ 200, one sentence; `title: "CVE security alert"` and `category: "Security"` unchanged).
4. **Update & add tests (RED → GREEN):**
   - `apps/web-platform/test/server/inngest/github-event-strategies.test.ts`: assert the 3 active classes (`engineering.ci_failed`, `engineering.pr_review_pending`, `triage.p0p1_issue`), `expect(isKnownGitHubActionClass("security.cve_alert")).toBe(false)`, and prototype-chain safety (`expect(isKnownGitHubActionClass("toString")).toBe(false)`).
   - `apps/web-platform/test/server/inngest/github-on-event.test.ts`: add regression test with `name: "security.cve_alert"`, `v: "1"`, `githubEvent: "repository_advisory"`, and **valid JSON `rawBody`** (anti-vacuous so `schema_v`/`rawBody` cannot mask `!isKnownGitHubActionClass`) asserting `schema-gate` returns `{ deadlettered: true, reason: "unknown_action_class=security.cve_alert" }` with zero DB/BYOK/binding calls and `mockLogger.warn` called.
   - `apps/web-platform/test/server/inngest/leader-prompts/prompt-version-stability.test.ts`: update header (`5` → `4`), `EXPECTED_CLASSES` (5 → 4), `it("covers exactly 5 action classes", ...)` + `expect(keys).toHaveLength(4)` (`L36-40`), drop `LEADER_PROMPTS["security.cve_alert"].model` assertion + `cve_alert` comment (`L85-89`), and add `expect(LEADER_PROMPTS).not.toHaveProperty("security.cve_alert")`.
   - `apps/web-platform/test/server/inngest/leader-prompts/tool-surface.test.ts`: remove `"security.cve_alert"` from `ALLOWED_TOOLS` (`L39-45` ONLY — **`L46` is `"knowledge.kb_drift"`, do NOT delete**).
   - `apps/web-platform/test/server/inngest/leader-prompts/untrusted-envelope.test.ts`: remove `"security.cve_alert"` from BOTH `THIRD_PARTY_CLASSES` (`L18`) AND the hardcoded `it.each(["security.cve_alert", "knowledge.kb_drift"] as LeaderActionClass[])` at `L83` (update to `["knowledge.kb_drift"]`).
   - `apps/web-platform/test/server/inngest/agent-on-spawn-requested-leader-loop.test.ts`: add regression test (using the standard bound-workspace fixture and saving/deleting/restoring `process.env.LEADER_CLASSES_DISABLED` in `try/finally` so ambient env cannot mask `!leaderModule`) asserting `agentOnSpawnRequestedHandler` with `actionClass: "security.cve_alert"` persists `failure_reason: "leader_class_disabled"`, returns `{ acknowledged: false, failureReason: "leader_class_disabled" }`, excludes `"turn-1-claude"`, and makes zero Anthropic, zero Octokit tool, and zero BYOK calls.
   - Create `apps/web-platform/test/server/scope-grants/grant-retired-class.test.ts`: keep `@/server/scope-grants/is-granted` and `@/server/scope-grants/action-class-map` unmocked (mock `@/lib/supabase/server`, `@/server/request-auth`, `@/lib/auth/validate-origin`, `@/server/observability`, `@/server/workspace-action-audit`, `@/server/logger`, and `@sentry/nextjs` with BOTH `addBreadcrumb` and `captureException`; use synthetic RFC-4122 UUIDs; do NOT add to `test/repo-wide-suites.ts`); include positive + negative controls: (a) `isDenied("security.cve_alert") === true` & positive control `isDenied("engineering.pr_review_pending") === false`, (b) `isGranted(mockClient, founderId, "security.cve_alert")` returns `null` with zero Supabase `.from("scope_grants")` calls & positive control for `"engineering.pr_review_pending"` querying `scope_grants`, (c) `POST /api/scope-grants/grant` with valid tier returns HTTP `410` `{ error: "action_class_retired" }` (zero RPC/audit/breadcrumb calls; emits `logger.warn`) & positive control for `"engineering.pr_review_pending"` returning `200`, and (d) `POST /api/scope-grants/revoke` with `{ action_class: "security.cve_alert", reason: "user_revoke" }` returns HTTP `200` invoking `revoke_action_class`.
5. **Architecture, runbook, and internal legal/compliance updates (merge-conditioned; ZERO `docs/legal/*` edits):**
   - `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`: append `## Amendment 2026-12-25 (Ref #14420 — Retirement of Ops-Only GitHub Advisory & Secret-Scanning Routines)` recording the CTO technical impossibility ruling, exact code boundary (`github-on-event.ts`, `github-event-strategies.ts`, `leader-prompts`, `isDenied()`/`isGranted() -> null`, `POST /api/scope-grants/grant` `410 action_class_retired`, retained `ACTION_CLASSES` WORM compatibility, untouched `github-app-manifest.json`, and defense-in-depth note that `public.grant_action_class` SQL RPC does not enforce retired classes while runtime enforcement stays 100% fail-closed), affected-user record (`0` enrolled Segment B Design Partners, `gate-a-binding-records.json = []`, `customer-dpa-register.md = 0` signed rows, dogfood workspace `jikig-ai` only; Skouer and Network Sealant unaffected), native GitHub Dependabot / Secret Scanning substitute, re-entry trigger (≥3 validated Segment B partners requesting least-privilege advisory triage), and pending owner scope approval to close `#14420`.
   - `knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md`: update the table row in `#### Which Inngest events carry a user reference` (`L638`) to list the 3 active GitHub action classes (`engineering.pr_review_pending`, `engineering.ci_failed`, `triage.p0p1_issue`), cite `/api/webhooks/github-customer`, and note `security.cve_alert` retired under `#14420`.
   - `knowledge-base/legal/article-30-register.md`: append merge-conditioned (`conditioned on merge; void if unmerged`), symbol-citing (never line-number) `Superseded` / `Amended` markers single-line in-cell (no raw newlines, no unescaped `|`, no bare `TBD`/`TODO`/`XXX`/`FIXME`, no `RCS <CapitalizedWord>`) under `PA-17` `(b)` & `(g)(9)` (noting `repository_advisory` / `secret_scanning_alert` retired; `POST` on `/api/webhooks/github` verifies-and-drops; `CUSTOMER_GITHUB_EVENT_TABLE` subscribes only to `issues`, `pull_request`, `push`, `workflow_run`; historical card masking retained for legacy rows) and `PA-22` `(b)` (noting `security.cve_alert` leader dispatch retired while `ACTION_CLASSES` literal remains for historical WORM audit/revoke rows; leave pre-existing `$2.00` wording untouched per `#14514`). Preserve `^## Processing Activity 22( |$)` heading, insert NO `##` heading inside PA-22 before `(f)`/`(g)`, and leave `## Vendor / Sub-Processor Mapping` untouched (`check-pa-22.sh` contract).
   - `knowledge-base/legal/art-22-assessments/PA-22.md`: append one concise merge-conditioned `Amended / Superseded` addendum covering `Q1`, `Q3`, and `Re-evaluate when` for retired `security.cve_alert`, preserving all existing re-evaluation triggers.
   - `knowledge-base/legal/data-processing-agreements/anthropic.md`: append a merge-conditioned inline note in `## Activities in scope` (`PA-22` bullet) noting `security.cve_alert` retired under `#14420`. Keep frontmatter (`zero_retention_amendment: unsigned`, `customer_content_status`, `status_snapshot_date`) and `## Customer-content disposition` / `## Zero-Retention amendment` completely untouched.
   - `knowledge-base/legal/compliance-posture.md`: prepend a concise 2–3 line cleanly closed (`<!-- ... -->`, no nested `<!--`, zero bare `TBD`/`TODO`/`XXX`/`FIXME` since `lint-legal-registers.sh` scans inside HTML comments) merge-conditioned dated HTML audit comment at top of file AND update `## Legal Documents` `Article 30 Register (RoPA)` `Last Updated` cell (`2026-12-17` → `2026-12-25`). Keep `## Vendor DPA Status` rows (columns 1–5) completely untouched (`guards_providers.py` contract).

#### Phase 3: Workstream C — Route `cron_repo_binding_recheck` into `cron_monitor_failure` (`#14378` PR 2)

1. **`apps/web-platform/infra/sentry/cron-monitor-alerts.tf`:**
   - Remove the `cron_repo_binding_recheck = "route after first apply (#13980)"` entry and its preceding comment block (`L67-71`) from `local.cron_monitor_alert_unrouted`.
   - Insert `sentry_cron_monitor.cron_repo_binding_recheck.id,` into `sentry_alert.cron_monitor_failure.monitor_ids` in `LC_ALL=C` sorted order — immediately after `sentry_cron_monitor.cron_kb_template_health.id,` and before `sentry_cron_monitor.cron_workspace_sync_health.id,` (25 → 26 elements).
2. **`apps/web-platform/infra/sentry/alert-reference.json`:**
   - Insert `"2970385"` (live-verified Sentry `monitor_check_in_failure` detector ID for `cron-repo-binding-recheck`) into `cron-monitor-failure.detectorIds` in sorted string order after `"2607514"` (25 → 26 elements), normalized with `jq -S` (`json.dumps` / `jq -S` canonicality). Confirm against the `sentry-destroy-required` CI job (`scripts/sentry-alert-reference-gate.sh`); if CI projects any delta, sync verbatim from the `sentry-alert-reference-expected-<run-id>` artifact.
3. **`apps/web-platform/infra/sentry/cron-monitors.tf`:**
   - Replace the pending two-PR comment at `L1043-1044` with strictly **declared-tense** prose:
     `# ROUTING: declared in sentry_alert.cron_monitor_failure.monitor_ids (cron-monitor-alerts.tf, Ref #13980); takes effect once apply-sentry-infra.yml applies on merge.`
4. **`apps/web-platform/infra/sentry/README.md`:**
   - Under `### Periodic repo-binding re-verification (#14378)` (`L497-502`), add one strictly **declared-tense** sentence stating that `sentry_cron_monitor.cron_repo_binding_recheck` is declared routed in `sentry_alert.cron_monitor_failure.monitor_ids` (removed from `local.cron_monitor_alert_unrouted`, Ref `#13980`) — emailing `issue_owners` falling through to `ActiveMembers` at most once per ~24 h per monitor (`frequency_minutes = 1441`) — and takes effect once `apply-sentry-infra.yml` applies on merge. Do NOT change any monitor count (`32`) or alert rule count (`75`).

#### Phase 4: Verification, Follow-Up Issues & Ship Hygiene

1. Run targeted Vitest, Next.js typecheck (`npx next typegen && ./node_modules/.bin/tsc --noEmit` in `apps/web-platform`), Terraform fmt/validate (`apps/web-platform/infra/sentry`), full-scan `python3 scripts/lint-infra-no-human-steps.py`, `bash scripts/lint-infra-no-human-steps.test.sh`, `bash apps/web-platform/scripts/sentry-monitors-audit.test.sh`, `bash plugins/soleur/test/c4-count-parity.test.sh`, `bash scripts/check-pa-22.sh`, `bash scripts/lint-legal-registers.sh`, `python3 scripts/lint-subprocessors-parity.py`, `python3 scripts/lint-encryption-posture.py`, and legal mirror/SHA checks.
2. File the two deferred follow-up GitHub issues (Milestone `Phase 4: Validate + Scale`, citing `Ref #13980`, `Ref #14420`):
   - **Follow-up 1 (UI cleanup, pre-Partner-#1 gate):** Hide/remove the retired `security.cve_alert` row from **both** grantable `Settings -> Scope Grants` (including pre-existing unrevoked `"Active at ..."` row display) AND `RuntimeExplainerBanner`, and retire legacy `cve-*` / `secret-scan-*` `GitHubCard` `no_scope_grant` → `Scope grants` routing before Partner #1 logs in (note: `FR2b` hiding only `Scope Grants` does not remove `RuntimeExplainerBanner`, which iterates `ACTION_CLASSES_BY_CATEGORY` and renders `.title` only; also note `ScopeGrantRow` currently shows `"Failed to save (410)"` on click with pre-existing dead token `text-soleur-text-danger`). Labels: `domain/product`, `domain/engineering`, `priority/p2-medium`, `type/chore`, `deferred-scope-out`.
   - **Follow-up 2 (Live ops-App permission cleanup — internal ops hygiene, NOT a Partner #1 blocker):** Remove unused `repository_advisories: read`, `secret_scanning_alerts: read`, `repository_advisory`, and `secret_scanning_alert` from the live `soleur-ai` GitHub App and `apps/web-platform/infra/github-app-manifest.json` in lockstep (alongside `#8714`'s `packages: read` cleanup). Labels: `domain/engineering`, `priority/p3-low`, `type/chore`, `deferred-scope-out`.
3. **Ship-time `kb-archive` handling (CRITICAL — do NOT run `archive-kb.sh` blindly):**
   - `archive-kb.sh` (`discover_branch_diff` `L132–163`, `plans/*` `AM` branch `L156–162`) collects every `M` row under `knowledge-base/project/plans/*`, so running it blindly would `git mv` both modified path-pinned May 2026 plans into `archive/` and break `scripts/lib/test-affected-paths.sh:3314` and `apps/web-platform/infra/uptime-alerts.tf:10` (violating AC-3).
   - Instead, archive **ONLY** this PR's own plan (`knowledge-base/project/plans/2026-12-25-feat-wave-3b-pr5-lint-advisories-cron-routing-plan.md`) and spec directory (`knowledge-base/project/specs/feat-one-shot-14421-14420-wave3b-pr5-cron-routing`) into their `archive/` folders with timestamp prefixes via explicit `git mv`.
   - Run `git grep -E '\]\(\.\.?/'` on the archived plan and spec files and bump any escaping relative markdown link by one `../` (matching `archive-kb.sh`'s `rewrite_relative_links`).
   - Run the exact-set check **twice** (closing the TOCTOU window between `gh pr ready` and `gh pr merge`): once immediately before applying `kb-archive-exempt` / `gh pr ready 14704`, and again on the **final pushed `HEAD` SHA** immediately before `SOLEUR_SKIP_KB_ARCHIVE_GATE=1 gh pr merge 14704` — asserting the non-archive `AMT` set under `knowledge-base/project/{specs,plans,brainstorms}` (excluding `*/archive/*` and `specs/.gitkeep`) equals ONLY the two `knowledge-base/project/plans/2026-05-*.md` files (and `git diff --diff-filter=D origin/main...HEAD -- 'knowledge-base/project/plans/2026-05-*.md'` is empty).
   - Apply `gh pr edit 14704 --add-label kb-archive-exempt` **BEFORE** `gh pr ready 14704` (adding the label after `guards-ruleset` fails does not re-trigger the check; `ci-kb-archive-gate.sh:174`), and set `SOLEUR_SKIP_KB_ARCHIVE_GATE=1` on the local `gh pr merge` call for `.claude/hooks/ship-kb-archive-gate.sh`.
   - Use **`Closes #14421`**, **`Ref #14420`**, and **`Ref #13980`** in the PR body (NEVER `Closes #14420` without explicit owner approval, and NEVER `[ack-destroy]`), and include a 1-line owner confirmation prompt on `#14420` so it does not stall in limbo after merge.

## Files to Edit

1. `knowledge-base/project/plans/2026-05-12-feat-bg-readiness-concurrency-hardening-plan.md` — wrap L269 in dated `lint-infra-ignore` region (`#14421`).
2. `knowledge-base/project/plans/2026-05-18-feat-soleur-ai-uptime-alerting-plan.md` — add dated superseding note + wrap L58, L223, L267, L310–L312, L317 in 5 narrow dated `lint-infra-ignore` regions (`#14421`).
3. `knowledge-base/engineering/architecture/decisions/ADR-036-github-app-webhook-as-second-multi-source-ingress.md` — wrap L50 in dated `lint-infra-ignore` region (`#14421`) + append 2026-12-25 amendment (`#14421`, Ref `#14420`).
4. `knowledge-base/engineering/architecture/decisions/ADR-038-team-workspace-multi-user-organizations-and-workspace-members.md` — wrap L25 and L126 in dated `lint-infra-ignore` regions (`#14421`).
5. `apps/web-platform/server/inngest/functions/github-event-strategies.ts` — remove `"security.cve_alert"` from `GitHubActionClass` & `GITHUB_EVENT_STRATEGIES`; remove `"security"` from `OwningDomain` (`#14420`).
6. `apps/web-platform/server/inngest/functions/github-on-event.ts` — remove `security.cve_alert` trigger and `deriveSourceRef`/`extractRawPreview` cases (`#14420`).
7. `apps/web-platform/server/inngest/leader-prompts/constants.ts` — remove `"security.cve_alert"` from `LeaderActionClass` (`#14420`).
8. `apps/web-platform/server/inngest/leader-prompts/index.ts` — remove `securityCveAlert` import and map entry (`#14420`).
9. `apps/web-platform/server/inngest/functions/agent-on-spawn-requested.ts` — remove stale `cve` / `security.cve_alert` comment references (`L445-447` and `L1034`) (`#14420`).
10. `apps/web-platform/server/scope-grants/action-class-map.ts` — export `RETIRED_ACTION_CLASSES` and `isRetiredActionClass` (with TSDoc) while keeping `ACTION_CLASSES` (16 entries) intact (`#14420`).
11. `apps/web-platform/server/scope-grants/is-granted.ts` — compose `isDenied(actionClass)` over `isRetiredActionClass(actionClass)` so `isGranted()` fails closed (`return null`) before Supabase (`#14420`).
12. `apps/web-platform/app/api/scope-grants/grant/route.ts` — emit structured `logger.warn("scope.grant.retired_class_rejected")` and return HTTP `410` `{ error: "action_class_retired" }` for `isRetiredActionClass(actionClass)` (`#14420`).
13. `apps/web-platform/lib/messages/action-class-copy.ts` — pure-copy description update for `"security.cve_alert"` stating retirement (`#14420`).
14. `apps/web-platform/test/server/inngest/github-event-strategies.test.ts` — assert 3 active classes and `isKnownGitHubActionClass("security.cve_alert") === false` (`#14420`).
15. `apps/web-platform/test/server/inngest/github-on-event.test.ts` — add deadletter regression test for `"security.cve_alert"` (`#14420`).
16. `apps/web-platform/test/server/inngest/leader-prompts/prompt-version-stability.test.ts` — update expected leader classes from 5 → 4 and drop `security.cve_alert` model assertion (`#14420`).
17. `apps/web-platform/test/server/inngest/leader-prompts/tool-surface.test.ts` — remove `"security.cve_alert"` from `ALLOWED_TOOLS` (`#14420`).
18. `apps/web-platform/test/server/inngest/leader-prompts/untrusted-envelope.test.ts` — remove `"security.cve_alert"` from `THIRD_PARTY_CLASSES` (`L18`) and `it.each` (`L83`) (`#14420`).
19. `apps/web-platform/test/server/inngest/agent-on-spawn-requested-leader-loop.test.ts` — add regression test asserting `"security.cve_alert"` fails closed with `leader_class_disabled` and zero Anthropic/GitHub calls (`#14420`).
20. `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` — append 2026-12-25 amendment recording `#14420` retirement, affected users, and pending owner close approval.
21. `knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md` — update L638 Inngest event table row (`#14420`).
22. `knowledge-base/legal/article-30-register.md` — merge-conditioned in-cell `Superseded` / `Amended` markers in `PA-17` `(b)`/`(g)(9)` and `PA-22` `(b)` (`#14420`).
23. `knowledge-base/legal/art-22-assessments/PA-22.md` — merge-conditioned `Amended / Superseded` addendum for retired `security.cve_alert` (`#14420`).
24. `knowledge-base/legal/data-processing-agreements/anthropic.md` — merge-conditioned inline note in `## Activities in scope` `PA-22` bullet (`#14420`).
25. `knowledge-base/legal/compliance-posture.md` — concise merge-conditioned top HTML audit comment + `Article 30 Register (RoPA)` `Last Updated` cell (`2026-12-25`) (`#14420`).
26. `apps/web-platform/infra/sentry/cron-monitor-alerts.tf` — remove `cron_repo_binding_recheck` from `local.cron_monitor_alert_unrouted`; add `sentry_cron_monitor.cron_repo_binding_recheck.id,` to sorted `monitor_ids` (`#14378` PR 2).
27. `apps/web-platform/infra/sentry/alert-reference.json` — add `"2970385"` to `cron-monitor-failure.detectorIds` (25 → 26, `jq -S` canonical) (`#14378` PR 2).
28. `apps/web-platform/infra/sentry/cron-monitors.tf` — update `cron_repo_binding_recheck` routing comment to declared tense (`#14378` PR 2).
29. `apps/web-platform/infra/sentry/README.md` — add declared-tense routing note under `### Periodic repo-binding re-verification (#14378)` (`#14378` PR 2).

## Files to Create

30. `apps/web-platform/test/server/scope-grants/grant-retired-class.test.ts` — regression tests for `isDenied()` (`true`), `isGranted()` (`null`, zero DB calls), `POST /api/scope-grants/grant` (`410 action_class_retired`), and `POST /api/scope-grants/revoke` (`200` allowed) on `"security.cve_alert"` (`#14420`).

## Files to Delete

31. `apps/web-platform/server/inngest/leader-prompts/security.cve_alert.ts` — retired leader prompt module (`#14420`).

## Alternative Approaches Considered

| Alternative | Why Rejected | Tracked Deferral |
|---|---|---|
| Restore `repository_advisory` / `secret_scanning_alert` via widened customer App permissions or ops fallback | Directly violates `#14420` constraint and ADR-350 least-privilege boundary | None (prohibited) |
| Build a public GHSA polling / SCA scanner on `contents: read` | Cannot inspect private repo advisories or secret-scanning alerts; violates `#13980` soft freeze | Re-entry trigger recorded in ADR-350 (≥3 validated Segment B partners requesting it) |
| Remove `security.cve_alert` from `ACTION_CLASSES` and hide UI row in `scope-grants/page.tsx` in this PR | Breaks historical WORM `humanTitle()` audit rendering and `/api/scope-grants/revoke`; editing `.tsx` trips `wg-ui-feature-requires-pen-wireframe` while `FR2b` Partner Mode is already slated to hide `Scope Grants` | Tracked follow-up issue (Phase 4, pre-Partner-#1 gate) |
| Drop `repository_advisories`/`secret_scanning_alerts` from `apps/web-platform/infra/github-app-manifest.json` now | Immediately trips `cron-github-app-drift-guard` `permission_unexpected_grant` until live `soleur-ai` App drops them first (`#8714` precedent) | Tracked follow-up issue (Phase 4, live ops-App cleanup) |
| Archive/move the two May 2026 plans under `archive/` to clear `#14421` | Breaks path pins in `scripts/lib/test-affected-paths.sh:3314` and `apps/web-platform/infra/uptime-alerts.tf:10` | None (remediated in place + `kb-archive-exempt`) |
| Weaken `scripts/lint-infra-no-human-steps.py` regexes | Explicitly forbidden by `#14421` and weakens `hr-no-ssh-fallback-in-runbooks` across all future docs | None (prohibited) |

## External Holds (Tracked and Untouched)

None of the following external holds are modified, waived, or claimed resolved by this PR:

- **`#14580` (`OPEN`, `action-required`):** `soleur-customer` OAuth cutover and making `soleur-ai` private (PR `#14576`).
- **`#14380` (`OPEN`, `action-required`):** Post-deploy repo-setup verification outcome review (`H1`/`H2`).
- **Anthropic Commercial Terms + ZDR (due before `2026-12-28`):** `anthropic.md` stays `zero_retention_amendment: unsigned` and `customer_content_status: restricted-pending-retention-and-counsel-evidence`.
- **Gate A DPA / `P-4` (code substrate shipped in `#14517` / `#14422`; live legal/binding hold remains open):** `apps/web-platform/server/github/gate-a-binding-records.json` stays `[]`, `knowledge-base/legal/customer-dpa-register.md` stays `0` signed rows, `knowledge-base/legal/article-30-2-register.md` keeps `P-4` `RESERVED`, and `GitHub Inc` stays `PENDING`.

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - *Scope-grant false assurance (`#14420`):* A founder authorizing `CVE security alert` in `Settings -> Scope Grants` could receive HTTP `200` and assume Soleur monitors private advisories or leaked secrets when no webhook delivers them, or conversely be unable to revoke a historical `security.cve_alert` grant / see raw dotted IDs + Sentry errors in `/dashboard/audit`.
  - *Pre-Partner-#1 UI edges explicitly scoped out to Follow-up 1 (`0` external Design Partners enrolled today; dogfood `jikig-ai` only):* (a) `RuntimeExplainerBanner` iterates `ACTION_CLASSES_BY_CATEGORY` and renders `.title` only (`"CVE security alert"` without the `"Retired: ..."` description); (b) a pre-existing unrevoked `scope_grants` row renders `"Active at ..."` on `/dashboard/settings/scope-grants` until the founder clicks `Revoke` (which cleanly returns `200`), while clicking `Save` on a retired row shows `"Failed to save (410)"` with pre-existing dead token `text-soleur-text-danger`; (c) clicking `Send` on a historical `cve-*`/`secret-scan-*` `GitHubCard` hits `403 no_active_grant` whose `DENY_REASON_COPY` points to `Settings -> Scope grants` (historical drafts remain discardable via `/discard`). All three are hard-gated by Follow-up 1 before Partner `#1` logs in.
  - *Silent repo-binding monitor outage (`#14378` PR 2):* If `cron-repo-binding-recheck` stops running or fails its daily check-in and is misrouted or dropped from `sentry_alert.cron_monitor_failure`, org members receive no email alert and authorization drift on bound customer repositories goes undetected.
- **If this leaks, the user's data / workflow is exposed via:**
  - Any regression that accidentally widens `soleur-customer` permissions, introduces an `ops` credential fallback, or drops `isRetiredActionClass` / binding checks would expose customer repository permissions or stale authorization states (`ADR-350` trust boundary).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Set to `single-user incident` (with `requires_cpo_signoff: true`, `soleur:gdpr-gate`, and `user-impact-reviewer` at review) because Wave 3B `#13980` touches `/api/scope-grants/grant`, GitHub App security boundaries, and Sentry tenant-authorization alerting. CPO assessed `aggregate pattern` for the retirement itself (0 external partners enrolled today, dogfood `jikig-ai` only) with an escalation trigger to `single-user incident` before Partner #1 logs in; adopting the stricter tier here is recorded in `decision-challenges.md`.

## Observability

```yaml
liveness_signal:
  what: "Sentry cron monitor cron-repo-binding-recheck routed into sentry_alert.cron_monitor_failure"
  cadence: "daily (11 7 * * * UTC, 30-min checkin_margin_minutes)"
  alert_target: "Sentry org ActiveMembers via issue_owners fallthrough email (at most once per 1441 min per monitor)"
  configured_in: "apps/web-platform/infra/sentry/cron-monitor-alerts.tf (sentry_alert.cron_monitor_failure.monitor_ids) and apps/web-platform/infra/sentry/cron-monitors.tf (sentry_cron_monitor.cron_repo_binding_recheck)"

error_reporting:
  destination: "Sentry web-platform (SENTRY_DSN) for server errors; Sentry workflow cron-monitor-failure (id 1297055) for missed/failed cron check-ins; Sentry rule repo-binding-recheck for counts-only drift/probe failures; Sentry rule spawn-agent-dead-letter for leader_class_disabled"
  fail_loud: "POST /api/scope-grants/grant emits logger.warn(scope.grant.retired_class_rejected) and returns HTTP 410 {error: action_class_retired}; POST /api/dashboard/today/[id]/send returns HTTP 403 {error: no_active_grant} via isGranted() -> null; githubOnEventHandler emits Inngest ctx.logger.warn and returns {deadlettered: true, reason: unknown_action_class=security.cve_alert}; agentOnSpawnRequestedHandler persists failure_reason=leader_class_disabled and calls reportSpawnDeadLetter"

failure_modes:
  - mode: "cron-repo-binding-recheck misses scheduled run or emits ?status=error check-in"
    detection: "Binary Sentry monitor check-in on detector 2970385 (_cron-shared.ts) triggers first_seen_event / regression_event / reappeared_event on cron-monitor-failure; 5-way in-surface status discrimination (ok / app-auth-failed / select-failed / empty-selection / budget-exceeded) emits module-scope pino WARN repo_binding_recheck_summary (Layer 3 vector -> Better Stack) plus Layer 2 reportSilentFallback(feature=repo-binding-recheck, op=recheck-failed)"
    alert_route: "ActiveMembers org email via sentry_alert.cron_monitor_failure (after apply-sentry-infra.yml applies on merge) and sentry_alert.repo_binding_recheck"
  - mode: "alert-reference.json drifts from Terraform plan detectorIds for cron-monitor-failure"
    detection: "Layer 6 workflow run log / ::error:: in sentry-destroy-required (scripts/sentry-alert-reference-gate.sh) on PRs; daily Sentry monitor scheduled_sentry_alert_drift (scheduled-sentry-alert-drift.yml running scripts/sentry-alert-live-fidelity.sh)"
    alert_route: "PR required-check failure in workflow run log; daily drift GitHub issue + Sentry monitor alert"
  - mode: "Caller attempts to grant retired security.cve_alert or replay a stale security.cve_alert Inngest event"
    detection: "grant/route.ts emits Layer 2/3 pino logger.warn(scope.grant.retired_class_rejected, level 40 -> vector -> Better Stack + Sentry breadcrumb, userId pseudonymized) and returns 410; githubOnEventHandler logs via Inngest ctx.logger.warn (plain console text -> Layer 3 vector app_container_compaction / app_container_warn_filter non-JSON passthrough) and deadletters at schema-gate; agentOnSpawnRequestedHandler persists failure_reason=leader_class_disabled and calls reportSpawnDeadLetter (Layer 1 sentry-correlation + Layer 2 reportSilentFallback + pino error level 50)"
    alert_route: "Better Stack Logs WARN+ (grant 410 / github-on-event deadletter) and ActiveMembers org email via sentry_alert.spawn_agent_dead_letter (frequency_minutes=1442) on unexpected leader_class_disabled spawns"

logs:
  where: "Better Stack Logs source 2457081 (soleur-inngest-vector-prd; filter source_kind=app_container, host_name=soleur-web-platform|soleur-web-2) and Sentry web-platform"
  retention: "Better Stack 30d/90d per tier; Sentry 90d event retention"

discoverability_test:
  command: jq -r '."cron-monitor-failure".detectorIds[]' apps/web-platform/infra/sentry/alert-reference.json
  expected_output: "2970385"
```

## Encryption Posture

No new persistent data store and no new cross-component network connection are introduced by this plan (`at_rest: []`). The Sentry Terraform edit modifies routing on an existing `sentry_alert` resource over the already-provisioned HTTPS API connection:

```yaml
at_rest: []
in_transit:
  - connection: "CI / web-platform -> Sentry EU API and cron check-in ingest (apps/web-platform/infra/sentry/)"
    enforced_at: "apps/web-platform/infra/sentry/main.tf (provider sentry base_url https://${var.sentry_org}.sentry.io/api/) and apps/web-platform/server/inngest/functions/_cron-shared.ts (postSentryHeartbeat HTTPS)"
    tls: "https / TLS 1.2+"
    min_tls_version: "1.2"
    cert_verification: on
    pqc_kex: vendor-blocked
    pqc_evidence: "Sentry EU API and cron check-in TLS termination is vendor-managed; live KEX probing tracked #13768"
    does_not_defend: "A compromised Sentry API token or leaked DSN posting false check-ins; Sentry-side EU TLS termination is vendor-managed with default CA trust and no certificate pin"
    disclosed_as: "not-publicly-claimed"
```

## Infrastructure (IaC)

### Terraform changes

- **Existing Terraform root:** `apps/web-platform/infra/sentry/` (no new Terraform root; R2 backend already configured in `apps/web-platform/infra/sentry/main.tf`).
- **Modified resources/files:** `apps/web-platform/infra/sentry/cron-monitor-alerts.tf` (`local.cron_monitor_alert_unrouted` and `sentry_alert.cron_monitor_failure.monitor_ids`), `apps/web-platform/infra/sentry/cron-monitors.tf` (comment only), `apps/web-platform/infra/sentry/alert-reference.json`, `apps/web-platform/infra/sentry/README.md`.
- **Providers & secrets:** Uses existing `jianyuan/sentry` provider pin and existing `SENTRY_IAC_AUTH_TOKEN` CI secret — zero new Terraform variables or secrets.

### Apply path

- **Every path-filtered push-triggered workflow matching this PR's paths (enumerated against `.github/workflows/*.yml`; unfiltered main-push workflows such as `ci.yml`, `secret-scan.yml`, and `codeql-main-alert-gate.yml` also run as standard):**
  1. `.github/workflows/apply-sentry-infra.yml` (`apps/web-platform/infra/sentry/**`): runs full-root `terraform plan` + `terraform apply` (zero `-target=`, zero SSH, zero downtime, zero destroys; in-place update of `sentry_alert.cron_monitor_failure` appending detector ID `"2970385"`).
  2. `.github/workflows/apply-web-platform-infra.yml` (`apps/web-platform/infra/**`): triggers on push because `sentry/**` is not excluded from `apps/web-platform/infra/**`, running a no-op plan against the parent `apps/web-platform/infra/` root (zero parent `.tf` changes, zero host replaces; `github-app-manifest.json` and `uptime-alerts.tf` are untouched).
  3. `.github/workflows/web-platform-release.yml` (`apps/web-platform/**`): builds and deploys the updated `apps/web-platform` release image carrying the `#14420` `security.cve_alert` retirement (`isGranted() -> null`, HTTP `410 action_class_retired` on `/api/scope-grants/grant`, HTTP `403 no_active_grant` on `/api/dashboard/today/[id]/send`, and copy update).
  4. `.github/workflows/infra-validation.yml` (`apps/*/infra/**`): runs static Terraform validation on `apps/web-platform/infra/sentry/`.
- **Pre-merge CI gates:** `sentry-destroy-required` (step `Full-root plan + destroy gate`) runs `scripts/sentry-monitor-binding-gate.sh`, `scripts/sentry-issue-alert-create-tripwire.sh`, `scripts/sentry-adoption-plan-assert.sh`, and `scripts/sentry-alert-reference-gate.sh`. Advisory `.github/workflows/sentry-audit-gate.yml` (`SENTRY_DEPRECATION_FAIL=1`) also runs on `infra/sentry/**/*.tf` PRs and emits the expected non-blocking Class A `::warning::` (`exit 0`) until `apply-sentry-infra.yml` runs on merge.

### Host fan-out

- Not applicable — zero `terraform_data` SSH provisioners or Hetzner hosts are touched.

### Distinctness / drift safeguards

- `lifecycle { ignore_changes = [environment] }` on `sentry_alert.cron_monitor_failure` is preserved.
- Post-apply fidelity verified automatically by `scripts/sentry-alert-live-fidelity.sh` in `apply-sentry-infra.yml` and daily in `scheduled-sentry-alert-drift.yml`.

### Vendor-tier reality check

- Adding one existing cron-monitor detector ID to the existing `sentry_alert.cron_monitor_failure` workflow creates zero new alert rules or monitors and stays within current Sentry org limits.

## Architecture Decision (ADR/C4)

### ADR

- **Amend `ADR-036`** (`knowledge-base/engineering/architecture/decisions/ADR-036-github-app-webhook-as-second-multi-source-ingress.md`): append a 2026-12-25 amendment recording automated CI webhook-secret rotation (`key-rotate.yml` / `scripts/key-rotate.sh`, ADR-317) and retirement of `repository_advisory` / `secret_scanning_alert` (`security.cve_alert`) routines (`Ref #14420`).
- **Amend `ADR-350`** (`knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`): append a 2026-12-25 amendment recording the CTO ruling on `#14420`, the exact code/WORM compatibility boundary, the affected-user record (0 Design Partners; dogfood `jikig-ai` only), the native GitHub Security substitute, and the pending owner close approval.
- No new ADR ordinal is created.

### C4 views

Read all three C4 model files in full (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 passed):

- **(a) External human actors checked:** `founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser` — none added, removed, or redefined.
- **(b) External systems/vendors checked:** `github`, `sentry`, `anthropic`, `doppler`, `betterstack`, `flagsmith` — none added or removed; `sentry -> founder` (`model.c4:1270`) already describes `cron_monitor_failure` qualitatively without a routed-count literal.
- **(c) Containers/data-stores checked:** `platform.webapp.api`, `platform.webapp.dashboard`, `platform.infra.inngest`, `platform.infra.supabase` — none added or removed; `security.cve_alert` removal does not remove the `github -> webapp` or `inngest -> api` edges (3 active GitHub action classes + push reconcile remain).
- **(d) Actor↔surface access relationships checked:** Unchanged; `POST /api/scope-grants/grant` remains authenticated founder-only and fail-closes retired classes.
- **Cardinality check (`c4-count-parity.test.sh`):** Total `sentry_cron_monitor` count stays `32` (`17` GHA + `15` Inngest webapp); `c4-count-parity.test.sh` passes 13/13 unchanged.
- **Conclusion:** **No C4 edit required.**

## GDPR / Compliance Gate

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

Triggered at plan Phase 2.7 by canonical regex match on `apps/web-platform/app/api/scope-grants/grant/route.ts` (`apps/web-platform/app/api/.*\.ts$`) AND trigger (b) (`brand_survival_threshold: single-user incident`).

- **`GDPR-Art-6` (Lawful basis):** Pass — zero new schema columns or processing purposes; retiring `repository_advisory`/`secret_scanning_alert` narrows PA-17 and PA-22 processing.
- **`GDPR-Art-5e` (Retention):** Pass — zero new PII tables; existing `scope_grants`, `messages`, `action_sends` retention unchanged.
- **`GDPR-Art-17` & `GDPR-Art-17-caller` (Erasure):** Pass — zero new FKs or RPCs; existing Art. 17 anonymisation/cascade paths and `/api/scope-grants/revoke` remain intact for historical `security.cve_alert` rows.
- **`GDPR-Chapter-V` (Cross-border transfers):** Pass — zero new vendors, env vars, SDKs, or cross-border transfers (`Sentry` EU/DE already disclosed; `GitHub Inc` and `Anthropic PBC` holds preserved untouched).
- **`GDPR-Art-9` (Special-category data):** `0 Critical` findings — zero new columns or special-category data fields.
- **CLO-aligned internal compliance updates (required in this PR, merge-conditioned):** `knowledge-base/legal/article-30-register.md` (`PA-17` `(b)`/`(g)(9)`, `PA-22` `(b)`), `knowledge-base/legal/art-22-assessments/PA-22.md`, `knowledge-base/legal/data-processing-agreements/anthropic.md` (`## Activities in scope` only), `knowledge-base/legal/compliance-posture.md` (top HTML comment + RoPA `Last Updated` cell). **Zero edits** to `docs/legal/*`, `plugins/soleur/docs/pages/legal/*`, `LEGAL_DOC_SHAS`, `TC_VERSION`, `article-30-2-register.md`, `customer-dpa-register.md`, or `## Vendor DPA Status`.
- **Work-phase reminder:** Re-run `soleur:gdpr-gate` at `soleur:work` Phase 2 exit over the final diff.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] Implement Wave 3B PR 5 (#14421 + #14420, Ref #13980)" | Phases 1–2, Files 1–25, 30–31 | mapped |
| 2 | "[issue #14421] Review each flagged line and either automate the prescribed step or wrap genuine deferred-orchestrator prose in the documented lint-ignore region. Do not weaken the linter or add blanket exemptions." | Phase 1, Files 1–4, AC-1..AC-3 | mapped |
| 3 | "[issue #14420] Restore equivalent least-privilege advisory handling for the customer runtime, or explicitly retire these routines with owner approval and document the affected users. Do not widen the customer App permissions or add a cross-App credential fallback." | Phase 2, Files 5–25, 30–31, `decision-challenges.md` (owner scope row + `Ref #14420`), AC-4..AC-11 | mapped |
| 4 | "[brief] AND include the two-PR follow-up moving `sentry_cron_monitor.cron_repo_binding_recheck` from `cron_monitor_alert_unrouted` into `cron_monitor_failure.monitor_ids` (regenerating `alert-reference.json` / `README.md` parity)." | Phase 3, Files 26–29, AC-12..AC-15 | mapped |
| 5 | "[brief] Keep external holds tracked and untouched: #14580 (soleur-customer OAuth cutover / soleur-ai private), #14380 (post-deploy repo-setup review H1/H2), Anthropic ZDR before 2026-12-28, and Gate A DPA / P-4 (#14422)." | `## External Holds (Tracked and Untouched)`, AC-16 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Files 1–4 (`2026-05-12`, `2026-05-18`, `ADR-036`, `ADR-038`) & Phase 1 | Asks 1–2: "Review each flagged line and either automate the prescribed step or wrap genuine deferred-orchestrator prose in the documented lint-ignore region." | asked |
| Files 5–9, 31 (`github-event-strategies.ts`, `github-on-event.ts`, `leader-prompts/*`, `agent-on-spawn-requested.ts`) | Asks 1, 3: "explicitly retire these routines with owner approval and document the affected users." | asked |
| Files 10–13 (`action-class-map.ts`, `is-granted.ts`, `app/api/scope-grants/grant/route.ts`, `action-class-copy.ts`) | — | inferred — justification: CTO binding ruling + CPO brand honesty safety requirement; prevents founders from writing dead `security.cve_alert` `scope_grants` (`410 action_class_retired` with structured `logger.warn`), fail-closes runtime `isDenied()` / `isGranted() -> null` (which also fail-closes `today/[id]/send/route.ts` with `403 no_active_grant` and zero WORM writes), and updates copy honestly while preserving WORM audit rendering (`humanTitle`) and revocation without touching `.tsx` UI files. |
| Files 14–19, 30 (unit & route regression tests) | — | inferred — justification: existing Vitest suites pin exact cardinality/keys for `GITHUB_EVENT_STRATEGIES` (4→3) and `LEADER_PROMPTS` (5→4), and regression tests enforce the new deadletter, `leader_class_disabled`, `isDenied()` / `isGranted() -> null`, and `410 action_class_retired` fail-closed contracts. |
| Files 20–21 (`ADR-350` amendment, `inngest-luks-cutover-6894.md`) | Ask 3: "explicitly retire these routines with owner approval and document the affected users." | asked |
| Files 22–25 (`article-30-register.md`, `PA-22.md`, `anthropic.md`, `compliance-posture.md`) | — | inferred — justification: CLO compliance requirement — retiring `security.cve_alert` makes internal RoPA PA-17/PA-22, Art. 22 assessment, and Anthropic activity scope over-claim active processing unless amended in lockstep (merge-conditioned). |
| Files 26–29 (`cron-monitor-alerts.tf`, `alert-reference.json`, `cron-monitors.tf`, `infra/sentry/README.md`) & Phase 3 | Ask 4: "moving `sentry_cron_monitor.cron_repo_binding_recheck` from `cron_monitor_alert_unrouted` into `cron_monitor_failure.monitor_ids` (regenerating `alert-reference.json` / `README.md` parity)." | asked |
| Two deferred follow-up GitHub issues (UI row hiding pre-Partner-#1; live ops-App permission cleanup) | — | inferred — justification: `wg-when-deferring-a-capability-create-a` enforcement contract requires tracking issues for UI hiding (deferred to avoid `.pen` wireframe churn under `FR2b`) and live ops-App cleanup (deferred to avoid `cron-github-app-drift-guard` drift). |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 31 (29 edited, 1 created, 1 deleted) | Estimated changed lines: ~380
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — planned file count (31) exceeds the 25-file threshold (natural seam: PR 5a `#14421` + `cron_repo_binding_recheck` routing at 8 files vs PR 5b `#14420` retirement + tests + ADR/legal records at 23 files); kept as a single PR here because the operator brief explicitly requested bundling `#14421`, `#14420`, and the `cron_repo_binding_recheck` follow-up into Wave 3B PR 5, and the estimated diff is compact (~380 lines across only 2 subsystem roots; trade-off recorded in `decision-challenges.md`).

## Acceptance Criteria

### Workstream A — `#14421` Legacy Infra-Lint Remediation

- [ ] **AC-1:** Full-scan `python3 scripts/lint-infra-no-human-steps.py` exits `0` (`OK: no human-run infra steps in N scanned file(s)`), with `git diff origin/main...HEAD -- scripts/lint-infra-no-human-steps.py` empty.
- [ ] **AC-2:** `bash scripts/lint-infra-no-human-steps.test.sh` exits `0` with all assertions passing.
- [ ] **AC-3:** All 4 legacy documents remain at their exact committed paths (`2026-05-12-feat-bg-readiness-concurrency-hardening-plan.md`, `2026-05-18-feat-soleur-ai-uptime-alerting-plan.md`, `ADR-036`, `ADR-038`); every added `<!-- lint-infra-ignore start: ... -->` has a dated rationale citing `#14421` and a matching `<!-- lint-infra-ignore end -->`; historical headings in `ADR-036` and `ADR-038` are unchanged.

### Workstream B — `#14420` Ops-Only Advisory Routine Retirement

- [ ] **AC-4:** `apps/web-platform/infra/github-app-customer-manifest.json` and `apps/web-platform/infra/github-app-manifest.json` have zero diff against merge-base (`git diff origin/main...HEAD -- apps/web-platform/infra/github-app-customer-manifest.json apps/web-platform/infra/github-app-manifest.json` empty — no customer permission widening, no ops manifest drift); `test/github-app-manifest-parity.test.ts` passes.
- [ ] **AC-5:** `github-on-event.ts` removes `{ event: "security.cve_alert" }` and `security.cve_alert` branches; `github-event-strategies.ts` removes `"security.cve_alert"` from `GitHubActionClass` and `GITHUB_EVENT_STRATEGIES`; `github-on-event.test.ts` proves `name: "security.cve_alert"` deadletters at `schema-gate` with `unknown_action_class=security.cve_alert` and zero DB/BYOK calls.
- [ ] **AC-6:** `leader-prompts/security.cve_alert.ts` is deleted; `LeaderActionClass` and `LEADER_PROMPTS` contain 4 active classes; `agent-on-spawn-requested-leader-loop.test.ts` (with `LEADER_CLASSES_DISABLED` isolated in `try/finally`) proves `actionClass: "security.cve_alert"` persists `failure_reason: "leader_class_disabled"`, returns `{ acknowledged: false, failureReason: "leader_class_disabled" }`, and makes zero Anthropic, zero Octokit tool, and zero BYOK calls (note: `step.run("resolve-installation")` precedes `!leaderModule` in `agent-on-spawn-requested.ts`).
- [ ] **AC-7:** `ACTION_CLASSES` retains all 16 entries (historical WORM compatibility); `RETIRED_ACTION_CLASSES` contains `"security.cve_alert"`; `isDenied("security.cve_alert")` returns `true` and `isGranted()` returns `null` with zero Supabase calls for `"security.cve_alert"` (which also causes `POST /api/dashboard/today/[id]/send` to fail closed via its existing `isGranted()` gate with `403 no_active_grant` and zero WORM `action_sends` writes); `POST /api/scope-grants/grant` emits `logger.warn("scope.grant.retired_class_rejected")` and returns HTTP `410` `{ error: "action_class_retired" }` (zero RPC calls); `POST /api/scope-grants/revoke` still admits `"security.cve_alert"` (HTTP `200`).
- [ ] **AC-8:** `ACTION_CLASS_COPY["security.cve_alert"].description` accurately states retirement (≤200 chars, one sentence), zero `.tsx` files are modified (`git diff --name-only origin/main...HEAD -- '*.tsx'` empty), and `apps/web-platform/test/messages/action-class-copy.test.ts` + `apps/web-platform/test/server/scope-grants/action-class-exhaustive.test.ts` pass.
- [ ] **AC-9:** `ADR-036`, `ADR-350`, and `inngest-luks-cutover-6894.md` document the retirement, affected users (`0` Design Partners; dogfood `jikig-ai` only), and pending owner close approval.
- [ ] **AC-10:** The 4 internal `knowledge-base/legal/` files (`article-30-register.md`, `PA-22.md`, `anthropic.md`, `compliance-posture.md`) carry append-only, merge-conditioned (`void if unmerged`) markers using function/constant symbols (never line numbers); `git diff origin/main...HEAD -- docs/legal/ plugins/soleur/docs/pages/legal/ apps/web-platform/lib/legal/ knowledge-base/legal/article-30-2-register.md knowledge-base/legal/customer-dpa-register.md` is empty; `bash scripts/check-pa-22.sh`, `bash scripts/lint-legal-registers.sh`, `python3 scripts/lint-subprocessors-parity.py`, and `python3 scripts/lint-encryption-posture.py` pass.
- [ ] **AC-11:** Both deferred follow-up issues (UI hiding pre-Partner-#1; live ops-App permission cleanup) are filed in Milestone `Phase 4: Validate + Scale` citing `Ref #13980` and `Ref #14420`; PR body uses `Closes #14421`, `Ref #14420`, and `Ref #13980` (never `Closes #14420` without explicit owner approval).

### Workstream C — `cron_repo_binding_recheck` Sentry Routing Follow-Up

- [ ] **AC-12:** `apps/web-platform/infra/sentry/cron-monitor-alerts.tf` removes `cron_repo_binding_recheck` from `local.cron_monitor_alert_unrouted` and includes `sentry_cron_monitor.cron_repo_binding_recheck.id,` in `LC_ALL=C` sorted order inside `sentry_alert.cron_monitor_failure.monitor_ids` (26 elements).
- [ ] **AC-13:** `apps/web-platform/infra/sentry/alert-reference.json` includes `"2970385"` inside `cron-monitor-failure.detectorIds` (26 elements, `jq -S` canonical); `sentry-destroy-required` (`scripts/sentry-alert-reference-gate.sh`) passes on the pushed PR head.
- [ ] **AC-14:** `apps/web-platform/infra/sentry/cron-monitors.tf` and `apps/web-platform/infra/sentry/README.md` describe the routing strictly in **declared** tense ("takes effect once `apply-sentry-infra.yml` applies on merge") with zero monitor/alert count changes (`32` / `75` unchanged).
- [ ] **AC-15:** `terraform fmt -check` + `terraform validate` in `apps/web-platform/infra/sentry/`, `apps/web-platform/test/server/inngest/sentry-cron-monitor-routing-parity.test.ts`, `apps/web-platform/test/sentry-repo-indeterminate-alert-op-contract.test.ts`, `apps/web-platform/scripts/sentry-monitors-audit.test.sh`, and `plugins/soleur/test/c4-count-parity.test.sh` all exit `0`.

### External Holds & Ship Gates

- [ ] **AC-16:** All external holds remain untouched (`#14580`, `#14380`, `anthropic.md` `zero_retention_amendment: unsigned`, `gate-a-binding-records.json` `[]`, `P-4` `RESERVED`).
- [ ] **AC-17:** `npx next typegen && ./node_modules/.bin/tsc --noEmit` passes in `apps/web-platform`; PR `#14704` archives ONLY its own plan and spec dir under `archive/` with zero broken relative links (`git grep -E '\]\(\.\.?/'` verified), verifies the exact set of non-archive `AMT` rows under `knowledge-base/project/{specs,plans,brainstorms}` is solely the two `knowledge-base/project/plans/2026-05-*.md` files BOTH before adding `kb-archive-exempt` (`gh pr ready`) AND on the final pushed `HEAD` SHA immediately before `SOLEUR_SKIP_KB_ARCHIVE_GATE=1 gh pr merge` (with `git diff --diff-filter=D origin/main...HEAD -- 'knowledge-base/project/plans/2026-05-*.md'` empty), carries `kb-archive-exempt` added BEFORE `gh pr ready`, and has zero `[ack-destroy]` token in any commit message.

## Domain Review

**Domains relevant:** Engineering, Legal, Product (Marketing, Operations, Sales, Finance, Support assessed as not relevant — zero public website/pricing/brand-copy changes, zero new vendors/expenses, zero sales/support workflow changes).

### Engineering (CTO)

**Status:** reviewed (binding rulings recorded in `knowledge-base/project/specs/feat-one-shot-14421-14420-wave3b-pr5-cron-routing/decision-challenges.md`)
**Assessment:** Ruled restoration of `repository_advisory`/`secret_scanning_alert` technically impossible without violating `#14420`/ADR-350; defined the exact retirement boundary (delete dead trigger/strategy/leader prompt, retain `ACTION_CLASSES` for WORM audit & revocation, return `410 action_class_retired` on `POST /api/scope-grants/grant`, pure-copy description update, zero `.tsx` edits, leave `github-app-manifest.json` untouched); approved narrow dated `lint-infra-ignore` regions + `kb-archive-exempt` for `#14421`; confirmed 4-file declared-tense routing set + detector ID `"2970385"` for `cron_repo_binding_recheck`.

### Legal (CLO)

**Status:** reviewed
**Assessment:** Confirmed `#14420` retirement narrows processing with zero new sub-processors, recipients, or transfers; required merge-conditioned append-only updates to 4 internal `knowledge-base/legal/` files (`article-30-register.md`, `PA-22.md`, `anthropic.md`, `compliance-posture.md`) and `soleur:gdpr-gate` at plan Phase 2.7 + work Phase 2 exit; prohibited any edits to `docs/legal/*`, `plugins/soleur/docs/pages/legal/*`, `LEGAL_DOC_SHAS`, `TC_VERSION`, `## Vendor DPA Status`, `article-30-2-register.md` (`P-4`), or `customer-dpa-register.md`; confirmed zero legal impact for `#14421` and `cron_repo_binding_recheck` (net positive for Art. 32(1)(d)).

### Product (CPO)

**Status:** reviewed (Product/UX Gate Tier: **NONE** — zero `.tsx` files in `## Files to Edit` or `## Files to Create`; mechanical UI-surface override checked against `ui-surface-terms.md` and does not fire; pure-copy description update in `lib/messages/action-class-copy.ts` only)
**Assessment:** Confirmed `#14420` affects `0` external Segment B Design Partners (`gate-a-binding-records.json = []`, `customer-dpa-register.md = 0`; dogfood `jikig-ai` only; Skouer & Network Sealant unaffected); aligned with Segment B least-privilege positioning and `#13980` soft freeze; recommended deferring `.tsx` UI hiding to a tracked pre-Partner-#1 follow-up issue (paired with `410 action_class_retired` in `/api/scope-grants/grant` so no dead `scope_grants` rows can be written); flagged owner approval requirement on `#14420` and `aggregate pattern` vs `single-user incident` threshold framing (plan adopts stricter `single-user incident`).

**Brainstorm-recommended specialists:** none (no preceding brainstorm; direct Wave 3B PR 5 plan).
**Skipped specialists:** none.

## Test Scenarios

### Unit Tests (`unit`)

1. **Linter full-scan & self-test (`unit`):**
   - Given the 4 legacy documents carry narrow dated `lint-infra-ignore` regions and `scripts/lint-infra-no-human-steps.py` is unchanged, when `python3 scripts/lint-infra-no-human-steps.py && bash scripts/lint-infra-no-human-steps.test.sh` runs, then both exit `0` with `0` violations.
2. **`github-event-strategies` retirement (`unit`):**
   - Given `security.cve_alert` is removed from `GITHUB_EVENT_STRATEGIES`, when `isKnownGitHubActionClass("security.cve_alert")` is called, then it returns `false` and `Object.keys(GITHUB_EVENT_STRATEGIES).sort()` equals `["engineering.ci_failed", "engineering.pr_review_pending", "triage.p0p1_issue"]`.
3. **`githubOnEventHandler` deadletter (`unit`):**
   - Given a replayed Inngest event with `name: "security.cve_alert"`, `v: "1"`, when `githubOnEventHandler` runs, then `schema-gate` returns `{ deadlettered: true, reason: "unknown_action_class=security.cve_alert" }` with zero calls to `assertCustomerInstallationBound`, `runWithByokLease`, or `getFreshTenantClient`.
4. **`agentOnSpawnRequestedHandler` fail-closed (`unit`):**
   - Given a historical spawn event with `actionClass: "security.cve_alert"` (with `LEADER_CLASSES_DISABLED` isolated in `try/finally`), when `agentOnSpawnRequestedHandler` runs, then it persists `failure_reason: "leader_class_disabled"`, returns `{ acknowledged: false, failureReason: "leader_class_disabled" }`, excludes `"turn-1-claude"`, and makes zero Anthropic, zero Octokit tool, and zero BYOK calls.
5. **Scope-grant & runtime resolution fail-closed boundary (`unit`):**
   - Given `"security.cve_alert"` is in `RETIRED_ACTION_CLASSES`, when `isDenied("security.cve_alert")` and `isGranted(mockClient, founderId, "security.cve_alert")` are called, then `isDenied` returns `true` (positive control: `isDenied("engineering.pr_review_pending") === false`) and `isGranted` returns `null` with zero Supabase `.from("scope_grants")` calls (positive control: `"engineering.pr_review_pending"` queries `scope_grants`), ensuring `POST /api/dashboard/today/[id]/send` fails closed with `403 no_active_grant` and zero WORM `action_sends` writes via its existing `isGranted()` gate.
   - Given an authenticated founder sends `POST /api/scope-grants/grant` with `{ action_class: "security.cve_alert", tier: "approve_every_time" }`, when the route executes, then it emits `logger.warn("scope.grant.retired_class_rejected")`, returns HTTP `410` with `{ error: "action_class_retired" }`, and makes zero Supabase RPC/audit/breadcrumb calls (positive control: `"engineering.pr_review_pending"` returns `200`).
   - Given the same founder sends `POST /api/scope-grants/revoke` with `{ action_class: "security.cve_alert", reason: "user_revoke" }`, when the route executes, then it calls `revoke_action_class` and returns HTTP `200`.
6. **Action-class copy & exhaustive parity (`unit`):**
   - Given `ACTION_CLASS_COPY["security.cve_alert"].description` is updated, when `apps/web-platform/test/messages/action-class-copy.test.ts` and `apps/web-platform/test/server/scope-grants/action-class-exhaustive.test.ts` run, then all 16 `ACTION_CLASSES` entries pass shape, length (≤200), category, and exhaustive-switch checks.
7. **Sentry routing & audit parity (`unit`):**
   - Given `cron_repo_binding_recheck` is moved to `monitor_ids` and `"2970385"` is added to `alert-reference.json`, when `apps/web-platform/test/server/inngest/sentry-cron-monitor-routing-parity.test.ts`, `apps/web-platform/test/sentry-repo-indeterminate-alert-op-contract.test.ts`, `apps/web-platform/scripts/sentry-monitors-audit.test.sh`, and `plugins/soleur/test/c4-count-parity.test.sh` run, then all pass with zero failures.

### Integration & Post-Apply Verification (`integration`, for `soleur:qa` / post-merge)

- **Terraform static validation:**

  ```bash
  cd apps/web-platform/infra/sentry && terraform fmt -check && terraform init -backend=false -input=false && terraform validate
  ```

- **Typecheck (Next.js App Router):**

  ```bash
  cd apps/web-platform && npx next typegen && ./node_modules/.bin/tsc --noEmit
  ```

- **Pre-merge CI reference gate:** `sentry-destroy-required` in `.github/workflows/apply-sentry-infra.yml` runs `scripts/sentry-alert-reference-gate.sh` and exits `0` (proving `alert-reference.json` matches the live Terraform plan projection). Expect one non-blocking Class A `::warning::` (`exit 0`) on `.github/workflows/sentry-audit-gate.yml` until merge apply runs.
- **Post-merge CI workflow checks (on `main` merge):** Verify BOTH `.github/workflows/apply-sentry-infra.yml` (expected: 1 in-place update on `sentry_alert.cron_monitor_failure` + 1 expected pre-apply Class A `::warning::` from `sentry-monitors-audit.sh`; `sentry-alert-live-fidelity.sh` PASS + `SENTRY_UPTIME uptime_verdict=clean`) AND `.github/workflows/apply-web-platform-infra.yml` (expected: 0-change no-op on parent root), plus `.github/workflows/web-platform-release.yml` healthy rollout.
- **Post-merge read-only Sentry live verification (after `apply-sentry-infra.yml` applies on `main`, ADR-280 stdin-config curl with zero token on argv):**

  ```bash
  doppler run --project soleur --config prd_terraform -- bash -c '
    curl --disable --noproxy "*" --proto "=https" -g -fsS --max-time 15 --config - \
      "https://${SENTRY_API_HOST:-jikigai-eu.sentry.io}/api/0/organizations/${SENTRY_ORG:-jikigai-eu}/workflows/" \
      < <(printf "header = \"Authorization: Bearer %s\"\n" "$SENTRY_IAC_AUTH_TOKEN") \
    | jq ".[] | select(.name == \"cron-monitor-failure\") | {id, enabled, count: (.detectorIds | length), has_recheck: (.detectorIds | index(\"2970385\") != null)}"'
  ```

  Deterministic verdict: **FAIL** if `enabled != true` OR `has_recheck != true` OR `count != 26`.
- **First 24h post-deploy read-only checks (after next `11 7 * * *` UTC tick):**
  - Better Stack: `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep repo_binding_recheck_summary` (expect `status=ok`).
  - Sentry Discover: confirm zero unexpected `feature:spawn-agent reason:leader_class_disabled` pages.

## Rollback

- **Workstream A (`#14421`, 4 legacy docs):** Clean `git revert` is safe (zero runtime/DB/infra impact); reverting edits to the two live May 2026 plans re-triggers `ci-kb-archive-gate.sh`, so the revert PR also requires `kb-archive-exempt` added BEFORE `gh pr ready` and `SOLEUR_SKIP_KB_ARCHIVE_GATE=1` on local `gh pr merge`.
- **Workstream B (`#14420`, `security.cve_alert` retirement):** Clean `git revert` is safe. Zero DB migrations, zero destructive row deletes, `ACTION_CLASSES` (16 entries) preserved, and `github-app-manifest.json` untouched; `web-platform-release.yml` redeploys the reverted container cleanly.
- **Workstream C (`cron_repo_binding_recheck` routing):** Clean `git revert` of PR 2 alone is safe under 5 Sentry IaC invariants:
  1. **Zero `[ack-destroy]` needed on revert:** `tests/scripts/lib/destroy-guard-filter-sentry.jq` counts only `{trigger_conditions, legacy_trigger_conditions, action_filters[.conditions,.actions]}` — shrinking `monitor_ids[]` produces `destroy_count == 0`.
  2. **Lockstep revert of `cron-monitor-alerts.tf` + `alert-reference.json`:** Both must revert together; if another Sentry PR merged in between, sync `alert-reference.json` from the revert PR's `sentry-alert-reference-expected-<run-id>` artifact instead of clobbering.
  3. **Two-PR ordering invariant:** Never revert PR `#14683` (which created `sentry_cron_monitor.cron_repo_binding_recheck`) while PR 2 is still applied — revert PR 2 first so `cron_repo_binding_recheck` returns to `local.cron_monitor_alert_unrouted` while the monitor stays live.
  4. **Config-revert only (no R2 state restore, no local apply):** `soleur-terraform-state` has `use_lockfile = false` and `list-object-versions` returns `NotImplemented`; rollback strictly via revert PR + `apply-sentry-infra.yml` push apply.
  5. **Failed/skipped apply drift recovery:** If `apply-sentry-infra.yml` fails or is skipped on merge, `scheduled-sentry-alert-drift.yml` (`15 7 * * *` UTC) reports `MONITOR UNBIND: 'cron-monitor-failure'.detectorIds only-declared=["2970385"]`; recover by re-running `apply-sentry-infra.yml` via `workflow_dispatch` on `main` (zero destroys).

## Dependencies & Risks

1. **`kb-archive` required CI check & `archive-kb.sh` `M`-row trap on the 2 path-pinned legacy plans:** `archive-kb.sh` (`discover_branch_diff` `L132-163`, `plans/*` `AM` branch `L156-162`) moves `M` rows under `plans/*`, and `scripts/ci-kb-archive-gate.sh` flags modified live plans. *Mitigation:* Explicitly `git mv` ONLY PR `#14704`'s own plan/spec dir into `archive/`, run the relative-link check (`git grep -E '\]\(\.\.?/'`), assert the exact non-archive `AMT` set equals ONLY the two `2026-05-*.md` files BOTH before adding `kb-archive-exempt` (`gh pr ready`) AND on final pushed `HEAD` immediately before `SOLEUR_SKIP_KB_ARCHIVE_GATE=1 gh pr merge` (closing the TOCTOU window).
2. **`alert-reference.json` projection drift if another Sentry PR merges first:** *Mitigation:* Rebase/merge latest `origin/main` before ready, preserve `jq -S` key-wise merge, and verify `sentry-destroy-required` (`scripts/sentry-alert-reference-gate.sh`) is green (or sync verbatim from `sentry-alert-reference-expected-<run-id>`).
3. **Pre-apply Class A advisory warning on PR and merge run:** Removing `cron_repo_binding_recheck` from `local.cron_monitor_alert_unrouted` drops it from `pending_slugs` (`sentry-monitors-audit.sh`), so BOTH `.github/workflows/sentry-audit-gate.yml` (advisory PR check) and `apply-sentry-infra.yml`'s pre-apply audit step emit one expected non-blocking `::warning::` (`exit 0`: `1 cron detector(s) bound to no workflow ...: cron-repo-binding-recheck`) that clears immediately on merge apply. Document in the PR body.
4. **Sibling `vi.mock(...)` stubs in Vitest:** Editing `action-class-map.ts`, `is-granted.ts`, `github-event-strategies.ts`, or `leader-prompts/index.ts` can break tests that stub those modules without `importOriginal`. *Mitigation:* Run `git grep 'vi\.mock' apps/web-platform/test/` for every edited module during implementation and run all matching Vitest files.
5. **Owner approval required to close `#14420`:** Retiring a capability is an operator scope decision. *Mitigation:* Record as `operator (scope)` in `decision-challenges.md`, use `Ref #14420` (not `Closes #14420`) in the PR body, and close `#14420` only after explicit owner confirmation.

## References & Research

- Target issues: `#14421`, `#14420`, `#13980`
- Predecessor PRs: `#14683` (`c49b1b0049`), `#14324`, `#12293` (`9366084411`)
- Decisions & legal records: `ADR-036`, `ADR-038`, `ADR-350`, `decision-challenges.md`
- Key learnings:
  - `knowledge-base/project/learnings/workflow-patterns/2026-11-07-a-routing-change-is-declared-until-the-apply-and-the-prose-must-say-so.md`
  - `knowledge-base/project/learnings/2026-10-11-two-pr-rule-monitor-routing-recipe.md`
  - `knowledge-base/project/learnings/2026-12-25-repo-binding-recheck-await-with-signal-and-sentry-rule-guards.md`
  - `knowledge-base/project/learnings/security-issues/2026-12-21-null-repo-binding-bypass-and-review-round-hardening.md`
  - `knowledge-base/project/learnings/workflow-patterns/2026-07-04-human-in-the-loop-infra-steps-are-an-automation-bug-not-a-runbook-step.md`
