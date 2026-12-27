---
title: "Inngest cutover-flip silence alert false incident 2026-11-12"
date: 2026-11-18
incident_pr: 12865
incident_window: "2026-11-12T23:45:00Z → 2026-11-19T00:15:00Z"
recovery_at: "2026-11-19T00:15:00Z"
suspected_change: "PR #12709 (re-arm of the inngest_cutover_flip_silent Logs alert, applied 2026-11-13T00:01:47Z by run 43333522781)"
brand_survival_threshold: none
status: resolved
triggers:
  []
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "n/a — no personal-data breach (alert over operator telemetry; data_categories_breached empty, risk_to_subjects none)"
---

## Actor key

- `agent` — Claude Code did this autonomously (no operator ack required).
- `agent-with-ack` — Claude Code did this AFTER operator confirmed via menu option per `hr-menu-option-ack-not-prod-write-auth`.
- `human` — Operator did this directly.
- `vendor` — Better Stack's own record; the actor behind it is not measured.

# Incident Overview

The Better Stack Logs alert `soleur-inngest-cutover-flip-silent-prd` opened incident 1051496324 on healthy data and has held it open since (written 2026-11-18; it resolved on 2026-11-19, see Status). Nothing went silent. The vendor evaluator reads `Current value: 0` for this `lower_than 1` row-count alert while 11 to 12 matching rows arrive every hour.

## Status

