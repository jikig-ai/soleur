---
title: "Counsel review audit — #11534 / PR #14584 (approval queue: exact session limit, bounded waits, input caps, refusal reports), assessed as if the queue is live, with a late catch-up on #12967 and #13692"
type: counsel-review
date: 2026-12-23
issue: 11534
pr: 14584
related: [4672, 11637, 12657, 12967, 13692, 12137, 12216, 14308, 14598]
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-23
signed_off_by: "CLO agent function run via subagent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
reviewed_head: "c875b23aeaae35f5e3d9dfd7d844d2bd601adf7f, plus C1 in d2045540369e84324bf9f96ad1f2f142592b578e"
disposition: "DISCHARGED for the merge of PR #14584. The one in-PR condition, C1 (the deletion of one log field), landed in d204554036. The diff needs no change to a published legal document before the merge, and it changes none. It makes no sentence of Privacy Policy 4.15 untrue with the queue live. The five logging conditions of ruling L5 hold in the code. This record discharges no enabling condition of the approval queue, permits no non-canary ON, and does not replace the operator's answers under rows U1 and U2 of decision-challenges.md. Three gaps in the published text that are older than this PR were found: F1, a stored notification time (from #13692); F3, a sentence about log content and Sentry; and N1, the repository in some log lines."
in_pr_conditions:
  - "C1 — LANDED in d204554036, with a test that pins the absence of the field. apps/web-platform/server/permission-callback.ts, the `reserveSlot` closure: remove the `repo` field from its warning line (`stage: reserve`). The conversation id stays and is enough to find the session. Reason: Privacy Policy 4.15 does not list the repository, and this was the only place where the diff added it to a log line. No re-attestation is needed for this one deletion."
findings_older_than_this_pr:
  - "F1 — `approval_request.notify_sent_at` (migration 198, PR #13692) is written on ordinary tool-call rows, not only on credential vend rows. Privacy Policy 4.15 ('What is stored', 'Retention') and Article 30 register PA-38 (c) list the stored times and do not name it. Owner: the Gate C-5 legal PR (#11637 task 9.1), or 2027-01-31, whichever is first. See section 5."
  - "F2 — #14598: an outbound email passes the compliance check on the compliance fields, but the message carries only the body. Known, tracked, not changed here. See section 7."
  - "F3 — Privacy Policy 5.10, GDPR Policy, Data Protection Disclosure 2.3 and their mirrors, and register entry PA-8, say that no application log content is forwarded to Sentry. That does not match the code: `mirrorToSentry` in apps/web-platform/server/logger.ts has added log lines at warn level and above, with all their fields, as Sentry breadcrumbs since 2026-05-21 (#4250). Breadcrumbs travel with a later Sentry event. The Sentry Logs product is a separate matter and is not contradicted here. This PR did not cause the mismatch and does not change `logger.ts`; its new warning lines follow the same path. Correct the sentence, or stop the mirror, in a legal PR by 2027-01-15 (#14607). Not a condition of this merge."
non_blocking:
  - "N1 — Repository in the log lines. Sections tested: Privacy Policy 4.15, 5.10 and 5.14, and register entry PA-38 (d). Warning lines of the platform tool gate carry the repository as owner/name, and an owner login can name a person. Some did so before this PR, with the queue on too. None of the tested texts names a repository: 4.15 and PA-38 (d) list identifiers, and 5.14 speaks of 'request metadata'. So the list in 4.15 was already incomplete on this point. These lines go to the application log and Better Stack. They also reach Sentry, as breadcrumbs on a later event (F3), not as events of their own. This PR would have added one such line (the refused reservation); C1 removed the repository from it. The PR also adds the conversation id, which 4.15 does list, to two lines that already carried the repository. The older lines are a published-text gap that this PR did not cause. Fix it with F1, on the same date: name the repository in 4.15, 5.10, 5.14 and PA-38 (d), or remove it from these lines. Name the inbox item id in 4.15 and PA-38 (d) in the same edit (section 4)."
  - "N2 — The compliance-posture row for credential vend records says that no vend row can exist while the flag is off, 'so the published notices ... stay true'. That reasoning covers vend rows only. It does not cover F1."
