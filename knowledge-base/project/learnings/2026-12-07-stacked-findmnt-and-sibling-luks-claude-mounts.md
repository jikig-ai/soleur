---
title: "Stacked systemd findmnt mounts, sibling LUKS .claude binds, and expand-then-enforce rollout ordering"
date: 2026-12-07
category: infrastructure
module: web-platform-infra
tags: [luks, systemd, findmnt, docker, ci-deploy, rollback, rollout]
related_issues: ["#13365"]
related_prs: ["#13677"]
---

# Learning: Stacked systemd `findmnt` mounts, sibling LUKS `.claude` binds, and expand-then-enforce rollout ordering

## Problem

During the 10-seat parallel review + coverage consult of PR `#13677` (`#13365` PR-3: binding `WORKTREE_ROOT` and Claude session state onto `/mnt/data/worktrees/<gen>` on LUKS), three production-breaking defects were caught before merge:

1. **Stacked-mount `findmnt` concatenation under `webhook.service`:** `webhook.service` runs with `ProtectSystem=strict` and `ReadWritePaths=/mnt/data`, which causes systemd to bind-mount `/mnt/data` rw onto `/mnt/data`. `findmnt -no SOURCE --target /mnt/data/worktrees` therefore outputs **two lines** (`/dev/mapper/workspaces\n/dev/mapper/workspaces`). Piping through `tr -d '[:space:]'` without `tail -n 1` concatenated them into `/dev/mapper/workspaces/dev/mapper/workspaces`, which would have failed `!= /dev/mapper/workspaces` and aborted every production deploy.
2. **Pre-PR-3 rollback breakage & mount aliasing from nested `/home/soleur/.claude/projects` bind:** Pre-PR-3 container images did not pre-create `/home/soleur/.claude`. Bind-mounting `<gen>/claude-projects:/home/soleur/.claude/projects` caused Docker to auto-create `/home/soleur/.claude` as `root:root 0755`, breaking UID `1001` writes on any pre-PR-3 rollback while also aliasing all tenants' transcripts inside `/var/lib/soleur/worktrees/claude-projects` and leaving sibling `$HOME/.claude/*` files (`history.jsonl`, `debug/`, `todos/`, `tasks/`, `sessions/`) on the unencrypted overlay.
3. **Uncoordinated rollout race (`apply-deploy-pipeline-fix.yml` vs `web-platform-release.yml`):** Both workflows trigger on `push: main` with no success-dependency edge (`web-1-swap` only serializes concurrency). Shipping `ci-deploy.sh` mount changes and `readiness.ts` 503 enforcement in one PR risked old `ci-deploy.sh` deploying the enforcing image without LUKS binds if `apply-deploy-pipeline-fix.yml` transiently failed.

## Solution

1. Piped `findmnt -no SOURCE --target "$target" 2>/dev/null | tail -n 1 | tr -d '[:space:]'` in both `verify_worktrees_luks_mount` and `reap_worktrees_generations` (matching `cloud-init-inngest.yml` precedent) and added a stacked-mount regression test (`MOCK_FINDMNT_STACKED=1`).
2. Per CTO ruling `R-PR3-CLAUDE-MOUNT`, switched to disjoint sibling mounts `<gen>/worktrees:/var/lib/soleur/worktrees` and `<gen>/claude:/home/soleur/.claude` (with `<gen>/claude/projects` pre-created, all `1001:1001 0700`). Because `/home/soleur` already exists owned `1001:1001` in all pre-PR-3 images (`useradd -m`), rollbacks never trigger `root:root 0755` parent auto-creation, mount aliasing disappears, and all `$HOME/.claude/*` state moves onto LUKS.
3. Per CTO ruling `R-PR3-ROLLOUT-ORDER`, split delivery into **PR-3a** (PR `#13677`: infra/mounts/`Dockerfile`/`cloud-init.yml`/`docker-run-tuple.py`/infra tests) followed by **PR-3b** (`readiness.ts` + `ADR-068`) merged only after PR-3a's `ci-deploy.sh` is verified live on both web hosts.

## Key Insight

- **Always pipe `findmnt -no SOURCE` through `tail -n 1` inside systemd-sandboxed services** (`ProtectSystem=strict` + `ReadWritePaths=...` produces stacked mountinfo entries; `findmnt` prints oldest-first, so `tail -n 1` reads the kernel-served top layer).
- **Never bind-mount a grandchild whose parent directory is absent from rollback images** — Docker auto-creates missing intermediate mount parents as `root:root 0755`. Bind the highest non-image-populated directory whose parent already exists with the target UID.
- **Expand host mounts before enforcing in-container readiness** across `apply-deploy-pipeline-fix.yml` and `web-platform-release.yml` when no workflow dependency gate couples them.

## Session Errors

1. **Stacked-mount `findmnt` concatenation missed in initial implementation (`c4079f28e9`)** — Recovery: caught by `coverage-consult`, piped through `tail -n 1`, and pinned by `worktrees-luks-deploy.test.sh` Test 4a/4b. **Prevention:** Include a multi-line `findmnt` fixture whenever testing mount-source checks executed inside `webhook.service`.
2. **Nested `<gen>/claude-projects` mount broke pre-PR-3 rollbacks & aliased transcripts under `WORKTREE_ROOT`** — Recovery: escalated to `soleur:engineering:cto` (`R-PR3-CLAUDE-MOUNT`), switched to disjoint `<gen>/worktrees` + `<gen>/claude` mounts, and verified across `user-impact-reviewer` (`CONCUR`) and `docker-run-tuple.test.sh` (399/399). **Prevention:** Check pre-existing parent-directory ownership in `origin/main:apps/web-platform/Dockerfile` before adding any bind mount to `ci-deploy.sh`.
3. **Single-PR rollout race between `ci-deploy.sh` and `readiness.ts`** — Recovery: escalated to `soleur:engineering:cto` (`R-PR3-ROLLOUT-ORDER`), split into PR-3a (`#13677`) and PR-3b. **Prevention:** Whenever a PR changes both `apps/web-platform/infra/ci-deploy.sh` and strict container boot/readiness assertions that depend on the new host config, ship host expansion first and app enforcement second.
4. **Test 7a `df` delta `[1-9][0-9]*` flake risk on shared CI `/tmp`** — Recovery: caught by `fresh-eyes` fix-round seat, relaxed to `[0-9]+` while keeping `reaped_count=3` and file-absence assertions strict. **Prevention:** Never assert `df` used-bytes strictly decreased on a shared host filesystem in CI tests; assert deterministic file deletion and numeric formatting instead.

## Tags
category: infrastructure
module: web-platform-infra
