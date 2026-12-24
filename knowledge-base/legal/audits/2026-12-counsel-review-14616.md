---
title: "Counsel review audit — PR #14646 (Ref #14616): browser error reports start, filtered; content-policy violation reports stop; four legal documents and PA-8 amended"
type: counsel-review
date: 2026-12-24
issue: 14616
pr: 14646
related: [9601, 9178, 14596, 14607]
status: "SIGNED-OFF WITH CONDITIONS (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-24
signed_off_by: "CLO agent function run via subagent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
reviewed_head: "34cca8003ea7fa8044d0e110ba8650a997323160"
merge_base: "1a74304b07be5d9abaa42add8a064122b845d954"
disposition: "DISCHARGED for the merge of PR #14646, on conditions K1 to K6. The published texts are the approved wording, word for word. One report in the sign-in flow contradicts condition C10 and must go (K1). Two internal records need small corrections (K2, K3)."
pre_merge_conditions:
  - "K1 — lib/auth/useOtpFlow.ts: no report when the sign-in address has no account. Exact change in section 4. DONE in 82398840fa."
  - "K2 — PA-8 (g): two corrections. Exact text in section 6. DONE in 82398840fa."
  - "K3 — the legitimate-interest assessment: four corrections. Exact text in section 6. DONE in 82398840fa."
  - "K4 — before the merge: #9178 is off the sweeper (plan step 6.3). The ADR-259 amendment already says so in the present tense."
  - "K5 — the merge happens on 2026-12-24, or the dates are updated as 'Dates' in legal-texts.md says."
  - "K6 — CI is green on the final head. The PR body has the CLO's legal-tier line, uses Ref and not Closes, and makes no security claim. Neither was checked here."
non_blocking:
  - "N1 — The comment in message-bubble.tsx that says 'success metric' is reworded at the next real change of that file. Accepted as it is (section 5)."
  - "N2 — Errors thrown by a visitor's browser extension can also be reported. The published words cover them, but such an error is not a fault of our service. Filter them if they turn up."
  - "N3 — 2026-12-counsel-review-14596.md gets a later_review pointer to this record."
  - "N4 — Whether a server timing record can carry the hashed user identifier was not established. Privacy Policy 5.10 names that identifier for reports from our servers. Answer it at the next change of server tracing."
re_evaluation_triggers: "1. A commit after the reviewed head that touches instrumentation-client.ts, lib/client-observability.ts, lib/sentry-url-sanitize.ts, lib/csp.ts, the CSP call in middleware.ts, or one of the texts reviewed here, other than the exact changes of K1 to K3. OR 2. Traces, session replay, a user identifier or a new kind of data for visitors (#9178). OR 3. A new browser report for an expected outcome or for counting. OR 4. A major version of the Sentry SDK, because its defaults decide part of C1 to C3. OR 5. A second use or a second recipient of the reports. OR 6. Any rollback: follow 'Rollback' in legal-texts.md. OR 7. A regulator text on error reporting under ePrivacy Art. 5(3). OR 8. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
---

# Counsel review audit — PR #14646 (Ref #14616): browser error reports

This is the record that step 5.4 of `knowledge-base/project/plans/2026-12-24-bug-browser-error-reports-off-in-production-plan.md` requires. The CLO agent wrote it. No outside counsel has read it. It is a v1 internal position and draft material, not legal advice. The operator keeps a veto.

C1 to C10 are the CLO conditions in that plan. K1 to K6 are the conditions of this record. "legal-texts.md" is the approved wording in `knowledge-base/project/specs/feat-one-shot-14616-browser-sentry-start/`.

The CLO agent also wrote the approved wording. This record therefore checks the wording against the code. It is not a second opinion on the legal position.

## 1. Scope and method

- **Read.** `git diff origin/main...HEAD` for the start file, the policy builder, the middleware, `use-reconnect.ts`, the report helper, the envelope and header tests, the legal documents with their published copies, the registers, the assessment, ADR-259 and the C4 edge. Also `sentry.server.config.ts`, the installed SDK (10.77.1) and the browser call sites that send a report.
- **Head.** The branch gained commit `34cca8003e` during the review. It adds two test strings and task ticks. It was read.
- **Run.** The two envelope files and the two header test files: 59 tests, all passed. The pin check and the two mirror checks passed.
- **Texts.** Compared by script with legal-texts.md, white space normalised.

## 2. Does the code do what C1 to C10 say

