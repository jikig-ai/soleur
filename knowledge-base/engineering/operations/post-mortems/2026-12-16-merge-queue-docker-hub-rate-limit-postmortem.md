---
title: "merge queue ejection on Docker Hub anonymous rate limit 2026-12-16"
date: 2026-12-17
incident_pr: 14289
incident_window: "2026-12-16T21:36:00Z → 2026-12-17T00:29:23Z"
recovery_at: "2026-12-17T00:29:23Z"
suspected_change: "none — external: Docker Hub per-IP anonymous rate limit on shared GitHub-hosted runner egress"
brand_survival_threshold: none
status: resolved
triggers: []
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "n/a — no personal data involved"
---

## Actor key

- `agent` — Claude Code did this autonomously (no operator ack required).
- `agent-with-ack` — Claude Code did this AFTER operator confirmed via menu option per `hr-menu-option-ack-not-prod-write-auth`.
- `human` — Operator did this directly.
- `system` — GitHub (merge queue or Actions) did this; no person or agent acted.

# Incident Overview

A `merge_group` CI run failed `web-platform-build` because the runner's anonymous pull of `moby/buildkit:buildx-stable-1` from `registry-1.docker.io` was refused with `toomanyrequests` (the message names Docker Hub's failed-login throttle; the runner sent no credential). The failure ejected PR #14273 from the merge queue. No user-facing service was affected. The merge pipeline was delayed until the PR was re-queued and merged.

## Status

resolved (mirrors the `status:` frontmatter).

## Symptom

