---
title: "feat(web-platform): harden quiet-window freeze, session admission, and lease census (web1-freeze-admission-prerequisite)"
type: feat
date: 2026-12-22
slug: feat-web1-freeze-admission-prerequisite
branch: feat-one-shot-14081-web1-freeze-admission-prerequisite
issue: 14081
refs: [14081, 14414, 8211, 5274, 12910]
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Plan: `web1-freeze-admission-prerequisite` (Ref #14081)

## Enhancement Summary

**Deepened on:** 2026-12-22
**Inputs consolidated:** Operator-approved planning record in draft PR #14414 (`2026-12-19-feat-web1-immutable-replacement-plan.md`, CTO conflict rulings 1–12 & follow-up items 1–9, 2026-12-22 operator authorization of non-destructive prerequisite vehicles), full worktree codebase parity & attack-surface audit across `apps/web-platform`, `scripts/`, `tests/`, and `plugins/`, and five new CTO technical rulings (T1–T5, 2026-12-22) settling every implementation fork with zero operator technical questions.

**Key discoveries folded into this plan:**
1. **89-suite unit-test isolation (`setup-node.ts`):** `apps/web-platform/test/setup-node.ts` deletes `FLAGSMITH_ENVIRONMENT_KEY` globally so unit suites never dial Flagsmith. Keeping runtime code 100% pure fail-closed (zero `NODE_ENV` bypass) while adding a partial mock of `readNewAgentSessionsPausedDetailed` in `test/setup-node.ts` (mirroring its existing `@/server/host-git` precedent) prevents 89 unrelated suites from regressing while quiet-window/flag suites exercise the real fail-closed reader via `vi.unmock` / `vi.importActual`.
2. **Exact `REPORTER_RE` fail-closed parity across 6 downstream consumers:** Six non-app files (`scripts/followthroughs/git-data-replication-signal.sh` + `.test.sh`, `.github/workflows/git-data-cutover.yml`, `apps/web-platform/infra/git-data-cutover-access.test.sh`, `scripts/jump-flip-preflight.sh`, `scripts/lint-betterstack-emitter-read.sh`) pin `REPORTER_RE` (`agent_sessions_live=[0-9]+ ... new_sessions_paused=[01] ...`). Keeping `REPORTER_RE` unchanged while emitting literal `unknown` tokens for invalid/thrown counts or `status: "unknown"` flag reads deliberately makes `REPORTER_RE` reject degraded lines so downstream readers classify the host as `READ_UNCLEAN` (exit 2) rather than false-0 `NO_SESSIONS` or false-authoritative `new_sessions_paused=1`.
3. **7 `info`-level refusal/skip log sites & 2 `mockLogInfo` test assertions:** Vector's `app_container_warn_filter` (`apps/web-platform/infra/vector.toml`) drops pino `level < 40`. All 7 quiet-window refusal/skip log sites must be promoted to `warn` (`level >= 40`), and `test/quiet-window-http.test.ts` + `test/cc-dispatcher-quiet-window.test.ts` updated from `mockLogInfo` to `mockLogWarn`.
4. **Structural wiring pins & baseline probes:** `test/quiet-window-wiring.test.ts` pins per-file `newAgentSessionsRefused(` call counts and zero raw `userId`/`conversationId` in reporter/breadcrumb payloads; `test/host-identity-boot-wiring.test.ts` pins exact zero-arg `const boot = hostIdentityBootReport()` in `server/index.ts`; and `plugins/soleur/test/preflight-discoverability-test.test.ts` pins `BASELINE_DECLARED_PROBES = 125` (requiring a `125 -> 126` bump with provenance comment in the implementation PR because this plan declares a credentialed Better Stack probe).

## Overview

This plan implements **Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081)** — the standalone, non-destructive application prerequisite authorized by the operator on 2026-12-22 in draft PR #14414. Its exact merge SHA feeds the future web-1 immutable replacement identity tuple.

**Strict scope boundary:**
- Application TypeScript code and unit/integration/parity tests under `apps/web-platform/` (plus the single metadata probe-count bump in `plugins/soleur/test/preflight-discoverability-test.test.ts`).
- **NO** infrastructure, Terraform, cloud-init, GitHub Actions workflow, legal-document, canonical encryption-ledger, or alert-SQL edits.
- **NO** cloud or production mutations.
- **NEVER** auto-close `#14081` — every commit, plan, spec, and PR body uses `Ref #14081` only.

## Research Insights

### Premise Validation

