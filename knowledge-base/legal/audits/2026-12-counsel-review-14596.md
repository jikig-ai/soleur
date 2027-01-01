---
title: "Counsel review audit — PR #14613 (Ref #14596): chat approvals sent over HTTP with the Owner's own browser session, new log fields, one Sentry alert; not a boundary"
type: counsel-review
date: 2026-12-24
issue: 14596
pr: 14613
related: [4672, 9601, 9603, 11534, 11637, 14607, 14616, 14617, 14618]
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-24
signed_off_by: "CLO agent function run via subagent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
reviewed_head: "08e26e3509caede5fef2ca78efee8eec741f3646 (a merge of main on top of the reviewed code head f5dfb3c965 and one learning commit; no file under apps/web-platform changed after 942a1eccae)"
merge_base: "6d25d54e532df8209e7e300369e0784f5861cb70"
disposition: "DISCHARGED for the merge of PR #14613 only, on conditions C1 to C3. The PR is not a boundary. Cohort limb (iii) and condition (j) stay open, #14596 stays open, the gap is not accepted, and no non-canary ON is permitted. No published text is edited and none becomes untrue. The new log fields hold closed values."
pre_merge_conditions:
  - "C1 — before the PR is marked ready: its body contains text (iii) of decision-challenges.md word for word. Neither title nor body calls the change a boundary, makes a security claim, says 'web session' where the amended text (i) says 'browser session', or puts a closing keyword next to an issue number. Not checked here; the body was not written yet."
  - "C2 — before the merge: the operator's own confirmation under row O-1. This record does not replace it."
  - "C3 — before the merge: CI is green on the pushed final head."
non_blocking:
  - "N1 — The gap between the published log lists and the code (section 5) goes to the legal PR due 2027-01-31."
  - "N2 — The repair of the browser error reports (#14616) starts processing that does not run today. That PR needs its own look at Privacy Policy 5.10 and register entry PA-8 before it merges."
  - "N3 — session-state.md of this branch still says 'the Owner's own web session' in its log of decisions. Text (i) as amended says 'browser session' and governs. No edit is owed."
