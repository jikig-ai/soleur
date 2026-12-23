# Tasks: Contain Worktree Root Resolution and Recursive Cleanup (`#14419`)

Plan: `knowledge-base/project/plans/2026-12-23-fix-worktree-root-containment-plan.md`
Branch: `feat-one-shot-14419-worktree-root-containment`
Issues: Closes `#14419`, Ref `#14081`, Ref `#14414`, Ref `#13943`

## Phase 1: Resolver, Degraded-Mode Gate & Containment Helpers (`worktree-manager.sh`)

- [ ] 1.1 Remove eager init-time root derivation (`:241-271`), all three legacy `*/.git` suffix strips (`:244-245`, `:267-268`, `:805-806`), and the init-time `ensure_git_root_absolute` call on unresolved state in `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` (keep `ensure_git_root_absolute` defined for `worktree-manager-atomic-config.test.sh` Test 25).
- [ ] 1.2 Implement physical path & validation primitives in `worktree-manager.sh`:
  - [ ] 1.2.1 `_extract_cli_verb` (skips `--yes`, `--update-local-main`, `--no-install`)
  - [ ] 1.2.2 `_strip_trailing_slashes`, `_path_has_crlf`, `_canon_existing_dir` (subshell `CDPATH="" cd -P && pwd -P && printf x` + `realpath -e` fallback for `chmod 000`)
  - [ ] 1.2.3 `_is_mountpoint_node` (symlink check first, canonical `realpath -e`, `${parent:-/}` for top-level `/repo`, `stat -c%m` + parent `stat -c%d`, fail-closed on `stat` failure)
  - [ ] 1.2.4 `_has_symlink_or_mountpoint_under`
- [ ] 1.3 Implement unified `_resolve_worktree_roots()` and `soleur.mainworktree` helpers:
  - [ ] 1.3.1 Capture rc + stdout for `--show-toplevel`, `--absolute-git-dir`, `--path-format=absolute --git-common-dir`, and `git worktree list --porcelain -z` via `exec {pfd}< <(...)` + `wait`
  - [ ] 1.3.2 Implement Branches A–E (degraded self-heal, validated bare porcelain `-z` cross-checked against `common_dir_phys` for genuine bare & bare-in-`.git`, main checkout, linked non-bare worktree requiring `_validate_mainworktree_pin` under `env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE`, and fail-closed `UNRESOLVED`)
  - [ ] 1.3.3 Implement `_pin_shared_mainworktree` (create/feature only; read-first + `_config_target_masked` + `-w` non-fatal skip so hosted Concierge `#5934` and RO mounts never wedge)
- [ ] 1.4 Update `_selfheal_bare_worktree_override()` to canonicalize `wt_gitdir`/`common_dir`, track `_SELFHEAL_DEGRADED` on both `skipped` and `failed` arms, preserve upgrade-only `IS_BARE` and post-write re-probe (Case 22), and invoke `_resolve_worktree_roots()` once post-heal.
- [ ] 1.5 Implement `_emit_root_unresolved` (using `echo "` + sanitized `verb=` mapping `""` -> `list` + CPO-C1/C2 path-free stdout remedy + stderr detail), init-time degraded-mode verb gate (`list|ls|""|help|space-report` allowed degraded; all others refused nonzero before first write; Case 12 preserved), and `_require_resolved_shared_root` (`return 1`).
- [ ] 1.6 Implement `_validate_shared_worktree_dir` and `_validate_worktree_child_path` (using `echo "SOLEUR_WORKTREE_CONTAINMENT_REFUSED ..."` + CPO-C3 no-mutation stdout confirmation + stderr detail, returning 1 on any violation).

## Phase 2: Guarded Mutation Sites, `.gitignore` & `list_worktrees` Ownership (`worktree-manager.sh`)

