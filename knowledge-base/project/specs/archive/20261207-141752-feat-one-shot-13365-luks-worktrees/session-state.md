# Session State — feat-one-shot-13365-luks-worktrees

- **Issue:** `Ref #13365` (PR-3 engineering implementation; NEVER `Closes #13365` — legal/ledger docs belong to follow-up PR-C after verified live deploy on both web hosts)
- **Draft PR:** `#13677`
- **Branch:** `feat-one-shot-13365-luks-worktrees`
- **Worktree:** `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13365-luks-worktrees`
- **Run health dir:** `.soleur/runs/feat-one-shot-13365-luks-worktrees-20261207T114046Z`
- **Current Phase:** Phase 4 Review-Fix Round 1 APPLIED (PR-3a cleanly scoped per `R-PR3-ROLLOUT-ORDER`, disjoint sibling mounts per `R-PR3-CLAUDE-MOUNT`, stacked-mount `findmnt` + reap/tuple hardening per `R-PR3-PROD-ENFORCE`) — ready for targeted fix-round review seats
- **Plan File:** `knowledge-base/project/plans/2026-12-07-fix-13365-luks-worktrees-pr3-plan.md`
- **Decision Challenges:** `knowledge-base/project/specs/feat-one-shot-13365-luks-worktrees/decision-challenges.md` (11/11 rulings resolved, 0 `pending - assumed`)
- **Tasks:** `knowledge-base/project/specs/feat-one-shot-13365-luks-worktrees/tasks.md` (PR-3a complete; PR-3b deferred to fast-follow PR)

## Dedup-Before-Fixing Ledger (Review Panel `PANEL_SHA=c4079f28e9f2852dafac15f8e628d1bb69a69edf`)

| Root Cause | Severity | Disposition | Fix Applied |
| --- | --- | --- | --- |
| `findmnt` stacked mounts under `webhook.service` (`ProtectSystem=strict` + `ReadWritePaths=/mnt/data`) print oldest-first, breaking exact string equality without `tail -n 1` | P1 (`coverage-consult`) | Fixed (`R-PR3-PROD-ENFORCE`) | Added `\| tail -n 1` in `verify_worktrees_luks_mount` and `reap_worktrees_generations`; added stacked-mount mock & pass/fail tests |
| Deploying `readiness.ts` enforcement before `ci-deploy.sh` is applied on both web hosts bricks first deploy on HTTP `503` | P1 (`R-PR3-ROLLOUT-ORDER`) | Fixed (split PR-3a / PR-3b) | Restored `readiness.ts`, `readiness.test.ts`, and `ADR-068` to `origin/main` for fast-follow PR-3b |
| Nested `<gen>` + `<gen>/claude-projects` mount exposed `claude-projects` inside `/var/lib/soleur/worktrees` and left sibling `.claude` files off LUKS | P1 (`R-PR3-CLAUDE-MOUNT`) | Fixed | Switched to disjoint sibling mounts `<gen>/worktrees:/var/lib/soleur/worktrees` and `<gen>/claude:/home/soleur/.claude` across `ci-deploy.sh`, `cloud-init.yml`, `docker-run-tuple.py`, `Dockerfile` (`chmod 0700`) |
| `cloud-init.yml` `set +e` at L577 silently swallowed first-boot prep errors and lacked symlink guard before `chmod 0700` | P2 | Fixed | Wrapped first-boot prep in fail-closed `sh -eu -c` with `[ ! -L "$p" ]` loop + `\|\| exit 1` within `WEB_GZIP_BUDGET` |
| `validate_worktree_host_root` allowed arbitrary `/mnt/data/.../worktrees`, didn't reject symlinks, and called `exit 1` directly (breaking `reap` warn-only contract); `prepare_worktrees_gen_dir` wrapped in subshell | P2 | Fixed | Pinned to exact `/mnt/data/worktrees` (when `ALLOW_UNSAFE != 1`), rejected root/parent symlinks, returned `1` so callers handle abort vs warn, removed subshell on prod prep |
| `reap_worktrees_generations` lacked LUKS mount guard before `-u 0`, deleted arbitrary non-generation dirs in `except` mode, used `mktemp` (violating `WHY NO mktemp`), and double-traversed via `du -sb` | P2 | Fixed | Added root/symlink/`findmnt \| tail -n 1` guard, single-mode missing-target no-op, `first-boot\|canary-*\|prod-*` allowlist, removed `mktemp` (direct `out="$(...)"`), replaced `du -sb` with O(1) `df -B1 --output=used` delta, added `--network=none` + `200>&-` |
| `worktrees_luks_canary_check` accepted non-200/503/single-line output and allowed `probe_absent` even when `workspaces_writable=false`; `worktrees_luks_emit` missed `-f` on Sentry `curl` | P2 | Fixed | Enforced newline + `200\|503` check, required `workspaces_writable == true` on `probe_absent` (with warning log), added `-f` to Sentry `curl` |
| Missing `prod_pre_stop` check after cron drain before `docker stop`; incomplete cleanup on `adr027_prod_already_running` / `prod_pre_run` | P2 | Fixed | Added `prod_pre_stop` before `docker stop` (clearing lease + preserving old prod), cleared lease & skipped `-u 0` reap on `prod_pre_run`, reaped both gens on `adr027` & prod prep failure |
| `EXEMPT_RUN_NAMED` did not enforce exact site count (1), `prefix_ok`, `--network=none`, or required/no-duplicate options | P2 | Fixed | Hardened `docker-run-tuple.py` (`EXEMPT_RUN_NAMED_SPECS`, exact count = 1, `s.prefix_ok()`, required/no-dup flags & value_opts, fd-redirect trimming) + 4 new kill/H1 rows (`K34m..K34p`) |
| Test mocks bypassed `-c` scripts, skipped `-e` check in `findmnt`, and matched `soleur-web-platform` by substring in `docker inspect` | P2/P3 | Fixed | Executed real `-c` scripts in prep/reap mocks, added `-e` + stacked-mount support in `findmnt` mock, pinned last arg on `docker inspect`, added `MIN_PASS` + accounting + cross-artifact Sentry contract test |
| Plan cited Vector Source 1 instead of Source 3 for app container logs | P3 | Fixed | Synced plan and `tasks.md` to Vector Source 3 (`app_container_journald`) and PR-3a/PR-3b split |

