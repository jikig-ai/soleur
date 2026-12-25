---
title: "Browser error reports did not leave the browser in production"
date: 2026-12-24
incident_pr: 14646
incident_window: "2026-09-03T14:31:56Z (first web release tag that contains the framework upgrade; probable start) → 2026-12-25T01:08:47Z (second web server on release 0.480.0)"
recovery_at: "2026-12-25T01:08:47Z"
suspected_change: "PR #7756, commit 2d5d19088f, upgrade to Next 16"
brand_survival_threshold: single-user incident
status: resolved
triggers: []
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "n/a: loss of monitoring, no personal-data breach. A separate finding of the same review is in the breach register, row 2026-12-24"
---

## Actor key

- `agent`: Claude Code did this autonomously (no operator ack required).
- `agent-with-ack`: Claude Code did this after the operator confirmed it.
- `human`: the operator did this directly.

# Incident Overview

Errors that only the browser sees were reported to nobody. The file that started the browser error reporter was ignored by the build tool that Next 16 uses, and nothing said so. The app itself kept working. Server error reports do not use this file.

## Status

resolved with release 0.480.0, which carries PR #14646. Shown live: the reporter starts, and Sentry accepted one page-load trace. Not yet shown live: a stored error report.

## Symptom

None that anyone could see. The scripts of the production sign-in page held no address of the error tool and neither of the two strings of our own configuration that we searched for. Signed-in pages and the Sentry project itself were not measured.

## Incident Timeline

- **Start time (probable):** 2026-09-03T14:31:56Z, tag `web-v0.257.2`, the first web release tag that contains the upgrade. When that release went live was not read.
- **End time (recovered):** 2026-12-25T01:08:47Z, when the release check for the second web server finished. The first server had the release by 01:07:19Z.
- **Duration (MTTR):** about 112 days and 11 hours, counted from the probable start.

| Actor | Time (UTC) | Action |
|---|---|---|
| agent | 2026-03-28T18:03:29Z | Browser error reporting added (#1235), on Next 15 with webpack. |
| agent | 2026-09-03T11:57:00Z | Upgrade to Next 16 lands (#7756). Its default build tool does not read the start file. |
| agent | 2026-12-24T04:48:58Z | The gap is found while PR #14613 is reviewed, and #14616 is filed. |
| agent | 2026-12-24T13:46:12Z | PR #14646 opened. |
| agent | 2026-12-25T00:53:57Z | PR #14646 merged. |
| agent | 2026-12-25T01:08:47Z | Release 0.480.0 is on both web servers. |
| agent | 2026-12-25T01:08:56Z (at the latest) | Sentry accepts the page-load trace of our own probe. |

## Participants and Systems Involved

Operator (single founder), Claude Code. The browser part of the web platform, its image build, and Sentry.

## Detection (+ MTTD)

- **How detected:** by hand, in the review of another pull request.
- **MTTD (mean time to detect):** about 111 days, counted from the probable start.

## Triggered by

system: a framework upgrade.

## Root-cause hypothesis (triage)

| Hypothesis | Supporting evidence | Disconfirming evidence | Status |
|---|---|---|---|
| The build ignores `sentry.client.config.ts` since Next 16. | The installed Sentry package says so in its own source. The new build check was red with the old file and green after the move. | none found | confirmed for the build; the exact start in production is inferred |

## Resolution

PR #14646 moves the start to `instrumentation-client.ts`, which Next loads on every page. The image build now fails when the start is missing from the scripts that every page loads. Reports carry less data than before.

## Recovery verification

Checked on 2026-12-25, after the release:

- The live start check printed `present`.
- One page load as our own probe sent one page-load trace. Sentry answered 200 without a rate limit. The trace carried release `0.480.0` and went to the current organisation and project. It was sent between 01:08:25Z and 01:08:56Z, around the time the second server was confirmed.
- No test error was sent in production, because it would mail the team. That one error sends exactly one report is shown by the tests of PR #14646, not by a live error.
- Two loads of the sign-in page as a visitor, after both servers had the release, sent nothing to Sentry, had no error and reacted to typing. Signed-in pages were not loaded.
- The live Privacy Policy, GDPR Policy and Data Protection Disclosure carry the entry for #14616 (read again at 01:21:47Z).

Accepted by Sentry; storage was not read back. The first real browser error that Sentry stores will be the first proof. It mails the team if Sentry rates it as a new high-priority issue.

An earlier round of checks started at 01:08:21Z, before the release check for the second server had finished. The start check printed `missing`, and a visitor load at 01:08:25Z failed: two script files answered 404 and the page did not react. The likely cause: the servers get a release one after the other, and a page from one server can ask the other for its scripts. That was inferred from the times and the configuration, not read from server logs. If it is right, the gap is older than PR #14646 and can return with any release (#14674).

---

# Incident Post-Mortem Analysis

## Root Cause(s) — 5-Whys

1. Why did no browser error arrive? The reporter was never started in the browser.
2. Why? Its start was in a file that only Sentry's webpack plugin reads, and Next 16 builds with Turbopack.
3. Why did the upgrade not show it? The build ignores the file without an error, and the file's unit tests load it directly, so they stayed green.
4. Why did nobody notice the silence? No errors and no reporter look the same in Sentry. An alert rule that waits for a browser event stays silent in both cases.
5. Why was there no check? Nothing compared the built scripts with what the configuration promised.

## Versions of Components

- **Version(s) that triggered the outage:** `web-v0.257.2` (2d5d19088f, PR #7756), probable
- **Version(s) that restored the service:** 0.480.0 (08da4aeab1, PR #14646)

## Impact details

### Services Impacted

Error reports from the browser, for the whole hosted app. Server error reports do not use this file; whether middleware reports arrive is not established (#14658).

### Customer Impact (by role)

The number of lost reports is unknown, because nothing recorded them.

- Prospect: an error on the sign-in or sign-up page was reported to nobody.
- Authenticated app user: a timeout or a failed step that only the browser saw was reported to nobody.
- Legal-document signer: none known.
- Admin via Access: none.
- Billing customer: none beyond the row for app users.
- OAuth installation owner: a failed repository reconnect that only the browser saw was reported to nobody.

Separate from the lost reports: a prospect or app user who opened a page during the release of 2026-12-25 could get a page that did not react. It was seen once, in our own check at 01:08:25Z. How many users met it is unknown (#14674).

### Revenue Impact

Unknown / N/A

### Team Impact

The second change of #14596 waited for these reports or for a server alert on `web_session_required`. The repair is live, although a stored error report is not yet shown. Whether the second change may start is decided in #14596.

## Lessons Learned

### Where we got lucky

- A review of something else asked whether its browser reports would arrive.

### What went well

- The new build check was seen to fail before it was seen to pass.
- The review compared the published privacy texts with what the app really sends. The statements about browser error reports are corrected in the same pull request; an older one about server reports is tracked in #14662.

### What went wrong

- A framework upgrade probably switched off browser error reporting, and nobody noticed for about 111 days.
- The unit tests tested the file, not the built product.
- A first version of our own check after the release could not have failed. See the learning `2026-12-24-the-browser-start-file-was-ignored-and-my-live-check-could-not-fail.md`.

## Action Items & Follow-ups

| Issue | Action | Status |
|---|---|---|
| #14616 | Run the checks after the release, add the recovery time and its proof to this report, and set it to resolved. | done |
| #14657 | Check regularly that Sentry still accepts browser reports. The build check cannot see that. | open |
| #14658 | Close the smaller gaps left around browser error reports. | open |
| #14674 | Stop a page opened during a release from losing its scripts. | open |
