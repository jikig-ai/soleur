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

## Enhancement Summary

**Deepened on:** 2026-12-23. **Reviewers:** security, test design and data integrity on the revised plan, after the five-seat plan review; CTO, CLO and CPO rulings. **Not run:** the remaining plugin agents and external research, to keep the cost in proportion.

**What changed**
1. Two Guard 1 tests would have passed under the edit they exist to catch. They are rewritten, and a double release and a reverted first cap check now have tests and battery rows.
2. Status reads that could hang a session past Stop are bounded (1.4a, 2.3).
3. The early cap check has a contract for odd input, and AC9 no longer claims fields that the email card refuses first.
4. PR 2's down file refuses to run out of order, and its rollback order is an explicit exception to the runbook.

## Overview

#11534 lists what was left over from the durable approval queue (ADR-309). Every row was checked against the code at `de39805f1d` and ruled on; the reasoning is in `knowledge-base/project/specs/feat-one-shot-11534-approval-queue-hardening/decision-challenges.md` (ids R1-R21, L1-L8, U1-U3).

The work ships as three PRs, in this order:

| PR | Content | Migration | Gate |
|---|---|---|---|
| PR 0 | #13931: the last mutation-battery arm follows `DECLARED_TOTAL`. CI files only | No | Normal review. Has its own short plan |
| **PR 1 (this branch, #14584)** | Session slot reservation (`Closes #12657`), input caps, poll back-off, log levels, silent catch, client support for the new cap code | **No** | Normal review, CPO sign-off, CLO record |
| PR 2 | The per-requester cap: `create_approval_request` re-created by one new migration | **Yes, the only one** | Held. Merging runs `migrate` against production, so it needs the operator's typed go naming the PR |

**The code-only rows do not wait for the migration.** PR 1 is safe with or without PR 2: until PR 2 is applied, the database never raises `AP432`.

**Update 2026-12-23T12:38Z: a read-only listing, authorised by the operator, shows the flag ON for every production workspace (U1 in the decision record). Where this plan says "unverified", cite that dated listing instead.**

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
| The flag is uncreated and OFF | Later records show ON; unverified since | See Overview; U1, U2 |
| #12657: re-check right before `hold` | The row and card already exist there | Reserve before `submit` (R3) |
| The drift test forces cap parity | It compares keys, one sample and defaults, never caps | Extend it (Guard 2) |
| zod `.max()` counts like the email card | zod 4.6.6 counts code points; the card counts UTF-16 units | Documented; the card is stricter (R10) |

## Research Insights

**Premise validation.** #11534, #12657, #11300, #9601, #11637, #13931 and #7893 are open; #12606 closed on inactivity 2026-12-11. No open PR touches `server/approval`; PR #14403 claims migrations 207-211. No remote ref or worktree holds 212. `collision-precheck.sh` reported only this branch's own PR plus unrelated test runs in other worktrees.

**Code facts**
- `runApprovalGate` awaits the flag, the resolver and `submit` before `hold` raises `pendingGates` (`server/permission-callback.ts`, `holdForUser`).
- `holdForUser` uses `pendingGates` to decide the first and last status writes, so a reservation must not live in that counter.
- The tool schema and the canonical spec must have equal caps. If the tool were stricter, the Owner's approval would be spent on a call the tool then refuses.
- `buildGateCard` already refuses an over-long email `to`, `replyTo`, `recipient`, `subject` and `body`, before any new check runs.
- `readStoredApproval` re-hashes without re-parsing, so a stored row above a new cap still renders and can be decided.
- `reportApprovalOp` ignores a per-call level: a new severity needs a new op.
- supabase-js returns `{ error }` instead of throwing, so the catch alone misses most failures.
- GitHub's REST page for pulls states no maximum title or body length.

**Learnings applied:** `2026-03-20-supabase-silent-error-return-values.md`; `2026-07-17-test-only-override-seam-leaves-prod-default-untested.md` (assert the default poll schedule, not only an injected one); `2026-07-16-a-mutation-battery-only-covers-what-you-mutate.md`; `2026-05-06-supabase-default-privileges-defeat-revoke-from-public.md` and `2026-05-22-tenant-integration-runtime-failures-post-mig-059.md` (PR 2).

**Property list**
1. One `createCanUseTool` instance (one leader run on the legacy runner, one Query on cc) never has more than five approval-queue requests past the reservation or held.
2. An input over a stated limit is refused before a card is shown. For every field the email card does not already refuse, the refusal names the field and limit.
3. A waiting agent costs fewer reads and sees a decision within about 12 s.
4. A refused decision is visible as a refusal, not as a fault.
5. A bad model argument is not reported as a server fault, and a real fault still is.
6. A failed workspace-name read is visible.
7. One member who is not an Owner is held to about ten pending requests, half the workspace cap. Concurrent creates can overshoot slightly, as with AP429 and AP430.

**Cut list:** a lock or a database-side session cap (property 1 is per process); a cause field on the refused reply lookup (it would reveal whether an id exists); concurrent cron sends; code that enforces the cohort rule.

**Not run:** community and functional-overlap discovery, and external research. This is internal hardening of an existing module, so a registry skill could not replace it.

## Open Code-Review Overlap

Two open code-review issues name `server/ws-handler.ts`: #3374 (slot-reclaimed frame) and #2191 (session timers). **Acknowledge** both: they concern other parts of the file. No other planned file matched.

## Implementation Phases

Write the failing test first in every phase. Paths are under `apps/web-platform/`.

### Phase 0 — re-probe
0.1 Rebase on `origin/main`. Re-check that no open PR touches `server/approval/`.
0.2 PR 0 (#13931) runs as its own pipeline. If it has not merged when PR 1 is otherwise ready, PR 1 hand-edits the literals (R19).

### Phase 1 — session slot reservation (`Closes #12657`)
1.1 In `createCanUseTool`, add `let reservedGates = 0` and `const openGates = () => pendingGates + reservedGates`. Both existing cap checks use `openGates()`, and both `platform-gate-too-many-pending` log lines gain `held` and `reserved`; the first also gains `conversationId`, which only the second carries today.
1.2 Add a required `reserveSlot: () => boolean` to `RunApprovalGateArgs` (`server/approval/gate-flow.ts`). Call it after the `// 3. Create-or-find` comment, directly above `let submitted`, so battery row G1-5h keeps its anchor. False at the cap, otherwise it increments.
1.3 In the gated branch, per call: `let reserved = false` and a `releaseSlot` that, only when `reserved` is set, clears it and decrements. The `hold` closure calls `releaseSlot()` and then `holdForUser`, with nothing awaited between. A `finally` around `runApprovalGate` calls it too.
1.4 Bound the role read: run `viewerRole()` through `boundedByAbort` with `GATE_VIEWER_ROLE_DEADLINE_MS = 5_000` (shipped as `GATE_READ_DEADLINE_MS`; the helper returns the value) and a test override beside `onRequestedDeadlineMs`. The helper returns only an outcome, so the closure stores the role and it is used only on `ok`; a late answer is ignored. `combineSignals` currently runs after the role read, so move it above the `submit` switch (`consume_rejected` returns earlier). Declare the override in `gate-types.ts`. Keep the strings that battery rows `G1-R9` (`viewerRole = "member"; // read-only card is the safe default`) and `G1-PL5` (`viewerRole,`) anchor on, or re-anchor them. Timeout gives the read-only card and `viewerRoleFailed` with `extra.cause: "timeout"`; abort gives the read-only card with no report. `submit` stays unbounded: a client deadline cannot cancel the write (R3).
1.4a Bound the status read in `refineConsumeReason` the same way, at both call sites: 5 s, a closure for the value, and on timeout, abort or error keep the original reason and denial text. On the `consume_rejected` exit it runs while the slot is held (R3).
1.5 On a refused reservation, report `capReached` with `extra.scope: "session"` and return `APPROVAL_SESSION_FULL_DENY`. Reword the `capReached` message, which says the request "was not saved".
1.6 Tests: see Guard 1. The existing helpers do not fit: the `call` helpers in the gate-flow tests build a new gate for every call, and `setup` in `legacy-push-owner-fallback.test.ts` fixes the flag off. Write a `setup` that returns one `createCanUseTool(ctx)` and accepts overrides for `isEnabled`, the resolver, `submit` and `viewerRole`, a `waitOptions.sleep` that never resolves, and a distinct approval id per card. Park a call by deferring `resolveServerDerived`. Move `FakeDb` out of `gate-flow.test.ts` into a shared helper for the re-ask case.

### Deny texts (Phases 1, 3, 5, 6)

| Constant | Text |
|---|---|
| `APPROVAL_SESSION_FULL_DENY` (new in `gate-flow.ts`, replaces `PLATFORM_GATE_TOO_MANY_PENDING_MESSAGE` at all three session checks) | "Too many approvals are already waiting in this session, so this action was not performed. Tell the user that the waiting ones must be answered or declined first (some can only be decided by a workspace Owner), then ask whether to retry. Do not retry on your own. If a workspace Owner already approved this exact action, that approval stays valid until it expires and is used when the action is repeated with identical arguments (for a push, also the same commit)." |
| `APPROVAL_TOO_MANY_PENDING_DENY` (all database caps) | "Too many approval requests are already waiting for a workspace Owner, so this one was not saved and the action was not performed. Do not retry on your own. Tell the user that a workspace Owner must approve or decline waiting requests in the inbox, or wait for them to expire (within 24 hours), then ask how they want to proceed." |
| `APPROVAL_REPLY_TARGET_DENY` (new) | "The inbound email to reply to could not be used (the id is not valid, the item is not available to this user, or it has no sender address), so nothing was sent. Check the id once with email_triage_get. If it is not found, or the reply is refused again, stop and tell the user." |
| Over a cap (new; `{field}` and `{limit}` come from `TOOL_INPUT_CAPS`) | "The {field} is over its limit of {limit}, so the action was not performed. Tell the user the limit was hit and ask how to proceed. Do not cut the text on your own." |

**Changed at review:** the shipped session-full text, the second over-cap text for the four GitHub and share tools, and `EMAIL_DENY_BODY` differ from this table; `decision-challenges.md` ("Amendments at code review") holds the rulings and the code holds the words.

The last text carries no "shorten it", because some of these fields are legal disclosures (L8).

### Phase 2 — wait loop
2.1 `server/approval/waiters.ts`: add `POLL_FAST_READS = 12` and `POLL_SLOW_INTERVAL_MS = 10_000`. Naps 1-12 use `POLL_INTERVAL_MS`, later naps the slow interval, both with 20% jitter. `MAX_POLL_READS` stays 60. Rewrite the header promise to "within one poll interval (about 5 s in the first minute, then about 10 s and at most 12 s)".
2.2 `import type { ApprovalStatus } from "./service"; export type WaitStatus = ApprovalStatus;`.
2.3 In `waitForDecision`, race `deps.read()` against the existing `aborted` promise and a 5 s real timer, cleared after each read. Today a hung read outlasts both Stop and the 5-minute deadline. Abort returns `aborted`. A timeout counts as a read error with code `read_timeout` and continues; it never returns a decision, and a late answer is ignored. Do not use `deps.sleep` for this timer (test fakes resolve at once), do not import from `gate-flow.ts` (a cycle), and keep the lines `G1-W1` to `G1-W6` anchor on.
2.4 Tests for 2.3: a read that never settles ends `aborted` on abort, and `timeout` at the deadline with `readErrors` above 0; a late `approved` releases nothing.
2.5 Tests: the default schedule at the 12/13 boundary; a full wait at minimum jitter reaches the 5-minute deadline (about 45 reads). Rewrite "jitters the poll interval within +-20% of the base" for both intervals.

### Phase 3 — bind failures (`server/approval/gate.ts`, `gate-flow.ts`)

| `email_reply` condition, in order | Throws | Reported as |
|---|---|---|
| `!isUuid(messageId)`, before the tenant client opens | `ApprovalCanonicalError("invalid_input")` | `invalidInput`, warn, `stage: "bind"`, `APPROVAL_REPLY_TARGET_DENY` |
| read `error`, or the tenant client fails | plain `Error` | `bindFailed`, error, `APPROVAL_UNAVAILABLE_DENY` |
| no row, or no usable sender | `ApprovalCanonicalError("invalid_input")` | identical to the first row |

A missing id never reaches this step, because `buildGateCard` refuses it first. The bind catch gains a branch for `invalid_input`. The first and third rows must be indistinguishable in text, op and extra. Everything else that reaches the bind catch stays `bindFailed`. Keep the expression `typeof sender !== "string" || sender.length === 0` and the existing test title (battery anchors). Check `error` before the row. Add a test for each error class, one with `{ data: null, error }` that must not become an `ApprovalCanonicalError`, and one that a non-UUID id makes no database call.

### Phase 4 — refused decisions and the silent read
4.1 `server/approval/ops.ts`: add `decideRefused` (`approval-decide-refused`, warn).
4.2 `server/ws-handler.ts`: on 42501 report `decideRefused` with `tags.surface: "ws"` and send "Your decision was not recorded. The request may no longer be available, or you may not be able to decide it; only a workspace Owner can. Reload the page to see its current state." The text is identical for every 42501 and the frame carries no code or cause. Other errors keep `decideFailed` and the current text. Import `ApprovalServiceError`.
4.3 `app/api/approvals/[id]/decide/route.ts`: report `decideRefused` with `tags.surface: "http"`; the 404 body is unchanged. Its test asserts no report today; change that assertion. In `ws-handler-approval.test.ts`, "a refused decision (non-owner, unknown id, RPC error)" uses 42501 and is the only positive check of `approval-decide-failed`: split it and keep a case with another code.
4.4 `server/notifications.ts`, workspace-name read: call `warnSilentFallback` (feature `inbox`, op `inbox-workspace-name-lookup`, extra `{ inboxItemId, cause: "threw" | "error" }`) for a throw and for `ws.error`. Pass `null` as the error, because the error object would put database text in the log, and a static `message`. Set `cause` inside the `try`/`catch` and report once after it, in its own guard, so a logging failure can neither report twice nor drop the nudge. A missing row with no error stays silent. The nudge is still sent.
4.5 Logging conditions (L5): static messages; user id only through the context field that is hashed, never a tag; no lookup of the refused row; no name, recipient or database text; the reply never says whether the request exists.

### Phase 5 — input caps
5.1 Export `TOOL_INPUT_CAPS` from `server/approval/canonical.ts` and use it in `SPECS` and in `github-tools.ts`, `kb-share-tools.ts` and `email-triage-tools.ts`:

| Field | Cap |
|---|---|
| `to`, `replyTo`, `recipient` (model-supplied) | 320 |
| email `subject` / `body` | 200 / 4000 |
| `postalAddress`, `optOut`, `ftcDisclosure`, each `art14` field | 4000 |
| push `branch`, PR `head` / `base`, workflow `ref` | 255 |
| PR `title` / `body` | 256 / 65536 |
| workflow `inputs` | 25 keys, and `JSON.stringify(inputs).length <= 65535` |
| `documentPath` (share create) | 1024 |

5.2 Export `overCapField(tool, input)`, returning `{ field, limit }` or null. `permission-callback.ts` calls it for approval-required tools right after `buildGateCard`, with the flag on or off, so nobody approves a card the tool would then refuse. It must never throw, because it runs outside the `try` in `runApprovalGate`:
- it reads only its own closed field list, checks a string field only when the value is a string, and counts code points;
- it enters `art14` and `inputs` only when they are plain objects; anything else returns null and is left to the schema;
- for `inputs` it counts keys first and stringifies only at 25 or fewer; a failed stringify counts as over the cap;
- it returns null for `credential_vend` and any tool with no entry.

The five email fields that `buildGateCard` refuses first keep their card texts (`EMAIL_DENY_*`). `EMAIL_DENY_BODY` said "Shorten the body"; the CLO ruled at review that it changes in this PR.

On a hit: report `invalidInput` with `extra: { stage: "cap", field }` and return the cap text. `field` is only ever a key of `TOOL_INPUT_CAPS`, never a zod issue path. Any failure under `inputs` reports just `inputs`, with the limit "25 entries or 65535 characters as JSON". Never log the value or its length.
5.3 The canonical schema stays as the backstop. Leave the existing `.max(EMAIL_*)` calls in `email-triage-tools.ts`; the parity test ties them to the new values. Do not import `outbound-compliance.ts` into `canonical.ts`.
5.4 Replace the header rule "no length cap" with: a cap refuses, never truncates, and equals the tool's own cap; string caps count code points, the `inputs` cap counts UTF-16 units, and the email card's stricter unit count applies first. Say the PR caps are our own review limits. Hashes of accepted input do not change.
5.5 Existing tests that build over-cap input through `canonicalizeAction` will fail. In `render.test.ts` ("a 100 KB body is rendered in full", and the control-character subject case) build the oversized stored action by hand and keep both titles; that also proves a stored row above a cap still renders. In `canonical.test.ts` ("does not truncate") compare an at-cap body with its prefix, and add a named test "cap + 1 is refused as invalid_input", which is the detector of `G1-C14`.
5.6 Tests: see Guard 2.

### Phase 6 — client half of the per-requester cap
`server/approval/service.ts`: add `AP432: "requester"` to `APPROVAL_CAP_CODES` and to the catch in `createApprovalRequest`. Comment: "AP432 is raised by `create_approval_request` only; the vend half (CTO F24) is still owed before PR-4." Leave `vend-agent-text.ts`, its test and the copy deck alone. Test: `AP432` gives `cap_reached` with scope `requester`, never `createFailed`.

### Phase 7 — mutation battery (last commit)
`test/approval-guard1-mutation.test.sh`: add `G1-PC3-slot-not-reserved`, `G1-PC4-slot-leaked-on-early-exit`, `G1-PC5-hold-keeps-the-reservation`, `G1-CAP5-full-session-slot-ignored`, `G1-CAP6-role-read-unbounded`, `G1-PC6-slot-released-twice`, `G1-CAP7-first-cap-check-ignores-reservations`, `G1-C14-canonical-cap-dropped`. Re-anchor `G1-LO7`, `G1-CAP3` (and its test title), `G1-C12`, `G1-GD18`. Update the pinned per-file test counts, and add a `FLOOR` entry for the new test file. `DECLARED_TOTAL` and `MIN_MUTANTS` 432 to 440; the must-kill census (`MUST_KILL_ROWS`) and `MIN_KILLED` 426 to 434; equivalents 4 and residuals 2 unchanged. `MIN_CHECKS` 925 to 942: two per new row, plus one control file (R17 says 941, which leaves that file out); confirm from the run. `G1-PC5` breaks many tests, so give it a measured `blast=`, and check `G1-PC4`. Without PR 0, also move every literal listed in #13931. Run `--check-anchors` first, then the edited rows; CI runs the full arms.

### Phase 8 — records
8.1 ADR-309 addendum (see Architecture Decision).
8.2 `soleur:legal:clo` at ship, against the final head, writes `knowledge-base/legal/audits/2026-12-counsel-review-11534.md`. It assesses the diff as live, answers the #4672 triggers and trigger 1 of the PR-3b2 review, and carries the short catch-up table of L2. It must not describe the field caps as making a notice compliant (L8). Rename the file if the merge month changes. This plan does not draft the verdict.
8.3 `2026-10-counsel-review-4672.md`: one frontmatter key pointing to the later reviews. The signed text does not change.
8.4 `compliance-posture.md`, approval-queue row, add: "**[Added <date> (Ref #11534; fires on the merge of the pull request that carries it):** (j) is not discharged. Limbs (i) and (ii) are implemented (PR #12336). Limb (iii) of ADR-309 checklist item 1 is open and also binds, so the rule remains single-member workspaces only. This pull request closes no limb and permits no non-canary ON.**]**"
8.5 After checking for duplicates, file three issues: ref-sha pinning (R11), cohort limb (iii) with the tenant client (R16), 9b(a) (R16). Each says "trigger treated as fired" and "due 2027-01-31 or before any non-canary ON is confirmed, whichever is first".
8.6 Rewrite the #11534 table to the rows that remain: PR 2 (dated 2027-01-31), R12, R13, R14, L4, and an inbox requester label so an Owner can see whose requests fill the queue. Add the R8 closing text: "The four were never recorded by name, so we do not claim each was killed individually. The gated suites they waited for now exist, and migrations 180, 198 and 199 are frozen by `lint-migration-immutability.sh`."
8.7 Reopen #12606 as the home for U1. Separately from the PR, comment on #7893 (code-only PRs never reach the counsel gate).
8.8 File a separate issue (engineering and legal) for a defect that predates this work: `sendCompliantOutbound` checks that the compliance fields are filled in but sends only `text: bodyText`, so nothing ensures the recipient sees the postal address, opt-out or Art. 14 text. Do not fix it here, and do not state whether any email went out without them.
8.9 The PR body lists the changed texts, says the flag state is unverified and that the change may be live at deploy, and says #12668 (a member can push through Bash without Owner approval) stays open.

### PR 2 specification (not written in this branch)
Start after `verify-peer-deploy` passed for a release that contains PR 1's merge commit (PR 1's own or a later one, because a superseded deploy skips that job). Check again right before merge that the version production serves contains it. Pushing a migration applies it to the shared DEV database, so do not open the branch early.
- Re-probe the ordinal (212 is free today). `<N>_approval_request_requester_cap.sql` re-creates `create_approval_request` only, from the body in migration 198, with `SET LOCAL lock_timeout = '5s'`, the pinned search path and the restated REVOKE/GRANT.
- One added check between the AP429 and AP430 blocks, inside the existing `IF NOT EXISTS` so a re-ask is never blocked: when `NOT COALESCE(public.is_workspace_owner(p_workspace_id, p_requested_by), false)`, count pending, unexpired, tool-call rows for that workspace and requester; at 10, raise `AP432` with the existing message text.
- Down file: one `BEGIN;`/`COMMIT;` pair, `SET LOCAL lock_timeout = '5s'`, a `DO` block that raises "<N> down refused" unless `approval_request.notify_sent_at` and `create_vend_approval_request` exist, then 198's `create_approval_request` byte for byte with its REVOKE/GRANT. Without that check, running 198's down first would leave a body that writes a dropped column, and every new request would fail while `verify/180` stays green. The up file has the same check as a "Precondition failed" block.
- `verify/<N>_*.sql`: `to_regprocedure`, and one ordered match on the live function text: `AP429`, `is_workspace_owner(p_workspace_id, p_requested_by)`, `requested_by_user_id = p_requested_by`, `>= 10`, `AP432`, `AP430`. `verify/180` and `verify/198` pass with the new check missing, so only this file can detect that.
- Tests: a body-edit test, and real-database cases in `approval-request-vend-surfaces.integration.test.ts`, whose `createTool` needs a `user` option because it always acts as an exempt Owner. Cases: member refused at the 11th, Owner not, second member not, a demoted Owner above ten refused, an idempotent re-ask never blocked, vend rows not counted, pending rows of an archived conversation still counted. Raise the `rls-authz-fuzz.yml` floor by the cases added; add battery rows.
- Add the down to `PIN_LATER` in `scripts/dev-ledger-parity.test.sh`. In `docs/migration-rollback.md`, keep the heading "Approval-request migrations (180, 189, 198, 199)" unchanged, because scripts, tests and frozen migrations cite it; add <N> to the order list, the table and the restore step in the body.
- Rollback has its own order, an exception to that document's "Order": (1) merge a PR that deletes `verify/<N>` and the tests that read it and keeps PR 1's client code; (2) after its release passes, run the <N> down, before 199's and 198's; (3) only then may a PR take the app below PR 1. Preferred: a forward migration that restores 198's body. If the app must go back first, refusals read as "approval unavailable" and nothing is released.
- Accepted: rows of an archived or deleted conversation cannot be decided, and count until they expire within 24 h. Excluding them would let a member bypass the cap by archiving.
- It is raised for tool calls only and does not meet the vend cap owed before PR-4 (CTO F24).
- It must not touch `approval_request_inbox_settle`, `anonymise_approval_request`, `sweep_approvals` or the F4 test, and it adds no column, counter or per-person reporting (L1, L4).
- Its own CLO record, a `soleur:gdpr-gate` run, and U3 before merge.

## Files to Create

- `apps/web-platform/test/approval/session-slot-reservation.test.ts`
- a shared `FakeDb` helper beside the approval tests
- `knowledge-base/legal/audits/2026-12-counsel-review-11534.md` (by the CLO agent)

## Files to Edit

Under `apps/web-platform/`:
- `server/permission-callback.ts`
- `server/approval/gate-flow.ts`, `gate.ts`, `waiters.ts`, `ops.ts`, `service.ts`, `canonical.ts`, `gate-types.ts`
- `server/ws-handler.ts`, `server/notifications.ts`, `app/api/approvals/[id]/decide/route.ts`
- `server/github-tools.ts`, `server/kb-share-tools.ts`, `server/email-triage-tools.ts`
- `test/approval/`: `gate-flow.test.ts`, `gate-deps.test.ts`, `waiters.test.ts`, `service.test.ts`, `canonical.test.ts`, `canonical-schema-drift.test.ts`, `render.test.ts`, `legacy-push-owner-fallback.test.ts`, `notifications-approval.test.ts`, and the other files that build `RunApprovalGateArgs` (`gate-flow-requester`, `gate-flow-grant-deny-paths`, `gate-flow-resolver-snapshot`, `gate-flow-payload`, `approval-ops-real-sink`)
- `test/permission-callback-platform-gate-expiry.test.ts` (pins the old session text)
- `test/server/ws-handler-approval.test.ts`, `test/server/approval-decide-route.test.ts`
- `test/approval-guard1-mutation.test.sh`

Records: `ADR-309-durable-action-bound-approval-requests.md`, `knowledge-base/legal/compliance-posture.md`, `knowledge-base/legal/audits/2026-10-counsel-review-4672.md`.

No file under `apps/web-platform/supabase/`, `docs/legal/` or `lib/legal/`.

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - an action that runs without the Owner's approval, or differs from what they approved. This is the worst case; the test in Guard 1 row 8 exists for it;
  - an agent that says too many approvals are waiting when none are, because a slot leaked. A slot that is only reserved also counts, and the text says "or being prepared" (review UI-2);
  - an Owner whose role read takes over 5 s gets the read-only card for that wait; the inbox row shows the usable one, and so does a reload once the role read succeeds (review UI-3);
  - Stop, or an Owner's answer, that seems to do nothing while the conversation write for a new card is stalled (older than this PR, #14602);
  - an approval that expired but is told to the user as denied, when the status read fails or is slow. It is reported to us;
  - an agent that rewrites over-limit text it wrongly takes for its own. The new action still needs its own approval card;
  - a decision made over HTTP takes effect up to about 12 s later after the first minute (R4); after a decision refused over WebSocket the card offers Approve again (see Risks); a request saved before the caps and over one can be approved but never used, and expires within 24 hours (see Risks);
  - an over-long email body whose disclosures the agent shortens to fit. The refusal no longer asks for that (CLO, 2026-12-23);
  - an Owner whose valid decision is refused with a wrong reason;
  - legitimate work refused by a new limit that nobody names;
  - a member told to clear a queue that only an Owner can clear.
- **If this leaks, the user's data is exposed via:** a Sentry event carrying a recipient, workspace name or raw account id from the new reports, or a reply that tells a non-Owner whether a request exists.
- **Brand-survival threshold:** single-user incident

CPO sign-off: given 2026-12-23 with conditions (see Domain Review). `soleur:engineering:review:user-impact-reviewer` runs at review.

## Architecture Decision (ADR/C4)

### ADR
Amend ADR-309 with a dated addendum in PR 1. It records: the bound per `createCanUseTool` instance and how the reservation works, superseding the overshoot sentence in invariant 9 and "tracked in #12657"; `submit` and the `waiting_for_user` hold write as the two unbounded residuals (the second added at review); caps refuse and never truncate, plus a new step in "Adding a gated tool" (cap every string and record field on both sides); the poll schedule, superseding "about every 5 s, at most 60 reads"; the refused-decide op; each #11534 trigger evaluated; and that #12668 stays open. It describes `AP432` as adopting, true only once PR 2 is applied. It repeats that the flag state is unverified. No new ADR.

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
    detection: warn log decision=platform-gate-too-many-pending with reserved above 0 on repeated refusals for one conversationId, minutes apart (layer 3, Better Stack). approval-cap-reached with scope session only marks a lost race
    alert_route: Better Stack search on that decision; warn level, no paging rule
  - mode: the role read stalls
    detection: approval-viewer-role-failed with extra.code role_read_timeout (layer 2, Sentry)
    alert_route: Sentry search; the card is sent read-only, or the action is refused on the legacy card
  - mode: the status read after a refused consume fails or is slow, so an expiry may be told as a denial
    detection: approval-wait-read-failed with extra.stage refine-consume (layer 2, Sentry)
    alert_route: Sentry search; warn level
  - mode: the decide RPC loses its grant and every decision is refused
    detection: approval-decide-refused with tag refusal=privilege (layer 2, Sentry only; the tag is not in the log line). A burst of rpc_refused proves nothing, one user can cause it
    alert_route: Sentry search on op approval-decide-refused; the unanswered-gate alert still pages when requests go unanswered
  - mode: a real bind fault (repository, HEAD, read error)
    detection: approval-bind-failed at error level, now without model-argument noise (layer 2, Sentry)
    alert_route: Sentry issue at error level
  - mode: the workspace-name read fails
    detection: inbox-workspace-name-lookup with cause threw or error (layer 2, Sentry)
    alert_route: Sentry search; warn level, the nudge still goes out
  - mode: a cap refuses legitimate input
    detection: approval-invalid-input with stage cap and the field name (layer 2, Sentry); for the five email fields the card refuses first, warn log decision=platform-gate-unreviewable with overCapField (layer 3, Better Stack)
    alert_route: Sentry search on op approval-invalid-input
logs:
  where: container stdout to journald, Vector to Better Stack (unchanged)
  retention: existing Better Stack retention of the web-platform source
discoverability_test:
  command: git grep -lF 'reportApprovalOp("decideRefused"' -- apps/web-platform/server/ws-handler.ts "apps/web-platform/app/api/approvals/[id]/decide/route.ts"
  expected_output: "decide/route.ts"
```

## Encryption Posture

Not applicable to PR 1: no store, no migration, no new connection. PR 2 replaces a function on an existing table and states its posture in its own plan.

## Guard Contract

### Guard 1 — session slot reservation (`test/approval/session-slot-reservation.test.ts`, battery rows PC3-PC6, CAP5-CAP7, LO7)

**Property:** at any instant, the platform-gate cards held plus the reservations of one `createCanUseTool` instance number at most five, and every reservation is given back exactly once.

**Assembly:** every way a gated call takes or gives back a slot: `reserveSlot` before `submit`; the `hold` closure; the `finally` around `runApprovalGate`; and the two `openGates()` checks. The chokepoint is `createCanUseTool`, the only production caller of `runApprovalGate`. Bash cards raise `pendingGates` without checking the cap; they are outside the property.

**Mutation matrix:**

| # | Edit | Must fail |
|---|---|---|
| 1 | `reserveSlot` returns true without incrementing | four cards held, two calls parked before `submit`, both resumed in one tick: two submits instead of one |
| 2 | drop the release in `finally` | four cards held, one call exits early, the next must reach `submit`. One case per exit: submit throws, database cap, `consume_rejected` (also with a status read that never settles), `not_waitable`, `released`, and `released` with the call signal aborted |
| 3 | `hold` keeps the reservation | five cards opened one after another, each held before the next starts: all five must be held. Opened together, this edit would go unnoticed |
| 4 | ignore a false `reserveSlot` | case 1 submits a sixth request |
| 5 | move the reservation after `submit` (reorder) | case 1, which observes while `submit` is parked |
| 6 | keep the first call's reservation and let a second call skip it | case 1 counts every call, not only the first |
| 7 | remove the role-read bound | a role read that never settles: the card still goes out, and an abort frees the slot |
| 8 | an exit path returns allow without a spent approval | every exit in case 2 except a live `released`, and a refused reservation: deny and no grant written. A live `released` allows, because `submit` already consumed the approval: exactly one grant |
| 9 | the release is not idempotent (`reserved` is not cleared) | five held, one answered, a sixth held: a seventh must be refused |
| 10 | revert the first `openGates()` check to `pendingGates` | four held and one parked in `submit`: a `create_issue` call must be denied with no card |
| 11 | revert the second `openGates()` check | one call reads the flag as off and parks in its role read; another reserves the fifth slot; the first resumes and must be refused. Hold the four with cards that are not approval-required, on a fresh instance |

Rules for these cases: free a slot only through the per-call signal, because a session abort makes every later call deny before `submit`. In row 7 use a 2 s test timeout, a long deadline for the abort case, and one case on the default 5 s with fake timers.

Also: four held and an approved re-ask parked before `submit`; the fifth slot fills; the re-ask resumes. Expect the session text, no `submit`, and the row still `approved`; after one release the same call succeeds with no card. The first `waiting_for_user` and last `active` writes stay single.

**Harness rows:** the two parked calls resumed separately, with one card released between, give two submits; this shows case 1 depends on the overlap. Must pass: five calls of five different tools, and a sixth after one is answered.

**Anchor:** the battery's `DECLARED_TOTAL`, `MIN_CHECKS` and explicit survivor lists must also move for a row to disappear.

### Guard 2 — input caps (`test/approval/canonical-schema-drift.test.ts`, battery row C14 through `canonical.test.ts`)

**Property:** every model-supplied free-text or record field of the eight tools has an upper bound, and the tool schema and the canonical spec have the same one.

**Assembly:** the shapes of all eight tools as captured from their registrations, unwrapping `optional` and `default` and descending into `art14`. Fields come from the schemas, never from a hand-written list. UUIDs, enums, numbers and booleans are bounded by type. The walk uses `.maxLength`, unwraps through `def.innerType`, visits every top-level key, exempts exactly `format === "uuid"` (a `.regex()` sets a format too), and reports any node type it does not know. `create_issue` is also captured and is out of scope. The rule inside a `refine` cannot be read, so `inputs` is tested by behaviour on both sides: JSON lengths 65535 and 65536, and 25 and 26 keys.

**Mutation matrix:**

| # | Edit | Must fail |
|---|---|---|
| 1 | drop a cap from one canonical field | cap + 1 is accepted by `canonicalizeAction` |
| 2 | drop a cap from one tool field | the walk reports an unbounded string |
| 3 | change one side by one | at-cap or cap + 1 disagrees |
| 4 | add a second, uncapped string after a capped one | the walk reports it |
| 5 | truncate instead of refusing | cap + 1 is accepted |
| 6 | drop the `inputs` refinement on either side | 26 keys, or an oversized value, is accepted |
| 7 | dispatch: the walk returns nothing | the test requires eight tools and every top-level key of each |
| 8 | change a value in `TOOL_INPUT_CAPS` | the 5.1 table is pinned as literals in the test |
| 9 | drop the early `overCapField` call | flag off, an Owner, a PR title at cap + 1: no card, and the text names field and limit |
| 10 | count UTF-16 units instead of code points | `overCapField` returns null for `emoji.repeat(cap)` |

**Harness rows:** a fixture shape with one uncapped nested string must be reported. Must pass: `emoji.repeat(cap)` (not through the email card, which counts units), a 25-key `inputs`, and `art14: null`, `inputs: null`, `inputs: []` and an own `__proto__` key without a throw.

**Anchor:** the email caps in `outbound-compliance.ts`, a file this change does not edit.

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
| The new test file and the deny texts | — | inferred — justification: the test covers ask 14; the old texts become false once the new refusals exist |
| 8.8 | — | inferred — justification: the CLO found it while ruling on ask 16; it is recorded, not fixed |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: about 31 | Estimated changed lines: about 750
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR 0 (CI), PR 1 (code), PR 2 (migration), as ruled in R1 and R19. PR 1 stays whole: five of its files change only because a type gained a required field, and one CLO review covers it.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings R1-R21, amended after plan review (R3, R4, R6, R7, R10, R17, R20).

### Legal

**Status:** reviewed
**Assessment:** CLO rulings L1-L8. No published document changes. Section 4.15 stays true: notifications keep fixed wording, the expiry notice still goes only to unanswered requests, and no action text reaches logs. `soleur:gdpr-gate` ran on this plan on 2026-12-23: no finding, because PR 1 adds no column, table, foreign key, vendor or special-category field. PR 2 repeats it.

### Product

**Status:** reviewed
**Assessment:** CPO signed off with conditions, 2026-12-23. C1 (missing failures, no exit allows): User-Brand Impact, Guard 1 row 8. C2-C4 (truthful texts, caps name the field): the deny-text table, 4.2, 5.2. C5 (flag state goes to the operator before PR 1 merges): U1, U2, AC16. C6 (dated issues): 8.5. C7 (PR 2 dated): 8.6. C8 (#12668 stays open): 8.9. The CPO recommends narrowing the flag to Jikigai-owned workspaces until limb (iii) closes; that decision is U1.

### Product/UX Gate

**Tier:** none. No page or component file changes. One WebSocket sentence and four agent-facing texts change.

## Risks and Sharp Edges

- A stalled `submit` holds its slot until the network layer gives up. So does the `waiting_for_user` write of `holdForUser` (older than this PR, #14602), which also delays Stop and an Owner's answer. Both are accepted because a client deadline cannot cancel a write (R3).
- A wait can overrun its deadline by at most one 5 s read.
- The database caps are approximate: the counts take no lock, so parallel sessions can overshoot slightly.
- After a refused decision the chat card still says "Recording your decision..." for about 20 s and then offers Approve again. The new sentence tells the reader to reload; a proper fix needs a new wire outcome and a card change.
- A request above a new cap that was saved before the deploy can still be approved, but its re-ask is refused. It ends when the row expires, within 24 h.
- `server/approval/` is in the credential broker's import closure: no new import in `canonical.ts`.
- Update a pinned count only from a run's output.

### Precedent diff

| New behaviour | Precedent | Difference |
|---|---|---|
| `AP432` check (PR 2) | `create_approval_request` in migration 198: `SECURITY DEFINER`, `search_path = public, pg_temp`, caps as plain counts inside `IF NOT EXISTS`, `REVOKE` from all four roles, `GRANT` to `service_role` | One more count. `COALESCE(is_workspace_owner(...), false)` follows `decide_approval`, so an unknown role is capped, not exempted |
| Role-read bound | `boundedViewerRole` in `vend-card-emit.ts`: 5 s, member on timeout, `cause: "timeout"` | Uses `boundedByAbort`, because the gate must also stop on abort. `vend-card-emit.ts` imports from `gate-flow.ts`, so the gate cannot import back |
| Slot reservation | No precedent in `server/approval/`; the pattern is new | An in-process counter; JavaScript runs `reserveSlot` without interruption, so no lock is needed |

<!-- no-test-scenarios: server-only change; the guard cases and the acceptance criteria below are covered by the test suites -->

## Acceptance Criteria

### Pre-merge (PR 1)

- [ ] AC1 `git diff --name-only origin/main...HEAD -- apps/web-platform/supabase docs/legal apps/web-platform/lib/legal` prints nothing.
- [ ] AC2 Every Guard 1 case passes, and each matrix edit was seen to fail.
- [ ] AC3 The default poll schedule uses the 5 s base for naps 1-12 and the 10 s base from nap 13; a full wait at minimum jitter ends at the deadline with fewer than 60 reads.
- [ ] AC4 `WaitStatus` is an alias of `ApprovalStatus`; `./node_modules/.bin/tsc --noEmit` passes in `apps/web-platform`.
- [ ] AC5 A malformed `messageId` and one with no matching row give the same deny text, op and extra at warn, the first with no database call; a read error gives `approval-bind-failed` at error.
- [ ] AC6 42501 on decide reports `approval-decide-refused` at warn on both surfaces, with no recipient, name, database text or raw user id; HTTP returns the same 404 body; other codes still report `approval-decide-failed` at error.
- [ ] AC7 A thrown and a returned workspace-name error each produce one `inbox-workspace-name-lookup` event with no workspace id and no database text, and the nudge is still sent.
- [ ] AC8 Every Guard 2 case passes; the hash of a fixed sample equals its value on `main`; a hand-built stored row above a cap still renders.
- [ ] AC9 With the flag on and with it off, every capped field that the email card does not already refuse (compliance fields, branches, PR title and body, `ref`, `inputs`, `documentPath`) is refused over its cap before any card, with the field and limit named and neither the value nor its length in any log or event. Four of the five email card texts are unchanged; `EMAIL_DENY_BODY` is changed by CLO ruling (2026-12-23).
- [ ] AC10 `AP432` maps to `cap_reached` with scope `requester`.
- [ ] AC11 `--check-anchors` passes; the CI battery arms report 440 rows, 434 killed, 4 equivalent and 2 residual.
- [ ] AC12 The `tenant-integration` job executed, not skipped, on the final head.
- [ ] AC13 The ADR-309 addendum, the CLO record, the pointer in the #4672 audit and the posture-row addition are in the PR, and none states a current flag state as fact.
- [ ] AC14 The issues of 8.5 and 8.8 exist; #11534's table is rewritten and the issue is open; the PR body says `Ref #11534` and `Closes #12657`.
- [ ] AC15 Tests assert that each new op is emitted, not only registered.
- [ ] AC16 U1 and U2 were put to the operator before merge, and the answer is recorded.

### Post-merge

- [ ] AC17 After the release, no new error-level approval op appears in Sentry for it. If no `SOLEUR_APPROVAL_REQUESTED` marker appears in the window, record "not exercised" rather than a pass.
- [ ] AC18 PR 2 gets its own pipeline from the specification above and does not merge without U3.