## Recorded Class R Pre-Deploy Facts (`issuecomment-7480823337`, 2026-12-07T11:36Z)

- `soleur-web-platform`: `/mnt/data` 1.03 GB used (5.18%), 18.82 GB free / 20.94 GB; Hetzner snapshots = 0, backups = 0, `backup_window=null`.
- `soleur-web-2`: `/mnt/data` 31.4 MB used (0.16%), 19.82 GB free / 20.94 GB; Hetzner snapshots = 0, backups = 0, `backup_window=null`.

## Key Load-Bearing Findings for Phase 3 (`soleur:work`)

1. Container UID 1001 `$HOME` is **`/home/soleur`** (NOT `/home/nextjs`); pre-create `/home/soleur/.claude/projects` owned `1001:1001` in `Dockerfile` before `USER soleur` while keeping exact `mkdir -p /var/lib/soleur/worktrees && chown 1001:1001 /var/lib/soleur/worktrees` for `git-data-flag-precheck.sh`.
2. `findmnt -no SOURCE --target /mnt/data/worktrees` fails ENOENT on first deploy before `/mnt/data/worktrees` exists; check `$(dirname "$WORKTREE_HOST_ROOT")` (`/mnt/data`) first, create `$WORKTREE_HOST_ROOT`, then check `$WORKTREE_HOST_ROOT` and `$gen_dir` before BOTH canary and prod `docker run`.
3. `web-2` legitimately has `workspaces_populated: false` (HTTP `503` on `/internal/readyz`); `ci-deploy.sh` canary check must evaluate `worktrees_on_luks`, `worktrees_writable`, `transcripts_on_luks`, `transcripts_writable` directly from JSON and `readiness.ts` must NOT fire `workspaces-luks-drift` on benign `workspaces_populated: false`.
4. `docker-run-tuple.py` enforces closed-world mounts on `canary`, `prod`, and `first-boot` AND closed-world exemptions on `soleur-worktrees-prep` and `soleur-worktrees-reap` (single-physical-line `-c` scripts mandatory).
5. Reuse existing `sentry_alert.workspaces_luks_drift` (`feature="workspaces-luks"`, `op="workspaces-luks-drift"`) for both host and in-container refusals (zero new Terraform alert resources).
