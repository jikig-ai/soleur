---
title: "PR-3: Move host-local worktrees and Claude session transcripts onto LUKS volume"
date: 2026-12-07
branch: feat-one-shot-13365-luks-worktrees
pr: 13677
ref: 13365
status: draft
brand_survival_threshold: single-user incident
---

# Plan: Move Host-Local Worktrees and Claude Session Transcripts onto LUKS Volume (PR-3, `Ref #13365`)

## Overview

Move the two remaining container-overlay plaintext tenant surfaces on web hosts — host-local git worktrees (`/var/lib/soleur/worktrees`) and Claude Agent SDK session transcripts (`/home/soleur/.claude/projects`) — onto per-container-generation bind mounts backed by the existing host LUKS volume (`/dev/mapper/workspaces` mounted at `/mnt/data`), with fail-closed host-side and in-container refusal guards, idempotent post-swap reaping of old generation directories, fresh-boot parity in `cloud-init.yml`, and an ADR-068 addendum cross-referencing ADR-119.

### Scope Boundary (PR-3a `#13677` vs Fast-Follow PR-3b — `R-PR3-ROLLOUT-ORDER` & `R-PR3-CLAUDE-MOUNT`)

- **In scope for PR-3a (`#13677`):** Container image (`Dockerfile`), deploy pipeline (`ci-deploy.sh`), fresh-boot config (`cloud-init.yml`), closed-world `docker-run-tuple.py` validator, and full shell/tuple/posture tests using disjoint sibling bind mounts (`<gen>/worktrees:/var/lib/soleur/worktrees` and `<gen>/claude:/home/soleur/.claude`).
- **Deferred to fast-follow PR-3b (after PR-3a's `ci-deploy.sh` is verified live on both web hosts):** In-container readiness/boot enforcement (`apps/web-platform/server/readiness.ts`, `apps/web-platform/test/server/readiness.test.ts`) and `ADR-068` addendum (`R-PR3-ROLLOUT-ORDER` prevents an image carrying `readiness.ts` `st_dev` enforcement from hitting HTTP `503` on a host whose `ci-deploy.sh` has not yet been updated).
- **Explicitly OUT of scope (follow-up docs PR-C):** No edits to published legal disclosures (`apps/web-platform/app/(marketing)/legal/...`, privacy/security/subprocessor docs) and no edits to `scripts/encryption-posture-ledger.json` (`plaintext-exception` -> `luks`). Per CLO ruling (`#13365` comment 2), PR-C lands ONLY after PR-3a + PR-3b merge, deploy on both `soleur-web-platform` and `soleur-web-2`, and produce verified Better Stack evidence of the `findmnt` check and in-container write probe passing on both hosts.
- **Issue linkage:** Always `Ref #13365` (NEVER `Closes #13365`).

## Research Insights

### Premise Validation (Verified Against Worktree & Live Class R Reads)

1. **Exact container `$HOME` for UID 1001 is `/home/soleur` (NOT `/home/nextjs`):**
   - `apps/web-platform/Dockerfile:475-479` creates `useradd --no-log-init --uid 1001 -m soleur` and switches `USER soleur`.
   - Confirmed in `apps/web-platform/server/agent-outer-wrap.ts:199` (`const home = inputs.home ?? "/home/soleur"`), `apps/web-platform/server/home-census.ts:208`, and `apps/web-platform/server/agent-runner-sandbox-config.ts:340`.
   - Mounting `<gen>/claude-projects:/home/soleur/.claude/projects` without pre-creating `/home/soleur/.claude` in `Dockerfile` causes Docker to auto-create `/home/soleur/.claude` as `root:root 0755`, breaking UID 1001 writes to `.credentials.json`, `settings.json`, `history.jsonl`, and `debug/`.
   - **Pre-creation constraint:** `apps/web-platform/infra/git-data-flag-precheck.sh:detect_worktree_root` statically parses `Dockerfile` and requires exact `mkdir -p /var/lib/soleur/worktrees` and `chown 1001:1001 /var/lib/soleur/worktrees` as separate `&&`-separated commands before `USER soleur`. Adding `&& mkdir -p /home/soleur/.claude/projects && chown -R 1001:1001 /home/soleur/.claude` as separate `&&` clauses before `USER soleur` preserves `detect_worktree_root` verbatim.
2. **Existing LUKS capacity & zero snapshot exposure (Class R reads recorded 2026-12-07T11:36Z, `issuecomment-7480823337`):**
   - `soleur-web-platform`: `/mnt/data` 1.03 GB used (5.18%), **18.82 GB free** of 20.94 GB.
   - `soleur-web-2`: `/mnt/data` 31.4 MB used (0.16%), **19.82 GB free** of 20.94 GB.
   - Hetzner snapshots = `0`, backups = `0`, `backup_window=null` on both web hosts. No volume expansion required.
3. **Delivery requires zero sudoers changes and zero new Terraform resources:**
   - `apps/web-platform/infra/server.tf` already hashes `file("${path.module}/ci-deploy.sh")` in both `terraform_data.deploy_pipeline_fix` (web-1) and `terraform_data.deploy_pipeline_fix_web2` (web-2).
   - `ci-deploy.sh` already uses the one-shot `docker run --rm -u 0` pattern (`soleur-plugin-seed`, lines 5568-5574) to mutate `/mnt/data/...` as container root with zero sudoers edits.
4. **Closed-world `docker-run-tuple.py` enforces ALL `docker run` invocations in `ci-deploy.sh` and `cloud-init.yml`:**
   - `apps/web-platform/infra/lib/docker-run-tuple.py` maintains closed-world specs for `canary`, `prod`, and `first-boot` (`TUPLES`) and closed-world named exemptions (`EXEMPT_RUN_NAMED`, e.g., `soleur-plugin-seed`).
   - Posture digest (`EXPECTED_POSTURE = "e959fc801d99"`) hashes only `APPARMOR`, `SECCOMP`, and `TMPFS`, so adding `-v` bind mounts does not alter the posture digest.
   - Single-physical-line `-c` scripts are mandatory on `soleur-worktrees-prep` and `soleur-worktrees-reap` (`ci-deploy.sh:5565`: `docker-run-tuple.py` cannot tokenize multi-line quoted `-c` scripts).
5. **`web-2` `/internal/readyz` nuance:**
   - On `web-2`, `/workspaces` is empty (`workspaces_populated: false`), so `/internal/readyz` already returns HTTP `503` with `ready: false`.
   - Therefore: (a) in `readiness.ts`, folding `worktrees_on_luks && worktrees_writable && transcripts_on_luks && transcripts_writable` into `ready` causes HTTP `503` on any worktree/transcript LUKS failure (and is also caught by daily `luks-monitor.sh` -> `wl_probe_readyz`), while (b) `ci-deploy.sh`'s canary gate MUST parse the four worktree/transcript booleans directly from `/internal/readyz`'s JSON body so `web-2` passes when its LUKS mounts are healthy and fails closed when any of the four is `false`.
6. **Sandbox & reconciler compatibility verified:**
   - `agent-outer-wrap.ts` calls `realpathSync("/home/soleur/.claude/projects/<slug>")`: a bind mount at `/home/soleur/.claude/projects` resolves to `/home/soleur/.claude/projects/<slug>`, keeping `safeHomeBind` valid.
   - `agent-runner-sandbox-config.ts` masks `/var/lib/soleur/worktrees` and `/home/soleur/.claude/projects` with `--tmpfs` (`denyRead`), compatible with bind mounts.
   - `workspace-tree-erasure-reconciler.ts` checks `realDir` + writable on both roots, compatible with bind mounts.
7. **`cloud-init.yml` gzip budget headroom:**
   - `plugins/soleur/test/cloud-init-user-data-size.test.ts` passes with ~176 B of headroom under `WEB_GZIP_BUDGET = 25_400`. Adding 4 compact lines to `cloud-init.yml` (`mkdir -p`, `chown`, and two `-v` flags with minimal inline comment) stays well within budget.

### Property List

- **P1 (Host-side LUKS fail-closed):** Neither `soleur-web-platform-canary` nor `soleur-web-platform` may start via `ci-deploy.sh` unless `findmnt -no SOURCE --target` confirms `/dev/mapper/workspaces` backs the worktrees root and target generation directory; refusal leaves the running prod container untouched and emits `worktrees_luks_not_mounted` to journald (Better Stack) and Sentry (`workspaces-luks-drift`).
- **P2 (No sudoers expansion, bounded root surface):** Generation directory creation, `chown 1001:1001`, and stale-generation reaping run via shape-guarded, regex-validated, single-line `docker run --rm -u 0` helper containers (`soleur-worktrees-prep`, `soleur-worktrees-reap`) registered closed-world in `docker-run-tuple.py`.
- **P3 (In-container LUKS + writability enforcement):** In production with `GIT_DATA_STORE_ENABLED=true`, `/internal/readyz` checks `st_dev(WORKTREE_ROOT) === st_dev(WORKSPACES_ROOT)` and `O_EXCL` write+unlink probe on both `WORKTREE_ROOT` and `$HOME/.claude/projects`, rejecting symlinks, returning HTTP `503` (`ready: false`) and emitting a `workspaces-luks` / `workspaces-luks-drift` Sentry event if any check fails.
- **P4 (Canary abort without breaking `web-2` or rollbacks):** `ci-deploy.sh` probes `/internal/readyz` inside the canary container via `docker exec ... curl http://127.0.0.1:3000/internal/readyz`, aborts promotion if any of the four worktree/transcript booleans is `false` (or response is malformed when `GIT_DATA_STORE_ENABLED=true`), tolerates `web-2`'s `workspaces_populated: false`, and treats valid pre-PR-3 readyz JSON without `worktrees_on_luks` as `probe_absent` warn-only.
- **P5 (Rollback-safe idempotent reaping):** Canary and prod use distinct generation directories; canary failure reaps only the canary generation directory (never touching the running old prod generation); prod start failure reaps no earlier generations; post-swap reaping runs only after `soleur-web-platform` is confirmed running and deletes every child of `/mnt/data/worktrees/` except the active prod generation, logging `reaped_count` and `freed_bytes`.
- **P6 (Fresh-boot parity & ADR-068 alignment):** `cloud-init.yml` creates and `chown 1001:1001`s `/mnt/data/worktrees/first-boot/claude-projects` after its `workspaces_luks_not_mounted` gate and binds both paths onto the first-boot container; `ADR-068` carries a dated addendum cross-referencing `ADR-119`.

### Cut List (Deliberately Not Built in PR-3)

- **Cut 1:** Any edit to published legal pages or `scripts/encryption-posture-ledger.json` — belongs to docs PR-C after live Better Stack verification on both hosts.
- **Cut 2:** Any new Terraform Sentry alert resource or Better Stack exploration resource — reusing `sentry_alert.workspaces_luks_drift` (`feature="workspaces-luks"`, `op="workspaces-luks-drift"`) and `vector.toml` Source 4 (`SYSLOG_IDENTIFIER="ci-deploy"`) + Source 3 (`app_container_journald`, container warn stdout in PR-3b) delivers immediate paging and Better Stack proof with zero Terraform alert drift.
- **Cut 3:** Any `/etc/sudoers.d/` edit or host systemd unit change — unnecessary under the `docker run --rm -u 0` pattern.
- **Cut 4:** Hetzner volume resize — both hosts have ~18.8–19.8 GB free.

## Open Code-Review Overlap

Checked open GitHub issues labeled `code-review` via `gh issue list --label code-review --state open`: **zero** open `code-review` issues overlap `Dockerfile`, `ci-deploy.sh`, `cloud-init.yml`, `docker-run-tuple.py`, `readiness.ts`, `workspace-resolver.ts`, or `ADR-068`. Collision precheck (`collision-precheck.sh 13365`) flagged only our own draft PR `#13677` and PR `#13664` (`#13364` docs PR-A, legal/KB only — disjoint file set).

## Scope Check

- Every file edited serves P1–P6 directly.
- Zero unrelated refactors; zero published legal docs; zero `scripts/encryption-posture-ledger.json` edits; zero sudoers edits; zero Terraform `server.tf` resource additions (existing `deploy_pipeline_fix` / `deploy_pipeline_fix_web2` already hash and deliver `ci-deploy.sh`).

## Architecture & Design

### 1. Container Image (`apps/web-platform/Dockerfile`)

Before `USER soleur` (lines 475-479), preserve the exact `mkdir -p /var/lib/soleur/worktrees` and `chown 1001:1001 /var/lib/soleur/worktrees` commands (required by `git-data-flag-precheck.sh:detect_worktree_root`) and add pre-creation of the transcript mount target parent:

```dockerfile
    && mkdir -p /var/lib/soleur/worktrees \
    && chown 1001:1001 /var/lib/soleur/worktrees \
    && mkdir -p /home/soleur/.claude/projects \
    && chown -R 1001:1001 /home/soleur/.claude
```

This guarantees `/home/soleur/.claude` is owned `1001:1001` before Docker overlays `-v <gen>/claude-projects:/home/soleur/.claude/projects`.

### 2. Host Deploy Pipeline (`apps/web-platform/infra/ci-deploy.sh`)

#### Configuration & Test Seams (near `PLUGIN_MOUNT_DIR`, ~line 286)

- `WORKTREE_HOST_ROOT="${WORKTREE_HOST_ROOT:-/mnt/data/worktrees}"`
- `WORKTREES_LUKS_EXPECTED_SOURCE="${WORKTREES_LUKS_EXPECTED_SOURCE:-/dev/mapper/workspaces}"`
- `FINDMNT_BIN="${FINDMNT_BIN:-findmnt}"`
- `WORKTREE_HOST_ROOT_ALLOW_UNSAFE="${WORKTREE_HOST_ROOT_ALLOW_UNSAFE:-0}"` (harness-only opt-out matching `PLUGIN_MOUNT_DIR_ALLOW_UNSAFE`)

#### Helpers

1. `worktrees_luks_emit <reason> <level> <detail>`:
   - Always emits `logger -t "$LOG_TAG" ... || true` (so Vector Source 4 ships to Better Stack).
   - When `level != info` and `SENTRY_INGEST_DOMAIN`/`SENTRY_PROJECT_ID`/`SENTRY_PUBLIC_KEY` are set, best-effort `curl --disable --noproxy '*' --max-time 10 -X POST` to Sentry `/store/` with:
     - `tags: { feature: "workspaces-luks", op: "workspaces-luks-drift", reason: <reason>, host: <HOST_ID or hostname> }`
     - `extra: { detail: <detail>, tag: <TAG> }`
   - Follows the exact `github_app_key_emit` pattern (`ci-deploy.sh:3936-3953`).

2. `validate_worktree_host_root`:
   - Shape guard matching `PLUGIN_MOUNT_DIR`: when `WORKTREE_HOST_ROOT_ALLOW_UNSAFE != 1`, refuse unless non-empty, absolute, under `/mnt/data/`, ends `/worktrees`, and contains no `..` segment. On refusal: `logger -t "$LOG_TAG" "DEPLOY_ABORT: WORKTREES_MOUNT_UNSAFE ..."`, `final_write_state 1 "worktrees_mount_unsafe"`, `exit 1`.

3. `verify_worktrees_luks_mount <phase> <target> [gen]`:
   - Calls `src="$("$FINDMNT_BIN" -no SOURCE --target "$target" 2>/dev/null | tr -d '[:space:]' || true)"`.
   - If `[[ "$src" != "$WORKTREES_LUKS_EXPECTED_SOURCE" ]]`:
     - Emits `logger -t "$LOG_TAG" "DEPLOY_ABORT: worktrees_luks_not_mounted phase=${phase} target=${target} source=${src:-<empty>} expected=${WORKTREES_LUKS_EXPECTED_SOURCE}" || true`
     - Calls `worktrees_luks_emit "worktrees_luks_not_mounted" "error" "phase=${phase} target=${target} source=${src:-<empty>}"`
     - Calls `final_write_state 1 "worktrees_luks_not_mounted"` and returns non-zero (caller exits 1 without touching the running old prod container).
   - On match: emits `logger -t "$LOG_TAG" "WORKTREES_LUKS_CHECK: ok phase=${phase} target=${target} source=${src}${gen:+ gen=${gen}}" || true` and returns 0.

4. `prepare_worktrees_gen_dir <phase> <gen>`:
   - Validates `gen` against `^(canary|prod)-[0-9]{8}T[0-9]{6}Z-[0-9]+$`.
   - Calls `validate_worktree_host_root`.
   - Checks `verify_worktrees_luks_mount "${phase}_parent" "$(dirname "$WORKTREE_HOST_ROOT")" "$gen"` BEFORE creating `$WORKTREE_HOST_ROOT` (prevents first-deploy ENOENT on `/mnt/data/worktrees`).
   - `mkdir -p "$WORKTREE_HOST_ROOT"`.
   - Checks `verify_worktrees_luks_mount "${phase}_root" "$WORKTREE_HOST_ROOT" "$gen"`.
   - Pre-flight cleanup: `docker rm -f soleur-worktrees-prep >/dev/null 2>&1 || true`.
   - Runs one-shot root helper (single physical line for `docker-run-tuple.py`!):
     ```bash
     docker run --rm --name soleur-worktrees-prep -u 0 --entrypoint /bin/sh \
       -v "$WORKTREE_HOST_ROOT":/worktrees-root \
       -e "WORKTREE_GEN=$gen" \
       "$VERIFIED_REF" -c 'set -eu; case "$WORKTREE_GEN" in canary-*|prod-*) ;; *) exit 2;; esac; mkdir -p "/worktrees-root/$WORKTREE_GEN/claude-projects"; chown -R 1001:1001 "/worktrees-root/$WORKTREE_GEN"; chmod 0700 "/worktrees-root/$WORKTREE_GEN" "/worktrees-root/$WORKTREE_GEN/claude-projects"'
     ```
   - On helper failure: `logger -t "$LOG_TAG" "DEPLOY_ABORT: worktrees_prep_failed phase=${phase} gen=${gen}"`, `final_write_state 1 "worktrees_prep_failed"`, `exit 1`.
   - Re-checks `verify_worktrees_luks_mount "$phase" "$WORKTREE_HOST_ROOT/$gen" "$gen"` immediately after creation.

5. `worktrees_luks_canary_check <env_file> <gen>`:
   - Runs `docker exec soleur-web-platform-canary curl -sS --max-time 5 -w '\n%{http_code}' http://127.0.0.1:3000/internal/readyz` (capturing output + exit code safely under `set -e`).
   - Parses the JSON body via `jq` (available on web hosts and already used in `ci-deploy.sh`):
     - Checks whether `.checks | has("worktrees_on_luks")`.
     - If `has("worktrees_on_luks")` is true:
       - Extracts `wt_luks`, `wt_wr`, `tr_luks`, `tr_wr`.
       - Requires all four to equal `true` (independent of `workspaces_populated` and HTTP `503` on `web-2`).
       - On pass: `logger -t "$LOG_TAG" "WORKTREES_LUKS_CANARY: ok worktrees_on_luks=true worktrees_writable=true transcripts_on_luks=true transcripts_writable=true gen=${gen}" || true`; returns 0.
       - On fail: emits `DEPLOY_ROLLBACK: worktrees_luks_canary_failed ...`, calls `worktrees_luks_emit "worktrees_luks_canary_failed" "error" ...`, sets `CANARY_FAIL_REASON="canary_worktrees_luks_failed"`, returns 1.
     - If JSON is valid with `.checks` object and `has("worktrees_on_luks")` is false (pre-PR-3 image during emergency rollback):
       - Logs `logger -t "$LOG_TAG" "WORKTREES_LUKS_CANARY: probe_absent (pre-PR-3 image) gen=${gen}" || true`; returns 0 (host-side `findmnt` + LUKS binds already enforced).
     - If `curl` fails or JSON is invalid:
       - If `grep -qx 'GIT_DATA_STORE_ENABLED=true' "$env_file"`: fail closed (`CANARY_FAIL_REASON="canary_worktrees_luks_failed"`, emit journald + Sentry, return 1).
       - Otherwise log warning and fail closed as well (every PR-3+ image serves valid `/internal/readyz` JSON on loopback regardless of flag!). Wait: always failing closed on unreachable/malformed `/internal/readyz` once `/health` passed is simpler and strictly safer; pre-PR-3 images ALSO serve valid `/internal/readyz` JSON, so they still hit the clean `probe_absent` branch!

6. `reap_worktrees_generations <mode> <target_gen>`:
   - Two safe modes via one registered exempted container `soleur-worktrees-reap`:
     - `single <canary_gen>`: used on canary rollback / `production_start_failed` to delete ONLY `$canary_gen` (never touching the running old prod container's generation!).
     - `except <prod_gen>`: used ONLY after prod `docker run` succeeds and `docker inspect -f '{{.State.Running}}' soleur-web-platform` prints `true`. Validates `prod_gen` matches `^prod-[0-9]{8}T[0-9]{6}Z-[0-9]+$`, verifies `$WORKTREE_HOST_ROOT/$prod_gen` exists, then runs `docker run --rm --name soleur-worktrees-reap -u 0 --entrypoint /bin/sh -v "$WORKTREE_HOST_ROOT":/worktrees-root -e "REAP_MODE=$mode" -e "TARGET_GEN=$target_gen" "$VERIFIED_REF" -c '<single-line>'`.
   - Inside the single-line `-c` script:
     - Refuses if `$TARGET_GEN` is empty or contains `/` or `..`.
     - Iterates direct children `d` in `/worktrees-root/*` (skipping non-existent glob):
       - In `except` mode: skips `base = "$TARGET_GEN"`, computes bytes via `du -sb "$d" | awk '{print $1}'` (fallback `0`), deletes `rm -rf -- "$d"`, increments `count` and `bytes`.
       - In `single` mode: deletes ONLY `/worktrees-root/$TARGET_GEN` if present, computes bytes, increments `count` and `bytes`.
     - Prints `reaped_count=<N> freed_bytes=<B>`.
   - Host logs `logger -t "$LOG_TAG" "WORKTREES_REAP: mode=${mode} target=${target_gen} reaped_count=${reaped_count} freed_bytes=${freed_bytes}" || true`.
   - Best-effort after prod swap (`|| logger -t "$LOG_TAG" "WORKTREES_REAP_WARN: reap exited non-zero ..."`): a reap error after the new prod container is already live must never roll back or falsely fail a healthy deploy.

#### Exact Call Order in `web-platform)` Arm of `ci-deploy.sh`

1. Generate generation IDs once: `_wt_ts="$(date -u +%Y%m%dT%H%M%SZ)"`, `CANARY_WORKTREE_GEN="canary-${_wt_ts}-$$"`, `PROD_WORKTREE_GEN="prod-${_wt_ts}-$$"`, `CANARY_WORKTREE_DIR="${WORKTREE_HOST_ROOT%/}/${CANARY_WORKTREE_GEN}"`, `PROD_WORKTREE_DIR="${WORKTREE_HOST_ROOT%/}/${PROD_WORKTREE_GEN}"`.
2. Right before canary `docker run` (after `host_key_next_check` succeeds): call `prepare_worktrees_gen_dir canary "$CANARY_WORKTREE_GEN"`.
3. Canary `docker run`: add `-v "$CANARY_WORKTREE_DIR:/var/lib/soleur/worktrees"` and `-v "$CANARY_WORKTREE_DIR/claude-projects:/home/soleur/.claude/projects"`.
4. Canary verification block (right after `PLUGIN_MOUNT_OK` check):
   ```bash
   if [[ "$CANARY_HEALTHY" == "true" ]] && ! worktrees_luks_canary_check "$ENV_FILE" "$CANARY_WORKTREE_GEN"; then
     CANARY_HEALTHY=false
   fi
   ```
5. On canary failure (both `bwrap` early-exit rollback at line 5931 and main `else` rollback at line 6220): after stopping/removing canary, call `reap_worktrees_generations single "$CANARY_WORKTREE_GEN" || true` (NEVER touch old prod's generation!).
6. On canary success, BEFORE tearing down old prod (right after canary teardown and before `docker stop soleur-web-platform`): call `prepare_worktrees_gen_dir prod "$PROD_WORKTREE_GEN"`. If this fails, old prod is STILL running untouched (and clean up `$CANARY_WORKTREE_GEN` best-effort).
7. Immediately before prod `docker run` (after `docker stop/rm` and ADR-027 check, closing the mount TOCTOU window): call `verify_worktrees_luks_mount prod_pre_run "$PROD_WORKTREE_DIR" "$PROD_WORKTREE_GEN"` (if it fails, exit 1 with `worktrees_luks_not_mounted` — never start unencrypted prod!).
8. Prod `docker run`: add `-v "$PROD_WORKTREE_DIR:/var/lib/soleur/worktrees"` and `-v "$PROD_WORKTREE_DIR/claude-projects:/home/soleur/.claude/projects"`.
9. On prod `docker run` success: verify `[[ "$(docker inspect -f '{{.State.Running}}' soleur-web-platform 2>/dev/null || true)" == "true" ]]`, then run `reap_worktrees_generations except "$PROD_WORKTREE_GEN" || true` (which reaps previous `prod-*`, `$CANARY_WORKTREE_GEN`, and `first-boot`!).
10. On prod `docker run` failure (`production_start_failed`): reap ONLY `$CANARY_WORKTREE_GEN` and `$PROD_WORKTREE_GEN` (never any earlier generation!).

### 3. Fresh-Boot Provisioning (`apps/web-platform/infra/cloud-init.yml`)

- After the existing `workspaces_luks_not_mounted` hard gate and `chown -R deploy:deploy /mnt/data` / `chown 1001:1001 /mnt/data/workspaces` (~lines 590-596):
  ```bash
  mkdir -p /mnt/data/worktrees/first-boot/claude-projects
  chown -R 1001:1001 /mnt/data/worktrees/first-boot
  chmod 0700 /mnt/data/worktrees/first-boot /mnt/data/worktrees/first-boot/claude-projects
  ```
- In the first-boot `docker run` (~lines 824-845):
  ```bash
  -v /mnt/data/worktrees/first-boot:/var/lib/soleur/worktrees \
  -v /mnt/data/worktrees/first-boot/claude-projects:/home/soleur/.claude/projects \
  ```
- First rolling deploy via `ci-deploy.sh` automatically reaps `/mnt/data/worktrees/first-boot` after swapping to `prod-<ts>-<pid>`.

### 4. Closed-World Docker Run Tuple Validator (`apps/web-platform/infra/lib/docker-run-tuple.py`)

- Update `TUPLES` (`canary`, `prod`, `first-boot`):
  - `canary["volumes"]`: add `"$CANARY_WORKTREE_DIR:/var/lib/soleur/worktrees"` and `"$CANARY_WORKTREE_DIR/claude-projects:/home/soleur/.claude/projects"`.
  - `prod["volumes"]`: add `"$PROD_WORKTREE_DIR:/var/lib/soleur/worktrees"` and `"$PROD_WORKTREE_DIR/claude-projects:/home/soleur/.claude/projects"`.
  - `first-boot["volumes"]`: add `"/mnt/data/worktrees/first-boot:/var/lib/soleur/worktrees"` and `"/mnt/data/worktrees/first-boot/claude-projects:/home/soleur/.claude/projects"`.
- Register `soleur-worktrees-prep` and `soleur-worktrees-reap` in `EXEMPT_RUN_NAMED` with closed-world validators mirroring `seed_run_violation` (pinning `--rm`, `--name`, `-u 0`, `--entrypoint /bin/sh`, `-v $WORKTREE_HOST_ROOT:/worktrees-root`, exact `-e` key allowlist `WORKTREE_GEN` or `REAP_MODE`/`TARGET_GEN`, `$VERIFIED_REF`, `-c <single-line>`).
- `EXPECTED_POSTURE` (`e959fc801d99`) remains unchanged (volumes are not part of the posture digest).

### 5. In-Container Readiness & Boot Verification (`apps/web-platform/server/readiness.ts`)

- Import `isGitDataStoreEnabled` and `resolveWorktreeRoot` from `./workspace-resolver` (single source of truth).
- Add `resolveTranscriptsRoot(env = process.env): string` returning `join(env.HOME || "/home/soleur", ".claude", "projects")`.
- Add `probeSameDeviceAndWritable(targetRoot: string, workspacesDev: number | null): { onLuks: boolean; writable: boolean }`:
  - `lstatSync(targetRoot)` — if it throws, is a symlink (`isSymbolicLink()`), or is not a directory (`!isDirectory()`), return `{ onLuks: false, writable: false }`.
  - `onLuks = workspacesDev !== null && statSync(targetRoot).dev === workspacesDev`.
  - `writable` via `O_WRONLY | O_CREAT | O_EXCL` write + `closeSync` + `unlinkSync` of `.readyz-probe-<pid>-<hrtime>` inside `targetRoot` (fail-closed `false` on any throw; best-effort cleanup in `finally`).
- Update `ReadinessChecks`:
  ```ts
  export interface ReadinessChecks {
    workspaces_writable: boolean;
    workspaces_populated: boolean;
    worktrees_on_luks?: boolean;
    worktrees_writable?: boolean;
    transcripts_on_luks?: boolean;
    transcripts_writable?: boolean;
  }
  ```
- In `buildReadinessResponse(options?)`:
  - Determine `enforceWorktreesLuks = (options?.nodeEnv ?? process.env.NODE_ENV) === "production" && (options?.gitDataStoreEnabled ?? isGitDataStoreEnabled())`.
  - When `enforceWorktreesLuks` is true:
    - Read `workspacesDev` from `statSync(workspacesRoot).dev` (if `lstatSync` is symlink or `statSync` throws, `workspacesDev = null`).
    - Probe `worktreeRoot = options?.worktreeRoot ?? resolveWorktreeRoot()` and `transcriptsRoot = options?.transcriptsRoot ?? resolveTranscriptsRoot()`.
    - Populate `worktrees_on_luks`, `worktrees_writable`, `transcripts_on_luks`, `transcripts_writable` on `checks`.
    - Set `ready = workspaces_writable && workspaces_populated && worktrees_on_luks && worktrees_writable && transcripts_on_luks && transcripts_writable`.
  - When `enforceWorktreesLuks` is false: preserve existing `{ workspaces_writable, workspaces_populated }` behavior identically (zero regression in dev/test or flag-off).
- Sentry & Better Stack emission:
  - Helper `emitWorktreesLuksFailure(checks)` (rate-limited with a 5-minute process-local window, resettable in tests via `__resetWorktreesLuksAlertForTests()`) calls:
    - `reportSilentFallback(null, { feature: "workspaces-luks", op: "workspaces-luks-drift", tags: { reason: "worktrees_luks_not_mounted", worktrees_on_luks: String(checks.worktrees_on_luks), worktrees_writable: String(checks.worktrees_writable), transcripts_on_luks: String(checks.transcripts_on_luks), transcripts_writable: String(checks.transcripts_writable) }, extra: { worktree_root: ..., transcripts_root: ... } })`
    - `logger.warn(...)` emitting structured closed-grammar line `worktrees_luks_probe enforced=1 worktrees_on_luks=<0|1> worktrees_writable=<0|1> transcripts_on_luks=<0|1> transcripts_writable=<0|1>`.
  - Call `emitWorktreesLuksFailure` from BOTH:
    - `handleReadyz()` whenever `enforceWorktreesLuks` is active and any of the four checks is `false` (returns HTTP `503` AND emits Sentry).
    - `verifyWorkspacesMountOnce()` at boot: always emit the warn-level `worktrees_luks_probe enforced=1 ...` liveness line on boot when `enforceWorktreesLuks` is active (so Better Stack has positive in-container probe proof on BOTH `soleur-web-platform` and `soleur-web-2`!), and call `emitWorktreesLuksFailure` if any of the four checks is `false`.

### 6. Architecture Decision Record (`ADR-068`)

- Append a dated addendum (`## Addendum — 2026-12-07 (#13365): host-local worktrees and session transcripts live on the LUKS volume, ephemeral per container generation`) to `knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`, replacing the pending note at line 1746, cross-referencing `ADR-119` (LUKS at-rest for `/mnt/data`) and `ADR-263` (fresh-boot LUKS on web hosts), and documenting the generation-directory lifecycle and dual host+container refusal invariants.

## Files to Edit

1. `apps/web-platform/Dockerfile` — pre-create `/home/soleur/.claude/projects` owned `1001:1001` before `USER soleur`, keeping `/var/lib/soleur/worktrees` commands intact for `git-data-flag-precheck.sh`.
2. `apps/web-platform/infra/ci-deploy.sh` — add `WORKTREE_HOST_ROOT` config + shape guard, `verify_worktrees_luks_mount`, `prepare_worktrees_gen_dir`, `worktrees_luks_emit`, `worktrees_luks_canary_check`, `reap_worktrees_generations`, canary & prod `-v` binds, pre-run LUKS gates, rollback single-gen cleanup, and post-swap reaping.
3. `apps/web-platform/infra/cloud-init.yml` — create + `chown 1001:1001` `/mnt/data/worktrees/first-boot/claude-projects` after the `workspaces_luks_not_mounted` gate, and bind both paths onto the first-boot `docker run`.
4. `apps/web-platform/infra/lib/docker-run-tuple.py` — add the two worktree/transcript `-v` mounts to `canary`, `prod`, and `first-boot` `TUPLES`, and add closed-world `EXEMPT_RUN_NAMED` validators for `soleur-worktrees-prep` and `soleur-worktrees-reap`.
5. `apps/web-platform/server/readiness.ts` — add production + `GIT_DATA_STORE_ENABLED=true` `st_dev` equality + symlink rejection + `O_EXCL` write/unlink probes for `WORKTREE_ROOT` and `$HOME/.claude/projects`, fold into `ready` (HTTP `503`), emit `workspaces-luks` / `workspaces-luks-drift` Sentry event on failure, and emit warn-level `worktrees_luks_probe` line at boot.
6. `knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md` — append the 2026-12-07 `#13365` addendum cross-referencing `ADR-119`.
7. `apps/web-platform/infra/docker-run-tuple.test.sh` — update fixtures and add mutation/kill rows for the new worktree/transcript bind mounts and the `soleur-worktrees-prep` / `soleur-worktrees-reap` closed-world exemptions.
8. `apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh` — add `findmnt` mock (defaulting to `/dev/mapper/workspaces`), `WORKTREE_HOST_ROOT` tmpdir + `WORKTREE_HOST_ROOT_ALLOW_UNSAFE=1`, and mock handling for `soleur-worktrees-prep`, `soleur-worktrees-reap`, and canary `/internal/readyz` `docker exec` (preserving existing `DOCKER_TRACE` assertions cleanly).
9. `apps/web-platform/infra/ci-deploy-test-02-core-deploy-canary.sh` — update any trace assertions if impacted and verify core canary+prod deploy flow passes with the new worktrees bind mounts.
10. `apps/web-platform/test/server/readiness.test.ts` — add comprehensive tests for `worktrees_on_luks`, `worktrees_writable`, `transcripts_on_luks`, `transcripts_writable`, symlink refusal, cross-device (`st_dev` mismatch via mocked `statSync` or injected `statFn`), flag-off/non-prod gating, HTTP `503` + Sentry emission + rate-limit, and boot warn-line emission.

## Files to Create

1. `apps/web-platform/infra/ci-deploy-test-worktrees-luks.sh` (or dedicated registered shell test under `apps/web-platform/infra/worktrees-luks-deploy.test.sh` so `run-registered-suites.sh` auto-discovers it!) — dedicated behavioral + mutation suite exercising:
   - Host-side `findmnt` refusal before canary (`worktrees_luks_not_mounted` journald + Sentry + old prod untouched)
   - Host-side `findmnt` refusal before prod (after canary passes, simulating mid-deploy LUKS unmount -> old prod untouched)
   - First-deploy missing `/mnt/data/worktrees` pre-creation `findmnt` check against `/mnt/data`
   - `WORKTREE_HOST_ROOT` shape guard refusal (`worktrees_mount_unsafe`)
   - Canary `/internal/readyz` refusal when `worktrees_on_luks: false` or `transcripts_on_luks: false` -> rollback + only canary gen reaped, old prod gen preserved
   - `web-2` simulation (`HTTP 503`, `workspaces_populated: false`, all 4 worktree/transcript booleans `true`) -> canary passes!
   - Pre-PR-3 rollback image (`HTTP 200`, valid JSON without `worktrees_on_luks`) -> `probe_absent` passes!
   - Post-swap idempotent reap: old `prod-*`, `canary-*`, and `first-boot` deleted, active `prod-*` preserved, `reaped_count` and `freed_bytes` logged; second reap run is a 0-count idempotent no-op
   - `production_start_failed` preserves earlier generations
   - `cloud-init.yml` static contract: `mkdir -p /mnt/data/worktrees/first-boot/claude-projects`, `chown -R 1001:1001`, and both `-v` mounts appear AFTER `workspaces_luks_not_mounted` gate

## Guard Contract

| Guard ID | Invariant | Enforcing Mechanism | Mutation That Must Fail RED |
| --- | --- | --- | --- |
| G1 | No container (`canary`, `prod`, `first-boot`) starts without BOTH `/var/lib/soleur/worktrees` and `/home/soleur/.claude/projects` bind-mounted from `/mnt/data/worktrees/<gen>` | `docker-run-tuple.py` `TUPLES` + `docker-run-tuple.test.sh` | Removing either `-v` mount from `canary`, `prod`, or `first-boot` fails `docker-run-tuple.py` RED |
| G2 | Root helper containers `soleur-worktrees-prep` and `soleur-worktrees-reap` stay closed-world (single-line `-c`, pinned mount `/worktrees-root`, allowlisted env vars) | `docker-run-tuple.py` `EXEMPT_RUN_NAMED` + `docker-run-tuple.test.sh` | Adding an extra `-v`, `--privileged`, or unallowlisted `-e` to either helper fails `docker-run-tuple.py` RED |
| G3 | `ci-deploy.sh` refuses BOTH canary and prod if `findmnt -no SOURCE --target` != `/dev/mapper/workspaces`, leaving running prod untouched and emitting `worktrees_luks_not_mounted` | `worktrees-luks-deploy.test.sh` | Stubbing `findmnt` to return `/dev/sda1` or empty MUST abort with state `worktrees_luks_not_mounted` and emit journald + Sentry |
| G4 | `WORKTREE_HOST_ROOT` shape guard blocks root container ops outside `/mnt/data/.../worktrees` | `worktrees-luks-deploy.test.sh` | Setting `WORKTREE_HOST_ROOT=/tmp/worktrees` without `ALLOW_UNSAFE=1` aborts with `worktrees_mount_unsafe` |
| G5 | In prod with `GIT_DATA_STORE_ENABLED=true`, `/internal/readyz` refuses (`503` + Sentry) if `st_dev(WORKTREE_ROOT) != st_dev(WORKSPACES_ROOT)`, `st_dev(transcripts) != st_dev(WORKSPACES_ROOT)`, either is a symlink, or either fails `O_EXCL` write+unlink | `apps/web-platform/test/server/readiness.test.ts` | Injecting mismatched `st_dev`, symlink target, or `0555` directory MUST return `ready: false`, HTTP `503`, and call `reportSilentFallback` with `feature="workspaces-luks", op="workspaces-luks-drift"` |
| G6 | Canary `/internal/readyz` gate aborts promotion on any `false` worktree/transcript check while passing `web-2`'s `workspaces_populated: false` | `worktrees-luks-deploy.test.sh` | Canary returning `worktrees_on_luks: false` aborts with `canary_worktrees_luks_failed`; returning `503` + `workspaces_populated: false` + all 4 `true` passes |
| G7 | Reaping NEVER deletes the active prod generation (or old prod generation on canary rollback / prod start failure) | `worktrees-luks-deploy.test.sh` | Canary rollback preserves pre-existing `prod-*`; post-swap reap deletes `first-boot` + prior `prod-*` + `canary-*` while preserving active `prod-*` |
| G8 | `Dockerfile` keeps `detect_worktree_root` compatible AND pre-creates `/home/soleur/.claude/projects` owned `1001:1001` | `apps/web-platform/infra/git-data-flag-precheck.test.sh` + `worktrees-luks-deploy.test.sh` | Breaking `mkdir -p /var/lib/soleur/worktrees` / `chown 1001:1001` fails `git-data-flag-precheck.test.sh`; removing `.claude` `chown` fails `worktrees-luks-deploy.test.sh` |
| G9 | `cloud-init.yml` remains under Hetzner `WEB_GZIP_BUDGET` (`25_400` B) | `plugins/soleur/test/cloud-init-user-data-size.test.ts` | Exceeding `25_400` B fails `cloud-init-user-data-size.test.ts` RED |

## Observability

| Layer | Signal | Destination | Paging / Verification |
| --- | --- | --- | --- |
| Host (`ci-deploy.sh`) failure | `DEPLOY_ABORT: worktrees_luks_not_mounted phase=... target=... source=... expected=/dev/mapper/workspaces` | journald (`SYSLOG_IDENTIFIER=ci-deploy`) -> Vector Source 4 -> Better Stack | Better Stack queryable + Sentry POST (`feature=workspaces-luks`, `op=workspaces-luks-drift`, `reason=worktrees_luks_not_mounted`) pages immediately via existing `sentry_alert.workspaces_luks_drift` (`issue-alerts.tf:2381`) |
| Host (`ci-deploy.sh`) pass | `WORKTREES_LUKS_CHECK: ok phase=<canary\|prod> target=... source=/dev/mapper/workspaces gen=...` and `WORKTREES_LUKS_CANARY: ok worktrees_on_luks=true ...` | journald (`ci-deploy`) -> Vector Source 4 -> Better Stack | Satisfies CLO L3 Better Stack deploy evidence on both `soleur-web-platform` and `soleur-web-2` |
| Host (`ci-deploy.sh`) reap | `WORKTREES_REAP: mode=<except\|single> target=... reaped_count=<N> freed_bytes=<B>` | journald (`ci-deploy`) -> Vector Source 4 -> Better Stack | Verifies generation cleanup and bytes reclaimed on every deploy |
| App (`readiness.ts`, PR-3b) failure | `reportSilentFallback(..., { feature: "workspaces-luks", op: "workspaces-luks-drift", tags: { reason: "worktrees_luks_not_mounted", ... } })` + HTTP `503` on `/internal/readyz` | Sentry + container stderr/stdout warn log -> Vector Source 3 -> Better Stack | Pages via existing `sentry_alert.workspaces_luks_drift`; also caught by daily `luks-monitor.sh` (`wl_probe_readyz`) |
| App (`readiness.ts`, PR-3b) boot pass | `worktrees_luks_probe enforced=1 worktrees_on_luks=1 worktrees_writable=1 transcripts_on_luks=1 transcripts_writable=1` (warn level) | Container stdout -> Vector Source 3 -> Better Stack | Proves in-container `st_dev` + write probe passed at boot on both `soleur-web-platform` and `soleur-web-2` |

## Test Scenarios

1. **Unit / Component (`apps/web-platform/test/server/readiness.test.ts`):**
   - `NODE_ENV=production` + `GIT_DATA_STORE_ENABLED=true`: same device + writable for both `WORKTREE_ROOT` and `$HOME/.claude/projects` -> all 4 checks `true`, `ready: true` (when workspaces populated).
   - `web-2` shape (`workspaces_populated: false`, all 4 LUKS checks `true`) -> `ready: false` (HTTP `503`) with all 4 LUKS checks `true`, and **does NOT** emit `workspaces-luks-drift` Sentry event (no false page on `web-2`!).
   - Cross-device `st_dev` mismatch on `WORKTREE_ROOT` -> `worktrees_on_luks: false`, `ready: false`, HTTP `503`, emits `reportSilentFallback` with `feature="workspaces-luks", op="workspaces-luks-drift"`.
   - Cross-device `st_dev` mismatch on `$HOME/.claude/projects` -> `transcripts_on_luks: false`, `ready: false`, HTTP `503`, emits `workspaces-luks-drift`.
   - Read-only (`0555`) or absent `WORKTREE_ROOT` or `$HOME/.claude/projects` -> `*_writable: false`, `ready: false`, HTTP `503`, emits `workspaces-luks-drift`.
   - Symlink at `WORKTREE_ROOT` or `$HOME/.claude/projects` -> `*_on_luks: false`, `*_writable: false`, `ready: false`, HTTP `503`, emits `workspaces-luks-drift`.
   - Flag OFF (`GIT_DATA_STORE_ENABLED=""`) or non-production (`NODE_ENV="test"`) -> 4 checks omitted, existing behavior byte-identical.
   - Rate-limiting: repeated `/internal/readyz` calls during a failure emit Sentry once within the cooldown window (no Sentry storm).
2. **Shell / Deploy / Mutation (`apps/web-platform/infra/worktrees-luks-deploy.test.sh` + existing suites):**
   - All 10 behavioral cases listed under Files to Create above.
   - `bash apps/web-platform/infra/docker-run-tuple.test.sh` (including new mutation kill rows).
   - `bash apps/web-platform/infra/ci-deploy.test.sh` (full existing deploy test battery).
   - `bash apps/web-platform/infra/git-data-flag-precheck.test.sh` (verifies `Dockerfile` `detect_worktree_root`).
   - `bash apps/web-platform/infra/store-vs-data-mount-parity.test.sh` and `bash apps/web-platform/infra/web-host-provisioner-parity.test.sh`.
   - `bash apps/web-platform/infra/luks-monitor.test.sh`.
   - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` (verifies `WEB_GZIP_BUDGET`).
   - `bun test apps/web-platform/test/docker-run-tuple-posture.test.ts` and `bun test apps/web-platform/test/sentry-fresh-boot-luks-alert-op-contract.test.ts`.
   - `pnpm --filter @soleur/web-platform test -- test/server/readiness.test.ts test/workspace-worktree-root-split.test.ts`.

## Rollback

- **During deploy (automatic):** If `findmnt` refuses or canary `/internal/readyz` fails, `ci-deploy.sh` aborts before stopping the running prod container and reaps only the unused canary generation directory. Zero downtime.
- **After deploy (image rollback):** Rolling back to a pre-PR-3 image tag works cleanly: `ci-deploy.sh` still enforces host-side `findmnt` and binds the LUKS generation dirs; `worktrees_luks_canary_check` detects valid readyz JSON lacking `worktrees_on_luks` and logs `probe_absent` rather than bricking rollback.
- **Full PR revert:** Reverting PR-3 cleanly restores `ci-deploy.sh` via `terraform_data.deploy_pipeline_fix` / `deploy_pipeline_fix_web2` (existing workflow apply on push to `main`). Any orphaned `/mnt/data/worktrees/*` dirs remain encrypted on LUKS and can be reaped on next forward deploy.

## Acceptance Criteria

1. `apps/web-platform/Dockerfile` pre-creates `/home/soleur/.claude/projects` owned `1001:1001` before `USER soleur` while keeping `git-data-flag-precheck.test.sh` green.
2. `apps/web-platform/infra/ci-deploy.sh` creates per-generation `<gen>` and `<gen>/claude-projects` dirs under `/mnt/data/worktrees/` owned `1001:1001` via one-shot `docker run --rm -u 0` (zero sudoers edits), binds them onto `/var/lib/soleur/worktrees` and `/home/soleur/.claude/projects` for both canary and prod, refuses both canary and prod if `findmnt -no SOURCE --target` != `/dev/mapper/workspaces` (keeping old prod running and emitting `worktrees_luks_not_mounted` to journald + Sentry `workspaces-luks-drift`), gates canary promotion on `/internal/readyz`'s four LUKS/writability booleans without failing on `web-2`'s `workspaces_populated: false`, and idempotently reaps earlier generations (logging count and bytes freed) only after prod is confirmed running.
3. `apps/web-platform/infra/cloud-init.yml` prepares `/mnt/data/worktrees/first-boot/claude-projects` (`1001:1001`) after its `workspaces_luks_not_mounted` gate, binds both paths onto the first-boot container, and stays within `WEB_GZIP_BUDGET`.
4. `apps/web-platform/infra/lib/docker-run-tuple.py` and `docker-run-tuple.test.sh` enforce both new bind mounts across `canary`, `prod`, and `first-boot` and enforce closed-world contracts on `soleur-worktrees-prep` and `soleur-worktrees-reap`.
5. `apps/web-platform/server/readiness.ts` checks `st_dev(WORKTREE_ROOT) === st_dev(WORKSPACES_ROOT)`, `st_dev($HOME/.claude/projects) === st_dev(WORKSPACES_ROOT)`, non-symlink, and `O_EXCL` write+unlink probes when `NODE_ENV === "production"` and `isGitDataStoreEnabled()` is true, returning HTTP `503` and emitting `workspaces-luks` / `workspaces-luks-drift` to Sentry on failure, plus a warn-level boot liveness line on both web hosts.
6. `ADR-068` includes the 2026-12-07 `#13365` addendum cross-referencing `ADR-119`.
7. Zero edits to published legal docs or `scripts/encryption-posture-ledger.json`; PR uses `Ref #13365` (never `Closes #13365`).
8. All new and existing unit, shell, parity, posture, and cloud-init size tests pass with zero skips or regressions.