re_evaluation_triggers: "1. A commit after c875b23aea (now 81255f24f6; see the note of 2026-12-24) that changes a file under apps/web-platform/server/approval/, or changes permission-callback.ts, notifications.ts, tool-tiers.ts, email-triage-tools.ts or the approval_decide case of ws-handler.ts, if it adds a logged field, changes a text that an agent or a user reads, stores more, or refuses less. OR 2. The per-requester cap migration (PR 2 of #11534): it redefines the create function of migration 180 and needs its own record (ruling L1). OR 3. Any edit to Privacy Policy 4.15, GDPR Policy 3.17 or Data Protection Disclosure 2.3(ah), canonical or mirror. OR 4. The Gate C-5 legal PR reaches its merge checklist, or 2027-01-31, whichever is first: F1, N1 and the time bound for decided inbox rows (L4). F3 is due by 2027-01-15. OR 5. The state of the approval-queue flag changes. OR 6. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel). The triggers in 2026-10-counsel-review-4672.md stay in force."
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-14596.md (2026-12-24; trigger 1 above (logged fields and user texts under server/approval/ and the approval_decide case) fires on the merge of PR #14613 (Ref #14596) and is answered there; that record also corrects the last sentence of section 3 below, as to the WebSocket); knowledge-base/legal/audits/2026-12-counsel-review-14595.md (2026-12-25, PR #14681 (#14595); trigger 1 above is answered there for that merge); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr14924.md (2026-12-29, PR #14924 (#11637): trigger 1 above, on the merge of that PR, for two logged fields, a fixed cause and a number of rows, in the inbox report; answered there); knowledge-base/legal/audits/2027-01-counsel-review-14893-phase2.md (2027-01-01, PR #15098 (#14893): trigger 1 above fires on the merge of that PR, for new texts for the agent and the name of the flag in one report; answered there)"
---

# Counsel review audit — #11534 (PR #14584): approval queue hardening

This is the record that ruling L1 of `knowledge-base/project/specs/feat-one-shot-11534-approval-queue-hardening/decision-challenges.md` requires. The CLO agent wrote it. No outside counsel has read it. It is a v1 internal position and draft material, not legal advice. The operator keeps a veto.

## 1. Scope and method

- **What was read.** `git diff origin/main...HEAD` at head `c875b23aea`: all non-test files under `apps/web-platform/`, the ADR-309 addendum of 2026-12-23, and the addition to the approval-queue row of `compliance-posture.md`. Code is cited by function or constant name. The C1 commit `d204554036` was read as well.
- **Assumption.** The diff is assessed as if the queue is live. The dated evidence is row U1 of `decision-challenges.md`: a read-only listing on 2026-12-23T12:38Z showed the flag on for every production workspace. This review did not read the flag again.
- **Published text.** `git diff --name-only origin/main...HEAD` lists no file under `docs/legal/`, `plugins/soleur/docs/`, `apps/web-platform/lib/legal/` or `apps/web-platform/supabase/`. So there is no SHA re-pin, no `TC_VERSION` bump and no schema change.
- **Tests run here.** `vitest run` over `test/approval`, the decide-route, `ws-handler-approval`, tool-tier and gate-expiry suites and the two legal-document suites: 2,237 of 2,238 tests passed. The one failure was a 16-second timeout of a file-walk test in `runner-census.test.ts`, a file this PR does not change. It timed out again when run alone, and the file passed (21 of 21) with a longer timeout.

## 2. The diff against Privacy Policy 4.15

| Published statement | What the diff does | Result |
|---|---|---|
| What is stored | No column, table or stored field is added. A call refused by the session limit, by a cap or as unstorable text saves no row. | Stays true of this diff. F1 is older. |
| Action text removed after 30 days, or at erasure | Not touched. | Stays true |
| Flagged as unanswered after 15 minutes; expiry | Not touched. Only the poll schedule of the waiting agent changes. | Stays true |
| Who can read it | No read path is added. A failed or slow role read gives the read-only card. | Stays true |
| Notifications use fixed wording | `dispatchInboxPush` reports a failed workspace-name read. The copy and the values in it do not change. | Stays true |
| The expiry message goes only to unanswered requests | Not touched. | Stays true |
| Logs carry identifiers and the kind of action, not the action text | The new fields of sections 3 and 4 are technical values and one opaque id. The new refused-reservation line no longer carries the repository (C1). | Holds for this diff. The list was already incomplete on the repository before this PR (N1). |
| No promise about how reliably an approval is enforced | The diff adds no public statement. | Stays true |

The caps limit the size of an input. They say nothing about whether a notice is complete or compliant. This record does not rely on them for that.

## 3. The five logging conditions of ruling L5

The two changes are the refused-decision report (`decideRefused`) and the workspace-name report (`inbox-workspace-name-lookup`).

| # | Condition | Finding | Evidence |
|---|---|---|---|
| 1 | Static messages | Confirmed | `APPROVAL_OPS.decideRefused.message` is a constant. The name report passes a literal `message`. |
| 2 | User id only through the hashed context field, never a tag | Confirmed | `decideRefused` passes `userId` in the context. `reportApprovalOp` puts it in `extra`, and `warnSilentFallback` replaces it through `hashExtraUserId`. The tags are the approval id, `surface` and `refusal`. The name report carries no user id. |
| 3 | No lookup of the refused row | Confirmed | Neither the `approval_decide` case nor the HTTP route makes a database call after a 42501. The older pre-read for credential vend approvals runs before the decision and is not changed. |
| 4 | No name, recipient or database text | Confirmed | `describeError` takes only the code, the function name and the class name. `decideApproval` tests the start of the database message, keeps one of two fixed values and drops the message. The name report passes `null` as the error; its extras are the inbox item id and `cause`. |
| 5 | The reply never says whether the request exists | Confirmed | WebSocket: one text for every 42501. HTTP: the same 404 body for every 42501. |

The approval id in these reports cannot carry free text. The WebSocket schema and the HTTP route both accept only a UUID.

## 4. Fields that are newly logged

| Field | Values | Finding |
|---|---|---|
| Field name: `extra.field` on `approval-invalid-input`, and `overCapField` on the `platform-gate-unreviewable` line | Only a key of `TOOL_INPUT_CAPS`, or null. `overCapField()` returns the table's key, never a path from the input. | Meets L8. The value and its length are not logged. |
| `refusal` tag | `rpc_refused` or `privilege` | Closed set. Not sent to the user. |
| `surface` tag | `ws` or `http` | Closed set |
| Database error code: `extra.code` on `approval-bind-failed` and `approval-viewer-role-failed` (`readFailed()` in `gate.ts`), and on `approval-wait-read-failed` | The database's code, or `no_tenant`, `not_boolean`, `role_read_timeout`, `read_timeout` | A code only. The database's message, detail and hint are dropped. |
| `stage`, `cause`, `scope` | Fixed words in the code | No personal data |
| `held`, `reserved` | Two counts for one session | The counts are not personal data. All three lines carry the conversation id. Two of them, both older, also carry the repository as owner/name, and an owner login can name a person (N1). The new one does not (C1). |
| `inboxItemId` on `inbox-workspace-name-lookup` | The id of the inbox entry linked to one request | Opaque id, allowed by L5. Not named in 4.15. Older reports of `dispatchInboxPush` already carry it. See below. |

**Where they go.** Fields on an approval report (`extra`) and on the name report go to Sentry as an event and to the application log. The two tags go to Sentry only. `held`, `reserved` and `overCapField` are written only by `log.warn`, so they go to the application log and Better Stack, and reach Sentry only as breadcrumbs on a later event. The fields add no recipient and no retention period. Section 4.15 already names both destinations.

**The inbox item id does not change the finding on 4.15.** It points to the one inbox entry of a request, and that entry holds fixed wording and identifiers. It is another identifier for the same request, names nobody, and carries no action text. It is not like the repository, whose owner login can name a person. Naming it in 4.15 is still better, and N1 carries that. No code change and no published change is needed before this merge.

## 5. Triggers of earlier records

### 5.1 `2026-10-counsel-review-4672.md`

| Trigger | Answer |
|---|---|
| Edit to the three published documents or a mirror | Not fired by this PR: no such edit. Those documents were edited by other PRs after 2026-10-29. This review did not re-audit those edits. |
| Migration 180 or `server/approval/{canonical,service,grants,notify}.ts` changed | **Fired.** `canonical.ts` and `service.ts` change. Reviewed here and cleared. Migration 180, `grants.ts` and `notify.ts` do not change. |
| First non-Jikigai principal in a workspace with the flag on | Treated as fired before this PR. The notice in 4.15, dated November 9, 2026, says the queue is on for workspaces Jikigai does not own. This PR does not cause or cure it. The number of such workspaces or people was not measured. |
| First non-canary ON | Fired before this PR. The CLO ruling of 2026-11-10 found the conditions not met and does not permit a non-canary ON. That ruling stands. This record discharges none of its open conditions. |
| First arms-length user | Not caused by this PR. Not measured. |
| EEA-out data subject | Not caused by this PR. Not measured. |
| Regulated-industry user | Not caused by this PR. Not measured. |

If one of the last three is found to be met, external counsel is owed as the earlier record says.

**Cohort rule (posture row, condition (j)): not discharged.** Limb (iii) is open (#14596) and binds. The rule remains single-member workspaces only. The posture-row addition says this correctly. The client code for a per-requester cap (`AP432`) is not a cohort control, and no migration raises that code.

### 5.2 Trigger 1 of `2026-12-counsel-review-11637-pr3b2.md`

**Fired**, because the diff changes `server/approval/` and `permission-callback.ts` and emits fields that section 15 item 4 of the DPIA re-screen does not list. The re-screen result:

- **Refuses less: no.** New refusals are added (session slot, caps, unstorable text). No refusal that led to a deny now leads to an allow. The unusable reply target is still refused, with another text and report level. A late poll answer is ignored.
- **Injects more: no.** Nothing in the diff gives a credential or a token to any process.
- **Emits an unlisted field: yes, and it is cleared.** Item 4 lists the fields of the broker's hook, router and proxy. The new fields are approval-queue reports made by the server itself. Three kinds can concern a credential vend row: the constant `code: "role_read_timeout"` in `emitVendApprovalCardAndNotify`; the `surface` and `refusal` tags when a decision on such a row fails or is refused; and the `inbox-workspace-name-lookup` report, which that same function can reach through `notifyApprovalRequested` and `dispatchInboxPush`. The first two are closed values. The third carries the inbox item id and `cause`, a closed value. None carries a path, repository, token or user id. The DPIA re-screen outcome does not change and the memo needs no edit.

## 6. Late catch-up on earlier changes to the trigger files (ruling L2)

This section is written on 2026-12-23. The changes below merged earlier and got no record against the #4672 trigger at the time. That was a gap in an internal accountability control. It is recorded late, and nothing here is back-dated. The merged diffs were read with `git show`.

| Change | What it changed | Test against Privacy Policy 4.15 |
|---|---|---|
| #12967, merged 2026-11-29 (`canonical.ts`, `service.ts`, migration 189) | Lets the database accept a ninth action name, the credential vend. Adds its strict format. `createApprovalRequest` refuses that name, and the PR states that nothing in production creates such a row. | **4.15 stayed true.** Its list has eight kinds of action. The ninth name was allowed by the table but had no creator. The list must be widened before any vend row can exist outside Jikigai (Gate C-5). |
| #13692, merged 2026-12-07 (`canonical.ts`, `service.ts`, migration 198, which redefines functions of migration 180) | Adds the vend card, a separate create function for vend rows and two columns: `shown_action_sha256` (vend rows only) and `notify_sent_at` (every row that sends a notification). | **True except for one omission (F1).** Readers, notification wording, the 30-day text removal and erasure did not change. The 'What is stored' list does not name the time a notification was sent. |

- #12137, #12216 and #14308: comments and one agent text in `grants.ts` (#12137, #12216) and one comment in `canonical.ts` (#14308); in those trigger files, nothing that 4.15 describes changed.

Two more merged changes touched the trigger files, #13798 and #13848. Each has its own record (`2026-12-counsel-review-11637.md` and `2026-12-counsel-review-11637-pr3b1.md`), so they are not repeated here.

**F1 in detail.** In migration 198, `create_approval_request` sets `notify_sent_at` when a tool-call request sends a notification. The value is a time, with no content and no user id, on a row that is linked to the requester until erasure. It is kept with the rest of the record. Section 4.15 lists the stored times one by one and reads as a full list. PA-38 (c) does too. The omission is small, but it is an omission in a notice about processing that the notice says is live. The purpose, legal basis, recipients and retention rule do not change. PR #14584 did not cause it, and does not touch the column. The fix is one phrase in 4.15 (both copies, both bullets), a check of GDPR Policy 3.17 and Data Protection Disclosure 2.3(ah), and an amendment note on PA-38. It belongs to the Gate C-5 legal PR, which already has to check 'What is stored' (#11637 task 9.1). If that PR has not merged by 2027-01-31, F1 needs its own legal PR.

## 7. Texts

- **Refused decision (L7).** The WebSocket text is word for word the approved one: "Your decision was not recorded. The request may no longer be available, or you may not be able to decide it; only a workspace Owner can. Reload the page to see its current state." The frame carries no code, status or cause. No card changes. HTTP keeps its 404. **Confirmed.**
- **`EMAIL_DENY_BODY` changed.** It no longer says "Shorten the body". It names the limit, says the email was not sent, tells the agent to ask the user before changing the body, and says never to remove or shorten a required disclosure to make it fit. This carries out the CLO ruling of 2026-12-23.
- **`EMAIL_DENY_SUBJECT` did not change.** It still asks for a shorter subject. The same ruling accepts this, because a required disclosure does not belong in a 200-character subject.
- **Over-cap texts.** Email tools and any tool not on the closed list get "Do not cut the text on your own." The four GitHub and share tools let the agent correct text it wrote itself, once, and end with "Never remove or shorten a required disclosure to make it fit." Both meet L8.
- **Invalid-input text.** It allows one corrected call and says never to remove, shorten or invent a required disclosure. Meets L8.
- **The 4,000-character cap on each compliance field** is accepted as a size limit only. It is not evidence that a notice is complete.
- **Known earlier gap, #14598.** `sendCompliantOutbound` checks that the compliance fields are filled in, but the message it sends carries only the body text. The Owner's card shows the compliance rows and does not say that they are not part of the message. A saved request or its card therefore proves what the Owner was asked to approve. It does not prove what a recipient saw. This PR neither causes nor fixes the gap. This record makes no finding about past emails.

## 8. What was not verified

- The current state of the flag. Only the dated listing in row U1 is cited.
- The production value of `SENTRY_BREADCRUMB_LEVEL`. The code's default is `warn`; another value would change which lines become breadcrumbs.
- Any production data: the number of requests, of multi-member workspaces, or of people outside Jikigai, and what Sentry or Better Stack received. The logging findings come from reading the code and from tests.
- The database's own 42501 text on a live database. If it differed, the `refusal` tag could be wrong. The reply to the user would not change.
- The code on a failed viewer-role read is confirmed by reading. No test asserts it.
- The mutation battery and the `tenant-integration` job. CI is the gate for both.
- Whether `credential-broker` is off. This record makes no statement about its state.
- Later edits to the three published documents, except Sections 4.15, 5.10 and 5.14 of the Privacy Policy and the sentence in F3, as they stand at this head.

## Disposition

Disposition: DISCHARGED

This covers the merge of PR #14584 at head `c875b23aea` with C1 (`d204554036`), together with commits that carry only this record, its pointer and other documentation. It is no permission to keep or to widen a non-canary ON. The operator's answers under U1 and U2 are still owed before the merge.

> **Superseded 2026-12-23, as to U1 and U2:** the operator answered U1: leave the queue on. This is not legal clearance. The CLO ruling of 2026-11-10 and every open condition stand. The operator then answered U2: merge. Neither answer changes the findings or the disposition.

> **Added 2026-12-24 (commit ids, main merge, test row):** one commit message was reworded, so later commits have new ids: `c875b23aea` is now `81255f24f6`, and C1 `d204554036` is now `9f1e9aa73b`. The content of each pair is identical. The disposition also covers the merge of main (`8df339d874`) and the one-row test change in `1c1b54c97b`. The main merge left this PR's own changes under `apps/web-platform/{server,app,lib}` the same, and Privacy Policy 4.15, 5.10 and 5.14 are unchanged. The other changes that came from main were not reviewed here.
