# Exact legal wording for the PR (Ref #14616)

Written by the CLO agent on 2026-12-24 (finding plus four follow-ups). Copy word for word; a change of wording goes back to `soleur:legal:clo`.

The CLO offered two versions of the retention sentence. The version here ("Sentry's retention period is 90 days.") is the one for "the count query cannot be run": counting stored browser events needs a Sentry token, which this run may not read, and a workflow dispatch, which it may not start.

## L4. Text for the same PR

**Privacy Policy 5.10.** Replace the "Data processed" bullet:

> - **Data processed:** Error messages, stack traces, and request metadata (URL paths, HTTP headers, navigation breadcrumbs). Reports from our servers can also carry a pseudonymous user identifier (`userIdHash`).
> - **Error reports from your browser:** When something fails while you use app.soleur.ai, whether or not you are signed in, your browser may send a report to Sentry. It contains the error message and stack trace, the page address and referring address, your browser's user agent, the app version, and a short trail of what happened just before: pages opened, the address and status of requests, and the type of element clicked (not its label, and not what you typed). Before sending, we remove query strings, invitation and share tokens, account and workspace identifiers, and document names from addresses. We do not add your name, email address or account identifier. Some reports carry the identifier of the conversation or approval request concerned. Sentry receives your IP address as part of the connection; we instruct it not to add the address to the report. The reporting software sets no cookies and stores nothing on your device.
> - **Server timing sample:** For about 2 in 100 requests, our servers also send Sentry timing data: the route, how long each step took, and the same kinds of request metadata. We do not take a timing sample from visitors' browsers.
>
> *(Corrected December 24, 2026, ref #14616: this section previously said that the Sentry SDK "on the server and client emits this data when an unexpected error or noteworthy breadcrumb event occurs". It did not mention the server timing sample or describe browser reports separately. Going by the software versions in use, browser reports were probably sent from about March 28, 2026 until about September 3, 2026, and then stopped until this correction; we have not measured this. Reports from that period were filtered less than described above: addresses could include query strings and account or workspace identifiers, and the trail could include button labels and browser console messages. Sentry's retention period is 90 days.)*

Pseudonymisation bullet, append:

> This applies to reports from our servers. Reports from your browser carry no account identifier, hashed or not.

Legal basis bullet, append:

> For browser error reports and the server timing sample, we rely on legitimate interest alone: finding and fixing faults in the service you are using. You may object at any time by writing to <legal@jikigai.com>.

Right to erasure bullet, append:

> Browser reports carry no account identifier, so we usually cannot tell which are yours. If you give us the time and page, or a conversation identifier, we will look for them. They are deleted after 90 days in any case.

**GDPR Policy 3.7**, append to the operational telemetry bullet:

> **Browser error reports and server timing sample (added December 24, 2026, ref #14616).** Browsers using app.soleur.ai, signed in or not, send Sentry a report when something fails, and our servers send timing data for about 2 in 100 requests. Privacy Policy Section 5.10 lists the data. The basis is legitimate interest (Article 6(1)(f)) alone. Balancing: browser reports are sent only on a failure; they carry no account identifier; query strings, tokens, account and workspace identifiers and document names are removed from addresses; the data is not used for advertising or profiling; and it is deleted after 90 days. You may object under Article 21 by contacting <legal@jikigai.com>.

**DPD 2.3(m)**, insert after "(B) … for error monitoring.":

> These events come from our servers and, when something fails, from the browsers of visitors to app.soleur.ai, signed in or not. Browser reports carry no account identifier, so the pseudonymisation described next applies to server events. Our servers also send timing data for about 2 in 100 requests. Privacy Policy Section 5.10 lists the data. For browser reports and the timing sample, the legal basis is legitimate interest alone. *(Added December 24, 2026, ref #14616.)*

**DPD Sentry row**, data cell, insert before "; and, for a repository removal":

> ; from browsers, on a failure: page and referring address, user agent, recent page, request and click trail, and in some reports a conversation or approval request identifier; server timing data for a sample of requests

**Cookie Policy 3.3**, add after the CSRF note:

> **Note on error reports:** When something fails on the Web Platform, your browser may send an error report to our processor Sentry. This sets no cookie and stores nothing on your device. The report includes technical information from your browser, such as its user agent and the page address. We use it only to find and fix faults in the service you asked for, so we do not ask for consent. See Section 5.10 of the [Privacy Policy](/legal/privacy-policy/).

**Also in this PR:**
- the four mirrors, "Last Updated" lines and four pins in `legal-doc-shas.ts`
- a `compliance-posture.md` entry
- an ADR-259 amendment replacing "unchanged in kind" and recording that browser traces are off
- a re-check of `2026-12-counsel-review-14596.md`, whose re-evaluation trigger 4 is this repair

**May follow later:** the Sentry purpose cell in `sub-processors.md`, to mention server timing.

**Notice to users:** one release-note line is enough, because Privacy Policy section 13 promises reasonable efforts for material changes. No email. The Terms are untouched: `TC_VERSION` stays 2.6.2, with no re-acceptance.

## L5. Article 30, PA8

- **(b) Purposes**, append:

> (vii) browser error monitoring for app.soleur.ai; (viii) server request timing on a 2 percent sample, for reliability.

- **(c) Data subjects**, replace with:

> End-users of the Web Platform and visitors who are not signed in, including on sign-in, sign-up, invitation and shared-document pages (incidental presence in error context, traces, and P0 mirror anchors).

- **(c) Personal data**, append:

> **[2026-12-24 AMENDMENT (#14616), effective on the merge of its PR; void if unmerged.]** Browser error reports: message, stack, page and referring address, user agent, release, and a trail of navigations, request addresses with status, and clicked element type; `conversationId` or `approval_id` in some reports. Removed before sending: query strings, hashes, tokens, UUIDs and document names in addresses; console entries; click labels; the user object. IP inference is set to `never`; Sentry sees the address in transit. Browser tracing, session pings and locale/timezone context are off for visitors. **Omission corrected:** server transactions have been sampled at 2 percent since commit `9b6b03940a` (2026-09-26; deployment date not checked) and were not recorded here.

- **(c) Personal data**, add at the end of the amendment above:

> **Earlier period, inferred and not measured:** browser error reports were probably sent from about 2026-03-28 (commit `90b5b7fd54`, Next 15) until the release of Next 16 (commit `2d5d19088f`, 2026-09-03), and not since. The inference rests on the build tool; stored events were not counted and release dates were not checked. In that period query strings, UUIDs, console entries and click labels were not removed from addresses or breadcrumbs. JWT (from 2026-04-28) and email (from 2026-05-29) redaction covered the event message and exception text only; keys named `userId`, `user_id` or `email` were dropped from 2026-05-12. Recipient unchanged: Sentry, as processor, DE region. Sentry's retention period is 90 days. Assessed as a gap in minimisation and notice, not a personal data breach under Art. 4(12): no recipient outside the processor and the internal rotation is known. The 10 percent browser trace sample (`e823dfcd0e`) was added after the stop and is not known to have run in production.

- **Lawful basis**, append:

> Browser reports and server timing: Art. 6(1)(f) alone; see the LIA of 2026-12-24. ePrivacy Art. 5(3) / French Art. 82: strictly-necessary exemption relied on for browser error reports only.

- **(g) TOMs**, append the C1 to C6 controls by function name.
- Recipients, transfers and retention are unchanged.

## Sentences for the legitimate-interest assessment

> An earlier, less filtered version probably ran from about March 28 to about September 3, 2026 (see PA8); this assessment covers only the filtered version and does not validate the earlier one retrospectively.

> One sessionStorage key, `soleur.perf-probe`, is read at page load to decide whether tracing is armed. Only our own test tool sets it. For visitors it is absent, and neither it nor anything derived from it is sent (EDPB Guidelines 2/2023, para 44).

A DPIA is not needed: there is no profiling, systematic monitoring, large-scale special-category data or effect on individuals. Re-screen if browser traces, session replay or a user identifier is added.

## Line for the PR body

> Legal docs: Tier 1 for register and review purposes (Privacy Policy, GDPR Policy, Data Protection Disclosure, Cookie Policy). Terms and Conditions not edited; TC_VERSION stays 2.6.2, no re-acceptance.
