---
title: "Git-data store save refused after merging a branch older than the shallow store (#15060)"
date: 2027-01-01
incident_pr: "#15119"
incident_window: "2026-12-29T16:19:34Z – ongoing until PR #15119 deploys and follow-through confirms recovery"
recovery_at: "pending PR #15119 release and #15060 follow-through confirmation"
suspected_change: "ADR-099 intentional shallow git-data bare store combined with workspace merge of a branch forked below the store's shallow boundary"
brand_survival_threshold: single-user incident
status: ongoing
triggers:
  - "git-data replication push failed (`remote: fatal: pack has N unresolved deltas`)"
  - "backup-pending workspace availability page (`git-data-unavailable`)"
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "n/a — availability/save-durability refusal on one workspace pair only; no unauthorized access, exfiltration, or personal data breach"
---

## Actor key

- `agent` — Claude Code did this autonomously (no operator ack required).
- `agent-with-ack` — Claude Code did this AFTER operator confirmed via menu option per `hr-menu-option-ack-not-prod-write-auth`.
- `human` — Operator did this directly.

# Incident Overview

On 2026-12-29, replication saves from one workspace/worktree pair to the shared `git-data` bare store failed on both `web-1` and `web-2` with `remote: fatal: pack has 4 unresolved deltas`. The store refused every subsequent save from that workspace while leaving its local working copy intact on the web host's retained generation. Root cause: the `git-data` store is intentionally shallow (ADR-099), so when a workspace merges a branch forked below the store's oldest commit, `git push` omits base objects the store never held. PR `#15119` fixes the push path by pushing one temporary helper commit (`refs/soleur/worktrees/<worktreeId>/carry`) alone with a temporary `GIT_SHALLOW_FILE` cut before running today's leased pushes unchanged.

## Status

ongoing — PR `#15119` implements the fix and awaits operator-approved merge/release plus Better Stack follow-through confirmation (`scripts/followthroughs/git-data-refused-saves-recovered-15060.sh`).

## Symptom

- `git-data replication push failed` error reports (`op: git_data_replication_push`) carrying `remote: fatal: pack has 4 unresolved deltas` on both `soleur-web-2` (2026-12-29 16:19:34 UTC) and `soleur-web-platform` (2026-12-29 16:29:20 UTC) for one workspace/worktree pair.
- Local working copies retained safely on web-host generations; redeploy/reap holds active until post-deploy recovery is confirmed by telemetry.

## Incident Timeline

- **Start time (detected):** 2026-12-29T16:19:34Z
- **End time (recovered):** pending PR `#15119` deploy and follow-through confirmation
- **Duration (MTTR):** ongoing (mitigated by holding web-host generation reaping and store wipes)

Order of events:

| Actor | Time (UTC) | Action |
|---|---|---|
| human | 2026-12-29T16:19:34Z | First `git-data replication push failed` (`unresolved deltas`) logged on `web-2`; second logged on `web-1` at 16:29:20Z. |
| human | 2026-12-31T00:00:00Z | Issue `#15060` opened; operator placed holds on web-2/git-data/bastion replacement and generation deletion until fix deploys and recovery is proven. |
| agent | 2027-01-01T13:35:00Z | Reproduced failure on real git (`unpack-objects` and `index-pack`), obtained CTO/CLO/CPO rulings (ADR-068 & ADR-050 addenda), implemented helper-commit cut + Guards 1–3 in PR `#15119`, verified live read-only telemetry (`refused=1 recovered=0 hosts_refused=2 hosts_confirmed=0`, exit 2). |

## Participants and Systems Involved

- `apps/web-platform/server/git-data-replication.ts` (session-end replication push)
- `apps/web-platform/server/git-auth.ts` and `apps/web-platform/server/host-git.ts` (host-side SSH git invocation)
- Shared `git-data` bare store host (shallow repository per ADR-099)
- Better Stack Logs (`t520508_soleur_inngest_vector_prd_3_logs` / `_s3`) and Sentry alerts

## Detection (+ MTTD)

- **How detected:** Monitoring system — Sentry `git_data_replication_push` / `git-data-unavailable` alert and Better Stack WARN/ERROR log inspection.
- **MTTD (mean time to detect):** Immediate alert on first refusal; triage opened `#15060` on 2026-12-31.

## Triggered by

system — normal user git workflow (merging an older branch) interacting with the shallow `git-data` bare store design (ADR-099).

## Root-cause hypothesis (triage)

| Hypothesis | Supporting evidence | Disconfirming evidence | Status |
|---|---|---|---|
| Damaged `git-data` bare store losing objects | Store returned `pack has 4 unresolved deltas` on push | Weekly `git-data` maintenance/fsck on 2026-12-27 was clean | disproved |
| Shallow store lacks fork-point history below its shallow boundary when workspace merges an older branch | Reproducible on real git 2.47.3 -> 2.53.0 across both `unpack-objects` and `index-pack` with identical `unresolved delta` / `missing necessary objects` refusal; clean fsck before and after | Exact delta count of 4 was not reproduced (5 or 7 in replays); documented as open replay gap per CTO ruling D7 | confirmed |

## Resolution

