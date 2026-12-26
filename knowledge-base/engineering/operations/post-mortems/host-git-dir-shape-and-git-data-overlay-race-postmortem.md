---
title: "Post-Incident Report: Fleet-wide host-git git-dir-shape refusals (#13347) and concurrent git-data-overlay shallow race (#14085)"
date: 2026-12-13
incident_pr: 14088
incident_window: "2026-12-02T00:00:00Z to 2026-12-13T20:08:10Z"
recovery_at: "2026-12-13T20:08:10Z (verified 2026-12-14T20:08:10Z)"
suspected_change: "@anthropic-ai/claude-agent-sdk@0.3.321 (vendored CLI 2.1.321 tengu_enchanted_kite bwrap ro-bind anchor) + unlocked ensureWorkspaceRepoCloned overlay"
brand_survival_threshold: single-user incident
status: resolved
triggers:
  - availability-degradation
  - replication-failure
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "n/a — availability and workspace replication fault; zero unauthorized data access or personal data breach"
---

## Actor key

- `agent` — Autonomous engineering agent.
- `agent-with-ack` — Agent acting after operator confirmation per `hr-menu-option-ack-not-prod-write-auth`.
- `human` — Operator acting directly.

# Incident Overview

Two fleet-wide workspace git faults surfaced during J-b2 preflight (`#12867`) on `web-1` and `web-2`:

1. **`#13347` (`host git refused: git-dir-shape`):** After any Linux bubblewrap (`bwrap`) agent turn using `@anthropic-ai/claude-agent-sdk@0.3.321` (vendored CLI `2.1.321`), every host-side git operation routed through `host-git.ts` or `git-isolated-push-dir.ts` refused the workspace because the SDK pre-created a permanent 0-byte `.git/objects/info/alternates` mount anchor.
2. **`#14085` (`git-data-overlay` `fatal: shallow file has changed since we read it`):** Concurrent cold dispatches (`cc-dispatcher`, `cc-reprovision`, `agent-runner`, `workspace-reconcile-on-push`) ran `ensureWorkspaceRepoCloned` without holding a shared per-workspace lock across the `isValidGitWorkTree` -> `graftFn` -> `seedWorktreeConfig` -> `fetchFromGitData` (`--update-shallow`) sequence, racing `.git/shallow` on fresh `--depth 1` clones.

## Status

`resolved` — PR `#14088` was live on `web-1` and `web-2` at 2026-12-13T20:08:10Z. Both servers then saved session work, and the next 24 hours had no replication or overlay failure on either.

## Symptom

- Session-end replication (`replicateToGitData`) failed with `host git refused: git-dir-shape` (misrouted to `op: git_data_replication_push` without a sub-reason `detail`), blocking `git_data_replication_success=1` markers.
- `seedWorktreeConfig`, `createIsolatedPushDir` (`push-branch`, `session-sync`, `kb-sync-publish`, `workspace-sync`), and `connected-repo-git` refused post-sandbox workspaces.
- Cold workspace dispatches logged `op: git-data-overlay` `fatal: shallow file has changed since we read it`.

## Incident Timeline

- **Start time (detected):** 2026-12-02 (initial `#13347` report) / 2026-12-13 (`#14085` captured in J-b2 preflight)
- **End time (recovered):** 2026-12-13T20:08:10Z (PR `#14088` live on both web hosts)
- **Duration (MTTR):** 11 d 20 h 8 min

| Actor | Time (UTC) | Action |
|---|---|---|
| human | 2026-12-02T00:00:00Z | Issue `#13347` filed after `host git refused: git-dir-shape` blocked git-data replication. |
| agent | 2026-12-13T11:57:00Z | J-b2 preflight (`#12867`) surfaced fleet-wide `#13347` and `#14085` (`git-data-overlay` shallow race) as CTO T6 hard prerequisites. |
| agent | 2026-12-13T12:29:00Z | Reproduced both faults locally against real `git 2.56.1` and vendored SDK CLI `2.1.321` (`tengu_enchanted_kite`). |
| agent | 2026-12-13T13:56:00Z | Implemented fixes in PR `#14088` across `host-git.ts`, `git-isolated-push-dir.ts`, `ensure-workspace-repo.ts`, `workspace-permission-lock.ts`, and 6 refusal consumers; verified with 12-seat review + targeted fix rounds. |

## Participants and Systems Involved