- [ ] 2.1 Wire `_require_resolved_shared_root`, `_validate_worktree_child_path`, `_pin_shared_mainworktree`, leading-`-` branch refusal, and `--` guards into `create_worktree` and `create_for_feature` BEFORE `if [[ -d ]]` re-entry, `ensure_bare_config`, and `heal_stale_branch`, with pre-mutation revalidation immediately before `mkdir -p --`, `ensure_gitignore`, `git worktree add`, `spec_dir`, and `copy_env_files`.
- [ ] 2.2 Harden `copy_env_files` and `copy_env_to_worktree` (physical `LOCAL_ROOT` no-arg detection, source from `$_VALIDATED_SHARED_PHYS/.env*`, unmatched-glob guard, skip `.env.example` first, reject live/dangling symlink/mountpoint/non-regular source, `$dest`, and `${dest}.backup`, revalidate before `cp --`, propagate `|| return 1` / `|| exit 1`).
- [ ] 2.3 Guard `verify_worktree_created` at `:1230` (`git worktree repair -- "$_VALIDATED_CHILD_PHYS"`, `op=verify-repair`) and all 4 destructive fallbacks (`:1201, :1210, :1241, :1252`, `op=verify-cleanup`, `rm -rf --one-file-system -- "$_VALIDATED_CHILD_PHYS"`), preserving `SOLEUR_GIT_WORKTREE_VERIFY_FAILED` and Test 26's `reason=path-mismatch`.
- [ ] 2.4 Harden `cleanup_worktrees` and `switch_worktree` (validate before `[[ ! -d ]]`, physical `LOCAL_ROOT` active check, non-`nullglob` empty-dir/stray-file guard, `-L` refusal before `-e .git`, revalidate before `git worktree remove --force --` and `rmdir --`, hardened `switch_worktree` legacy-nested no-`..` containment).
- [ ] 2.5 Harden `cleanup_orphan_worktree_dirs` (validate before `[[ ! -d ]]`, keep CWD-scoped `git worktree list --porcelain -z` with `exec {pfd}< <(...)` + `wait` into indexed `registered_paths=()`, non-`nullglob` guard, fail-closed nonzero on any `-L`/containment violation, preserve `# SOLEUR-GUARD-DESCENDANT-START`/`END`, replace `compgen -G` with literal quoted `"$_VALIDATED_CHILD_PHYS"/*/.git` loop, revalidate before `rm -rf --one-file-system -- "$_VALIDATED_CHILD_PHYS"`).
- [ ] 2.6 Harden `cleanup_merged_worktrees`, `cleanup_merged_run`, `sync_bare_files`, and `create_draft_pr` (top-of-function root + dir containment, `--porcelain -z` with rc capture at `:3722` and `:3750`, physical `LOCAL_ROOT` active skip, `-L` refusal before `git -C` log/status, full containment after `_merge_proven == yes` and above `# SOLEUR-GUARD-RUNLEDGER-START`, revalidate before `git worktree remove --`, preserve all perl-mutation anchors and `SOLEUR-GUARD-MAINRESET` for `#13943`, propagate nonzero rc through `:3735`, `:4239`, and bare call + `_cm_rc` in `cleanup_merged_run`).
- [ ] 2.7 Update `ensure_gitignore` (`$_VALIDATED_SHARED_PHYS/.gitignore` regular non-symlink direct child; genuine bare skip with `echo "SOLEUR_WORKTREE_GITIGNORE_SKIPPED reason=genuine-bare-admin-dir"`) and `list_worktrees` (degraded mode with no fallback/Main claim; no early return before `Main repository:`/`Current worktree:`; `git -C "$SHARED_ROOT"`).
- [ ] 2.8 Verify zero new `branch=[a-z-]+` tokens anywhere in `worktree-manager.sh` code or comments (Case 19).

## Phase 3: `resolve-git-root.sh`, Telemetry Mirror, Skill Docs & ADR-353

- [ ] 3.1 Harden `plugins/soleur/scripts/resolve-git-root.sh` self-contained and Bash 3.2-safe (canonical `pwd -P`, CR/LF & rc checks, caller-`set -e`-safe sentinel `--porcelain -z`, bare root + bare linked worktrees + unborn bare repos, `--separate-git-dir` main checkout, validated `soleur.mainworktree` pin first under `env -u GIT_*`, `*/.git` fallback only for unpinned non-bare linked worktrees ending in `/.git`, fail-closed `return 1` for unpinned non-`/.git` separate-git-dir linked worktrees, unset all `_resolve_*` vars on every return path, preserve Test 3 stderr text and header non-destructive note).
- [ ] 3.2 Register `SOLEUR_WORKTREE_ROOT_UNRESOLVED` (outcome-discriminated `mode=refused` in `WEDGE_RE`), `SOLEUR_WORKTREE_CONTAINMENT_REFUSED` (in `WEDGE_RE`), and `SOLEUR_WORKTREE_GITIGNORE_SKIPPED` (`MARKER_RE` only) in `apps/web-platform/server/git-lock-marker-telemetry.ts`, and add `wedged: true`/`false` unit tests (including `[warn] `/`[error] ` prefix checks) in `apps/web-platform/test/git-lock-marker-telemetry.test.ts`.
- [ ] 3.3 Update `plugins/soleur/skills/git-worktree/SKILL.md` (fix line 35 false `resolve-git-root.sh` claim; document `LOCAL_ROOT`/`SHARED_ROOT`, `soleur.mainworktree`, upgrade/`EnterWorktree` recovery, containment & degraded markers; preserve frontmatter `description:`, exact 4 `list` lines, zero backticked `` `scripts/...` ``, and `apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv` counts).
- [ ] 3.4 Re-derive next-free ADR ordinal from `origin/main` (`ADR-353` provisional), author `knowledge-base/engineering/architecture/decisions/ADR-353-worktree-root-resolution-and-physical-containment.md` (amending `ADR-099`, referencing `ADR-173`, Git 2.56.1 measurement scope, residuals), and add a cross-reference bullet in `knowledge-base/engineering/architecture/decisions/ADR-099-git-surface-topology.md`.