`merge_group` run 49905621011 (PR #14273) failed `web-platform-build`, which feeds the required `test` aggregator, in its `Set up Docker Buildx` step:

`ERROR: Error response from daemon: Head "https://registry-1.docker.io/v2/moby/buildkit/manifests/buildx-stable-1": toomanyrequests: too many failed login attempts for username or IP address`

## Incident Timeline

- **Start time (detected):** 2026-12-16T21:36:00Z
- **End time (recovered):** 2026-12-17T00:29:23Z
- **Duration (MTTR):** 2h53m

Order of events (load-bearing: the redaction sentinel scans this table; the Actor key feeds the Actor column):

| Actor | Time (UTC) | Action |
|---|---|---|
| system | 2026-12-16T21:10:09Z | `merge_group` run 49905621011 starts for PR #14273. |
| agent | 2026-12-16T21:36:00Z | The Buildx bootstrap failure is detected and issue #14288 is filed. |
| agent | 2026-12-16T21:42:57Z | `soleur:one-shot` starts the secret-free fix (PR #14289). |
| system | 2026-12-17T00:29:23Z | PR #14273 merges on a later queue attempt (its `web-platform-build` passed there); the transient failure is over. |

## Participants and Systems Involved

Operator (single founder); Claude Code agents. Systems: GitHub merge queue, GitHub-hosted `ubuntu-24.04` runners, Docker Hub (`registry-1.docker.io`), `docker/setup-buildx-action`.

## Detection (+ MTTD)

- **How detected:** monitoring — the required `test` aggregator reported `web-platform-build` failed on the `merge_group` run.
- **MTTD (mean time to detect):** at most 26m — the failing run started 21:10:09Z and the failure was recorded at 21:36:00Z; the exact failure time of the step was not captured.

## Triggered by

provider (Docker Hub).

## Root-cause hypothesis (triage)

Triage-time competing hypotheses; the post-resolution final root cause lives in the 5-Whys section below.

| Hypothesis | Supporting evidence | Disconfirming evidence | Status |
|---|---|---|---|
| A Docker Hub per-IP throttle on anonymous requests, hit through shared runner egress IPs | The error is Docker Hub's `toomanyrequests`; the workflow sends no Docker Hub credential; the same job passed when #14273 merged on a later queue attempt | The message text names failed login attempts, not the documented anonymous pull quota, so which Docker Hub throttle fired is unconfirmed | confirmed (per-IP, anonymous); throttle type unconfirmed |

## Resolution

The failure was transient: PR #14273 merged on a later queue attempt. PR #14289 removes the cause. Every `docker/setup-buildx-action` step now loads BuildKit from `mirror.gcr.io/moby/buildkit:v0.35.2@sha256:806a47f6…`, and the web-platform Dockerfile pulls `mirror.gcr.io/library/node` with the same digests. Both are anonymous `mirror.gcr.io` reads with no Docker Hub credential, so fork PRs stay secret-free. ADR-351 records the decision.

## Recovery verification

PR #14289's `web-platform-build` (run 49925345844, job 153878567505) succeeded. Its log shows `pulling image mirror.gcr.io/moby/buildkit:v0.35.2@sha256:806a47f6` twice and no `pulling image moby/buildkit` or `load metadata for docker.io/` line.

---

# Incident Post-Mortem Analysis

## Root Cause(s) — 5-Whys

1. Why did `web-platform-build` fail? The Buildx bootstrap could not pull `moby/buildkit:buildx-stable-1`.
2. Why could it not pull? Docker Hub refused the anonymous request with `toomanyrequests` ("too many failed login attempts for username or IP address"). The runner sent no credential, so the throttle keyed on the IP.
3. Why was the request refused? GitHub-hosted runners share egress IPs, so a per-IP Docker Hub throttle counts other tenants' traffic too. Whether it was the anonymous pull quota or the failed-login throttle, both are per-IP and outside our control.
4. Why was the pull anonymous and on Docker Hub? `docker/setup-buildx-action` defaults to the Docker Hub BuildKit image, and the Dockerfile's `FROM node:` lines resolved to Docker Hub. No secret-free mirror was configured.
5. Why was none configured? The repository had no guard against anonymous `docker.io` pulls on the build path. PR #14289 adds two guards: Guard 1 (`plugins/soleur/test/ci-buildx-mirror-pin*.test.sh`) fails any setup-buildx step that does not pin the mirror BuildKit image, and Guard 2 (the #14288 matrix in `apps/web-platform/test/dockerfile-pqc-runtime-floor.test.ts`) fails any external `FROM` in the web-platform Dockerfile that is not a digest-pinned `mirror.gcr.io` reference.

## Versions of Components

- **Version(s) that triggered the outage:** `jikig-ai/soleur` main before PR #14289 (BuildKit floating on `buildx-stable-1` from Docker Hub)
- **Version(s) that restored the service:** none needed: the failure was transient and PR #14273 merged on a later queue attempt. PR #14289 removes the cause.

## Impact details

### Services Impacted

GitHub merge queue (`merge_group` CI). No deployed service was affected.

### Customer Impact (by role)

Per learning `2026-05-06-user-impact-section-by-role-not-surface.md` — enumerate by USER ROLE, not by surface. This is the canonical "Customer Impact"; do NOT add a second free-text Customer Impact block.

- Prospect: none
- Authenticated app user: none
- Legal-document signer: none
- Admin via Access: none
- Billing customer: none
- OAuth installation owner: none

### Revenue Impact

Unknown / N/A

### Team Impact

One PR was ejected from the merge queue and re-queued, delaying its merge.

## Lessons Learned

### Where we got lucky

The limit was hit in CI rather than in the release build, where a failed pull would delay a deploy.

### What went well

The failure was diagnosed from the run log and fixed without adding any credential to the fork-reachable CI job.

### What went wrong

Every anonymous Docker Hub pull on the build path shared a rate limit we do not control, and nothing in the repository flagged it.

## Action Items & Follow-ups

Every action item and follow-up so this incident cannot recur (save logs, add tests, set up alerts, automation, documentation, code sweeps, PRs).

**Each row MUST cite a filed GitHub issue number.** A bare bullet or a `TBD`/`(none)` placeholder is not allowed — file the issue first (`gh issue create`, cross-referencing the source PR in the body), then record its number here. An item with no `#NNNN` is shelf-ware that rots the moment the session ends; the `/ship` Incident-PIR gate blocks merge on any item that lacks an issue reference. If there are genuinely zero follow-ups, write exactly `No action items — incident fully resolved in the source PR with no residual work.` as a line of its own, with no emphasis — the permitted no-item form is plain so that the markdown linter (MD049, emphasis-style) cannot restyle it; the `/ship` gate accepts the plain line (and the underscore/asterisk-wrapped spellings shipped before this template changed).

| Issue | Action | Status |
|---|---|---|
| #14291 | Move the remaining off-path Docker Hub pulls to a mirror, plus the BuildKit pin-freshness poll | open |