- **Issue & PR state (verified 2026-12-22):** `#14081` is `OPEN` (`closedByPullRequestsReferences: []`); draft PR `#14414` (`WIP: plan immutable web-1 replacement prerequisite (Ref #14081)`) is `OPEN`.
- **Collision pre-check (`collision-precheck.sh 14081`):** Returned exit 10 listing PRs `#14408` (later listener/records vehicle, currently semantic-rebase HOLD), `#14414` (Vehicle #2 planning draft), `#14397` (separate jump-holder vehicle touching `tunnel.tf`), and `#14565` (this branch's own empty draft PR `WIP: feat-one-shot-14081-web1-freeze-admission-prerequisite`). Zero conflicting open PRs touch Vehicle #3's application TypeScript files.
- **Brainstorms:** No brainstorm document in `knowledge-base/project/brainstorms/` from the last 14 days matches Vehicle #3; PR #14414's operator-approved planning record and `decision-challenges.md` carry the governing requirements.
- **ADR corpus checked:** `ADR-038-feature-flags-flagsmith.md`, `ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`, `ADR-108-anthropic-cost-attribution-markers.md`, `ADR-148-web-host-replacement-is-a-distinct-gated-dispatch.md`, `ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`, and `ADR-346-private-network-tls-termination-for-deploy-webhook.md`. No proposed mechanism contradicts any ADR's rejected alternatives; Vehicle #3 closes fail-open holes identified against ADR-068 and ADR-108.
- **Institutional learnings applied:**
  - `2026-10-30-the-plan-said-the-audit-line-reaches-better-stack-and-the-shipper-drops-info.md` — every log line named as an off-box signal must be pino `warn` (`level >= 40`) to clear `app_container_warn_filter`.
  - `2026-10-31-a-log-level-that-never-ships-and-a-guard-keyed-on-the-narrower-predicate.md` — pin emitted log levels in tests, not just message strings.
  - `best-practices/2026-12-08-in-flight-startup-barrier-and-tool-orphan-latch-lifecycle.md` — keep `hasWarmCcQuery` distinct from `hasActiveCcQuery` so cold starts are never misclassified as warm turns during a quiet window.

### Property List

- **P1 — Authoritative-only pause admission:** Quiet-window admission never allows a new session on missing Flagsmith client (`no-client`), env-mirror fallback (`fallback`), expired prior read (`stale`), or read error (`error`), and never silently holds a 10-minute stale value as authoritative.
- **P2 — Zero synthetic exemption bypass:** `QUIET_WINDOW_EXEMPT_USER_ID` cannot bypass quiet-window refusal for any account; `exemptionConfigured()` always returns `false` and reporter payloads always emit `exemptConfigured: false`.
- **P3 — Complete in-flight start tracking across entry lifetime:** Every new-session and repo-clone/create entry route (`repo/setup` including its unawaited background clone + `triggerHeadlessSync`, `repo/create`, `auto-sync-trigger`, `ws-handler` first-message, `agent-runner`, `cc-dispatcher`) acquires `trackSessionStart()` before its quiet-window gate and releases it deterministically in `finally` (or background `.finally()`).
- **P4 — Shipped `WARN+` fail-closed telemetry without silent zero-mapping:** Every quiet-window refusal, skip, reporter tick, thrown `readCounts()`, and invalid count emits at pino `warn` (`level >= 40`) with zero raw `userId`/`conversationId`; invalid/thrown counts and unknown flag reads emit literal `unknown` tokens that intentionally fail `REPORTER_RE` so downstream readers report `READ_UNCLEAN`.
- **P5 — Fail-closed session routing & lease holder reads:** `readWorktreeLeaseHolder` discriminates DB/malformed-row errors from cold/absent leases; `resolveSessionRoute` fails closed on lease read errors and on `readHostPrivateIp() === null` in the peer-proxy path; `ws-handler` closes with `WS_CLOSE_CODES.ROUTING_UNAVAILABLE` on route throw or unresolved/unavailable routing.
- **P6 — PII-free lease census joined to host boot identity:** Existing `host-identity.ts`, `worktree-write-lease.ts`, `quiet-window.ts`, and `server/index.ts` emit a counts-only, PII-free `worktree_lease_census` `WARN` line classifying live leases across verified `var.web_hosts` keys (`"web-1"`, `"web-2"`), fallback `SOLEUR_HOST_ID` patterns (`hetzner-<id>`, `machine-<hex>`), and `unrecognized` IDs joined to `host_identity` boot source + kernel `boot_id` + numeric server ID.

### Cut List

- **New generic lease collector module or standalone timer/daemon → P6:** cut; extend `host-identity.ts`, `worktree-write-lease.ts`, and the existing `startQuietWindowReporter` tick in `quiet-window.ts` + `server/index.ts` (CTO conflict ruling item 11 & Fork T4).
- **Deprecated bare-boolean `isNewAgentSessionsPaused()` wrapper → P1:** cut; delete completely so no caller can re-adopt the lossy boolean API (Fork T1).
- **`NODE_ENV` fail-open bypass in production code → P1:** cut; isolate unit tests in `apps/web-platform/test/setup-node.ts` instead (Fork T1).
- **Widening `REPORTER_RE` in `scripts/followthroughs/git-data-replication-signal.sh` → P4:** cut; keeping `REPORTER_RE` strict (`[0-9]+` / `[01]`) makes `unknown` tokens fail closed to `READ_UNCLEAN` with zero script churn (Fork T2).
- **Infrastructure, Terraform, workflow, alert-SQL, or legal-document edits → none of P1–P6:** cut; strictly outside Vehicle #3 scope.

### Research Reconciliation — Spec vs. Codebase

| Spec claim or assumption (PR #14414 / brief) | Live worktree codebase reality | Plan response |
|---|---|---|
| Replacing `isNewAgentSessionsPaused` with fail-closed `no-client` affects only quiet-window tests | `test/setup-node.ts` deletes `FLAGSMITH_ENVIRONMENT_KEY` globally; 89 unrelated test files drive `dispatchSoleurGo`, `startAgentSession`, `sendUserMessage`, or `/api/repo/{setup,create}` without mocking feature flags | Keep runtime code 100% pure fail-closed (zero `NODE_ENV` bypass); install a partial `vi.mock("@/lib/feature-flags/server")` in `test/setup-node.ts` (mirroring `@/server/host-git`), unmocked/overridden in flag & quiet-window suites (CTO Fork T1) |
| Invalid counts should not map to `0` (`UNKNOWN` telemetry) while keeping parity with `git-data-reporter-line-parity.test.ts` and `git-data-replication-signal.sh` | `git-data-reporter-line-parity.test.ts` currently asserts `NaN`/`-3`/`Infinity` map to `0` and match `REPORTER_RE`; 6 non-app files pin `REPORTER_RE` (`[0-9]+` / `[01]`) | Keep `REPORTER_RE` intact; emit `REPORTER_RE`-compliant integers ONLY for valid integer counts + authoritative flags; emit literal `unknown` tokens on invalid/thrown counts or unknown flags so `REPORTER_RE` rejects them (`READ_UNCLEAN`), and flip `git-data-reporter-line-parity.test.ts` to assert negative parity for invalid/unknown cases (CTO Fork T2) |
| Refusal logs need `WARN+` (`level >= 40`) | 7 call sites across `quiet-window-http.ts`, `auto-sync-trigger.ts`, `ws-handler.ts` (x2), `agent-runner.ts` (x2), and `cc-dispatcher.ts` currently log at `info` (level 30, dropped by `app_container_warn_filter`); `quiet-window-http.test.ts` and `cc-dispatcher-quiet-window.test.ts` assert `mockLogInfo` | Promote all 7 sites plus new fail-closed catch/error paths to `warn` (`level >= 40`), preserving hashed `userIdHash` only; update `mockLogInfo` assertions to `mockLogWarn` and add level-pinning assertions |
| `session-router.ts` null-private-IP bypass should fail closed | `test/session-router.test.ts` pins the superseded CTO Q2 behavior (null IP → `proxy`), and proxy happy-path tests currently leave `SOLEUR_HOST_PRIVATE_IP=""` | Close `readHostPrivateIp() === null` on the peer-proxy branch returning `{ decision: "routing-unavailable", reason: "host-ip-unresolved", ownerHostId }` (preserving single-host `cold`/`owner` local behavior); update `session-router.test.ts` proxy happy-path stubs to set a distinct local private IP and flip the null-IP test to assert fail-closed (CTO Fork T3) |
| `quiet-window-wiring.test.ts` and `host-identity-boot-wiring.test.ts` guard source wiring | `quiet-window-wiring.test.ts` pins exact per-file `newAgentSessionsRefused(` counts, `userId` arg shapes, and zero raw `userId`/`conversationId`; `host-identity-boot-wiring.test.ts` pins exact `const boot = hostIdentityBootReport()` (0 args) in `server/index.ts` | Keep `hostIdentityBootReport()` 0-arg callable with optional params; keep `newAgentSessionsRefused(` call-site counts intact (updating wiring assertions for zero-exemption, `WARN+` refusal logs, and all 6 tracked entry points including `repo/setup`, `repo/create`, `auto-sync-trigger`, `ws-handler`) |
| Plan's `discoverability_test.credentials_required` is metadata-only | `plugins/soleur/test/preflight-discoverability-test.test.ts` enforces `BASELINE_DECLARED_PROBES = 125`; adding a credentialed probe here reds G1 (`125` vs `126`) | Include `plugins/soleur/test/preflight-discoverability-test.test.ts` (`125 -> 126` with `PLACEMENT / TRUTH / NO SUBSTITUTE` provenance) as an explicit implementation task |

### Open Code-Review Overlap

4 open `code-review` issues mention files touched by this plan:
- `#3374` (`review: emit slot_reclaimed WS frame so agent clients can react in-band to ledger-divergence recovery`, touches `apps/web-platform/server/ws-handler.ts`) — **Acknowledge:** unrelated concurrency-slot recovery UX frame; outside freeze/admission prerequisite scope.
- `#2191` (`refactor(ws): introduce clearSessionTimers helper + add refresh-timer jitter and consecutive-failure close`, touches `apps/web-platform/server/ws-handler.ts`) — **Acknowledge:** timer-refactoring backlog item unrelated to session routing or quiet-window admission.
- `#3242` (`review: tool_use WS event lacks raw name field for agent consumers`, touches `apps/web-platform/server/agent-runner.ts` and `apps/web-platform/server/cc-dispatcher.ts`) — **Acknowledge:** WS event payload enhancement unrelated to quiet-window gates.
- `#3243` (`arch: decompose cc-dispatcher.ts into focused modules`, touches `apps/web-platform/server/cc-dispatcher.ts`) — **Acknowledge:** broad module-decomposition refactor; Vehicle #3 touches only `cc-dispatcher.ts`'s quiet-window refusal log level and guard verification.

## Stack Skills

- `soleur:typescript-node` — strict TypeScript ESM conventions, discriminated unions with exhaustive `never` checks, `import type`, `node:` built-ins, TSDoc on exported APIs, no `any` or `@ts-ignore`; verify with `npm run typecheck` (`npx next typegen && npx tsc --noEmit`) and `npm run lint` (`eslint .`) in `apps/web-platform`.
- `soleur:nextjs-react` (`stack=nextjs`; `app_dirs=apps/web-platform`; `next_bundled_docs=present`; `next ~16.4.6`, `react ^19.1.0`) — touches only App Router Route Handlers (`app/api/repo/setup/route.ts`, `app/api/repo/create/route.ts`, dynamic server handlers with no new Client Components, no new Server Functions, no caching changes); verify route exports and compilation with `npx next typegen && npx tsc --noEmit` and `npm run build` in `apps/web-platform`.

## Problem Statement & Attack Surface Enumeration

During web-1 immutable replacement (PR #14414, Ref #14081), Q1/Q2 must prove a continuous fail-closed freeze on new agent sessions and workspace writes and accurately census live sessions and `worktree_write_lease` ownership across `web-1` and `web-2` before any volume detach or host replacement. Today's application layer has six fail-open / dark-telemetry holes:

1. **Bare-boolean fail-open flag read (`lib/feature-flags/server.ts`):** `isNewAgentSessionsPaused()` holds a 10-minute `_pausedLastKnown` value as authoritative and falls back to the env mirror (`FLAG_NEW_SESSIONS_PAUSED=0`), conflating "Flagsmith confirmed unpaused" with "Flagsmith unreachable / unconfigured / stale".
2. **Fail-open refusal & synthetic exemption bypass (`server/quiet-window.ts`):** `newAgentSessionsRefused()` catches throws and returns `false` (allowing new sessions), honors `QUIET_WINDOW_EXEMPT_USER_ID` so an account bypasses the freeze, silently skips `emitOnce` when `readCounts()` throws, and coerces `NaN`/negative/`Infinity` counts to `0` via `safeCount()`.
3. **Dark `info`-level refusal logs:** All 7 refusal/skip log lines across `quiet-window-http.ts`, `auto-sync-trigger.ts`, `ws-handler.ts`, `agent-runner.ts`, and `cc-dispatcher.ts` emit at `info` (pino level 30), which Vector's `app_container_warn_filter` (`level >= 40`) drops before Better Stack.
4. **Fail-open catches & untracked starts:** `auto-sync-trigger.ts` catches `refused()` errors and fails open (`isRefused = false`) without `trackSessionStart()`; `POST /api/repo/setup` and `POST /api/repo/create` never call `trackSessionStart()`, leaving `repo/setup`'s unawaited background `provisionWorkspaceWithRepo` clone + `triggerHeadlessSync` completely invisible to `agent_sessions_live`; `ws-handler.ts` does not call `trackSessionStart()` before its first-message gate and catches `resolveSessionRoute` throws by falling back to `{ decision: "local", reason: "cold" }`.
5. **Fail-open lease holder read & null-IP self-proxy bypass:** `readWorktreeLeaseHolder()` returns `null` on DB read error (and on malformed `heartbeat_at`), which `session-router.ts` treats as `{ decision: "local", reason: "cold" }`; and when `readHostPrivateIp() === null`, `session-router.ts` bypasses the `owner-is-self` guard and returns `proxy`.
6. **Missing lease census joined to `host_identity` boot source:** No off-box counts-only census joins live `worktree_write_lease` rows across verified `var.web_hosts` keys (`"web-1"`, `"web-2"`) and fallback `SOLEUR_HOST_ID` values (`"hetzner-<id>"`/`"machine-<hex>"`) against `host_identity` boot source, kernel `boot_id`, and numeric server ID.

### Attack Surface Enumeration (Session-Start & Repo-Clone/Write Paths)

| Surface | Status in Vehicle #3 | Gate / Rationale |
|---|---|---|
| `apps/web-platform/app/api/repo/setup/route.ts:POST` | **In scope — hardened** | `trackSessionStart()` before `quietWindowRefusal("repo-setup", user.id)`; early exits release in `finally`; background `provisionWorkspaceWithRepo` + `triggerHeadlessSync` holds start until `.finally(releaseStart)` |
| `apps/web-platform/app/api/repo/create/route.ts:POST` | **In scope — hardened** | `trackSessionStart()` before `quietWindowRefusal("repo-create", userId)`; `try/finally` release |
| `apps/web-platform/server/auto-sync-trigger.ts:triggerHeadlessSync` | **In scope — hardened** | `trackSessionStart()` before `refused()` + `try/finally` release; catch fails closed to `"skipped-quiet-window"` + `WARN` log + `warnSilentFallback` |
| `apps/web-platform/server/ws-handler.ts` (`handleMessage` first-message, `abortActiveSessionUnlessPaused`, `handleConnection` `resolveSessionRoute`) | **In scope — hardened** | `trackSessionStart()` + `try/finally` around pending first-message gate → `createConversation` → dispatch; `resolveSessionRoute` throw / `owner-unresolved` / `routing-unavailable` closes with `WS_CLOSE_CODES.ROUTING_UNAVAILABLE` + `WARN` log; `abortActiveSessionUnlessPaused` fails closed on throw + `WARN` log |
| `apps/web-platform/server/agent-runner.ts` (`startAgentSession`, `sendUserMessage`) | **In scope — hardened** | Existing `trackSessionStart()` before gate + `finally` release verified; both refusal logs promoted from `info` to `warn` |
| `apps/web-platform/server/cc-dispatcher.ts` (`dispatchSoleurGo`, `coldStartAfterWarmReclone`) | **In scope — hardened** | Existing `trackSessionStart()` before gate + `finally` release verified (`hasWarmCcQuery` guards cold-only refusal); refusal log promoted from `info` to `warn`; `coldStartAfterWarmReclone` observe read remains fail-closed (keeps Query warm when paused/unknown) |
| `apps/web-platform/app/api/support/route.ts:POST` | **Downstream-gated (documented)** | Calls `dispatchSoleurGo({ persona: "support" })` which hits `dispatchSoleurGoInner`'s fail-closed gate and never clones/writes `/workspaces`; `forceNew` DB insert creates a metadata-only `kind='support'` row (no workspace disk write) |
| `apps/web-platform/server/inngest/functions/workspace-reconcile-on-push.ts` (`POST /api/webhooks/github`), `app/api/workspace/route.ts`, `app/(auth)/callback/route.ts`, `app/api/kb/{sync,upload}/route.ts`, `cron-*` Inngest workers | **Out of scope for Vehicle #3 (explicit Q2/B1 boundary)** | Not new agent session starts; during web-1 replacement freeze, Q1/Q2/B1 independently verifies zero unflushed work / zero active writers across all `/mnt/data` paths and pauses/drains webhook & Inngest writers per PR #14414 Workstream D. Recorded here so no reviewer assumes quiet-window alone freezes webhook/Inngest syncs |

## Proposed Solution & Technical Approach

### 1. Discriminated Pause-Flag Reader (`apps/web-platform/lib/feature-flags/server.ts`)

- Delete `isNewAgentSessionsPaused()`, `PAUSED_STALE_MAX_MS`, and `_pausedLastKnown` value-holding completely (CTO Fork T1).
- Export:
  ```ts
  export type NewAgentSessionsPausedUnknownReason = "no-client" | "fallback" | "stale" | "error";
  export type NewAgentSessionsPausedRead =
    | { readonly status: "authoritative"; readonly paused: boolean }
    | { readonly status: "unknown"; readonly reason: NewAgentSessionsPausedUnknownReason };
  ```
- Implement `export async function readNewAgentSessionsPausedDetailed(): Promise<NewAgentSessionsPausedRead>`:
  1. If `client() === null` → return `{ status: "unknown", reason: "no-client" }` (env mirror never authorizes admission; mirrors `readCredentialBrokerFlagDetailed` and `readAgentSandboxUnixDenyDetailed`).
  2. Inside `try { ... } catch (err) { ... }`:
     - Call `const snap = await getRuntimeSnapshot(ANON_IDENTITY.role, ANON_IDENTITY.orgId)`.
     - If `!_fallbackSnapshots.has(snap)`: set `_hadAuthoritativePausedRead = true` and return `{ status: "authoritative", paused: snap["new-sessions-paused"] === true }`.
     - If `_fallbackSnapshots.has(snap)`: return `{ status: "unknown", reason: _hadAuthoritativePausedRead ? "stale" : "fallback" }`.
  3. On catch: mirror via `mirrorWarnWithDebounce` (or `warnSilentFallback`) and return `{ status: "unknown", reason: "error" }`.
- Reset `_hadAuthoritativePausedRead = false` in `__resetFeatureFlagsForTests()`.
- Keep `"new-sessions-paused": "FLAG_NEW_SESSIONS_PAUSED"` in `RUNTIME_FLAGS` so `getFeatureFlags` / `.env.example` / `flag-set-role` contracts stay intact.

### 2. Hardened Quiet-Window Gate & Reporter (`apps/web-platform/server/quiet-window.ts`)

- **Remove synthetic exemption bypass completely (CTO Fork T1 & PR #14414 Conflict Ruling Item 2):**
  - `exemptionConfigured()` ALWAYS returns `false`. If `process.env.QUIET_WINDOW_EXEMPT_USER_ID` is a non-empty string, warn once per process via BOTH `createChildLogger("quiet-window").warn({ feature: FEATURE, op: "exempt-config-disabled", length: raw.length }, "quiet-window: QUIET_WINDOW_EXEMPT_USER_ID is set but synthetic exemption is disabled; nobody is exempt")` AND `warnSilentFallback(null, { feature: FEATURE, op: "exempt-config-disabled", message: ..., extra: { length: raw.length } })` (length only — never log the value).
  - Delete `configuredExemptId`, `EXEMPT_USER_PATTERN`, `lastExemptMirrorAt`, `exemptPassesSinceMirror`, and all `exempt-pass` code paths.
- **Fail-closed `newAgentSessionsRefused(opts?: { observe?: boolean; userId?: string })`:**
  - Read `const read = await readNewAgentSessionsPausedDetailed()` inside `try/catch`.
  - Switch exhaustively on `read.status` (`const _exhaustive: never = read`):
    - `status === "authoritative"`: `refused = read.paused === true`.
    - `status === "unknown"`: `refused = true` (fail closed!), call `warnSilentFallback(null, { feature: FEATURE, op: "flag-read-unknown", message: "new-sessions-paused flag is unknown; refusing new session (fail-closed)", extra: { reason: read.reason } })`, and emit `createChildLogger("quiet-window").warn({ feature: FEATURE, op: "flag-read-unknown", flagStatus: "unknown", flagReason: read.reason }, "quiet-window: flag state unknown; refusing new session (fail-closed)")`.
  - Catch any unexpected throw: `refused = true`, call `warnSilentFallback(err, { feature: FEATURE, op: "flag-read", message: "new-sessions-paused read threw; refusing new session (fail-closed)" })`, and log at `warn`.
  - When `refused && opts.observe !== true`: increment `refusedSinceLastEmit += 1`.
  - Never exempt any `userId` (keep `opts.userId` accepted in the type signature so existing call sites stay compatible and `quiet-window-wiring.test.ts` remains clean; never log raw `userId`).
- **Strict count validation & non-zero `UNKNOWN` telemetry (`formatLiveSessionsLine` + `emitOnce`, CTO Fork T2):**
  - Replace `safeCount()` with `validCount(n: unknown): number | null`: returns `Math.min(n, MAX_REPORTED_COUNT)` iff `typeof n === "number" && Number.isInteger(n) && n >= 0`, else `null`.
  - Update `formatLiveSessionsLine(counts: LiveAgentSessionCounts | null, flagRead: NewAgentSessionsPausedRead | boolean): string`:
    - Accept either `NewAgentSessionsPausedRead` or `boolean` (where `boolean` maps to `{ status: "authoritative", paused: boolean }` for concise unit callers while runtime `emitOnce` always passes the real `NewAgentSessionsPausedRead`).
    - When `counts !== null`, validate `cc`, `legacy`, `starting` (`counts.startingSessions ?? 0`), `refused` (`counts.refusedSinceLast ?? 0`).
    - Compute `live = cc !== null && legacy !== null && starting !== null ? Math.min(cc + legacy + starting, MAX_REPORTED_COUNT * 3) : null`.
    - Format each field as its integer string or literal `"unknown"` when `null`.
    - Format `new_sessions_paused` as `1` / `0` when `flagRead.status === "authoritative"`, or literal `"unknown"` when `flagRead.status === "unknown"`.
    - Output grammar: `agent_sessions_live=<n|unknown> cc_queries=<n|unknown> legacy_sessions=<n|unknown> starting=<n|unknown> new_sessions_paused=<0|1|unknown> refused_since_last=<n|unknown>`.
    - **Key invariant:** Valid integer counts + authoritative flag produce a line byte-identical to today's `REPORTER_RE`; ANY invalid/thrown count or unknown flag produces at least one `unknown` token, which intentionally fails `REPORTER_RE` so `scripts/followthroughs/git-data-replication-signal.sh` classifies the host as `READ_UNCLEAN` (exit 2).
  - Update `emitOnce`:
    - NEVER silently `return` when `readCounts()` throws! Catch the error, call `warnSilentFallback(err, { feature: FEATURE, op: "read-counts", message: "live agent-session count read failed; emitting unknown line" })`, set `counts = null`, `countsStatus = "error"`, and continue to read the flag and emit the pino `warn` line (`level >= 40`).
    - Read `flagRead` via `readNewAgentSessionsPausedDetailed()` in its own `try/catch` (mapping throw to `{ status: "unknown", reason: "error" }`).
    - Emit pino `warn` with structured payload:
      `{ agentSessionsLive, ccQueries, legacySessions, startingSessions, newSessionsPaused, refusedSinceLast, exemptConfigured: false, countsStatus, flagStatus, ...(flagRead.status === "unknown" ? { flagReason: flagRead.reason } : {}) }`
      (where invalid/unavailable counts are `null` — never `0` — and `newSessionsPaused` is `boolean | null`).
    - Optionally run `deps.readLeaseCensus` in an independent `try/catch` after the session line and emit the separate `worktree_lease_census` pino `warn` line (never letting a DB census fault suppress or corrupt the `agent_sessions_live` line).

### 3. Entry-Route Tracking & Fail-Closed Admission (CTO Fork T5)

- **`apps/web-platform/server/quiet-window-http.ts`:**
  - Promote refusal log from `logger.info` to `logger.warn` (`{ feature: "quiet-window", op: "refuse-http", surface, userIdHash: hashUserIdValue(userId) }`).
  - Wrap `await newAgentSessionsRefused({ userId })` in `try/catch`: on unexpected throw, emit `warnSilentFallback` + `logger.warn` (`op: "refuse-http-error"`, `surface`, `userIdHash`) and return the fail-closed `503` response (`Retry-After: 300`, `QUIET_WINDOW_MESSAGE`, `QUIET_WINDOW_CODE`).
- **`apps/web-platform/server/auto-sync-trigger.ts`:**
  - Add optional `trackSessionStart?: () => () => void` to `TriggerHeadlessSyncSeams` (defaulting to `trackSessionStart` imported from `@/server/quiet-window`).
  - Acquire `const releaseStart = (seams.trackSessionStart ?? trackSessionStart)();` at function entry before evaluating `refused()`, with the whole function body in `try { ... } finally { releaseStart(); }`.
  - Keep `seams.newAgentSessionsRefused ?? (async () => (await import("@/server/quiet-window")).newAgentSessionsRefused())` so `quiet-window-wiring.test.ts` stays green.
  - Replace fail-open `catch { isRefused = false; }` with fail-closed catch: set `isRefused = true`, emit `warnSilentFallback(err, { feature: "quiet-window", op: "auto-sync-gate-error", message: ... })` + `logger.warn({ feature: "quiet-window", op: "auto-sync-gate-error", userIdHash: hashUserIdValue(userId) }, ...)`, and return `"skipped-quiet-window"` (never rethrowing into `/api/repo/setup`).
  - Promote the normal skip log (`op: "auto-sync-skipped"`) from `logger.info` to `logger.warn`.
- **`apps/web-platform/app/api/repo/setup/route.ts`:**
  - Acquire `const releaseStart = trackSessionStart()` after auth + rate-limit and strictly BEFORE `await quietWindowRefusal("repo-setup", user.id)` with `let handedOffToBackground = false`.
  - Wrap the rest of `POST` in `try { ... } finally { if (!handedOffToBackground) releaseStart(); }`.
  - Attach `.finally(() => { releaseStart(); })` to the unawaited `provisionWorkspaceWithRepo(...).then(... triggerHeadlessSync ...).catch(...)` chain and set `handedOffToBackground = true` right after attaching `.finally(...)` so `inFlightStarts` remains `>= 1` across the entire background clone, health scan, DB writes, and `triggerHeadlessSync` completion (whether resolved, reaped, or errored).
- **`apps/web-platform/app/api/repo/create/route.ts`:**
  - Acquire `const releaseStart = trackSessionStart()` after auth + rate-limit and strictly BEFORE `await quietWindowRefusal("repo-create", userId)`, wrapped in `try { ... } finally { releaseStart(); }`.
- **`apps/web-platform/server/ws-handler.ts`:**
  - Promote both quiet-window logs (`abortActiveSessionUnlessPaused` `op: "skip-supersede-abort"` and `handleMessage` `op: "refuse-first-message"`) from `log.info` to `log.warn`.
  - Harden `abortActiveSessionUnlessPaused`: wrap `await newAgentSessionsRefused({ observe: true, userId })` in `try/catch`; on throw, call `warnSilentFallback` + `log.warn({ feature: "quiet-window", op: "skip-supersede-abort-error", userIdHash: hashUserId(userId) }, ...)` and `return` WITHOUT aborting the in-flight session.
  - Wrap the `session.pending` first-message branch in `handleMessage` with `const releaseStart = trackSessionStart(); try { ... } finally { releaseStart(); }` starting strictly BEFORE `if (await newAgentSessionsRefused({ userId }))` and spanning `createConversation(...)` through dispatch handoff (`dispatchSoleurGoForConversation` / `startAgentSession` / `sendUserMessage`).
  - In `handleConnection` post-auth `resolveSessionRoute` block:
    - Replace the fail-open `catch (routeErr)` fallback (`route = { decision: "local", reason: "cold" }`) with fail-closed close: call `reportSilentFallback`, emit `log.warn({ feature: "ws-handler", op: "resolveSessionRoute.error", userIdHash: hashUserId(userId) }, ...)`, close if `ws.readyState === WebSocket.OPEN` with `ws.close(WS_CLOSE_CODES.ROUTING_UNAVAILABLE, "session routing unavailable")`, and `return`.
    - Exhaustively handle `route.decision`:
      - `"owner-unresolved"` → `log.warn({ feature: "ws-handler", op: "resolveSessionRoute.owner-unresolved", ownerHostId: route.ownerHostId, userIdHash: hashUserId(userId) }, ...)` + `ws.close(WS_CLOSE_CODES.ROUTING_UNAVAILABLE, "session owner unreachable")` + `return`.
      - `"routing-unavailable"` → `log.warn({ feature: "ws-handler", op: "resolveSessionRoute.routing-unavailable", reason: route.reason, userIdHash: hashUserId(userId) }, ...)` + `ws.close(WS_CLOSE_CODES.ROUTING_UNAVAILABLE, "session routing unavailable")` + `return`.
      - `"proxy"` → existing proxy handoff.
      - `"local"` → proceed to `auth_ok`.
- **`apps/web-platform/server/agent-runner.ts` & `apps/web-platform/server/cc-dispatcher.ts`:**
  - Verify existing `trackSessionStart()` + `try/finally { releaseStart(); }` wrappers on `startAgentSession`, `sendUserMessage`, and `dispatchSoleurGo`.
  - Promote all 3 quiet-window refusal logs (`agent-runner.ts` `startAgentSessionInner` + `sendUserMessageInner`; `cc-dispatcher.ts` `dispatchSoleurGoInner`) from `log.info` to `log.warn`.

### 4. Discriminated Lease Holder Read & Fail-Closed Session Router (CTO Fork T3)

- **`apps/web-platform/server/worktree-write-lease.ts`:**
  - Replace nullable `Promise<WorktreeLeaseHolder | null>` on `readWorktreeLeaseHolder` with:
    ```ts
    export type WorktreeLeaseHolderReadResult =
      | { readonly status: "live"; readonly holder: WorktreeLeaseHolder }
      | { readonly status: "cold" }
      | { readonly status: "error"; readonly reason: "db-error" | "malformed-row" };
    ```
  - Catch Supabase errors and thrown exceptions → `reportSilentFallback(..., { feature: "worktree_lease", op: "readWorktreeLeaseHolder", extra: { workspaceId, worktreeId } })` → `{ status: "error", reason: "db-error" }`.
  - Absent row (`!row`) → `{ status: "cold" }`.
  - Strictly validate `row.host_id` (non-empty trimmed string), `Date.parse(row.heartbeat_at)` (not `NaN`), and `Number(row.lease_generation)` (finite non-negative integer); any malformed field → `reportSilentFallback(..., { feature: "worktree_lease", op: "readWorktreeLeaseHolder.malformed-row", extra: { workspaceId, worktreeId } })` → `{ status: "error", reason: "malformed-row" }` (never `cold`).
  - Expired/tombstoned (`Date.now() - heartbeatMs > LEASE_LIVENESS_WINDOW_MS`) → `{ status: "cold" }`.
  - Otherwise → `{ status: "live", holder: { hostId: row.host_id, leaseGeneration: gen, heartbeatAt: row.heartbeat_at } }`.
- **`apps/web-platform/server/session-router.ts`:**
  - Update `SessionRouteDecision`:
    ```ts
    export type SessionRouteDecision =
      | { readonly decision: "local"; readonly reason: "owner" | "cold" }
      | { readonly decision: "proxy"; readonly ownerHostId: string; readonly ownerAddress: string }
      | { readonly decision: "owner-unresolved"; readonly ownerHostId: string }
      | { readonly decision: "routing-unavailable"; readonly reason: "lease-read-error" }
      | { readonly decision: "routing-unavailable"; readonly reason: "host-ip-unresolved"; readonly ownerHostId: string };
    ```
  - Switch exhaustively over `holderRead` from `readWorktreeLeaseHolder`:
    - `status === "error"` → `{ decision: "routing-unavailable", reason: "lease-read-error" }`.
    - `status === "cold"` → `{ decision: "local", reason: "cold" }`.
    - `status === "live"` and `holder.hostId === myHostId` → `{ decision: "local", reason: "owner" }`.
    - `status === "live"` and peer holds lease:
      1. `ownerAddress = resolveHostAddress(holder.hostId)`; if `!ownerAddress` → existing `reportSilentFallback` + `{ decision: "owner-unresolved", ownerHostId: holder.hostId }`.
      2. `myPrivateIp = readHostPrivateIp()`; if `myPrivateIp === null` → `mirrorWithDebounce(..., { feature: "control_plane_route", op: "resolveSessionRoute.host-ip-unresolved", extra: { workspaceId, ownerHostId: holder.hostId, myHostId } }, workspaceId, "host-ip-unresolved")` + `{ decision: "routing-unavailable", reason: "host-ip-unresolved", ownerHostId: holder.hostId }`.
      3. If `ownerAddress === myPrivateIp` → existing `owner-is-self` `mirrorWithDebounce` + `{ decision: "owner-unresolved", ownerHostId: holder.hostId }`.
      4. Otherwise → `{ decision: "proxy", ownerHostId: holder.hostId, ownerAddress }`.

### 5. PII-Free Lease Census & `host_identity` Boot Join (CTO Fork T4)

- **`apps/web-platform/server/host-identity.ts`:**
  - Add pure leaf helpers (using only `node:fs` `readFileSync`):
    - `readKernelBootId(bootIdPath = "/proc/sys/kernel/random/boot_id"): string | null` — reads, trims, validates `UUID_RE`, returns lowercased UUID or `null` (never throws).
    - `parseNumericServerId(raw = process.env.SOLEUR_HOST_ID): string | null` — matches `/^(?:hetzner-)?([0-9]{1,20})$/` and returns digits-only capture group 1 or `null`.
  - Extend `HostIdentityBootReport` with `bootId: string | null` and `numericServerId: string | null`.
  - Keep `hostIdentityBootReport(env = process.env, opts?: { bootId?: string | null })` callable with 0 arguments (`server/index.ts` stays `const boot = hostIdentityBootReport();` for `test/host-identity-boot-wiring.test.ts` compatibility), appending closed-grammar tokens `boot_id=<uuid|unknown> server_id=<digits|unknown>` after the preserved `host_identity source=<source>[ key=<keySource>]` prefix.
- **`apps/web-platform/server/worktree-write-lease.ts`:**
  - Add `readWorktreeLeaseCensus(opts?: { env?: NodeJS.ProcessEnv; nowMs?: number }): Promise<WorktreeLeaseCensusResult>`:
    - Queries `.from("worktree_write_lease").select("host_id, heartbeat_at").gte("heartbeat_at", cutoffIso)` — **never selects `workspace_id` or `worktree_id`**.
    - Fails closed (`{ status: "unknown", reason: "db-error" | "malformed-row" }`) with `warnSilentFallback` on DB error, throw, non-array data, or any malformed `host_id`/`heartbeat_at`.
    - Classifies live rows (`nowMs - heartbeatMs <= LEASE_LIVENESS_WINDOW_MS`) against `loadHostRoster(env)` keys: `web1` (`"web-1"` in roster), `web2` (`"web-2"` in roster), `otherRoster` (any other roster key), `fallbackHetzner` (`/^hetzner-[0-9]+$/`, not in roster), `fallbackMachine` (`/^machine-[0-9a-f]+$/i`, not in roster), `unrecognized` (all other `host_id`s — never logs raw `host_id`), and `liveTotal`.
  - Add `formatWorktreeLeaseCensusLine(census: WorktreeLeaseCensusResult, bootReport: HostIdentityBootReport): string` emitting the fixed-grammar, counts-only, PII-free `worktree_lease_census status=<ok|unknown> ... host_source=<source> boot_id=<uuid|unknown> server_id=<digits|unknown>` line.
- **`apps/web-platform/server/index.ts`:**
  - Emit `log.warn({ source: boot.source, bootId: boot.bootId, serverId: boot.numericServerId }, boot.line)` at boot while keeping `const boot = hostIdentityBootReport()` and the `if (boot.reportFallback)` Sentry block exact for `host-identity-boot-wiring.test.ts`.
  - In `startQuietWindowReporter({...})`, wire `readLeaseCensus: isProdHostRun() ? () => readWorktreeLeaseCensus() : undefined` and `readHostBootReport: () => hostIdentityBootReport()` so production web hosts emit `worktree_lease_census` at `warn` level on the existing 60s cadence while deploy canaries, first-boot containers, local dev, and CI stay isolated.

### Precedent-Diff Comparison (Deepen-Plan §4.4)

| Pattern | Existing Repo Precedent | Vehicle #3 Alignment / Delta |
|---|---|---|
| Discriminated fail-closed flag reader | `readCredentialBrokerFlagDetailed` / `readAgentSandboxUnixDenyDetailed` in `lib/feature-flags/server.ts` (`{ value, fellBack }`, treating `client() === null` as `fellBack: true`) | Strengthened to a 4-reason discriminated union `{ status: "authoritative"; paused: boolean } \| { status: "unknown"; reason: "no-client" \| "fallback" \| "stale" \| "error" }` so callers and telemetry distinguish cold fallback, expired stale, missing client, and thrown error with an exhaustive `never` check |
| Global unit-test fail-closed mock | `test/setup-node.ts` `vi.mock("@/server/host-git", async (importOriginal) => ({ ...(await importOriginal()), agentGitConfigReadable: () => true, xdgGitResidualPresent: () => false }))` | Identical partial-mock pattern for `readNewAgentSessionsPausedDetailed` in `test/setup-node.ts`, unmocked/overridden in dedicated flag & quiet-window suites |
| Off-box fixed-grammar `WARN` reporter | `formatRelayProbeLine` (`server/proxy-listener-status.ts`) and `formatLiveSessionsLine` (`server/quiet-window.ts`) at pino `warn` (`level >= 40`) | Identical fixed-grammar closed-token `warn` line shape for `formatWorktreeLeaseCensusLine`, piggybacked on `startQuietWindowReporter` with zero new timer/daemon |

### Files to Edit

1. `apps/web-platform/lib/feature-flags/server.ts` — replace `isNewAgentSessionsPaused()` with `readNewAgentSessionsPausedDetailed()` discriminated union; remove `PAUSED_STALE_MAX_MS` / `_pausedLastKnown`.
2. `apps/web-platform/server/quiet-window.ts` — fail-closed `newAgentSessionsRefused()`, remove `QUIET_WINDOW_EXEMPT_USER_ID` bypass (`exemptionConfigured()` always `false`), strict count validation + `unknown` line rendering, emit on `readCounts()` throw at `warn`, optional `readLeaseCensus` tick emit.
3. `apps/web-platform/server/quiet-window-http.ts` — promote refusal log to `warn`; fail-closed 503 on throw.
4. `apps/web-platform/server/auto-sync-trigger.ts` — add `trackSessionStart()` + `finally` release; fail-closed catch returning `"skipped-quiet-window"` + `warn` log + `warnSilentFallback`; promote skip log to `warn`.
5. `apps/web-platform/app/api/repo/setup/route.ts` — register `trackSessionStart()` before `quietWindowRefusal`, release in `finally` on early exits, hand off release to background `provisionWorkspaceWithRepo` + `triggerHeadlessSync` `.finally()`.
6. `apps/web-platform/app/api/repo/create/route.ts` — register `trackSessionStart()` before `quietWindowRefusal` with `try/finally` release.
7. `apps/web-platform/server/ws-handler.ts` — close `catch (routeErr)` fail-open fallback to `WS_CLOSE_CODES.ROUTING_UNAVAILABLE`; handle `routing-unavailable` + `owner-unresolved` with `warn` logs; wrap pending first-message gate with `trackSessionStart()` + `finally`; fail-closed `abortActiveSessionUnlessPaused` + promote both quiet-window logs to `warn`.
8. `apps/web-platform/server/worktree-write-lease.ts` — discriminated `readWorktreeLeaseHolder` (`live` | `cold` | `error` incl. malformed row); add PII-free `readWorktreeLeaseCensus` + `formatWorktreeLeaseCensusLine`.
9. `apps/web-platform/server/session-router.ts` — close `readHostPrivateIp() === null` self-proxy bypass on peer-proxy branch (`routing-unavailable`, `host-ip-unresolved`); handle `readWorktreeLeaseHolder` `error` (`routing-unavailable`, `lease-read-error`).
10. `apps/web-platform/server/agent-runner.ts` — promote both quiet-window refusal logs to `warn` (preserving `trackSessionStart()` + `finally` ordering).
11. `apps/web-platform/server/cc-dispatcher.ts` — promote quiet-window refusal log to `warn` (preserving `trackSessionStart()` + `finally` ordering).
12. `apps/web-platform/server/host-identity.ts` — add `readKernelBootId`, `parseNumericServerId`, extend `HostIdentityBootReport` with `bootId` + `numericServerId` while keeping 0-arg `hostIdentityBootReport()`.
13. `apps/web-platform/server/index.ts` — log `bootId`/`serverId` on boot line; wire `readLeaseCensus` (gated on `isProdHostRun()`) + `readHostBootReport` into `startQuietWindowReporter`.
14. `apps/web-platform/test/setup-node.ts` — add partial `vi.mock("@/lib/feature-flags/server")` for `readNewAgentSessionsPausedDetailed` (keeping `importOriginal` for all other exports).
15. `apps/web-platform/test/feature-flags-new-sessions-paused.test.ts` — rewrite for `readNewAgentSessionsPausedDetailed()` covering `authoritative`, `no-client`, `fallback`, `stale`, `error`, and zero 10-minute stale hold.
16. `apps/web-platform/test/quiet-window.test.ts` — update to fail-closed `status: "unknown"`/throw, zero synthetic exemption (`exemptConfigured=false`), `unknown` line on invalid/thrown counts + unknown flag, and lease-census reporter tick.
17. `apps/web-platform/test/quiet-window-http.test.ts` — update to `mockLogWarn`, fail-closed 503 on throw/unknown, and zero exemption pass.
18. `apps/web-platform/test/quiet-window-wiring.test.ts` — update wiring pins for `readNewAgentSessionsPausedDetailed`, `WARN` refusal levels across all 7 sites, `trackSessionStart()` across all 6 entry surfaces (including `repo/setup` background handoff, `repo/create`, `auto-sync-trigger`, `ws-handler`), and zero-PII census/reporter invariants.
19. `apps/web-platform/test/git-data-reporter-line-parity.test.ts` — keep positive `REPORTER_RE` parity for valid authoritative rows; flip invalid/NaN/negative/Infinity/non-integer/unknown-flag rows to assert `unknown` output and `REPORTER_RE.test(line) === false`.
20. `apps/web-platform/test/setup-route-quiet-window.test.ts` — update for `readNewAgentSessionsPausedDetailed`, zero exemption, `inFlightStartCount()` held across background `provisionWorkspaceWithRepo` + `triggerHeadlessSync` and released on success/reap/error/early-return.
21. `apps/web-platform/test/agent-runner-quiet-window.test.ts` — update for `readNewAgentSessionsPausedDetailed`, zero exemption, and `warn` refusal log pin.
22. `apps/web-platform/test/cc-dispatcher-quiet-window.test.ts` — update for `readNewAgentSessionsPausedDetailed`, zero exemption, and `mockLogWarn` refusal log pin.
23. `apps/web-platform/test/server/auto-sync-trigger.test.ts` — update fail-open catch test to assert fail-closed `"skipped-quiet-window"` + `logger.warn` + `warnSilentFallback` + `trackSessionStart()` release in `finally`.
24. `apps/web-platform/test/worktree-lease-holder-read.test.ts` — update for `WorktreeLeaseHolderReadResult` (`live`, `cold`, `db-error`, `malformed-row`) + add positive/negative tests for `readWorktreeLeaseCensus` and `formatWorktreeLeaseCensusLine` across `"web-1"`, `"web-2"`, `"hetzner-<id>"`, `"machine-<hex>"`, `unrecognized`, DB error, malformed row, and zero-PII assertions.
25. `apps/web-platform/test/session-router.test.ts` — update for discriminated `readWorktreeLeaseHolder`, lease-read error → `routing-unavailable`, and null-private-IP → `routing-unavailable` (`host-ip-unresolved`); stub distinct `SOLEUR_HOST_PRIVATE_IP` in peer-proxy happy paths.
26. `apps/web-platform/test/host-identity.test.ts` — add tests for `readKernelBootId`, `parseNumericServerId`, and extended `hostIdentityBootReport` `boot_id`/`server_id` line formatting.
27. `apps/web-platform/test/ws-handler-proxied-attach.test.ts` (or sibling WS route-failure suite if cleaner; see Files to Create) — verify `resolveSessionRoute` throw / `routing-unavailable` closes with `WS_CLOSE_CODES.ROUTING_UNAVAILABLE` and pending first-message gate tracks/releases `trackSessionStart()`.
28. `plugins/soleur/test/preflight-discoverability-test.test.ts` — bump `BASELINE_DECLARED_PROBES` `125 -> 126` with `PLACEMENT / TRUTH / NO SUBSTITUTE` provenance comment for this plan's Better Stack `discoverability_test`.

### Files to Create

1. `apps/web-platform/test/ws-handler-freeze-admission.test.ts` — focused unit/integration test for `ws-handler.ts` fail-closed `resolveSessionRoute` (`catch` throw, `owner-unresolved`, `routing-unavailable` → `WS_CLOSE_CODES.ROUTING_UNAVAILABLE` + `warn` log), pending first-message `trackSessionStart()` pre-gate + `finally` release, and `abortActiveSessionUnlessPaused` fail-closed throw + `warn` log (separate from `ws-handler-proxied-attach.test.ts` so `attachProxiedSession` and `handleConnection`/`handleMessage` harnesses stay clean).
2. `apps/web-platform/test/create-route-quiet-window.test.ts` — focused route test for `POST /api/repo/create` proving `trackSessionStart()` pre-gate + `finally` release on 503 refusal, 200 success, and thrown error, plus fail-closed `503` on unknown/throwing flag.

### Implementation Phases

- **Phase 1 — Flag Reader & Quiet-Window Core:** Write RED tests in `feature-flags-new-sessions-paused.test.ts`, `quiet-window.test.ts`, and `git-data-reporter-line-parity.test.ts`; implement `readNewAgentSessionsPausedDetailed()` in `lib/feature-flags/server.ts`, fail-closed `quiet-window.ts` (zero exemption, `unknown` counts/flag formatting, `emitOnce` throw emit), and `test/setup-node.ts` partial mock.
- **Phase 2 — HTTP, Auto-Sync & Agent Entry Surfaces:** Write RED tests in `quiet-window-http.test.ts`, `setup-route-quiet-window.test.ts`, `create-route-quiet-window.test.ts`, `server/auto-sync-trigger.test.ts`, `agent-runner-quiet-window.test.ts`, and `cc-dispatcher-quiet-window.test.ts`; implement `quiet-window-http.ts`, `auto-sync-trigger.ts`, `app/api/repo/setup/route.ts` (background handoff `.finally(releaseStart)`), `app/api/repo/create/route.ts`, `agent-runner.ts`, and `cc-dispatcher.ts`.
- **Phase 3 — Lease Holder Read, Session Router & WS Handler:** Write RED tests in `worktree-lease-holder-read.test.ts`, `session-router.test.ts`, and `ws-handler-freeze-admission.test.ts`; implement discriminated `readWorktreeLeaseHolder`, fail-closed `session-router.ts` (`lease-read-error` + `host-ip-unresolved`), and fail-closed `ws-handler.ts`.
- **Phase 4 — Lease Census, `host_identity` Boot Join & Reporter Wiring:** Write RED tests in `host-identity.test.ts`, `worktree-lease-holder-read.test.ts`, `quiet-window.test.ts`, and `quiet-window-wiring.test.ts`; implement `readKernelBootId` / `parseNumericServerId` / `hostIdentityBootReport`, `readWorktreeLeaseCensus` / `formatWorktreeLeaseCensusLine`, and `server/index.ts` wiring.
- **Phase 5 — Probe Baseline, Wiring Verification & Full Affected Checks:** Bump `BASELINE_DECLARED_PROBES` in `plugins/soleur/test/preflight-discoverability-test.test.ts`, run `next typegen && tsc --noEmit`, `eslint .`, `next build`, all affected Vitest suites (`unit` + `repo-wide`), `git-data-replication-signal.test.sh`, `git-data-cutover-access.test.sh`, and `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`.

## Architecture Decision (ADR/C4)

- **ADR:** No new ADR ordinal is needed; Vehicle #3 implements the fail-closed freeze, session-routing, and `WARN+` telemetry invariants already governed by `ADR-038` (Flagsmith runtime flags), `ADR-068` (multi-host worktree write-lease & sticky routing), and `ADR-108` (Vector `app_container_warn_filter` level >= 40). CTO technical rulings T1–T5 are persisted in `knowledge-base/project/specs/feat-one-shot-14081-web1-freeze-admission-prerequisite/decision-challenges.md`.
- **C4 views:** No C4 impact. Read all three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 passed):
  - External human actors checked (`founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser`): unchanged.
  - External systems checked (`flagsmith`, `betterstack`, `sentry`, `github`, `cloudflare`, `hetzner`): unchanged — all reads/logs use existing `flagsmith`, `supabase`, `betterstack`, and `sentry` edges.
  - Containers/data stores checked (`platform.webapp.api`, `platform.infra.supabase`, `platform.infra.workspacesVolume`, `platform.infra.gitDataStore`): unchanged — no new table, queue, daemon, or container.
  - Actor↔surface access relationships: unchanged.

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - **Active workspace user during web-1 replacement freeze:** A fail-open flag read, synthetic exemption, or untracked background `repo/setup` clone admits a new write session onto `web-1` while `/mnt/data` is draining for volume detach, causing uncommitted work or sole-copy LUKS data loss or a mid-turn disconnect.
  - **Web-platform user under normal operation (Flagsmith blip or `no-client` misconfiguration):** An unexpected Flagsmith outage or missing `FLAGSMITH_ENVIRONMENT_KEY` refuses new sessions with HTTP `503` / maintenance message (intended fail-closed freeze safety; must emit actionable `WARN+` telemetry with `flagReason` so ops resolves within minutes).
  - **Multi-host WebSocket user during lease-DB error or missing host private IP:** A fail-open `ws-handler` / `session-router` fallback serves locally on the wrong host (or self-proxies) instead of closing with `WS_CLOSE_CODES.ROUTING_UNAVAILABLE`, causing split-brain workspace writes or stale session state.
- **If this leaks, the user's data / workflow is exposed via:**
  - **Better Stack Logs (`WARN+` promoted refusal logs & `worktree_lease_census`):** Any raw `userId`, `worktree_id`, `workspace_id`, `conversationId`, or `QUIET_WINDOW_EXEMPT_USER_ID` value emitted into pino `warn` logs would leak personal identifiers into third-party log storage and invalidate the `worktree_write_lease` Art. 17 DSAR exclusion. Prevented by `hashUserId`/`hashUserIdValue` pseudonymization, `.select("host_id, heartbeat_at")` column exclusion, length-only disabled-exemption warnings, and structural wiring pins in `test/quiet-window-wiring.test.ts` + `test/worktree-lease-holder-read.test.ts`.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single fail-open admission or split-brain routing mistake during the web-1 sole-copy LUKS replacement can corrupt or lose a customer's only workspace copy, and a single raw-UUID leak in promoted `WARN` logs compromises GDPR pseudonymization — making `single-user incident` (not `aggregate pattern` or `none`) the right tier.

CPO sign-off is required before shipping (`requires_cpo_signoff: true`), and `soleur:engineering:review:user-impact-reviewer` will audit every artifact/exposure pair above during `soleur:review`.

## GDPR & Compliance Review (Phase 2.7 + CLO M6)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- **Regulated-data path match:** `apps/web-platform/app/api/repo/setup/route.ts` and `apps/web-platform/app/api/repo/create/route.ts` match the canonical `gdpr-gate` regex (`apps/web-platform/app/api/.*\.ts$`).
- **5 mandatory v1 checks (`GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller`, `GDPR-Chapter-V`, `GDPR-Art-9`):**
  - Zero new DB tables, columns, migrations, or special-category (Art. 9) fields — **0 Critical findings**.
  - Zero new third-party processors or cross-border transfers (Chapter V unchanged; uses existing Flagsmith, Supabase, Sentry, and Better Stack DPAs).
  - **Art. 5(1)(c) / Art. 17 / Art. 32 minimization controls enforced in code:**
    1. All 7 promoted `warn` refusal/skip logs carry `userIdHash` (HMAC-SHA256 via `hashUserId`/`hashUserIdValue`) or no user field — never raw `userId` or `conversationId`.
    2. `readWorktreeLeaseCensus` selects ONLY `host_id, heartbeat_at` (never `workspace_id` or `worktree_id`), emits integer counts + closed host-identity enums only, and never emits raw unrecognized `host_id` strings — preserving the `worktree_write_lease` Art. 15/17/20 DSAR exclusion (`dsar-export-allowlist.ts`, `assertHostIdNotUserId`).
    3. `exemptionConfigured()` logs only `{ length: raw.length }` if `QUIET_WINDOW_EXEMPT_USER_ID` is non-empty — never the value.
- **Mandatory CLO M6 diff re-review before merge (PR #14414):** Because Vehicle #3 touches regulated API routes (`app/api/repo/{setup,create}/route.ts`) and newly exports `userIdHash`-bearing quiet-window refusal lines and `worktree_lease_census` lines to Better Stack at `WARN` (`level >= 40`), `soleur:gdpr-gate` runs again at `soleur:work` Phase 2 exit and **`soleur:legal:clo` diff re-review is mandatory before merge** (no legal-document or `compliance-posture.md` edits are in scope).

## Observability

Because `agent-runner.ts` and `cc-dispatcher.ts` are blind container-dispatch surfaces (plan Phase 2.9.2), every failure mode below declares an in-surface `WARN+` structured signal whose fields (`flagStatus`, `flagReason`, `countsStatus`, `surface`, `op`, `reason`, `host_source`, `boot_id`, `server_id`) discriminate competing root-cause hypotheses in one event.

```yaml
liveness_signal:
  what: "Per-host pino WARN (level >= 40) quiet-window reporter line (`agent_sessions_live=... new_sessions_paused=...`) and prod `worktree_lease_census` line (`worktree_lease_census status=... host_source=... boot_id=... server_id=...`)"
  cadence: "60s per running web host via startQuietWindowReporter (plus boot-time `host_identity` WARN line)"
  alert_target: "Better Stack Logs via Vector app_container_warn_filter (level >= 40) and Sentry web-platform via SENTRY_DSN"
  configured_in: "apps/web-platform/server/quiet-window.ts, apps/web-platform/server/worktree-write-lease.ts, apps/web-platform/server/host-identity.ts, apps/web-platform/server/index.ts, and apps/web-platform/infra/vector.toml (existing app_container_warn_filter)"
error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (warnSilentFallback / reportSilentFallback / mirrorWithDebounce) and Better Stack Logs via pino WARN (level >= 40)"
  fail_loud: "HTTP 503 with code=quiet_window and Retry-After=300 on repo routes; WS error frame with QUIET_WINDOW_MESSAGE on refused sessions; WS close 4003 (WS_CLOSE_CODES.ROUTING_UNAVAILABLE) on routing/lease errors; literal `unknown` tokens in reporter/census lines (causing git-data-replication-signal.sh READ_UNCLEAN exit 2)"
failure_modes:
  - mode: "Flagsmith unconfigured, unreachable, stale, or throwing during quiet-window admission"
    detection: "In-surface pino WARN (`feature=quiet-window`, `op=flag-read-unknown|flag-read`, `flagStatus=unknown`, `flagReason=no-client|fallback|stale|error`) + `agent_sessions_live=... new_sessions_paused=unknown` -> L3 Vector journald / Better Stack + L5 Sentry warnSilentFallback"
    alert_route: "L3 Better Stack query (`new_sessions_paused=unknown` / `git-data-replication-signal.sh` READ_UNCLEAN exit 2) and L5 Sentry web-platform issue alert"
  - mode: "Live session count source throws or returns NaN/negative/non-finite/non-integer values"
    detection: "In-surface pino WARN (`countsStatus=error|invalid`, `agent_sessions_live=unknown`, never mapped to 0 and never skipped) -> L3 Vector journald / Better Stack + L5 Sentry warnSilentFallback (`op=read-counts`)"
    alert_route: "L3 Better Stack `REPORTER_RE` mismatch -> `git-data-replication-signal.sh` READ_UNCLEAN exit 2 and L5 Sentry warning"
  - mode: "Quiet-window refuses a new session or repo clone/create/auto-sync on any entry route"
    detection: "In-surface pino WARN (`feature=quiet-window`, `op=refuse-http|refuse-new-session|refuse-first-message|auto-sync-skipped|auto-sync-gate-error|skip-supersede-abort|skip-supersede-abort-error`, `surface`, `userIdHash`) -> L3 Vector journald / Better Stack + `refused_since_last` counter"
    alert_route: "L3 Better Stack off-box positive refusal verification during Q1/Q2 freeze"
  - mode: "Lease holder DB read fails, returns malformed row, or host private IP is unresolved during peer-proxy routing"
    detection: "In-surface pino WARN (`feature=ws-handler`, `op=resolveSessionRoute.error|owner-unresolved|routing-unavailable`, `reason=lease-read-error|host-ip-unresolved`) -> L3 Vector journald / Better Stack + L5 Sentry (`feature=worktree_lease|control_plane_route|ws-handler`) + WS close 4003"
    alert_route: "L5 Sentry web-platform alert (`control_plane_route` / `worktree_lease`) and L3 Better Stack query"
  - mode: "Worktree lease census DB query fails, encounters malformed row, or detects live leases on fallback/unrecognized host IDs"
    detection: "In-surface pino WARN (`worktree_lease_census status=ok|unknown ... fallback_hetzner=<n> fallback_machine=<n> unrecognized=<n> host_source=<source> boot_id=<uuid|unknown> server_id=<digits|unknown>`) -> L3 Vector journald / Better Stack + L5 Sentry warnSilentFallback"
    alert_route: "L3 Better Stack lease census query during Q2/B1/B3/B4/B5 and L5 Sentry warning on status=unknown"
logs:
  where: "App container pino stdout -> journald -> Vector app_container_warn_filter (level >= 40) -> Better Stack Logs (`BS_CONTROL_TABLE`), plus Sentry breadcrumbs/events"
  retention: "Existing Better Stack Logs and Sentry retention; zero new log sinks or persistent stores"
discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 16m --grep agent_sessions_live= --limit 5"
  expected_output: "agent_sessions_live="
  credentials_required: "Doppler soleur/prd_terraform BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} — Better Stack Logs exposes no unauthenticated read surface, and no public endpoint proves host-local quiet-window reporter or worktree_lease_census WARN lines without SSH; a source grep proves only the emitters exist"
```

## Guard Contract

### Guard 1 — Quiet-Window Fail-Closed Flag & Zero-Exemption Gate

**Property.** No new agent session or workspace-mutating repo request is admitted when `new-sessions-paused` is paused, unconfigured (`no-client`), fell back to env mirror (`fallback`), stale (`stale`), or throwing (`error`), and no `QUIET_WINDOW_EXEMPT_USER_ID` account can ever bypass refusal.

**Assembly.** Every quiet-window admission decision flows through `readNewAgentSessionsPausedDetailed()` in `apps/web-platform/lib/feature-flags/server.ts` → `newAgentSessionsRefused()` in `apps/web-platform/server/quiet-window.ts` (asserted as the sole repo-wide call-site inventory by `test/quiet-window-wiring.test.ts` walking `server/`, `app/`, `lib/`, `components/`, `hooks/`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Return `{ status: "authoritative", paused: false }` from `readNewAgentSessionsPausedDetailed()` when `client() === null` or `_fallbackSnapshots.has(snap)` | RED (`feature-flags-new-sessions-paused.test.ts`, `quiet-window.test.ts`) |
| 2 | Re-introduce a 10-minute `_pausedLastKnown` cache returning `{ status: "authoritative", paused: false }` after TTL expiry + Flagsmith error | RED (`feature-flags-new-sessions-paused.test.ts`) |
| 3 | Re-introduce `QUIET_WINDOW_EXEMPT_USER_ID` bypass returning `false` when `opts.userId === process.env.QUIET_WINDOW_EXEMPT_USER_ID` | RED (`quiet-window.test.ts`, `quiet-window-http.test.ts`, `setup-route-quiet-window.test.ts`, `agent-runner-quiet-window.test.ts`, `cc-dispatcher-quiet-window.test.ts`) |
| 4 | Add a second ungated `newAgentSessionsRefused(` call site or re-add bare `isNewAgentSessionsPaused` export after a compliant first | RED (`quiet-window-wiring.test.ts` repo-wide walk + `feature-flags-new-sessions-paused.test.ts`) |
| 5 | Harness / dispatch check: mutate `test/quiet-window-wiring.test.ts` directory walk to scan `[]` (0 files) so the call-site floor sees 0 matches | RED (non-empty `expected` map equality fails) |
| 6 | Must-PASS non-canonical input: Flagsmith returns authoritative `{ status: "authoritative", paused: false }` while `FLAG_NEW_SESSIONS_PAUSED=1` env mirror is stale-high | PASS (`newAgentSessionsRefused()` returns `false`, session admitted) |

### Guard 2 — Entry-Route In-Flight Tracking & Background Handoff Window

**Property.** Every session-start and repo-clone/create entry route keeps `inFlightStartCount() >= 1` from strictly before its quiet-window gate through completion (including `POST /api/repo/setup`'s unawaited background `provisionWorkspaceWithRepo` clone and `triggerHeadlessSync`), and releases deterministically on every return or throw path.

**Assembly.** All 6 entry chokepoints (`server/agent-runner.ts:startAgentSession`, `server/agent-runner.ts:sendUserMessage`, `server/cc-dispatcher.ts:dispatchSoleurGo`, `app/api/repo/setup/route.ts:POST`, `app/api/repo/create/route.ts:POST`, `server/auto-sync-trigger.ts:triggerHeadlessSync`, plus `server/ws-handler.ts:handleMessage` pending first-message branch) acquire `trackSessionStart()` before the quiet-window gate and release in `finally` / background `.finally()`, verified both behaviorally inside the in-flight window and structurally by `test/quiet-window-wiring.test.ts`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | REORDER: move `trackSessionStart()` in `app/api/repo/setup/route.ts` or `ws-handler.ts` to *after* `await quietWindowRefusal(...)` / `await newAgentSessionsRefused(...)` | RED (`setup-route-quiet-window.test.ts` / `ws-handler-freeze-admission.test.ts` observing `inFlightStartCount()` while gate promise is pending + `quiet-window-wiring.test.ts` index-order pin) |
| 2 | LIFETIME WINDOW: release `releaseStart()` synchronously when `POST /api/repo/setup` returns `200 { status: "cloning" }` instead of holding until background `provisionWorkspaceWithRepo` + `triggerHeadlessSync` `.finally()` | RED (`setup-route-quiet-window.test.ts` observing `inFlightStartCount() >= 1` after `POST` resolves while clone promise is still pending, then `0` after clone + sync settle) |
| 3 | Add a second entry path (e.g. `POST /api/repo/create`) without a `finally` release after a compliant `POST /api/repo/setup` | RED (`create-route-quiet-window.test.ts` leak check on throw + `quiet-window-wiring.test.ts` per-entry loop) |
| 4 | Dispatch/harness check: skip the `setup-route-quiet-window.test.ts` pending-clone assertion (read `inFlightStartCount()` only after `await` settles) | RED (explicit mid-window probe inside deferred `provisionWorkspaceWithRepo` + `triggerHeadlessSync` mocks required by test) |
| 5 | Must-PASS non-canonical input: `POST /api/repo/setup` hits `WorkspaceReapInProgressError` in the background clone `.catch()` arm | PASS (`inFlightStartCount()` returns to `0` via `.finally()` without leaking) |

### Guard 3 — Quiet-Window `WARN+` Telemetry, Non-Zero Unknown Counts & `REPORTER_RE` Fail-Closed Parity

**Property.** Every quiet-window refusal, skip, reporter tick, thrown `readCounts()`, and invalid count emits a pino `warn` (`level >= 40`) line carrying zero raw `userId`/`conversationId`, and any invalid/thrown count or `status: "unknown"` flag read emits literal `unknown` tokens rejected by `REPORTER_RE` in `scripts/followthroughs/git-data-replication-signal.sh`.

**Assembly.** All 7 refusal/skip log emitters (`quiet-window-http.ts`, `auto-sync-trigger.ts`, `ws-handler.ts` x2, `agent-runner.ts` x2, `cc-dispatcher.ts`), `formatLiveSessionsLine()` / `emitOnce()` in `server/quiet-window.ts`, and `REPORTER_RE` in `scripts/followthroughs/git-data-replication-signal.sh`, verified by `test/quiet-window.test.ts`, `test/quiet-window-wiring.test.ts`, and repo-wide `test/git-data-reporter-line-parity.test.ts`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Downgrade any of the 7 refusal/skip logs (or a second call site after a compliant first) from `warn` to `info` | RED (`quiet-window-wiring.test.ts` level pin + `quiet-window-http.test.ts` / `cc-dispatcher-quiet-window.test.ts` / `agent-runner-quiet-window.test.ts` / `auto-sync-trigger.test.ts` / `ws-handler-freeze-admission.test.ts`) |
| 2 | Restore `safeCount()` coercing `NaN`, `-3`, `Infinity`, or `1.5` to `0`, or silently `return` in `emitOnce` when `readCounts()` throws | RED (`quiet-window.test.ts` + `git-data-reporter-line-parity.test.ts` negative parity assertions) |
| 3 | Emit `new_sessions_paused=1` (instead of `new_sessions_paused=unknown`) when `readNewAgentSessionsPausedDetailed()` returns `{ status: "unknown", reason: "fallback" }` | RED (`quiet-window.test.ts` + `git-data-reporter-line-parity.test.ts`) |
| 4 | Dispatch/harness check: remove `test/git-data-reporter-line-parity.test.ts` from `REPO_WIDE_SUITES` or weaken `REPORTER_RE` extraction regex | RED (`test/repo-wide-containment.test.ts` + `git-data-reporter-line-parity.test.ts` non-vacuity assertions) |
| 5 | Must-PASS non-canonical input: valid large counts at cap (`5e9` integer -> capped at `1_000_000_000`) with `{ status: "authoritative", paused: true }` | PASS (`formatLiveSessionsLine` matches `REPORTER_RE` and `liveExtractRe()`) |

### Guard 4 — Lease Holder Read, Null-Private-IP Self-Proxy & WS Route Fail-Closed Boundary

**Property.** No inbound WebSocket session falls back to local serve or proxies to a peer when `readWorktreeLeaseHolder` errors/sees a malformed row, `resolveSessionRoute` throws, or `readHostPrivateIp() === null` on a peer-owned lease; every such case fails closed with `WS_CLOSE_CODES.ROUTING_UNAVAILABLE` and a `warn` log.

**Assembly.** `readWorktreeLeaseHolder()` in `server/worktree-write-lease.ts` → `resolveSessionRoute()` in `server/session-router.ts` → post-auth placement block in `server/ws-handler.ts:handleConnection`, verified by `test/worktree-lease-holder-read.test.ts`, `test/session-router.test.ts`, and `test/ws-handler-freeze-admission.test.ts`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Return `{ status: "cold" }` instead of `{ status: "error" }` on a Supabase error or `NaN` `heartbeat_at` in `readWorktreeLeaseHolder` | RED (`worktree-lease-holder-read.test.ts` + `session-router.test.ts`) |
| 2 | Restore `{ decision: "proxy" }` when `readHostPrivateIp() === null` (empty or `0.0.0.0`) on a peer-owned lease in `session-router.ts` | RED (`session-router.test.ts` null-IP fail-closed test) |
| 3 | Restore `route = { decision: "local", reason: "cold" }` inside `ws-handler.ts` `catch (routeErr)` or omit `routing-unavailable` handling after handling `owner-unresolved` | RED (`ws-handler-freeze-admission.test.ts` + TypeScript exhaustive check) |
| 4 | Harness check: mock `readWorktreeLeaseHolder` returning bare `null` instead of discriminated union in `session-router.test.ts` | RED (TypeScript compile error + runtime fail-closed tests) |
| 5 | Must-PASS non-canonical input: peer `"web-2"` holds live lease at `"10.0.1.11"` while this host (`"web-1"`) has distinct `SOLEUR_HOST_PRIVATE_IP="10.0.1.10"` | PASS (`resolveSessionRoute` returns `{ decision: "proxy", ownerHostId: "web-2", ownerAddress: "10.0.1.11" }`) |

### Guard 5 — PII-Free Lease Census & `host_identity` Boot Join

**Property.** `readWorktreeLeaseCensus()` and `formatWorktreeLeaseCensusLine()` classify live leases across verified `var.web_hosts` keys (`"web-1"`, `"web-2"`), fallback `SOLEUR_HOST_ID` values (`"hetzner-<id>"`/`"machine-<hex>"`), and `unrecognized` host IDs joined to `host_identity` boot source + `boot_id` + numeric server ID, failing closed to `status=unknown` on DB/row errors and never selecting or emitting `userId`, `worktree_id`, `workspace_id`, or raw unrecognized `host_id`s.

**Assembly.** `hostIdentityBootReport()` (`server/host-identity.ts`) + `readWorktreeLeaseCensus()` / `formatWorktreeLeaseCensusLine()` (`server/worktree-write-lease.ts`) + `startQuietWindowReporter` wiring (`server/quiet-window.ts`, `server/index.ts`), verified by `test/host-identity.test.ts`, `test/host-identity-boot-wiring.test.ts`, `test/worktree-lease-holder-read.test.ts`, and `test/quiet-window.test.ts`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `workspace_id` or `worktree_id` to `.select(...)` in `readWorktreeLeaseCensus()` or interpolate a raw `unrecognized` `host_id` into `formatWorktreeLeaseCensusLine()` | RED (`worktree-lease-holder-read.test.ts` select-column assertion + zero-PII/no-raw-host-id assertion) |
| 2 | Map a DB error or malformed `heartbeat_at` row in `readWorktreeLeaseCensus()` to `liveTotal: 0` (`status: "ok"`) instead of `{ status: "unknown" }` | RED (`worktree-lease-holder-read.test.ts` negative census tests) |
| 3 | Drop fallback `machine-<hex>` classification after classifying `"web-1"`/`"web-2"` and `"hetzner-<id>"` (second-member omission) | RED (`worktree-lease-holder-read.test.ts` multi-class census fixture) |
| 4 | Break `server/index.ts` `const boot = hostIdentityBootReport()` zero-arg wiring or enable `readLeaseCensus` on a deploy canary (`SOLEUR_PROXY_BIND=""`) | RED (`host-identity-boot-wiring.test.ts` + `quiet-window-wiring.test.ts` / `host-identity.test.ts`) |
| 5 | Must-PASS non-canonical input: live rows split across `"web-1"`, `"web-2"`, `"hetzner-123931471"`, `"machine-0123456789ab"`, and an expired tombstone row | PASS (expired row excluded; 4 live rows classified into exact counts; `boot_id` and `server_id` joined cleanly) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] Replace bare-boolean `isNewAgentSessionsPaused()` with a discriminated detailed reader in `apps/web-platform/lib/feature-flags/server.ts` mirroring `readRuntimeFlagDetailed`/`readCredentialBrokerFlagDetailed`: `{ status: \"authoritative\"; paused: boolean } \| { status: \"unknown\"; reason: \"no-client\" \| \"fallback\" \| \"stale\" \| \"error\" }` (no silent 10-minute stale fallback or env-mirror fail-open on quiet-window admission)." | Phase 1; Files to Edit #1, #14, #15; Guard 1 | mapped |
| 2 | "[brief] Harden `apps/web-platform/server/quiet-window.ts`: Fail-closed `newAgentSessionsRefused()` on `status === \"unknown\"` or throw; remove synthetic exemption (`QUIET_WINDOW_EXEMPT_USER_ID`) bypass so `exemptConfigured=false` and no exempt account passes the freeze." | Phase 1; Files to Edit #2, #16, #18; Guard 1 | mapped |
| 3 | "[brief] Emit quiet-window telemetry at `WARN+` (`level >= 40`) to clear Vector `app_container_warn_filter` — including when `readCounts()` throws (do NOT silently skip `emitOnce`) and on all refusal logs (`quiet-window-http.ts`, `auto-sync-trigger.ts`, `ws-handler.ts`, `agent-runner.ts`, `cc-dispatcher.ts`)." | Phases 1–3; Files to Edit #2, #3, #4, #7, #10, #11, #16, #17, #18, #21, #22, #23; Guard 3 | mapped |
| 4 | "[brief] Do not silently map invalid/NaN/negative/non-finite session counts to `0` (`UNKNOWN` / fail-closed telemetry; verify parity with `apps/web-platform/test/git-data-reporter-line-parity.test.ts` and `scripts/followthroughs/git-data-replication-signal.sh`)." | Phase 1; Files to Edit #2, #16, #19; Guard 3 | mapped |
| 5 | "[brief] Close all fail-open catch/fallback/untracked-start gaps across entry routes and session/lease paths: `auto-sync-trigger.ts`, `quiet-window-http.ts`, `app/api/repo/setup/route.ts` (keeping tracked start alive across unawaited background `provisionWorkspaceWithRepo` clone through completion and `triggerHeadlessSync`), `app/api/repo/create/route.ts`, `ws-handler.ts`, `worktree-write-lease.ts`, `session-router.ts`, `agent-runner.ts`, `cc-dispatcher.ts`." | Phases 2–3; Files to Edit #3–#11, #17, #18, #20–#25, #27; Files to Create #1–#2; Guards 2 & 4 | mapped |
| 6 | "[brief] Add/extend lease census across verified `var.web_hosts` keys (`\"web-1\"`, `\"web-2\"`) and fallback `SOLEUR_HOST_ID` values (`\"hetzner-<id>\"`/`\"machine-<hex>\"`) joined to `host_identity` boot source + `boot_id`/numeric server ID, plus positive/negative unit/integration tests and observability signal coverage (extending existing readers/tests rather than creating a generic collector)." | Phase 4; Files to Edit #2, #8, #12, #13, #16, #24, #26; Guard 5 | mapped |
| 7 | "[brief] Implement Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) ... non-destructive, NO infra/Terraform/workflow/legal-doc/alert-SQL edits, NO cloud/prod mutations; check `soleur:gdpr-gate` requirements and note mandatory CLO diff re-review before merge (CLO M6 from PR #14414)." | Overview; GDPR & Compliance Review; Acceptance Criteria | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/lib/feature-flags/server.ts` + `test/feature-flags-new-sessions-paused.test.ts` | Ask 1 | asked |
| `apps/web-platform/server/quiet-window.ts` + `test/quiet-window.test.ts` + `test/quiet-window-wiring.test.ts` + `test/git-data-reporter-line-parity.test.ts` | Asks 2, 3, 4, 6 | asked |
| `apps/web-platform/server/quiet-window-http.ts` + `test/quiet-window-http.test.ts` | Asks 3, 5 | asked |
| `apps/web-platform/server/auto-sync-trigger.ts` + `test/server/auto-sync-trigger.test.ts` | Asks 3, 5 | asked |
| `apps/web-platform/app/api/repo/setup/route.ts` + `test/setup-route-quiet-window.test.ts` | Ask 5 | asked |
| `apps/web-platform/app/api/repo/create/route.ts` + `test/create-route-quiet-window.test.ts` | Ask 5 | asked |
| `apps/web-platform/server/ws-handler.ts` + `test/ws-handler-freeze-admission.test.ts` + `test/ws-handler-proxied-attach.test.ts` | Asks 3, 5 | asked |
| `apps/web-platform/server/worktree-write-lease.ts` + `test/worktree-lease-holder-read.test.ts` | Asks 5, 6 | asked |
| `apps/web-platform/server/session-router.ts` + `test/session-router.test.ts` | Ask 5 | asked |
| `apps/web-platform/server/agent-runner.ts` + `test/agent-runner-quiet-window.test.ts` | Asks 3, 5 | asked |
| `apps/web-platform/server/cc-dispatcher.ts` + `test/cc-dispatcher-quiet-window.test.ts` | Asks 3, 5 | asked |
| `apps/web-platform/server/host-identity.ts` + `server/index.ts` + `test/host-identity.test.ts` | Ask 6 | asked |
| `apps/web-platform/test/setup-node.ts` | — | inferred — justification: global Vitest setup deletes `FLAGSMITH_ENVIRONMENT_KEY`, so 89 unrelated unit suites would fail closed under Ask 1 without a partial mock (CTO Fork T1; mirrors existing `@/server/host-git` precedent) |
| `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` `125 -> 126`) | — | inferred — justification: CI G1 gate (`preflight-discoverability-test.test.ts`) counts plans carrying `discoverability_test.credentials_required` and fails red unless the baseline pin moves in the same PR |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `plugins/soleur` (1-line baseline pin only)
- Planned files: 30 (28 edited + 2 created) | Estimated changed lines: ~780
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (planned file count is 30 > 25 solely because 15 of the 30 files are existing test suites pinning the old fail-open/exempt/`info`-log contracts that must move atomically in lockstep with the 13 production modules so CI stays green at every merge boundary; PR #14414 explicitly scoped `web1-freeze-admission-prerequisite` as one cohesive application vehicle whose single merge SHA feeds the replacement identity tuple)

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (Discriminated flag reader — `apps/web-platform/lib/feature-flags/server.ts:readNewAgentSessionsPausedDetailed`):** Bare-boolean `isNewAgentSessionsPaused()` and the 10-minute `_pausedLastKnown` hold are removed; `readNewAgentSessionsPausedDetailed()` returns `{ status: "authoritative"; paused: boolean }` only on a fresh Flagsmith response and `{ status: "unknown"; reason: "no-client" | "fallback" | "stale" | "error" }` on missing client, cold fallback, expired stale fallback, or error.
- [ ] **AC2 (Fail-closed gate & zero exemption — `apps/web-platform/server/quiet-window.ts:newAgentSessionsRefused`, `exemptionConfigured`):** `newAgentSessionsRefused()` returns `true` on every `status === "unknown"` or thrown error; `QUIET_WINDOW_EXEMPT_USER_ID` exempts nobody; `exemptionConfigured()` always returns `false` (warning once with length only if set).
- [ ] **AC3 (`WARN+` telemetry & non-zero unknown counts — `apps/web-platform/server/quiet-window.ts:formatLiveSessionsLine`, `emitOnce` + all 7 refusal/skip sites):** All quiet-window refusal/skip logs emit at pino `warn` (`level >= 40`) with hashed `userIdHash` only; `emitOnce` still emits at `warn` when `readCounts()` throws; invalid/NaN/negative/non-finite/non-integer counts and `status: "unknown"` flags emit literal `unknown` tokens rejected by `REPORTER_RE` in `scripts/followthroughs/git-data-replication-signal.sh`, while valid authoritative readings match `REPORTER_RE` and `liveExtractRe()`.
- [ ] **AC4 (Entry-route `trackSessionStart()` & fail-closed admission — `auto-sync-trigger.ts`, `quiet-window-http.ts`, `app/api/repo/{setup,create}/route.ts`, `ws-handler.ts`, `agent-runner.ts`, `cc-dispatcher.ts`):** Every entry route registers `trackSessionStart()` strictly before its quiet-window gate with deterministic `finally` release; `POST /api/repo/setup` keeps its tracked start alive across the unawaited background `provisionWorkspaceWithRepo` clone through completion and `triggerHeadlessSync`; `auto-sync-trigger.ts` fails closed to `"skipped-quiet-window"` on gate error; `quiet-window-http.ts` returns `503` on throw; `ws-handler.ts` `abortActiveSessionUnlessPaused` fails closed without aborting on throw.
- [ ] **AC5 (Fail-closed lease read & session routing — `worktree-write-lease.ts:readWorktreeLeaseHolder`, `session-router.ts:resolveSessionRoute`, `ws-handler.ts:handleConnection`):** `readWorktreeLeaseHolder` returns `{ status: "live" | "cold" | "error" }` (treating DB errors and malformed rows as `error`); `resolveSessionRoute` returns `{ decision: "routing-unavailable", reason: "lease-read-error" }` on lease error and `{ decision: "routing-unavailable", reason: "host-ip-unresolved", ownerHostId }` when `readHostPrivateIp() === null` on a peer-owned lease; `ws-handler.ts` closes with `WS_CLOSE_CODES.ROUTING_UNAVAILABLE` + `warn` log on `catch (routeErr)`, `owner-unresolved`, and `routing-unavailable`.
- [ ] **AC6 (PII-free lease census joined to `host_identity` boot source — `host-identity.ts`, `worktree-write-lease.ts`, `quiet-window.ts`, `server/index.ts`):** `hostIdentityBootReport()` stays 0-arg callable and appends `boot_id=<uuid|unknown> server_id=<digits|unknown>`; `readWorktreeLeaseCensus()` selects only `host_id, heartbeat_at`, classifies `"web-1"`, `"web-2"`, other roster keys, `hetzner-<id>`, `machine-<hex>`, and `unrecognized`, fails closed to `status: "unknown"` on DB/row error, and `server/index.ts` wires it into `startQuietWindowReporter` only when `isProdHostRun()` is true.

### Non-Functional Requirements

- [ ] **NFR1 (Zero PII / DSAR preservation):** Zero raw `userId`, `worktree_id`, `workspace_id`, `conversationId`, or `QUIET_WINDOW_EXEMPT_USER_ID` values appear in any pino `warn` payload or `worktree_lease_census` query/output.
- [ ] **NFR2 (Scope & issue discipline):** Zero edits to Terraform, cloud-init, GitHub Actions workflows, alert SQL, or legal docs; zero auto-close keywords for `#14081` anywhere (always `Ref #14081`).
- [ ] **NFR3 (Type safety & lint):** `npx next typegen && npx tsc --noEmit`, `npm run lint`, and `npm run build` pass in `apps/web-platform`.

### Quality Gates

- [ ] All affected Vitest `unit` and `repo-wide` suites pass (`test-all.sh` `webplat` shard + `git-data-replication-signal.test.sh` + `git-data-cutover-access.test.sh` + `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` with `BASELINE_DECLARED_PROBES` bumped `125 -> 126`).
- [ ] `soleur:gdpr-gate` runs at `soleur:work` Phase 2 exit; mandatory **CLO M6 diff re-review** + CPO + `user-impact-reviewer` + `typescript-reviewer` + `observability-coverage-reviewer` pass before merge.

## Domain Review

**Domains relevant:** engineering, legal, product

### Engineering

**Status:** reviewed
**Assessment:** Governed by PR #14414 CTO rulings (conflict rulings items 1–12 & follow-up items 1–9) plus five Vehicle #3 CTO technical rulings (T1–T5, 2026-12-22) recorded in `knowledge-base/project/specs/feat-one-shot-14081-web1-freeze-admission-prerequisite/decision-challenges.md`.

### Legal

**Status:** reviewed (pre-implementation; CLO M6 diff re-review mandatory before merge)
**Assessment:** `soleur:gdpr-gate` Phase 2.7 check completed with zero Critical findings, zero new schema/PII/processors, and preserved `worktree_write_lease` Art. 17 DSAR exclusion. Mandatory `soleur:legal:clo` diff re-review (CLO M6 from PR #14414) gates merge before production deployment because `app/api/repo/{setup,create}/route.ts` are regulated-data paths and `WARN+` promotion newly ships pseudonymized refusal and lease-census lines to Better Stack.

### Product/UX Gate

**Tier:** none (no UI surface touched; `brand_survival_threshold: single-user incident` triggers CPO sign-off and `user-impact-reviewer` at review/ship)
**Decision:** reviewed
**Agents invoked:** none (non-UI backend/route-handler hardening only)
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **TS1 (`unit` — `feature-flags-new-sessions-paused.test.ts`):** Given `FLAGSMITH_ENVIRONMENT_KEY` unset (with `FLAG_NEW_SESSIONS_PAUSED=0` or `"1"`), when `readNewAgentSessionsPausedDetailed()` runs, then it returns `{ status: "unknown", reason: "no-client" }`.
- **TS2 (`unit` — `feature-flags-new-sessions-paused.test.ts`):** Given Flagsmith answered `paused: false` once and then times out after `CACHE_TTL_MS` (31s), when `readNewAgentSessionsPausedDetailed()` runs, then it returns `{ status: "unknown", reason: "stale" }` (never `{ status: "authoritative", paused: false }` from a 10-minute hold); on a cold-start Flagsmith timeout with no prior authoritative read, it returns `{ status: "unknown", reason: "fallback" }`; on an unexpected throw, `{ status: "unknown", reason: "error" }`.
- **TS3 (`unit` — `quiet-window.test.ts`):** Given `readNewAgentSessionsPausedDetailed()` returns `{ status: "unknown", reason: r }` for each `r` in `["no-client", "fallback", "stale", "error"]` or rejects, when `newAgentSessionsRefused({ userId })` runs, then it returns `true`, logs at `warn`, calls `warnSilentFallback`, and increments `refused_since_last` (except when `observe: true`).
- **TS4 (`unit` — `quiet-window.test.ts`, `quiet-window-http.test.ts`, `setup-route-quiet-window.test.ts`, `agent-runner-quiet-window.test.ts`, `cc-dispatcher-quiet-window.test.ts`):** Given `QUIET_WINDOW_EXEMPT_USER_ID` is set to a valid lowercase UUID and `new-sessions-paused` is authoritative `true`, when that exact `userId` calls every entry route, then every route refuses (503 or `QUIET_WINDOW_MESSAGE`), `exemptionConfigured()` returns `false` (warning once with `length` only), and the reporter payload sets `exemptConfigured: false`.
- **TS5 (`unit` — `quiet-window.test.ts`, `git-data-reporter-line-parity.test.ts`):** Given `readCounts()` throws OR returns `NaN`, `-1`, `Infinity`, or `1.5`, OR `readNewAgentSessionsPausedDetailed()` returns `{ status: "unknown", reason: "fallback" }`, when `startQuietWindowReporter` ticks / `formatLiveSessionsLine` runs, then a pino `warn` line IS emitted containing literal `unknown` tokens, `REPORTER_RE.test(line)` is `false`, and valid authoritative integer counts still pass `REPORTER_RE.test(line) === true` and `liveExtractRe()`.
- **TS6 (`integration` — `setup-route-quiet-window.test.ts`):** Given `POST /api/repo/setup` passes the quiet-window gate with a deferred `provisionWorkspaceWithRepo` and deferred `triggerHeadlessSync`, when `POST` returns `200 { status: "cloning" }`, then `inFlightStartCount()` is `>= 1` while the gate awaits, stays `>= 1` while the background clone and `triggerHeadlessSync` are in flight, and returns to `0` after completion (and also after `WorkspaceReapInProgressError`, clone error, or 503 early return).
- **TS7 (`integration` — `create-route-quiet-window.test.ts`):** Given `POST /api/repo/create` receives a request while the gate promise is pending, then `inFlightStartCount()` is `>= 1` before the gate resolves and returns to `0` on `503` refusal, `200` success, and thrown error.
- **TS8 (`unit` — `server/auto-sync-trigger.test.ts`):** Given `seams.newAgentSessionsRefused` rejects (or dynamic import fails), when `triggerHeadlessSync` runs, then `inFlightStartCount()` is `>= 1` during the check and `0` in `finally`, outcome is `"skipped-quiet-window"`, zero DB inserts and zero `startAgentSession` calls happen, and both `logger.warn` and `warnSilentFallback` fire.
- **TS9 (`unit` — `worktree-lease-holder-read.test.ts`, `session-router.test.ts`):** Given `worktree_write_lease` returns a DB error or a row with `heartbeat_at: "not-a-date"` / `lease_generation: NaN`, when `readWorktreeLeaseHolder` runs, then it returns `{ status: "error", reason: "db-error" | "malformed-row" }` and `resolveSessionRoute` returns `{ decision: "routing-unavailable", reason: "lease-read-error" }`. Given a live peer holder in `SOLEUR_HOST_ROSTER` and `SOLEUR_HOST_PRIVATE_IP` is `""` or `"0.0.0.0"`, when `resolveSessionRoute` runs, then it returns `{ decision: "routing-unavailable", reason: "host-ip-unresolved", ownerHostId }`.
- **TS10 (`integration` — `ws-handler-freeze-admission.test.ts`):** Given `isGitDataStoreEnabled()` is true and `resolveSessionRoute` throws, returns `owner-unresolved`, or returns `routing-unavailable`, when a client authenticates, then `ws.close(WS_CLOSE_CODES.ROUTING_UNAVAILABLE, ...)` is called, `auth_ok` is NOT sent, and `log.warn` fires. Given a pending first message arrives, `inFlightStartCount()` is `>= 1` before `newAgentSessionsRefused` resolves and returns to `0` after refusal or dispatch handoff. Given `newAgentSessionsRefused` throws inside `abortActiveSessionUnlessPaused`, the in-flight legacy session is NOT aborted and `log.warn` + `warnSilentFallback` fire.
- **TS11 (`unit` — `host-identity.test.ts`, `worktree-lease-holder-read.test.ts`, `quiet-window.test.ts`):** Given live `worktree_write_lease` rows spanning `"web-1"`, `"web-2"`, `"hetzner-123931471"`, `"machine-0123456789ab"`, an unrecognized string `"raw-unrecognized-token"`, and an expired tombstone, when `readWorktreeLeaseCensus()` and `formatWorktreeLeaseCensusLine()` run joined to `hostIdentityBootReport()`, then all live classes are counted accurately, the expired row is excluded, the unrecognized raw token never appears in the formatted line, `select()` never requests `workspace_id`/`worktree_id`, and a DB error or malformed row emits `worktree_lease_census status=unknown ...` at `warn` level without disrupting `agent_sessions_live=...`.

### Regression & Wiring Tests

- **TS12 (`unit` — `quiet-window-wiring.test.ts`, `host-identity-boot-wiring.test.ts`):** All 7 quiet-window refusal/skip emitters log at `warn` (zero `info` calls), carry zero raw `userId`/`conversationId`, all 6 entry surfaces wrap their gate in `trackSessionStart()` + `finally`, zero references to `isNewAgentSessionsPaused` remain in `apps/web-platform/`, and `server/index.ts` preserves `const boot = hostIdentityBootReport()` and `isProdHostRun()` gating on `readLeaseCensus`.
- **TS13 (`integration` — `repo-wide` + bash parity):** `apps/web-platform/test/repo-wide-containment.test.ts`, `scripts/followthroughs/git-data-replication-signal.test.sh`, `apps/web-platform/infra/git-data-cutover-access.test.sh`, and `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` all pass green.

## References

- Related issue: Ref #14081 (never auto-close `#14081`)
- Parent planning record: draft PR #14414 (`2026-12-19-feat-web1-immutable-replacement-plan.md`, `decision-challenges.md`)
- Spec companions: `knowledge-base/project/specs/feat-one-shot-14081-web1-freeze-admission-prerequisite/{tasks.md,decision-challenges.md,research-insights.md}`
- Governing ADRs: `ADR-038`, `ADR-068`, `ADR-108`, `ADR-148`, `ADR-327`, `ADR-346`