## Phase 4: Adversarial Test Matrix, Existing Suite Alignment & Verification

- [ ] 4.1 Align the 5 existing test suites for strict `.worktrees/` containment:
  - [ ] 4.1.1 `plugins/soleur/skills/git-worktree/test/orphan-reaper-honest-count.test.sh` (relocate fixtures inside `$LOCAL/.worktrees/` with per-case cleanup + `git worktree prune`; preserve `EXPECTED_ASSERTIONS=41`, Case 6, Case 7)
  - [ ] 4.1.2 `plugins/soleur/skills/git-worktree/test/lease-protects-active.test.sh` (relocate Scenarios 1, 2, 9/9b, 12/12b worktrees under `$BARE/.worktrees/`, `$BARE9/.worktrees/`, `$BARE12/.worktrees/`)
  - [ ] 4.1.3 `plugins/soleur/test/worktree-manager-cleanup-merged-no-worktree.test.sh` (relocate A3, A9, A13, A14, A15 under `$clone/.worktrees/` with `.worktrees` in fixture `.git/info/exclude`)
  - [ ] 4.1.4 `plugins/soleur/test/worktree-manager-cleanup-merged-run-ledger.test.sh` (relocate `mk_merged_wt` under `$dir/clone/.worktrees/` with `.worktrees` in fixture `.git/info/exclude`)
  - [ ] 4.1.5 `plugins/soleur/test/worktree-manager-safe-branch-sanitization.test.sh` (update Mutant M1 to also neuter `_validate_worktree_child_path`)
- [ ] 4.2 Expand `plugins/soleur/test/resolve-git-root.test.sh` (T-R1: `--separate-git-dir` ending & not ending `/.git`, bare linked worktree, pinned/unpinned linked worktrees, symlink canonicalization, CR/LF & failure cases, zero leaked vars, with `assert_fixture_dir` guards).
- [ ] 4.3 Expand `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh`:
  - [ ] 4.3.1 Strengthen Cases 9, 13, 18 with real create rc, combined output, absence of verification/lease failure markers, and `git worktree list --porcelain -z` registration
  - [ ] 4.3.2 Add Case 23 + full layout matrix (T-L1–T-L5 incl. Concierge masked-config pin skip, unpinned/pinned linked worktrees, `--separate-git-dir` ending/non-ending `/.git`, spaces/`[a*b]`/symlinked parent)
  - [ ] 4.3.3 Add full SEC-01 same-device outside-sentinel containment matrix (T-C1–T-C7 incl. live/dangling symlinks, trailing `/`, `PATH`-prepended `stat` bind-mount shim, `worktrees-evil`, post-init swap revalidation, two-candidate batch, symlinked `.gitignore`/`.env`/`.env.backup`, `switch` traversal, leading-`-` branch)
  - [ ] 4.3.4 Add degraded-discovery & ownership cases (T-D1–T-D2 incl. `--yes list` & hostile `verb=`, T-O1)
  - [ ] 4.3.5 Add automated mutation tests (T-M1: Case 23 deletion, suffix-strip restoration, unresolved fallback, containment bypasses, pre-mutation revalidation removal, `.gitignore` ownership regression) with verified byte-change landing
  - [ ] 4.3.6 Raise `MIN_ASSERTIONS` to exact `65 + added assertions` (contiguous with `_total` and `if (( _total < MIN_ASSERTIONS )); then`) and verify `PASS+FAIL == CASES` conservation
- [ ] 4.4 Run affected gates and ratchets:
  - [ ] 4.4.1 `bash plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh` and `bash plugins/soleur/test/resolve-git-root.test.sh`
  - [ ] 4.4.2 All 5 aligned suites + `worktree-manager-atomic-config.test.sh`, `worktree-manager-bare-sync.test.sh`, `worktree-manager-porcelain-sigpipe.test.sh`, `no-repo-fail-loud.test.sh`, `create-from-origin-main.test.sh`, `reap-archive-persistence.test.sh`
  - [ ] 4.4.3 `cd apps/web-platform && npx vitest run test/git-lock-marker-telemetry.test.ts` (telemetry mirror + directory-walking drift guard)
  - [ ] 4.4.4 `bun test plugins/soleur/test/components.test.ts plugins/soleur/test/codex-marketplace.test.ts`
  - [ ] 4.4.5 `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative --file <each modified .test.sh>` and `bash scripts/guard-vacuity-floor.test.sh`
  - [ ] 4.4.6 Verify zero production infrastructure files touched (`git diff --name-only origin/main`) and verify CI's required `test` check passes on the pushed head
