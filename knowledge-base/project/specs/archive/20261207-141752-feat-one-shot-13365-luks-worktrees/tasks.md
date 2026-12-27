# Tasks — #13365 PR-3a / PR-3b (LUKS-Backed Ephemeral Worktrees & Session Transcripts)

Plan: `knowledge-base/project/plans/2026-12-07-fix-13365-luks-worktrees-pr3-plan.md`
Branch: `feat-one-shot-13365-luks-worktrees`
PR: `#13677` (`Ref #13365` — **PR-3a** infra/mounts/Dockerfile/tuple/tests ONLY per `R-PR3-ROLLOUT-ORDER`; NO legal docs or `encryption-posture-ledger.json`)

## PR-3a Task List (`#13677`)

- [x] **T1 — Container image mount target prep (`apps/web-platform/Dockerfile`):**
  - Pre-create `/home/soleur/.claude/projects`, `chown -R 1001:1001 /home/soleur/.claude`, and `chmod 0700 /home/soleur/.claude /home/soleur/.claude/projects` before `USER soleur` while keeping exact `mkdir -p /var/lib/soleur/worktrees && chown 1001:1001 /var/lib/soleur/worktrees` commands intact.
  - Verify `bash apps/web-platform/infra/git-data-flag-precheck.test.sh` passes.

- [x] **T3 — Fresh-boot parity (`apps/web-platform/infra/cloud-init.yml`):**
  - After the `workspaces_luks_not_mounted` hard gate and `chown 1001:1001 /mnt/data/workspaces`, prepare disjoint sibling dirs `/mnt/data/worktrees/first-boot/worktrees` and `/mnt/data/worktrees/first-boot/claude/projects` under fail-closed `sh -eu -c` with `[ ! -L "$p" ]` symlink refusal, `chown -R 1001:1001`, and `chmod 0700`.
  - Bind `-v /mnt/data/worktrees/first-boot/worktrees:/var/lib/soleur/worktrees` and `-v /mnt/data/worktrees/first-boot/claude:/home/soleur/.claude` on the first-boot `docker run`.
  - Verify `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` stays within `WEB_GZIP_BUDGET`.

- [x] **T4 — Host-side deploy gates, root prep/reap helpers, and canary readyz check (`apps/web-platform/infra/ci-deploy.sh`):**
  - Add `WORKTREE_HOST_ROOT`, `WORKTREES_LUKS_EXPECTED_SOURCE`, `FINDMNT_BIN`, `WORKTREE_HOST_ROOT_ALLOW_UNSAFE` config/seams.
  - Implement `worktrees_luks_emit` (with `curl -sf`), `validate_worktree_host_root` (exact `/mnt/data/worktrees` + symlink refusal, returns `1`), `verify_worktrees_luks_mount` (`findmnt | tail -n 1` stacked-mount fix), `prepare_worktrees_gen_dir` (returns `1`, `--network=none`, `200>&-`, disjoint sibling `<gen>/worktrees` + `<gen>/claude/projects` with symlink check and `chmod 0700`), `worktrees_luks_canary_check` (strict newline + `200|503`, `probe_absent` requires `workspaces_writable == true`), and `reap_worktrees_generations` (no `mktemp`, `findmnt | tail -n 1` LUKS guard, `first-boot|canary-*|prod-*` allowlist, O(1) `df -B1 --output=used` delta, `--network=none`, `200>&-`).
  - Wire distinct `canary-*` and `prod-*` disjoint sibling mounts, `prod_pre_stop` check after cron drain before `docker stop`, `prod_pre_run` check (clearing lease & skipping reap), rollback & failure-path cleanup, and post-swap `except` reap.

- [x] **T5 — Closed-world tuple validator & mutation tests (`apps/web-platform/infra/lib/docker-run-tuple.py` + `apps/web-platform/infra/docker-run-tuple.test.sh`):**
  - Pin disjoint sibling `-v` mounts across `canary`, `prod`, and `first-boot` `TUPLES`.
  - Harden `EXEMPT_RUN_NAMED` for `soleur-plugin-seed`, `soleur-worktrees-prep`, and `soleur-worktrees-reap` (`--network=none`, exact site count = 1, `prefix_ok`, required/no-duplicate options, fd-redirect trimming).
  - Add mutation/kill rows (`K34a..K34p`) + H1 stubs in `docker-run-tuple.test.sh` and verify `docker-run-tuple.test.sh` + `docker-run-tuple-posture.test.ts` pass.

- [x] **T6 — Deploy test harness updates & dedicated behavioral/mutation suite (`apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh`, `apps/web-platform/infra/worktrees-luks-deploy.test.sh`):**
  - High-fidelity mocks: `findmnt` `-e` existence check + `MOCK_FINDMNT_STACKED=1` + `MOCK_FINDMNT_FAIL_AFTER`, prep/reap mocks executing the real `-c` scripts, exact last-arg `docker inspect`.
  - Harden `worktrees-luks-deploy.test.sh` with `MIN_PASS` floor, accounting check, stacked-mount tests, `probe_absent` fail-closed test, unmounted-reap refusal, non-generation preservation, `prod_pre_stop` test, cross-artifact Sentry op-contract check against `sentry_alert.workspaces_luks_drift`, and disjoint sibling + `0700` checks.

- [x] **T8 — Verification & scope guard before review:**
  - Verify `git diff --name-only` touches ZERO PR-3b files (`readiness.ts`, `readiness.test.ts`, `ADR-068`), ZERO legal docs, ZERO `issue-alerts.tf`, and ZERO `scripts/encryption-posture-ledger.json`.
  - Run all targeted shell, vitest, bun, shellcheck, and ruling-gate suites.

## PR-3b Task List (Fast-Follow PR after PR-3a `ci-deploy.sh` is live on both web hosts, per `R-PR3-ROLLOUT-ORDER`)

- [ ] **T2 — In-container readiness & boot LUKS enforcement (`apps/web-platform/server/readiness.ts` + `apps/web-platform/test/server/readiness.test.ts`):**
  - Probe `st_dev` equality + symlink refusal + `O_EXCL` writability on `WORKTREE_ROOT` and `/home/soleur/.claude/projects`, fold into `ready` (HTTP `503`), emit `workspaces-luks` / `workspaces-luks-drift` to Sentry on failure, and emit warn-level boot liveness line (Vector Source 3 -> Better Stack).
- [ ] **T7 — ADR-068 addendum (`knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`):**
  - Append dated `#13365` addendum cross-referencing `ADR-119` and `ADR-263` with disjoint sibling mount layout.
