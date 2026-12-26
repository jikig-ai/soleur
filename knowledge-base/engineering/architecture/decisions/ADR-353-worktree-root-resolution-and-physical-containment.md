# ADR-353: Worktree root resolution (`LOCAL_ROOT`/`SHARED_ROOT`) and physical direct-child containment

**Status:** accepted
**Date:** 2026-12-23
**Deciders:** Engineering (CTO rulings C1–C6 2026-12-19, T1–T3 2026-12-23; CPO sign-off conditions C1–C3 2026-12-23)
**Related:** #14419 (P1 containment repair), #14414 (revert of `5dd8c2ca88` in `e99f77feb7`), #14081 (Ref only — non-destructive prerequisite), #13943 (`SOLEUR-GUARD-MAINRESET`, separate scope), ADR-099 (amended), ADR-173 (bare config polarity), ADR-081 (masked `config.lock`)

## Context

`plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` historically collapsed local checkout identity and shared worktree ownership into one `GIT_ROOT` variable derived with ad-hoc `*/.git` suffix stripping and `$PWD` fallbacks, and performed destructive operations (`verify_worktree_created`, `cleanup_worktrees`, `cleanup_orphan_worktree_dirs`, `cleanup_merged_worktrees`, `copy_env_files`) without verifying physical direct-child containment below a canonical approved repository root.

Two coupled defects resulted:

1. **Nested worktree creation & wrong-checkout dirtying:** Running `create` from inside a clean linked worktree whose common dir reported `--is-bare-repository = false` fell back to local `--show-toplevel`, nesting `.worktrees/` inside the linked worktree, dirtying the linked worktree's `.gitignore`, and misreporting the linked worktree as `Main repository:` in `list`.
2. **SEC-01 out-of-repository recursive deletion:** A symlinked or mountpoint `.worktrees/` directory, symlinked ancestor/candidate below the root, or out-of-root/prefix-sibling target (`.worktrees-evil`) allowed recursive cleanup to delete arbitrary same-device directories outside the repository (`outside_sentinel=deleted`).
3. **Git 2.56.1 `--separate-git-dir` ambiguity (empirically measured):** On `git init --separate-git-dir "$T/decoy/.git" "$T/real"`, from a linked worktree under `$T/real/.worktrees/wt1`, `git worktree list --porcelain -z` emits `worktree $T/decoy` with `HEAD` + `branch` (no `bare` token) — indistinguishable from a normal clone whose `.git` dir is `$T/decoy/.git`. Separately, inside a self-healed poisoned `bare-in-.git` worktree (`extensions.worktreeConfig=true` + per-worktree `core.bare=false`), CWD's `git worktree list --porcelain -z` omits `bare` from the main record, whereas `git -C "$common_dir" worktree list --porcelain -z` (with `GIT_*` env vars cleared) reports the true bare record.

## Decision

1. **Separate `LOCAL_ROOT` from `SHARED_ROOT` (amending ADR-099):**
   - `LOCAL_ROOT` is the canonical physical path of the current checkout/worktree context (`GIT_ROOT` and ADR-173 `IS_BARE` upgrade-only polarity remain preserved for `ensure_bare_config`, `seed_worktree_bare_false`, `_selfheal_bare_worktree_override`, `reap_archive_persist`, `sync_bare_files`, and `SOLEUR-GUARD-MAINRESET`).
   - `SHARED_ROOT` is the single validated owner of `WORKTREE_DIR` (`$SHARED_ROOT/.worktrees`), `ensure_gitignore` (regular non-symlink direct child, skipped on `genuine-bare` with `SOLEUR_WORKTREE_GITIGNORE_SKIPPED reason=genuine-bare-admin-dir`), `copy_env_files` source `.env*` lookup, and `list_worktrees` main/bare display.
   - All three legacy `*/.git` suffix strips and eager pre-selfheal root derivations are removed from `worktree-manager.sh`.

