---
title: "Worktree root containment, masked-config bare misclassification, and real-verb mutation proofs"
date: 2026-12-23
category: security
domain: engineering
tags:
  - git-worktree
  - sec-01
  - containment
  - bare-repo
  - concierge-mask
  - mutation-testing
  - bash
related_issues:
  - "#14419"
  - "#14081"
  - "#7394"
  - "#5934"
related_prs:
  - "#14575"
  - "#14414"
related_adrs:
  - ADR-353
  - ADR-099
  - ADR-173
---

# Worktree Root Containment, Masked-Config Bare Misclassification, and Real-Verb Mutation Proofs

## Problem

Ad-hoc worktree root inference in `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` conflated the current checkout (`LOCAL_ROOT`) with the shared owner of `.worktrees/`, `.gitignore`, `.env*` copies, and `list` output (`SHARED_ROOT`), relied on `*/.git` suffix stripping (which fails on `--separate-git-dir` layouts), and lacked physical direct-child containment below the canonical repository root — enabling SEC-01 same-device out-of-repository recursive deletion via symlinked or mountpoint `.worktrees` / children.

## Root Cause & Key Technical Findings

1. **Git 2.56.1 `--separate-git-dir` porcelain ambiguity:** `git init --separate-git-dir "$T/decoy/.git" "$T/real"` emits `worktree $T/decoy` with `HEAD`+`branch` (no `bare` token) in `git worktree list --porcelain -z`, making porcelain alone indistinguishable from a normal clone at `$T/decoy`. A validated shared-config pin (`soleur.mainworktree`) verified under `env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT` is mandatory.
2. **Hosted Concierge `#5934` masked `.git/config` bare-trap (caught by Structural Enumeration review seat):** Executing `git -C "$common_phys" rev-parse --is-bare-repository` inside `<repo>/.git` when `.git/config` is masked to `/dev/null` returns `true`, and `git -C "$common_phys" worktree list --porcelain -z` emits `worktree <repo>/.git\0bare`. Evaluating the bare branch before the main-checkout branch misclassified hosted Concierge normal clones as `genuine-bare` rooted at `<repo>/.git`, placing `WORKTREE_DIR` at `<repo>/.git/.worktrees`.
3. **Git 2.56.1 self-healed poisoned `bare-in-.git` porcelain omission:** Inside a self-healed linked worktree (`extensions.worktreeConfig=true` in shared config + `core.bare=false` in `config.worktree`), CWD `git worktree list --porcelain -z` drops `bare` from the main record; re-querying `env -u GIT_* git -C "$common_phys" worktree list --porcelain -z` when shared config has `core.bare=true` recovers the true bare root without suffix stripping.
4. **Bash command-substitution trailing-LF truncation:** `$(_strip_trailing_slashes "$cand")` and `$(_canon_existing_dir ...)` silently strip trailing `\n` bytes, conflating `$W/$'foo\n'` with sibling `$W/foo`. In-place variable assignment (`_strip_trailing_slashes_to_var`) and sentinel capture (`&& printf x`, stripped via `${out%x}`) preserve exact bytes.
5. **Sourcing `session-state.sh` under `set -e` before root resolution:** `_session_state_init_dirs` runs `cd -P "$(git rev-parse --git-common-dir)"` on load; degraded git discovery silently aborted the script before `_resolve_worktree_roots` could emit `SOLEUR_WORKTREE_ROOT_UNRESOLVED`. Guarding `source "$_SS_LIB" || true` and verifying all 8 required functions via `declare -F` keeps degraded discovery fail-loud while ensuring a truncated library still falls back to fail-closed stubs.

## Solution

- Separated `LOCAL_ROOT` and `SHARED_ROOT` in one unified `_resolve_worktree_roots()` helper in `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` (evaluating main-checkout Branch C before bare Branch B, reading shared config files before probing `git -C "$common_phys"`, validating `soleur.mainworktree` pins on linked non-bare worktrees, and removing all three legacy `*/.git` strips).
- Enforced physical direct-child containment (`_validate_shared_worktree_dir` + `_validate_worktree_child_path`, rejecting live/dangling symlinks, mountpoints via `stat -c%m` + `stat -c%d`, trailing-LF truncation, and CR/LF in non-`orphan-reap` ops) before the first write and immediately before mutation across all 7 mutation sites + `switch_worktree` + `ensure_gitignore` + `list_worktrees`.
- Aligned `plugins/soleur/scripts/resolve-git-root.sh` self-contained and Bash 3.2-safe (CTO T1), mirrored all three path-free `SOLEUR_WORKTREE_*` markers with outcome-discriminated `WEDGE_RE` in `apps/web-platform/server/git-lock-marker-telemetry.ts` (CTO T2), documented the trust boundary in `ADR-353` (amending `ADR-099`, CTO T3) and `plugins/soleur/skills/git-worktree/SKILL.md`, and shipped a 141-assertion adversarial + real-verb mutation matrix (`MIN_ASSERTIONS=140`, zero slack) in `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh`.

## Session Errors

