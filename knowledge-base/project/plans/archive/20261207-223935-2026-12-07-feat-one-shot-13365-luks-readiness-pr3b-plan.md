# Plan: Enforce In-Container LUKS Readiness for Worktrees and Transcripts (#13365 PR-3b)

- **Issue:** `#13365`
- **Branch:** `feat-one-shot-13365-luks-readiness-pr3b`
- **Date:** 2026-12-07
- **Prerequisite:** PR-3a (`#13677`, commit `52b4e70355`) merged and verified live on both `soleur-web-platform` (`web-1`) and `soleur-web-2` (`web-2`).

## Binding CTO Rulings

- **`R-PR3-CLAUDE-MOUNT`:** Mount disjoint per-generation sibling directories under `/mnt/data/worktrees/<gen>` (`<gen>/worktrees:/var/lib/soleur/worktrees` and `<gen>/claude:/home/soleur/.claude`, with `claude/projects` pre-created `1001:1001 0700`) so pre-PR-3 images roll back cleanly without mountpoint conflicts. In-container probes verify both `$HOME/.claude` and `$HOME/.claude/projects` are non-symlink directories on the same `st_dev` as `WORKSPACES_ROOT` and accept `O_EXCL` write+unlink probes.
- **`R-PR3-ROLLOUT-ORDER`:** Expand-then-enforce rollout across two PRs. PR-3a (`#13677`, `52b4e70355`) shipped the host-side mounts, stacked-mount `findmnt ... | tail -n 1` gates, `probe_absent` transitional canary check, and generation reaper, and was verified live on both `soleur-web-platform` and `soleur-web-2` in Better Stack across all 8 `WORKTREES_LUKS_CHECK` phases plus `WORKTREES_REAP` with 0 failures. PR-3b now ships in-container readiness enforcement so canary promotion transitions from `probe_absent` to strict `WORKTREES_LUKS_CANARY: ok`.
- **`R-PR3-PROD-ENFORCE`:** In-container LUKS enforcement in `server/readiness.ts` is unconditional when `NODE_ENV === "production"`, completely independent of `GIT_DATA_STORE_ENABLED`, probing raw `WORKTREE_ROOT` (never `workspaceEffectiveRoot()`). Benign `web-2` (`workspaces_populated: false` with all 4 LUKS booleans `true`) stays `ready: false` without firing `workspaces-luks-drift` Sentry pages.

## Files Changed

