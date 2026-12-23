---
title: "chore(approval): approval-queue deferred hardening - session slot reservation, input caps, poll back-off, honest log levels (code only)"
date: 2026-12-23
slug: chore-approval-queue-deferred-hardening
branch: feat-one-shot-11534-approval-queue-hardening
issue: 11534
type: chore
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

## Overview

#11534 lists what was left over from the durable approval queue (ADR-309). Every row was checked against the code at `de39805f1d` and ruled on; the reasoning is in `knowledge-base/project/specs/feat-one-shot-11534-approval-queue-hardening/decision-challenges.md` (ids R1-R21, L1-L6, U1-U3).

The work ships as three PRs, in this order:

| PR | Content | Migration | Gate |
|---|---|---|---|
| PR 0 | #13931: the last mutation-battery arm follows `DECLARED_TOTAL`. CI files only | No | Normal review. Has its own short plan |
| **PR 1 (this branch, #14584)** | Session slot reservation (`Closes #12657`), input caps, poll back-off, log levels, silent catch, client support for the new cap code | **No** | Normal review, CPO sign-off, CLO record |
| PR 2 | The per-requester cap: `create_approval_request` re-created by one new migration | **Yes, the only one** | Held. Merging runs `migrate` against production, so it needs the operator's typed go naming the PR |

**The code-only rows do not wait for the migration.** PR 1 is safe with or without PR 2: until PR 2 is applied, the database never raises `AP432`.

**The flag state is unverified, and the brief and the records disagree.** The brief says the `approval-queue` flag is uncreated and OFF. ADR-309 (2026-11-09 addendum) and the compliance-posture row record one listing, 2026-11-08 23:51 +01:00, showing it ON for every production workspace, and no later reading exists. This plan touches no flag, but it cannot promise the change is dark: PR 1 is designed and reviewed as if the queue is live (R21, U1, U2).

#11534 stays open after both PRs, because deferred rows remain (R18).

Spec lacks valid `lane:` - defaulted to cross-domain (TR2 fail-closed).

## Row dispositions

| #11534 row | Verified state | Disposition |
|---|---|---|
| Per-requester sub-cap | Open | PR 1 client half, PR 2 migration (R2) |
| Requester naming; cohort limbs (i), (ii) | Done in PR #12336 | Discharged |
| Cohort limb (iii); gate-side tenant client | Open; nothing enforces the rule in code | New issue (R15, R16) |
| 9b residual (a), object-store swap | Open | New issue (R16) |
| Status-only poll RPC, jitter | Done; `get_approval_status` returns scalars | Discharged |
| Poll back-off | Open | PR 1 (R4) |
| `notifications.ts` bare catch | One real (workspace-name read), one intentional (wraps Sentry) | PR 1 (R5) |
| ws 42501 log level | Open | PR 1 (R6) |
| `bindFailed` level | Open | PR 1, narrow split (R7) |
| 4 shape-test survivors | Never recorded by name | Discharged as superseded (R8) |
| Status-set consolidation | Copies are by design; `WaitStatus` was unpinned | PR 1, then discharged (R9) |
| `.max()` caps | Open on both sides | PR 1 (R10) |
| `github_trigger_workflow` ref-sha pinning | Open | New issue, due 2027-01-31 or first non-Jikigai ON (R11) |
| Non-sticky denial, re-notify | Open for tool calls | Stays on #11534 with measurable triggers (R12) |
| Expiry cron: empty step / serial notify | Done / open | Discharged / stays on #11534 (R13) |
| Probe static checker / `detect` strings | Open / done | Waits for the next probe edit / discharged (R14) |
| Landing title; `k = v` spoof | Fixed copy; names and values JSON-escaped | Discharged (R15) |
| Time bound for decided inbox rows | Open | Gate C-5 or 2027-01-31 (L4) |
| "inbox settle fyi on decided rows" | Gate C-5 legal PR | Out of scope by the brief |
| #12657 | Trigger fires, because PR 1 edits `runApprovalGate` | PR 1, closes it (R3) |

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality | Plan response |
|---|---|---|
| The flag is uncreated and OFF, so changes stay dark | Later records show ON; unverified since | Design as live; U1 and U2 go to the operator |
| #12657: re-check right before `hold` | The row and card already exist there | Reserve before `submit` instead (R3) |
| `notifications.ts` ~259 is a candidate | It guards the Sentry call itself | Left alone |
| The drift test forces cap parity | It compares keys, one sample and defaults, never caps | New parity test (Guard 2) |
| Requester naming is open | Delivered by PR #12336 | Discharged |

## Research Insights

**Premise validation.** #11534, #12657, #11300, #9601, #11637, #13931 and #7893 are open; #12606 closed on inactivity 2026-12-11. No open PR touches `server/approval`; PR #14403 claims migrations 207-211. No remote ref or worktree holds 212. `collision-precheck.sh` reported only this branch's own PR plus unrelated test runs in other worktrees.

**Code facts**
- `runApprovalGate` awaits the flag, the resolver and `submit` before `hold` raises `pendingGates` (`server/permission-callback.ts`, `holdForUser`).
- `holdForUser` uses `pendingGates` to decide the first and last status writes, so a reservation must not live in that counter.
- `handlerArgsKey` parses with the canonical spec, so a cap that differs between tool schema and canonical would break the grant lookup. The two must be equal.
- `readStoredApproval` re-hashes without re-parsing, so a stored row above a new cap still renders and can be decided.
- `reportApprovalOp` ignores a per-call level: a new severity needs a new op.
- supabase-js returns `{ error }` instead of throwing, so the catch alone misses most failures.
- GitHub's REST page for pulls states no maximum title or body length.

**Learnings applied:** `2026-03-20-supabase-silent-error-return-values.md`; `2026-07-17-test-only-override-seam-leaves-prod-default-untested.md` (assert the default poll schedule, not only an injected one); `2026-07-16-a-mutation-battery-only-covers-what-you-mutate.md`; `2026-05-06-supabase-default-privileges-defeat-revoke-from-public.md` and `2026-05-22-tenant-integration-runtime-failures-post-mig-059.md` (PR 2).

**Property list**
1. A session never has more than five approval-queue requests in flight or held.
2. An approval can never bind an input too large to review.
3. A waiting agent costs fewer reads without missing a decision for more than about 10 s.
4. A refused decision is visible as a refusal, not as a fault.
5. A bad model argument is not reported as a server fault, and a real fault still is.
6. A failed workspace-name read is visible.
7. One member who is not an Owner cannot fill the workspace queue.

**Cut list:** a lock or a database-side session cap (property 1 is per process); a cause field on the refused reply lookup (it would reveal whether an id exists); a pin test for `WaitStatus` (the type alias covers it); concurrent cron sends; code that enforces the cohort rule.

**Not run:** community and functional-overlap discovery, and external research. This is internal hardening of an existing module, so a registry skill could not replace it.

## Open Code-Review Overlap

Two open code-review issues name `server/ws-handler.ts`: #3374 (slot-reclaimed frame) and #2191 (session timers). **Acknowledge** both: they concern other parts of the file. No other planned file matched.

## Implementation Phases

Write the failing test first in every phase. Paths are under `apps/web-platform/`.

### Phase 0 — re-probe
0.1 Rebase on `origin/main`. Re-check that no open PR touches `server/approval/`.
0.2 PR 0 (#13931) runs as its own pipeline. If it has not merged when PR 1 is otherwise ready, PR 1 hand-edits the literals (R19).

### Phase 1 — session slot reservation (`Closes #12657`)
1.1 In `createCanUseTool`, add `let reservedGates = 0` and `const openGates = () => pendingGates + reservedGates`. Both existing cap checks use `openGates()`.
1.2 Add a required `reserveSlot: () => boolean` to `RunApprovalGateArgs` (`server/approval/gate-flow.ts`). It returns false at the cap; otherwise it increments and returns true. Call it immediately before `submit`.
1.3 The `hold` closure releases the reservation and then calls `holdForUser`, with nothing awaited between. A `finally` around `runApprovalGate` releases it too. The release is idempotent per call.
1.4 Move `PLATFORM_GATE_TOO_MANY_PENDING_MESSAGE` unchanged into `gate-flow.ts` as `APPROVAL_SESSION_FULL_DENY` and use it for all three session checks. On a refused reservation report `capReached` with `extra.scope: "session"`. `APPROVAL_TOO_MANY_PENDING_DENY` stays for the database caps.
1.5 Tests, driven through the real `createCanUseTool`:
- four cards held, two calls parked inside `submit`'s predecessors, both released in one tick: one `submit`, one session-full deny, no second row or card;
- a call that ends early (submit throws, database cap, abort, re-ask consumed) frees its slot, proved by a following call that succeeds;
- `waiting_for_user` is written once at the first hold and `active` once at the last release;
- R20: an approved row with five held cards is refused with the session text, stays `approved`, and goes through without a card after one is released.

### Phase 2 — wait loop
2.1 `server/approval/waiters.ts`: add `POLL_FAST_READS = 12` and `POLL_SLOW_INTERVAL_MS = 10_000`. Naps 1-12 use `POLL_INTERVAL_MS`, later naps the slow interval, both with 20% jitter. `MAX_POLL_READS` stays 60. Rewrite the header promise to "within one poll interval (about 5 s in the first minute, about 10 s after)".
2.2 `import type { ApprovalStatus } from "./service"; export type WaitStatus = ApprovalStatus;`.
2.3 Tests: the default schedule at the 12/13 boundary; a full wait at minimum jitter reaches the 5-minute deadline and stays under 60 reads; the existing jitter test covers both intervals.

### Phase 3 — bind failures (`server/approval/gate.ts`, `gate-flow.ts`)

| `email_reply` condition, in order | Throws | Reported as |
|---|---|---|
| `!isUuid(messageId)`, before the tenant client opens | `ApprovalCanonicalError("invalid_input")` | `invalidInput`, warn, `stage: "bind"`, `APPROVAL_INVALID_INPUT_DENY` |
| read `error`, or the tenant client fails | plain `Error` | `bindFailed`, error, `APPROVAL_UNAVAILABLE_DENY` |
| no row, or no usable sender | `ApprovalCanonicalError("invalid_input")` | identical to the first row |

The first and third rows must be indistinguishable in text, op and extra. Everything else that reaches the bind catch stays `bindFailed`. Keep the expression `typeof sender !== "string" || sender.length === 0` and the existing test title (battery anchors). Add a test for each error class, and one that a non-UUID id makes no database call.

### Phase 4 — refused decisions and the silent read
4.1 `server/approval/ops.ts`: add `decideRefused` (`approval-decide-refused`, warn).
4.2 `server/ws-handler.ts`: on 42501 report `decideRefused` with `tags.surface: "ws"` and send "Your decision was not recorded. Only a workspace Owner can decide this request." Other errors keep `decideFailed` and the current text.
4.3 `app/api/approvals/[id]/decide/route.ts`: report `decideRefused` with `tags.surface: "http"`; the 404 body is unchanged. Its test asserts no report today; change that assertion.
4.4 `server/notifications.ts`, workspace-name read: call `warnSilentFallback` (feature `inbox`, op `inbox-workspace-name-lookup`, extra `{ inboxItemId, cause: "threw" | "error" }`) for a throw and for `ws.error`. A missing row with no error stays silent. The nudge is still sent.
4.5 Logging conditions (L5): static messages; user id only through the context field that is hashed, never a tag; no lookup of the refused row; no name, recipient or database text; the reply never says whether the request exists.

### Phase 5 — input caps
5.1 Export `TOOL_INPUT_CAPS` from `server/approval/canonical.ts` and use it in `SPECS` and in `github-tools.ts`, `kb-share-tools.ts` and `email-triage-tools.ts`:

| Field | Cap |
|---|---|
| `to`, `replyTo`, `recipient` (model-supplied) | 320 |
| email `subject` / `body` | 200 / 4000 |
| `postalAddress`, `optOut`, `ftcDisclosure`, each `art14` field | 1000 |
| push `branch`, PR `head` / `base`, workflow `ref` | 255 |
| PR `title` / `body` | 256 / 65536 |
| workflow `inputs` | 25 keys, and `JSON.stringify(inputs).length <= 65535` |
| `documentPath` (share create) | 1024 |

5.2 Restate the three email values in `canonical.ts` and pin them equal to the `EMAIL_*` constants in a test; importing `outbound-compliance.ts` would widen the broker's import closure.
5.3 Replace the header rule "no length cap" with: a cap refuses, never truncates, and equals the tool's own cap. Describe the PR caps as our own review limits. Hashes of accepted input do not change.
5.4 Tests: see Guard 2, plus a stored row above a cap still verifies and renders.

### Phase 6 — client half of the per-requester cap
`server/approval/service.ts`: add `AP432: "requester"` to `APPROVAL_CAP_CODES` and to the catch in `createApprovalRequest`. The deny text does not change and names no other member. Test: `AP432` gives `cap_reached` with scope `requester`, never `createFailed`.

### Phase 7 — mutation battery (last commit)
`test/approval-guard1-mutation.test.sh`: add `G1-PC3-slot-not-reserved`, `G1-PC4-slot-leaked-on-early-exit`, `G1-PC5-hold-keeps-the-reservation`, `G1-CAP5-full-session-slot-ignored`, `G1-W7-no-back-off`, `G1-C14-canonical-cap-dropped`. Re-anchor `G1-LO7`, `G1-CAP3` (and its test title), `G1-C12`, `G1-GD18`. Update the pinned per-file test counts. `DECLARED_TOTAL` 432 to 438, `MIN_CHECKS` 925 to 937 (confirm from the run). Without PR 0, also move every literal listed in #13931. Run `--check-anchors` first, then the edited rows; CI runs the full arms.

### Phase 8 — records
8.1 ADR-309 addendum (see Architecture Decision).
8.2 `soleur:legal:clo` at ship, against the final head, writes `knowledge-base/legal/audits/2026-12-counsel-review-11534.md`. It assesses the diff as live, answers the #4672 triggers and trigger 1 of the PR-3b2 review, and carries the catch-up table for `df9aa02f7e`, `881f049be1`, `1dda5c4301`, `4957c52df4` and `b33db7b909`, with #12967 and #13692 tested against Privacy Policy 4.15 (L1, L2). Rename the file if the merge month changes. This plan does not draft the verdict.
8.3 `2026-10-counsel-review-4672.md`: one frontmatter key pointing to the later reviews. The signed text does not change.
8.4 `compliance-posture.md`, approval-queue row, add: "**[Added <date> (Ref #11534; fires on the merge of the pull request that carries it):** (j) is not discharged. Limbs (i) and (ii) are implemented (PR #12336). Limb (iii) of ADR-309 checklist item 1 is open and also binds, so the rule remains single-member workspaces only. This pull request closes no limb and permits no non-canary ON.**]**"
8.5 File three issues, after checking for duplicates: ref-sha pinning (R11), cohort limb (iii) with the tenant client (R16), 9b(a) (R16). Each states its due date and trigger; the last two say "trigger treated as fired".
8.6 Rewrite the #11534 table to the rows that remain, with the R8 closing text: "The four were never recorded by name, so we do not claim each was killed individually. The gated suites they waited for now exist, and migrations 180, 198 and 199 are frozen by `lint-migration-immutability.sh`."
8.7 Comment on #7893 (code-only PRs never reach the counsel gate). Reopen #12606 as the home for U1.

### PR 2 specification (not written in this branch)
Start after PR 1 is deployed. Pushing a migration applies it to the shared DEV database, so do not open the branch early.
- Re-probe the ordinal (212 is free today). `<N>_approval_request_requester_cap.sql` re-creates `create_approval_request` only, from the body in migration 198, with `SET LOCAL lock_timeout = '5s'`, the pinned search path and the restated REVOKE/GRANT.
- One added check between the AP429 and AP430 blocks: when `NOT public.is_workspace_owner(p_workspace_id, p_requested_by)`, count pending, unexpired, tool-call rows for that workspace and requester; at 10, raise `AP432` with the existing message text.
- Down file restoring 198's body; `verify/<N>_*.sql`; a body-edit test; real-database cases (member refused at the 11th, Owner not, second member not, an idempotent re-ask never blocked, vend rows not counted); raise the `rls-authz-fuzz.yml` floor by the cases added; battery rows; the `docs/migration-rollback.md` section.
- It must not touch `approval_request_inbox_settle`, `anonymise_approval_request`, `sweep_approvals` or the F4 test, and it adds no column, counter or per-person reporting (L1, L4).
- Its own CLO record, a `soleur:gdpr-gate` run, and U3 before merge.

## Files to Create

- `apps/web-platform/test/approval/session-slot-reservation.test.ts`
- `apps/web-platform/test/approval/tool-input-caps.test.ts`
- `knowledge-base/legal/audits/2026-12-counsel-review-11534.md` (by the CLO agent)

## Files to Edit

Under `apps/web-platform/`:
- `server/permission-callback.ts`
- `server/approval/gate-flow.ts`, `gate.ts`, `waiters.ts`, `ops.ts`, `service.ts`, `canonical.ts`
- `server/ws-handler.ts`, `server/notifications.ts`, `app/api/approvals/[id]/decide/route.ts`
- `server/github-tools.ts`, `server/kb-share-tools.ts`, `server/email-triage-tools.ts`
- `test/approval/`: `gate-flow.test.ts`, `gate-deps.test.ts`, `waiters.test.ts`, `service.test.ts`, `canonical.test.ts`, `notifications-approval.test.ts`, and the other files that build `RunApprovalGateArgs` (`gate-flow-requester`, `gate-flow-grant-deny-paths`, `gate-flow-resolver-snapshot`, `gate-flow-payload`, `approval-ops-real-sink`)
- `test/server/ws-handler-approval.test.ts`, `test/server/approval-decide-route.test.ts`
- `test/approval-guard1-mutation.test.sh`

Records: `ADR-309-durable-action-bound-approval-requests.md`, `knowledge-base/legal/compliance-posture.md`, `knowledge-base/legal/audits/2026-10-counsel-review-4672.md`.

No file under `apps/web-platform/supabase/`, `docs/legal/` or `lib/legal/`.

## User-Brand Impact

- **If this lands broken, the user experiences:** an agent that says "too many approvals are already waiting" when none are, because a slot leaked; or an approved email, push or share that never runs.
- **If this leaks, the user's data is exposed via:** a Sentry event carrying a recipient, workspace name or raw account id from the new reports, or a reply that tells a non-Owner whether a request exists.
- **Brand-survival threshold:** single-user incident

CPO sign-off is required before `soleur:work`. `soleur:engineering:review:user-impact-reviewer` runs at review.

## Architecture Decision (ADR/C4)

### ADR
Amend ADR-309 with a dated addendum in PR 1. It records: the per-session bound is now exact on the queue path and how the reservation works (invariant 9); caps refuse and never truncate; the back-off schedule; the refused-decide op; and the row dispositions. It describes `AP432` as adopting, true only once PR 2 is applied. It repeats that the flag state is unverified. No new ADR.

### C4 views
No C4 change. Read for this: `spec.c4` in full, the context and containers views in `views.c4`, and in `model.c4` the full element list plus every element and edge that mentions approvals. Checked:
- human actors: the Owner who decides is `founder`; a requesting member has no element of their own and appears in the `webapp -> approvalStore` edge text, which stays true;
- external systems: `github`, `resend`, `pushService` and `sentry` are modelled, and no edge is added or removed;
- stores: `approvalStore` and `operationalInbox`, same readers and writers;
- access relationships: unchanged. PR 2 adds a limit inside an existing RPC, not a new path.

`work` reads the rest of the `model.c4` edge descriptions before confirming this.

### Sequencing
PR 2 adds a second addendum line turning `AP432` from adopting to in force.

## Observability

```yaml
liveness_signal:
  what: existing SOLEUR_APPROVAL_* markers, including the 5-minute SOLEUR_APPROVAL_SWEEP; this change adds no scheduled process
  cadence: every 5 minutes for the sweep marker; per event for the rest
  alert_target: Sentry cron monitor scheduled-approval-expiry (unchanged)
  configured_in: apps/web-platform/server/inngest/functions/cron-approval-expiry.ts; apps/web-platform/infra/sentry
error_reporting:
  destination: Sentry web-platform project, and Better Stack through the container log at warn and above
  fail_loud: every new path reports through reportApprovalOp or warnSilentFallback; no new bare catch
failure_modes:
  - mode: a slot leaks and the session refuses every approval
    detection: approval-cap-reached with extra.scope "session" and no matching held cards (layer 2, Sentry)
    alert_route: Sentry search on op approval-cap-reached; warn level, no paging rule
  - mode: the decide RPC loses its grant and every decision is refused
    detection: a burst of approval-decide-refused with pg code 42501 on both surface tags (layer 2, Sentry)
    alert_route: Sentry search on op approval-decide-refused; the unanswered-gate alert still pages when requests go unanswered
  - mode: a real bind fault (repository, HEAD, read error)
    detection: approval-bind-failed at error level, now without model-argument noise (layer 2, Sentry)
    alert_route: Sentry issue at error level
  - mode: the workspace-name read fails
    detection: inbox-workspace-name-lookup with cause threw or error (layer 2, Sentry)
    alert_route: Sentry search; warn level, the nudge still goes out
  - mode: a cap refuses legitimate input
    detection: approval-invalid-input with stage canonical (layer 2, Sentry) when the tool schema did not already refuse it
    alert_route: Sentry search on op approval-invalid-input
logs:
  where: container stdout to journald, Vector to Better Stack (unchanged)
  retention: existing Better Stack retention of the web-platform source
discoverability_test:
  command: git grep -ho "approval-decide-refused" -- apps/web-platform/server/approval/ops.ts
  expected_output: "approval-decide-refused"
```

## Encryption Posture

Not applicable to PR 1: no store, no migration, no new connection. PR 2 replaces a function on an existing table and states its posture in its own plan.

## Guard Contract

### Guard 1 — session slot reservation (`test/approval/session-slot-reservation.test.ts`, battery rows PC3-PC5, CAP5, LO7)

**Property:** at any instant, approval-queue calls of one session that have passed the reservation or hold a card number at most five.

**Assembly:** every way a gated call takes or gives back a slot: `reserveSlot` before `submit`; the `hold` closure; the `finally` around `runApprovalGate`; and the two `openGates()` checks. The chokepoint is `createCanUseTool`, the only production caller of `runApprovalGate`. Bash cards add to `pendingGates` without checking the cap; that is outside the property (R3 dissent).

**Mutation matrix:**

| # | Edit | Must fail |
|---|---|---|
| 1 | `reserveSlot` returns true without incrementing | the race test sees two submits |
| 2 | drop the release in `finally` | the early-exit test: the next call is refused |
| 3 | `hold` does not release the reservation | the fifth sequential call is refused too early |
| 4 | ignore a false `reserveSlot` | a sixth row is submitted |
| 5 | move the reservation after `submit` (reorder) | the race test, which observes while `submit` is parked |
| 6 | keep the first call's reservation and let a second call skip it | the race test counts every call, not only the first |
| 7 | dispatch: the test calls `runApprovalGate` directly with a stub `reserveSlot` | the test asserts it went through `createCanUseTool` |

**Harness rows:** resolve the two parked calls in separate ticks: the suite must fail its own overlap assertion. Must pass: five calls of five different tools, and a sixth after one is answered.

**Anchor:** the battery's `DECLARED_TOTAL` and `MIN_CHECKS`, and its explicit survivor lists, must also move for a row to disappear.

### Guard 2 — input caps are equal on both sides (`test/approval/tool-input-caps.test.ts`, battery row C14)

**Property:** every model-supplied string or record field of the eight tools has a cap, and the tool schema and the canonical spec accept and refuse the same lengths.

**Assembly:** the shapes of all eight tools, read from the registered tool definitions and from `SPECS` by walking the schemas, including nested `art14` fields and the `inputs` record. Fields are derived from the schemas, never listed by hand. Enums, UUIDs and booleans are bounded by type.

**Mutation matrix:**

| # | Edit | Must fail |
|---|---|---|
| 1 | drop `.max()` from one canonical field | over-cap input accepted by canonical |
| 2 | drop `.max()` from one tool field | over-cap input accepted by the tool |
| 3 | change one side's cap by one | at-cap and over-cap disagree |
| 4 | add a second, uncapped string field after a capped one | the walk reports an unbounded field |
| 5 | replace refusal with truncation | over-cap input is accepted |
| 6 | dispatch: the walk returns no fields | the test requires eight tools and a non-zero field count for each tool that has string fields |

**Harness rows:** feed the walker a fixture schema with one uncapped nested string: it must be reported. Must pass: an at-cap value made of two-unit characters, and a 25-key `inputs` record.

**Anchor:** the email values are pinned to the `EMAIL_*` constants in `outbound-compliance.ts`, a file this change does not edit.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "#11534 implement the remaining approval-queue hardening before wider rollout" [brief] | Phases 1-8, PR 2 | mapped |
| 2 | "close it only if every row is discharged or explicitly re-homed" [brief] | 8.6, R18: stays open | mapped |
| 3 | "For each row: verify against current code whether it is already discharged; then plan to implement it, or record why it stays deferred and with what trigger." [brief] | Row dispositions | mapped |
| 4 | "per-requester sub-cap" [brief] | Phase 6, PR 2 | mapped |
| 5 | "poll back-off" [brief] | Phase 2 | mapped |
| 6 | "the bare catch in `apps/web-platform/server/notifications.ts`" [brief] | 4.4 | mapped |
| 7 | "ws 42501 log level" / "bindFailed log level" [brief] | 4.1-4.3 / Phase 3 | mapped |
| 8 | "the 4 shape-test survivors" [brief] | 8.6 | mapped |
| 9 | "status-set consolidation" [brief] | 2.2 | mapped |
| 10 | "missing `.max()` caps" [brief] | Phase 5 | mapped |
| 11 | "cohort rule for multi-member workspaces" / "`github_trigger_workflow` ref-sha pinning" [brief] | 8.5 | mapped |
| 12 | "expiry-cron empty notify step and serial notify" / "non-sticky denial and re-notify" / "probe static checker and detect strings" [brief] | Row dispositions, 8.6 | mapped |
| 13 | "a time bound for decided approval inbox rows (Art. 5(1)(e)" [brief] | Row dispositions, 8.6 | mapped |
| 14 | "decide whether this PR fires it and fold in if so" [brief, #12657] | Phase 1 | mapped |
| 15 | "state plainly in the plan whether a migration is needed, which rows need it" [brief] | Overview table | mapped |
| 16 | "include a soleur:legal:clo re-evaluation task whose result is recorded in the audit" [coordinator] | 8.2-8.4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phases 1-6, PR 2 | asks 4-7, 9, 10, 14 | asked |
| 8.2-8.4 | ask 16 | asked |
| 8.5-8.7 | asks 2, 3, 11-13 | asked |
| Phase 7, `test/approval-guard1-mutation.test.sh` | — | inferred — justification: the edits move lines the battery anchors on, so CI fails without it |
| PR 0 (#13931) | — | inferred — justification: that issue's own trigger is the next PR that adds a battery row |
| ADR-309 addendum | — | inferred — justification: the plan changes invariant 9, and an ADR change ships with its cause |
| Both new test files | — | inferred — justification: tests for asks 10 and 14 |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: about 31 | Estimated changed lines: about 750
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR 0 (CI), PR 1 (code), PR 2 (migration), as ruled in R1 and R19. PR 1 stays whole: five of its files change only because a type gained a required field, and one CLO review covers it.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings R1-R21, in two rounds; the second corrected R3's deny text and R7's split.

### Legal

**Status:** reviewed
**Assessment:** CLO rulings L1-L6. No published document changes. Section 4.15 stays true: notifications keep fixed wording, the expiry notice still goes only to unanswered requests, and no action text reaches logs.

### Product/UX Gate

**Tier:** none. No page or component file changes. Two user-visible strings change: the WebSocket reply to a refused decision, and which existing deny text an agent sees when the session is full.

## Risks and Sharp Edges

- If the queue is ON, PR 1 changes live approvals at deploy. The PR body says so, says the flag state is unverified, and makes no public security claim.
- A leaked slot blocks a whole session. Rows PC3-PC5 and the early-exit tests exist for this.
- The database caps are approximate: the counts take no lock, so parallel sessions can overshoot slightly. Accepted (CTO).
- Three edited test files have pinned counts in the battery. Update a count only from a run's output.
- `server/approval/` is in the credential broker's import closure. Do not add an import of `outbound-compliance.ts` or of any database client to `canonical.ts`.

## Alternatives Considered

| Alternative | Why not |
|---|---|
| One PR with the migration | `migrate` runs before `deploy`, and the merge itself would be a production apply |
| Write PR 2 now and hold it | It would sit applied on DEV and turn the parity check red after 30 days |
| Re-check the cap right before `hold` | Leaves a saved request and a visible card that nobody waits for |
| Lower the whole `bindFailed` op to warn | Hides real faults |
| Drop the 42501 report | Hides a lost grant |

## Acceptance Criteria

### Pre-merge (PR 1)

- [ ] AC1 `git diff --name-only origin/main...HEAD -- apps/web-platform/supabase docs/legal apps/web-platform/lib/legal` prints nothing.
- [ ] AC2 Two calls racing for the last slot give exactly one `submit` and one session-full deny; each early exit frees its slot; the first and last status writes are unchanged.
- [ ] AC3 With five cards held, a re-ask of an approved request is refused with `APPROVAL_SESSION_FULL_DENY`, stays `approved`, and succeeds without a card after one slot frees.
- [ ] AC4 On the default schedule, naps 1-12 use the 5 s base and nap 13 the 10 s base; a full wait at minimum jitter ends at the 5-minute deadline with fewer than 60 reads.
- [ ] AC5 `WaitStatus` is an alias of `ApprovalStatus`; `tsc --noEmit` passes.
- [ ] AC6 A non-UUID `messageId` and a UUID with no matching row give the same deny text, op and extra at warn, the first with no database call; a read error gives `approval-bind-failed` at error.
- [ ] AC7 42501 on decide reports `approval-decide-refused` at warn on both surfaces, with no recipient, name, database text or raw user id; HTTP still returns the same 404 body; other codes still report `approval-decide-failed` at error.
- [ ] AC8 A thrown and a returned workspace-name error each produce one `inbox-workspace-name-lookup` event with no workspace id, and the nudge is still sent.
- [ ] AC9 For every capped field of the eight tools, at-cap input is accepted and over-cap input refused by both the tool schema and `canonicalizeAction`; the hash of a fixed sample equals its value on `main`; a stored row above a cap still renders.
- [ ] AC10 `AP432` maps to `cap_reached` with scope `requester`.
- [ ] AC11 `--check-anchors` passes; the CI battery arms report 438 rows, 432 killed, 4 equivalent and 2 residual.
- [ ] AC12 The `tenant-integration` job executed, not skipped, on the final head.
- [ ] AC13 The ADR-309 addendum, the CLO record, the pointer in the #4672 audit and the posture-row addition are in the PR, and none of them states a current flag state.
- [ ] AC14 The three new issues exist and are linked from #11534; #11534's table is rewritten and the issue is open; the PR body says `Ref #11534` and `Closes #12657`.

### Post-merge

- [ ] AC15 After the release, `SOLEUR_APPROVAL_SWEEP` markers continue and no new error-level approval op appears in Sentry for the release.
- [ ] AC16 PR 2 gets its own pipeline from the specification above and does not merge without U3.