1. **Git 2.56.1 self-healed poisoned `bare-in-.git` porcelain dropped `bare` token (Cases 13 & 21 failed initially)**
   - **Recovery:** Added `-C "$common_phys"` bare porcelain `-z` fallback when shared config reports `core.bare=true` and CWD porcelain lacks a `bare` record.
   - **Prevention:** Always probe `git worktree list --porcelain -z` from both CWD and `-C "$common_phys"` when testing `extensions.worktreeConfig=true` + per-worktree `core.bare=false` fixtures (pinned by Cases 13 & 21 and recorded in ADR-353).
2. **Unconditional CR/LF rejection in `_canon_existing_dir` broke `orphan-reaper-honest-count.test.sh` Case 7 (`$'evil\nworktree wedge: forged'`)**
   - **Recovery:** Added optional `allow_crlf` parameter used strictly for `orphan-reap` child canonicalization after `S_phys` and `W_phys` are verified CR/LF-free, paired with `&& printf x` sentinel capture.
   - **Prevention:** Re-run every sibling suite touching a shared validation primitive before expanding new cases, and distinguish root-path CR/LF bans from untrusted orphan basename cleanup.
3. **Hosted Concierge `#5934` masked `.git/config` misclassified as `genuine-bare` rooted at `<repo>/.git` (review P1)**
   - **Recovery:** Evaluated Branch C (`IS_IN_WORKTREE && wt_gitdir == common_dir`) before Branch B, computed `common_is_bare` from shared config files first (skipping `git -C "$common_phys" rev-parse --is-bare-repository` on `*/.git` and masked configs) in both `worktree-manager.sh` and `resolve-git-root.sh`, and strengthened Case 24 + `resolve-git-root.test.sh` Test 16 to drive actual `create` and linked-worktree checks.
   - **Prevention:** Never let a masked-config test pass solely by calling a helper that short-circuits on a mismatched mode; assert the resolved root, kind, `IS_BARE`, and an end-to-end `create` landing path.
4. **`source "$_SS_LIB"` aborted silently under `set -e` on degraded `--git-common-dir` (Case 35 `T-D1`)**
   - **Recovery:** Guarded `source "$_SS_LIB" || true` and verified all 8 required functions via `declare -F` before printing `SOLEUR_WORKTREE_LEASE_LIB_OK`, falling into fail-closed stubs if incomplete.
   - **Prevention:** Test fault-injected `git` binaries from the CLI entry point (not only sourced functions) so top-level library initialization cannot silently preempt fail-closed diagnostics.
5. **Command-substitution trailing-LF truncation in `_strip_trailing_slashes` / `_canon_existing_dir` and missing `creatable` CR/LF guard (review P2)**
   - **Recovery:** Replaced `$()` slash-stripping with in-place `_strip_trailing_slashes_to_var`, captured `_canon_existing_dir` with trailing `x` sentinel, and rejected CR/LF upfront in `_validate_worktree_child_path` for all non-`orphan-reap` ops.
   - **Prevention:** Never capture arbitrary filesystem paths through bare `$(...)` in Bash when trailing newlines are possible; use in-place variable output or trailing-sentinel stripping (`&& printf x; v="${v%x}"`).
6. **Tautological mutation probes (M3/M5) and vacuous negative fixtures (Case 35 `crlf`/`relative`, Case 29 `z-dangling`) (review P1/P2)**
   - **Recovery:** Rewrote M2–M5 with isolated fixtures driving real CLI/function verbs (`create`, `cleanup_orphan_worktree_dirs`, `verify_worktree_created`), created real existing `\r`-dir and `.git` targets in Case 35, and isolated `z-dangling` in Case 29.
   - **Prevention:** Every mutation test must drive the real public verb on an isolated fixture (never invoke the same stubbed helper directly), and every negative input fixture must satisfy all unrelated preconditions (e.g., directory exists) so only the tested predicate rejects it.
7. **Test-harness `SCRIPT_DIR` overwrite by sourced SUT + 10-minute recent-commit window in Case 31 + 1-arg `verify_worktree_created` calls (one-off)**
   - **Recovery:** Saved `TEST_SUITE_FILE` before sourcing `$SCRIPT`, backdated Case 31's fixture commit, and passed all 3 arguments to `verify_worktree_created`.
   - **Prevention:** Capture test-harness path variables under distinct names (`TEST_SUITE_FILE`) before sourcing any script under test.

## Prevention & Verification

- **No new `AGENTS.rules.md` rule needed:** Every class above is already enforced mechanically by the expanded 141-assertion `worktree-manager-bare-in-dotgit-layout.test.sh` (with exact zero-slack `MIN_ASSERTIONS=140` + M1–M7 real-verb mutations), `resolve-git-root.test.sh` (33 assertions incl. Test 16 masked config), `git-lock-marker-telemetry.test.ts` (35 tests incl. drift guard), and `ADR-353`.
- **Verified green across:** all 13 bash worktree suites, `git-lock-marker-telemetry.test.ts`, `plugin-root-anchoring.test.ts`, `components.test.ts` + `codex-marketplace.test.ts` (1672/1672), `guard-vacuity-floor.test.sh` (32/32), and `fixture-scan.py` (0 new sites).