1. `apps/web-platform/server/readiness.ts` — Add `worktrees_on_luks`, `worktrees_writable`, `transcripts_on_luks`, `transcripts_writable` to `ReadinessResponse["checks"]`; trailing-slash-normalized single-pass `lstatSync` device lookup (`getDirDevice` + `isDirOnSameDevice`) and `created`-guarded `O_EXCL` `isVerifiedDirWritable`; unconditional `NODE_ENV=production` enforcement; all-6-false outer `catch` in both `buildReadinessResponse` and `handleReadyzRequest`; per-reason 15-min rate-limited `workspaces-luks` / `workspaces-luks-drift` Sentry mirror via `reportSilentFallback(null, ...)` with strict `"unknown"` fallback on `resolveHostId()` failure (`#12910`); child-logger (`createChildLogger("readiness")`) warn-level `worktrees_luks_probe` boot log line in `verifyWorkspacesMountOnce`.
2. `apps/web-platform/test/server/readiness.test.ts` — Real-filesystem unit tests with isolated `HOME`/`WORKTREE_ROOT` covering prod healthy, `GIT_DATA_STORE_ENABLED=false` enforcement, absent/symlink/trailing-slash-symlink/regular-file/device-mismatch/unwritable (`0o555`) failure modes for `WORKSPACES_ROOT`, `WORKTREE_ROOT`, `$HOME/.claude`, and `$HOME/.claude/projects`, benign `web-2` silence, per-reason 15-min cooldown + backward clock jump guard, strict `"unknown"` host fallback, `handleReadyzRequest` prod LUKS 503 + benign `web-2` 503, outer `catch` all-6-false, non-prod non-enforcement, and `verifyWorkspacesMountOnce` `worktrees_luks_probe` closed-grammar logging.
3. `apps/web-platform/test/proxy-listener-status.test.ts` — Isolate `HOME` and `WORKTREE_ROOT` in `/internal/readyz` tests and relax exact `r.checks` equality to `expect.objectContaining({ workspaces_writable: true, workspaces_populated: true })`.
4. `apps/web-platform/test/sentry-workspaces-luks-drift-alert-op-contract.test.ts` — Comment-stripped cross-artifact op/feature contract test pinning `sentry_alert.workspaces_luks_drift` in `issue-alerts.tf` (`enabled = true`, `logic_type = "all"`, exact 2 conditions, `ActiveMembers`, unique `frequency_minutes` across all `*.tf`, `alert-reference.json` parity) against all three emitters (`server/readiness.ts`, `infra/ci-deploy.sh` `worktrees_luks_emit`, `infra/workspaces-luks-emit.sh` `workspaces_luks_emit`) plus negative-control mutation rows.
5. `apps/web-platform/infra/sentry/issue-alerts.tf` — Comment-only documentation update above `resource "sentry_alert" "workspaces_luks_drift"` listing all three emit paths (no HCL attribute changes, zero Terraform drift).
6. `knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md` — Append `#13365` addendum cross-referencing `ADR-119`, `ADR-140`, and `ADR-263`, covering disjoint sibling mounts, pre-stop vs post-stop `findmnt` gates, rollback-safe reaping, in-container `/internal/readyz` enforcement (superseding PR-3a `Q6`'s `GIT_DATA_STORE_ENABLED` gate), and DSAR export temp dir continuity.

## Observability

```yaml
liveness_signal:
  what: "Better Stack Vector Source 3 (app_container, CONTAINER_NAME=soleur-web-platform) warn-level worktrees_luks_probe enforced=1 host=<host> ... on container boot, plus Vector Source 4 (journald, SYSLOG_IDENTIFIER=ci-deploy) WORKTREES_LUKS_CANARY: ok http=200|503 ... during every deploy on both soleur-web-platform and soleur-web-2"
  cadence: "per container boot (verifyWorkspacesMountOnce) and per deploy canary (ci-deploy.sh worktrees_luks_canary_check); daily via luks-monitor.sh (wl_probe_readyz)"
  alert_target: "resource sentry_alert.workspaces_luks_drift in apps/web-platform/infra/sentry/issue-alerts.tf (logic_type=all, feature=workspaces-luks AND op=workspaces-luks-drift, email to issue_owners / ActiveMembers, frequency_minutes = 25)"
  configured_in: "apps/web-platform/server/readiness.ts, apps/web-platform/infra/ci-deploy.sh, apps/web-platform/infra/workspaces-luks-emit.sh, apps/web-platform/infra/sentry/issue-alerts.tf"
error_reporting:
  destination: "Sentry (reportSilentFallback(null, { feature: 'workspaces-luks', op: 'workspaces-luks-drift' }) in server/readiness.ts, direct Sentry POST in ci-deploy.sh worktrees_luks_emit, direct Sentry envelope in workspaces-luks-emit.sh) + app_container pino error mirror + Better Stack journald (ci-deploy)"
  fail_loud: "per-reason 15-min rate-limited Sentry drift mirror on any prod LUKS failure; HTTP 503 all-false /internal/readyz on handler/builder exception; DEPLOY_ROLLBACK: worktrees_luks_canary_failed on canary refusal"
  alert_route: "resource sentry_alert.workspaces_luks_drift in apps/web-platform/infra/sentry/issue-alerts.tf (logic_type=all, feature=workspaces-luks AND op=workspaces-luks-drift, email to issue_owners / ActiveMembers, frequency_minutes = 25)"
failure_modes:
  - mode: "worktrees_luks_not_on_luks (missing, symlinked, non-dir, or wrong-st_dev WORKTREE_ROOT, $HOME/.claude, $HOME/.claude/projects, or WORKSPACES_ROOT)"
    detection: "server/readiness.ts returns HTTP 503 on /internal/readyz and emits Sentry reportSilentFallback(null, { feature: 'workspaces-luks', op: 'workspaces-luks-drift', tags: { host, reason: 'worktrees_luks_not_on_luks' } }) + app_container pino error mirror"
    alert_route: "sentry_alert.workspaces_luks_drift in apps/web-platform/infra/sentry/issue-alerts.tf (email issue_owners / ActiveMembers, frequency_minutes = 25)"
  - mode: "worktrees_luks_not_writable (all LUKS dirs share st_dev with WORKSPACES_ROOT but fail O_EXCL write+unlink probe)"
    detection: "server/readiness.ts returns HTTP 503 on /internal/readyz and emits Sentry reportSilentFallback(null, { feature: 'workspaces-luks', op: 'workspaces-luks-drift', tags: { host, reason: 'worktrees_luks_not_writable' } }) + app_container pino error mirror (per-reason cooldown key)"
    alert_route: "sentry_alert.workspaces_luks_drift in apps/web-platform/infra/sentry/issue-alerts.tf (email issue_owners / ActiveMembers, frequency_minutes = 25)"
  - mode: "canary refusal during deploy"
    detection: "Vector Source 4 (journald, SYSLOG_IDENTIFIER=ci-deploy) emits DEPLOY_ROLLBACK: worktrees_luks_canary_failed + Sentry worktrees_luks_emit (feature=workspaces-luks, op=workspaces-luks-drift)"
    alert_route: "sentry_alert.workspaces_luks_drift in apps/web-platform/infra/sentry/issue-alerts.tf + red GitHub Actions deploy job"
  - mode: "handler or builder exception inside readiness.ts"
    detection: "fail-closed outer catch returns HTTP 503 with all 6 checks booleans false on /internal/readyz (never crashes container)"
    alert_route: "deploy canary (ci-deploy.sh worktrees_luks_emit) and daily luks-monitor.sh (wl_probe_readyz -> workspaces_luks_emit) -> sentry_alert.workspaces_luks_drift"
logs:
  where: "Better Stack Vector Source 3 (app_container, CONTAINER_NAME=soleur-web-platform) for worktrees_luks_probe and pino error mirrors; Vector Source 4 (journald, SYSLOG_IDENTIFIER=ci-deploy) for WORKTREES_LUKS_CHECK, WORKTREES_LUKS_CANARY, WORKTREES_REAP, and DEPLOY_ROLLBACK"
  retention: "Better Stack 30 days; Sentry 90 days"
  correlation_keys: "host (resolveHostId() verified var.web_hosts key or hetzner-<id> / unknown), reason (worktrees_luks_not_on_luks | worktrees_luks_not_writable), gen (deploy journald lines), host_name (Vector)"
discoverability_test:
  command: grep -n "worktrees_luks_probe" apps/web-platform/server/readiness.ts
  expected_output: "worktrees_luks_probe"
```

## TDD Verification Plan

1. **Red:** Author all new unit tests in `readiness.test.ts` and `sentry-workspaces-luks-drift-alert-op-contract.test.ts` before modifying `readiness.ts`; confirm failures against unmodified code.
2. **Green:** Implement `readiness.ts` and run:
   - `./node_modules/.bin/vitest run test/server/readiness.test.ts test/proxy-listener-status.test.ts test/sentry-workspaces-luks-drift-alert-op-contract.test.ts test/server-index-boot-pin-line.test.ts`
   - `./node_modules/.bin/tsc --noEmit`
   - Markdown lint on `ADR-068` and this plan artifact.
3. **Contract & Infra sanity:** Confirm `issue-alerts.tf` diff is comment-only and existing `luks-monitor.test.sh` / `worktrees-luks-deploy.test.sh` invariants remain intact.

## Post-Merge Verification Criteria (Better Stack & Sentry)

After PR-3b merges and deploys to both `soleur-web-platform` (`web-1`) and `soleur-web-2` (`web-2`):

1. **Host deploy canary (Vector Source 4 / journald in Better Stack):** `WORKTREES_LUKS_CANARY: ok http=... worktrees_on_luks=true worktrees_writable=true transcripts_on_luks=true transcripts_writable=true` appears on **both** hosts, replacing `WORKTREES_LUKS_CANARY: probe_absent`.
2. **In-container boot probe (Vector Source 3 / `app_container` in Better Stack):** `worktrees_luks_probe enforced=1` appears on **both** hosts with `worktrees_on_luks=true`, `worktrees_writable=true`, `transcripts_on_luks=true`, and `transcripts_writable=true`.
3. **Sentry drift alert:** Zero `feature:workspaces-luks op:workspaces-luks-drift` events emitted on either host (including benign `web-2` where `workspaces_populated=false`).
4. **Follow-up gate:** Once criteria 1-3 are verified on both hosts, proceed to docs PR-C to update legal disclosures and `encryption-posture-ledger.json`.
