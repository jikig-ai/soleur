---
title: "Production deploys refused by the account-migration gate after the deploy-channel credential split"
date: 2026-12-01
incident_pr: 13239
incident_window: "2026-11-30T23:09Z to the first green deploy after PR #13239 merges"
recovery_at: "pending: first release run whose deploy job is green and whose commit production serves"
suspected_change: "#13006 (383dc19865)"
brand_survival_threshold: aggregate pattern
status: ongoing
triggers:
  - "web-platform-release deploy job failed on every release run from main"
  - "scheduled-inngest-health failed every 15 minutes"
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "n/a: availability of the release path only; no personal data was exposed, altered or lost"
---

## Actor key

- `agent`: Claude Code did this autonomously (no operator ack required).
- `agent-with-ack`: Claude Code did this after the operator confirmed.
- `human`: the operator did this directly.

# Incident Overview

#13006 moved ten deploy-class jobs to a narrow Doppler project. The shared credential loader ends with the Cloudflare
account-migration gate (ADR-329), which reads Terraform state. A narrow load carries no state credential, so the gate
exited 2 and the job stopped before it deployed anything.

## Status

ongoing. It becomes `resolved` when the recovery proof below is recorded on #9294.

## Symptom

The last step of `.github/actions/infra-credentials` logged `source=tier_b_deploy_channel exported=3`, then
`scope=gated mode=full`, `reason=no-credentials-none`, exit 2. Production kept serving `4d9d20efb5`.

## Incident Timeline

- **Start time (first failure):** 2026-11-30T23:09Z
- **End time (recovered):** pending
- **Duration (MTTR):** pending

| Actor | Time (UTC) | Action |
|---|---|---|
| agent | 2026-11-30T23:06Z | #13006 merged. |
| agent | 2026-11-30T23:09Z | Release run 46533953858 for `383dc19865` started; its `deploy` job failed. |
| agent | 2026-11-30T23:16Z | First failed `scheduled-inngest-health` run; the 23:00Z run was the last green one. |
| agent | 2026-12-01T07:22Z | Failure diagnosed and recorded on #9294. |
| agent-with-ack | 2026-12-01T07:23Z | Owner approved a separate fix PR with a full review. |
| agent | 2026-12-01T08:10Z | The version-drift check opened #13251 (production is serving a stale build). |

## Participants and Systems Involved

`.github/actions/infra-credentials`, `apps/web-platform/infra/scripts/cf-account-migration-complete.sh`, the
`web-platform-release`, `scheduled-inngest-health`, `restart-inngest-server`, `deploy-inngest-image`, `key-rotate`,
`inngest-key-rotate`, `inngest-link-flip`, `canary-status` and `scheduled-followthrough-sweeper` workflows.

## Detection (+ MTTD)

- **How detected:** an agent read the failed release runs while preparing another PR. The failed runs and the red health
  probe were visible from the first hour; nobody acted on them overnight.
- **MTTD (first failure to a recorded diagnosis):** 8 h 13 min.

## Triggered by

system (a merged change).

## Root-cause hypothesis (triage)

| Hypothesis | Supporting evidence | Disconfirming evidence | Status |
|---|---|---|---|
| The gate needs a state credential the narrow load never carries | Same three log lines in runs 46594851637 and 46597071075; a caller drive fails for exactly the ten non-exempt narrow calls on the unfixed tree | none | confirmed |
| The account migration is not complete | none | Run 46533560584 logged `verdict=cf-account-migration-complete mode=full required=60` | rejected |

## Resolution

PR #13239: `cfam_scope` answers `exempt-load deploy-channel`, evaluated last, only when the narrow arm ran, no broad token
was passed and none of seven credential names is set. Every other load stays gated.

## Recovery verification

Pending the merge. The proof is a release run for the merge commit whose `deploy` and `verify-peer-deploy` jobs are green
and log `scope=exempt-load`, production serving that commit, and a green `scheduled-inngest-health` run.

---

# Incident Post-Mortem Analysis

## Root Cause(s) — 5-Whys

1. Why did deploys stop? The loader's last step exited 2.
2. Why? It reads Terraform state and the job had no state credential.
3. Why? #13006 gave these jobs a narrow credential set on purpose, without listing what the loader's own last step reads.
4. Why did CI not see it? No test drove a caller's real inputs through the load and then the gate.
5. Why not? The gate's suite and the loader's suite each tested their own half; nothing tested the two together.

## Versions of Components

- **Version(s) that triggered the outage:** `383dc19865` (#13006)
- **Version(s) that restored the service:** pending, PR #13239

## Impact details

### Services Impacted

The production release path, the Inngest health probe and restart, key rotation redeploys. The running app stayed up.

### Customer Impact (by role)

- Prospect: none; the site stayed up.
- Authenticated app user: no new build after `4d9d20efb5`; fixes merged since did not reach them.
- Legal-document signer: none known.
- Admin via Access: none known.
- Billing customer: none known.
- OAuth installation owner: none known.

### Revenue Impact

None known.

### Team Impact

Merges to main kept running migrations before a deploy that then failed, so a migration could land without its code. The
Inngest watchdog could not restart the service. PR #13169 was held.

## Lessons Learned

### Where we got lucky

No migration that landed in the window is known to need its code at once, and Inngest did not need a restart.

### What went well

The gate failed closed and named its verdict, so the diagnosis took minutes once someone read a log.

### What went wrong

A red deploy job and a probe red every 15 minutes ran overnight with no action. The first drift issue came nine hours in.

## Action Items & Follow-ups

| Issue | Action | Status |
|---|---|---|
| #9294 | Record the recovery proof, and the open live proof of the broad path (the first non-skipped `apply-web-platform-infra.yml` run logs `scope=gated` and `verdict=cf-account-migration-complete`) | open |
| #13251 | Confirm the version-drift issue closes when production serves the merge commit | open |
