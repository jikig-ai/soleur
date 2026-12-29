# Tasks — Wave 3B PR 4 (#14379 + #14378, Ref #13980)

Plan: `knowledge-base/project/plans/2026-12-25-feat-repo-binding-recheck-and-indeterminate-alerts-plan.md`
Branch: `feat-one-shot-14379-14378-repo-binding-recheck-alerts`

## Phase 1: #14379 — Sentry Issue-Alert Rules & Op-Contract Guard

- [x] **T1.1** Export `INDETERMINATE_REPORT` (`as const satisfies ...`) and narrow `decideInstallationWriteForWorkspace`'s `feature` parameter to `"repo-install" | "repo-detect"`, routing its `isCoveredProbeFault` emit through `reportRepoAccessIndeterminate` in `apps/web-platform/server/repo-connect-responses.ts`.
- [x] **T1.2** Add `sentry_alert.repo_setup_caller_write_indeterminate` (`frequency_minutes = 58`, `trigger_conditions = []`, `feature in "repo-setup,repo-install,repo-detect"`, `op eq "caller-write-indeterminate"`) and `sentry_alert.repo_create_caller_create_indeterminate` (`frequency_minutes = 59`, `trigger_conditions = []`, `feature eq "repo-create"`, `op eq "caller-create-indeterminate"`) to `apps/web-platform/infra/sentry/issue-alerts.tf` and update its header rule counts (`71 -> 73`, `72 -> 74`).
- [x] **T1.3** Add canonical projected entries for both alerts to `apps/web-platform/infra/sentry/alert-reference.json` and verify via `jq -S --arg side reference -f tests/scripts/lib/sentry-alert-projection.jq apps/web-platform/infra/sentry/alert-reference.json`.
- [x] **T1.4** Update `apps/web-platform/infra/sentry/README.md` rule count (`72 -> 74`, `70 -> 72`, `69 of the 71 -> 71 of the 73`) and document the two indeterminate rules.
- [x] **T1.5** Write `apps/web-platform/test/sentry-repo-indeterminate-alert-op-contract.test.ts` (Guard 2: source-derived `INDETERMINATE_REPORT` parity, Guard 5 empty triggers, root-wide unique frequencies, `ActiveMembers` email route, `alert-reference.json` mirror, negative mutation rows + reordered non-canonical must-PASS row verified with normalized `in` values & `groupAdmits`).

## Phase 2: #14378 Part 1 — Quiet Shared Helpers, Read-Only Recheck Leaf, Portable Inngest Cron & Monitor Ledgers

- [x] **T2.1** Thread optional `quiet?: boolean` (default `false`) through `checkBindingAuthority` / `resolveMembershipInstallationIdsDetailed` (`apps/web-platform/server/reachable-installations.ts`), `resolveGithubLoginForUser` (`apps/web-platform/server/github-login.ts`), and `findRepoInstallation` / `checkCallerRepoWriteAccess` (`apps/web-platform/server/github-app.ts`).
- [x] **T2.2** Create `apps/web-platform/server/repo-binding-recheck.ts` with pure, structurally-typed service-injected read-only re-verification (ZERO occurrences of `createServiceClient`/`getServiceClient` in code or comments; paginated `selectMembers`; bounded `selectBindings`; `role === "owner"` solo check in `bindingOwners`; `concurrency`; `budgetMs` with clamped `AbortSignal`; `empty-selection` status; `quiet: true` pass-through; per-binding try/catch; minimal exports `runRepoBindingRecheck`, `bindingOwners`, `checkBinding`, `FailClass`, `BindingVerdict`, `RecheckCoreDeps`, `RecheckRunResult`).
- [x] **T2.3** Refactor `apps/web-platform/scripts/recheck-repo-bindings.ts` to delegate to `server/repo-binding-recheck.ts` (`concurrency: 1`, unbounded budget, no `export ... from` re-exports, keeping `checkAppAuth("customer")` in `defaultDeps`) while preserving exact CLI flags, exit codes, stdout summary, and `--detail-out` behavior.
- [x] **T2.4** Create `apps/web-platform/server/inngest/functions/cron-repo-binding-recheck.ts` (static top-level `createServiceClient` import, `id: "cron-repo-binding-recheck"`, `11 7 * * *` + `cron/repo-binding-recheck.manual-trigger`, `retries: 1`, concurrency `[fn: 1, cron-platform: 1]`, single `step.run("recheck-repo-bindings")` catching all throws and returning counts-only `{ status, total, pass, fail, indeterminate }`, dedicated module-scope pino WARN `repo_binding_recheck_summary` with `trigger` + `event_id` in fail-open `try/catch`, counts-only `reportSilentFallback(null, ...)` with explicit static messages + stable fingerprints on `status !== "ok"` / `fail > 0` / `indeterminate > 0`, `postSentryHeartbeat(ok: summary.status === "ok")`, `{ ok: summary.status === "ok", ...summary }` return for `RunLogMiddleware`).
- [x] **T2.5** Register `cron-repo-binding-recheck` in lockstep:
  - `apps/web-platform/app/api/inngest/route.ts`
  - `apps/web-platform/server/inngest/cron-manifest.ts` (`EXPECTED_CRON_FUNCTIONS`)
  - `apps/web-platform/server/inngest/routine-metadata.ts` (`ROUTINE_METADATA`)
  - `apps/web-platform/server/inngest/execution-placement.ts` (`placement: "portable"`)
  - `apps/web-platform/.service-role-allowlist` (only `cron-repo-binding-recheck.ts`)
  - `apps/web-platform/test/server/inngest/function-registry-count.test.ts` (`76 -> 77`)
  - `apps/web-platform/test/github-app-kind-isolation.test.ts` (`CUSTOMER_FILES`: BOTH `server/repo-binding-recheck.ts` and `cron-repo-binding-recheck.ts`)
  - `apps/web-platform/test/server/inngest/cron-safe-commit-parity.test.ts` (`READ_ONLY_PROBES`)
  - `apps/web-platform/test/server/inngest/cron-shared.test.ts`