| # | Condition | In the code | Result |
|---|---|---|---|
| C1 | No tracing for visitors | `unwantedIntegrations` removes `BrowserTracing`; `tracesSampler` exists only when the marker is set | Met |
| C2 | No session pings | the same set removes `BrowserSession`; `sendClientReports` is off | Met |
| C3 | No locale or time zone | the same set removes `CultureContext` | Met |
| C4 | Every address is cleaned | `scrubString` runs over every string that `scrubEvent` copies | Met |
| C5 | No console entries; clicks keep the element type | `cleanBreadcrumb`; `scrubEvent` deletes `arguments` and `__serialized__` | Met |
| C6 | Conversation id may stay; file-name keys go | `scrubField` keeps a whole UUID under `conversationId`; `CONTENT_KEY` | Met |
| C7 | A test on the final payload | both envelope files replace the transport and use the real browser build | Met |
| C8 | The raw chat-frame field never leaves | `CONTENT_KEY` holds `rawPrefix` and `shape` | Met |
| C9 | No `report-uri` | `buildCspHeader` has no such option; `middleware.ts` passes none | Met in code. Live only after the release |
| C10 | No report for an expected outcome or for counting | `use-reconnect.ts` report removed; the rule is written beside the helper | **Not met in one place. See section 4** *(Superseded 2026-12-24: K1 is applied; the second review found more places, see section 12)* |

**The extra limit also holds.** The probe marker is read once and compared. Its value goes on no event. Only `scripts/live-verify/perf-probe.ts` sets it.

**One path avoids both the filter and the caps.** The SDK reports its own internal errors without calling `beforeSend`. `stripInternalEvent` empties those reports. It cannot drop them. This is acceptable, but two internal texts say that every failed cleaning ends in a drop (K2, K3).

## 3. Do the published texts match

**Wording.** Every approved paragraph is in place, once, word for word: in the four documents, the four published copies, PA-8, the breach register and the assessment.

**Truth against the code.**

| Statement | Checked against | Result |
|---|---|---|
| Sent when something fails, takes far too long or does not work as expected | the call sites and the watchdogs (`PENDING_WATCHDOG_MS`, `NAV_STALL_MS`: 30 seconds) | True after K1 |
| Query strings, tokens, account and workspace identifiers and document names are removed from addresses | `scrubString`, both path lists, the list of dynamic routes | True |
| No name, email address or account identifier is added | no browser code calls `setUser`; `scrubEvent` drops `user`; `PII_KEY_RE` | True |
| Sentry is told not to add the IP address | the envelope carries `infer_ip: never`, and a test asserts it | True |
| No cookies, and nothing stored on the device | the SDK writes to storage only with tracing or its offline transport; visitors have neither | True |
| Server timing for about 2 in 100 requests | `tracesSampler` in `sentry.server.config.ts` | True |
| Dates in the correction note | commits `90b5b7fd54`, `2d5d19088f`, `e1736b2fef`, `9b6b03940a` | The commits match. The note says that nothing was measured |
| Violation reports went to a closed account and have been stopped | live header, PA-8 (d), `buildCspHeader` | True from the release. The documents can go live some minutes earlier; accepted *(Superseded 2026-12-24: no longer accepted; the wording changes, see section 12)* |

**Texts that the CLO agent did not write.**

| Text | Ruling |
|---|---|
| "Last Updated" note, Privacy Policy | Approved |
| "Last Updated" note, GDPR Policy | Approved |
| "Last Updated" note, Data Protection Disclosure | Approved |
| "Last updated" line, Cookie Policy (a date only) | Approved. That document never carried a note there |
| PA-8 (g) amendment | Approved after K2 |
| Legitimate-interest assessment | Approved after K3 |
| Comment of 2026-12-24 in `compliance-posture.md` | Approved. It is conditioned on the merge |
| ADR-259 amendment and the C4 edge | Approved, with K4. It correctly withdraws "unchanged in kind" and "aggregate-grade telemetry" |

`TC_VERSION` is 2.6.2 and unchanged. The Terms and Conditions are not edited.

## 4. The report that contradicts C10 (K1)

**What happens.** A person asks for a sign-in code with an address that has no account. The sign-in service refuses, and the page takes the person to sign-up, as designed. Before it does that, the `send` action in `lib/auth/useOtpFlow.ts` sends a report. `redirectIfNoAccount` in `components/auth/login-form.tsx` handles the answer afterwards.

**Why it matters.** This is an expected outcome, like the "GitHub app not installed" answer that this PR already stopped reporting. PA-8 (c) and the assessment both say that no such report is sent. The person concerned may have no account at all, and the strictly-necessary position is weakest there. The filter removes the email address, so the fault is that the report is sent at all.

The first reading of the call sites, before this review, missed this one.

**The change.** In `send`, ask the handler first and report only what it did not handle. Delete this block after the report:

```ts
      // login passes a handler that performs the no-account → /signup replace
      // and returns true to short-circuit; signup omits it.
      if (onSendError?.(error)) {
        return;
      }
```

and put this directly after `if (error) {`:

