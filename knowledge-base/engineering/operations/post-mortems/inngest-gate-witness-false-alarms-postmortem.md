---
title: "Inngest watchdog filed false gate-witness and not-serving alarms that never closed"
date: 2026-12-07
incident_pr: 13665
incident_window: "2026-11-01T17:16:45Z to 2026-12-07T08:17:44Z"
recovery_at: "2026-12-07T08:17:44Z"
suspected_change: "scheduled-inngest-health.yml execute-gate witness and dedicated-host steps (pre-#13665)"
brand_survival_threshold: none
status: resolved
triggers:
  - monitoring false positive
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "n/a — availability of an operator alarm channel; no personal data involved"
---

## Actor key

- `agent` — Claude Code did this autonomously (no operator ack required).
- `agent-with-ack` — Claude Code did this AFTER operator confirmed via menu option per `hr-menu-option-ack-not-prod-write-auth`.
- `human` — Operator did this directly.

# Incident Overview

The Inngest health watchdog (`.github/workflows/scheduled-inngest-health.yml`) filed operator alarms that did not describe a real fault and could not close themselves. Two gate-witness issues, #11821 (opened 2026-11-01) and #12890 (opened 2026-11-17), stayed open for weeks. They were closed by hand on 2026-12-07 during the #10390 hygiene drain. The dedicated-host arm also reported a host waiting for `op=resume` approval as an UNEXPLAINED not-serving state (#13534). No user-facing service was affected. The cost was operator attention and a degraded alarm channel.

## Status

resolved — one of `resolved` / `unresolved but ended` / `ongoing`. Mirrors the `status:` frontmatter above; do not introduce a second source of truth.

## Symptom

- A GitHub artifact-API error in the streak store (`artifact listing failed (gh exited 1)`, runs 47581484883 and 47676499568) posted "refused 0 consecutive runs" under the refusal title.
- Once `cutover_flag=done`, the witness is permanently `suppressed`, so its refusal issue could never reach the close condition (`satisfy`).
- A failed checkout ran the witness and dedicated-host steps anyway, and run 44143377825 filed "consumer is broken" issues on both arms.
- A post-replace host waiting for `op=resume` approval read as UNEXPLAINED not-serving, and the issue did not name the recovery.

## Incident Timeline