- `apps/web-platform/server/host-git.ts` and `git-isolated-push-dir.ts`
- `apps/web-platform/server/ensure-workspace-repo.ts` and `workspace-permission-lock.ts`
- `apps/web-platform/server/git-data-replication.ts`, `worktree-config-seed.ts`, `connected-repo-git.ts`, `session-sync.ts`, `context-queries-hook.ts`, `workspace.ts`, `cc-reprovision.ts`, `inngest/functions/workspace-reconcile-on-push.ts`
- `@anthropic-ai/claude-agent-sdk@0.3.321` (vendored CLI `2.1.321` bubblewrap sandbox)
- `web-1` and `web-2` application hosts, Better Stack Logs, and Sentry `web-platform`

## Detection (+ MTTD)

- **How detected:** Monitoring (`scripts/jump-flip-preflight.sh` `uf_c_before` Better Stack query and Sentry `web-platform` alerts) during `#12867` preflight.
- **MTTD (mean time to detect):** Immediate on first `uf_c_before` query before J-b2 cutover; initial `#13347` signal lacked a sub-reason `detail` until locally reproduced.

## Triggered by

`provider` (`@anthropic-ai/claude-agent-sdk@0.3.321` bwrap mount-anchor creation) and `system` (unlocked `ensureWorkspaceRepoCloned` + module-local lock map split across `dist/server/index.cjs` and `.next/server/**`).

## Root-cause hypothesis (triage)

| Hypothesis | Supporting evidence | Disconfirming evidence | Status |
|---|---|---|---|
| Agent turn tampered with `.git` or created a symlink/gitfile | `host git refused: git-dir-shape` fired on post-turn workspaces | Fresh clean session with zero git commands still failed identically | Disconfirmed |
| Vendored SDK CLI `2.1.321` creates a permanent 0-byte `.git/objects/info/alternates` `bwrap --ro-bind` anchor | Reproduced directly against vendored CLI `xo()` (`tengu_enchanted_kite`); `lstat` shows `0644`, `size=0`, `nlink=1`; real `git 2.56.1` treats it as inert | None | Confirmed (`#13347`) |
| Concurrent `ensureWorkspaceRepoCloned` calls race `git fetch --update-shallow` on `.git/shallow` | Reproduced with real `git 2.56.1` yielding exit 128 `fatal: shallow file has changed since we read it`; `_locks` was also module-local across bundles | None | Confirmed (`#14085`) |

## Resolution

PR `#14088`:

- Exports `isInertSandboxAlternatesAnchor` from `host-git.ts` allowing ONLY a 0-byte plain single-link regular file at `objects/info/alternates` in both `assertWorkspaceGitShape` and `git-isolated-push-dir.ts` (`assertObjectStorePlain`), keeping `commondir`, `http-alternates`, and `info/grafts` unconditionally refused and keeping Guard 1 `G1-HD8` killed.
- Adds closed path-free `HostGitRefusedError.detail` across all 6 refusal consumers and unwraps `HostGitRefusedError` in `replicateToGitData` under `op: git_data_replication_refused` while scrubbing non-refusal error details and omitting unscrubbed `.cause`.
- Wraps `ensureWorkspaceRepoCloned` in one outer `withWorkspacePermissionLock`, anchors `_locks` on `globalThis[Symbol.for("soleur.workspacePermissionLocks")]` across `dist/server/index.cjs` and `.next/server/**`, and adds non-re-entrant readiness barriers in `cc-reprovision.ts` and `workspace-reconcile-on-push.ts`.

## Recovery verification

Verified locally across 16+ Vitest suites (including real-git concurrency and consumer suites), Guard 1 `G1-HD8` mutation kill, `tsc --noEmit`, and `git-data-stale-clone-push.test.sh` (`69/69`).

Verified in production:

- PR `#14088` merged at 2026-12-13T19:51:15Z. Release run 49156098473 finished `deploy` at 20:06:36Z and `verify-peer-deploy` at 20:08:10Z.
- `git_data_replication_success=1` appeared first on `web-2` at 2026-12-13T23:55:57Z and on `web-1` at 2026-12-14T00:07:28Z.
- From the merge to 2026-12-15T23:00:00Z, Better Stack holds no row from either web host for any of the five failure phrases that `uf_c_before` searches for (read again on 2026-12-26).
- Two session ends on 2026-12-25 failed to save because a sign-in token had expired. That is a separate fault (`#14696`, closed).

---

# Incident Post-Mortem Analysis

## Root Cause(s) — 5-Whys