```ts
      // login passes a handler that performs the no-account → /signup replace
      // and returns true to short-circuit; signup omits it. That answer is
      // expected, so it is not reported (condition C10 of #14616).
      if (onSendError?.(error)) {
        return;
      }
```

Add a test: the redirect happens and no report is sent. What the person sees does not change. No Sentry alert rule in `infra/sentry/` names this operation.

**What stays.** A wrong or expired code, a rate limit and a transport error are failures of what the person asked for. Their reports stay.

> **Superseded 2026-12-24 (#14616), as to a wrong or expired code and a rate limit:** these are expected answers and are not reported. Transport errors stay. See section 12.

## 5. The other call sites

The remaining browser reports were read. Each is a failed request, a thrown error, a timeout, or a state that the code did not expect and worked around. Expected answers are already left out in several places: 429 on reconnect, 409 at checkout, cancelled uploads and aborted requests.

> **Superseded 2026-12-24 (#14616):** this reading missed the ended session and the designed refusals of an invitation. Both were reported at several sites. See section 12.

**`message-bubble.tsx` is unchanged on purpose. Accepted.** The report there means that a path shape got through the text clean-up, which is an unexpected state. `CONTENT_KEY` removes the `shape` field, so no text from the conversation leaves with it. Only the comment is wrong, because it calls the report a "success metric". C10 is about what is sent and why. The rule now stands beside the helper, and the comment can wait for the next real change (N1).

## 6. Corrections to internal records

**K2 — `knowledge-base/legal/article-30-register.md`, PA-8 (g), amendment of 2026-12-24.**

| Old | New |
|---|---|
| "with the path lists `DOCUMENT_PATH_PREFIXES` and `TOKEN_PATH_PREFIXES`;" | "with the path lists `DOCUMENT_PATH_PREFIXES` and, from `apps/web-platform/lib/sentry-url-sanitize.ts`, `TOKEN_PATH_PREFIXES`;" |
| "and `withinCaps` limits a page load to 50 reports, 5 per kind." | "and `withinCaps` limits a page load to 50 reports, 5 per kind. The SDK's reports about its own internal errors pass through neither; `stripInternalEvent` empties them." |

**K3 — `knowledge-base/legal/legitimate-interest-assessments/2026-12-24-browser-error-reporting-lia.md`.**

| Place | Old | New |
|---|---|---|
| Introduction, item 2 | "the route and the duration of each step for about 2 in 100 requests." | "the route, the duration of each step and request metadata (addresses and HTTP headers) for about 2 in 100 requests." |
| Section 2, before "Less intrusive options were considered:" | (nothing) | "The timing sample is taken on our servers and reads nothing from the visitor's device. Two in 100 requests are enough to see which routes are slow, so not every request is recorded." |
| Section 3, Impact | "and a report carries no account identifier." | "and a browser report carries no account identifier." |
| Section 3, Safeguards | "A report whose cleaning fails is dropped." | "A report whose cleaning fails is dropped. The reporting software's reports about its own internal errors cannot be dropped; they are emptied instead." |

The published texts need no change for K2 and K3.

## 7. Answer to the #14596 record

`2026-12-counsel-review-14596.md` asked for this in trigger 4 and note N2.

- **Trigger 4 fires on the merge of PR #14646. Reviewed and cleared.** The approval card's report `approval-decide-client-failed` starts to arrive. It carries a fixed message and one closed reason, as section 3 of that record says.
- **One finding of that record improves.** It said that the SDK can add page and request addresses, which hold ids. After this PR the UUIDs in those addresses are removed before sending.
- **Note N2 is discharged.** Privacy Policy 5.10 and PA-8 were looked at, found untrue or incomplete, and corrected here.
- **Its alert rule `approval-decide-failed`** begins to match browser reports. It adds no recipient class.
- **Nothing else in that record changes.** Its dispositions, its open items and its row L1 stand. This PR changes no approval behaviour.

## 8. The violation reports

See `2026-12-24-csp-report-destination-determination-14616.md`, indexed as the 2026-12-24 row of the breach register. This record does not repeat its reasoning.

## 9. The least certain points

- **ePrivacy Art. 5(3) / French Art. 82.** Error reports rely on the strictly-necessary exemption. No regulator text that names error reporting was found. The reports about slow actions and about fallbacks are the weakest part. This goes into the next counsel brief.
- **Free error text.** The filter reduces what an unexpected message can hold. It cannot exclude everything, and the assessment says so.
- **Alert emails.** Copies in team mailboxes have no retention period. The texts say that the 90 days do not reach them. A follow-up issue is owed (plan step 6.4).

## 10. Per-artifact verdicts

| Artifact | Verdict |
|---|---|
| `instrumentation-client.ts` and both envelope tests | APPROVED |
| `lib/csp.ts`, `middleware.ts` and the header tests | APPROVED |
| `use-reconnect.ts`, `lib/client-observability.ts`, `lib/sentry-url-sanitize.ts` | APPROVED |
| `lib/auth/useOtpFlow.ts` | CHANGE REQUIRED (K1) *(K1 done in `82398840fa`; a further change in section 12)* |
| Four legal documents, their published copies and the pins | APPROVED (K5 for the dates) |
| PA-8 (b), (c), (d), (f) and lawful basis | APPROVED |
| PA-8 (g) | CHANGE REQUIRED (K2) *(done in `82398840fa`; a further change in section 12)* |
| Legitimate-interest assessment | CHANGE REQUIRED (K3) *(done in `82398840fa`; a further change in section 12)* |
| Breach register row, `compliance-posture.md` comment | APPROVED |
| ADR-259 amendment and C4 edge | APPROVED (K4) |

## 11. What was not verified

- GitHub: the PR body, the state of #9178 and CI. The session's tooling refused the call.
- `apps/web-platform/.env.example`: the read was refused. The plan says that the old setting's line was removed there.
- Stored Sentry events, for any period. Nothing was counted.
- The built scripts and a real browser. Plan steps 7.1 to 7.4 cover them after the deploy.
- The mail recipients of the Sentry organisation.
- Whether a server timing record can carry the hashed user identifier (N4).

## Disposition

Disposition: DISCHARGED, on conditions K1 to K6

This covers the merge of PR #14646 only, at head `34cca8003e`. It also covers these later commits, without a new review:

- the exact changes of K1 to K3, with their test and with comments that name the new start file;
- this record, the determination file, register pointers and other documentation that changes no text reviewed here;
- the date updates of K5 with the matching pins;
- a merge of main that changes none of the files in trigger 1.

Any other change to those files comes back to the CLO agent.

## 12. Addition of 2026-12-24: K1 to K3, and the rulings after the second review

**K1 to K3 are done.** They were applied in commit `82398840fa`, which was read. Commit `da5b5f0d3b` adds one blank line to both copies of the Privacy Policy and updates the pin. It is layout only and is covered. K4, K5 and K6 stay open.

**The second review** (14 seats, at `da5b5f0d3b`) found points that this record had missed or accepted. The CLO agent ruled as follows. The rulings bind this PR; whether they were carried out is recorded separately.

| Subject | Ruling |
|---|---|
| Viewers of shared links | Privacy Policy 4.8, GDPR Policy 3.8 and 10, and PA-4 (c) said that only access logs are collected. That is untrue and is corrected |
| Older browser reports | The correction note and PA-8 (c) now also name invitation and share tokens and document names |
| Server timing sample | Added to limb (a) of the balancing in GDPR Policy 3.7 and to the Sentry row of the sub-processors page. No new sub-processor |
| Typing entries in the trail | Dropped in code, so that the published list is complete |
| Violation reports | The texts now say that they stop with the app release, not with the publication. A rollback text covers a release that does not happen |
| Trigger in PA-8 (c) and the assessment | Time limits are 10 to 45 seconds; background requests and extension errors are named |
| Rollback | `enabled: false`; the start stays in the file, because the image build fails without it |
| C10, sign-in code | No report for a wrong or expired code or a rate limit. Server faults, thrown errors and unknown errors stay. A limit that stops sign-in mail for everyone is a fault of the service and may be reported, but only if the answer shows beyond doubt that it is that limit |
| C10, ended session | No report at any browser call site when the session has ended: a 401, a redirect to `/login`, or a missing session with no error, with `AuthSessionMissingError` or with a 4xx other than 429. A 429, a server fault or a network error during a renewal that our code asked for is reported. The approval client reports only a fault that ended the session (`refresh_failed`: a 429, a 500 or an unreadable error answer); after a network error it keeps the session and sends the decision. A fault in the background renewal of the auth client is not reported. The report about a workspace logo that does not load is removed, because an image error does not say why it failed. In the approval client only the report changes; the card, the request and the server's records do not |
| C10, invitation banner | No report for 401, 404 and 409. A 403 stays, because the banner is shown only to the invited person |
| C10, `resume-refused` | Stays: an unexpected state with a fallback |
| Clean-up failure | One fixed notice per page load is allowed, built new, with nothing from the original report |

**Correction to sections 4 and 5.** Section 4 kept the reports about a wrong code and a rate limit, and section 5 said that the remaining reports are failures or unexpected states. Both were wrong for the cases above. The test is now: an answer that the service gives by design, and that the page handles, is not reported.

**Section 7 stands.** The approval card's report still carries a fixed message and one closed reason; two reasons for an ended session leave the list, and `refresh_failed` stays only for a fault during the renewal of the session. Trigger 1 of that record fires too, because `lib/approval-decide-client.ts` changes. It is answered here: only the browser report changes, and the request, the result, the card and the server's records do not.