2. **Validated `soleur.mainworktree` shared-config pin for non-bare linked worktrees:**
   - Bare repositories (`genuine-bare` and `bare-in-dotgit`) resolve `SHARED_ROOT` from validated bare `git worktree list --porcelain -z` records (falling back to `-C "$common_dir"` with cleared `GIT_*` when `common_is_bare=true` and CWD is a self-healed worktree) cross-checked against `common_dir_phys`.
   - Non-bare main checkouts (`wt_gitdir_phys == common_dir_phys`, including `--separate-git-dir` main checkouts) resolve `SHARED_ROOT = LOCAL_ROOT` and persist `soleur.mainworktree` in `$common_dir/config` ONLY during `create`/`feature` via `_pin_shared_mainworktree` (read-first, non-fatal skip when shared config is masked or read-only on hosted Concierge `#5934` / RO mounts).
   - Linked non-bare worktrees validate `soleur.mainworktree` under `env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE` (`is-inside-work-tree == true`, canonical `--show-toplevel == pin_phys`, canonical `--absolute-git-dir == common_dir_phys`, `pin_phys != LOCAL_ROOT`). Missing or invalid pins fail closed (`SHARED_ROOT_STATE=unresolved`, `WORKTREE_DIR=""`).

3. **Fail-closed degraded discovery & approved read-only verbs:**
   - Any failed, empty, relative, CR/LF-containing, non-directory, failed/skipped-self-heal, or unpinned linked-worktree discovery leaves `SHARED_ROOT_STATE=unresolved` and `WORKTREE_DIR=""`.
   - Mutating verbs refuse nonzero before their first write, emitting path-free `SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=<enum> verb=<sanitized> mode=refused`, a separate path-free stdout remedy line (naming upgrade / raw `git worktree add` / `EnterWorktree` recovery for `mainworktree-unpinned`), and detailed stderr.
   - Only `list`/`ls`, empty-command list (`verb=list`), `help`, and `space-report` (with or without leading global flags) continue in marked degraded mode (`mode=degraded`) without fallback enumeration or `Main repository:` claims.

4. **Physical direct-child containment invariant (SEC-01):**
   - Single chokepoint pair `_validate_shared_worktree_dir` + `_validate_worktree_child_path` canonicalizes `SHARED_ROOT` to `S_phys` (allowing symlinked ancestors *above* `S_phys`), requires `WORKTREE_DIR` to resolve physically to `S_phys/.worktrees` with zero symlink or mountpoint components (`stat -c%m` + parent `stat -c%d`, `${parent:-/}` for top-level `/repo`, fail-closed on `stat` failure), and requires every target candidate to be a physical direct child of `W_phys` (`base != "."`, `".."`, `*/*`, not `-L`, not mountpoint, physical parent == `W_phys`, physical path == `W_phys/$base`).
   - Enforced BEFORE the first write AND revalidated immediately before mutation across all 7 mutation sites (`create_worktree`, `create_for_feature`, `copy_env_files`/`copy_env_to_worktree`, `verify_worktree_created` repair + all 4 fallbacks, `cleanup_worktrees`, `cleanup_orphan_worktree_dirs`, `cleanup_merged_worktrees`) plus `switch_worktree`. Violations emit path-free `SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=<enum> op=<op>` + stdout no-mutation confirmation and exit nonzero.

5. **Helper & telemetry alignment:**
   - `plugins/soleur/scripts/resolve-git-root.sh` stays self-contained and Bash 3.2-safe (preserving Codex `soleur-hooks` allowlist and its 9 non-destructive callers), hardened with canonical `pwd -P`, CR/LF & rc checks, caller-`set -e`-safe sentinel porcelain `-z`, bare linked worktrees & unborn bare repos, validated `soleur.mainworktree` pin first, `*/.git` parent fallback only for unpinned non-bare linked worktrees ending in `/.git`, and fail-closed `return 1` for unpinned non-`/.git` separate-git-dir linked worktrees.
   - `apps/web-platform/server/git-lock-marker-telemetry.ts` mirrors all three path-free markers in `MARKER_RE` and pages `SOLEUR_WORKTREE_ROOT_UNRESOLVED` (`mode=refused` only) and `SOLEUR_WORKTREE_CONTAINMENT_REFUSED` in `WEDGE_RE`.

