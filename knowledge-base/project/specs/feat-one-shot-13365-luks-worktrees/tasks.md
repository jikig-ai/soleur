# Tasks — #13365 PR-3 (LUKS-Backed Ephemeral Worktrees & Session Transcripts)

Plan: `knowledge-base/project/plans/2026-12-07-fix-13365-luks-worktrees-pr3-plan.md`
Branch: `feat-one-shot-13365-luks-worktrees`
PR: `#13677` (`Ref #13365` — engineering PR-3 ONLY; NO legal docs or `encryption-posture-ledger.json`)

## Task List

- [x] **T1 — Container image mount target prep (`apps/web-platform/Dockerfile`):**
  - Pre-create `/home/soleur/.claude/projects` and `chown -R 1001:1001 /home/soleur/.claude` before `USER soleur` while keeping exact `mkdir -p /var/lib/soleur/worktrees && chown 1001:1001 /var/lib/soleur/worktrees` commands intact.
  - Verify `bash apps/web-platform/infra/git-data-flag-precheck.test.sh` passes.

- [x] **T2 — In-container readiness & boot LUKS enforcement (`apps/web-platform/server/readiness.ts` + `apps/web-platform/test/server/readiness.test.ts`):**
  - Write failing tests first (`cq-write-failing-tests-before`) covering: prod + `GIT_DATA_STORE_ENABLED=true` pass, `web-2` (`workspaces_populated: false`, all 4 LUKS checks `true`, zero false Sentry page), `st_dev` mismatch on worktrees and on transcripts, read-only / absent dirs, symlink refusal, flag-off / non-prod inertness, HTTP `503` + `workspaces-luks` / `workspaces-luks-drift` Sentry emission + rate limiting, and boot warn-level liveness line.
  - Implement probes in `apps/web-platform/server/readiness.ts` using `isGitDataStoreEnabled()` and `resolveWorktreeRoot()` from `./workspace-resolver` plus `$HOME/.claude/projects` (`/home/soleur/.claude/projects`).
  - Run `readiness.test.ts` and `workspace-worktree-root-split.test.ts` until green.

- [x] **T3 — Fresh-boot parity (`apps/web-platform/infra/cloud-init.yml`):**
  - After the `workspaces_luks_not_mounted` hard gate and `chown 1001:1001 /mnt/data/workspaces`, create `/mnt/data/worktrees/first-boot/claude-projects`, `chown -R 1001:1001 /mnt/data/worktrees/first-boot`, and `chmod 0700`.
  - Add `-v /mnt/data/worktrees/first-boot:/var/lib/soleur/worktrees` and `-v /mnt/data/worktrees/first-boot/claude-projects:/home/soleur/.claude/projects` to the first-boot `docker run`.
  - Verify `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` stays within `WEB_GZIP_BUDGET`.

- [x] **T4 — Host-side deploy gates, root prep/reap helpers, and canary readyz check (`apps/web-platform/infra/ci-deploy.sh`):**
  - Add `WORKTREE_HOST_ROOT`, `WORKTREES_LUKS_EXPECTED_SOURCE`, `FINDMNT_BIN`, `WORKTREE_HOST_ROOT_ALLOW_UNSAFE` config/seams.
  - Implement `worktrees_luks_emit`, `validate_worktree_host_root`, `verify_worktrees_luks_mount` (checking parent `/mnt/data` before `mkdir -p`, then target root + generation dir), `prepare_worktrees_gen_dir` (one-shot single-line `soleur-worktrees-prep` `-u 0` helper), `worktrees_luks_canary_check` (`docker exec ... curl /internal/readyz`, evaluating the 4 booleans directly + `probe_absent` rollback compatibility), and `reap_worktrees_generations` (one-shot single-line `soleur-worktrees-reap` `-u 0` helper logging `reaped_count` and `freed_bytes`).
  - Wire distinct `canary-*` and `prod-*` generation dirs into canary `docker run`, canary checks, rollback single-gen cleanup, pre-stop prod prep, pre-run prod LUKS check, prod `docker run`, and post-swap `except` reap (only after `docker inspect` confirms `soleur-web-platform` running).

- [x] **T5 — Closed-world tuple validator & mutation tests (`apps/web-platform/infra/lib/docker-run-tuple.py` + `apps/web-platform/infra/docker-run-tuple.test.sh`):**
  - Add the two worktree/transcript `-v` mounts to `canary`, `prod`, and `first-boot` `TUPLES`.
  - Register `soleur-worktrees-prep` and `soleur-worktrees-reap` in `EXEMPT_RUN_NAMED` with strict closed-world option/env/mount/single-line checks.
  - Add mutation/kill rows in `docker-run-tuple.test.sh` and verify `docker-run-tuple.test.sh` + `docker-run-tuple-posture.test.ts` pass.

- [x] **T6 — Deploy test harness updates & dedicated behavioral/mutation suite (`apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh`, `ci-deploy-test-02-core-deploy-canary.sh`, `apps/web-platform/infra/worktrees-luks-deploy.test.sh`):**
  - Update `ci-deploy-test-01-bootstrap-and-mocks.sh` with `findmnt` mock, `WORKTREE_HOST_ROOT` tmpdir override, and mock handlers for `soleur-worktrees-prep`, `soleur-worktrees-reap`, and canary `/internal/readyz`.
  - Author `apps/web-platform/infra/worktrees-luks-deploy.test.sh` covering all host-side refusal, pre-creation `findmnt`, shape guard, canary refusal, `web-2` `503`+`workspaces_populated: false` pass, pre-PR-3 `probe_absent`, rollback preservation, idempotent reap with count+bytes, `production_start_failed` preservation, `Dockerfile` `.claude` ownership, and `cloud-init.yml` ordering assertions.
  - Run full `ci-deploy.test.sh`, `worktrees-luks-deploy.test.sh`, `store-vs-data-mount-parity.test.sh`, `web-host-provisioner-parity.test.sh`, and `luks-monitor.test.sh`.

- [x] **T7 — ADR-068 addendum (`knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`):**
  - Append the 2026-12-07 `#13365` addendum ("host-local LUKS volume, ephemeral per container generation", cross-referencing `ADR-119` and `ADR-263`), replacing the pending placeholder note.

- [x] **T8 — Verification & scope guard before review:**
  - Verify `git diff --name-only` touches ZERO legal docs and ZERO `scripts/encryption-posture-ledger.json`.
  - Run all affected TypeScript, Bun, and Bash test suites + typecheck/lint.