PR `#15119` introduces:

1. Typed `push`-only `pushShallowFile` in `host-git.ts` and `shallowBoundaries` + three `-c push.*` overrides in `git-auth.ts` (Guard 1).
2. Pure carrier planner/builder/classifier `git-data-push-carrier.ts` and single-ref `refs/soleur/worktrees/<worktreeId>/carry` helper push + single repair + shutdown accounting + post-save empty-cut delete in `git-data-replication.ts` (Guard 2).
3. Temporary CLO-approved WARN confirmation line (`git-data store save confirmed`, `{workspaceIdHash, worktreeIdHash}` only) and read-only Better Stack follow-through probe `scripts/followthroughs/git-data-refused-saves-recovered-15060.sh` (Guard 3).

## Recovery verification

Pre-deploy live read-only baseline confirmed via `doppler run -p soleur -c prd_terraform -- bash scripts/followthroughs/git-data-refused-saves-recovered-15060.sh`:

- Output: `refused=1 recovered=0 hosts_refused=2 hosts_confirmed=0` (`NOT YET`, exit `2`).
- Post-merge recovery will be verified by enrolling `scripts/followthroughs/git-data-refused-saves-recovered-15060.sh` on `#15060` with `autoclose=never` until both refused hosts confirm recovery (`hosts_confirmed=2`), then closing `#15060` and retiring the temporary confirmation line.

---

# Incident Post-Mortem Analysis

## Root Cause(s) — 5-Whys

1. Why were saves from the workspace refused by `git-data`? Because `git-receive-pack` rejected the incoming pack with `unresolved deltas`.
2. Why did the pack contain unresolved deltas? Because `git push` assumed the store held the full ancestry of its advertised tips and delta-compressed objects against commits/blobs older than the store's shallow boundary.
3. Why did the store lack those older commits? Because the `git-data` bare store is intentionally seeded shallow to bound storage and transfer cost (ADR-099).
4. Why couldn't `git push` simply send the missing boundaries across all refs at once? Because `git-receive-pack` only persists shallow boundaries for the first ref of a push that adds boundaries, and the client had no temporary `GIT_SHALLOW_FILE` telling `git push` where the store's history actually ended.
5. Why wasn't this caught before production? Existing real-git replication tests seeded stores from linear or same-depth histories without testing a full workspace merging a branch forked below the store's shallow cutoff.

## Versions of Components

- **Version(s) that triggered the outage:** `soleur-web-platform` prior to PR `#15119` (client git `2.47.3`, store git `2.53.0`).
- **Version(s) that restored the service:** `soleur-web-platform` release containing PR `#15119` (pending operator-authorized merge).

## Impact details

### Services Impacted

- `soleur-web-platform` git-data session-end replication (`git_data_replication_push`) for workspaces merging branches forked below the store's shallow boundary.

### Customer Impact (by role)

- Prospect: None.
- Authenticated app user: One workspace/worktree pair could not replicate saves to the shared `git-data` store (`backup-pending` remained set); local working copies were preserved on retained web-host generations with no data loss.
- Legal-document signer: None.
- Admin via Access: Required holding web-host generation reaping and store/host replacements until fix deployment and telemetry proof.
- Billing customer: None.
- OAuth installation owner: None.

### Revenue Impact

None.

### Team Impact

Engineering investigation, real-git multi-version reproduction (`2.47.3` -> `2.53.0`), CTO/CLO/CPO design rulings, implementation, multi-round review, and post-deploy follow-through verification.

## Lessons Learned

### Where we got lucky

- The `backup-pending` safety marker and retained web-host generations prevented any loss of unsaved workspace commits while the store refused pushes.
- Weekly store maintenance had run cleanly two days earlier, quickly ruling out repository corruption.

### What went well

- Live read-only Better Stack telemetry isolated the affected workspace pair across both web hosts with zero SSH access.
- Real-git two-version container testing (`2.47.3` -> `2.53.0`) and 25 seeded random histories validated the helper-commit cut across both `unpack-objects` and `index-pack`.

### What went wrong

- Shallow-store replication tests did not cover merging a branch forked below the store's shallow boundary.
- Initial `shallowFileBody` and Guard 2 argv validation filtered `-`-prefixed flags instead of using closed allowlists, and stderr classification initially used a prefix denylist before converging on a structural first-diagnostic local-abort check.

## Action Items & Follow-ups

| Issue | Action | Status |
|---|---|---|
| #15060 | Enroll `scripts/followthroughs/git-data-refused-saves-recovered-15060.sh` with `autoclose=never` after PR `#15119` deploys, verify recovery on both refused hosts, then close `#15060` and retire the temporary confirmation line | open |
| #15131 | Update `apps/web-platform/infra/` store-host scripts (`git-data-gc.sh` stale `shallow.lock` cleanup and `git-data-refs-assert.sh` `carry` ref exception) in a dedicated infra PR | open |
| #14713 | Track SIGKILL / hard-kill residual for in-flight saves leaving a foreign-host `carry` ref | open |
| #13350 | Ensure e-mail DSAR export procedures include any leftover `carry` ref in the requester's namespace (CLO ruling L2) | open |
