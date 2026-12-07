# Session State — feat-one-shot-13365-luks-worktrees

- **Issue:** `Ref #13365` (PR-3 engineering implementation; NEVER `Closes #13365` — legal/ledger docs belong to follow-up PR-C after verified live deploy on both web hosts)
- **Draft PR:** `#13677`
- **Branch:** `feat-one-shot-13365-luks-worktrees`
- **Worktree:** `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13365-luks-worktrees`
- **Run health dir:** `.soleur/runs/feat-one-shot-13365-luks-worktrees-20261207T114046Z`
- **Current Phase:** Phase 3 (`soleur:work`) COMPLETE (T1–T8 implemented, verified, committed & pushed to draft PR `#13677`) — ready for Phase 4 (10-seat parallel review panel)
- **Plan File:** `knowledge-base/project/plans/2026-12-07-fix-13365-luks-worktrees-pr3-plan.md`
- **Decision Challenges:** `knowledge-base/project/specs/feat-one-shot-13365-luks-worktrees/decision-challenges.md` (8/8 rulings resolved, 0 `pending - assumed`)
- **Tasks:** `knowledge-base/project/specs/feat-one-shot-13365-luks-worktrees/tasks.md` (T1–T8)

## Recorded Class R Pre-Deploy Facts (`issuecomment-7480823337`, 2026-12-07T11:36Z)

- `soleur-web-platform`: `/mnt/data` 1.03 GB used (5.18%), 18.82 GB free / 20.94 GB; Hetzner snapshots = 0, backups = 0, `backup_window=null`.
- `soleur-web-2`: `/mnt/data` 31.4 MB used (0.16%), 19.82 GB free / 20.94 GB; Hetzner snapshots = 0, backups = 0, `backup_window=null`.

## Key Load-Bearing Findings for Phase 3 (`soleur:work`)

1. Container UID 1001 `$HOME` is **`/home/soleur`** (NOT `/home/nextjs`); pre-create `/home/soleur/.claude/projects` owned `1001:1001` in `Dockerfile` before `USER soleur` while keeping exact `mkdir -p /var/lib/soleur/worktrees && chown 1001:1001 /var/lib/soleur/worktrees` for `git-data-flag-precheck.sh`.
2. `findmnt -no SOURCE --target /mnt/data/worktrees` fails ENOENT on first deploy before `/mnt/data/worktrees` exists; check `$(dirname "$WORKTREE_HOST_ROOT")` (`/mnt/data`) first, create `$WORKTREE_HOST_ROOT`, then check `$WORKTREE_HOST_ROOT` and `$gen_dir` before BOTH canary and prod `docker run`.
3. `web-2` legitimately has `workspaces_populated: false` (HTTP `503` on `/internal/readyz`); `ci-deploy.sh` canary check must evaluate `worktrees_on_luks`, `worktrees_writable`, `transcripts_on_luks`, `transcripts_writable` directly from JSON and `readiness.ts` must NOT fire `workspaces-luks-drift` on benign `workspaces_populated: false`.
4. `docker-run-tuple.py` enforces closed-world mounts on `canary`, `prod`, and `first-boot` AND closed-world exemptions on `soleur-worktrees-prep` and `soleur-worktrees-reap` (single-physical-line `-c` scripts mandatory).
5. Reuse existing `sentry_alert.workspaces_luks_drift` (`feature="workspaces-luks"`, `op="workspaces-luks-drift"`) for both host and in-container refusals (zero new Terraform alert resources).
