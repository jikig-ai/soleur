# ADR-064: Synthetic-principal live production-verification harness + fail-closed postmerge gate

- **Status:** Accepted
- **Date:** 2026-06-17
- **Issue:** #5452 (PR #5453); blocking-flip follow-up #5463; deferred fast-follows #5460 (plan-time executable AC), #5461 (fix-PR live-repro guard)
- **Supersession:** **partial-supersedes [ADR-049](./ADR-049-headless-visual-regression-gate.md)**, scoped to the realtime/server-commit-timing trigger class only (see below).
- **Lineage:** ADR-033 (credential-heavy real-stack execution — substrate Option C), ADR-044 (workspace-as-source-of-truth owner-gate), ADR-038 (workspace path id-shape), AP-009 (never delete user data — carve-out), AP-015 (always-enforce-workspace canary).

## Context

Fixes ship green (mock-verified + multi-agent-reviewed) and still reach the
non-technical operator broken. One rail bug got three fixes (#5391 → #5421 →
#5436), each passing unit tests AND review, none working in production. The
committed Playwright e2e suite drives `localhost` + **mock Supabase**, which
**structurally cannot** reproduce the realtime / server-commit-timing class: the
mock returns HTTP 200 on `/realtime/*` instead of upgrading the WebSocket, so the
"freshly-started conversation never appears in the Recent Conversations rail" bug
is invisible to it. The bug was found only by a headless browser driving the
**deployed** app with a **real session** (#5449/#5451). `/soleur:postmerge`
Phase 5 had a browser-verification step that **skipped-with-warning** when
Playwright MCP was unavailable — the punt that let the broken fixes pass.

## Decision

The merge pipeline authenticates to **prod** as a dedicated, persistent
**synthetic Supabase principal** (`live-verify@soleur.ai`) and performs **live,
conversation-scoped mutation** on qualifying PRs to verify the deployed
artifact — the only way to exercise the realtime/server-commit-timing class. The
harness (`apps/web-platform/scripts/live-verify/run.ts`) drives the deployed UI
via the chromium bundled in `@playwright/test` (no `playwright-core`, no
MCP-browser dependency), asserting a fresh conversation appears in the rail, then
tears it down. It is wired into `/soleur:postmerge` as a **path-triggered,
report-only** gate (Phase 5.5).

> **Superseded 2026-06-18 (#5463, PR #5576) for the gate posture:** the gate is BLOCKING, enforced by the
> `live-verify` job in `web-platform-release.yml`. The "report-only" wording in this section and
> in §Substrate records the v1 stage and is kept as history. See the 2026-10-18 amendment below.

### Partial-supersession of ADR-049 (load-bearing)

ADR-049 (Headless Visual-Regression Gate) mandates "runs with zero credentials,"
"no dev-signin, no live backend, no real credentials," and "the gate must never
point at a live/staging origin. If it ever does, re-trigger the gdpr-gate"
(ADR-049:27,35,62-63). This ADR **partial-supersedes ADR-049, scoped to the
realtime/server-commit-timing trigger class only** — CSS/structural visual diffs
stay on ADR-049's zero-cred mock gate. The new fact ADR-049 did not weigh:
realtime timing is invisible to mock-Supabase. **ADR-049's gdpr-gate clause is
armed** → `/soleur:gdpr-gate` was run inline at /work Phase 0 (output recorded in
the PR, AC6b).

### Verification mechanism — `I-action-send-free` (CTO ruling, 2026-06-17)

The plan's original deepen invariant was **I-message-free** ("start a fresh
conversation, assert it appears in the rail, NEVER send a message"). During /work
this was found **structurally vacuous** and routed to the `cto` agent for a
binding ruling. The contradiction:

- `conversations` rows are materialized **lazily on the first user message**
  (`server/ws-handler.ts:2164` — "Materialize pending conversation on first real
  message"; the INSERT is at `:2191`). Session-start only sets `session.pending`.
  A strictly message-free run produces **no `conversations` row**, so nothing
  enters the rail and the #5391/#5436 path is never exercised — a green
  message-free harness is false confidence.
- `messages` is **not** in the `supabase_realtime` publication (mig 039);
  `conversations` **is** (mig 034). The rail's realtime feed observes the
  `conversations` INSERT, which only the message path produces.

**Ruling (Option B, message-minimal):** the harness sends **exactly one benign
user message** through the browser UI (the only path that produces the rail's
realtime INSERT), then tears down. The WORM concern that motivated I-message-free
is narrower than stated: `action_sends.message_id → messages` is `NO ACTION`
(≈RESTRICT) with a WORM no-delete trigger (mig 051:103,144-154), but the **sole**
`action_sends` writer is `server/action-sends/write-action-send.ts` (agent
scope-gated action sends). A plain user message writes **no** `action_sends` row,
and the synthetic principal holds **zero `scope_grants`**, so the agent Send route
403s before `write-action-send.ts` can ever run — **no `action_sends` row is
reachable by construction**. The harness writes no `messages`/`action_sends` row
in code (the message is sent through the UI), keeping the structural greps
(AC2c) at zero.

## Binding invariants

- **I-allowlist:** exactly one synthetic principal; the gate asserts
  **ref (from anon JWT) before sign-in**, then **UID + email after sign-in**, all
  **before** the browser launch. `chromium.launch` is reachable only via a single
  function (`driveAndVerify`) that takes a `VerifiedPrincipal` branded type as a
  typed argument — a future refactor cannot bypass a boolean.
- **I-action-send-free** (supersedes I-message-free): the harness writes no
  `messages`/`action_sends` row in code; the principal has zero `scope_grants` so
  no WORM `action_sends` row is reachable; teardown asserts the principal has
  **0 `action_sends`** before deleting, else
  `CANT-RUN:CANT-TEARDOWN-has-action-sends+#5463` (escalate; never reap-next-run,
  never force-delete).
- **I-service-role-bootstrap-only:** the service role is used only at one-time
  **local** bootstrap (`scripts/bootstrap-live-verify.sh`, never in CI). The
  gate-run path never references `SUPABASE_SERVICE_ROLE_KEY` (AC2b); teardown runs
  as the synthetic user's **own** session (RLS).
- **I-teardown:** delete-by-conversation-id **with `user_id=<allowlisted UID>` as
  a mandatory predicate** (a no-op on an empty marker — AC2d). `messages` +
  `chat_attachments` CASCADE (mig 001:70 / 019:22); the concurrency slot is
  released first by archiving the conversation (fires the mig-036 slot-release
  trigger; `user_concurrency_slots` has no FK so a bare delete leaks it). A
  queryable `session_id = "live-verify:<run-id>"` marker lets the start-of-run
  reaper clean orphans from a crashed run (`conversations` has no title column).
- **I-blast-radius:** read-mostly + conversation-scoped mutation only, in a
  1-member personal workspace (ADR-044 owner-gate / AP-015 canary); never touches
  another user's data.
- **I-no-founder-context:** no BYOK/operator credentials beyond its own session
  (ADR-033 I2 mirror).
- **I-ephemerality:** session + raw captures destroyed at end of run; only a
  **redacted** RESULT summary is emitted (`scripts/live-verify/redact.ts` scrubs
  by structural location — WS-URL `access_token`/`apikey` params, `Authorization`
  headers, `sb-*-auth-token` cookies, `refresh_token` JSON keys, emails).

## Alternatives considered

- **(a) mock-only e2e** — rejected; cannot reproduce realtime (the status quo
  that let #5391/#5421/#5436 pass).
- **(b) operator's own account** — rejected (CLO impersonation/PII).
- **(c) preview-deploy target** — rejected: a preview points at **dev** Supabase
  (ADR-023), a different realtime backend, so it cannot reproduce the prod race.
- **(d) ADR-049's zero-cred mock-storageState gate** — rejected for this class
  (mock can't upgrade the WS).
- **(A) message-free, verify only the client conversation-created event** —
  rejected by the CTO ruling: does not exercise the server-commit/realtime path,
  so it cannot regression-guard the bug it exists for.

**Honest consequence:** this is a **detect-fast gate, not a prevent gate** — it
verifies post-merge, so a regression is briefly live. Prevention would need a
prod-realtime-pointing preview (separate, larger infra; deferred).

## Substrate (reconcile with ADR-033)

Report-only v1 lives in the agent-driven `/soleur:postmerge` skill (acceptable
for dark-launch observation per `wg-dark-launch-deploy-gates`). The **#5463
blocking flip is gated on re-homing the harness into a GitHub Action /
`workflow_dispatch`-from-`web-platform-release.yml` with a Sentry-observable
result** (ADR-033 Option C for credential-heavy real-stack execution) — **never a
boolean flip in an agent skill** (that would recreate the #4932
non-deterministic-blocking-gate class). This precondition is recorded on #5463.

### Inngest re-home considered and rejected (2026-06-17, CTO ruling)

The Inngest substrate was evaluated as an alternative to the GitHub-Action
re-home (#5487), on the basis that (a) the prod runner image already bakes
Chromium (`apps/web-platform/Dockerfile`; ADR-033 I4) and `cron-ux-audit.ts`
already drives a Playwright browser in-container, so "ubuntu-latest is the only
place with a working browser" no longer holds, and (b) Inngest functions already
run with Doppler `prd` secrets + Sentry in-process. **Rejected.**

A blocking deploy-gate requires a *deterministic, synchronous* signal *isolated
from the system under test*. An Inngest function produces an **asynchronous**
result, on the **same prod host** whose deploy is being gated; gating on it would
require the release workflow to poll a written verdict (a poll-with-timeout
fallback = silent-pass-or-flaky-block — the #4932 non-deterministic-blocking-gate
class this §Substrate already forbids), and it lets a browser-driving job perturb
the prod server under test. It would also couple a *mutating* synthetic-prod
session to the `cron-platform` concurrency slot shared with agent-loop crons. The
GH-Action's **exit-code-as-required-check** is deterministic and host-isolated.
This aligns with ADR-033 Option C's own scope-note: a job that must stay in an
ephemeral runner isolated from the long-lived app host keeps the GHA shape. The
hybrid (Inngest-runs / CI-polls) was rejected as combining both substrates' costs.

The recorded substrate (GitHub Action in `web-platform-release.yml`, ADR-033
Option C, Sentry-observable result) **stands unchanged.** Report-only v1 lands as
a `live-verify:` job in `web-platform-release.yml` (#5487, item 3 of the #5463
chain) — report-only by topology (no job `needs:` it) + `continue-on-error`, per
`wg-dark-launch-deploy-gates` — superseding the original `/soleur:postmerge`-skill
location named above for the report-only stage. The C4 edge "live-verify harness
→ deployed web-platform + prod Supabase" is unchanged in endpoints; its **driver**
is now the release workflow, not the agent-driven `/soleur:postmerge` skill. No
ADR-033 Option-set change.

### Runner browser + cookie shape (#5485)

Two harness-runnability facts pinned by a live MCP/system-Chrome repro (#5485):

- **Browser binary.** `run.ts` launches the bundled `@playwright/test` chromium
  by default. On a host whose OS that bundled browser does not support (the
  bundled `chrome-headless-shell` is then absent and `chromium.launch()` fails),
  set `LIVE_VERIFY_BROWSER_CHANNEL` (e.g. `chrome`) or `LIVE_VERIFY_BROWSER_PATH`
  (an explicit executable path, which wins over the channel) to point at a system
  browser. Both are **optional** — unset on ubuntu-latest CI, where the bundled
  chromium installs cleanly, so the GH-Action re-home substrate is unaffected.
  (Superseded 2026-12-08 for the runner image: the live-verify job is pinned to
  `ubuntu-24.04`; see Amendment 2026-12-08.) A
  launch failure now surfaces as the distinct, diagnosable
  `CANT-RUN:browser-launch:<error.name>` (fail-loud, never a silent fallback).
- **A server-side send REJECTION is CANT-RUN, not FAIL.** The harness subscribes
  to the app WS (`/ws`) and classifies the server `{type:"error"}` reply to the
  send: `CANT-RUN:rate-limited` (the `start_session` per-user/hour limiter,
  `server/start-session-rate-limit.ts`, rejected the session — `errorCode:
  "rate_limited"`) and `CANT-RUN:session-rejected` (the chat frame hit
  "Send start_session first" because the session never started). Both are
  environmental — the synthetic principal shares its per-hour budget across local
  runs and CI — so they must NOT collapse into the rail-regression `FAIL` (which,
  once the report-only→blocking flip lands, would block a legitimate deploy).
  Genuine `FAIL` is reserved for session-established-but-no-row (the rail-race
  class). The `session-rejected` match is the narrow "Send start_session first"
  hint, not a bare "No active session" (which also covers established-session
  drops → genuine FAIL).
- **Injected cookie `httpOnly: false` is load-bearing.** Client-guarded routes
  (`/dashboard/chat/new`, the gate path) hydrate the session via the
  `@supabase/ssr` BROWSER client, which reads the auth-token cookie from
  `document.cookie` — a path `httpOnly` blocks. Injecting `httpOnly: true` made
  the client guard win a hydration race and bounce to `/login` ~20% of runs
  (measured live); `httpOnly: false` was 5/5 clean and matches the proven
  cookie-injection references (`bot-signin.ts`, `e2e/global-setup.ts`). The
  earlier "cookie does not authenticate / lands on /login" framing was a partial
  diagnosis — auth works; the bug was the `httpOnly` flag + the missing runner
  browser. Locked by `test/live-verify/cookie-injection.test.ts`.

## Principle-register alignment

AP-001 (Terraform — aligned; `-target=` is a scoped bootstrap escape hatch),
AP-008 (Doppler — aligned), **AP-009 (never delete user data — carve-out:**
synthetic-principal rows are not user data; teardown is scoped to the allowlisted
UID), AP-015 (always-enforce-workspace — synthetic user is a 1-member personal
workspace; does not perturb the canary).

## C4 views

Container view: new edge **"live-verify harness → deployed web-platform (HTTPS) +
prod Supabase (auth)"**, `status: adopting`. To be reflected in the C4 model via
the `c4-edit` Concierge path (KB-write gated) as a follow-up; this ADR is the
authoritative record of the edge until then.

## Password rotation / revocation (runbook)

Leak response:

1. `terraform -chdir=apps/web-platform/infra apply -replace=random_password.live_verify_user`
   (mints a new password → republishes the Doppler `prd` secret).
2. `doppler run -p soleur -c prd -- bash apps/web-platform/scripts/seed-live-verify-user.sh`
   (idempotent admin password update for the synthetic UID).
3. `auth.admin` sign-out-all for the synthetic UID (revokes any live session).

## Consequences

- The realtime/server-commit-timing regression class gains a deployed-artifact
  backstop the mock suite structurally cannot provide.
- A persistent prod auth principal exists; its blast radius is bounded by the
  invariants above (allowlist code-gate, zero scope_grants, conversation-scoped
  teardown, RLS-only gate-run path) and its leak path is the rotation runbook.
- The mock-hermetic e2e suite is unchanged and stays CI-blocking for the model
  layer (Non-Goal: do not replace it).

## Amendment 2026-06-17 — seed must bind active workspace

**Status: Accepted (extension of the seed contract, not a reversal).**

The synthetic-principal seed (`apps/web-platform/scripts/seed-live-verify-user.sh`)
table contract now ALSO includes a `user_session_state` row
(`current_workspace_id` = the solo workspace, `current_organization_id` = that
workspace's org).

**Why.** Running the FULL (non-dry-run) harness path against prod never emitted
`RESULT: PASS` — it emitted `CANT-RUN:forURL` because no `conversations` row was
ever persisted for the synthetic UID (0 rows confirmed via the DB). The deployed
`createConversation` (`server/ws-handler.ts:851`) resolves `conversations.workspace_id`
through the **fail-loud** `resolveUserWorkspaceBinding` (`server/agent-session-registry.ts:288`),
which reads `user_session_state.current_workspace_id` and **THROWS**
`"Unable to resolve workspace binding for user — no durable binding found."`
(`:316-326`) when the user has no row — aborting the INSERT before any conversation
persists, so the app never navigates to `/dashboard/chat/<uuid>` and the rail never
materializes. `handle_new_user` (mig 053) provisions the org + workspace + owner
membership but **not** a `user_session_state` row (mig 060 only backfilled
migration-time users), so the binding was permanently absent for this principal.

**Why a direct table write, not the RPC.** The canonical writer
`set_current_workspace_id` (mig 079:256) derives the writer from `auth.uid()` and
`RAISE`s 28000 under a service-role caller (and EXECUTE is revoked from
`service_role`). The seed authenticates with the service-role key (no `auth.uid()`),
so it writes the row directly via the REST table endpoint
(`POST /rest/v1/user_session_state?on_conflict=user_id`,
`Prefer: resolution=merge-duplicates`) with the **same body the RPC would produce**
(`INSERT … ON CONFLICT (user_id) DO UPDATE`, mig 079:293-298). Service role bypasses
the SELECT-only RLS (mig 060:41-43); the table has no insert/update trigger and no
table-level `REVOKE … FROM service_role`. A bare `PATCH` would silently no-op (0 rows
match before the first run), so the upsert MUST be a POST.

This **more completely satisfies ADR-044** (which defines `current_workspace_id` in
`user_session_state` as THE active-workspace binding) for the synthetic principal; it
does not introduce or reverse any decision. Tracked by #5501; the live `RESULT: PASS`
de-risks #5463 item 4 (report-only → blocking flip).

## Amendment 2026-10-18 — the prod gate refuses to run when the principal holds a decryptable credential

**Status: Accepted (extends the invariants; reverses nothing).** Issue #10449.

An agent must not hand live verification to the operator ("start a Concierge session in the
web app"). The harness can verify LLM-free behaviour in prod through the blocking gate, but
only if the synthetic principal provably holds no credential that could spend. Three
invariants make that checkable and bound what a PASS means.

- **I-cannot-spend:** at launch, every `api_keys` row for the principal (any provider the
  table's CHECK allows) equals the seed's decrypt-poisoned sentinel (`encrypted_key`, `iv`,
  `auth_tag` exactly as `seed-live-verify-user.sh` inserts them, exported as `SENTINEL_KEY`
  and pinned against the seed by `gate.test.ts`), and no un-revoked `byok_delegations` row is
  visible to the principal.
  - **Delegation filter.** `revoked_at IS NULL` only: deliberately a SUPERSET of what
    `resolve_byok_key_owner` (migrations 083/084) treats as active, which also needs an
    unexpired, accepted delegation, so an expired or unaccepted row still counts (the safe
    direction). Revoked rows are excluded because the table is append-only and could never
    be cleared otherwise.
  - **Visibility.** The read uses the principal's own RLS session, never the service role, so
    "no delegation" means "none the principal can see". A delegation for a principal that is
    no longer a workspace member is invisible but unreachable: the resolver consults the
    caller's own key first, and this gate forces that key to exist and to be the poisoned
    sentinel.
  - **Where.** Inside `verifyPrincipal`, the only constructor of `VerifiedPrincipal` by
    convention (the type is structural), so the browser launch is unreachable without it. It
    runs under `--dry-run` because `main()` calls it first (pinned by a source-order test).
  - **Two failure classes (CTO ruling).** `cannot-spend-violated` (`api_keys-non-sentinel-row`,
    `byok_delegations-present`) means the principal holds spend authority: BLOCK=1 in the
    release workflow, `::error`. `cannot-spend-unverified` (`api_keys-unreadable`,
    `api_keys-empty`, `byok_delegations-unreadable`) means the check could not be performed:
    the throw still stops the launch, which is what delivers the safety property, so the
    classifier keeps BLOCK=0 (a red run adds no safety and would gate prod on an infra blip,
    per the CTO ruling and AP-021; the flip commit 2686235be9 likewise keeps pre-harness infra
    failures non-blocking while an unverifiable triggered run, `no-result-line`, stays
    BLOCK=1). A violation outranks "could not check": both reads happen unless a violating
    key row is already certain, so an empty or unreadable `api_keys` cannot mask a visible
    delegation. The BLOCK=0 on unverified is a deliberate fail-open of the red run only,
    never of the safety property. `CANT-TEARDOWN-has-action-sends` and the allowlist (wrong
    UID or email) throws stay BLOCK=0, unchanged.
  - **Visibility today.** The `::error` annotation on the run page and the job summary, plus
    the Sentry event (level `error`, tag `reason=<token>:<class>`, a closed vocabulary set
    only for the five real classes). Nothing alerts: no Sentry alert rule covers
    `gate=live-verify` at all (the older CANT-RUN classes are equally un-alerted), and the
    `reason` tag is the hook for one. Adding it is not a one-block change in this root (a
    unique `frequency_minutes`, the README and alert-reference counts, the live-fidelity and
    destroy guards, and an auto-apply to the production Sentry org on merge), so this change
    does not provide one. While `unverified` persists no release is live-verified.
  - Row contents are never logged; messages carry a class only, and `redact.ts` scrubs the
    ciphertext keys (JSON, `util.inspect` and query-string forms) as a backstop.
  - **Recovery.** `cannot-spend-unverified`: check the seed step ("live-verify principal may be
    stale"), the RLS and jti-deny state of the principal's session, and PostgREST health, then
    re-run the release job. `cannot-spend-violated`, with the service role from the local
    bootstrap path and the principal UID from Doppler `LIVE_VERIFY_EXPECTED_UID`:
    - delete the principal's non-sentinel `api_keys` rows (the seed never repairs an existing
      row). Deleting the sentinel row too is harmless: the next triggered release's seed step
      re-inserts it, and until then the gate reports `api_keys-empty` (BLOCK=0);
    - revoke any un-revoked delegation with `revoke_byok_delegation(p_delegation_id,
      p_actor_user_id, p_reason)`, where the actor must be the row's grantor, grantee or
      creator and the reason one of `grantor_revoke`, `grantee_decline`, `admin_revoke`.
  - **What the assembly covers.** The BYOK key chain (`api_keys` plus delegations), which is
    the chain `resolve_byok_key_owner` consults. It does not cover other tables a future
    feature could attach spend to (for example `email_inbox_routes`, `scope_grants`), and it
    attests stored state at launch, per triggered release, not continuously.
- **I-no-model-turn-in-prod:** the prod gate does not verify any outcome that needs a model
  turn. The non-dry-run path does send one message; the turn fails inside the app because the
  stored key cannot decrypt, and only that poisoned row stops a model call. Where a check
  needs traffic the gate cannot lawfully generate, the agent files a tracker naming the
  missing capability and never asks the operator to start a session (#10460 funded key,
  #10461 passive path).
- **I-egress-not-attested-by-gate:** a PASS does not attest Squid `%un` egress attribution or
  the real CONNECT path.
- **I-service-role-bootstrap-only, restated precisely:** it holds for `run.ts`, which never
  references the service role. It does not hold for the release job as a whole: the "Refresh
  the synthetic principal" seed step runs with the service role, and the harness step runs
  under `doppler run -c prd`, so the job environment carries the same config. This
  amendment does not widen that, and I-cannot-spend attests the principal's rows, not the
  job's environment.

**`qa-fixtures` contract (sketch, build deferred to #10450).** Extra personas exist only in
non-prod environments, with fresh orgs. `I-allowlist` stays exactly one prod principal.

**An agent-filed tracker is a repo write, not a prod write.** It needs no operator
authorisation and does not widen I-blast-radius. The flag flip and rollback stay operator-typed
([ADR-249](./ADR-249-operator-prod-writes-need-a-tty-ack-layered-with-credential-custody.md),
partly superseded by [ADR-264](./ADR-264-generated-operator-scripts-are-agent-run-in-stages.md)
for generated operator scripts only; `flag-create`, `flag-delete` and `flag-set-role` remain
TTY-gated, migration tracked #9387).

**Residual "report-only" mentions in this ADR** (Decision, §Substrate, the 2026-06-17
runner-browser section and amendment) were each reviewed and describe the v1 stage; they are
history, superseded for posture by the blockquote under §Decision. The flip to blocking is
PR #5576 (commit 2686235be9); run 27786435514 was the first real PASS that unblocked it.

## Amendment 2026-12-08 — live-verify runner pinned to ubuntu-24.04 (#13706)

**Status: Accepted (changes the runner, reverses nothing).**

**What broke.** The `live-verify` job ran on the floating `ubuntu-latest` label. When GitHub moved
that label to ubuntu-26.04, the lockfile's Playwright (1.58.2) had no chromium build for it.
`npx playwright install --with-deps chromium` failed, the harness step was skipped, and the
triggered release observed (run 47928496359) went red with `CANT-RUN:no-result-line` without
verifying anything; any triggered release would hit the same install failure. The cached
`playwright-core@1.58.2` platform list holds ubuntu20.04/22.04/24.04 only; 1.61.0 is the first
stable release that adds ubuntu26.04 (1.60.0 does not).

**Rejected: a platform override.** The QA skill's browser preflight
(`plugins/soleur/skills/qa/references/browser-preflight.md`, #6254) retries the install with
`PLAYWRIGHT_HOST_PLATFORM_OVERRIDE=ubuntu24.04-x64` on 26.04. That is a local-session workaround:
it fakes the platform at install time only, and runs a 24.04 browser build on an OS nobody tested
it on. A production verification gate needs the runner its browser was built for, so the job is
pinned instead.

**The pin.** `runs-on: ubuntu-24.04`. No step, `if:`, env or classification changed. The
host-isolation property in §Substrate is unchanged: it is still a GitHub-hosted runner, one
version back.

**Undo trigger (CTO ruling).** Move back to a 26.04 runner only when BOTH hold: the lockfile
Playwright supports `ubuntu26.04-x64`, moved in lockstep with the ci.yml `e2e` container tag and
digest, AND GitHub has announced the ubuntu-24.04 image's retirement. Tracked by #13753.

**Guards.** `plugins/soleur/test/playwright-host-runner-pin.test.sh` (its header states the
property and its accepted limits) and the follow-through probe
`scripts/followthroughs/live-verify-runner-pin-13706.sh`, which is enrolled on #13706 at ship and
closes it only when a job labelled exactly `ubuntu-24.04` ends its harness log on
`RESULT: PASS`.
