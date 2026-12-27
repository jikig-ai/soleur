---
title: "fix(approval): record chat approvals with the Owner's own browser session (first step of cohort limb iii)"
type: fix
date: 2026-12-24
slug: fix-approval-decide-boundary
branch: feat-one-shot-14596-approval-decide-boundary
issue: 14596
refs: [14596, 9601, 11534, 9603]
pr: 14613
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Record chat approvals with the Owner's own browser session (first step of cohort limb iii)

## Enhancement Summary

**Deepened on:** 2026-12-24. **Review seats (five):** security, user flow, simplicity, architecture, product. **Rulings:** CTO agent (twice), CLO agent (twice).

1. **The refresh of an email-code session moves to the browser** (row F5b). In the installed auth client a failed refresh deletes the session. Done in the route, it would have lost the decision and signed the Owner out.
2. **The sign-in method matters too** (row F7). PR-2 also checks how the session was signed in, and PR-1 measures it.
3. **A Deny would have left the requester's card on "waiting"** (row F8). The gate now sends that frame itself.
4. The card's second lock phase goes away, late answers cannot rewrite a final card, and the quiet-period probe can no longer pass on a rolled-back release.

> **Withheld detail (2026-12-24, Ref #14596).** The approval queue is on in production for every workspace. The decide path shares a process with the agent, and code discipline, not a boundary, separates them; ADR-309 says so under "Residual risk: sentinel discipline". PR-1 does not change that. A later pull request is planned to narrow the gap, not to close it. A fuller analysis, with the full rulings of the CTO and CLO agents, is held by the operator outside this public repository, because the gap is open in production (file dated 2026-12-24, SHA-256 `df2c4489b6f99bb4518e194f2e28b50a0e49fb87e132fc37d6e0dcf0b296428d`). The analysis comes from reading code. Nothing was tested in production, logs were not read, and no use is known; that is not a finding that there was none. Detail is published as the paths it describes are closed. The CLO agent reviews the withholding by 2027-01-31 at the latest.

## Overview

An Owner's approval is recorded by the database function `decide_approval`. The server can mint a database token for any user, with no user present, and the function accepts it. The agent's code runs in the same server process. So code on the agent's side that holds such a token can approve its own request.

The CTO agent ruled for a real check in the database: refuse any decision that carries a server-minted token (rows F1 to F9 in `knowledge-base/project/specs/archive/20261224-070006-feat-one-shot-14596-approval-decide-boundary/decision-challenges.md`). That check cannot ship first, because the chat card itself decides with a server-minted token today. Two PRs are needed:

| | PR-1 (this branch, #14613) | PR-2 (later, own plan and PR) |
|---|---|---|
| What | The chat card sends the decision over HTTP with the Owner's own browser session. Adds measurement. | A migration makes the database refuse server-minted tokens. The WebSocket decide path goes away. |
| Boundary? | **No.** It closes nothing. | **Yes, a narrow one:** a database-enforced check of the token's audience and of how the session was signed in. |
| Migration, secret, new principal | None | One migration, no secret, no new principal |
| Operator | Confirms before merge (live approval behaviour changes) | Typed go before merge (the merge runs the migration in production) |

**Limb (iii) is narrowed after PR-2, not closed. #14596 stays open** (`Ref`, never a closing keyword). What stays open is named in "What each option covers".

The queue is on in production for every workspace. PR-1 is live when it deploys.

## What was measured (code and migrations, 2026-12-24)

Nothing was measured in production. Paths are under `apps/web-platform/`.

**Who calls `decide_approval` today**

- Chat card: `lib/ws-client.ts` `sendApprovalDecide` sends an `approval_decide` frame. `server/ws-handler.ts` `case "approval_decide"` decides on `tenantFor(userId, "approval-decide")`, which is `getFreshTenantClient(userId)`. **The server mints that token.**
- Landing page: `components/approvals/approval-landing.tsx` posts to `app/api/approvals/[id]/decide/route.ts`, which decides on the cookie session. **That token is the Owner's own.**
- Both go through `server/approval/decide.ts`. The live function body is in migration `198_approval_request_vend_surfaces.sql`. It checks `auth.uid()`, a denied `jti` and `is_workspace_owner`. It does not look at the kind of token.

**What agent-side code in the same process can reach**

- A server-minted tenant client; ADR-309 says so under "Residual risk: sentinel discipline". Its token carries the audience `soleur-runtime`, set by `runtime_jwt_mint_hook` (latest body: migration `079_workspace_repo_ownership_schema.sql`). An Owner's browser session carries `authenticated`. This is the difference the database can check. `184_legal_acceptance.sql` already does so for legal acceptances (ADR-319).
- An audience check alone is not enough, so PR-2 also checks the sign-in method (row F7). The reasons are in the withheld analysis.

**Found on the way.** Migration 050 made the hook change the audience only when the server had left a mint marker. Migrations 060 and 079 re-created the hook without that condition. So, by the code, an Owner who signs in with an email code (`lib/auth/useOtpFlow.ts`) first gets a 10-minute token with the audience `soleur-runtime`. After its first refresh it is `authenticated`. PR-2 would refuse that Owner for up to 10 minutes. PR-1 therefore refreshes such a session once, in the browser, before it sends the decision, and logs the result.

## What each option covers

| Option | Stops | Does not stop | Cost | Ruling |
|---|---|---|---|---|
| **O1.** The database refuses every token whose audience is not `authenticated` or whose sign-in method is not on an allow-list; the browser decides with the Owner's session | Any code path or tool bug that holds a server-minted tenant client, the gate's client included. A server-minted token used at the database. | Code that deliberately uses the service-role key to mint a web session. Arbitrary code execution in the server. XSS. A stolen browser session. | One migration | **Chosen** (PR-2, prepared by PR-1) |
| **O2.** A separate decider process with its own database role and secret | On its own, little more than O1: it still trusts a token the service-role key can mint | The same list, until the service-role key leaves the agent's process | Secret, principal, host, deploy | Later, with O3 |
| **O3.** A passkey or browser-held key signs the approval, checked outside the agent's process | A service-role holder: it cannot make the signature | A page script altered by the same server, and enrolment, unless both are protected too | New sign-in step for every Owner; no migration creates a signature-checking extension today | Later, the end state |
| **O4.** Accept the gap on record | Nothing | Everything above | None | Not acceptable now (CLO, row L1) |
| Import sentinel (`test/approval/decide-boundary.test.ts`), today | A code change that imports the decide path by mistake | Anything at run time. **It is a tripwire, not a boundary.** | None | Kept |

## Operator decisions

These are the only questions for the operator. None is technical.

1. **Before PR-1 merges:** "Do you agree to merge a change to how approval clicks in chat are recorded, in every workspace? It does not yet stop the agent's side from approving its own request; that comes in a second change, at least a week later. This also adds one email alert in Sentry."
2. **One count, any time before PR-2:** "May the agent run one read-only production count of workspaces with more than one member, returning numbers only?" It does not block PR-1.
3. **Only if that count is above zero:** "Do you keep the queue on for those workspaces until PR-2, or switch it off for them?" The CTO agent must first write down what "off" falls back to. "Off" has not been shown to be safer.
4. **Before PR-2 merges:** a typed go for the migration.

## Design of PR-1

1. **One browser client for the decide endpoint.** New `lib/approval-decide-client.ts`, used by the chat and by the landing page (which has this code inline today). Steps:
   - Read the browser's own session. Only if its audience is `soleur-runtime`, call `auth.refreshSession()` once, for at most 5 seconds. The precedent is `components/dashboard/org-switcher-container.tsx`. If it times out or fails in a retryable way, send the decision anyway. If it fails for good, the auth client has deleted the session: the result is `signed_out`.
   - POST the decision and stop waiting after 20 seconds. That is below the button's 30-second watchdog (`PENDING_WATCHDOG_MS`), which would unlock without a message.
   - Return a closed result: `settled` (outcome, status, decided time), `stale` (409), `broker_off` (403 with that outcome), `signed_out`, or `failed`. `signed_out` covers a 401, a redirect to `/login` (`isRevocationBounce` in `lib/auth/revocation-bounce.ts`) and the typed refusal of Design 4. Everything else is `failed`: 404, 429, an unpaid workspace's 403, a redirect to the terms page, 5xx, a bad body, no network, no answer.
   - Report each `failed` or `signed_out` to Sentry under one op: a fixed message with one reason from a closed list, no error text and no body. These reports leave the browser only once #14616 is repaired.
2. **The chat card uses it.** `sendApprovalDecide` in `lib/ws-client.ts` becomes a promise and takes the card's `conversationId`. On an answer it dispatches the existing `approval_status` event. `stale` and `broker_off` dispatch `status: "pending"` with that outcome, as the WebSocket handler does now. If the socket is not open at that moment, the event carries `agentWaiting: false` and `agentWaitUnknown: true`, so the card makes no claim about the agent's wait. A late answer for a card that is not on screen changes nothing. The notification prompt appears only after `settled`.
   - `failed`: the existing line shows ("We couldn't confirm your decision. Reload to see this request's current state…"). No new text.
   - `signed_out`: the card unlocks and says "Your last click was not recorded. Sign in again to see this request's current state.", with a link to `/login` that leads back to the request. The page does not leave by itself, because the chat can hold a message that was not sent yet; in the chat the link opens a new tab. **Known limits,** from reading the code, not run. (a) When the auth client gives the session up, the dashboard's own sign-out listener (`use-sign-out.ts`, ADR-067) still goes to a bare `/login`: unsent text, the card's line and the way back to the request are lost. The listener is as before, but a click on the card can now cause this, because the click starts the refresh. The way back is its own issue (#14617). (b) In the installed web app the new tab may open outside the app window; no device was checked. If one is seen doing that, the link uses the same tab there.
3. **The card's lock becomes simpler.** `components/chat/approval-request-card.tsx` has a second phase that waits for a socket reply (`sentAt`, `awaitingReply`, `timedOut`, `APPROVAL_DECIDE_REPLY_TIMEOUT_MS`). Both callers now return only after the answer is applied, so this phase is removed. It can also lock the card again by mistake today. The error or sign-in line shows only while the card is still in the state in which the send failed. If the agent's frame settles the card, the line goes.
4. **The route.** `app/api/approvals/[id]/decide/route.ts` asks for no refresh.
   - The browser refreshes a short runtime session before it sends (Design 1).
   - It reads the session token once (`boundedAuthGetSession`) and logs two classes: the audience and the sign-in method. The two readers go to `lib/session-claims.ts`, the existing client-safe home for session claims, because the browser needs the first one too.
   - If the database refuses (42501) and the audience is `runtime`, it answers 403 `{ "error": "web_session_required" }` instead of 404. PR-1 needs this already: in PR-2 the migration lands before the new servers do.
   - After a recorded decision it wakes the waiting agent.
   - Its header comment says today that it "cannot wake the in-process waiter". That is rewritten.
5. **The waiter map is shared.** The `waiters` map in `server/approval/waiters.ts` moves to `globalThis` under `Symbol.for`, as in `server/agent-session-registry.ts`, because the route and the socket server are two bundles in one process. A wake is only a hint that causes one database read. If the request lands on the other host, the poll sees the decision within 5 to 12 seconds.
6. **Two channels, one card.** The agent can use an approval before the HTTP answer arrives, so `consumed` can come before `approved`. In `lib/chat-state-machine.ts` the `approval_status` case gets the rule that the `approval_request` case already has: a final status (`rejected`, `expired`, `consumed`) stays, and `approved` never goes back to `pending`. When the status of an event is refused this way, its outcome is used only if the card has none, and never if it is `stale` or `broker_off`. When an approval is taken back (`approved` and `rejected`, in either order), the answer to the earlier Approve is dropped, so the card does not say that this viewer denied it. A re-sent card keeps the mark "can no longer be used".
7. **The gate tells the requester about a Deny.** In `server/approval/gate-flow.ts`, `case "rejected"` after the wait gets `emitStatus(approvalId, "rejected", false)`. Approve already sends `consumed`. Today only the WebSocket path tells the requester.
8. **The WebSocket case keeps working** for tabs opened before the deploy. It logs each arrival that reaches the case. Its decide call and its wake line stay byte-identical, because rows `G1-WS1` to `G1-WS3` of `test/approval-guard1-mutation.test.sh` anchor on them.
9. **Log fields** (conditions in CLO rows L3 and L6). Closed values only. Never the token, a raw claim, a session id, a provider name.
   - `SOLEUR_APPROVAL_DECIDED` on HTTP gains `ui_surface` (`chat` or `unspecified`), `audience` (`web`, `runtime`, `other`) and `sign_in` (`oauth`, `otp`, `password`, `other`, `missing`). On the WebSocket side it gains `path=ws`.
   - New marker `SOLEUR_APPROVAL_DECIDE_RECEIVED`: approval id and `path=ws` only, written first in the WebSocket case.
   - `ui_surface` comes from the browser as the optional body field `uiSurface`. A signed-in user can forge it. It never authorises anything and is never called evidence.
   - `sign_in` exists only to size PR-2's allow-list. It is removed when PR-2 merges or by 2027-01-31, whichever is first.

**Known changes in behaviour, accepted by the CTO agent.** The requester, when that is another person than the Owner, is told by the gate and only while the agent waits. After a Deny, a revoke or an Approve that comes later, the requester's card stays old until a page reload; after an Approve they must ask the agent again. The same holds for the Owner's other tabs, also for the chat card whose sign-in link they followed: it keeps its line until the next click or a frame about the request.

## Downtime & Cutover

PR-1 takes nothing offline. The two servers switch one after the other. The HTTP route already exists on the old release and ignores an unknown body field. The new release still accepts the WebSocket frame.

| Browser tab | Old server | New server |
|---|---|---|
| Old (WebSocket) | works as today | works as today, arrival logged |
| New (HTTP) | works; the agent sees it by poll; a requester is not told of a Deny | works; the agent is woken on the same host |

No Owner who can sign in, has accepted the current terms and is not suspended for non-payment loses the ability to decide at any point. **Rollback:** deploy the previous image. No data and no schema changed. New tabs keep working against the old route.

## Outline of PR-2 (not in this branch; it gets its own plan)

PR-2's plan must first read the maintainer's private notes for #14596. PR-2 does not merge before #14616 is live or the server alerts on `web_session_required` (CTO agent, 2026-12-24).

- **Gate, all of it measured.** PR-1 is confirmed on both hosts. Then, for 7 days in a row:
  - zero WebSocket arrivals, whatever their outcome, and no decision line from an older release;
  - at least one chat decision over HTTP with outcome `decided` or `revoked` and audience `web`, so that the zero means something;
  - zero HTTP decisions with audience `runtime`, and zero refreshes that failed for good (read from Sentry; browser reports can be lost, so the server's line is the stronger signal);
  - a missing or lost browser report proves nothing: browser reports start only with #14616;
  - no sign-in class other than `oauth`, `otp` or `password` without an explanation.
  - If only the WebSocket zero is missing on 2027-01-24, PR-2 ships anyway: an old tab gets the "reload the page" text and nothing is recorded.
- **Migration** (next free number; 211 is the latest on `main` today). It re-creates the migration 198 body and adds a refusal with SQLSTATE `42501` unless `auth.jwt() ->> 'aud'` is exactly `authenticated` and every method in `amr` is on the allow-list (`oauth`, `otp`). A missing or malformed value is refused. A down file restores the 198 body.
- **It must go red when:** the check is removed; it becomes a blocklist; `IS DISTINCT FROM` becomes `<>`; it moves below the first write; a second function with this name appears; a later migration re-creates the body without the check (this happened to the mint hook); the hook stops setting the audience.
- **Pins.** A static test on the latest `decide_approval` body across all migrations, and a verify file. The verify file is run explicitly after the migration, because the `verify-migrations` job does not run reliably on this release path (ADR-319). `mintFounderJwt` refuses a token whose audience is not `soleur-runtime`; `e2e/mock-supabase.ts` changes with it. The mutation rows `G1-WS1` to `G1-WS3` and `G198-*` move to the new code.
- **Application.** The WebSocket case touches no database and answers "not recorded, reload the page". `ws-handler.ts` stops importing `decide.ts`, so the sentinel's importer list drops from two to one.
- **Real-database and dev tests.** A token from the real `mintFounderJwt` is refused and the row stays pending. A web session succeeds. Sessions with a sign-in method outside the allow-list are tested on the dev project and refused; the result is recorded.
- **Two conditions of the CLO agent (row L6).** The data-export page re-checks a password with `signInWithPassword` on the cookie client (`app/(dashboard)/dashboard/settings/privacy/reauth/route.ts`), which probably turns the session into a password session. PR-2 must test and fix that, so nobody is refused because they asked for their data. And a refused Owner must be told to sign in again and must still be able to deny or withdraw. How the check treats `deny` is a CTO ruling to get in PR-2's plan.
- **Order and rollback.** The migration runs before the servers switch. PR-1 servers already answer a refused WebSocket decision with "Reload the page", and HTTP works all the time. The application can go back to PR-1 with the migration in place. Going back past PR-1 needs the down migration first.

## Guard Contract

PR-1's one guard is the quiet-period probe. PR-2 relies on its answer, so a false "quiet" is the costly error.

### Guard 1 — quiet-period probe

**Property.** The probe prints `QUIET` and exits 0 only when, over the whole window and as far as the log shows at the time of the run, no decision reached the WebSocket handler's case, no recorded decision came from an older release, the app log of both web hosts covers the window (167 of 168 hours, row F12), and the HTTP path was really used by a browser session. Both hosts ran the release at the start of the window (`verify-peer-deploy`); a later rollback could hide only arrivals that were not recorded, or whose database answer was lost. The script's header lists the other limits.

**Assembly.** Every `SOLEUR_APPROVAL_DECIDED` and `SOLEUR_APPROVAL_DECIDE_RECEIVED` line of the window, from the hot table and the archive, read through the one entry point `scripts/betterstack-query.sh`. Both markers are written only by `logApprovalMarker` in `server/approval/ops.ts`. A decision line without `path` can only come from a release older than PR-1, so it exposes a rollback. A source test pins one decision line per caller (row F13).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Input: one WebSocket arrival among many HTTP decisions | RED (`NOT YET`) |
| 2 | Input: a decision line without `path` (rolled-back release) | RED (`NOT YET`) |
| 3 | Input: no line at all | RED (`CANNOT ESTABLISH`) |
| 4 | Input: the query fails, or answers with less than the window | RED (`CANNOT ESTABLISH`) |
| 5 | Input: HTTP decisions only from the landing page, or only with outcome `expired` | RED (`NOT YET`) |
| 6 | Input: a clean chat decision first, then one with `audience=runtime` | RED (`NOT YET`) |
| 7 | Script: the check for WebSocket arrivals is deleted | RED (suite fails) |
| 8 | Harness, must PASS: a clean window with extra unknown fields and mixed line order | GREEN |

## Research Insights

**Premise validation.** #14596, #9601, #11534, #14595 and #14597 are open. #14584 is merged. No other open PR touches these files or claims migration 212. `ADR-307` in the issue text means ADR-309: that record was drafted as ADR-307 (its "Ordinal history"). There is no separate principal follow-up in today's ADR-307. The collision check reports only this branch's own PR for #14596.

**Property list.** P1: no server-minted token can record a decision (PR-2). P2: no Owner loses the ability to decide at any point of the rollout. P3: it is measurable that nobody depends on the old path. P4: a decision made in chat still reaches a waiting agent at once on the same host.

**Cut list.** A separate process or principal (buys nothing beyond O1 while the service-role key is shared). A fresh email code (adds no separation from the server). A session-id check (does not tell the two kinds of session apart). Reusing the browser's WebSocket token (it would keep the Owner's token in memory beside the agent). A migration that arms itself by clock (it fires even if PR-1 was rolled back). Repair of the mint hook (row F5). A refresh inside the route (row F5b). A server module for session classes (one existing file takes both readers).

**Relevant learnings.**

- `knowledge-base/project/learnings/2026-05-18-supabase-custom-access-token-hook-discriminator.md`: the hook cannot tell a server mint from an email-code login without the marker.
- `knowledge-base/project/learnings/2026-12-23-my-live-function-test-read-a-dropped-migration-and-only-was-false-twice.md`: find a function's live body by `CREATE (OR REPLACE )?FUNCTION` and assert which file was read (PR-2).

**Vendor claim checked.** The vendor's hook documentation and source were read for the sign-in methods it reports. Context7 was over its quota, so the vendor pages were read directly. A failed refresh was run by the architecture seat with the installed packages (`@supabase/ssr` 0.6.1, `@supabase/auth-js` 2.99.2) and a stubbed fetch: 400 and 429 clear the cookies and the next call uses the public key; 503 keeps the old token.

**Precedents.** Audience check in SQL: `184_legal_acceptance.sql`. Map on `globalThis`: `server/agent-session-registry.ts`. Browser refresh: `org-switcher-container.tsx`. Sign-in bounce: `lib/auth/revocation-bounce.ts`. Final status kept: the `approval_request` case of the same reducer.

## Open Code-Review Overlap

3 open scope-outs name `server/ws-handler.ts` or `lib/ws-client.ts`: #3374 (slot-reclaimed frame), #2191 (session timers), #3280 (history fetch into the reducer). **Acknowledge** all three: different concerns, and none touches the approval path. They stay open.

This branch has no `spec.md`, so `lane:` defaulted to cross-domain (fail-closed).

## Files to Edit

Product code, under `apps/web-platform/`:

- `lib/ws-client.ts` — `sendApprovalDecide` over HTTP, and its type
- `lib/chat-state-machine.ts` — the `approval_status` case (Design 6)
- `lib/session-claims.ts` — audience class and sign-in class of a session token
- `components/chat/chat-surface.tsx` — `handleApprovalDecide` awaits the promise and passes the conversation id
- `components/chat/approval-request-card.tsx` — the second lock phase goes; when the error line shows
- `components/approvals/approval-landing.tsx` — uses the shared client
- `app/api/approvals/[id]/decide/route.ts` — log classes, typed refusal, wake, header
- `server/ws-handler.ts` — arrival marker, `path` on the decided marker
- `server/approval/waiters.ts` — map on `globalThis`
- `server/approval/gate-flow.ts` — the `rejected` frame
- `server/approval/ops.ts` — one marker
- `lib/approval-copy.ts`, `lib/approval-card-state.ts`, `lib/types.ts`, `lib/ws-zod-schemas.ts` — the sign-in line, the neutral badge, the title `approvedThenExpired`, comments
- `infra/sentry/issue-alerts.tf`, `infra/sentry/alert-reference.json`, `infra/sentry/README.md` — the rule of row F11

Tests, under `apps/web-platform/test/`: `approval/waiters.test.ts`, `approval/ops.test.ts`, `approval/gate-flow.test.ts` (its case "a rejected request sends no wait-state frame of its own" turns around), `server/approval-decide-route.test.ts`, `server/ws-handler-approval.test.ts`, `chat-surface-approval.test.tsx`, `chat-state-machine-approval.test.ts`, `components/approval-request-card.test.tsx`, `components/approval-landing.test.tsx`, `mocks/use-websocket.ts`

Records:

- `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4` and the generated `model.likec4.json`
- `knowledge-base/legal/compliance-posture.md` — the CLO's dated addition to the approval-queue row
- `knowledge-base/legal/audits/2026-12-counsel-review-11534.md`, `2026-12-counsel-review-11637-pr3b2.md` and `2026-12-counsel-review-11637-pr3c.md` — one pointer each

## Files to Create

- `apps/web-platform/lib/approval-decide-client.ts`
- `apps/web-platform/test/sentry-approval-decide-failed-alert-op-contract.test.ts`
- `apps/web-platform/test/approval/decide-client.test.ts`
- `apps/web-platform/test/session-claims.test.ts`
- `apps/web-platform/test/ws-client-approval-decide.test.tsx` — the real hook; `chat-surface-approval.test.tsx` uses a mock of it
- `scripts/followthroughs/approval-decide-ws-quiet-14596.sh` and `scripts/followthroughs/approval-decide-ws-quiet-14596.test.sh`
- `knowledge-base/legal/audits/2026-12-counsel-review-14596.md` — written by the CLO agent at ship

## Implementation Phases

Failing tests first in each phase.

1. **Measurement.** The new marker; the arrival line and `path` in the WebSocket case; the two session classes.
2. **Server side.** Waiter map on `globalThis`; the `rejected` frame; the route: classes, typed refusal, wake, header.
3. **Browser side.** Reducer rule; shared client; landing page onto it; card lock; chat card over HTTP. Last, so that the route is ready before a client uses it.
4. **Quiet-period probe** with stubbed tests.
5. **Records.** ADR-309 addendum, C4 text, posture row. Check that the mutation battery's anchors are unchanged.
6. **Ship.** CLO record against the final head. Then stop for the operator's confirmation.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-309 with a dated addendum (no new ordinal), plus a dated forward pointer in its section "Residual risk: sentinel discipline", which calls the separate principal "the real fix". It records: the choice of O1 in two steps; the options table; that limb (iii) stays open and flip item 1 is not discharged; the narrower residual after PR-2; the finding about migrations 060 and 079; the gate between the two PRs. It uses the CLO's sentence word for word (text (ii) as replaced by row L7). PR-2 adds its own addendum when the check is in force.

### C4 views

`model.c4`, `views.c4` and `spec.c4` were searched for the approval store, the Owner, the web app and the engine. No new actor, vendor, store or edge. One edge description changes: `webapp -> approvalStore` says the Owner decides "as the authenticated user (chat card, inbox landing page, decide route)". It gains: from this change the chat card uses the HTTP route with the Owner's browser session, and the WebSocket path with a server-minted token remains for old tabs until PR-2. That edge and the description of `approvalStore` both still say the flag is "default off"; both are corrected to match ADR-309's addendum of 2026-11-09. Run the C4 tests and `plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

The addendum says "adopting": the database check is not in force until PR-2.

## User-Brand Impact

- **If this lands broken, the user experiences:** an Owner presses Approve or Deny on the chat card and it does not record, or the card shows a wrong state (for example "approved" after the action already ran). The agent then waits and gives up. Or an Owner is signed out in the middle of a decision. Or a requester's card still says "waiting" after a later Deny or Approve, until the page is reloaded (accepted for PR-1).
- **If this leaks, the user's workflow is exposed via:** an approval no Owner gave. Then the agent sends an email, pushes code or shares a file in the user's name. PR-1 neither adds nor removes that exposure.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one false or lost approval on one workspace is enough to break trust in the queue.

## Observability

```yaml
liveness_signal:
  what: "SOLEUR_APPROVAL_DECIDED path=http ui_surface=chat audience=web, one line per recorded chat decision"
  cadence: "per decision"
  alert_target: "none for the marker (information); faults go to Sentry"
  configured_in: "apps/web-platform/server/approval/ops.ts"
error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN, feature approval-queue"
  fail_loud: "approval-decide-failed (error); approval-decide-refused (warn); the browser report approval-decide-client-failed (silent until #14616)"
failure_modes:
  - mode: "a session refresh in the browser fails, or does not help"
    detection: "audience=runtime on the decided marker; the browser's own report with reason refresh_failed, unauthorized or web_session_required, only once the browser SDK starts (#14616)"
    alert_route: "none until #14616, then Sentry rule approval-decide-failed (email); the quiet-period probe answers NOT YET, which blocks PR-2"
  - mode: "a browser still decides over the WebSocket"
    detection: "SOLEUR_APPROVAL_DECIDE_RECEIVED path=ws in Better Stack"
    alert_route: "quiet-period probe comment on its tracker"
  - mode: "the decide route fails for an Owner"
    detection: "op approval-decide-failed with tag surface=http"
    alert_route: "Sentry rule approval-decide-failed (email)"
  - mode: "the chat card gets no usable answer (network, 401, 404, 429)"
    detection: "the Owner sees the card's error line; the shared client reports it, op approval-decide-client-failed, with one closed reason (a repeat with the same reason in the same tab is dropped by the SDK), only once the browser SDK starts (#14616)"
    alert_route: "none until #14616, then Sentry rule approval-decide-failed (email)"
  - mode: "the database refuses every decision because the call lost its privilege"
    detection: "op approval-decide-refused with tag refusal=privilege, from the server"
    alert_route: "Sentry rule approval-decide-failed (email)"
logs:
  where: "pino at warn, container to Vector to Better Stack; Sentry"
  retention: "Better Stack 90 days (betterstack-log-query.md); Sentry as today"
discoverability_test:
  command: "bash scripts/followthroughs/approval-decide-ws-quiet-14596.sh"
  expected_output: "QUIET or NOT YET or CANNOT ESTABLISH"
  credentials_required: "Better Stack read-only query credentials (BETTERSTACK_QUERY_*) — the markers exist only in Better Stack, no unauthenticated probe reads them"
```

### Follow-through enrolment

The quiet period decides when PR-2 may merge, so a script watches it: `scripts/followthroughs/approval-decide-ws-quiet-14596.sh`, contract above. It uses `scripts/betterstack-query.sh` and the `BETTERSTACK_QUERY_*` values the sweeper already passes. Ship files a **separate** tracker issue for it with the `follow-through` label and `earliest` = the end of the release run's `verify-peer-deploy` job + 7 days. It is not enrolled on #14596, because the sweeper closes an issue on exit 0.

## Encryption Posture

No new store and no new connection. The browser already talks to this route over the same origin and TLS.

## GDPR and legal

The CLO agent ruled (rows L1 to L7). No published text becomes untrue, so none is edited. No Article 30 change in PR-1. PR-1 fires trigger 1 of `2026-12-counsel-review-11534.md`, trigger 1 of `2026-12-counsel-review-11637-pr3b2.md` and, for the posture row only, trigger 1 of `2026-12-counsel-review-11637-pr3c.md`. The CLO agent writes one record at ship, `knowledge-base/legal/audits/2026-12-counsel-review-14596.md`, against the final head and before the merge, with a pointer in the three earlier records. It must list `sign_in`, the class derived from the session's `amr` claim. PR-2 gets its own record.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "moving `decide_approval` out of the agent process (a separate service principal, already named as a follow-up in ADR-307), together with the gate's tenant client; or" [issue #14596] | O1 in PR-2, prepared by PR-1; O2 and O3 later | mapped |
| 2 | "a recorded decision that re-accepts the sentinel gap for multi-member workspaces." [issue #14596] | — | descoped — justification: the CLO agent ruled it not acceptable now (row L1) |
| 3 | "If (a) is too large for one PR, plan the smallest first PR that gives a real boundary, and say what stays open." [brief] | PR-1 and PR-2, "What each option covers" | mapped: PR-2 gives a database-enforced token-audience boundary, not a process boundary; it cannot ship safely before PR-1 (row F3) |
| 4 | "plan its follow-up record" [brief] | "GDPR and legal", `2026-12-counsel-review-14596.md` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Chat card over HTTP: `approval-decide-client.ts`, `ws-client.ts`, `chat-surface.tsx`, `approval-landing.tsx`, the route | ask 1 | asked |
| Reducer rule, card lock, `rejected` frame in `gate-flow.ts` | — | inferred — justification: the answer now comes on another channel than the agent's frames; without them a card shows a wrong or stuck state |
| Refresh in the browser, `session-claims.ts`, typed refusal | — | inferred — justification: without them PR-2 locks out an Owner for up to 10 minutes after an email-code login |
| Waiter map on `globalThis` | — | inferred — justification: without it every chat approval becomes 5 to 12 seconds slower |
| Markers, log classes, quiet-period probe | — | inferred — justification: PR-2 needs proof that nobody depends on the old path and that no real Owner would be refused |
| ADR, C4, posture row, counsel record | ask 4 | asked |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `scripts`, `knowledge-base`
- Planned files: 34 | Estimated changed lines: 900
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR-1 and PR-2 are already the split. PR-1 is not cut further: 12 product files change; the other 22 are tests, the probe and records. A server-only half would change nothing for users and would need the same operator confirmation twice.

## Acceptance Criteria

PR-1, before merge:

- [x] AC1. Approve, Deny and Revoke on the chat card send one `POST /api/approvals/<id>/decide` and no `approval_decide` frame, tested on the real hook. A vend Approve still sends the shown hash.
- [x] AC2. The card changes only from a server answer. Each of these gives the result named in Design 1 and 2: 409, 403 broker off, 401, redirect to `/login`, redirect to the terms page, 403 unpaid, 403 `web_session_required`, 404, 429, 5xx, a bad body, no network, no answer in 20 seconds.
- [x] AC3. For any order of events, a final status stays, `approved` never becomes `pending`, and a refused event does not replace an outcome the card already has.
- [x] AC4. A session with the audience `soleur-runtime` is refreshed once in the browser, and any other session never. After a timeout or a 503 the decision is still sent with the old session. After a 400 or 429 the card asks the Owner to sign in again; in the dashboard that line lasts only until the sign-out listener leaves the page (Design 2, known limits). The test uses the real auth client with a stubbed fetch, because a hand-made fake hides that a failed refresh deletes the session.
- [x] AC5. A recorded HTTP decision wakes a waiter registered through a second copy of the module. A row that is still `pending` wakes nothing.
- [x] AC6. The WebSocket case still records a decision, and writes `SOLEUR_APPROVAL_DECIDE_RECEIVED` with only the approval id and `path=ws`. The mutation battery's rows and floors are unchanged.
- [x] AC7. No log line or report holds a token, a raw claim, a session id, a provider name, or a `uiSurface`, audience or sign-in value outside its closed set.
- [x] AC7a. After a Deny while the agent waits, the requester's card shows it as denied.
- [x] AC7b. The error line disappears when the agent's own frame settles the card. A card is never locked without a request in flight.
- [x] AC8. The sentinel test passes with its importer list unchanged (two importers).
- [x] AC9. `git diff --name-only origin/main...HEAD` lists no file under `supabase/` or `docs/legal/`, under `infra/` only the Sentry rule of row F11, and no new environment variable.
- [x] AC10. ADR-309, the posture row and the PR body say that PR-1 is not a boundary and that limb (iii) and #14596 stay open. No closing keyword stands next to an issue number in the commits, title or body.
- [x] AC11. The CLO record exists for the final head, with pointers in the three earlier records.
- [ ] AC12. CI is green on the pushed head. The operator has confirmed the merge.

After merge (agent work):

- [ ] AC13. `build_sha` on `https://app.soleur.ai/health` is the merge commit, and the `verify-peer-deploy` job of that release run succeeded (not skipped, not superseded). The health endpoint does not name its host.
- [ ] AC14. The follow-through tracker is filed. A dated comment on #9601 says what landed and what moved. #14596 stays open.
- [x] AC15. An issue is filed for the mint-hook finding, after a duplicate check (#14619). It says that the repair is planned together with #14596.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO agent, 2026-12-24: rows F1 to F9. Two PRs; O1 with a sign-in check; nothing is called a boundary before PR-2.

### Legal

**Status:** reviewed
**Assessment:** CLO agent, 2026-12-24: rows L1 to L6. Re-acceptance is not acceptable now. Condition (j) is not discharged by either PR.

### Product/UX Gate

**Tier:** blocking (mechanical: three `components/**/*.tsx` files)
**Decision:** reviewed
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no new or changed screen)

**CPO sign-off:** given on condition of four changes. All four are in this plan: the failed refresh (Design 1, AC4), the stale error line (Design 3, AC7b), two more cases in User-Brand Impact, and the wording of operator question 1.

The three component files change how a click is sent and when the existing error line shows. No layout is added. The review added one line of text ("sign in again", Design 2), one neutral badge and a new title for a request that was approved and then expired, a state that the chat now shows too. Committed wireframes: `knowledge-base/product/design/approvals/approval-request.pen` for the card's states, and `knowledge-base/product/design/approvals/credential-vend-approval.pen` for the vend card and the error line.

## Test Scenarios

The acceptance criteria are the scenarios. These add the cases that are easy to miss. Unit unless marked. CI is the gate; run only the touched files on this host.

- Given the agent's `consumed` frame arrives before the HTTP answer, when `approved` with outcome `decided` arrives, then the card stays consumed and takes the outcome.
- Given an Approve without an answer and then a Deny that was recorded as a revoke, when the late Approve answer arrives, then the card still says revoked.
- Given a closed socket, when the Owner decides, then the decision is sent and the card does not say that the agent goes on.
- Given a tab with `broker_off` and a re-sent card, when nothing is in flight, then the buttons are not locked.
- Given an old tab, when it sends `approval_decide`, then the decision is recorded as today.
- Given the database refuses with 42501, when the audience is `web`, then the answer is the 404 of today; when it is `runtime`, then it is the typed refusal.
- Given an `amr` claim that is absent, not a list, or holds an unknown method, when it is classed, then the class is `missing` or `other` and nothing raw is logged.
- Property: AC3 over generated orders of status events.
- Probe: the eight rows of the Guard Contract.

## Risks

- **An unpaid workspace** gets the general "could not confirm" text for a Deny or Revoke, which does not name the cause. Accepted: the billing page names it, and the old path closed for such a workspace too.
- **An auth-server stall can look like a sign-out.** The middleware then sends the request to the sign-in page, and the card asks the Owner to sign in again. The link leads back to the same request. This click changed nothing: after a refused Revoke the approval is still in force.
- **A decision is recorded for the user who is signed in in the browser at the click,** as on the landing page, and not for the user of an older socket. The database checks that this user is an Owner.
- **PR-1 leaves the hole open for at least a week.** Accepted by the CTO agent: refusing at once breaks live approvals.
- **A browser refresh can fail and sign the Owner out.** The browser's own refresh carries the same risk within 10 minutes of an email-code login, so PR-1 moves the moment and does not add one.
- **What a real session's `amr` holds is not verified,** neither for each login type nor after a refresh. The PR-1 log answers it before PR-2 relies on it.
- **A credential approval can still read "can be used once" after the agent may have used it,** when the socket was closed at the answer. Accepted: the landing page has the same text today, and a second use is refused by the database.
- **"Nobody decided in time" can still be wrong in the chat** when a request is approved on another page and expires in the same moment as the agent tries to use it: the agent's frame says only `expired`, and an old tab would drop a frame with a new field. Accepted: nothing ran either way, and the landing page has the right text.
- **Browser reports do not arrive today (#14616).** Until that is repaired, a timeout or a network failure shows only on the Owner's card.
- **A quiet log can mean nobody used the queue.** The probe needs at least one recorded chat decision.