1. Why did `replicateToGitData` and isolated pushes fail after every bwrap agent turn? Because `assertWorkspaceGitShape` and `assertObjectStorePlain` refused `.git/objects/info/alternates` unconditionally on existence (`#13347`).
2. Why did `.git/objects/info/alternates` exist on clean workspaces? Because `@anthropic-ai/claude-agent-sdk@0.3.321` (`tengu_enchanted_kite`) pre-creates a permanent 0-byte regular file as a `bwrap --ro-bind` mount anchor and leaves it on disk after turn exit.
3. Why was diagnosis slow? Because `HostGitRefusedError` emitted only `git-dir-shape` with no closed sub-reason `detail`, and `ensureGitDataRemote` wrapped it without `{ cause }`, misrouting it to `git_data_replication_push`.
4. Why did `git-data-overlay` fail with `fatal: shallow file has changed since we read it`? Because `ensureWorkspaceRepoCloned` ran `graftFn` and `fetchFromGitData` (`git fetch --update-shallow`) outside `withWorkspacePermissionLock`, and `workspace-permission-lock.ts` stored `_locks` module-locally instead of on `globalThis[Symbol.for(...)]` (`#14085`).
5. Why did warm dispatches and push reconciles also observe mid-overlay `.git`? Because `cc-reprovision.ts` and `workspace-reconcile-on-push.ts` called `isReadyGitWorkTree` outside the per-workspace lock.

## Versions of Components

- **Version(s) that triggered the outage:** `@anthropic-ai/claude-agent-sdk@0.3.321` (CLI `2.1.321`) interacting with `host-git.ts` / `git-isolated-push-dir.ts` and unlocked `ensure-workspace-repo.ts` on `main` (`3f18aaa775`).
- **Version(s) that restored the service:** PR `#14088` (merge commit bec67378e1).

## Impact details

### Services Impacted

- `web-platform` session-end `git-data` replication, isolated git pushes, and cold workspace overlay on `web-1` and `web-2`.

### Customer Impact (by role)

- Prospect: No impact.
- Authenticated app user: Session-end workspace replication to `git-data` failed post-sandbox turn; concurrent cold dispatches could fail workspace overlay and fall back to an incomplete clone state.
- Legal-document signer: No impact.
- Admin via Access: Blocked J-b2 jump-holder flip (`#12867`) until both fixes were live. J-b2 merged on 2026-12-14 at 12:56:27Z, about 17 hours after the deploy, so before the planned 24 hours had passed; the full 24 hours were clean when read afterwards.
- Billing customer: No impact on billing or subscriptions.
- OAuth installation owner: Workspace git push/sync operations routed through `createIsolatedPushDir` refused post-sandbox workspaces.

### Revenue Impact

None directly measured; delayed `#12867` infrastructure cutover.

### Team Impact

Blocked J-b2 cutover (`#12867`); required local real-git + vendored SDK reproduction and multi-module fix across `web-platform/server`.

## Lessons Learned

### Where we got lucky

- The J-b2 preflight gate (`scripts/jump-flip-preflight.sh` `uf_c_before`) caught both faults before cutover, preventing migration onto an un-replicated store.
- Real `git 2.56.1` treats a 0-byte `objects/info/alternates` file as inert, allowing a narrow, fail-closed predicate without weakening redirect protection.

### What went well

- Local reproduction against real `git 2.56.1` and vendored SDK CLI `2.1.321` pinpointed both root causes cleanly.
- The 12-seat review + targeted fix rounds caught the cross-bundle `globalThis` lock split, mid-overlay readiness barriers, unscrubbed non-refusal `.cause` serialization, and vacuous microtask-count tests before merge.

### What went wrong

- `HostGitRefusedError` originally emitted no closed sub-reason `detail`, making production triage blind to which `.git` shape branch fired.
- `workspace-permission-lock.ts` did not follow `workspace-reap-guard.ts`'s `globalThis[Symbol.for(...)]` convention for process-shared state across Next.js and custom-server bundles.

## Action Items & Follow-ups

| Issue | Action | Status |
|---|---|---|
| #14110 | Propagate `HostGitRefusedError.detail` / PII hashing in untouched `workspace-sync.ts` and `inflight-checkpoint.ts` and close legacy host-git bypasses in `push-branch.ts` and `git-worktree-validity.ts` | open |
| #12867 | Verify live `git_data_replication_success=1` on both `web-1` and `web-2` and 24h clean `uf_c_before` soak post-deploy of PR `#14088`, then proceed with J-b2 cutover | done 2026-12-14 (git_data_replication_success=1 on web-1 and web-2; the 24 h after the #14088 deploy read clean afterwards. J-b2 merged as #14048 about 17 h after that deploy and was drained the same day by #14049. A second flip (#14266, 2026-12-16) was drained by #14272 on 2026-12-17. #14397 flipped the jump again on 2026-12-25, when saved work was read on both servers again, and #14398 returned it to web-1 on 2026-12-26. #12867 itself stays open) |
