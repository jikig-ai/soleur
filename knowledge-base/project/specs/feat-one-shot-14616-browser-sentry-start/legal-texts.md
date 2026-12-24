# Exact legal wording for the PR (Ref #14616)

Final wording by the CLO agent, 2026-12-24, after plan review and the leak review. It replaces every earlier version. Copy it word for word; a change of wording goes back to `soleur:legal:clo`.

The retention sentence in the correction note is the version for "the count of stored events cannot be run". Counting needs a Sentry token, which this run may not read, and a workflow dispatch, which it may not start.

## Privacy Policy 5.10

Replace the "Data processed" bullet with:

> - **Data processed:** Error messages, stack traces, and request metadata (URL paths, HTTP headers, navigation breadcrumbs). Reports from our servers can also carry a pseudonymous user identifier (`userIdHash`).
> - **Error reports from your browser:** When something fails, takes far too long or does not work as expected while you use app.soleur.ai, whether or not you are signed in, your browser may send a report to Sentry. It can contain:
>   - the error message and stack trace;
>   - the page address, the referring address, your browser's user agent and the app version;
>   - technical details added by our code, such as the feature and operation concerned, status codes and counts;
>   - a short trail of what happened just before: pages opened, the address and status of requests, the type of element clicked (not its label, and not what you typed), and diagnostic notes written by our code;
>   - in some reports, the identifier of the conversation concerned.
>
>   Before sending, we remove query strings, invitation and share tokens, account and workspace identifiers, and document names from addresses. We do not add your name, email address or account identifier. Sentry receives your IP address as part of the connection; we instruct it not to add the address to the report. The reporting software sets no cookies and stores nothing on your device.
> - **Server timing sample:** For about 2 in 100 requests, our servers also send Sentry timing data: the route, how long each step took, and the same kinds of request metadata. We do not take a timing sample from visitors' browsers.
>
> *(Corrected December 24, 2026, ref #14616: this section previously said that the Sentry SDK "on the server and client emits this data when an unexpected error or noteworthy breadcrumb event occurs". It did not mention the server timing sample or describe browser reports separately. Going by the software versions in use, browser reports were probably sent from about March 28, 2026 until about September 3, 2026, and then stopped until this correction; we have not measured this. Reports from that period were filtered less than described above: addresses could include query strings, invitation and share tokens, account or workspace identifiers and document names, and the trail could include button labels, browser console messages and, in rare cases from May 2026, the first 64 characters of a chat message sent to your browser. Sentry's retention period is 90 days. Separately, from as early as March 28, 2026 until the app release that goes with this correction, your browser could also send Sentry an automatic report when it blocked something on a page under our content rules. That report could contain the full page address, and this section did not mention it. It was addressed to a Sentry account of ours that was closed in May 2026, and we have not established whether Sentry kept any of these reports. That release stops them.)*

Pseudonymisation bullet, append:

> This applies to reports from our servers. Reports from your browser carry no account identifier, hashed or not.

Retention bullet, append:

> Alert emails sent to our team can contain parts of a report. Those copies are not covered by the 90 days.

Legal basis bullet, append:

> For browser error reports and the server timing sample, we rely on legitimate interest alone: finding and fixing faults in the service you are using. You may object at any time by writing to <legal@jikigai.com>. Because browser reports carry no account identifier, we cannot switch them off for one person, but you can stop them by blocking requests to `sentry.io` in your browser.

Right to erasure bullet, append:

> Browser reports carry no account identifier, so we usually cannot tell which are yours. If you give us the time and page, or a conversation identifier, we will look for them and delete those we find. Otherwise Sentry keeps them for 90 days.

## GDPR Policy 3.7

Append to the "Operational telemetry and breach detection" bullet:

> **Browser error reports and server timing sample (added December 24, 2026, ref #14616).** Browsers using app.soleur.ai, signed in or not, send Sentry a report when something fails, takes far too long or does not work as expected, and our servers send timing data for about 2 in 100 requests. Privacy Policy Section 5.10 describes the data. The basis is legitimate interest (Article 6(1)(f)) alone. Balancing: browser reports are sent only when something fails, takes far too long or does not work as expected; they carry no account identifier; query strings, tokens, account and workspace identifiers and document names are removed from addresses; the data is not used for advertising or profiling; and Sentry keeps it for 90 days (parts copied into alert emails to our team are not covered by that period). You may object under Article 21 by contacting <legal@jikigai.com>.

## Data Protection Disclosure

2.3(m), insert after "(B) … for error monitoring.":

> These events come from our servers and, when something fails, takes far too long or does not work as expected, from the browsers of visitors to app.soleur.ai, signed in or not. Browser reports carry no account identifier, so the pseudonymisation described next applies to server events. Our servers also send timing data for about 2 in 100 requests. Privacy Policy Section 5.10 describes the data. For browser reports and the timing sample, the legal basis is legitimate interest alone. Alert emails to our team can contain parts of an event and are not covered by the 90-day period below. *(Added December 24, 2026, ref #14616.)*

Sentry row, data cell, insert before "; and, for a repository removal":

> ; from browsers, when something fails, takes far too long or does not work as expected: page and referring address, user agent, technical details of the problem, a trail of recent pages, requests, clicks and diagnostic notes, and in some reports a conversation identifier; server timing data for a sample of requests

## Cookie Policy 3.3

Add after the CSRF note (each mirror keeps its own link form):

> **Note on error reports:** When something fails, takes far too long or does not work as expected on the Web Platform, your browser may send an error report to our processor Sentry. This sets no cookie and stores nothing on your device. The report includes technical information from your browser, such as its user agent and the page address. We use it only to find and fix faults in the service you asked for, so we do not ask for consent. See Section 5.10 of the [Privacy Policy](/legal/privacy-policy/).

## Article 30 register, PA8

(b) Purposes, append:

> (vii) browser error monitoring for app.soleur.ai; (viii) server request timing on a 2 percent sample, for reliability.

(c) Data subjects, replace with:

> End-users of the Web Platform and visitors who are not signed in, including on sign-in, sign-up, invitation and shared-document pages (incidental presence in error context, traces, and P0 mirror anchors).

(c) Personal data, append both paragraphs:

> **[2026-12-24 AMENDMENT (#14616), effective on the merge of its PR; void if unmerged.]** Trigger: a failure (background requests of the page included), an action, upload or page change still pending after the time limit set for it in the code (10 to 45 seconds), or an unexpected state for which the code used a fallback; no report is sent for an expected outcome or for counting. Browser error reports: message, stack, page and referring address, user agent, release; tags and extra fields set by our code (feature, operation, status codes, counts and similar diagnostics); and a trail of navigations, request addresses with status, clicked element type and diagnostic entries set by our code. `conversationId` in some reports; the browser does not set `approval_id`, which only server events carry. Removed before sending: query strings, hashes, tokens, UUIDs and document names in addresses; uploaded file names; console entries; click labels; the user object. IP inference is set to `never`; Sentry sees the address in transit. Browser tracing, session pings, SDK drop-count reports and locale/timezone context are off for visitors. **Omission corrected:** server transactions have been sampled at 2 percent since commit `9b6b03940a` (2026-09-26; deployment date not checked) and were not recorded here.
>
> **Earlier period, inferred and not measured:** browser error reports were probably sent from about 2026-03-28 (commit `90b5b7fd54`, Next 15) until the release of Next 16 (commit `2d5d19088f`, 2026-09-03), and not since. The inference rests on the build tool; stored events were not counted and release dates were not checked. In that period query strings, invitation and share tokens, UUIDs, document names, console entries and click labels were not removed from addresses or breadcrumbs. From 2026-05-05 (`e1736b2fef`) one diagnostic entry could hold the first 64 characters of a chat frame received after the connection was torn down, which could include conversation text. JWT (from 2026-04-28) and email (from 2026-05-29) redaction covered the event message and exception text only; keys named `userId`, `user_id` or `email` were dropped from 2026-05-12. Recipient: Sentry, as processor, DE region; for the change of organisation during this period see (d). Sentry's retention period is 90 days. Assessed as a gap in minimisation and notice, not a personal data breach under Art. 4(12): no recipient outside the processor and the internal rotation is known. The 10 percent browser trace sample (`e823dfcd0e`) was added after the stop and is not known to have run in production.

(d) Recipients, append:

> **[2026-12-24 AMENDMENT (#14616), effective on the merge of its PR; void if unmerged.]** The entries above on the cutover to `jikigai-eu` did not cover browser content-security-policy violation reports. Until the release of this PR, the response header of app.soleur.ai still addressed them to org `4511123328466944` (DE ingest host), which the 2026-05-21 follow-up above records as cancelled. The code dates from 2026-03-28 (`90b5b7fd54`); the date the setting was populated was not checked. Whether Sentry accepted or kept any report after 2026-05-21 is not established. These reports are posted by the browser, were not filtered, and can contain the full page address and referring address. The release of this PR stops them; the policy itself stays enforced. Determination: `knowledge-base/legal/audits/2026-12-24-csp-report-destination-determination-14616.md`.

(f) Retention, append:

> **[2026-12-24 (#14616), effective on the merge of its PR.]** Alert emails can copy parts of a Sentry event into team mailboxes. The 90 days do not reach those copies, and no period is recorded for them.

Lawful basis, append:

> Browser reports and server timing: Art. 6(1)(f) alone; see the LIA of 2026-12-24. ePrivacy Art. 5(3) / French Art. 82: strictly-necessary exemption relied on for browser error reports only.

(g) TOMs: add the controls C1 to C10 by function name. Transfers are unchanged.

## Breach register, one row

```text
| 2026-12-24 | Browser content-security-policy violation reports from app.soleur.ai were addressed to the older Jikigai Sentry org `4511123328466944`, which PA-8 (d) records as cancelled on 2026-05-21. Reports are posted by the browser, were not filtered by us, and can contain the full page address. Possible window: 2026-03-28 (commit `90b5b7fd54`; the date the setting was populated was not checked) until the release of the #14616 PR. Tail of the 2026-05-16 row | PA-8 | 2026-12-24, live response header read during plan review of #14616 | Not a personal data breach on the facts known: the destination was the controller's own account at its existing processor, DE region, and no other reader is known. Recorded as a gap in minimisation, notice and record accuracy | No | No | Yes: whether Sentry accepted or kept reports after 2026-05-21 was not established | `knowledge-base/legal/audits/2026-12-24-csp-report-destination-determination-14616.md` |
```

The determination file named in the row is written by the CLO agent at attestation time. The implementer adds the row, and an index or waiver row for any other new audit file that cites Art. 4(12).

## Dates

- "Corrected", "Added" and "Last Updated" carry the date of the final commit of these texts. If the merge slips past the next calendar day, update them, the five mirrors (body and header line, the sub-processors page included) and the pins before merging. The date after "previous:" stays.
- PA8 brackets keep their writing date, because they say "effective on the merge".
- Never change historical dates, the awareness date 2026-12-24, or the file names.

## Rollback

"Revert the PR; the texts revert with it" is not acceptable: it would republish false text and restart the CSP reports. Roll back the browser start in code only: set `enabled: false` in the `Sentry.init` call of `apps/web-platform/instrumentation-client.ts` and leave the file and the call in place. Do not delete the start: the image build then fails by design (the plan's "If it goes wrong" table names the one exception). The envelope tests need the matching edit in the same PR. While the start is off, the build check and its `--url` mode still print `present`, so `present` does not show that reports are sent.
These stay: the correction note, the server timing sample, the CSP text and PA8 (d), the alert-email sentences, and the PA8 past-period paragraph.
Put this sentence at the start of the Privacy Policy browser bullet, the GDPR Policy paragraph, the DPD 2.3(m) insert, the Cookie Policy note and the PA8 (c) amendment:

*(Status: browser error reports have been switched off since [rollback date]. A page that you load after that sends no such report. A page that was already open can still send them until you reload or close it. The description of browser reports here applies to reports sent since [release date] from pages loaded before the switch-off.)*

If the start never reached production, use instead:
*(Status: browser error reports have not been started. Your browser sends no such report today. The description of browser reports here applies once they start.)*
In that second case also change "and then stopped until this correction" to "and have not been sent since".

If the app release itself never reached production, the header change did not ship either, so the violation reports go on. Then, besides the second status sentence and the change above:

- in the correction note in Privacy Policy 5.10, change "That release stops them." to "That release has been delayed, so your browser may still send these reports.";
- append to PA8 (d): "**[Status [date] (#14616):** the release has not reached production; the response header still names the older organisation.**]**"

Undo both in the PR that follows the successful release.
Remove the status sentence in the PR that switches reports on again.

## Sentences for the legitimate-interest assessment

> An earlier, less filtered version probably ran from about March 28 to about September 3, 2026 (see PA8); this assessment covers only the filtered version and does not validate the earlier one retrospectively.

> One sessionStorage key, `soleur.perf-probe`, is read at page load to decide whether tracing is armed. Only our own test tool sets it. For visitors it is absent, and neither it nor anything derived from it is sent (EDPB Guidelines 2/2023, para 44).

A DPIA is not needed: there is no profiling, systematic monitoring, large-scale special-category data or effect on individuals. Re-screen if browser traces, session replay or a user identifier is added.

> Objections and erasure requests go to <legal@jikigai.com>, and Jikigai, as controller, answers within one month (Art. 12(3)). We can find and delete a report from the time, page or conversation identifier the person gives (Art. 11(2)), but we cannot switch reporting off for one person, because reports carry no account identifier; we assess such an objection case by case under Art. 21(1) and tell the person how to block the requests in their browser.

Under necessity:

> A browser report is sent only when something on the page fails, is still pending after the time limit set for it in the code (10 to 45 seconds), or ends in an unexpected state that the code had to work around. This includes requests that the page makes in the background, such as the counts in the navigation. It can also include an error thrown by a visitor's browser extension, which is not a fault of our service. No report is sent for an expected outcome or for counting. Reports of these outcomes were removed for that reason: the GitHub app is not installed; the sign-in address has no account; a sign-in code is wrong or expired; a rate limit for one person or one network address refuses a sign-in request; the session has ended; an invitation was already answered, was withdrawn, has expired or no longer exists. On this basis we rely on the strictly-necessary exemption of ePrivacy Art. 5(3) / French Art. 82. We found no regulator text that names error reporting; the slow-action reports, the fallback reports and the reports about background requests are the least certain part of this position.

## Line for the PR body

> Legal docs: Tier 1 for register and review purposes (Privacy Policy, GDPR Policy, Data Protection Disclosure, Cookie Policy, sub-processors page). Terms and Conditions not edited; TC_VERSION stays 2.6.2, no re-acceptance.
