---
title: "Browser error reports did not leave the browser in production"
date: 2026-12-24
incident_pr: 14646
incident_window: "2026-09-03T14:31:56Z (first web release tag that contains the framework upgrade; probable start) → ongoing at the time of writing"
recovery_at: "pending: the release that carries PR #14646"
suspected_change: "PR #7756, commit 2d5d19088f, upgrade to Next 16"
brand_survival_threshold: single-user incident
status: ongoing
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

Errors that only the browser sees were reported to nobody. The file that starts the browser error reporter is ignored by the build tool that Next 16 uses, and nothing said so. The app itself kept working. Server error reports do not use this file.

## Status

ongoing. It ends with the release that carries PR #14646. The recovery time and the proof are added afterwards, under #14616.

## Symptom

None that anyone could see. The scripts of the production sign-in page held no address of the error tool and neither of the two strings of our own configuration that we searched for. Signed-in pages and the Sentry project itself were not measured.

## Incident Timeline

- **Start time (probable):** 2026-09-03T14:31:56Z, tag `web-v0.257.2`, the first web release tag that contains the upgrade. When that release went live was not read.
- **End time (recovered):** pending
- **Duration (MTTR):** pending

| Actor | Time (UTC) | Action |
|---|---|---|
| agent | 2026-03-28T18:03:29Z | Browser error reporting added (#1235), on Next 15 with webpack. |
| agent | 2026-09-03T11:57:00Z | Upgrade to Next 16 lands (#7756). Its default build tool does not read the start file. |
| agent | 2026-12-24T04:48:58Z | The gap is found while PR #14613 is reviewed, and #14616 is filed. |
| agent | 2026-12-24T13:46:12Z | PR #14646 opened. |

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

Pending. After the release, `bash apps/web-platform/scripts/assert-browser-sentry-start.sh --url https://app.soleur.ai` must print `present`, and one test load must be accepted by Sentry with the deployed release.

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
- **Version(s) that restored the service:** pending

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

### Revenue Impact

Unknown / N/A

### Team Impact

The second change of #14596 waits for these reports or for a server alert on `web_session_required`.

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
| #14616 | Run the checks after the release, add the recovery time and its proof to this report, and set it to resolved. | open |
| #14657 | Check regularly that Sentry still accepts browser reports. The build check cannot see that. | open |
| #14658 | Close the smaller gaps left around browser error reports. | open |