- **Start time (detected):** 2026-11-01T17:16:45Z (first false witness issue, #11821)
- **End time (recovered):** 2026-12-07T08:17:44Z (both issues closed; the code fix ships in #13665)
- **Duration (MTTR):** about 36 days of open false alarms

| Actor | Time (UTC) | Action |
|---|---|---|
| agent | 2026-11-01T17:16:45Z | Watchdog files #11821 (execute-gate unsatisfiable by cron). |
| agent | 2026-11-17T18:09:56Z | Watchdog files #12890 (witness consumer is broken). |
| human | 2026-12-04T08:32:25Z | #13534 filed: the inherited-done state should read "awaiting op=resume", not UNEXPLAINED. |
| agent-with-ack | 2026-12-07T08:17:41Z | #11821 and #12890 closed as false during the #10390 drain; #13660 filed with the three defects. |
| agent | 2026-12-07 | PR #13665 fixes both defect classes. |

## Participants and Systems Involved

The operator and the Soleur agent. Systems: the `scheduled-inngest-health.yml` workflow, `scripts/monitor-streak-state.sh` (streak store on GitHub artifacts), Better Stack (probe and flip-guard rows), and the GitHub issue tracker.

## Detection (+ MTTD)

- **How detected:** manual review of stale `action-required` issues during the epic #10390 hygiene drain.
- **MTTD (mean time to detect):** about 36 days for #11821; about 20 days for #12890.

## Triggered by

system — a provider API error (the GitHub artifacts API) and a state (`cutover_flag=done`) the issue lifecycle did not model.

## Root-cause hypothesis (triage)

| Hypothesis | Supporting evidence | Disconfirming evidence | Status |
|---|---|---|---|
| The witness filer shares one title and body for refusals and storage failures | Runs 47581484883 and 47676499568 posted "refused 0 consecutive runs" after an artifact-listing error | none | confirmed |
| The close condition never fires once the flag is `done` | The close step needed `action == 'satisfy'`; `done` yields `suppressed` forever | none | confirmed |
| Producer steps ran after a failed checkout | Run 44143377825 filed on both arms | none | confirmed |

## Resolution

PR #13665 gives storage failures their own issue and title, and closes the refusal issue on `suppressed` with `flag=done`. It resets the streak at `done` and gates the six producer steps on `steps.checkout.outcome == 'success'`. It adds an `awaiting-resume` verdict that names the recovery and requires host-isolated flip-guard evidence. Open-issue dedupe lookups are title-filtered; the 24-hour reopen also requires the exact title, a `COMPLETED` close and the bot as author.

## Recovery verification

The classifier and workflow suites pass at the PR head: dedicated-host 252/252, gate-witness 163/163, heartbeat feeder 177/177, cutover workflow 1053/1053. The gate-witness suite evaluates each step `if:` through `plugins/soleur/test/lib/gha-expr.py`. `recovery_at` marks the manual close of #11821 and #12890; the fix itself takes effect when #13665 merges, and until then the old workflow on `main` can file the same false alarms. The live check after the merge: `gh run list --workflow scheduled-inngest-health.yml --branch main --limit 5` shows completed runs, and `gh issue list --label ci/inngest-gate-witness --state open --json number,title` and `gh issue list --label ci/inngest-dedicated-host --state open --json number,title` show no new storage-failure, refusal or consumer-broken issue.

---

# Incident Post-Mortem Analysis

## Root Cause(s) — 5-Whys

1. Why did false alarms stay open? Nothing in the workflow could close them.
2. Why not? The only close path was `action == 'satisfy'`, and after the cutover the witness only reports `suppressed`.
3. Why did storage errors look like refusals? One filer served both cases with the refusal text.
4. Why was that not caught? The step-level `if:` conditions and the issue lifecycle had no tests. The classifier suites tested verdicts, not which issue each verdict opens or closes.
5. Why? The issue lifecycle grew one transition per fix and was never laid out as a full transition table. See `knowledge-base/project/learnings/workflow-issues/2026-12-07-each-fix-round-grew-the-issue-lifecycle-one-transition-at-a-time.md`.

## Versions of Components

- **Version(s) that triggered the outage:** `scheduled-inngest-health.yml` on `main` before #13665.
- **Version(s) that restored the service:** the #13665 squash merge.

## Impact details

### Services Impacted

Operator alarm channel only (GitHub `action-required` issues). No user-facing service was affected.

### Customer Impact (by role)

- Prospect: none.
- Authenticated app user: none. Reminders and crons kept running; the alarms were false.
- Legal-document signer: none.
- Admin via Access: none.
- Billing customer: none.
- OAuth installation owner: none.

### Revenue Impact

None.

### Team Impact

Operator attention spent on false `action-required` issues. A noisy channel also makes a real page easier to miss.

## Lessons Learned

### Where we got lucky

No real refusal or not-serving page happened while the false issues were open.

### What went well

The not-serving arm was never suppressed, and the heartbeat feeder's independent incident path was unchanged.

### What went wrong

Detection relied on a manual backlog sweep. Each review round added one lifecycle transition instead of the whole table.

## Action Items & Follow-ups

| Issue | Action | Status |
|---|---|---|
| #13697 | Damp issue flapping and unify the five filers into one shared filer. The job's worst case is still about 571 s against its 480 s `timeout-minutes`. | open |
| #13698 | A resume in progress reads as not-serving for up to an hour after approval. | open |
| #13699 | The witness streak listing pages through every retained artifact on every run (3,705 on 2026-12-07 by `gh api "repos/jikig-ai/soleur/actions/artifacts?name=inngest-gate-witness-streak&per_page=1" --jq .total_count`, kept 90 days); stop at the newest eligible one or cut retention. | open |
