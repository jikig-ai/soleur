---
title: "feat(repo): Sentry indeterminate alerts and periodic read-only repo-binding re-verification"
type: feat
date: 2026-12-25
slug: feat-repo-binding-recheck-and-indeterminate-alerts
branch: feat-one-shot-14379-14378-repo-binding-recheck-alerts
issue: 14379
closes: [14379, 14378]
ref: [13980]
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(repo): Sentry indeterminate alerts and periodic read-only repo-binding re-verification

## Enhancement Summary

**Deepened on:** 2026-12-25
**Sections enhanced:** Proposed Solution, Technical Approach, Files to Edit, Observability, Task Design, Guard Contract, Scope Check, Acceptance Criteria, Test Scenarios, Dependencies & Risks
**Review passes run:** Verify-the-Negative + Implementation Realism (Phase 4.45), Precedent-Diff Gate (Phase 4.4), Security Sentinel + Data Integrity Guardian, Architecture Strategist + Performance Oracle + Code Simplicity Reviewer, TypeScript + Observability Coverage + SpecFlow Reviewer

### Key Improvements Applied During Deepen-Plan

1. **Fixed solo-owner scope leak in `cron-workspace-sync-health` arm-1 (P1):** Replaced the `users`-only `scan-arm1-owners` lookup with a chunked, paginated `workspace_members` solo check (strictly 1 member row with `user_id === workspace_id` AND `role === "owner"`), closing the N2 ownership-transfer / team-expansion leak where a demoted or former member could receive a targeted `inbox_item` readable via `user_id = auth.uid()`.
2. **Eliminated live-process per-binding log/Sentry leakage in `cron-repo-binding-recheck` (P1):** Threaded optional `quiet?: boolean` (default `false`; `true` only from `server/repo-binding-recheck.ts`) through `checkBindingAuthority` → `resolveGithubLoginForUser`, `resolveMembershipInstallationIdsDetailed`, `findRepoInstallation`, and `checkCallerRepoWriteAccess`, and explicitly documented substrate side-effects (`RunLogMiddleware`, fire-timestamp JSON, stdout-only token-mint info).
3. **Closed pagination, budget-truncation, and anti-vacuity blind spots (P1):** Paginated `selectMembers` chunks under PostgREST's 1,000-row cap, required `role === "owner"` in `bindingOwners`'s solo branch, added `MAX_PAGES` + ID deduplication to `selectBindings`, added bounded concurrency (`4` for cron, `1` for CLI) with clamped per-owner `AbortSignal` on `budgetMs`, widened `status` to `"ok" | "budget-exceeded" | "empty-selection" | "app-auth-failed" | "select-failed"` (all non-`ok` statuses post `postSentryHeartbeat(ok: false)` and return `ok: false` for `RunLogMiddleware`), and caught all Step 1 throws so Steps 2–3 always execute.
4. **Fixed observability contract & CI gate traps (P1):** Corrected `sentry_alert.inbox_action_required_notify_failure` name (`issue-alerts.tf:1380`), added canonical layer citations (`hr-observability-layer-citation`) to all 5 `failure_modes` rows, added explicit static messages + stable `fingerprint` arrays to `cron-repo-binding-recheck` Sentry emits, added `trigger` + `event_id` + fail-open `try/catch` to `repo_binding_recheck_summary` (precedent-diff parity with `cron-keyward-deploy-watch.ts`), avoided any `createServiceClient` token in `server/repo-binding-recheck.ts` (`service-role-allowlist-gate.sh`), mandated static `createServiceClient` import + strengthened Guard 1 AST deny-list (`eval`, `Function`, `globalThis`, `send`, auth/storage writes, default-only `pino`), added BOTH new files to `CUSTOMER_FILES`, narrowed `decideInstallationWriteForWorkspace`'s `feature` parameter to `INDETERMINATE_REPORT` literals, and aligned Guard 2 Row 5 with `canonGroups` / `groupAdmits`.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform)

## Overview

Wave 3B PR 4 implements two follow-up issues from PR #14353 (authorization hardening on the repo-setup path, Ref #13980):

1. **#14379 — Sentry issue-alert rules for indeterminate repo-connect outcomes:** Add two Terraform-managed `sentry_alert` resources in `apps/web-platform/infra/sentry/issue-alerts.tf` — one for `caller-write-indeterminate` (`feature in "repo-setup,repo-install,repo-detect"`) and one for `caller-create-indeterminate` (`feature eq "repo-create"`) — along with regenerated `alert-reference.json`, README rule-count updates, and a cross-artifact op-contract test suite derived directly from `INDETERMINATE_REPORT` in `apps/web-platform/server/repo-connect-responses.ts`.
2. **#14378 — Periodic read-only re-verification of repo-binding authorization & solo-owner reconnect notifications:**
   - **Part 1 (Scheduled read-only re-check):** Extract the pure read-only re-check core from `apps/web-platform/scripts/recheck-repo-bindings.ts` into a service-injected shared leaf `apps/web-platform/server/repo-binding-recheck.ts` and invoke it from a new `portable` Inngest cron `apps/web-platform/server/inngest/functions/cron-repo-binding-recheck.ts` (daily `11 7 * * *`). Strictly read-only on tenant/binding state (zero business/tenant DB writes, zero GitHub resource writes beyond ephemeral installation-token mints, AST zero-write guarded), counts-only output from the cron (zero per-binding lines, zero IDs/logins/URLs in Inngest step state, logs, or Sentry; underlying helpers run in `quiet: true` mode), with a `sentry_cron_monitor` declared under the two-PR routing rule (`cron-monitors.tf` + `cron_monitor_alert_unrouted`).
   - **Part 2 (Solo-owner reconnect notification):** When `cron-workspace-sync-health` arm-1 skips a verified solo owner's binding (strictly 1 `workspace_members` row with `user_id === workspace_id` and `role === "owner"`) for an owner-actionable reason (`owner-login-unresolved`, `owner-lacks-repo-write`, `needs-reauth`, `malformed-repo-url`), emit a targeted, deduplicated, PII-free operational-inbox notification via `notifyInboxItem` (`source: "system"`, `severity: "action_required"`, `deepLinkPath: "/dashboard/settings#project"`, monthly `dedupKey: repo-reconnect:${YYYY-MM}`) so the solo owner receives in-app NEEDS YOU + Web Push + Resend email fallback to reconnect. Explicitly exclude `installation-not-bound`, `team-workspace-never-auto-detect`, and `transient` outcomes.

**External holds tracked separately and preserved untouched by this PR:**
- **#14580** (OPEN) — `soleur-customer` OAuth cutover and making `soleur-ai` private (PR #14576).
- **#14380** (OPEN) — Post-deploy repo-setup verification outcome review (H1/H2 holds; PR 4 writes zero binding mutations and puts zero counts/IDs on GitHub).
- **Anthropic ZDR** — due before 2026-12-28 (PR 4 makes zero Anthropic API or Claude CLI calls).
- **Gate A DPA / `P-4`** (`#14422`) — preserved untouched (`DOGFOOD_ACCOUNT_IDS`, `gate-a-binding-records.json = []`, `article-30-2-register.md` `P-4` reserved).

## Problem Statement