- [x] **T2.6** Add `sentry_cron_monitor.cron_repo_binding_recheck` in `apps/web-platform/infra/sentry/cron-monitors.tf` and `cron_repo_binding_recheck = "route after first apply (#14378)"` in `apps/web-platform/infra/sentry/cron-monitor-alerts.tf` (`local.cron_monitor_alert_unrouted`).
- [x] **T2.7** Update the 5 cron-monitor ledgers: `apps/web-platform/infra/sentry/README.md` (`31 -> 32` at both sites), `apps/web-platform/scripts/sentry-monitors-audit.sh` (`32` addendum), `knowledge-base/engineering/architecture/diagrams/model.c4` (C4 `31 -> 32`, C6 `14 -> 15`, C9 `14 -> 15`) + run `bash scripts/regenerate-c4-model.sh` (`model.likec4.json`), and `knowledge-base/operations/expenses.md` (+$0.78/mo PAYG note).
- [x] **T2.8** Extend and harden Guard 1 in `apps/web-platform/test/recheck-repo-bindings.test.ts` (scan script, shared core, cron, and reachable helpers; default-only `pino` allowlist; widened deny-list incl. `eval`/`Function`/`globalThis`/`send`/auth-storage writes; exact `./_cron-shared` allowlist; all mutation rows passing).
- [x] **T2.9** Write `apps/web-platform/test/server/inngest/cron-repo-binding-recheck.test.ts` covering PASS/FAIL/INDETERMINATE counts-only return, `RunLogMiddleware` `ok` field, pino WARN carrier (`level === 40`, `trigger`, `event_id`, `ctx.logger` unused), fingerprinted Sentry counts-only events, `app-auth-failed` / `select-failed` / `empty-selection` / `budget-exceeded` (`ok: false` heartbeat), Step 1 throw catch, per-binding exception redaction, multi-page `selectMembers`, non-owner single-row `bindingOwners`, and real-helper `quiet: true` silence test.

## Phase 3: #14378 Part 2 — Verified Solo-Owner Reconnect Notification & Pseudonymization Hardening

- [x] **T3.1** Update `apps/web-platform/server/notifications.ts` to import `hashUserIdValue`, hash all 5 raw `workspaceId` `reportSilentFallback` sites (`dispatchToRecipients` L919, `notifyInboxItem` L984/L1017/L1044, `dispatchInboxPush` L1106) to `workspaceIdHash` (CLO HC-3), and tighten `isSafeRelativePath` + `buildInboxDeepLink` (`apps/web-platform/lib/inbox-severity.ts`) against `/\` and control characters.
- [x] **T3.2** Update `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts`: upgrade `scan-arm1-owners` to chunked/paginated `workspace_members` solo-owner verification (`length === 1 && user_id === workspaceId && role === "owner"`), export `SOLO_OWNER_RECONNECT_TITLE`, `SOLO_OWNER_RECONNECT_PATH` (`/dashboard/settings#project`), `shouldNotifySoloOwnerOnArm1Skip` (exhaustive `switch`, ONLY the 4 owner-actionable solo skip reasons), `soloReconnectDedupKey` (`repo-reconnect:${YYYY-MM}`), and invoke `notifyInboxItem` inside `reconcile-${f.workspaceId}`.
- [x] **T3.3** Update `apps/web-platform/test/server/inngest/cron-workspace-sync-health.test.ts` (mock `@/server/notifications`, update `serviceFrom` mock for `workspace_members`, test all 4 actionable solo skip reasons and non-calls for `installation-not-bound`, `InstallationNotBoundError`, demoted/multi-member N2 workspace, team skip, transient, and reconciled) and add HC-3 `workspaceIdHash` + `/\` path assertions in `apps/web-platform/test/notifications.test.ts`.

## Phase 4: Verification & Drift Guards

- [x] **T4.1** Run `NODE_OPTIONS=--max-old-space-size=8192 npm run typecheck` and `npm run lint` in `apps/web-platform`.
- [x] **T4.2** Run all affected Vitest suites and shell guards (`sentry-monitors-audit.test.sh`, `service-role-allowlist-gate.sh`, `c4-count-parity.test.sh`, `test-sentry-alert-adoption-guards.sh`, `sentry-alert-projection.jq` reference check).
- [x] **T4.3** Verify zero modifications to external-hold artifacts (`#14580`, `#14380`, `gate-a-binding-records.json`, `docs/legal/*`, `article-30*.md`).
