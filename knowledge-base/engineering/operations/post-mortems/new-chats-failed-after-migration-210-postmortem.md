---
title: "New hosted chats failed on the first message"
date: 2026-12-24
incident_pr: 14654
incident_window: "2026-12-23T16:28:21Z (first recorded error) → ongoing at the time of writing"
recovery_at: "pending: the release that carries PR #14654"
suspected_change: "PR #14403, merge commit 061aeb2b00, migration 210_opencode_binding_provenance.sql"
brand_survival_threshold: single-user incident
status: ongoing
triggers: []
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "n/a — availability outage, no personal-data breach"
---

## Actor key

- `agent`: Claude Code did this autonomously (no operator ack required).
- `agent-with-ack`: Claude Code did this after the operator confirmed it.
- `human`: the operator did this directly.

# Incident Overview

Since release 0.478.0, every new chat in the hosted app failed on its first message with "An unexpected error occurred. Please try again." Existing chats kept working. A routine started by hand was refused at the same check. No data was exposed or deleted.

## Status

ongoing. It ends with the release that carries PR #14654. The recovery time and the proof are added afterwards, in the pull request for #14655.

## Symptom

The new-chat page answered the first message with the generic error. Sentry recorded `persisted engine binding is invalid`. The conversation itself was saved: when opened again it accepted a message.

## Incident Timeline

- **Start time (first recorded error):** 2026-12-23T16:28:21Z
- **End time (recovered):** pending
- **Duration (MTTR):** pending

| Actor | Time (UTC) | Action |
|---|---|---|
| agent | 2026-12-23T14:02:13Z | PR #14403 merged, with migration 210. |
| agent | 2026-12-23T16:15:49Z | Release 0.478.0 created. The minute at which the migration ran in production was not read. |
| agent | 2026-12-23T16:28:21Z | First failed new chat in Sentry. Three more follow until 2026-12-24T11:18:44Z. |
| agent-with-ack | 2026-12-24T15:08:54Z | A chat test in production fails in the same way. The cause is found from that error. |
| agent | 2026-12-24 | PR #14654 opened, reviewed and tested. |

## Participants and Systems Involved

Operator (single founder), Claude Code. The web platform's chat server, the Routines page and the production database.

## Detection (+ MTTD)

- **How detected:** by hand, through a chat test in production that had another purpose.
- **MTTD (mean time to detect):** 22h40m after the first recorded error.

## Triggered by

system: a release.

## Root-cause hypothesis (triage)

| Hypothesis | Supporting evidence | Disconfirming evidence | Status |
|---|---|---|---|
| The engine check receives `null` since the table has a `binding` column. | The first error comes from the first release with migration 210. With the real row in the tests, the old code fails and the new code passes. | none found | confirmed |

## Resolution

PR #14654 passes the row itself to the engine check, in both places. A refused routine run is now reported to Sentry.

## Recovery verification

Pending. After the release, a new chat in the hosted app must get a reply.

---

# Incident Post-Mortem Analysis

## Root Cause(s) — 5-Whys

1. Why did new chats fail? The check that a chat runs on the expected engine refused every new one.
2. Why? It was given `null` instead of the engine.
3. Why `null`? The code asked whether the returned row has a `binding` key, and used that value if so. Migration 210 added a nullable `binding` column, so the key was always there and empty for Claude.
4. Why did the review of #14403 miss it? The pull request changed neither of the two callers.
5. Why did no test stop it? The tests faked a reply that the database function never returns, or a row without the new column.

## Versions of Components

- **Version(s) that triggered the outage:** `web-v0.478.0` (061aeb2b00, PR #14403)
- **Version(s) that restored the service:** pending

## Impact details

### Services Impacted

New chats in the hosted app, and routines started by hand. Existing chats, the support chat and local use of the plugin were not affected.

### Customer Impact (by role)

- Prospect: none.
- Authenticated app user: could not start a new chat. Sentry holds four failed attempts besides our test. It does not record who made them. Refused routine runs left no record, so their number is unknown.
- Legal-document signer: none.
- Admin via Access: none.
- Billing customer: none beyond the row for app users.
- OAuth installation owner: none.

### Revenue Impact

Unknown / N/A

### Team Impact

Other work waited while the fix was made.

## Lessons Learned

### Where we got lucky

- A production test for something else ran into it. Nothing else would have shown it.

### What went well

- Sentry had the exact error, so the cause was clear at once.
- The review found that refused routine runs left no trace, and that no test covered the refusal of a new chat.

### What went wrong

- Nobody was alerted for almost 23 hours. The error reaches Sentry without a tag, and all 71 alert rules need one.
- The tests agreed with the code instead of with the database.
- The Routines page shows "Running" when the server has refused the run.

## Action Items & Follow-ups

| Issue | Action | Status |
|---|---|---|
| #14655 | Tag the failed first message in Sentry and add an alert rule for it. | open |
| #14655 | Show an error on the Routines page when a run is refused, before a second engine is switched on. | open |
| #14655 | Add one test that ties the mocked row to the real table. | open |
| #14655 | Add the recovery time and its proof to this report, and set it to resolved. | open |