1. **Silent GitHub degradations on repo-connect paths (#14379):** When a GitHub fault prevents `checkBindingAuthority` or `checkCallerCanCreateRepoUnder` from deciding during `/connect-repo`, Start Fresh, or Settings Reconnect, #14353 returns HTTP 503 (`Retry-After: 30`) (or 403 on `isCoveredProbeFault` in `/api/repo/setup`) and emits `reportSilentFallback(null, ...)` with `op: "caller-write-indeterminate"` (`feature: "repo-setup" | "repo-install" | "repo-detect"`) or `op: "caller-create-indeterminate"` (`feature: "repo-create"`). No `sentry_alert` rule routes either op today, so a sustained GitHub outage surfaces only as repeated user retries.
2. **Post-connect authorization drift (#14378 Part 1):** GitHub access changes after initial connect (org departures, role downgrades below Write, suspended installations). The one-time CLI script `apps/web-platform/scripts/recheck-repo-bindings.ts` ran once after #14353 deployed; without periodic scheduled re-verification, drift goes undetected until the next connect.
3. **Unnotified solo owners on arm-1 skip (#14378 Part 2):** When `cron-workspace-sync-health` arm-1 detects a solo workspace with `repo_status = 'ready' AND github_installation_id IS NULL` and cannot auto-backfill because the owner lacks write permission, needs reauth, has an unresolved login, or has a malformed URL, it logs to Sentry for ops but never notifies the solo owner — leaving their Knowledge Base silently stale until they notice and open Settings.

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issue states verified live (2026-12-25):** `#14379` (OPEN), `#14378` (OPEN), `#13980` (OPEN), `#14353` (MERGED `2026-12-18T06:00:42Z`), `#14580` (OPEN), `#14380` (OPEN), `#13563` (OPEN).
- **Collision pre-check (`collision-precheck.sh`):** Only open PR naming `#14379`/`#14378` is our own draft PR `#14683` (`feat-one-shot-14379-14378-repo-binding-recheck-alerts`). No competing PR exists.
- **Live post-deploy baseline measurement (#14379, read-only, 2026-12-25 — 7 days post-deploy of #14353):**
  - Sentry Discover API (`statsPeriod=14d`, `dataset=errors`, `SENTRY_ISSUE_RO_TOKEN`): `op:caller-write-indeterminate` = **0 events**; `op:caller-create-indeterminate` = **0 events**.
  - Better Stack (`--since 168h`): `--grep caller-write-indeterminate` = **0 rows**; `--grep caller-create-indeterminate` = **0 rows**.
- **Codebase artifacts confirmed on `origin/main`:** `apps/web-platform/infra/sentry/issue-alerts.tf` (71 `sentry_alert` resources; 72 root-wide with `cron-monitor-alerts.tf`), `apps/web-platform/infra/sentry/cron-monitors.tf` (31 `sentry_cron_monitor` resources), `apps/web-platform/server/repo-connect-responses.ts` (`INDETERMINATE_REPORT` at lines 111–118), `apps/web-platform/scripts/recheck-repo-bindings.ts`, `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts`, `apps/web-platform/server/notifications.ts` (`notifyInboxItem`, lines 946–1048).
- **ADR corpus checked:** `ADR-031` (Sentry as IaC, `#13559` trigger rules, `#8630` two-PR monitor routing), `ADR-033` (Inngest-first for scheduled tasks needing app DB/secrets/Sentry; I1/I2/I5/I6; `execution-placement.ts`), `ADR-044` (workspace repo ownership + #14353 authorization hardening), `ADR-085` (operational `inbox_item` content minimization + dedup), `ADR-243` (streaming Inngest steps). No proposed mechanism sits in any ADR's rejected-alternatives list.
- **Stack detection (Phase 1.5):** `next` `~16.4.6`, `react` `^19.1.0` (`apps/web-platform/package.json`), App Router (`apps/web-platform/app/`), `AI_CHAT_SCREEN=no reason=no-ai-sdk`, `mastra=none`. Zero new Next.js pages, zero new Client Components (`"use client"`), zero new Server Functions (`"use server"`); `/api/inngest/route.ts` is an existing dynamic Route Handler with HMAC signature verification (`INNGEST_SIGNING_KEY`).
- **Functional overlap check (Phase 1.5b):** No community registry skill or agent overlaps with internal Sentry Terraform alert rules, Supabase/GitHub App repo-binding verification, or Soleur's internal `inbox_item` notification dispatcher.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. **P1 (#14379):** Every sustained or isolated indeterminate authorization failure on repo connect/install/detect (`caller-write-indeterminate`) or Start Fresh (`caller-create-indeterminate`) pages active Sentry org members via Terraform-managed rules with drift-guarded filters.
2. **P2 (#14378 Part 1):** Existing stored repo bindings are re-verified on a recurring schedule against `checkBindingAuthority("customer", ...)`, structurally proven read-only (zero tenant/binding DB writes, zero GitHub resource writes), emitting aggregate counts only with zero per-binding lines, zero tenant IDs/URLs/logins in logs/Inngest state/Sentry, and liveness-monitored.
3. **P3 (#14378 Part 2):** When `cron-workspace-sync-health` arm-1 skips a verified solo owner's binding for an owner-actionable reason, the solo owner receives a deduplicated, PII-free in-app + push/email notification directing them to reconnect in Settings, without alerting on team workspaces, demoted/former members, transient faults, or Gate-A `installation-not-bound` holds.

**Cut List (mechanisms rejected before research/design):**
- Extending `tests/scripts/lib/sentry-alert-projection.jq` for action-filter `event_frequency_count` → buys count-threshold > 1 → already covered at 0-event baseline by `trigger_conditions = []` + ~1h `frequency_minutes` throttle (CTO T1); threshold migration belongs to `#13563`.
- New Supabase migration / dedup table / new `InboxItemSource` enum value for solo-owner reconnect notifications → buys durable deduped notifications → already covered by existing `inbox_item` (`source = 'system'`, `source_ref = { path }`, `UNIQUE (workspace_id, dedup_key)` in `122_inbox_item.sql`) and `notifyInboxItem`.
- New email template or UI component → buys reconnect notice rendering → already covered by `sendInboxItemEmailNotification` (`server/notifications.ts`) + `InboxItemRow` (`components/inbox/inbox-item-row.tsx`) + existing Settings `<section id="project">` Reconnect card.
- Dedicated `trigger_conditions = []` `sentry_alert` rule for `cron-repo-binding-recheck` `bindings-failed` → buys daily email on user-revoked binding → already covered by folded `reportSilentFallback` + Better Stack counts-only WARN marker without daily repeat spam (CTO T2).

### Relevant Institutional Learnings Applied

- **`2026-06-05-new-inngest-cron-requires-five-registry-lockstep.md` (updated for current tree):** Adding a new Inngest cron requires lockstep updates across `app/api/inngest/route.ts`, `server/inngest/cron-manifest.ts`, `server/inngest/routine-metadata.ts`, `server/inngest/execution-placement.ts`, `test/server/inngest/function-registry-count.test.ts`, `.service-role-allowlist`, `test/github-app-kind-isolation.test.ts` (`CUSTOMER_FILES`), `test/server/inngest/cron-safe-commit-parity.test.ts` (`READ_ONLY_PROBES`), `test/server/inngest/cron-shared.test.ts`, and (when heartbeating) `cron-monitors.tf` + `cron-monitor-alerts.tf` (`cron_monitor_alert_unrouted`, two-PR rule) + `infra/sentry/README.md` + `scripts/sentry-monitors-audit.sh` + `model.c4`/`model.likec4.json` + `knowledge-base/operations/expenses.md`.
- **`2026-05-17-sentry-issue-alert-create-dedup-on-action-match-not-conditions.md`:** Sentry deduplicates alert creates on action shape + `frequency_minutes`; always pick unused root-wide `frequency_minutes` (`58`, `59`) and re-verify after any merge of `origin/main`.
- **`2026-06-03-sentry-alert-match-feature-only-when-feature-is-dedicated.md`:** `repo-setup`, `repo-install`, `repo-detect`, and `repo-create` carry non-indeterminate ops (e.g. `read-workspace-repo-url`, `is-workspace-owner`), so filtering explicitly on BOTH `feature` AND `op` is required here.
- **`2026-12-17-a-degraded-identity-read-must-not-read-as-no-identity.md`:** Preserve strict separation between `identity-unavailable` (`INDETERMINATE identity`) and `identity-required` (`FAIL no-login`), test Supabase `{ error }` return shapes in addition to throws, and keep commit messages free of non-public security details.
- **`2026-12-22-not-eligible-reconnect-banner-swr-waterfall-and-contrast.md`:** Never leave an unattached promise across an `await`; verify exact constructor signatures (`new InstallationNotBoundError(installationId)`) and run `npm run typecheck`.

### Precedent-Diff Gate (Deepen-Plan Phase 4.4)

Side-by-side verification of `cron-repo-binding-recheck.ts` against canonical sibling `apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts` and `cron-workspace-sync-health.ts`:

| Surface | Canonical Precedent | `cron-repo-binding-recheck.ts` | Status |
|---|---|---|---|
| Pino WARN carrier | Module-scope `pino({ base: { ... } })`, level 40 (`WARN`), inside memoized `step.run`, fail-open `try/catch`, plain `k=v` in `msg` incl. `trigger` & `event_id` (`cron-keyward-deploy-watch.ts:81,513-552`); never `ctx.logger` | Matches verbatim: `summaryLog = pino({ base: { fn: "cron-repo-binding-recheck" } })`, WARN `repo_binding_recheck_summary status=... total=... pass=... fail=... indeterminate=... trigger=... event_id=...`, fail-open `try/catch`, carrier test pinned | Aligned |
| `inngest.createFunction` | `concurrency: [{ scope: "fn", limit: 1 }, { scope: "account", key: '"cron-platform"', limit: 1 }]`, `retries: 1`, `triggers: [{ cron }, { event }]`, no per-fn `checkpointing` | Identical config (`11 7 * * *`, `cron/repo-binding-recheck.manual-trigger`), no `checkpointing` | Aligned |
| Step verdict & `RunLogMiddleware` | Step 1 catches throws and returns plain JSON verdict; handler returns `{ ok, ... }` (`run-log.ts:154-157`) so `routine_runs` records failed runs accurately | Step 1 catches `checkAppAuth` / client / select throws; handler returns `{ ok: summary.status === "ok", ...summary, ...(summary.status !== "ok" ? { errorSummary: summary.status } : {}) }` | Aligned |
| `postSentryHeartbeat` isolation | Final `step.run("sentry-heartbeat")` where `ok` reflects probe execution health (not finding counts) | `ok: summary.status === "ok"` (`app-auth-failed`, `select-failed`, `empty-selection`, `budget-exceeded` all post `ok: false`) | Aligned |
| `execution-placement.ts` Guard 2 (`portable`) | Zero `HOST_LOCAL_MODULES`, zero `OPAQUE_LOADERS`, zero `/workspaces`/`/mnt/data` or `WORKSPACES_ROOT`, only `PORTABLE_SAFE_SHARED_EXPORTS` from `_cron-shared.ts` | Mechanically walked all 28 transitive files from `reachable-installations.ts`, `github-app.ts`, `github-login.ts`, `observability.ts`, `lib/supabase/service.ts` — 0 violations | Verified |
| Guard 1 AST zero-write vs dynamic import | `cron-workspace-sync-health.ts` uses `await import(...)`, which Guard 1 forbids (`ImportKeyword`) | Uses static top-level `import { createServiceClient } from "@/lib/supabase/service"` (build-safe, matching `cron-email-ingress-probe.ts:47`) and default-only `pino` allowlist | Aligned |

## Proposed Solution

### 1. #14379 — Sentry Issue-Alert Rules for Indeterminate Outcomes

Ruled by CTO agent, 2026-12-25 (T1): add two `sentry_alert` resources in `apps/web-platform/infra/sentry/issue-alerts.tf` with `trigger_conditions = []` (Guard 5 / `#13559` compliant; 7-day post-deploy baseline measured at 0 events on both Sentry Discover and Better Stack), `email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" }`, `monitor_ids = [data.sentry_project_issue_stream_monitor.web_platform.id]`, and `lifecycle { ignore_changes = [environment] }`:

1. **`repo_setup_caller_write_indeterminate`** (`name = "repo-setup-caller-write-indeterminate"`, `frequency_minutes = 58`):
   - `logic_type = "all"`
   - `tagged_event = { key = "feature", match = "in", value = "repo-setup,repo-install,repo-detect" }`
   - `tagged_event = { key = "op", match = "eq", value = "caller-write-indeterminate" }`
2. **`repo_create_caller_create_indeterminate`** (`name = "repo-create-caller-create-indeterminate"`, `frequency_minutes = 59`):
   - `logic_type = "all"`
   - `tagged_event = { key = "feature", match = "eq", value = "repo-create" }`
   - `tagged_event = { key = "op", match = "eq", value = "caller-create-indeterminate" }`

Block comments record the 2026-12-25 0-event 14d baseline and point to `#13563` should a count threshold `> 1` be restored once `sentry-alert-projection.jq` supports action-filter `event_frequency_count`.

In `apps/web-platform/server/repo-connect-responses.ts`:
- Export `INDETERMINATE_REPORT` using `as const satisfies Record<IndeterminateReportRoute, { readonly feature: string; readonly op: string }>` so literal feature/op types are preserved for `test/sentry-repo-indeterminate-alert-op-contract.test.ts`.
- Narrow `decideInstallationWriteForWorkspace`'s `feature` parameter from bare `string` to `typeof INDETERMINATE_REPORT["install" | "detect"]["feature"]` (`"repo-install" | "repo-detect"`) and route its `isCoveredProbeFault` emit at line 420 through `reportRepoAccessIndeterminate(feature === "repo-install" ? "install" : "detect", owning.stage)` so EVERY `caller-write-indeterminate` emit flows through `INDETERMINATE_REPORT` (closing P2-1 drift risk with zero caller edits).

Update `apps/web-platform/infra/sentry/alert-reference.json`, `issue-alerts.tf` header counts (`71 -> 73` in file, `72 -> 74` root total), and `infra/sentry/README.md` (`72 -> 74` alert rules, `70 -> 72` fully TF-owned, `69 of the 71 -> 71 of the 73`).

### 2. #14378 Part 1 — Periodic Read-Only Repo-Binding Re-Verification

Ruled by CTO agent, 2026-12-25 (T2), refined by deepen-plan P1/P2 findings:
- **Live-process quiet option on shared binding-authority helpers (P1-4):**
  - Thread an optional `quiet?: boolean` (default `false`; passed `quiet: true` ONLY by `server/repo-binding-recheck.ts`) through `checkBindingAuthority` (`server/reachable-installations.ts`) → `resolveGithubLoginForUser` (`server/github-login.ts`), `resolveMembershipInstallationIdsDetailed` (`server/reachable-installations.ts`), `findRepoInstallation` (`server/github-app.ts`), and `checkCallerRepoWriteAccess` (`server/github-app.ts`).
  - When `quiet: true`, those helpers suppress per-binding `logger` / `reportSilentFallback` emits while returning the exact `identity-unavailable` / `membership-degraded` / `indeterminate` outcomes for counts-only aggregation. Interactive routes keep `quiet: false` (default, unchanged).
  - **Disclosed live-process residuals (zero tenant URLs/logins/raw UUIDs):** `RunLogMiddleware` writes 1 telemetry row/run to `public.routine_runs`; `postSentryHeartbeat` touches `/var/lib/inngest/cron-fires/cron-repo-binding-recheck.json` on `ok: true`; `generateInstallationToken` logs `log.info` on container stdout on cache miss (dropped by Vector WARN filter); `assertCustomerInstallationBound` mirrors an unbound installation once per process (`installationId` only).
- **Shared read-only core (`apps/web-platform/server/repo-binding-recheck.ts`):**
  - Minimal, pure, service-injected module. **NEVER** contains the `createServiceClient` or `getServiceClient` identifier anywhere (not even in `import type` or comments — `service-role-allowlist-gate.sh` greps `server/**/*.ts`). Uses structural client typing:
    ```ts
    type BindingAuthorityService = Parameters<typeof checkBindingAuthority>[1]["service"];
    export interface RecheckServiceClient extends BindingAuthorityService {
      from: (table: string) => unknown;
    }
    ```
  - Exports strictly: `runRepoBindingRecheck`, `bindingOwners`, `checkBinding`, `type FailClass`, `type BindingVerdict`, `type RecheckCoreDeps`, `type RecheckRunResult` (`{ readonly status: "ok" | "select-failed" | "budget-exceeded" | "empty-selection"; readonly total: number; readonly pass: number; readonly fail: number; readonly indeterminate: number }`). Zero `node:fs`/`node:os` imports, zero write calls, zero Guard 1 `DENIED_NAMES` identifiers, exhaustive `never` switch over `verdict.verdict`.
  - **Pagination & owner integrity (P1-2, P2-3):**
    - `selectBindings`: deduplicates by `id`, orders `id ASC`, caps at `MAX_PAGES = 100` (returning `null` / `select-failed` if exceeded), wrapped in `try/catch`.
    - `selectMembers`: chunks by `MEMBER_CHUNK = 100` (or `50`) AND paginates each chunk with `.order("workspace_id", { ascending: true }).order("user_id", { ascending: true }).range(from, from + PAGE_SIZE - 1)` + `MAX_PAGES` cap inside `try/catch` (eliminating silent 1,000-row PostgREST truncation).
    - `bindingOwners`: requires `members.length === 1 && members[0].user_id === workspaceId && members[0].role === "owner"` in the solo branch (so a corrupt non-owner single row is never treated as an owner).
  - **Bounded concurrency & clamped budget (P1-3, Performance Oracle):**
    - Accepts `concurrency?: number` (cron passes `4`, CLI passes `1` for deterministic `--detail-out` ordering) and `budgetMs?: number` (cron passes `120_000`, CLI omits for unbounded).
    - Before checking each binding/owner, checks `remainingMs = budgetMs - (now() - startedAt)`: if `<= 0`, marks remaining unchecked bindings `{ verdict: "INDETERMINATE", stage: "budget" }` (preserving `pass + fail + indeterminate === total`), sets `status = "budget-exceeded"`, and skips further calls. When `budgetMs` is set, passes `signal: AbortSignal.timeout(Math.min(BINDING_AUTHORITY_DEADLINE_MS, remainingMs))` into `checkBindingAuthority` (omitting `signal` when `budgetMs` is undefined).
    - Catches every per-binding exception internally as `{ verdict: "INDETERMINATE", stage: "exception" }` (CLO HC-1).
    - If `total === 0`, returns `status: "empty-selection"` (anti-vacuity parity with CLI exit 1, P2-4).
  - `apps/web-platform/scripts/recheck-repo-bindings.ts` imports and delegates to `server/repo-binding-recheck.ts` (no `export ... from` re-exports per Guard 1; keeps `checkAppAuth("customer")` in `defaultDeps`), preserving its exact CLI contract, exit codes (`0`/`1`/`2`/`3`/`4`), stdout summary, and `--detail-out` behavior.
- **Portable Inngest cron (`apps/web-platform/server/inngest/functions/cron-repo-binding-recheck.ts`):**
  - Static top-level `import { createServiceClient } from "@/lib/supabase/service";` (NEVER dynamic `await import(...)`, which Guard 1 forbids).
  - `id: "cron-repo-binding-recheck"`, `placement: "portable"`, triggers: `[{ cron: "11 7 * * *" }, { event: "cron/repo-binding-recheck.manual-trigger" }]`, `retries: 1`, `concurrency: [{ scope: "fn", limit: 1 }, { scope: "account", key: '"cron-platform"', limit: 1 }]`, NO per-function `checkpointing` key.
  - **Step 1 (`step.run("recheck-repo-bindings")`):** Wraps `checkAppAuth("customer")` + `createServiceClient()` + `runRepoBindingRecheck(deps, { budgetMs: 120_000, concurrency: 4, quiet: true })` in `try/catch` (never throws across step boundary, AP-028), with **no** `onVerdict` callback, returning ONLY `{ status: "ok" | "app-auth-failed" | "select-failed" | "empty-selection" | "budget-exceeded", total, pass, fail, indeterminate }`. Zero workspace IDs, zero user IDs, zero repo URLs, zero logins ever enter Inngest step state.
  - **Step 2 (`step.run("report-recheck-summary")`):**
    - Emits ONE structured counts-only WARN line via a dedicated module-scope `summaryLog = pino({ base: { fn: "cron-repo-binding-recheck" } })` wrapped in fail-open `try/catch` (matching `cron-keyward-deploy-watch.ts` so Vector ships it to Better Stack): `repo_binding_recheck_summary status=<status> total=<n> pass=<n> fail=<n> indeterminate=<n> trigger=<eventName> event_id=<eventId>`. Zero per-binding lines, zero IDs/URLs/logins, `ctx.logger` unused.
    - Emits counts-only `reportSilentFallback(null, { feature: "repo-binding-recheck", op, fingerprint, tags, extra: { total, pass, fail, indeterminate }, message })` with explicit distinct static messages and stable fingerprints:
      - `status !== "ok"` → `op: "recheck-failed"`, `tags: { reason: status }`, `fingerprint: ["repo-binding-recheck", "recheck-failed", status]`, `message: "Periodic repo-binding re-verification did not complete cleanly"`
      - `fail > 0` → `op: "bindings-failed"`, `fingerprint: ["repo-binding-recheck", "bindings-failed"]`, `message: "Periodic repo-binding re-verification found failing bindings"`
      - `indeterminate > 0` → `op: "bindings-indeterminate"`, `fingerprint: ["repo-binding-recheck", "bindings-indeterminate"]`, `message: "Periodic repo-binding re-verification had indeterminate bindings"`
    - Never creates or comments on GitHub issues (CLO Guard B).
  - **Step 3 (`step.run("sentry-heartbeat")`):** Calls `postSentryHeartbeat({ ok: summary.status === "ok", sentryMonitorSlug: "cron-repo-binding-recheck", cronName: "cron-repo-binding-recheck", logger })`. Liveness checks `summary.status === "ok"` (`app-auth-failed`, `select-failed`, `empty-selection`, `budget-exceeded` all check in `error`; healthy run with `fail > 0` checks in `ok` so a single unfixed user binding does not blind missed-run detection).
  - Handler returns `{ ok: summary.status === "ok", ...summary, ...(summary.status !== "ok" ? { errorSummary: summary.status } : {}) }` so `RunLogMiddleware` (`run-log.ts:154-157`) records `status: "failed"` on any non-ok run.
- **Two-PR Sentry cron monitor (`cron-monitors.tf` + `cron-monitor-alerts.tf`):**
  - Declare `sentry_cron_monitor.cron_repo_binding_recheck` (`name = "cron-repo-binding-recheck"`, `schedule = { crontab = "11 7 * * *" }`, `checkin_margin_minutes = 30`, `max_runtime_minutes = 10`, `failure_issue_threshold = 1`, `recovery_threshold = 1`, `timezone = "UTC"`).
  - Add `cron_repo_binding_recheck = "route after first apply (#14378)"` to `local.cron_monitor_alert_unrouted` in `cron-monitor-alerts.tf` (PR 2 after first apply moves it into `sentry_alert.cron_monitor_failure.monitor_ids` and regenerates `alert-reference.json`).
  - Update all five ledgers: `README.md` (`31 -> 32` at both sites), `sentry-monitors-audit.sh` (`32` addendum), `model.c4` (C4 `31 -> 32`, C6 `14 -> 15`, C9 `14 -> 15`) + `bash scripts/regenerate-c4-model.sh`, and `knowledge-base/operations/expenses.md` (+$0.78/mo PAYG monitor note).
- **Extended & Hardened Guard 1 AST Zero-Write Proof (`apps/web-platform/test/recheck-repo-bindings.test.ts`):**
  - Scan `scripts/recheck-repo-bindings.ts`, `server/repo-binding-recheck.ts`, `server/inngest/functions/cron-repo-binding-recheck.ts`, `server/github-login.ts`, and `server/reachable-installations.ts`.
  - Add default-only import allowlist support (`{ defaultOnly: true }`) for `"pino"` (never opening `pino.destination` / `transport`), exact `["postSentryHeartbeat", "HandlerArgs"]` for `"./_cron-shared"`, and widen `DENIED_NAMES` / cron-denied names to also block `eval`, `Function`, `globalThis`, `global`, `constructor`, `bind`, `send` (`inngest.send`), `deleteUser`, `updateUserById`, `createUser`, `inviteUserByEmail`, `generateLink`, `storage`, `upload`, `destination`, `transport`.

### 3. #14378 Part 2 — Solo-Owner Reconnect Notification on Arm-1 Skip

Ruled by CTO agent, 2026-12-25 (T3), incorporating CPO copy/anchor refinement, CLO HC-3/HC-5/Guard C–D, and deepen-plan P1-1/P2-5/P3-2:
- **Verified solo-owner classification in `cron-workspace-sync-health.ts` (`scan-arm1-owners`, P1-1 + P2-5):**
  - Replace the unchunked `users.select("id").in("id", ids)` query with a chunked (`<= 100` IDs/chunk), paginated `workspace_members` query (`select("workspace_id, user_id, role").in("workspace_id", chunk).order("workspace_id").order("user_id").range(...)`).
  - Classify a workspace as solo (`soloWorkspaceIds`) **strictly** when its `workspace_members` rows have `length === 1 && rows[0].user_id === workspaceId && rows[0].role === "owner"` (matching `bindingOwners` and preventing an N2 workspace that added members or transferred ownership from notifying a demoted/former member).
  - Preserve fail-closed behavior: on query error, emit `reportSilentFallback` (`op: "scan-arm1-owners"`) and return `null` → every finding treated as non-solo (`isSolo = false`, zero notifications, zero backfills).
- **Solo-owner notification helpers in `cron-workspace-sync-health.ts`:**
  - Export `SOLO_OWNER_RECONNECT_TITLE = "Reconnect GitHub in Settings so Soleur can keep your project up to date."` and `SOLO_OWNER_RECONNECT_PATH = "/dashboard/settings#project"` (compile-time static, PII-free, matching `#14429`).
  - Export `shouldNotifySoloOwnerOnArm1Skip(isSolo: boolean, reason: Arm1SkipReason): boolean` with an exhaustive `switch (reason)` (`const unreachable: never = reason`): returns `true` ONLY when `isSolo === true` AND `reason` is in `{"owner-login-unresolved", "owner-lacks-repo-write", "needs-reauth", "malformed-repo-url"}`; returns `false` for `"installation-not-bound"` and `"team-workspace-never-auto-detect"`.
  - Export `soloReconnectDedupKey(now = new Date()): string` returning `` `repo-reconnect:${now.toISOString().slice(0, 7)}` `` (UTC `YYYY-MM`).
  - Inside `reconcile-${f.workspaceId}` `step.run`, immediately after the existing `reportSilentFallback(null, { feature: SENTRY_FEATURE, op: "ready-null-installation", ... })` call, if `shouldNotifySoloOwnerOnArm1Skip(isSolo, reason)` is `true`, call `await notifyInboxItem({ workspaceId: f.workspaceId, userId: f.workspaceId, severity: "action_required", source: "system", title: SOLO_OWNER_RECONNECT_TITLE, sourceRef: { path: SOLO_OWNER_RECONNECT_PATH }, deepLinkPath: SOLO_OWNER_RECONNECT_PATH, dedupKey: soloReconnectDedupKey() })`.
- **CLO HC-3 pseudonymization & relative-path hardening (`server/notifications.ts` & `lib/inbox-severity.ts`):**
  - Import `hashUserIdValue` from `@/server/userid-pseudonymize` in `apps/web-platform/server/notifications.ts` and replace raw `workspaceId` with `workspaceIdHash: hashUserIdValue(...)` across all 5 `reportSilentFallback` `extra` sites (`dispatchToRecipients` L919, `notifyInboxItem` L984/L1017/L1044, `dispatchInboxPush` L1106). (Pre-existing `cron-workspace-sync-health.ts` `ready-null-installation` emit stays unchanged to preserve existing test pins.)
  - Tighten `isSafeRelativePath` (`server/notifications.ts`) and `buildInboxDeepLink` (`lib/inbox-severity.ts`) to also reject `/\` and control characters (`[\x00-\x1f\x7f]`).

## Technical Approach

### Implementation Phases

#### Phase 1: #14379 — Sentry Alert Rules, Reference Projection & Op-Contract Guard
1. Export `INDETERMINATE_REPORT` (`as const satisfies ...`) and narrow `decideInstallationWriteForWorkspace`'s `feature` parameter to `"repo-install" | "repo-detect"` routing through `reportRepoAccessIndeterminate` in `apps/web-platform/server/repo-connect-responses.ts`.
2. Add `sentry_alert.repo_setup_caller_write_indeterminate` (`frequency_minutes = 58`) and `sentry_alert.repo_create_caller_create_indeterminate` (`frequency_minutes = 59`) to `apps/web-platform/infra/sentry/issue-alerts.tf`; update header counts (`71 -> 73`, `72 -> 74`).
3. Update `apps/web-platform/infra/sentry/alert-reference.json` with exact projected entries (verified via `jq -S --arg side reference -f tests/scripts/lib/sentry-alert-projection.jq`) and update `apps/web-platform/infra/sentry/README.md` (`72 -> 74` alert rules, `70 -> 72` fully TF-owned, `69 of the 71 -> 71 of the 73` + brief documentation block).
4. Add `apps/web-platform/test/sentry-repo-indeterminate-alert-op-contract.test.ts` pinning both rules against `INDETERMINATE_REPORT`, Guard 5 empty triggers, unique frequencies, `ActiveMembers` email route, `alert-reference.json` parity, negative mutation controls, and non-canonical reordered must-PASS control.

#### Phase 2: #14378 Part 1 — Quiet Shared Helpers, Read-Only Recheck Leaf, Portable Inngest Cron & Monitor Ledgers
1. Add optional `quiet?: boolean` (default `false`) to `checkBindingAuthority` / `resolveMembershipInstallationIdsDetailed` (`apps/web-platform/server/reachable-installations.ts`), `resolveGithubLoginForUser` (`apps/web-platform/server/github-login.ts`), and `findRepoInstallation` / `checkCallerRepoWriteAccess` (`apps/web-platform/server/github-app.ts`).
2. Create `apps/web-platform/server/repo-binding-recheck.ts` (service-injected structural type, zero `createServiceClient`/`getServiceClient` tokens, paginated `selectMembers`, bounded `selectBindings`, `role === "owner"` solo check, `concurrency`, `budgetMs` with clamped `AbortSignal`, `empty-selection` status, `quiet: true` pass-through, per-binding try/catch) and refactor `apps/web-platform/scripts/recheck-repo-bindings.ts` to delegate to it (`concurrency: 1`, unbounded budget, byte-identical CLI contract, no `export ... from`).
3. Create `apps/web-platform/server/inngest/functions/cron-repo-binding-recheck.ts` (static `createServiceClient` import, `portable`, `11 7 * * *`, single counts-only `step.run` catching all throws, module-scope pino WARN `repo_binding_recheck_summary` with `trigger` + `event_id` in fail-open `try/catch`, counts-only `reportSilentFallback(null, ...)` with explicit static messages + stable fingerprints, `postSentryHeartbeat(ok: summary.status === "ok")`, `{ ok, ...summary }` return for `RunLogMiddleware`).
4. Register the cron in lockstep across all required files:
   - `apps/web-platform/app/api/inngest/route.ts`
   - `apps/web-platform/server/inngest/cron-manifest.ts`
   - `apps/web-platform/server/inngest/routine-metadata.ts`
   - `apps/web-platform/server/inngest/execution-placement.ts`
   - `apps/web-platform/.service-role-allowlist` (only `cron-repo-binding-recheck.ts`, NOT `server/repo-binding-recheck.ts`)
   - `apps/web-platform/test/server/inngest/function-registry-count.test.ts` (`76 -> 77`)
   - `apps/web-platform/test/github-app-kind-isolation.test.ts` (`CUSTOMER_FILES`: add BOTH `server/repo-binding-recheck.ts` AND `server/inngest/functions/cron-repo-binding-recheck.ts`; keep `scripts/recheck-repo-bindings.ts`)
   - `apps/web-platform/test/server/inngest/cron-safe-commit-parity.test.ts` (`READ_ONLY_PROBES`)
   - `apps/web-platform/test/server/inngest/cron-shared.test.ts`
5. Declare `sentry_cron_monitor.cron_repo_binding_recheck` in `apps/web-platform/infra/sentry/cron-monitors.tf` and add `cron_repo_binding_recheck = "route after first apply (#14378)"` to `local.cron_monitor_alert_unrouted` in `apps/web-platform/infra/sentry/cron-monitor-alerts.tf`; update `infra/sentry/README.md` (`31 -> 32` at both sites), `apps/web-platform/scripts/sentry-monitors-audit.sh` (`32` addendum), `knowledge-base/engineering/architecture/diagrams/model.c4` (C4/C6/C9 counts) + run `bash scripts/regenerate-c4-model.sh`, and `knowledge-base/operations/expenses.md`.
6. Extend and harden Guard 1 in `apps/web-platform/test/recheck-repo-bindings.test.ts` (cover script, shared core, cron, and reachable helpers; default-only `pino` allowlist; widened deny-list incl. `eval`/`Function`/`globalThis`/`send`/auth-storage writes), and create `apps/web-platform/test/server/inngest/cron-repo-binding-recheck.test.ts` (including carrier test, `total === 0`, `budgetMs` exhaustion, Step 1 throw catch, and live-helper `quiet: true` silence test).

#### Phase 3: #14378 Part 2 — Verified Solo-Owner Reconnect Notification & Pseudonymization Hardening
1. Update `apps/web-platform/server/notifications.ts` to import `hashUserIdValue`, hash all 5 raw `workspaceId` sites (`dispatchToRecipients` L919, `notifyInboxItem` L984/L1017/L1044, `dispatchInboxPush` L1106) to `workspaceIdHash`, and tighten `isSafeRelativePath` (and `buildInboxDeepLink` in `apps/web-platform/lib/inbox-severity.ts`) against `/\` and control chars.
2. Update `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts`: upgrade `scan-arm1-owners` to chunked/paginated `workspace_members` solo-owner verification (`length === 1 && user_id === workspaceId && role === "owner"`), export `SOLO_OWNER_RECONNECT_TITLE`, `SOLO_OWNER_RECONNECT_PATH`, `shouldNotifySoloOwnerOnArm1Skip`, `soloReconnectDedupKey`, and invoke `notifyInboxItem` inside `reconcile-${f.workspaceId}` for the 4 actionable solo skip reasons only.
3. Update `apps/web-platform/test/server/inngest/cron-workspace-sync-health.test.ts` (mock `@/server/notifications`, update `serviceFrom` mock for `workspace_members`, test all 6 skip reasons, demoted/multi-member N2 workspace exclusion, team skip, transient, reconciled, dedup key, PII-free title, and `#project` deep link) and add HC-3 `workspaceIdHash` assertions in `apps/web-platform/test/notifications.test.ts`.

#### Phase 4: Verification & Drift Guards
1. Run `npm run typecheck` (`NODE_OPTIONS=--max-old-space-size=8192`) and `npm run lint` in `apps/web-platform`.
2. Run all touched Vitest suites and shell guards (`sentry-monitors-audit.test.sh`, `service-role-allowlist-gate.sh`, `c4-count-parity.test.sh`, `test-sentry-alert-adoption-guards.sh`, `sentry-alert-projection.jq` reference check).
3. Confirm `git diff` touches zero hold files (`gate-a-binding-records.json`, `docs/legal/*`, `article-30*.md`).

### Files to Create

- `apps/web-platform/server/repo-binding-recheck.ts`
- `apps/web-platform/server/inngest/functions/cron-repo-binding-recheck.ts`
- `apps/web-platform/test/sentry-repo-indeterminate-alert-op-contract.test.ts`
- `apps/web-platform/test/server/inngest/cron-repo-binding-recheck.test.ts`

### Files to Edit

- `apps/web-platform/server/repo-connect-responses.ts`
- `apps/web-platform/server/reachable-installations.ts`
- `apps/web-platform/server/github-login.ts`
- `apps/web-platform/server/github-app.ts`
- `apps/web-platform/infra/sentry/issue-alerts.tf`
- `apps/web-platform/infra/sentry/alert-reference.json`
- `apps/web-platform/infra/sentry/cron-monitors.tf`
- `apps/web-platform/infra/sentry/cron-monitor-alerts.tf`
- `apps/web-platform/infra/sentry/README.md`
- `apps/web-platform/scripts/recheck-repo-bindings.ts`
- `apps/web-platform/scripts/sentry-monitors-audit.sh`
- `apps/web-platform/app/api/inngest/route.ts`
- `apps/web-platform/server/inngest/cron-manifest.ts`
- `apps/web-platform/server/inngest/routine-metadata.ts`
- `apps/web-platform/server/inngest/execution-placement.ts`
- `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts`
- `apps/web-platform/server/notifications.ts`
- `apps/web-platform/lib/inbox-severity.ts`
- `apps/web-platform/.service-role-allowlist`
- `apps/web-platform/test/recheck-repo-bindings.test.ts`
- `apps/web-platform/test/notifications.test.ts`
- `apps/web-platform/test/server/inngest/cron-workspace-sync-health.test.ts`
- `apps/web-platform/test/server/inngest/function-registry-count.test.ts`
- `apps/web-platform/test/github-app-kind-isolation.test.ts`
- `apps/web-platform/test/server/inngest/cron-safe-commit-parity.test.ts`
- `apps/web-platform/test/server/inngest/cron-shared.test.ts`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json`
- `knowledge-base/operations/expenses.md`

## Open Code-Review Overlap

2 open `code-review` issues mention files touched by this plan:

- **#11825 (`review: harden extractTfMonitorNames() parse + self-pinning arm on function-registry-count drift guard`):** **Acknowledge** — touches `apps/web-platform/test/server/inngest/function-registry-count.test.ts`, where this PR only increments the served-function count `76 -> 77`; parser hardening of `extractTfMonitorNames()` is an independent guard refactor and stays tracked in #11825.
- **#3739 (`review: extract reportSilentFallbackWithUser helper`):** **Acknowledge** — mentions `apps/web-platform/server/notifications.ts`; refactoring the 11-site `withIsolationScope+setUser` pattern across the server is unrelated to #14378/#14379 and stays tracked in #3739.

## Infrastructure (IaC)

### Terraform changes

- **Existing root extended:** `apps/web-platform/infra/sentry/` (no new root; R2 backend `soleur-terraform-state`, key `web-platform/sentry/terraform.tfstate`).
- **New resources:**
  - `sentry_alert.repo_setup_caller_write_indeterminate` (`issue-alerts.tf`, `frequency_minutes = 58`, `trigger_conditions = []`, `feature in "repo-setup,repo-install,repo-detect"`, `op eq "caller-write-indeterminate"`).
  - `sentry_alert.repo_create_caller_create_indeterminate` (`issue-alerts.tf`, `frequency_minutes = 59`, `trigger_conditions = []`, `feature eq "repo-create"`, `op eq "caller-create-indeterminate"`).
  - `sentry_cron_monitor.cron_repo_binding_recheck` (`cron-monitors.tf`, `name = "cron-repo-binding-recheck"`, `crontab = "11 7 * * *"`, `checkin_margin_minutes = 30`, `max_runtime_minutes = 10`), paired with `cron_repo_binding_recheck = "route after first apply (#14378)"` in `local.cron_monitor_alert_unrouted` (`cron-monitor-alerts.tf`, two-PR rule).
- **Providers & pins:** Terraform `>= 1.9` (`versions.tf`, CI runs `1.10.5`); `jianyuan/sentry = "0.15.7"` exact (`.terraform.lock.hcl`).
- **Sensitive variables:** Zero new Terraform variables; existing provider credentials come from GitHub repo secret `SENTRY_IAC_AUTH_TOKEN` (injected into `SENTRY_AUTH_TOKEN` by `apply-sentry-infra.yml`) and R2 backend credentials from Doppler `soleur/prd_terraform`.

### Apply path

- **Automatic on push to `main`** via `.github/workflows/apply-sentry-infra.yml` (`paths: ["apps/web-platform/infra/sentry/**"]`, serialized by `concurrency`, `environment: infra-privileged` with no manual reviewer click). Never applied locally (`use_lockfile = false`).
- **Expected downtime & blast radius:** Zero downtime. Purely additive Sentry SaaS control-plane resources (`+2` alerts, `+1` unrouted cron monitor); zero `[ack-destroy]` token required (`resource_deletes = 0`, `nested_deletes = 0`). PR 2 after first apply moves `cron_repo_binding_recheck` into `sentry_alert.cron_monitor_failure.monitor_ids` and regenerates `alert-reference.json`.

### Host fan-out

- None — zero `terraform_data` resources or SSH provisioners exist in `apps/web-platform/infra/sentry/`.

### Distinctness / drift safeguards

- `lifecycle { ignore_changes = [environment] }` on both new `sentry_alert` resources.
- PR-time `sentry-destroy-required` gate enforces Guard 5 (`sentry-issue-alert-create-tripwire.sh`), Guard 3 (`sentry-monitor-binding-gate.sh`), `sentry-alert-reference-gate.sh` (holding committed `alert-reference.json` equal to plan projection), and `sentry-create-gate.sh`.
- Post-apply `apply-sentry-infra.yml` runs `assert-byok-rules-exist.sh`, `AC17` state-vs-config parity, and `sentry-alert-live-fidelity.sh`; daily `scheduled-sentry-alert-drift.yml` and twice-daily `scheduled-terraform-drift.yml` detect live drift continuously.

### Vendor-tier reality check

- **Sentry Team plan (`jikigai-eu`, `knowledge-base/operations/expenses.md`):** $29/mo base + $75/mo shared PAYG cap.
  - Alert rules: no per-rule fee; moving `72 -> 74` managed rules (~76 live workflows including 2 vendor defaults) leaves ~24 workflows of headroom under `scripts/sentry-alert-live-fidelity.sh`'s 100-workflow pagination cap.
  - Cron monitors: 1 seat included, $0.78/mo PAYG per additional active monitor. Adding the 32nd monitor moves PAYG from $23.40/mo to $24.18/mo (~$50.82/mo headroom under the $75/mo PAYG cap). `knowledge-base/operations/expenses.md` is updated in this PR.

## Architecture Decision (ADR/C4)

### ADR

- **No new ADR required.** `#14353` already amended `ADR-044` (`knowledge-base/engineering/architecture/decisions/ADR-044-workspace-repo-ownership.md`) to establish the repo-setup binding-authority predicate and read-only re-verification, `ADR-031` already governs Sentry IaC + two-PR cron-monitor routing, `ADR-033` already governs `portable` Inngest crons, and `ADR-085` already governs `inbox_item` operational notifications. This PR executes within those settled decisions without reversing or extending any boundary.

### C4 views

Read all three canonical files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) in full per the C4 completeness mandate:

- **External human actors checked:** `founder` (solo workspace Owner receiving reconnect notification in Inbox/Push/Email — already modeled). No new external human actor.
- **External systems checked:** `github` (customer App read-only binding recheck), `sentry` (2 new issue alerts + 1 new cron monitor), `betterstack` (counts-only WARN log line via Vector), `pushService` (Web Push), `resend` (email fallback). All already modeled with existing edges.
- **Containers / data stores checked:** `platform.webapp.api` (serves `/api/inngest`), `platform.infra.inngest` (schedules `cron-repo-binding-recheck` and `cron-workspace-sync-health`), `platform.infra.supabase` (read-only `workspaces`/`workspace_members` queries), `platform.infra.operationalInbox` (`inbox_item` insert via `notifyInboxItem`). All already modeled.
- **Actor ↔ surface access relationships checked:** Solo owner targeted `inbox_item` (`user_id = f.workspaceId`) already matches `webapp -> operationalInbox` and `founder -> dashboard` access semantics.
- **Derived cardinality update REQUIRED (in-scope task):** Adding `sentry_cron_monitor.cron_repo_binding_recheck` moves the three counts pinned by `plugins/soleur/test/c4-count-parity.test.sh` in `knowledge-base/engineering/architecture/diagrams/model.c4` (C4 `Of 31 cron monitors` → `Of 32 cron monitors`, C6 `and 14 from webapp` → `and 15 from webapp`, C9 `satisfy the 14 Inngest-substrate sentry_cron_monitors` → `satisfy the 15 Inngest-substrate sentry_cron_monitors`). Update `model.c4`, run `bash scripts/regenerate-c4-model.sh` to update `model.likec4.json`, and verify `plugins/soleur/test/c4-count-parity.test.sh` + `apps/web-platform/test/c4-code-syntax.test.ts` + `c4-render.test.ts` pass.

### Sequencing

- All C4 count updates and `model.likec4.json` regeneration land in this PR alongside `cron-monitors.tf`.

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - `/connect-repo`, Start Fresh, and Settings Reconnect fail with 503 retries during a GitHub degradation while ops stays unpaged (#14379).
  - A solo founder whose GitHub access changed after connecting works against a silently stale Knowledge Base with no reconnect prompt (#14378 Part 2), OR receives daily spam / an unactionable "Reconnect" dead end for a `#14580`-held `installation-not-bound` workspace, OR a demoted/former member of a shared N2 workspace receives an unauthorized reconnect notification.
  - A defect in `cron-repo-binding-recheck` mutating a workspace row would violate `#14380` H1 and break an active user's connected repository.
- **If this leaks, the user's data / workflow is exposed via:**
  - Per-binding repo URLs, GitHub logins, or unhashed workspace/user IDs leaking into Better Stack logs, Inngest Postgres step state, Sentry events, lock-screen Web Push previews, or Resend's 30-day retained email archive.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Confirmed by CTO ruling (2026-12-25) as the stricter fail-safe tier over CPO's `aggregate pattern` assessment because leaking a single founder's private repository URL/login into logs or lock-screen push, misrouting a targeted notification to a non-owner, or silently leaving a solo founder's KB dark without notification is a single-user trust failure.
- **Sign-off & review enforcement:** `requires_cpo_signoff: true` set in frontmatter; CPO reviewed in Phase 2.5 and granted conditional sign-off (enforced via static PII-free copy, `/dashboard/settings#project` anchor, counts-only Part 1, verified solo-owner targeting, and excluding `installation-not-bound`). `soleur:engineering:review:user-impact-reviewer` runs automatically at review time.

## Observability

```yaml
liveness_signal:
  what: "Sentry monitor check-in (`cron-repo-binding-recheck`, ok when status === 'ok') + pino WARN marker (`repo_binding_recheck_summary`) shipped via vector to Better Stack"
  cadence: "daily at 07:11 UTC (`11 7 * * *`) plus manual trigger `cron/repo-binding-recheck.manual-trigger`"
  alert_target: "Sentry org ActiveMembers via `cron_monitor_failure` (routed in PR 2 after first apply per two-PR rule; Class A report-visible until PR 2) and Sentry issue alerts `repo-setup-caller-write-indeterminate` / `repo-create-caller-create-indeterminate`"
  configured_in: "apps/web-platform/infra/sentry/cron-monitors.tf, apps/web-platform/infra/sentry/issue-alerts.tf, apps/web-platform/server/inngest/functions/cron-repo-binding-recheck.ts"

error_reporting:
  destination: "Sentry web-platform project via SENTRY_DSN (`reportSilentFallback(null, ...)` message path)"
  fail_loud: "Counts-only Sentry message events (`feature=repo-binding-recheck`, `op=recheck-failed|bindings-failed|bindings-indeterminate` with explicit fingerprints), Sentry `op=caller-write-indeterminate` / `op=caller-create-indeterminate` paging alerts, and `op=notify-inbox-action-required` on solo-owner notification dispatch failure"

failure_modes:
  - mode: "Sustained GitHub fault on repo connect/install/detect or Start Fresh"
    detection: "Layer 2 (pino) + Layer 5 (release): in-surface `reportRepoAccessIndeterminate` emits `feature=repo-setup|repo-install|repo-detect` `op=caller-write-indeterminate` or `feature=repo-create` `op=caller-create-indeterminate` with `stage` tag discriminating membership-degraded|lookup|covered-probe|write-check|deadline|workspace-read|identity"
    alert_route: "Sentry issue alerts `repo-setup-caller-write-indeterminate` (`frequency_minutes=58`) and `repo-create-caller-create-indeterminate` (`frequency_minutes=59`) -> email `issue_owners` (`ActiveMembers`)"
  - mode: "Periodic recheck blind, empty, or budget-truncated (`app-auth-failed` | `select-failed` | `empty-selection` | `budget-exceeded`)"
    detection: "Layer 1 (sentry-correlation) + Layer 2 (pino) + Layer 3 (vector) + Sentry monitor (inngest-heartbeat): in-worker `cron-repo-binding-recheck` emits pino WARN `repo_binding_recheck_summary status=<reason> trigger=... event_id=...`, Sentry `feature=repo-binding-recheck op=recheck-failed` (`tags: { reason }`, `fingerprint: ['repo-binding-recheck', 'recheck-failed', status]`), `RunLogMiddleware` `ok: false`, and `postSentryHeartbeat(ok: false)`"
    alert_route: "Sentry monitor `cron-repo-binding-recheck` -> `cron_monitor_failure` (post-PR-2) + Sentry issue stream + Better Stack (`vector`)"
  - mode: "Periodic recheck completes cleanly with failing or indeterminate bindings (`fail > 0` or `indeterminate > 0`)"
    detection: "Layer 1 (sentry-correlation) + Layer 2 (pino) + Layer 3 (vector): in-worker `cron-repo-binding-recheck` emits pino WARN `repo_binding_recheck_summary status=ok total=N pass=N fail=N indeterminate=N trigger=... event_id=...` and counts-only Sentry `feature=repo-binding-recheck op=bindings-failed|bindings-indeterminate` with distinct static messages and stable fingerprints (discriminating fail vs indeterminate vs blind in one run)"
    alert_route: "Better Stack log search (`vector`: `repo_binding_recheck_summary`) + Sentry issue stream (no daily paging spam; private operator detail via `scripts/recheck-repo-bindings.ts --detail-out`)"
  - mode: "Periodic recheck stops firing (Inngest schedule dropped)"
    detection: "Sentry monitor (`inngest-heartbeat`): missed daily check-in on `sentry_cron_monitor.cron_repo_binding_recheck` (30-min margin) + `cron-inngest-cron-watchdog` manifest check"
    alert_route: "Sentry monitor `cron-repo-binding-recheck` -> `cron_monitor_failure` (post-PR-2)"
  - mode: "Solo-owner reconnect notification insert or push/email dispatch fails"
    detection: "Layer 1 (sentry-correlation) + Layer 2 (pino): in-worker `notifyInboxItem` mirrors failure to Sentry `feature=inbox op=notify-inbox-action-required` with `workspaceIdHash` (no raw UUID) and forces Resend email fallback on zero/partial push (`mustNotFailSilently`)"
    alert_route: "Existing `sentry_alert.inbox_action_required_notify_failure` (`name = inbox-action-required-notify-failure`, `issue-alerts.tf`) -> email `issue_owners` (`ActiveMembers`)"

logs:
  where: "Container stdout -> journald -> Vector (`app_container_warn_filter`, pino level >= WARN) -> Better Stack source `soleur-inngest-vector-prd` (query via `scripts/betterstack-query.sh --grep repo_binding_recheck_summary`)"
  retention: "Better Stack Logs 90 days (EU `eu-central-1a`)"

discoverability_test:
  command: "rg -o -m1 'repo-setup-caller-write-indeterminate' apps/web-platform/infra/sentry/issue-alerts.tf"
  expected_output: "repo-setup-caller-write-indeterminate"
```

## Encryption Posture

```yaml
at_rest:
  - store: "supabase.prd (`public.inbox_item` — existing table, migration 122; zero new stores or tables)"
    mechanism: "provider-managed:Supabase AWS RDS AES-256 volume encryption (SOC 2 Type II, eu-west-1, DPA signed 2026-03-19, retrieved 2026-07-23)"
    evidence: "apps/web-platform/supabase/migrations/122_inbox_item.sql:CREATE TABLE IF NOT EXISTS public.inbox_item"
    defends_against: "Physical disk theft or unauthenticated raw storage snapshot exposure at AWS RDS eu-west-1"
    does_not_defend: "A leaked Supabase service_role key, compromised app container, or RLS bypass; mitigated by static PII-free title content minimization, verified solo-owner membership check, and `.service-role-allowlist`"
    disclosed_as: "docs/legal/data-protection-disclosure.md#security-measures"
    live_verification: "unavailable:AWS-managed RDS encryption metadata is attested by Supabase SOC 2 report, not exposed over PostgREST"
  - store: "cloudflare_r2_bucket.soleur_terraform_state (existing Sentry Terraform state bucket; key `web-platform/sentry/terraform.tfstate`)"
    mechanism: "provider-managed:Cloudflare R2 AES-256-GCM server-side encryption (SOC 2 Type II, retrieved 2026-07-23)"
    evidence: "apps/web-platform/infra/sentry/main.tf:backend \"s3\""
    defends_against: "Unauthenticated raw object-disk access at Cloudflare R2 storage nodes"
    does_not_defend: "A leaked R2 S3 credential (`AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`) or compromised `infra-privileged` CI runner; mitigated by zero secret values in Sentry alert/monitor resources"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:R2 default SSE-S3 posture is provider-attested"
in_transit:
  - connection: "apps/web-platform (`cron-repo-binding-recheck` -> GitHub REST API / Supabase / Sentry check-in)"
    enforced_at: "apps/web-platform/server/github/customer-bindings.ts:githubEgressUrl"
    tls: "HTTPS TLS 1.2+ (Node fetch / native TLS trust store)"
    cert_verification: "on"
    does_not_defend: "Compromised upstream CA, malicious response payload within valid TLS, or leaked GitHub App private key; mitigated by zod response schema validation and fail-closed `indeterminate` handling"
    disclosed_as: "docs/legal/data-protection-disclosure.md#security-measures"
  - connection: "apps/web-platform (`cron-workspace-sync-health` -> `notifyInboxItem` -> Web Push / Resend API)"
    enforced_at: "apps/web-platform/server/notifications.ts:sendInboxItemEmailNotification"
    tls: "HTTPS TLS 1.2+ (Resend SDK + web-push RFC 8291 payload encryption)"
    cert_verification: "on"
    does_not_defend: "Email transit past Resend to recipient MX servers without MTA-STS or compromised recipient inbox; mitigated by 100% static PII-free title and no secrets/URLs in email or push payloads"
    disclosed_as: "docs/legal/data-protection-disclosure.md#third-party-processors"
```

## Task Design

```yaml
tasks:
  - task: "cron-repo-binding-recheck"
    trigger: "Inngest daily cron `11 7 * * *` (UTC) + manual-trigger event `cron/repo-binding-recheck.manual-trigger` (allowlisted via `EXPECTED_CRON_FUNCTIONS`)"
    services: "Reads Supabase `workspaces` (`id`, `repo_url`, `github_installation_id`), `workspace_members` (`workspace_id`, `user_id`, `role`), `users`/`auth.users` (via `resolveGithubLoginForUser` with `quiet: true`), and GitHub REST API (`soleur-customer` App JWT + read-only repo/org/permission checks); writes zero tenant/binding DB rows and zero GitHub resources (substrate `RunLogMiddleware` writes 1 `routine_runs` row and `postSentryHeartbeat` touches its local fire-timestamp JSON); emits counts-only WARN marker (`trigger` + `event_id`) to Better Stack, counts-only fingerprinted Sentry message events on failure/findings, and a Sentry cron heartbeat check-in"
    next: "nothing (strictly read-only observer; private operator investigation runs `scripts/recheck-repo-bindings.ts --detail-out` when `fail > 0`)"
    human_reentry: "Trigger an on-demand run via `POST /api/internal/trigger-cron` with `cron/repo-binding-recheck.manual-trigger` (or `soleur:trigger-cron`), correlate the run via `event_id` in Better Stack (`scripts/betterstack-query.sh --grep repo_binding_recheck_summary`), or pause/cancel via Inngest control plane"
    dedupe: "Stateless read-only daily snapshot with zero tenant mutations; `step.run(\"recheck-repo-bindings\")` memoizes the check per run and `step.run(\"report-recheck-summary\")` memoizes emission so Inngest retries never double-emit counts or duplicate Sentry events (beyond `concurrency` limit 1)"
    source_dedupe: "not a ticket source"
```

## Guard Contract

### Guard 1 — Read-only AST zero-write guard for repo-binding recheck (`test/recheck-repo-bindings.test.ts`)

**Property.** Neither the CLI re-check script (`scripts/recheck-repo-bindings.ts`), the shared recheck core (`server/repo-binding-recheck.ts`), the scheduled Inngest cron (`server/inngest/functions/cron-repo-binding-recheck.ts`), nor the two reachable server modules (`server/github-login.ts`, `server/reachable-installations.ts`) can execute a database/auth/storage mutation, a mutating GitHub API call, an Inngest event dispatch, dynamic code execution, a dynamic import, or an unallowlisted import.

**Assembly.** Every executable module in the recheck call graph — the CLI entrypoint (`scripts/recheck-repo-bindings.ts`), the shared pure core (`server/repo-binding-recheck.ts`), the scheduled Inngest handler (`server/inngest/functions/cron-repo-binding-recheck.ts`), and the two server helpers they invoke (`server/github-login.ts`, `server/reachable-installations.ts`) — parsed via TypeScript's `ts.createSourceFile` AST walker checking (a) exact module/named-import allowlists per file (rejecting re-exports, namespace imports, side-effect imports, and supporting default-only allowlist for `pino` without opening `pino.destination`/`transport` plus exact `["postSentryHeartbeat", "HandlerArgs"]` for `./_cron-shared`), (b) widened `DENIED_NAMES` (`insert`, `update`, `upsert`, `delete`, `rpc`, `require`, `Reflect`, `call`, `apply`, `eval`, `Function`, `globalThis`, `global`, `constructor`, `bind`, `deleteUser`, `updateUserById`, `createUser`, `inviteUserByEmail`, `generateLink`, `storage`, `upload`, `destination`, `transport`) + `fetch`/`githubFetch` on entrypoints/core + `send` on cron, (c) element-access calls and dynamic `import()`, and (d) explicit wiring assertions that the core calls `checkBindingAuthority` and both entrypoints call `runRepoBindingRecheck`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `service.from("workspaces").update({ github_installation_id: null })` inside `server/repo-binding-recheck.ts` or `cron-repo-binding-recheck.ts` | RED |
| 2 | Feed empty source (`""`) or missing file (`null`) to `scanScript`, `scanCron`, or `scanModule` (anti-vacuity dispatch check: 0 statements or missing `runRepoBindingRecheck`/`checkBindingAuthority` call must never pass) | RED |
| 3 | Add a SECOND import (`import { writeRepoColsToWorkspace } from "@/server/workspace-repo-mirror"`) after a compliant first import in `cron-repo-binding-recheck.ts` or `server/repo-binding-recheck.ts` | RED |
| 4 | Satisfy the import allowlist precondition while failing the write property: call `inngest.send(...)`, `new Function("return fetch")()`, `import { createRepo } from "@/server/github-app"`, `pino.destination(...)`, or `service.from("workspaces")["upd" + "ate"](../{})` | RED |
| 5 | Suite-harness mutation: drop one entry from `DENIED_NAMES` or `SCANNED_MODULES` — the committed-constants harness assertion must go RED; plus must-PASS non-canonical input: comment mentioning `update` and string literal `"delete by 2099-01-01"` pass AST identifier scan | RED (harness) / PASS (non-canonical) |

### Guard 2 — Cross-artifact Sentry indeterminate-alert op-contract guard (`test/sentry-repo-indeterminate-alert-op-contract.test.ts`)

**Property.** The two `sentry_alert` resources in `apps/web-platform/infra/sentry/issue-alerts.tf` (`repo_setup_caller_write_indeterminate` and `repo_create_caller_create_indeterminate`) and their `alert-reference.json` entries route exactly the `(feature, op)` pairs emitted by `INDETERMINATE_REPORT` in `apps/web-platform/server/repo-connect-responses.ts` with empty Guard-5-compliant `trigger_conditions = []`, unique root-wide `frequency_minutes`, and `email:issue_owners:ActiveMembers`.

**Assembly.** The single source of truth `INDETERMINATE_REPORT` exported from `apps/web-platform/server/repo-connect-responses.ts` (which all four route emit sites — including `decideInstallationWriteForWorkspace` — flow through) compared structurally against comment-stripped HCL parsed by `test/helpers/sentry-alert-rule.ts` (`parseRule`, `shapeViolations`, `frequencies`, `alertReference`, `canonGroups`, `groupAdmits`) over `apps/web-platform/infra/sentry/issue-alerts.tf`, all `apps/web-platform/infra/sentry/*.tf`, and `apps/web-platform/infra/sentry/alert-reference.json`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop one feature (`repo-detect`) from Rule 1's `feature in` filter in synthesized HCL (while keeping `repo-setup` and `repo-install`) | RED |
| 2 | Pass empty HCL `""` (missing resource block) to `violations()` — anti-vacuity dispatch check | RED |
| 3 | Add a second `sentry_alert` block sharing `frequency_minutes = 58` or `59` after a compliant first block | RED |
| 4 | Satisfy the filter precondition while failing the re-paging/Guard-5 property: replace `trigger_conditions = []` with `LIFECYCLE_ONLY_TRIGGERS` or change `fallthrough_type` to `"NoOne"` | RED |
| 5 | Must-PASS non-canonical input: reorder `tagged_event` conditions (`op` before `feature`) AND reorder `in` comma list (`"repo-detect,repo-install,repo-setup"`) in a synthesized valid rule; canonical group comparison (with sorted `in` values) and `groupAdmits` both pass | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14379] Proposed: one Sentry issue-alert rule per op in `apps/web-platform/infra/sentry/issue-alerts.tf`, following the existing rules there. Pick the threshold from the 24 h post-deploy counts." | Phase 1 / FR-1, FR-2 / `issue-alerts.tf`, `alert-reference.json`, `README.md`, `repo-connect-responses.ts`, `sentry-repo-indeterminate-alert-op-contract.test.ts` (7d post-deploy baseline measured 0; CTO T1 ruled `trigger_conditions = []` + `frequency_minutes = 58/59`) | mapped |
| 2 | "[issue #14378] Run the re-check on a schedule, read-only, emitting counts only. It must never print per-binding lines." | Phase 2 / FR-3, FR-4, FR-5 / `server/repo-binding-recheck.ts`, `cron-repo-binding-recheck.ts`, `quiet: true` helper pass-through, Guard 1 extension, `cron-monitors.tf` + `cron-monitor-alerts.tf` | mapped |
| 3 | "[issue #14378] When the cron backfill skips a solo owner's binding, notify that owner so they can reconnect." | Phase 3 / FR-6, FR-7 / `cron-workspace-sync-health.ts` (`workspace_members` solo verification + `notifyInboxItem` for actionable solo skips) | mapped |
| 4 | "[brief] Keep external holds tracked: #14580 (soleur-customer OAuth cutover / soleur-ai private), #14380 (post-deploy repo-setup review), Anthropic ZDR before 2026-12-28, and Gate A DPA / P-4." | Overview, CLO Assessment, FR-7 (`installation-not-bound` exclusion), Phase 4 hold-preservation verification | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/sentry/issue-alerts.tf` | "[issue #14379] one Sentry issue-alert rule per op in `apps/web-platform/infra/sentry/issue-alerts.tf`, following the existing rules there." | asked |
| `apps/web-platform/infra/sentry/alert-reference.json` | — | inferred — justification: mandatory PR-time `sentry-alert-reference-gate.sh` parity contract for every `sentry_alert` addition in `issue-alerts.tf` |
| `apps/web-platform/infra/sentry/README.md` | — | inferred — justification: CI-pinned rule-count (`sentry-git-data-pin-fault-alert-op-contract.test.ts`, `sentry-monitors-audit.test.sh` T25) and cron-monitor-count ledgers fail CI if not updated |
| `apps/web-platform/server/repo-connect-responses.ts` | "[issue #14379] with `feature: repo-setup` / `repo-create` and the ops `caller-write-indeterminate` / `caller-create-indeterminate`" | asked |
| `apps/web-platform/test/sentry-repo-indeterminate-alert-op-contract.test.ts` | — | inferred — justification: required by `infra/sentry/README.md` for `trigger_conditions = []` rules so action filters cannot drift to empty |
| `apps/web-platform/server/repo-binding-recheck.ts`, `scripts/recheck-repo-bindings.ts`, `cron-repo-binding-recheck.ts` | "[issue #14378] Run the re-check on a schedule, read-only, emitting counts only. It must never print per-binding lines." | asked |
| `apps/web-platform/server/reachable-installations.ts`, `server/github-login.ts`, `server/github-app.ts` (`quiet?: boolean`) | "[issue #14378] emitting counts only. It must never print per-binding lines." | asked (inferred seam — justification: deepen-plan Verify-the-Negative + Security P1-4 proved live-process calls to `checkBindingAuthority` otherwise emit per-binding pino/Sentry events carrying `userIdHash` and `installationId`) |
| `apps/web-platform/app/api/inngest/route.ts`, `cron-manifest.ts`, `routine-metadata.ts`, `execution-placement.ts`, `.service-role-allowlist`, `function-registry-count.test.ts`, `github-app-kind-isolation.test.ts`, `cron-safe-commit-parity.test.ts`, `cron-shared.test.ts` | — | inferred — justification: mandatory CI registry/parity lockstep for any new Inngest cron function (every listed file is enforced by an existing required CI test) |
| `apps/web-platform/infra/sentry/cron-monitors.tf`, `cron-monitor-alerts.tf`, `scripts/sentry-monitors-audit.sh`, `model.c4`, `model.likec4.json`, `expenses.md` | — | inferred — justification: `sentry-monitor-iac-parity.test.ts` structurally requires a `sentry_cron_monitor` for any `postSentryHeartbeat` caller, cascading through two-PR routing, T25, `c4-count-parity.test.sh`, and expense ledger (CTO T2) |
| `apps/web-platform/test/recheck-repo-bindings.test.ts` & `test/server/inngest/cron-repo-binding-recheck.test.ts` | "[issue #14378] Run the re-check on a schedule, read-only, emitting counts only. It must never print per-binding lines." | asked |
| `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts` & `test/server/inngest/cron-workspace-sync-health.test.ts` | "[issue #14378] When the cron backfill skips a solo owner's binding, notify that owner so they can reconnect." | asked |
| `apps/web-platform/server/notifications.ts`, `lib/inbox-severity.ts`, `test/notifications.test.ts` | — | inferred — justification: CLO HC-3 (`Art-32-Pseudonymization`) requires hashing solo `workspaceId === users.id` on `notifyInboxItem` error emits, plus Security P3-2 `/\` relative-path hardening |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 33 (4 created + 29 edited) | Estimated changed lines: ~760
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (advisory note: planned file count is 33 vs 25 threshold strictly because 15 of the edited files are 1–5 line mechanical lockstep registrations/count pins forced by existing CI parity guards for 1 Inngest cron + 1 cron monitor, plus 3 minimal `quiet?: boolean` guards on shared helpers; the core functional diff stays under 800 lines across the two tightly coupled Wave 3B PR 4 issues `#14379` + `#14378` requested in one PR — splitting would double the `apply-sentry-infra.yml` cycle without reducing coupling).

## Acceptance Criteria

### Functional Requirements

- [ ] **FR-1 (#14379 alerts declared):** `apps/web-platform/infra/sentry/issue-alerts.tf` declares `sentry_alert.repo_setup_caller_write_indeterminate` (`frequency_minutes = 58`, `trigger_conditions = []`, `feature in "repo-setup,repo-install,repo-detect"`, `op eq "caller-write-indeterminate"`) and `sentry_alert.repo_create_caller_create_indeterminate` (`frequency_minutes = 59`, `trigger_conditions = []`, `feature eq "repo-create"`, `op eq "caller-create-indeterminate"`), both with `enabled = true`, `email:issue_owners:ActiveMembers`, `web_platform` issue-stream monitor, and `lifecycle { ignore_changes = [environment] }`.
- [ ] **FR-2 (#14379 projection & op-contract pin):** `apps/web-platform/server/repo-connect-responses.ts` exports `INDETERMINATE_REPORT` (`as const satisfies ...`) and routes `decideInstallationWriteForWorkspace`'s `isCoveredProbeFault` emit through `reportRepoAccessIndeterminate` with narrowed `feature: "repo-install" | "repo-detect"`; `apps/web-platform/infra/sentry/alert-reference.json` matches the Terraform projection; `apps/web-platform/infra/sentry/README.md` states `74` `sentry_alert` rules (`72` fully TF-owned, `71 of the 73`); and `apps/web-platform/test/sentry-repo-indeterminate-alert-op-contract.test.ts` pins both rules + negative mutation controls + non-canonical reordered must-PASS control.
- [ ] **FR-3 (#14378 Part 1 shared read-only core & quiet helpers):** `apps/web-platform/server/repo-binding-recheck.ts` provides pure, structurally-typed service-injected read-only binding re-verification (zero `createServiceClient`/`getServiceClient` tokens anywhere in the file, paginated `selectMembers`, bounded `selectBindings`, `role === "owner"` solo check, `concurrency`, `budgetMs` with clamped `AbortSignal`, `empty-selection` status, per-binding try/catch, `quiet: true` passed to `checkBindingAuthority` → `resolveGithubLoginForUser` / `resolveMembershipInstallationIdsDetailed` / `findRepoInstallation` / `checkCallerRepoWriteAccess`); `apps/web-platform/scripts/recheck-repo-bindings.ts` delegates to it with `concurrency: 1`, unbounded budget, and zero CLI behavioral regression.
- [ ] **FR-4 (#14378 Part 1 portable Inngest cron — counts-only, zero tenant writes):** `apps/web-platform/server/inngest/functions/cron-repo-binding-recheck.ts` uses static top-level `createServiceClient`, runs daily (`11 7 * * *`) + manual trigger, executes select + recheck inside one `step.run` catching all throws and returning ONLY `{ status, total, pass, fail, indeterminate }`, logs ONE counts-only WARN marker (`repo_binding_recheck_summary` incl. `trigger` & `event_id` in fail-open `try/catch`, zero per-binding lines, zero IDs/URLs/logins, `ctx.logger` unused), emits counts-only `reportSilentFallback(null, ...)` with distinct static messages + stable fingerprints on `status !== "ok"` / `fail > 0` / `indeterminate > 0`, posts `postSentryHeartbeat(ok: summary.status === "ok")`, returns `{ ok: summary.status === "ok", ...summary }` for `RunLogMiddleware`, and is registered in lockstep across `route.ts`, `cron-manifest.ts`, `routine-metadata.ts`, `execution-placement.ts`, `.service-role-allowlist`, `function-registry-count.test.ts`, `github-app-kind-isolation.test.ts` (BOTH `server/repo-binding-recheck.ts` and `cron-repo-binding-recheck.ts`), `cron-safe-commit-parity.test.ts`, and `cron-shared.test.ts`.
- [ ] **FR-5 (#14378 Part 1 liveness monitor & hardened zero-write AST proof):** `apps/web-platform/infra/sentry/cron-monitors.tf` declares `sentry_cron_monitor.cron_repo_binding_recheck`, `cron-monitor-alerts.tf` lists it in `cron_monitor_alert_unrouted` citing `#14378`, all count ledgers (`README.md`, `sentry-monitors-audit.sh`, `model.c4`, `model.likec4.json`, `expenses.md`) match `32` monitors / `15` webapp monitors, and `apps/web-platform/test/recheck-repo-bindings.test.ts` Guard 1 scans the script, shared core, cron, and reachable helpers with widened deny-list + default-only `pino` allowlist + passing mutation rows.
- [ ] **FR-6 (#14378 Part 2 verified solo-owner reconnect notification):** `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts` verifies solo ownership against `workspace_members` (chunked `<= 100`, paginated, strictly 1 row with `user_id === workspaceId` and `role === "owner"`), and notifies the solo owner via `notifyInboxItem` (`workspaceId: f.workspaceId`, `userId: f.workspaceId`, `source: "system"`, `severity: "action_required"`, `title: "Reconnect GitHub in Settings so Soleur can keep your project up to date."`, `sourceRef: { path: "/dashboard/settings#project" }`, `deepLinkPath: "/dashboard/settings#project"`, `dedupKey: "repo-reconnect:<YYYY-MM>"`) ONLY when verified solo and `decision.reason` is in `{"owner-login-unresolved", "owner-lacks-repo-write", "needs-reauth", "malformed-repo-url"}`.
- [ ] **FR-7 (Hold, exclusion & pseudonymization enforcement):** `cron-workspace-sync-health.ts` NEVER calls `notifyInboxItem` for `"installation-not-bound"` (`#14580` / Gate-A hold), `"team-workspace-never-auto-detect"` (including demoted/multi-member N2 workspaces), `"transient"`, or `"reconciled"` outcomes; `apps/web-platform/server/notifications.ts` hashes `workspaceId` → `workspaceIdHash` at all 5 `reportSilentFallback` sites (CLO HC-3) and tightens `isSafeRelativePath` + `buildInboxDeepLink` (`lib/inbox-severity.ts`) against `/\` and control characters; zero files belonging to external holds (`#14580`, `#14380`, Gate A DPA / `P-4`, `docs/legal/*`) are modified.

### Non-Functional Requirements

- [ ] **NFR-001 / NFR-003 (Logging & Service Monitoring):** Structured counts-only WARN log (`trigger` + `event_id`) reaches Better Stack via Vector; Sentry cron check-in + issue alerts cover both failure and liveness paths without SSH.
- [ ] **Security & Privacy (GDPR Art. 5(1)(c), Art. 32, Recital 26):** Zero repo URLs, GitHub logins, email addresses, or unhashed workspace/user IDs in `cron-repo-binding-recheck` step outputs, logs, or Sentry events, or in solo-owner reconnect push/email titles (`quiet: true` suppresses per-binding helper emits).
- [ ] **TypeScript / Next.js Quality (`soleur:typescript-node`, `soleur:nextjs-react`):** Zero `any`, `readonly` data shapes, exhaustive `never` checks on discriminated unions, `import type` for type-only imports, `tsc --noEmit` and `eslint .` clean.

### Quality Gates

- [ ] All unit, contract, and drift-guard suites pass (`vitest run` on affected suites + `sentry-monitors-audit.test.sh` + `service-role-allowlist-gate.sh` + `c4-count-parity.test.sh` + `test-sentry-alert-adoption-guards.sh` + `lint-guard-contract.py`).
- [ ] `soleur:review` (including `user-impact-reviewer`) completes with zero unresolved P1/P2 findings.

## Domain Review

**Domains relevant:** Engineering, Legal, Operations, Product

### Engineering (CTO)

**Status:** reviewed
**Assessment:** CTO ruled on all technical forks (2026-12-25, recorded in `decision-challenges.md` T1–T4): (T1) `trigger_conditions = []` with unique `frequency_minutes = 58/59`, 3-feature `in` filter for `caller-write-indeterminate`, and source-derived op-contract test; (T2) dedicated `portable` Inngest cron `cron-repo-binding-recheck` over a shared pure read-only leaf `server/repo-binding-recheck.ts` with extended Guard 1 AST zero-write scan, single counts-only `step.run`, WARN marker, counts-only Sentry events, and two-PR `sentry_cron_monitor`; (T3) `notifyInboxItem` (`source: "system"`, `severity: "action_required"`, `repo-reconnect:${YYYY-MM}` dedup, 4 owner-actionable solo skip reasons only, excluding `installation-not-bound`); (T4) `brand_survival_threshold: single-user incident`.

### Legal (CLO + Advisory `soleur:gdpr-gate`)

**Status:** reviewed (CONDITIONAL PASS — all 5 hard constraints HC-1..HC-5 and Guards A–D encoded in plan)
**Assessment:** Covered by existing Art. 6(1)(f)/(b) + PA-5 Art. 6(1)(a) + mig 122 `inbox_item` (DSAR Art. 15 allowlisted, Art. 17 `ON DELETE CASCADE`); zero new sub-processors, zero `docs/legal/*` edits, zero `TC_VERSION` bump required at dogfood posture. `#14380` H1/H2, `#14580`, Gate A DPA / `P-4` (`#14422`), and Anthropic ZDR remain untouched. Advisory `soleur:gdpr-gate` (draft heuristic, not legal advice): **0 Critical, 3 Medium/Important** (`Art-32-Pseudonymization` raw `workspaceId` on solo `notifyInboxItem` errors → fixed via HC-3 `workspaceIdHash` at all 5 sites; `GDPR-Chapter-V` pre-existing `GitHub Inc` PENDING hold → preserved; `Art-5c-Minimization` static title + per-binding try/catch + `quiet: true` → enforced via HC-1/HC-2/HC-5), **1 Low** (`GDPR-Art-5e` un-acted `action_required` retention → mitigated by monthly `dedup_key` + Inbox "Mark done" action), **3 Clear**.

### Operations (Terraform / IaC Architect)

**Status:** reviewed
**Assessment:** Verified `jianyuan/sentry = "0.15.7"`, `sentry-alert-projection.jq` compatibility with `match = "in"` and `trigger_conditions = []`, Guard 5 pass, zero `[ack-destroy]` required, zero-downtime `apply-sentry-infra.yml` push-to-main path, ~24 workflows headroom under the 100-workflow pagination cap, and $0.78/mo PAYG cron-monitor seat delta ($23.40 → $24.18/mo, ~$50.82/mo headroom under $75 PAYG cap; `expenses.md` updated).

### Product/UX Gate

**Tier:** advisory
**Decision:** auto-accepted (pipeline) — CPO reviewed and provided conditional sign-off
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none (`soleur:product:design:ux-design-lead` not applicable — zero new UI pages, components, or email markup per `ui-surface-terms.md`)
**Pencil available:** N/A (no UI surface)

#### Findings

- CPO classified UI surface as `ADVISORY` (copy only on existing `InboxItemRow` + `sendInboxItemEmailNotification`), supplied brand-guide General-register static copy (`"Reconnect GitHub in Settings so Soleur can keep your project up to date."`, 72 chars, PII-free, zero jargon), and identified `/dashboard/settings#project` (matching `#14429`) so mobile founders land directly on `<section id="project">` instead of 4 sections above.
- CPO noted preference for `severity: "attention"` to avoid a lingering red NEEDS YOU badge after reconnecting, while explicitly permitting `severity: "action_required"` when engineering requires `mustNotFailSilently` partial-push email fallback (CTO ruled `action_required` in T3; UX caveat documented).
- CPO sign-off conditions (counts-only Part 1, 100% static PII-free title, verified solo-owner-only targeting, and suppressing `installation-not-bound` / `transient` / `team-workspace-never-auto-detect`) are all encoded in FR-4, FR-6, and FR-7.

## Test Scenarios

### Acceptance Tests (RED phase targets)

1. **`unit` — #14379 Op-contract parity (`test/sentry-repo-indeterminate-alert-op-contract.test.ts`):**
   - Given `INDETERMINATE_REPORT` in `server/repo-connect-responses.ts` and `infra/sentry/issue-alerts.tf`, when the contract suite parses both rules, then `repo_setup_caller_write_indeterminate` (`frequency_minutes = 58`) matches `feature in "repo-setup,repo-install,repo-detect"` AND `op eq "caller-write-indeterminate"`, `repo_create_caller_create_indeterminate` (`frequency_minutes = 59`) matches `feature eq "repo-create"` AND `op eq "caller-create-indeterminate"`, both have `trigger_conditions = []`, `ActiveMembers`, unique root-wide frequencies, and exact parity with `alert-reference.json`.
   - Given Guard 2 mutation fixtures (missing feature, empty HCL, duplicate frequency, lifecycle-only triggers, `NoOne` fallthrough), when validated, then every negative mutation fails and a non-canonical rule with reordered conditions AND reordered `in` feature list passes.
2. **`unit` — #14378 Part 1 AST Zero-Write Guard (`test/recheck-repo-bindings.test.ts`):**
   - Given `scripts/recheck-repo-bindings.ts`, `server/repo-binding-recheck.ts`, `server/inngest/functions/cron-repo-binding-recheck.ts`, `server/github-login.ts`, and `server/reachable-installations.ts`, when the AST scanner runs, then zero violations are reported, and every mutation row (DB `.update()`, missing file / empty source, second disallowed import, `inngest.send(...)`, `new Function(...)`, `createRepo` import, `pino.destination(...)`, reflective/element-access write) drives the guard RED while a comment/literal containing `"update"`/`"delete"` passes.
3. **`unit` — #14378 Part 1 Cron counts-only, carrier & isolation (`test/server/inngest/cron-repo-binding-recheck.test.ts`):**
   - Given 3 bindings (1 PASS, 1 FAIL `no-write`, 1 INDETERMINATE `lookup`) and mocked `checkAppAuth` / `createServiceClient` / `checkBindingAuthority`, when `cronRepoBindingRecheckHandler` runs, then:
     - `step.run("recheck-repo-bindings")` returns strictly `{ status: "ok", total: 3, pass: 1, fail: 1, indeterminate: 1 }` and handler returns `{ ok: true, status: "ok", total: 3, pass: 1, fail: 1, indeterminate: 1 }` with zero workspace IDs, user IDs, logins, or repo URLs.
     - Module pino WARN emits exactly one JSON line at `level === 40` (no top-level `message`, `ctx.logger` unused) with `repo_binding_recheck_summary status=ok total=3 pass=1 fail=1 indeterminate=1 trigger=... event_id=...` and zero per-binding lines / repo URLs / logins / IDs.
     - `reportSilentFallback` is called with `null` first arg, explicit static messages, numeric counts only, and fingerprints `["repo-binding-recheck", "bindings-failed"]` / `["repo-binding-recheck", "bindings-indeterminate"]`.
     - `postSentryHeartbeat` is called with `{ ok: true, sentryMonitorSlug: "cron-repo-binding-recheck" }`.
4. **`unit` — #14378 Part 1 Cron blind, empty, budget, throw, pagination & live-helper silence (`test/server/inngest/cron-repo-binding-recheck.test.ts`):**
   - Given `checkAppAuth("customer")` returns `false` or throws, OR `selectBindings` returns Supabase `{ error }` or throws, OR `total === 0` (`"empty-selection"`), OR `budgetMs` expires mid-run (`"budget-exceeded"`), when `cronRepoBindingRecheckHandler` runs, then Step 1 catches cleanly without throwing, `reportSilentFallback(null, { feature: "repo-binding-recheck", op: "recheck-failed", tags: { reason }, fingerprint: ["repo-binding-recheck", "recheck-failed", reason] })` fires, `postSentryHeartbeat` is called with `ok: false`, handler returns `ok: false`, and on `budget-exceeded`, `pass + fail + indeterminate === total`.
   - Given a per-binding exception whose Error message contains a synthetic `https://github.com/org/repo` URL and login, when `runRepoBindingRecheck` runs, then it catches it as `INDETERMINATE exception` and zero URLs/logins appear in return value, logs, or Sentry calls.
   - Given real `checkBindingAuthority` called with `quiet: true` hitting DB/GoTrue/GitHub faults (mocking only `service` + `fetch`), then zero per-binding `logger`/`reportSilentFallback` emits occur.
   - Given a multi-page `selectMembers` chunk (>1000 rows) and a single non-owner `workspace_members` row (`role: "member"`), `selectMembers` fetches all pages and `bindingOwners` returns `[]` (`FAIL no-owner`).
5. **`unit` — #14378 Part 2 Verified solo-owner reconnect notification (`test/server/inngest/cron-workspace-sync-health.test.ts`):**
   - Given a verified solo workspace (1 `workspace_members` row with `user_id === wsId` and `role === "owner"`) skipped in arm-1 for each actionable reason (`owner-login-unresolved`, `owner-lacks-repo-write`, `needs-reauth`, `malformed-repo-url`), when `cronWorkspaceSyncHealthHandler` runs, then `notifyInboxItem` is called once with `{ workspaceId: wsId, userId: wsId, severity: "action_required", source: "system", title: "Reconnect GitHub in Settings so Soleur can keep your project up to date.", sourceRef: { path: "/dashboard/settings#project" }, deepLinkPath: "/dashboard/settings#project", dedupKey: "repo-reconnect:<YYYY-MM>" }`, AND the existing `ready-null-installation` Sentry event still fires unchanged.
6. **`unit` — #14378 Part 2 Exclusion, demoted-member & safety paths (`test/server/inngest/cron-workspace-sync-health.test.ts`):**
   - Given: (a) a solo workspace skipped with `installation-not-bound` (from `decideArm1Reconcile` or `InstallationNotBoundError` thrown by `writeRepoColsToWorkspace`), (b) an N2 workspace (`workspaces.id === userA.id`) that has a second member OR where `userA` has `role === "member"` (transferred ownership), (c) a team workspace (`!isSolo`, `team-workspace-never-auto-detect`), (d) a `transient` outcome (`identity-unavailable` / `lookup`), or (e) a `reconciled` outcome, when `cronWorkspaceSyncHealthHandler` runs, then `notifyInboxItem` is NOT called.
7. **`unit` — CLO HC-3 `workspaceIdHash` & path hardening (`test/notifications.test.ts`):**
   - Given `notifyInboxItem` encounters a Supabase insert `{ error }` (non-23505), outer throw, or invalid `deepLinkPath` (including `/\evil.com` and control chars), when `reportSilentFallback` is called, then `extra` contains `workspaceIdHash` (output of `hashUserIdValue`) and does NOT contain raw `workspaceId`.

### Regression & Integration Drift-Guard Verification (for `soleur:qa`)

- **`integration` — TypeScript + ESLint:** `cd apps/web-platform && NODE_OPTIONS=--max-old-space-size=8192 npm run typecheck && npm run lint` → exits 0.
- **`integration` — Affected Vitest suites:** `cd apps/web-platform && npx vitest run test/sentry-repo-indeterminate-alert-op-contract.test.ts test/sentry-git-data-pin-fault-alert-op-contract.test.ts test/sentry-workspace-sync-health-alert-op-contract.test.ts test/recheck-repo-bindings.test.ts test/notifications.test.ts test/server/inngest/cron-repo-binding-recheck.test.ts test/server/inngest/cron-workspace-sync-health.test.ts test/server/inngest/function-registry-count.test.ts test/server/inngest/routine-metadata-parity.test.ts test/server/inngest/execution-placement.test.ts test/server/inngest/sentry-monitor-iac-parity.test.ts test/server/inngest/sentry-cron-monitor-routing-parity.test.ts test/server/inngest/cron-containment-classify.test.ts test/server/inngest/cron-safe-commit-parity.test.ts test/server/inngest/cron-shared.test.ts test/github-app-kind-isolation.test.ts test/lib/inngest/manual-trigger-allowlist.test.ts test/c4-code-syntax.test.ts test/c4-render.test.ts` → all pass.
- **`integration` — Shell & Projection Gates:**
  - `bash apps/web-platform/scripts/sentry-monitors-audit.test.sh` → exits 0 (T25 counts `74` alerts / `32` monitors pass).
  - `bash apps/web-platform/scripts/service-role-allowlist-gate.sh` → exits 0.
  - `bash plugins/soleur/test/c4-count-parity.test.sh` → exits 0 (C4=32, C6=15, C9=15).
  - `bash tests/scripts/test-sentry-alert-adoption-guards.sh` → exits 0.
  - `jq -S --arg side reference -f tests/scripts/lib/sentry-alert-projection.jq apps/web-platform/infra/sentry/alert-reference.json > /dev/null` → exits 0.
  - `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-25-feat-repo-binding-recheck-and-indeterminate-alerts-plan.md` → exits 0.

## Dependencies & Risks

- **Two-PR monitor routing follow-up:** `sentry_cron_monitor.cron_repo_binding_recheck` ships in `cron_monitor_alert_unrouted` in PR 1 (mandatory per `sentry-alert-projection.jq` unknown-detector floor). After PR 1 merges and `apply-sentry-infra.yml` creates the live monitor, a tiny PR 2 must move `cron_repo_binding_recheck` into `sentry_alert.cron_monitor_failure.monitor_ids` and regenerate `alert-reference.json`.
- **Frequency collision on rebase:** `frequency_minutes = 58` and `59` are verified free on `origin/main` as of 2026-12-25; re-verify after any merge of `origin/main` before shipping.
- **Same-month re-breakage dedup window (CTO T3 dissent):** `repo-reconnect:${YYYY-MM}` suppresses a second reconnect email if a solo owner fixes and re-breaks their binding within the same UTC calendar month; accepted residual (arm-1's Sentry signal and Settings `<ReconnectNotice />` remain active).
- **Sentry 100-workflow pagination ceiling:** At 74 managed rules (~76 live workflows), ~24 slots of headroom remain before `scripts/sentry-alert-live-fidelity.sh` needs cursor pagination.
- **External holds preserved:** `#14580`, `#14380`, Anthropic ZDR (< 2026-12-28), and Gate A DPA / `P-4` remain independently tracked and untouched.

## References & Research

- Issues: #14379, #14378, #13980, #14353 (merged 2026-12-18), #13563, #14580, #14380
- Key files: `apps/web-platform/infra/sentry/issue-alerts.tf`, `apps/web-platform/infra/sentry/cron-monitors.tf`, `apps/web-platform/infra/sentry/cron-monitor-alerts.tf`, `apps/web-platform/server/repo-connect-responses.ts`, `apps/web-platform/scripts/recheck-repo-bindings.ts`, `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts`, `apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts`, `apps/web-platform/server/notifications.ts`, `apps/web-platform/test/recheck-repo-bindings.test.ts`
- ADRs: `ADR-031`, `ADR-033`, `ADR-044`, `ADR-085`, `ADR-243`
- Spec & Decisions: `knowledge-base/project/specs/feat-one-shot-14379-14378-repo-binding-recheck-alerts/tasks.md`, `knowledge-base/project/specs/feat-one-shot-14379-14378-repo-binding-recheck-alerts/decision-challenges.md`