## Alternatives Considered

- **Harden the `5dd8c2c` `*/.git` suffix-strip override inline:** Rejected (CTO 2026-12-19) — misidentifies `--separate-git-dir` admin dirs and expands SEC-01 reachability.
- **Porcelain-only root resolution without `soleur.mainworktree`:** Rejected — empirically broken on Git 2.56.1 for `--separate-git-dir "$T/decoy/.git" "$T/real"`.
- **Fail-closed `resolve-git-root.sh` on all unpinned linked worktrees:** Rejected (CTO Item T1) — breaks 9 non-destructive hook/metric callers on raw `git worktree add` / `EnterWorktree` checkouts.
- **Blanket-reject symlinked ancestors above `SHARED_ROOT`:** Rejected — breaks `/tmp` and symlinked workspace roots.

## Known Residuals & Measurement Scope

- **Git version scope:** All layout behaviors (`--separate-git-dir`, bare-in-`.git`, self-healed `extensions.worktreeConfig=true`, unborn bare repos) were empirically measured on Git 2.56.1.
- **TOCTOU concurrent rename races & depth >= 2 same-device bind mounts:** Pre-mutation revalidation closes script-init-to-mutation swap windows, and `rm -rf --one-file-system` bounds cross-device mounts at any depth. Concurrent rename races between revalidation and `rm` and same-device nested bind mounts at depth >= 2 (e.g., container-created bind mounts inside a worktree) remain documented POSIX shell residuals outside the root/ancestor/candidate containment boundary.

## C4 Impact

**None.** All three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were audited and `plugins/soleur/test/c4-count-parity.test.sh` passed 13/13. No new actor, container, store, or external system is introduced; telemetry markers ride the existing `platform.webapp.api` PostToolUse(Bash) mirror.

## Consequences

- Positive: Eliminates SEC-01 out-of-repository recursive deletion across all 7 mutation sites, eliminates nested `.worktrees/` creation from linked non-bare worktrees, handles `--separate-git-dir` safely without suffix guessing, and makes degraded/refused states observable and operator-actionable without leaking local paths to telemetry.
- Negative / watch: Linked non-bare worktrees created outside `worktree-manager.sh` (raw `git worktree add` / `EnterWorktree`) require a one-time `git config soleur.mainworktree <abs-path-to-main-checkout>` (or running `create` once from main) before mutating `worktree-manager.sh` verbs will run inside them.
- Constraint (#14608): root resolution runs first in every verb, so it must work where `/proc` is empty (hosted sessions) and where the temp directory is full. Root resolution reads `git worktree list` through `_read_output`, never through process substitution or a temporary file. `plugins/soleur/test/worktree-manager-no-dev-fd.test.sh` enforces it.

## Addendum — 2026-12-25 (#14551): a second parent directory

From Claude Code 2.1.323 a hosted session gets its worktrees from `EnterWorktree`, in `<SHARED_ROOT>/.claude/worktrees` (ADR-099 addendum of 2026-12-23). The decision above names one parent. It now reads:

- `adopt` and `copy-env` accept a direct child of either parent, with the same checks. `_use_worktree_parent_of` selects the second parent for the whole process and never goes back. So no verb that deletes may run after it, and a new caller must keep to that.
- `list`, `switch`, `create` and `feature` find a worktree through `git worktree list`, in any place where git has registered it. They write nothing there except a lease, so they do not check its parent. A path that `switch` prints is therefore not a validated path.
- Deletion stays inside `.worktrees`. `cleanup-merged` skips `.claude/worktrees` before its first write.
- One exception to decision 3: with a read-only worktree directory, `cleanup`, `clean` and `cleanup-merged` print `SOLEUR_WORKTREE_CLEANUP_SKIPPED` and exit 0, also without a known main checkout. They change nothing.