corrects: "The last sentence of section 3 of 2026-12-counsel-review-11534.md, as to the WebSocket. See section 4 below."
re_evaluation_triggers: "1. A commit after 08e26e3509 that touches the decide route, lib/session-claims.ts, server/approval/, the approval_decide case of ws-handler.ts, lib/approval-decide-client.ts or the Sentry rule approval-decide-failed. OR 2. PR-2 of #14596, which needs its own record. OR 3. 2027-01-31: the end of sign_in, the review of the withholding (row L7) and the legal PR of section 5. OR 4. The repair of the browser error reports (#14616). OR 5. Any evidence that an approval was recorded that no Owner gave: assess the breach-notification duty at once, with the 72 hours counted from awareness of that evidence. OR 6. Any edit to Privacy Policy 4.15, 5.10 or 5.14, GDPR Policy 3.17, Data Protection Disclosure 2.3(ah) or register entry PA-38. OR 7. A change of the approval-queue flag, or a request to accept the gap (row L1). OR 8. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel). The triggers of the earlier records stay in force."
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-14616.md (2026-12-24, PR #14646 (Ref #14616); trigger 4 and note N2 above are answered there); knowledge-base/legal/audits/2026-12-counsel-review-14595.md (2026-12-25, PR #14681 (#14595); trigger 1 above is answered there for that merge); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr14924.md (2026-12-29, PR #14924 (#11637): trigger 1 above, on the merge of that PR, for five files under server/approval/; who can decide does not change; answered there); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15038.md (2026-12-31, PR #15038 (#11637): trigger 6 above fires on the merge of that PR, for Privacy Policy 5.10 and 5.14 only; section 4.15 and PA-38 do not change; answered there); knowledge-base/legal/audits/2027-01-counsel-review-14893-phase2.md (2027-01-01, PR #15098 (#14893): trigger 1 above fires on the merge of that PR, for files under server/approval/; who can decide does not change; answered there)"
---

# Counsel review audit — PR #14613 (Ref #14596): chat approvals over HTTP

This is the record that ruling L4 of `knowledge-base/project/specs/archive/20261224-070006-feat-one-shot-14596-approval-decide-boundary/decision-challenges.md` requires. The CLO agent wrote it. No outside counsel has read it. It is a v1 internal position and draft material, not legal advice. The operator keeps a veto.

"PR-1" is PR #14613. "PR-2" is the later pull request that the rulings describe. Row numbers (L, F, O) are rows of `decision-challenges.md`.

## 1. Scope and method

- **What was read.** `git diff origin/main...HEAD` at head `08e26e3509`, merge base `6d25d54e53`: the non-test code under `apps/web-platform/`, the Sentry rule and its README section, the quiet-period probe, the ADR-309 addendum, the C4 text, the posture row, the plan, the tasks and the rulings. Code is cited by function or constant name.
- **Head.** Confirmed with git: no file under `apps/web-platform/` changed after `942a1eccae`. The merge of main brought worktree tooling only (#14610), which this record does not review.
- **Earlier checks.** The CLO agent checked this PR twice before this record, at `79e0368524` and at `985081820a`. Their findings are CLO-1 to CLO-10. Section 8 gives each outcome as the files stand at the head.
- **Published text.** The diff lists no file under `docs/legal/`, `plugins/soleur/docs/`, `apps/web-platform/lib/legal/` or `apps/web-platform/supabase/`. So there is no SHA re-pin, no `TC_VERSION` bump and no schema change.
- **Tests.** This seat ran none. CI is the gate (C3).

## 2. What this PR is, and what it is not

The chat card now sends the Owner's decision to the existing decide route, with the Owner's own browser session. The PR also adds measurement, a wake of the waiting agent on the same host, clearer card texts and one email alert.

- **It is not a boundary.** The gap that ADR-309 records under "Residual risk: sentinel discipline" stays open after the merge.
- **Limb (iii) and condition (j) stay open** (row L2). The rule remains single-member workspaces only. No code enforces that rule.
- **#14596 stays open**, and the PR uses `Ref` only.
- **The gap is not accepted** (row L1). The operator's decision of 2026-12-23 to leave the queue on does not accept it. A later acceptance needs what row L1 lists.
- **No non-canary ON is permitted.** The CLO ruling of 2026-11-10 stands.
- **No public security claim** follows from this PR (#9603).

## 3. Log fields

All values are closed, except identifiers. The code passes no token, raw claim, session id or provider name to a log call or a report.

| Field | Where | Values | Finding |
|---|---|---|---|
| Marker `SOLEUR_APPROVAL_DECIDE_RECEIVED` | `approval_decide` case of `ws-handler.ts`, first statement | `approval_id`: a UUID, or the word `invalid`. `path`: `ws`. Nothing else. | Meets L3 |
| `path` on `SOLEUR_APPROVAL_DECIDED` | decide route and `ws-handler.ts` | `http`, `ws` | Meets L3 |
| `ui_surface` | decide route | `chat`, `unspecified`; any other input becomes `unspecified` | Meets L3. It comes from the browser, authorises nothing and is not called evidence. |
| `audience` | decide route, from `classifyAccessToken` | `web`, `runtime`, `other` | Meets L3: a class, not the raw value |
| `sign_in` | decide route, from `classifyAccessToken` | `oauth`, `otp`, `password`, `other`, `missing` | Meets L6. See below. |
| Browser report `approval-decide-client-failed` | `report` in `lib/approval-decide-client.ts` | a fixed message with one of the 12 reasons of `ApprovalDecideFailureReason`, and the same reason as a field | Meets L3. See section 4. |
| Tag `approval_id` on approval reports | `reportApprovalOp` in `server/approval/ops.ts` | a UUID, or `invalid` | Narrower than before. See section 4. |

**`sign_in` by name.** It is a class derived from the session's `amr` claim, and it is on the HTTP decision line only.

- **It is personal data.** The line has no user id, but its approval id leads to the row, and the row names the Owner who decided.
- **Purpose.** Only to learn which sign-in methods Owners use, so that PR-2's check refuses nobody by mistake. No other use is allowed.
- **End.** When PR-2 merges or by 2027-01-31, whichever is first. The comment above `SIGN_IN_CLASSES`, ADR-309 (d), the probe's header and task 6.6 all say so.

**Recipients and retention.** No new recipient and no new retention period.

- The application log on the host: no fixed time limit, bounded by disk capacity.
- Better Stack: 90 days.
- Sentry: 90 days. Log lines at warning level, these markers included, also travel as breadcrumbs on a later server event (`mirrorToSentry` in `server/logger.ts`). This is the older mismatch F3 of `2026-12-counsel-review-11534.md` (#14607). So `sign_in` can reach Sentry too.
- Removing a field stops new lines only. A line written on 2027-01-31 stays in Better Stack until about 2027-05-01.

**The probe's public output.** `scripts/followthroughs/approval-decide-ws-quiet-14596.sh` reads these lines, and its result is posted in a public issue. It prints yes or no per condition, and no number of decisions, id or row. One condition says whether a decision came after a password sign-in. With few Owners even a yes says a little about a small group, but it names nobody. Accepted until `sign_in` ends.

## 4. Error reports and the alert

- **The browser report.** The code adds a fixed message and one closed reason, and no body or error text. From reading the configuration, the Sentry SDK can add the page and request addresses, which hold ids. Privacy Policy 4.15 and 5.10 name these kinds of data.
- **It is silent today.** Row F14 records that browser error reports do not arrive from the production build (#14616). Until that is repaired, no such report is sent, and a missing report proves nothing. See N2.
- **The alert rule `approval-decide-failed`.** It emails the issue owners, and otherwise the active members of the Sentry organisation, as the other email rules do. It adds no field and no recipient class. Register entry PA-8 (d) already names Sentry and the internal on-call rotation. No change to a notice or to the register is needed for it.
- **Mailbox copies.** A copy of an alert in a mailbox does not end with Sentry's 90 days. That is true of every existing rule and is not new here.
- **`approval-decide-refused`** now makes one Sentry issue per kind of refusal, from a closed set (`fingerprintOf`). It carries no new data.
- **The typed refusal.** The decide route can answer 403 `web_session_required` where it answered 404. The answer depends on the session alone and says nothing about whether the request exists. Condition 5 of ruling L5 in the #11534 record still holds.

**Correction of an earlier record.** Section 3 of `2026-12-counsel-review-11534.md` ends: "The WebSocket schema and the HTTP route both accept only a UUID." That was wrong for the WebSocket, and the first check of this PR repeated it. `handleMessage` parses the frame without applying the schema. So before this PR a signed-in user's own browser could put other text into the `approval_id` tag of a report. Whether that ever happened was not measured. This PR replaces any such value with `invalid` in the tag and in the new marker. The HTTP half of the sentence was right. The disposition of that record does not change.

## 5. Published texts

**This PR edits no published text and makes no sentence in one untrue.** It needs no Article 30 edit (row L4).

| Text | Result |
|---|---|
| Privacy Policy 4.15, "Who can read it" | Lists what logs and error reports carry, and says that they do not carry the action text. Still true: no action text is added. The list was already incomplete. |
| Privacy Policy 4.15, "What is stored" and "Your rights" | No stored column is added. The records are still not in the self-serve export. A manual access request must include the log lines that are still held. |
| Privacy Policy 4.15, "What this Section does not say" | Makes no promise about how reliably an approval is enforced. Stays true. |
| Register entry PA-38 (d) | Says that the separation rests on "code discipline plus a sentinel test, not a technical isolation". Stays true. |

**Owed to the legal PR due 2027-01-31** (row L4, and N1 of the #11534 record). Privacy Policy 4.15, both copies, and PA-38 (d) must name: the decision, its outcome and the status of the request, `path`, `ui_surface` and `audience`, and `sign_in` if it is still written on that date. In plain words, after "and user identifiers,":

> the decision, its outcome and the status of the request, whether the decision came from the chat or another page and over which connection, and the type of session that carried it,

If `sign_in` is still written, add: "and the general way the Owner had signed in (for example with a provider, an email code or a password)".

## 6. Triggers of earlier records

All three fire on the merge of PR #14613. Each earlier record gets a pointer to this one.

| Record | Trigger | Answer |
|---|---|---|
| `2026-12-counsel-review-11534.md` | 1: `server/approval/` and the `approval_decide` case change, with a logged field added and user texts changed | **Fires. Reviewed and cleared.** Fields: section 3. The new card texts state only what the page knows. Nothing more is stored. Nothing refuses less: the same database function and the same credential-broker check decide. |
| `2026-12-counsel-review-11637-pr3b2.md` | 1: `server/approval/` changes (`gate-flow.ts`, `ops.ts`, `waiters.ts`), with a field that section 15 item 4 of the DPIA re-screen does not list | **Fires. Reviewed and cleared.** The new fields also sit on decisions about credential vend requests. They are the server's own approval log and not output of the broker. Refuses less: no. Injects more: no. Unlisted field: yes, closed values only. The outcome of the re-screen does not change and the memo needs no edit. |
| `2026-12-counsel-review-11637-pr3c.md` | 1: a file under `knowledge-base/legal/` changes and alters an internal legal disclosure | **Fires, for the approval-queue row of `compliance-posture.md` only.** The addition is text (i). It permits nothing and widens no admission. `vend-card-emit.ts` and the migrations of that record do not change. |

`2026-10-counsel-review-4672.md`: not fired by this PR. Its trigger files (`canonical.ts`, `service.ts`, `grants.ts`, `notify.ts`, migration 180) and the published documents do not change. Its triggers on people and workspaces were answered in the #11534 record and were not measured again.

## 7. Ruled texts and ADR-309 (f)

Texts (i), (ii) and (iv) were compared by script with the rulings at the head, with white space and quote marks normalised.

| Text | Place | Result |
|---|---|---|
| (i), as amended to "browser session" | approval-queue row of `compliance-posture.md` | Exact, once |
| (ii), as replaced under row L7 | ADR-309, addendum of 2026-12-24 | Exact, once |
| (iii) | PR body | **Not checked. The body was not written yet: condition C1.** |
| (iv) | the plan | Exact, once |

**Why text (i) was amended.** The browser refreshes an email-code session before it sends a decision, and that refresh can fail (row F5b). "Browser session" is true in each case.

**ADR-309 decision (f): CONFIRMED as the CTO agent replaced it.** The CLO agent had proposed another text (CLO-8). The text at the head is better, because it also names the refusal for a missing privilege and says that the browser part is silent until #14616 is repaired. It matches the two filter groups of the rule, and it keeps the point that mattered: a decision that the browser reports may still have been recorded. Two reading notes, neither a condition:

- A server report can also concern a decision that was recorded, if the database's answer was lost or could not be read. The Sentry README tells the reader not to conclude from the email alone that nothing was recorded.
- "Shows only on the Owner's card" has a limit after a sign-out: the dashboard can leave the page, and the line goes with it (row F15, #14617).

## 8. Outcome of the CLO findings

| Id | Finding | State at the head |
|---|---|---|
| CLO-1 | The probe's public output held counts | Met. `some()` prints yes or no; the header says so. |
| CLO-2 | The end of `sign_in` had no task | Met. Task 6.6; the probe's header says to remove its reads in the same PR. |
| CLO-3 | Withheld, row L7 | Met |
| CLO-4 | Two comments said that less is logged than is logged | Met. The comment above `report` and the header of `ops.ts`. |
| CLO-5 | The plan called PR-2 "the boundary" without its limit | Met. Scope table, row 3. |
| CLO-6 | A comment in `ws-handler.ts` contradicted ADR-309 | Met. It now says "code discipline, not a boundary". |
| CLO-7 | A third fired trigger was not named | Met. The plan and task 6.1 name three earlier records. |
| CLO-8 | The alert was described as "not recorded" | Met. Heading and text of the README, the comment on the rule, and ADR-309 (f) (section 7). |
| CLO-9 | A comma was missing in the plan's list of triggers | Met |
| CLO-10 | The plan and tasks still said "web session" | Met in the titles and the C4 paragraph. One log line is left: N3. |

**Later rounds.** After the second check, rows F14 to F16 were added and the code changed in four review commits up to `942a1eccae`. Read at the head:

- F14: the rule has two filter groups, and the browser op stays in it, silent.
- F15: the card does not leave the page by itself. It says "Your last click was not recorded. Sign in again to see this request's current state.", with a link.
- F16: one Sentry issue per kind of refusal, closed set only.
- Card texts: a request that was approved and then expired says so, whoever approved it. A viewer who did not decide no longer reads "You denied this". Two fields for this exist in the browser only (`agentWaitUnknown`, `expiredAfterApproval`) and are neither stored nor logged.

None of these adds personal data to a log or a store. This review found no code at the head that contradicts a ruling.

## 9. The withholding (row L7)

- A fuller analysis is held by the operator outside this public repository, because the gap is open in production. Text (iv) says so publicly and gives its date and hash.
- The CLO agent reviews the withholding by 2027-01-31 at the latest.
- The analysis comes from reading code. Nothing was tested in production and logs were not read. No use is known. **That is not a finding that there was none.**
- Without evidence of use there is no notification duty. Trigger 5 applies if such evidence appears.
- Whatever this record would have to say about that detail is **withheld, row L7**.

## 10. Still owed

| Item | Owner | When |
|---|---|---|
| Operator's confirmation of the merge (O-1) | operator | before the merge (C2) |
| Private draft advisory for the withheld analysis (O-5) | operator's go | does not hold up this merge |
| Count of workspaces with more than one member (O-2) | operator's go, read-only | does not hold up this merge; not measured |
| DPIA screening and standalone LIA for the queue, named in GDPR Policy 3.17 | CLO agent, then operator | open; needed before any acceptance under row L1 |
| Legal PR of section 5 | CLO agent | 2027-01-31 |
| Backstop for #14596 | CTO and CLO agents | 2027-01-31 |

**For PR-2** (rows L4 and L6):

- its own counsel record against its own final head;
- a test, and a repair if needed, of the password check on the data-export page, so that no Owner is refused because they asked for their data;
- a refused Owner is told to sign in again, can do so, and can still deny or withdraw;
- the removal of `sign_in`, together with the probe's reads of it.

## 11. Per-artifact verdicts

| Artifact | Verdict |
|---|---|
| Decide route, `session-claims.ts`, `approval-decide-client.ts`, `ws-client.ts` | APPROVED (sections 3 and 4) |
| `server/approval/` (`ops.ts`, `gate-flow.ts`, `waiters.ts`) and the `approval_decide` case | APPROVED (sections 3, 4 and 6) |
| Card, landing page and card texts | APPROVED (section 8) |
| Sentry rule `approval-decide-failed`, its reference file and README section | APPROVED (section 4) |
| Quiet-period probe | APPROVED as to its public output and its use of the log lines (section 3). What it proves is a CTO matter. |
| ADR-309 addendum, (f) included, and the C4 text | APPROVED (section 7) |
| Approval-queue row of `compliance-posture.md` | APPROVED (section 7) |
| Plan, tasks and `decision-challenges.md` | APPROVED (sections 7 and 8) |
| Pointers in the three earlier records | APPROVED; added with this record |
| Body and title of PR #14613 | OWED (C1) |

## 12. What was not verified

- The live PR body and title, the state of any issue, and CI. This seat had no access to GitHub.
- Logs were not read. No real Sentry or Better Stack event and no real alert email was seen. The findings on logs and reports come from reading code.
- No test was run here. Local tests in this run were limited, because CI is the gate.
- No real browser or installed web app was used, and no SQL was run.
- What the claims of a real session hold, for each way of signing in.
- The state of the `approval-queue` flag, the number of multi-member workspaces, and any other production data.
- The content and hash of the withheld file at this head. The hash matched at the second check, and text (iv) has not changed since.
- Why browser reports do not arrive (#14616). This record relies on row F14.
- Who the active members of the Sentry organisation are.
- Published documents beyond Privacy Policy 4.15 and 5.10 and register entry PA-38.

## Disposition

Disposition: DISCHARGED

This covers the merge of PR #14613 only, at head `08e26e3509`, on conditions C1 to C3. It also covers later commits that carry only this record, its pointers and other documentation, and a merge of main that changes none of the files in trigger 1. It accepts no gap, discharges no enabling condition of the approval queue, and gives no permission to keep or to widen a non-canary ON.

## Note of 2026-12-24 (PR #14646, Ref #14616)

Effective on the merge of that PR; void if it does not merge. The text above is unchanged and describes the reviewed head.

- **Trigger 1 fires**, because PR #14646 changes `lib/approval-decide-client.ts`. The change is limited to the browser report `approval-decide-client-failed`. The request, the result, the card and the server's records do not change.
- **The report has 10 reasons, not 12.** `unauthorized` and `web_session_required` are gone, because an ended session is not reported. `refresh_failed` stays, only for a fault during the renewal of the session. The report still holds a fixed message and one closed reason, so L3 is still met.
- The review is in section 12 of `2026-12-counsel-review-14616.md`. The disposition, the conditions and the open items of this record stand.