resolved — one of `resolved` / `unresolved but ended` / `ongoing`. Mirrors the `status:` frontmatter above; do not introduce a second source of truth. The inverted alert (PR #12865) was applied by run 44427650696 and incident 1051496324 resolved at 2026-11-19T00:15:00Z. Who or what resolved it is not measured. On tracker #12878, only the throwaway canary's retirement is left; the other follow-ups are in the table at the end.

## Symptom

Incident 1051496324 has been open since 2026-11-12T23:45:00Z (start time as Better Stack recorded it). Its metadata reads `Current value: 0`, `Operator: lower_than`, `Threshold value: 1`. Its GitHub mirror, #12726, a P1 action-required issue, collected a "Still open" comment every 15 minutes: 563 of them by 2026-11-18T16:46Z. (Written 2026-11-18; the incident resolved on 2026-11-19.)

## Incident Timeline

- **Start time (detected):** 2026-11-12T23:45:00Z
- **End time (recovered):** 2026-11-19T00:15:00Z
- **Duration (MTTR):** 6d 0h 30m

Order of events (load-bearing: the redaction sentinel scans this table; the Actor key feeds the Actor column):

| Actor | Time (UTC) | Action |
|---|---|---|
| agent | 2026-11-12T23:45:00Z | Incident 1051496324's recorded start. Better Stack back-dated it: the incident was created at the first evaluation after the 00:01:47Z un-pause below. |
| agent | 2026-11-13T00:01:47Z | Re-arm apply (run 43333522781) modified `logtail_exploration_alert.inngest_cutover_flip_silent`; before that the alert was paused. |
| agent | 2026-11-17T15:47:03Z | PR #12865 opened (draft): inverts the alert to the ADR-218 missing-count form (`higher_than 0`) and adds a throwaway canary. Merge waits for the owner's typed go. |
| agent | 2026-11-17T15:50:00Z | Read-only diagnosis: object rows 11 to 12 per hour, no hour missing; largest gap 370 s against a 900 s window; the alert's own SQL replayed on four windows returned 3, 2, 2, 3. |
| vendor | 2026-11-19T00:15:00Z | Incident 1051496324 recorded as resolved. Both stamps are before 00:17:34Z, when the apply below created the canary alert, so the cause of the resolve is not measured. The mirror still listed it as open at 00:31Z and as gone at 00:46Z. The canary incident 1054716397 carries a start of 00:14:59Z. |
| agent | 2026-11-19T00:17:34Z | Apply run 44427650696 (push of `52bf12cc5`, `2 added, 2 changed`) created the canary alert 2988798454. The run went red later, at the deploy-status probe. |
| agent | 2026-11-19T09:56:00Z | Comment on #12878 stated the change would be applied by the first apply after the migration PR (#12932) merges. Run 44427650696 had applied it over nine hours earlier. |
| agent | 2026-11-20T00:17:00Z | Retirement of the canary due (apply +24 h). Not done: nothing outside the ended session was scheduled to do it. |
| agent | 2026-11-30T17:43:59Z | Late read posted on #12878 (values read 17:35Z to 17:41Z): production alert unpaused at `higher_than 0`, 2 rows in the trailing 900 s, no production incident since the apply. |

## Participants and Systems Involved

Operator (single founder); Claude Code agents. Systems: Better Stack Logs (alert evaluator, source 2457081), Better Stack Uptime incidents, the Inngest production host's cutover-flip unit and Vector shipper, the GitHub incident mirror.

## Detection (+ MTTD)

- **How detected:** monitoring — monitoring system vs. external/manual report. The alert itself opened the incident; the diagnosis that it was false came from a read-only replay of its SQL.
- **MTTD (mean time to detect):** 0h0m (the incident is the monitor's own output; the false-positive finding took about 4.7 days).

## Triggered by

provider — one of user / system / market movement / provider. The vendor's Logs evaluator reads 0 on `lower_than` silence alerts on this account.

## Root-cause hypothesis (triage)

Triage-time competing hypotheses; the post-resolution final root cause lives in the 5-Whys section below.

| Hypothesis | Supporting evidence | Disconfirming evidence | Status |
|---|---|---|---|
| The flip unit went silent | none | 11 to 12 object rows per hour throughout; max gap 370 s | rejected |
| The evaluator reads 0 on `lower_than` silence alerts | the alert SQL replays to 2 to 3 on the same windows; at least four `lower_than` alerts on this account read 0 on healthy data; the inverted egress and relay alerts opened no false incident since 2026-11-06 | none measured | accepted (pattern, vendor-side mechanism not observed) |

## Resolution

PR #12865 inverts the alert to the ADR-218 missing-count form: value `greatest(toInt64(1) - toInt64(count(DISTINCT host_name)), 0)`, paging on `higher_than 0`, `treat_as_zero` kept. A throwaway canary, identical except for a host that never emits, proves the inverted shape can deliver an incident. The plan was for the owner to resolve incident 1051496324; it was already resolved when next read (2026-11-30).

## Recovery verification

Read once, on 2026-11-30 (comment on #12878): alert 2988725419 unpaused at `higher_than 0`, 2 object rows in the trailing 900 s, canary incident 1054716397 present, no production incident since the apply, incident 1051496324 resolved. The reads due at apply +25 min, +4 h and +24 h were missed and are not reconstructed.

---

# Incident Post-Mortem Analysis

## Root Cause(s) — 5-Whys

1. Why was an incident open on healthy data? The alert's evaluator read `Current value: 0` while the source held 2 to 3 matching rows per window.
2. Why did that page? The alert fired on `lower_than 1`, so a false 0 is a page.
3. Why was the alert still in the `lower_than` shape? ADR-218 converted the egress and relay silence alerts to the inverted form on 2026-11-05/06, but this one was paused at the time and was re-armed in its original shape.
4. Why was the false 0 not caught at re-arm? Nothing proved the shape could deliver a correct value on this account before arming it; there was no canary.
5. Why does it matter? A permanently open false incident trains the reader to ignore it and masks a real silence, which would open no new incident.

## Versions of Components

- **Version(s) that triggered the outage:** `apps/web-platform/infra/betterstack-logs-alerts.tf` as re-armed by PR #12709 (applied 2026-11-13T00:01:47Z).
- **Version(s) that restored the service:** PR #12865 (`9577d98f5e`), applied by run 44427650696 (push of `52bf12cc5`, the merge of PR #12704). That this apply is what resolved the incident is not measured.

## Impact details

### Services Impacted

No service was impacted. The detection surface was degraded: a real failure of the cutover-flip unit before its first emit would have opened no new incident, leaving the LUKS deadman (about 26 h) as the backstop.

### Customer Impact (by role)

Per learning `2026-05-06-user-impact-section-by-role-not-surface.md` — enumerate by USER ROLE, not by surface. This is the canonical "Customer Impact"; do NOT add a second free-text Customer Impact block.

- Prospect: none
- Authenticated app user: none (scheduled agent runs kept working)
- Legal-document signer: none
- Admin via Access: none
- Billing customer: none
- OAuth installation owner: none

### Revenue Impact

Unknown / N/A

### Team Impact

563 automated "Still open" comments (counted 2026-11-18T16:46Z) on P1 issue #12726, and one diagnosis session. Then 1,165 more on the canary's own mirror issue, 12953, from 2026-11-19 to 2026-11-30T17:02Z, and a second diagnosis session.

## Lessons Learned

### Where we got lucky

The flip unit did not actually fail during the five days the alert could not have reported it.

### What went well

The cause was found entirely from read-only Logs and Uptime API reads, with no SSH. The fix copies the inverted shape that has already delivered correctly for the egress and relay alerts.

### What went wrong

The alert was re-armed in a shape already known to read 0 on this account, with no canary proving it could deliver.

The fix then left its own tail. The post-apply reads and the canary's retirement were held by in-session Monitor loops, and the soak follow-through gate was overridden with that as the justification. The session ended and 11 days passed. PR #12865's own apply (run 44367779076) failed at plan, and the tracker said so correctly. A later push, for an unrelated PR, then applied the change inside a run that ended red. Nobody looked for a later apply, so the tracker kept saying the change was waiting.

## Action Items & Follow-ups

Every action item and follow-up so this incident cannot recur (save logs, add tests, set up alerts, automation, documentation, code sweeps, PRs).

**Each row MUST cite a filed GitHub issue number.** A bare bullet or a `TBD`/`(none)` placeholder is not allowed — file the issue first (`gh issue create`, cross-referencing the source PR in the body), then record its number here. An item with no `#NNNN` is shelf-ware that rots the moment the session ends; the `/ship` Incident-PIR gate blocks merge on any item that lacks an issue reference. If there are genuinely zero follow-ups, write exactly `No action items — incident fully resolved in the source PR with no residual work.` as a line of its own, with no emphasis — the permitted no-item form is plain so that the markdown linter (MD049, emphasis-style) cannot restyle it; the `/ship` gate accepts the plain line (and the underscore/asterisk-wrapped spellings shipped before this template changed).

| Issue | Action | Status |
|---|---|---|
| #12878 | Post-apply reads (+25 min, +4 h, +24 h), canary retirement under F2 amended, owner-go resolve of incident 1051496324 | superseded by the next row |
| #12878 | Added 2026-11-30: canary retirement (PR #13218, held on the merge freeze and the owner's go), its cleanup PR, and the scheduled retirement probe. The reads above were missed; one late read is recorded. Update 2026-12-02: PR #13218 merged and its apply destroyed the pair; the cleanup PR is #13334; the probe closes #12878 | open |
| #12190 | Heartbeat poller fallback if the canary shows the inverted shape cannot deliver | open |
| #12917 | Shared HCL lexer residual (`${ }` depth tracking) that the flip guard confines but does not fix | open |
