---
title: "Production deploys refused by the account-migration gate after the deploy-channel credential split"
date: 2026-12-01
incident_pr: 13239
incident_window: "2026-11-30T23:09Z to 2026-12-01T15:30Z"
recovery_at: "2026-12-01T15:29:49Z"
suspected_change: "#13006 (383dc19865)"
brand_survival_threshold: aggregate pattern
status: resolved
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
- `system`: a scheduled or release run did this.

# Incident Overview

#13006 moved ten deploy-class jobs to a narrow Doppler project. The shared credential loader ends with the Cloudflare
account-migration gate (ADR-329), which reads Terraform state. A narrow load carries no state credential, so the gate
exited 2 and the job stopped before it deployed anything.

## Status

resolved. The recovery proof below is recorded on #9294 (comment 7316049345).

## Symptom

The last step of `.github/actions/infra-credentials` logged `source=tier_b_deploy_channel exported=3`, then
`scope=gated mode=full`, `reason=no-credentials-none`, exit 2. Production kept serving `4d9d20efb5`.

## Incident Timeline

- **Start time (first failure):** 2026-11-30T23:09Z
- **End time (recovered):** 2026-12-01T15:30Z (`verify-peer-deploy` green 15:29:49Z)
- **Duration (MTTR):** 16 h 20 min

| Actor | Time (UTC) | Action |
|---|---|---|
| agent | 2026-11-30T23:06Z | #13006 merged. |
| system | 2026-11-30T23:09Z | Release run 46533953858 for `383dc19865` started; its `deploy` job failed. |
| system | 2026-11-30T23:16Z | First failed `scheduled-inngest-health` run; the 23:00Z run was the last green one. |
| agent | 2026-12-01T07:22Z | Failure diagnosed and recorded on #9294. |
| agent-with-ack | 2026-12-01T07:23Z | Owner approved a separate fix PR with a full review, and its merge. |
| system | 2026-12-01T08:10Z | The version-drift check opened #13251 (production is serving a stale build). |
| agent-with-ack | 2026-12-01T15:14Z | #13239 merged as `f060db92d4`, on the owner's 07:23Z approval. |
| system | 2026-12-01T15:15Z | `scheduled-inngest-health` run 46676991319 green, the first since 2026-11-30T23:00Z. |
| system | 2026-12-01T15:28Z | Release run 46677262892: `deploy` green; `verify-peer-deploy` green at 15:29Z. |
| agent | 2026-12-01T15:30Z | #13251 closed. |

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
was passed and none of seven credential names is set. Every other decision is unchanged.

## Recovery verification

Measured 2026-12-01, all reads. Release run 46677262892 for `f060db92d4`: `deploy` and `verify-peer-deploy` green, both log
`scope=exempt-load name=deploy-channel`. Production served that commit (`/health`: version 0.416.10, comment 7316049345).
`scheduled-inngest-health`
run 46676991319 green, its loader logs `scope=exempt-load`. Three of the eleven narrow calls are
proven live; the other eight rest on the caller drive in the scope suite.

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
- **Version(s) that restored the service:** `f060db92d4` (#13239), version 0.416.10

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

No migration file changed between `4d9d20efb5` and `f060db92d4`, and no restart of Inngest is known to have been needed.

### What went well

The gate failed closed and named its verdict, so the diagnosis took minutes once someone read a log.

### What went wrong

A red deploy job and a probe red every 15 minutes ran overnight with no action. The first drift issue came nine hours in.

## Action Items & Follow-ups

| Issue | Action | Status |
|---|---|---|
| #9294 | Stays open for its own scope. Recovery proof recorded (comment 7316049345). Gate verdict on a broad load proven (comment 7319185375): run 46700794841 of `apply-web-platform-infra.yml` logs `scope=gated mode=full` and `verdict=cf-account-migration-complete`. That run then failed in `Terraform init` (HTTP 618 from GitHub release downloads), after the gate and for another cause | done |
| #13274 | Scope suite: a workflow that cannot be read whole is red (ruling R9, which also withdraws R4's follow-up issue) | open PR |
| #13296 | The Inngest watchdog files no issue when its own credential load fails, so its web-scheduler probe was blind for 16 hours; also measure whether the Sentry check-in and the deploy-failed email were delivered | open |
| #13251 | Confirm the version-drift issue closes when production serves the merge commit | done, closed 2026-12-01T15:30Z |
