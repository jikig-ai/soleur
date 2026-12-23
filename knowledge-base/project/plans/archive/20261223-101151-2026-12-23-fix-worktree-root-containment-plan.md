---
title: "fix(git-worktree): contain worktree root resolution and recursive cleanup across Git layouts"
type: fix
priority: p1-high
domain: engineering
lane: cross-domain
date: 2026-12-23
slug: fix-worktree-root-containment
branch: feat-one-shot-14419-worktree-root-containment
issue: 14419
closes: 14419
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix(git-worktree): contain worktree root resolution and recursive cleanup across Git layouts

Closes #14419
Ref #14081 (non-destructive tooling repair only — zero production infrastructure edits; never `Closes #14081`)
Ref #14414 (revert vehicle that rejected `5dd8c2ca882b8ee7a7a0da6e4f59e7e23c3629dc` in `e99f77feb71dcc22489c40921b0081fa6bb8dd0a`)
Ref #13943 (related `SOLEUR-GUARD-MAINRESET` cleanup prior art — explicitly out of scope here, not a duplicate)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-23
**Sections enhanced:** Research Insights, Technical Approach (Components 1–8), Risks & Mitigations (Precedent-Diff), Guard Contract (Guards 1–4), Scope Check, Domain Review, Acceptance Criteria, Test Scenarios
**Research & review agents used:** Repo Research Analyst, Learnings Researcher, Minimality & C4 Researcher, CTO Technical Rulings (`soleur:engineering:cto`), CPO Plan Sign-Off (`soleur:product:cpo`), SpecFlow Analyzer (`soleur:product:spec-flow-analyzer`), Security & Verify-the-Negative Reviewer, Architecture & Test-Design Reviewer

### Key Improvements
1. **Closed 10+ pre-implementation bash/security traps before coding:** added the hosted Concierge `#5934` masked-config & unwritable-dir carveout in `_pin_shared_mainworktree`; removed eager init-time root derivation (`:241-271`) and all 3 legacy `*/.git` strips (`:244-245`, `:267-268`, `:805-806`); guarded `verify_worktree_created:1230` (`git worktree repair`) alongside all 4 removal fallbacks; upgraded `cleanup_merged_worktrees:3722,:3750` to `--porcelain -z` with explicit rc capture; fixed empty-parent `/repo` bug in `_is_mountpoint_node` (`${parent:-/}`), unmatched-glob / stray-file handling in non-`nullglob` loops, `env -u GIT_*` isolation in `_validate_mainworktree_pin`, `--` option-injection guards, and `resolve-git-root.sh` bare-linked-worktree + `set -e`-safe sentinel parsing.
2. **Resolved every existing-suite compatibility pin up front:** identified all 5 existing test suites impacted by strict direct-child containment (`orphan-reaper-honest-count.test.sh`, `lease-protects-active.test.sh`, `worktree-manager-cleanup-merged-no-worktree.test.sh`, `worktree-manager-cleanup-merged-run-ledger.test.sh`, and `worktree-manager-safe-branch-sanitization.test.sh` Mutant M1), plus Case 19 (`branch=` vocabulary), Case 22 (`_selfheal_bare_worktree_override` AST pins), Test 25/26 (`ensure_git_root_absolute`/`verify_worktree_created`), `reap-archive-persistence.test.sh:717`, `guard-vacuity-floor.test.sh` literal-contiguity, `fixture-scan.py` `assert_fixture_dir`, `git-lock-marker-telemetry.test.ts` `SENTINEL_RE` quote form (`echo "` / `printf '`), and `SKILL.md` ratchets.
3. **Locked binding rulings and CPO sign-off conditions:** CTO ruled on `resolve-git-root.sh` (Item T1 Option B), telemetry marker set & `WEDGE_RE` severity (Item T2 Option A), and standalone provisional `ADR-353` amending `ADR-099` (Item T3 Option A); CPO approved with conditions C1–C3 (path-free stdout remedies, `EnterWorktree`/upgrade recovery guidance, explicit no-mutation confirmation), all folded into Components 3, 4, and 8.

### New Considerations Discovered
- `plugins/soleur/test/worktree-manager-safe-branch-sanitization.test.sh` Mutant M1 neuters `_safe_worktree_name` to prove `ci/rule-metrics` nests; with `_validate_worktree_child_path` blocking `base != */*`, M1 must also neuter `_validate_worktree_child_path` to remain a valid reproduction mutant.
- `cleanup_merged_run` must invoke `cleanup_merged_worktrees` bare (not in an `if`/`||` list, which disarms `set -e` inside the body) followed by `local _cm_rc=$?; (( _cm_rc == 0 )) || return "$_cm_rc"`.
- Depth >= 2 same-device nested bind mounts inside a worktree directory (e.g., Supabase container bind mounts) are explicitly documented as a residual outside root/ancestor/candidate containment (cross-device depth >= 2 remains bounded by `rm -rf --one-file-system`).

## Overview

Replace ad-hoc root inference in `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` with one unified, fail-closed worktree-root resolver producing separate `LOCAL_ROOT` and `SHARED_ROOT` values, backed by a validated `soleur.mainworktree` shared-config pin when Git cannot unambiguously identify the main checkout (such as linked non-bare worktrees and `--separate-git-dir` layouts). Enforce physical direct-child containment (`S_phys`, `W_phys == S_phys/.worktrees`, zero symlink or mountpoint components at or below `S_phys`, revalidated immediately before every mutation) across every create, `.env` copy, verification repair/cleanup fallback, interactive cleanup, orphan reap, and merged-worktree reap. Fail closed with `SOLEUR_WORKTREE_ROOT_UNRESOLVED` before the first write on degraded/unresolved discovery while permitting only approved read-only verbs (`list`/`ls`, empty-command list, `help`, `space-report`, including global-flag-prefixed invocations) in marked degraded mode. Align `.gitignore` and `list_worktrees` ownership onto `SHARED_ROOT`, harden `plugins/soleur/scripts/resolve-git-root.sh` without breaking its 9 non-recursive-delete callers or Codex `soleur-hooks` allowlist, mirror the three new path-free telemetry markers in `apps/web-platform/server/git-lock-marker-telemetry.ts`, align `plugins/soleur/skills/git-worktree/SKILL.md`, record the architectural trust boundary in provisional `ADR-353` (amending `ADR-099`), and ship the full adversarial layout + same-device outside-sentinel + mutation test matrix.

## Stack Skills

- soleur:typescript-node (applies to `apps/web-platform/server/git-lock-marker-telemetry.ts` and `apps/web-platform/test/git-lock-marker-telemetry.test.ts` telemetry mirror edits)
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — note: this PR touches no React/Next.js UI components; only pure TS server telemetry regex/tests in `apps/web-platform/server/` and `apps/web-platform/test/`)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs verified live via `gh issue view` / `gh pr view`:**
  - `#14419` is `OPEN` (`priority/p1-high`, `domain/engineering`, `type/security`, zero closing PRs).
  - `#13943` is `OPEN` (`priority/p2-medium`, `deferred-scope-out`) — covers `cleanup_merged_worktrees`'s `SOLEUR-GUARD-MAINRESET` non-bare checkout of `main` inside a linked feature worktree; explicitly related prior art, not a duplicate, and kept out of scope (`Ref #13943`).
  - `#14414` is an `OPEN` draft PR (`feat-one-shot-14081-web1-immutable-replacement`) which reverted `5dd8c2ca882b8ee7a7a0da6e4f59e7e23c3629dc` in commit `e99f77feb71dcc22489c40921b0081fa6bb8dd0a` (`Ref #14419`).
  - `#14081` is `OPEN` (production TLS / webhook loopback infra issue — strictly `Ref #14081` only; zero production infrastructure changes in this PR).
- **Collision pre-check (`collision-precheck.sh 14419`):** returned PR `#14575` (this branch's own empty draft PR `feat-one-shot-14419-worktree-root-containment`) and PR `#14414` (the web-1 replacement plan PR citing `Ref #14419` in its revert commit, not an implementation of `#14419`). No duplicate implementation PR exists.
- **Cited commits verified in git history:** `5dd8c2ca882b8ee7a7a0da6e4f59e7e23c3629dc` (10-line `WORKTREE_DIR` override + 34-line Case 23) and `e99f77feb71dcc22489c40921b0081fa6bb8dd0a` (clean revert + CTO rulings in `decision-challenges.md` and `research-insights.md`) are both reachable in git history; neither is on `origin/main`.
- **Live Git 2.56.1 measurements (empirical probes on this host):**
  - On `git init --separate-git-dir "$T/decoy/.git" "$T/real-checkout"`, from a linked worktree `$T/real-checkout/.worktrees/wt1`, `git worktree list --porcelain -z` emits `worktree $T/decoy` with `HEAD <sha>` + `branch refs/heads/main` (NO `bare` marker) — indistinguishable from a normal clone whose `.git` dir is `$T/decoy/.git`. Proves why porcelain-only resolution and `*/.git` suffix stripping are unsafe and why the validated `soleur.mainworktree` shared-config pin is mandatory.
  - On `git init --separate-git-dir "$T/admin-dir" "$T/sep-main"` (not ending in `/.git`), porcelain `-z` emits `worktree $T/admin-dir` (the admin dir, not `sep-main`).
  - On `bare-in-.git` (`$T/bdot/.git` with `core.bare=true`), from root, healthy linked worktree, and poisoned linked worktree, `git worktree list --porcelain -z` emits `worktree $T/bdot` + `bare` (already the root above `.git`).
  - On genuine bare (`$T/gen-bare.git` with `core.bare=true`), from both root and linked worktree, porcelain `-z` emits `worktree $T/gen-bare.git` + `bare`.
  - On `bare-in-.git` flipped to `core.bare=false` (Case 23 shape), porcelain `-z` emits `worktree $T/bare-dotgit` + `HEAD <sha>` + `branch refs/heads/main` (NO `bare` marker).
- **Cited files verified on branch HEAD:**
  - `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` (4,948 lines)
  - `plugins/soleur/scripts/resolve-git-root.sh` (55 lines; `plugins/soleur/skills/git-worktree/SKILL.md:35` falsely claims `worktree-manager.sh` sources it)
  - `plugins/soleur/skills/git-worktree/SKILL.md` (540 lines)
  - `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh` (808 lines; 65 pre-floor / 66 total assertions passing)
  - `plugins/soleur/test/resolve-git-root.test.sh` (149 lines)
  - `apps/web-platform/server/git-lock-marker-telemetry.ts` (507 lines) & `apps/web-platform/test/git-lock-marker-telemetry.test.ts` (489 lines)
- **ADR corpus verified on `origin/main`:** `ADR-099`, `ADR-173`, `ADR-009`, `ADR-081`, `ADR-178`, `ADR-179`, `ADR-180`, `ADR-193`, `ADR-230`, `ADR-250`, `ADR-258`, `ADR-262`, `ADR-277`, `ADR-352` (latest ordinal on `origin/main` → provisional `ADR-353`).

### Property List (Phase 0.6b)

- **P1 — Unambiguous root separation:** Every invocation resolves `LOCAL_ROOT` (current checkout/worktree context, preserving local `GIT_ROOT` and ADR-173 `IS_BARE`/config polarity) independently from `SHARED_ROOT` (the single validated owner of `WORKTREE_DIR`, `.gitignore`, `.env*` source, and main-root list output), using Git queries plus a validated `soleur.mainworktree` shared-config pin when Git cannot identify the main checkout — never admin-dir suffix stripping or unvalidated porcelain guessing.
- **P2 — Physical direct-child containment (SEC-01):** Before every create, `.env` copy, verification repair/cleanup fallback, interactive cleanup, orphan reap, and merged-worktree reap, `SHARED_ROOT` is canonicalized to `S_phys`, `WORKTREE_DIR` must resolve physically to `S_phys/.worktrees` with zero symlink or mountpoint components at or below `S_phys`, and every target candidate's physical parent must equal `W_phys` and its physical path must equal `W_phys/<basename>` (revalidated immediately before each mutation), preserving same-device outside sentinels in every adversarial negative fixture.
- **P3 — Fail-closed degraded discovery:** Empty, failed, malformed, relative, CR/LF-containing, non-directory, failed/skipped-self-heal, or unpinned non-bare linked-worktree discovery yields `SHARED_ROOT` = `UNRESOLVED`; every mutating verb refuses nonzero before its first write emitting `SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=<r> verb=<v> mode=refused` plus a separate path-free stdout remedy line and detailed stderr; only `list`/`ls`, empty-command list, `help`, and `space-report` (with or without leading global flags) may continue in marked degraded mode (`mode=degraded`) without enumerating a fallback root or claiming a Main repository.
- **P4 — Correct ownership of `.gitignore` and `list` output:** `ensure_gitignore` updates only a validated direct-child regular non-symlink `.gitignore` under `SHARED_ROOT` (leaving any linked worktree's `.gitignore` byte-identical, and skipping with `SOLEUR_WORKTREE_GITIGNORE_SKIPPED` on a genuine bare admin dir); `list_worktrees` enumerates and labels `SHARED_ROOT` (querying its branch via `git -C "$SHARED_ROOT"`) and prints `LOCAL_ROOT` separately as `Current worktree:` when different.
- **P5 — Telemetry & helper alignment without caller regression:** All new `SOLEUR_WORKTREE_*` markers are path-free, `branch=`-free, emitted via `echo "` / `printf '`, and registered in `apps/web-platform/server/git-lock-marker-telemetry.ts` (`MARKER_RE` + outcome-discriminated `WEDGE_RE`); `plugins/soleur/scripts/resolve-git-root.sh` is hardened self-contained (Bash 3.2, Codex `soleur-hooks` allowlist preserved) while keeping its 9 callers green; `plugins/soleur/skills/git-worktree/SKILL.md` reflects actual sourcing, `soleur.mainworktree` pinning, upgrade/`EnterWorktree` recovery, containment, and degraded-mode contracts.
- **P6 — Non-vacuous adversarial & mutation verification:** Real create rc/output/porcelain-`-z` registration assertions, an exact anti-vacuity assertion floor with zero slack (`scripts/guard-vacuity-floor.test.sh` contiguous format), same-device outside sentinels across every destructive negative fixture, full layout/containment matrix, and mutation testing of Case 23 deletion and every new containment/resolver guard.

### Cut List (Phase 0.6b)

- **Sourcing `scripts/lib/repo-write-boundary.sh` or `scripts/lib/scratch-root.sh` → P2:** cut; both live outside `plugins/soleur/` (violates ADR-178) and lack same-device bind-mount / direct-child containment helpers.
- **Pulling `plugins/soleur/scripts/lib/tmp-classify.sh` to top-level load → P2:** cut; heavy lazy module loaded only by `cleanup_stale_sandbox_tmp` and lacks `stat -c%m` same-device bind-mount detection.
- **Sourcing `plugins/soleur/scripts/resolve-git-root.sh` from `worktree-manager.sh` → P1:** cut; `resolve-git-root.sh` must remain Bash 3.2-safe and permissive for its 9 callers (CTO Item T1), whereas `worktree-manager.sh` requires strict fail-closed `LOCAL_ROOT`/`SHARED_ROOT` separation. Fix the false claim in `plugins/soleur/skills/git-worktree/SKILL.md:35` instead.
- **Adding a separate new `.test.sh` file requiring `scripts/suite-durations.tsv` / `scripts/suite-shard-legs.tsv` churn → P6:** cut; `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh` is already an always-on suite (`scripts/lib/test-affected-paths.sh:346`) explicitly named by the 2026-12-19 CTO ruling. Keeping the matrix inside `worktree-manager-bare-in-dotgit-layout.test.sh` + `resolve-git-root.test.sh` avoids adding a 4th subsystem root (`scripts/`).
- **Modifying `SOLEUR-GUARD-MAINRESET` (`cleanup_merged_worktrees` lines 4149–4223) → none of P1–P6:** cut; tracked separately in `#13943` and pinned by Mutant M3 in `plugins/soleur/test/worktree-manager-cleanup-merged-no-worktree.test.sh:104-115`.

### Research Reconciliation — Spec vs. Codebase

| Claim (Issue #14419 / `git-worktree/SKILL.md`) | Codebase Reality | Plan Response |
|---|---|---|
| `plugins/soleur/skills/git-worktree/SKILL.md:35` claims `worktree-manager.sh` sources `plugins/soleur/scripts/resolve-git-root.sh` | `worktree-manager.sh:216-287` inlines its own detection and never sources `resolve-git-root.sh` | Keep `worktree-manager.sh`'s strict resolver self-contained; harden `resolve-git-root.sh` separately per CTO Item T1; correct `SKILL.md:35`. |
| Issue #14419 estimate: `250 lines / 4 files (planning estimate; re-measure before implementation)` | Real blast radius is 14 files across 3 subsystem roots: telemetry mirror (`git-lock-marker-telemetry.ts`/`.test.ts`), ADR-353/ADR-099 (`plan/SKILL.md` §2.10), `resolve-git-root.sh`/`.test.sh`, and aligning 5 existing test suites impacted by strict direct-child containment (`orphan-reaper-honest-count.test.sh`, `lease-protects-active.test.sh`, `worktree-manager-cleanup-merged-no-worktree.test.sh`, `worktree-manager-cleanup-merged-run-ledger.test.sh`, `worktree-manager-safe-branch-sanitization.test.sh`). | Re-measured honestly in `## Scope Check` (`### Split Assessment`); single atomic PR required so containment, telemetry mirror, and existing-suite alignment land together with green CI. |
| CTO 2026-12-19 ruling noted pre-floor total `69` (from `5dd8c2c` which added 4 assertions over `65`) | After `e99f77f` reverted `5dd8c2c`, `worktree-manager-bare-in-dotgit-layout.test.sh` currently runs `65` pre-floor (`66` total including floor check, `MIN_ASSERTIONS=65`). | Raise `MIN_ASSERTIONS` to exact `65 + added_assertions` (zero slack) in `scripts/guard-vacuity-floor.test.sh`-contiguous format and assert `PASS+FAIL == CASES` conservation. |

## Problem Statement / Motivation

1. **Nested worktree creation & wrong-checkout dirtying:** When `worktree-manager.sh create` runs from inside a clean linked worktree whose common dir reports `--is-bare-repository = false`, root inference falls back to local `--show-toplevel`, placing `WORKTREE_DIR` at `<linked-worktree>/.worktrees`, dirtying the linked worktree's `.gitignore`, and misreporting the linked worktree as `Main repository:` in `list`.
2. **Confirmed SEC-01 out-of-repository recursive deletion:** Pre-existing destructive paths (`verify_worktree_created` repair/`rm -rf` fallbacks, `cleanup_orphan_worktree_dirs` `rm -rf`, `cleanup_worktrees` / `cleanup_merged_worktrees` `git worktree remove --force`) lack physical direct-child containment below a canonical approved repository root. A symlinked or mountpoint `.worktrees` directory, symlinked ancestor below the root, or corrupted/overridden `WORKTREE_DIR` allows recursive cleanup to delete arbitrary same-device directories outside the repository (`outside_sentinel=deleted` proven across parent-main, head-main, and head-linked).
3. **Ambiguous Git layouts (`--separate-git-dir` on Git 2.56.1):** Stripping `*/.git` or trusting `git worktree list --porcelain` alone fails on `--separate-git-dir`: when the admin dir is `/path/decoy/.git`, Git 2.56.1 reports `worktree /path/decoy` (not the real checkout) with no `bare` marker; when the admin dir is `/path/admin-dir`, suffix stripping targets the admin dir itself.
4. **Silent degraded discovery & unverified test claims:** Empty/failed Git queries or failed self-heal silently retained `$GIT_ROOT/.worktrees` or fell back to `$PWD`; `create` tests discarded exit codes and output, and assertion floors carried slack.

## Proposed Solution & Technical Approach

### Architecture — Two-Root Model & Trust Boundary

Separate repository root state into two explicit concepts in `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh`:

1. **`LOCAL_ROOT` (and preserved `GIT_ROOT`, `IS_BARE`, `IS_IN_WORKTREE`):**
   - Represents the current checkout / working tree context.
   - On non-bare checkouts (main or linked): `LOCAL_ROOT` = canonical `show-toplevel`, `GIT_ROOT="$LOCAL_ROOT"`, `IS_BARE=false`.
   - On bare layouts (genuine bare or bare-in-`.git`, from root or linked worktree): `IS_BARE=true` (upgrade-only post-heal — never downgraded to `false`), `GIT_ROOT="$SHARED_ROOT"` (preserving `ensure_bare_config`, `sync_bare_files`, and Case 21), and `LOCAL_ROOT` = canonical `show-toplevel` when inside a linked worktree else `"$SHARED_ROOT"`.
   - `ensure_bare_config`, `seed_worktree_bare_false`, `_selfheal_bare_worktree_override`, `reap_archive_persist`, `sync_bare_files`, and `SOLEUR-GUARD-MAINRESET` preserve their existing `GIT_ROOT`/`IS_BARE` and ADR-173 config polarity unchanged.
2. **`SHARED_ROOT` (plus `SHARED_ROOT_STATE ∈ {resolved, unresolved}`, `SHARED_ROOT_KIND ∈ {main-checkout, bare-in-dotgit, genuine-bare, unresolved}`, `SHARED_ROOT_REASON`, `WORKTREE_DIR`, `WORKTREE_DIR_PHYS`):**
   - Sole owner of `WORKTREE_DIR` (`"$SHARED_ROOT/.worktrees"` when resolved; `""` when unresolved), `ensure_gitignore`, `copy_env_files` source `.env*` lookup, and `list_worktrees` main/bare root display.
   - Computed once by unified `_resolve_worktree_roots()` after `_selfheal_bare_worktree_override` (with eager `:241-271` derivation, all three `*/.git` strips at `:244-245`, `:267-268`, `:805-806`, and init-time `ensure_git_root_absolute` call removed).

### Detailed Component Design

#### Component 1: Canonicalization & Validation Primitives (`worktree-manager.sh`)

- `_strip_trailing_slashes <path>`: collapses trailing `/` characters while preserving a single `/` (so `///` collapses to `/` and is rejected, and `/tmp/sym/` becomes `/tmp/sym` before `[[ -L ]]`).
- `_path_has_crlf <path>`: returns 0 if `<path>` contains `$'\n'` or `$'\r'`. Enforced on all Git-resolved roots (`LOCAL_ROOT`, `SHARED_ROOT`, `common_dir`, `wt_gitdir`, porcelain paths, pin values), NOT on arbitrary orphan child basenames inside an already-validated `W_phys` (preserving `orphan-reaper-honest-count.test.sh` Case 7).
- `_canon_existing_dir <path>`: verifies non-empty, absolute (`/*`), existing directory (`-d`), resolves physical path inside a subshell `( CDPATH="" cd -P -- "$p" 2>/dev/null && pwd -P && printf x )` (falling back to `( realpath -e -- "$p" 2>/dev/null && printf x )` when `cd` fails on a `chmod 000` dir lacking `+x`, never `realpath -m`), strips `${out%$'\nx'}` for exact byte preservation, verifies non-empty, absolute (`/*`), and not `/`.
- `_is_mountpoint_node <path>`: strips trailing slashes (`clean`), rejects `[[ -L "$clean" ]]` first, ensures canonical target (`rp` via `( realpath -e -- "$clean" 2>/dev/null && printf x )` stripped of `$'\nx'`, failing closed if empty), computes `local parent="${rp%/*}"; parent="${parent:-/}"` (handles top-level `/repo` in containers!), then checks BOTH (1) `stat -c%m -- "$rp"` (with `printf x` sentinel) == `"$rp"` (catches same-device bind mounts AND cross-device mounts), AND (2) `stat -c%d -- "$rp"` != `stat -c%d -- "$parent"` (cross-device defense-in-depth). Fails closed (returns 0 = unsafe/mountpoint) if `stat` fails on an existing path.
- `_has_symlink_or_mountpoint_under <base_phys> <rel_path>`: walks every relative path component strictly below already-canonicalized `$base_phys` (canonicalizing ancestors above `$base_phys` so symlinked `/tmp` works), rejecting empty segments, `.` / `..`, `[[ -L "$cur" ]]`, and (when `-e "$cur"`) `_is_mountpoint_node "$cur"`.

#### Component 2: Unified Resolver `_resolve_worktree_roots()` (`worktree-manager.sh`)

Captures rc AND stdout separately for every Git query (never swallowing rc via unguarded `|| true` before classification, and never stripping NUL bytes):
1. `local_toplevel` (`git rev-parse --show-toplevel`, when `IS_IN_WORKTREE == true`)
2. `wt_gitdir` (`git rev-parse --absolute-git-dir`)
3. `common_dir` (`git rev-parse --path-format=absolute --git-common-dir` — any non-zero rc, empty, relative, CR/LF, or non-directory -> `UNRESOLVED` with closed reason enum: `gitdir-query-failed`, `commondir-query-failed`, `toplevel-query-failed`, `porcelain-query-failed`, `porcelain-empty`, `path-invalid`, `bare-porcelain-mismatch`, `selfheal-failed`, `selfheal-skipped`, `mainworktree-unpinned`, `mainworktree-pin-invalid`, `inside-git-dir`)
4. `porcelain_z`: stream `git worktree list --porcelain -z 2>/dev/null` via `exec {pfd}< <(...); pid=$!; while IFS= read -r -d '' rec <&"$pfd" || [[ -n "$rec" ]]; do ...; done; exec {pfd}<&-; wait "$pid" || _porcelain_rc=$?`. Extract each record's `worktree <path>` and whether it carries a standalone `bare` line. Any non-zero `_porcelain_rc`, zero `worktree ` records, or CR/LF/relative/non-directory path in the matched record -> `UNRESOLVED`.

Resolution branches (strictly ordered; NO `*/.git` suffix stripping, NO `$PWD` fallback, NO `$GIT_ROOT/.worktrees` retention on failure):
- **Branch A — Degraded/failed self-heal (`_SELFHEAL_DEGRADED == true`):** `SHARED_ROOT_STATE=unresolved`, `SHARED_ROOT_REASON="${_SELFHEAL_REASON:-selfheal-failed}"`, `SHARED_ROOT=""`, `WORKTREE_DIR=""`.
- **Branch B — Bare repository (genuine bare or bare-in-`.git`, from bare root or linked worktree of a bare repo):**
  - Condition: porcelain `-z` contains a `bare` record `B_raw`, AND `git -C "$common_dir_phys" rev-parse --is-bare-repository` returns `true` (rc 0) (or shared config `core.bare=true` per ADR-173).
  - Validate `B_raw`: non-empty, absolute, no CR/LF, existing dir -> canonicalize `B_phys`.
  - Cross-validate `B_phys` against `common_dir_phys`:
    - **Genuine bare:** `B_phys == common_dir_phys` -> `SHARED_ROOT_KIND=genuine-bare`.
    - **Bare-in-`.git`:** `common_dir_phys == "$B_phys/.git"` AND `[[ -d "$B_phys/.git" && ! -L "$B_phys/.git" ]]` -> `SHARED_ROOT_KIND=bare-in-dotgit`.
    - Anything else -> `UNRESOLVED` (`reason=bare-porcelain-mismatch`).
  - Set `IS_BARE=true` (upgrade-only), `SHARED_ROOT="$B_phys"`, `GIT_ROOT="$B_phys"`, `LOCAL_ROOT` = `local_toplevel_phys` (if in linked worktree) else `"$B_phys"`, `WORKTREE_DIR="$SHARED_ROOT/.worktrees"`.
- **Branch C — Non-bare main checkout (normal clone OR `--separate-git-dir` main checkout):**
  - Condition: `IS_IN_WORKTREE == true`, `wt_gitdir_phys == common_dir_phys`, `local_toplevel` valid -> `T_phys`.
  - Set `LOCAL_ROOT="$T_phys"`, `GIT_ROOT="$T_phys"`, `SHARED_ROOT="$T_phys"`, `SHARED_ROOT_KIND=main-checkout`, `WORKTREE_DIR="$SHARED_ROOT/.worktrees"` (never downgrading an already-true `IS_BARE`).
  - **Pin write policy (`_pin_shared_mainworktree` — create/feature ONLY):**
    1. Read-first: if `git config --file "$common_dir_phys/config" --get soleur.mainworktree` already equals `"$SHARED_ROOT"`, return 0 (zero writes).
    2. Masked-config & read-only carveout (Concierge `#5934` guard): if `_config_target_masked "$common_dir_phys/config"` OR `[[ ! -w "$common_dir_phys" || ( -e "$common_dir_phys/config" && ! -w "$common_dir_phys/config" ) ]]`, warn via `headless_or_stderr warn` and return 0 (never emits `SOLEUR_GIT_CONFIG_TARGET_MASKED` or `SOLEUR_GIT_LOCK_TEMP_WEDGED`, and never fails `create`/`feature`).
    3. Otherwise write `atomic_git_config "$common_dir_phys/config" soleur.mainworktree "$SHARED_ROOT"` (read-only verbs NEVER write the pin).
- **Branch D — Non-bare linked worktree (normal clone, `--separate-git-dir`, or `bare-in-.git` with `core.bare=false`):**
  - Condition: `IS_IN_WORKTREE == true`, `wt_gitdir_phys != common_dir_phys`, not bare.
  - Set `LOCAL_ROOT="$T_phys"`, `GIT_ROOT="$T_phys"`.
  - Read `pin_raw` from `$common_dir_phys/config` (`--get soleur.mainworktree`, capturing rc).
  - If absent/empty -> `SHARED_ROOT_STATE=unresolved`, `SHARED_ROOT_REASON=mainworktree-unpinned`, `SHARED_ROOT=""`, `WORKTREE_DIR=""`.
  - Validate `pin_raw` strictly (`_validate_mainworktree_pin "$pin_raw" "$common_dir_phys"`), running every `git -C "$P_phys"` probe under `env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE` so ambient git env vars cannot bypass validation:
    1. Non-empty, absolute (`/*`), no CR/LF, existing dir -> canonicalize `P_phys`.
    2. `env -u ... git -C "$P_phys" rev-parse --is-inside-work-tree` == `true` (rc 0).
    3. Canonical `env -u ... git -C "$P_phys" rev-parse --show-toplevel` == `P_phys`.
    4. Canonical `env -u ... git -C "$P_phys" rev-parse --absolute-git-dir` == `common_dir_phys` (proves `P_phys` is the MAIN checkout for THIS `common_dir`, rejecting linked worktrees, unrelated repos, and `--separate-git-dir` decoy dirs).
    5. `P_phys != LOCAL_ROOT`.
  - If valid -> `SHARED_ROOT="$P_phys"`, `SHARED_ROOT_KIND=main-checkout`, `SHARED_ROOT_STATE=resolved`, `WORKTREE_DIR="$SHARED_ROOT/.worktrees"`.
  - If invalid -> `SHARED_ROOT_STATE=unresolved`, `SHARED_ROOT_REASON=mainworktree-pin-invalid`, `SHARED_ROOT=""`, `WORKTREE_DIR=""`.
- **Branch E — Any other / malformed / failed Git state (including CWD inside `<normal>/.git`):** `SHARED_ROOT_STATE=unresolved`, `SHARED_ROOT_REASON=<closed-enum>`, `SHARED_ROOT=""`, `WORKTREE_DIR=""`.

#### Component 3: Global Flag-Aware Degraded-Mode Gate (`worktree-manager.sh`)

- `_extract_cli_verb "$@"`: scans positional args skipping `--yes`, `--update-local-main`, `--no-install` and returns the first remaining token (or `""` if none).
- Approved read-only degraded verbs: `list`, `ls`, `""` (mapped to `verb=list` in markers), `help`, `space-report`.
- Marker & CPO-aligned output format (`_emit_root_unresolved <verb> <mode>`):
  - `verb` sanitized via `_sanitize_marker_field` (`""` -> `list`).
  - Line 1 (stdout, pure path-free telemetry marker via `echo "` so `SENTINEL_RE` collects it): `echo "SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=$reason verb=$verb_safe mode=$mode"`
  - Line 2 (stdout, CPO-C1/C2 path-free harness-visible next step): e.g., for `mainworktree-unpinned`: `echo "Remedy: non-bare linked worktree has no pinned main checkout (common after upgrade or raw git worktree add / EnterWorktree); run 'git config soleur.mainworktree <abs-path-to-main-checkout>' or run worktree-manager create once from the main checkout."`
  - Detailed diagnostic on stderr.
- Init-time gate:
  - When `_SELFHEAL_FAILED == true`: approved read-only verbs continue in marked degraded mode; all other verbs (including sourced non-empty `$1` in Case 12/20) `exit 1`.
  - When `SHARED_ROOT_STATE != resolved` and `BASH_SOURCE[0] == $0`: approved read-only verbs emit `mode=degraded` and continue; every other verb emits `mode=refused` and `exit 1` before its first write.
- Function-entry guard `_require_resolved_shared_root <verb>` (returns 1, never `exit`): called at the entry of `create_worktree`, `create_for_feature`, `switch_worktree`, `copy_env_to_worktree`, `copy_env_files`, `ensure_gitignore`, `cleanup_worktrees`, `cleanup_merged_worktrees`, `cleanup_orphan_worktree_dirs`, `sync_bare_files` (note: `sync_bare_files` checks `_require_resolved_shared_root sync-bare` only, NOT `_validate_worktree_child_path` on `LOCAL_ROOT`, preserving `worktree-manager-bare-sync.test.sh` Test F11B), and `create_draft_pr`.

#### Component 4: Physical Direct-Child Containment Guard (`worktree-manager.sh`)

Closed `op=` vocabulary: `create`, `feature`, `copy-env`, `verify-repair`, `verify-cleanup`, `cleanup`, `orphan-reap`, `merged-reap`, `switch`, `list`, `ensure-gitignore`.
Closed containment `reason=` vocabulary: `root-unresolved`, `worktree-dir-mismatch`, `worktree-dir-symlink`, `worktree-dir-mountpoint`, `worktree-dir-not-dir`, `worktree-dir-canon-mismatch`, `candidate-outside-root`, `candidate-not-direct-child`, `candidate-symlink`, `candidate-mountpoint`, `candidate-not-dir`, `candidate-parent-mismatch`, `candidate-canon-mismatch`, `gitignore-not-regular-child`, `env-symlink-or-nonregular`, `switch-traversal`.

Single chokepoint pair (both `return 1` on violation after emitting path-free `echo "SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=$reason op=$op"` + CPO-C3 stdout confirmation `echo "No files were modified or deleted; keep .worktrees as a real directory inside the repository (not a symlink or mountpoint)."` + stderr detail):

1. `_validate_shared_worktree_dir <op>`:
   - Require `SHARED_ROOT_STATE == resolved`, non-empty `SHARED_ROOT`, non-empty `WORKTREE_DIR`, no CR/LF on `SHARED_ROOT`.
   - Re-canonicalize `SHARED_ROOT` to `S_phys`.
   - Strip trailing slashes from `WORKTREE_DIR` (`W_clean`). Require `W_clean == "$S_phys/.worktrees"`.
   - Reject `[[ -L "$W_clean" ]]` (catches both live AND dangling symlinks!).
   - If `[[ -e "$W_clean" ]]`: require `[[ -d "$W_clean" ]]`, `! _is_mountpoint_node "$W_clean"`, AND physical `_canon_existing_dir "$W_clean"` == `"$S_phys/.worktrees"`.
   - Sets `_VALIDATED_SHARED_PHYS="$S_phys"` and `_VALIDATED_WORKTREE_DIR_PHYS="$S_phys/.worktrees"`.

2. `_validate_worktree_child_path <op> <candidate_path> <mode:existing|creatable>`:
   - Calls `_validate_shared_worktree_dir "$op"` first (revalidating `S_phys` and `W_phys` immediately before mutation!).
   - Strip trailing slashes from `<candidate_path>` (`C_clean`). Reject if empty, equals `W_phys`, or not prefixed by `"$W_phys/"`.
   - Extract `base="${C_clean#"$W_phys"/}"`. Require direct child: non-empty, `base != "."`, `base != ".."`, `base != */*`.
   - Reject `[[ -L "$C_clean" ]]` (live or dangling symlink!).
   - If `mode == existing`:
     - Require `[[ -d "$C_clean" ]]`, `! _is_mountpoint_node "$C_clean"`.
     - Pure-bash parent `${C_clean%/*}` canonicalized via `_canon_existing_dir` must equal `W_phys`.
     - Candidate canonicalized via `_canon_existing_dir "$C_clean"` must equal `"$W_phys/$base"`.
   - If `mode == creatable`:
     - If `[[ -e "$C_clean" || -L "$C_clean" ]]`, validate as `existing`; if absent, verify `W_phys` passes `_validate_shared_worktree_dir`.
   - Sets `_VALIDATED_CHILD_PHYS="$W_phys/$base"`. Every downstream mutation uses `--` and operates EXCLUSIVELY on `$_VALIDATED_WORKTREE_DIR_PHYS` / `$_VALIDATED_CHILD_PHYS`.

**All 7 guarded mutation sites + `switch` (complete assembly with exact ordering & `--` guards):**
1. `create_worktree`: `_require_resolved_shared_root create || exit 1` -> validate non-empty branch arg AND reject leading `-` (`[[ "$branch_name" == -* ]]`) -> `_validate_worktree_child_path create "$worktree_path" creatable || exit 1` (BEFORE `if [[ -d ]]` re-entry, BEFORE `ensure_bare_config`, BEFORE `heal_stale_branch`!) -> re-entry arm on `$_VALIDATED_CHILD_PHYS` -> `ensure_bare_config` + `heal_stale_branch` -> REVALIDATE `_validate_worktree_child_path create "$worktree_path" creatable || exit 1` immediately before `mkdir -p -- "$_VALIDATED_WORKTREE_DIR_PHYS"`, `ensure_gitignore || exit 1`, `_pin_shared_mainworktree`, `git worktree add ... -- "$_VALIDATED_CHILD_PHYS"`, and `copy_env_files "$_VALIDATED_CHILD_PHYS" || exit 1`.
2. `create_for_feature`: identical top-of-function order (`op=feature`, reject leading `-`) + revalidation before `mkdir -p --`, `ensure_gitignore || exit 1`, `_pin_shared_mainworktree`, `git worktree add`, `spec_dir` creation (`_has_symlink_or_mountpoint_under "$_VALIDATED_CHILD_PHYS" "knowledge-base/project/specs/$safe_branch"`), and `copy_env_files "$_VALIDATED_CHILD_PHYS" || exit 1`.
3. `copy_env_files` & `copy_env_to_worktree`: `copy_env_to_worktree` uses physical `LOCAL_ROOT` for no-arg detection; `copy_env_files` validates `_require_resolved_shared_root copy-env || return 1` and `_validate_worktree_child_path copy-env "$worktree_path" existing || return 1`, loops `for f in "$_VALIDATED_SHARED_PHYS"/.env*` with `[[ -e "$f" || -L "$f" ]] || continue`, skips `basename == ".env.example"` BEFORE checking `[[ -L "$f" || ! -f "$f" ]]` / `_is_mountpoint_node`, checks `[[ -L "$dest" || -L "${dest}.backup" ]]` BEFORE `[[ -f "$dest" ]]` (prevents dangling-symlink `.env` exfiltration), rejects non-regular/mountpoint dest/backup, revalidates `_validate_worktree_child_path` immediately before `cp --`, and propagates `|| return 1` / `|| exit 1`.
4. `verify_worktree_created`: guard `:1230` (`git worktree repair`) with `_validate_worktree_child_path verify-repair "$worktree_path" existing` (executing `git worktree repair -- "$_VALIDATED_CHILD_PHYS"`), AND guard all 4 destructive fallback sites (`:1201, :1210, :1241, :1252`) with `_validate_worktree_child_path verify-cleanup "$worktree_path" existing` executing `git worktree remove --force -- "$_VALIDATED_CHILD_PHYS" 2>/dev/null || rm -rf --one-file-system -- "$_VALIDATED_CHILD_PHYS"` (preserving `SOLEUR_GIT_WORKTREE_VERIFY_FAILED` and Test 26's `reason=path-mismatch`).
5. `cleanup_worktrees`: `_require_resolved_shared_root cleanup || return 1` + `_validate_shared_worktree_dir cleanup || return 1` BEFORE `[[ ! -d ]]`; active-worktree skip compares physical `LOCAL_ROOT`; scan loop uses non-`nullglob` guard `[[ -e "$entry" || -L "$entry" ]] || continue`, checks `[[ -L "$entry" ]]` FIRST (refusing nonzero), ignores non-dir regular files (`[[ -d "$entry" ]] || continue`), calls `_validate_worktree_child_path cleanup "$entry" existing` BEFORE `-e "$entry/.git"`; revalidates immediately before `git worktree remove --force -- "$_VALIDATED_CHILD_PHYS"` and immediately before `rmdir -- "$_VALIDATED_WORKTREE_DIR_PHYS"`.
6. `cleanup_orphan_worktree_dirs`: `_require_resolved_shared_root orphan-reap || return 1` + `_validate_shared_worktree_dir orphan-reap || return 1` BEFORE `[[ ! -d ]]`; keep CWD-scoped `git worktree list --porcelain -z` (NO `-C "$SHARED_ROOT"`, preserving `orphan-reaper-honest-count.test.sh` Case 6!) via `exec {pfd}< <(...)` + `wait` into plain indexed array `registered_paths=()` (physical canonical paths; eliminates `[a*b]` assoc-array crash); scan `for entry in "$_VALIDATED_WORKTREE_DIR_PHYS"/*;` with `[[ -e "$entry" || -L "$entry" ]] || continue`, failing closed nonzero (`_containment_failed=1`) on any `-L` or containment violation and skipping non-dir regular files (`[[ -d "$entry" ]] || continue`); preserve `# SOLEUR-GUARD-DESCENDANT-START`/`END` markers and replace `compgen -G` with literal quoted `for _sub in "$_VALIDATED_CHILD_PHYS"/*/.git; do [[ -e "$_sub" || -L "$_sub" ]] && ...; done`; revalidate `_validate_worktree_child_path orphan-reap "$entry" existing` immediately before `rm -rf --one-file-system -- "$_VALIDATED_CHILD_PHYS"`; return 1 if `_containment_failed != 0`.
7. `cleanup_merged_worktrees` & `cleanup_merged_run`:
   - Preserve all perl-mutation anchors (`^cleanup_merged_worktrees() {`, `# SOLEUR-GUARD-LEASE-START`/`END`, `# SOLEUR-GUARD-MERGEEVIDENCE-START`/`END`, `# SOLEUR-GUARD-RUNLEDGER-START`/`END`, `    # Delete remote branch if it still exists`, `# SOLEUR-GUARD-MAINRESET-START`/`END`).
   - Call `_require_resolved_shared_root cleanup-merged || return 1` + `_validate_shared_worktree_dir merged-reap || return 1` at the VERY TOP (before `sweep_orphan_scratch_dirs` and `git fetch`).
   - Upgrade `:3722` and `:3750` `git worktree list` calls to `exec {pfd}< <(git worktree list --porcelain -z 2>/dev/null)` + `wait` rc check (fail closed nonzero if `git` fails or yields zero `worktree ` records).
   - Inside per-branch loop: active-worktree skip compares physical `LOCAL_ROOT == wt_phys`; refuse `[[ -L "$worktree_path" ]]` BEFORE `git -C "$worktree_path" log/status` (`:3901,:3942`) so symlinks are never followed; after `_merge_proven == yes` and BEFORE `# SOLEUR-GUARD-RUNLEDGER-START` (`_relocate_run_ledgers`), whenever `[[ -n "$worktree_path" ]]` (NOT gated on `-d`, catching dangling symlinks too!), validate `_validate_worktree_child_path merged-reap "$worktree_path" existing`; revalidate immediately before `git worktree remove -- "$_VALIDATED_CHILD_PHYS"` (`:4048,:4050`); on violation set `_containment_failed=1` and skip relocation/archiving/removal/branch-delete (`continue`).
   - Propagate nonzero rc from `_containment_failed` and `cleanup_orphan_worktree_dirs` at BOTH return sites (`:3735` empty-stale-branches early return AND `:4239` post-loop). Inside `cleanup_merged_run`, call `cleanup_merged_worktrees` bare (preserving `set -e` inside its body) followed immediately by `local _cm_rc=$?; (( _cm_rc == 0 )) || return "$_cm_rc"`. (`SOLEUR-GUARD-MAINRESET` stays untouched for `#13943`.)
- `switch_worktree`: requires `_require_resolved_shared_root switch || exit 1` + `_validate_shared_worktree_dir switch || exit 1`; direct-child validation for slug match; hardened `_has_symlink_or_mountpoint_under` + no-`..` containment for legacy-nested `ci/legacy` fallback; `cd -- "$_VALIDATED_CHILD_PHYS"`.

#### Component 5: `.gitignore` & `list_worktrees` Ownership (`worktree-manager.sh`)

- `ensure_gitignore()`: calls `_require_resolved_shared_root ensure-gitignore || return 1` and `_validate_shared_worktree_dir ensure-gitignore || return 1`. If `SHARED_ROOT_KIND == genuine-bare`: emit `echo "SOLEUR_WORKTREE_GITIGNORE_SKIPPED reason=genuine-bare-admin-dir"` and `return 0`. Otherwise target `ignore_file="$_VALIDATED_SHARED_PHYS/.gitignore"`; reject `[[ -L "$ignore_file" ]]`, non-regular existing file, or `_is_mountpoint_node "$ignore_file"` with `SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=gitignore-not-regular-child op=ensure-gitignore` (`return 1`); append `.worktrees` only if absent; leave linked worktree `.gitignore` byte-identical.
- `list_worktrees()`:
  - When `SHARED_ROOT_STATE != resolved`: print degraded-mode notice (no fallback enumeration, no `Main repository:` or `Bare root:` claim), print `Current worktree:` if `LOCAL_ROOT` is known, return 0.
  - When resolved: call `_validate_shared_worktree_dir list || return 1`; if `[[ -d "$_VALIDATED_WORKTREE_DIR_PHYS" ]]`, enumerate real non-symlink direct children (with non-`nullglob` guard `[[ -e "$entry" || -L "$entry" ]] || continue`, refusing `-L`, skipping non-dir files, using physical `LOCAL_ROOT` for `(current)` marker), else print `No worktrees found` WITHOUT early-returning so the shared-root and current-worktree blocks ALWAYS print:
    - Bare: `Bare root (no working tree):` + `  Path: $SHARED_ROOT`
    - Non-bare: `Main repository:` + `  Branch: $(git -C "$SHARED_ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")` + `  Path: $SHARED_ROOT`
    - When `LOCAL_ROOT` is non-empty and `LOCAL_ROOT != SHARED_ROOT`: print `Current worktree:` + `  Branch: $(git -C "$LOCAL_ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")` + `  Path: $LOCAL_ROOT`.

#### Component 6: `plugins/soleur/scripts/resolve-git-root.sh` Alignment (CTO Item T1 + SpecFlow C6/C7)

Self-contained (zero new sourced files, Bash 3.2-safe, zero `set` changes, unset ALL `_resolve_*` vars on every return path including `return 1`, preserve `"Error: Not inside a git repository." >&2` for Test 3):
1. Capture rc/stdout for `--is-bare-repository`, `--show-toplevel`, `--absolute-git-dir`, `--git-common-dir`; canonicalize via `( CDPATH="" cd -P -- ... 2>/dev/null && pwd -P )`; reject empty, CR/LF, failed rc, or non-dir with `return 1`.
2. Stream `git worktree list --porcelain -z` with caller-`set -e`-safe Bash 3.2 sentinel: `< <(_rc=0; git worktree list --porcelain -z 2>/dev/null || _rc=$?; printf '\0__SOLEUR_GIT_RC__=%d\0' "$_rc")`, requiring `_resolve_porcelain_rc == "0"` and accepting unborn bare repos with only `worktree <path>\0bare\0\0` (no `HEAD` line required, preserving Tests 2 & 10).
3. Bare root (`IS_BARE == true`): resolve `GIT_ROOT` and `GIT_COMMON_ROOT` from validated bare porcelain `-z` cross-checked against `common_dir_phys`.
4. Non-bare main checkout (`wt_gitdir_phys == common_dir_phys`, including `--separate-git-dir` main checkout): `GIT_ROOT = toplevel_phys`, `GIT_COMMON_ROOT = GIT_ROOT`.
5. Non-bare linked worktree (`wt_gitdir_phys != common_dir_phys`):
   - First check if `common_dir_phys` is bare (`git -C "$common_dir_phys" rev-parse --is-bare-repository` == `true`) -> resolve `GIT_COMMON_ROOT` via validated bare porcelain `-z` (keeping `GIT_ROOT = toplevel_phys`, `IS_BARE = false`).
   - Else check `soleur.mainworktree` in `$common_dir_phys/config`: if present, validate (`env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE git -C "$pin_phys" rev-parse ...`, `is-inside-work-tree == true`, canonical `--show-toplevel == pin_phys`, canonical `--absolute-git-dir == common_dir_phys`, `pin_phys != GIT_ROOT`) -> use `pin_phys` (if present and invalid -> `return 1`!).
   - Else (unpinned non-bare linked worktree): if `common_dir_phys == */.git` and parent is an existing dir -> `( CDPATH="" cd -P -- "${common_dir_phys%/.git}" && pwd -P )` (preserving Test 9 and raw `git worktree add` callers); if `common_dir_phys` does NOT end in `/.git` -> fail closed `return 1`.
6. Document non-recursive-delete scope in header comment.

#### Component 7: Telemetry Mirror (`apps/web-platform/server/git-lock-marker-telemetry.ts`) (CTO Item T2)

- Register in `MARKER_RE`: `SOLEUR_WORKTREE_ROOT_UNRESOLVED\b.*`, `SOLEUR_WORKTREE_CONTAINMENT_REFUSED\b.*`, `SOLEUR_WORKTREE_GITIGNORE_SKIPPED\b.*`.
- Register in `WEDGE_RE`: `SOLEUR_WORKTREE_ROOT_UNRESOLVED\b(?=[^\n]*\smode=refused(?:\s|$))` and `SOLEUR_WORKTREE_CONTAINMENT_REFUSED\b` (`mode=degraded` and `SOLEUR_WORKTREE_GITIGNORE_SKIPPED` stay mirrored-not-paged).
- Pin both `wedged: true` and `wedged: false` (including leading `[warn] `/`[error] ` prefix tolerance) in `apps/web-platform/test/git-lock-marker-telemetry.test.ts`.

#### Component 8: Documentation & Architecture Records

- `plugins/soleur/skills/git-worktree/SKILL.md`: fix line 35 false sourcing claim; document `LOCAL_ROOT`/`SHARED_ROOT`, `soleur.mainworktree` pinning + upgrade/`EnterWorktree` recovery (CPO-C2), physical direct-child containment (`SOLEUR_WORKTREE_CONTAINMENT_REFUSED`), degraded-mode contract (`SOLEUR_WORKTREE_ROOT_UNRESOLVED`), genuine-bare `.gitignore` skip (`SOLEUR_WORKTREE_GITIGNORE_SKIPPED`), and `list` output. Preserve frontmatter `description:`, exact 4 `list` lines (`lease-protects-active.test.sh:826-829`), zero backticked `` `scripts/...` `` (`components.test.ts:236-247`), and bare `bash` counts in `apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv:38-39` (2 `/bin/bash`, 1 `bash scripts/test-all.sh`).
- `knowledge-base/engineering/architecture/decisions/ADR-353-worktree-root-resolution-and-physical-containment.md` (provisional ordinal; re-verify against `origin/main` before merge) + brief cross-reference in `knowledge-base/engineering/architecture/decisions/ADR-099-git-surface-topology.md`.

## Risks & Mitigations (Precedent-Diff & Residuals)

| Precedent / Surface | Existing Idiom in `worktree-manager.sh` | Planned Alignment & Residual Mitigation |
|---|---|---|
| Mountpoint check (`classify_lock_node:340-374`, `_config_target_masked:538-544`) | `rp=$(realpath -- "$path")` + `stat -c%m -- "$rp" == "$rp"` | `_is_mountpoint_node` adds trailing-slash strip, `printf x` sentinel for newline basenames, canonical `realpath -e`, `${parent:-/}` for top-level `/repo`, and parent `stat -c%d` cross-device check. |
| Symlink-ancestor canonicalization (`_prune_has_symlink_ancestor:4639-4644`) | `cd -P -- "$GIT_ROOT/$dir" && pwd -P` | `_canon_existing_dir` runs in a subshell with `CDPATH=""`, `printf x` sentinel, and `realpath -e` fallback for `chmod 000` dirs without `+x`. |
| Masked/unwritable config writes (`atomic_git_config:588-702`) | Emits `SOLEUR_GIT_CONFIG_TARGET_MASKED` / `SOLEUR_GIT_LOCK_TEMP_WEDGED` on write failure | `_pin_shared_mainworktree` checks read-first, `_config_target_masked`, AND directory/file `-w` before calling `atomic_git_config` so Concierge/RO mounts skip non-fatally. |
| Depth >= 2 same-device bind mounts & concurrent TOCTOU rename races | `rm -rf --one-file-system` stops cross-device mounts at any depth; root/ancestor/candidate mountpoints stopped by `_is_mountpoint_node` | Documented residual (in ADR-353 and here): concurrent rename races between pre-mutation revalidation and `rm` (outside 2026-12-19 CTO ruling) and depth >= 2 same-device nested bind mounts (e.g., Supabase container bind mounts) are not stopped by POSIX shell primitives alone; cross-device mounts at any depth remain bounded by `--one-file-system`. |
| Perl-mutation anchors & test ratchets | `# SOLEUR-GUARD-*`, `^cleanup_merged_worktrees() {`, `^_porcelain_has_line() {`, `MIN_ASSERTIONS` contiguous block, `assert_fixture_dir`, `SENTINEL_RE` (`echo "` / `printf '`), Case 19 `branch=` set | Explicitly pinned in Implementation Phases and `tasks.md`; verified by running all 5 modified existing suites + `scripts/guard-vacuity-floor.test.sh` + `plugins/soleur/test/lib/fixture-scan.py` + `git-lock-marker-telemetry.test.ts`. |

## Files to Create

- `knowledge-base/engineering/architecture/decisions/ADR-353-worktree-root-resolution-and-physical-containment.md` — standalone ADR recording the two-root model, `soleur.mainworktree` pin, physical direct-child containment invariant, degraded-mode contract, residuals, and Git 2.56.1 measurement scope (provisional ordinal; CTO Item T3).

## Files to Edit

- `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` — unified `LOCAL_ROOT`/`SHARED_ROOT` resolver, `soleur.mainworktree` validation + Concierge/RO-safe create/feature pinning, physical direct-child containment helpers & guards at all 7 mutation sites + `switch_worktree` + `verify_worktree_created` repair, global-flag-aware degraded-mode gate (`SOLEUR_WORKTREE_ROOT_UNRESOLVED` + CPO stdout remedies), `SHARED_ROOT` ownership for `ensure_gitignore`/`copy_env_files`/`list_worktrees`.
- `plugins/soleur/scripts/resolve-git-root.sh` — self-contained Bash 3.2-safe alignment (`pwd -P`, CR/LF & rc checks, `set -e`-safe sentinel `--porcelain -z`, bare linked worktrees & unborn bare repos, `--separate-git-dir` main checkout, validated `soleur.mainworktree` pin first; CTO Item T1 + SpecFlow C6/C7).
- `plugins/soleur/skills/git-worktree/SKILL.md` — fix false `resolve-git-root.sh` sourcing claim and document `LOCAL_ROOT`/`SHARED_ROOT`, `soleur.mainworktree`, upgrade/`EnterWorktree` recovery, containment, and degraded-mode markers.
- `apps/web-platform/server/git-lock-marker-telemetry.ts` — register `SOLEUR_WORKTREE_ROOT_UNRESOLVED`, `SOLEUR_WORKTREE_CONTAINMENT_REFUSED`, and `SOLEUR_WORKTREE_GITIGNORE_SKIPPED` in `MARKER_RE` / `WEDGE_RE` (CTO Item T2).
- `apps/web-platform/test/git-lock-marker-telemetry.test.ts` — pin mirrored + `wedged: true`/`false` classification for all 3 new markers (including leading `[warn] `/`[error] ` prefix tolerance).
- `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh` — strengthen create rc/output/porcelain-`-z` assertions in Cases 9, 13, 18; add Case 23 and the full adversarial layout, SEC-01 containment (with same-device outside sentinels + `PATH`-prepended `stat` bind-mount shim), degraded-mode, `.gitignore`/`list` ownership, and mutation-testing matrix; raise `MIN_ASSERTIONS` to exact `65 + added assertions` (contiguous with `_total` and `if (( _total < MIN_ASSERTIONS )); then`).
- `plugins/soleur/test/resolve-git-root.test.sh` — add `--separate-git-dir` (ending and not ending in `/.git`), linked worktree of genuine bare repo, pinned vs unpinned linked worktree, symlink canonicalization, and CR/LF / failure cases.
- `plugins/soleur/skills/git-worktree/test/orphan-reaper-honest-count.test.sh` — relocate positive orphan fixtures inside `$LOCAL/.worktrees/` with per-case cleanup + `git worktree prune` so strict `WORKTREE_DIR == S_phys/.worktrees` containment holds (preserving `EXPECTED_ASSERTIONS=41`, Case 6 non-repo `pushd`, and Case 7 hostile newline-named child).
- `plugins/soleur/skills/git-worktree/test/lease-protects-active.test.sh` — relocate Scenarios 1, 2, 9/9b, 12/12b positive reap worktrees under `$BARE/.worktrees/` (and `$BARE9/.worktrees/`, `$BARE12/.worktrees/`).
- `plugins/soleur/test/worktree-manager-cleanup-merged-no-worktree.test.sh` — relocate A3, A9, A13, A14, A15 positive reap worktrees under `$clone/.worktrees/` (adding `.worktrees` to fixture `.git/info/exclude`).
- `plugins/soleur/test/worktree-manager-cleanup-merged-run-ledger.test.sh` — relocate `mk_merged_wt` fixture worktrees under `$dir/clone/.worktrees/` (adding `.worktrees` to fixture `.git/info/exclude`).
- `plugins/soleur/test/worktree-manager-safe-branch-sanitization.test.sh` — update Mutant M1 to also neuter `_validate_worktree_child_path` so A7 still reproduces the pre-fix nesting defect under strict direct-child containment.
- `knowledge-base/engineering/architecture/decisions/ADR-099-git-surface-topology.md` — add cross-reference to `ADR-353`.

## Implementation Phases

### Phase 1: Resolver, Degraded-Mode Gate & Containment Helpers (`worktree-manager.sh`)
- Delete eager init-time root derivation (`:241-271`), all three `*/.git` strips (`:244-245`, `:267-268`, `:805-806`), and the init-time `ensure_git_root_absolute` call on unresolved state (keeping `ensure_git_root_absolute` defined for Test 25).
- Add `_extract_cli_verb`, `_strip_trailing_slashes`, `_path_has_crlf`, `_canon_existing_dir`, `_is_mountpoint_node` (with `${parent:-/}`), `_has_symlink_or_mountpoint_under`, `_validate_mainworktree_pin` (with `env -u GIT_*`), `_resolve_worktree_roots` (`exec {pfd}< <(...)` + `wait`), `_pin_shared_mainworktree` (read-first + `_config_target_masked` + `-w` non-fatal skip), `_emit_root_unresolved` (`echo "` + CPO-C1/C2 stdout remedy), `_require_resolved_shared_root`, `_validate_shared_worktree_dir`, and `_validate_worktree_child_path` (`echo "` + CPO-C3 no-mutation stdout confirmation).
- Canonicalize `wt_gitdir`/`common_dir` in `_selfheal_bare_worktree_override`, track `_SELFHEAL_DEGRADED` on both `skipped` and `failed` arms, preserve upgrade-only `IS_BARE` and post-write re-probe (Case 22), and run `_resolve_worktree_roots` once post-heal.
- Enforce global-flag-aware init-time degraded-mode gate (`list|ls|""|help|space-report` allowed degraded; all other verbs refused nonzero before first write; Case 12 preserved).

### Phase 2: Guarded Mutation Sites, `.gitignore` & `list_worktrees` Ownership (`worktree-manager.sh`)
- Wire `_require_resolved_shared_root`, `_validate_shared_worktree_dir`, `_validate_worktree_child_path`, `_pin_shared_mainworktree`, `--` option-injection guards, non-`nullglob` empty-dir/stray-file guards, and physical `LOCAL_ROOT` active-worktree comparisons across all 7 mutation sites + `switch_worktree` + `verify_worktree_created:1230` (`git worktree repair`) + `sync_bare_files` + `create_draft_pr`.
- Upgrade `cleanup_merged_worktrees:3722,:3750` to `--porcelain -z` with rc check; place per-branch `-L` refusal before `git -C` log/status and full containment after `_merge_proven == yes` and above `# SOLEUR-GUARD-RUNLEDGER-START`; propagate nonzero rc through `:3735`, `:4239`, and `cleanup_merged_run` (bare call + `local _cm_rc=$?`). Keep CWD-scoped `git worktree list --porcelain -z` in `cleanup_orphan_worktree_dirs` (Case 6). Preserve all perl-mutation anchors.
- Update `ensure_gitignore` (`SHARED_ROOT` regular direct child; genuine bare skip with `echo "SOLEUR_WORKTREE_GITIGNORE_SKIPPED ..."`) and `list_worktrees` (degraded-mode refusal of fallback/Main claim; no early return before `Main repository:`/`Current worktree:`; `git -C "$SHARED_ROOT"`).
- Verify zero new `branch=[a-z-]+` tokens in `worktree-manager.sh` code or comments (Case 19).

### Phase 3: `resolve-git-root.sh`, Telemetry Mirror, Skill Docs & ADR-353
- Align `plugins/soleur/scripts/resolve-git-root.sh` per CTO Item T1 + SpecFlow C6/C7 (self-contained, Bash 3.2-safe, bare linked worktrees & unborn bare repos, `set -e`-safe sentinel `--porcelain -z` rc capture, `env -u GIT_*` pin probes, zero leaked `_resolve_*` vars on all return paths, preserve Test 3 error text).
- Register the 3 markers in `apps/web-platform/server/git-lock-marker-telemetry.ts` and add unit tests in `apps/web-platform/test/git-lock-marker-telemetry.test.ts` per CTO Item T2.
- Update `plugins/soleur/skills/git-worktree/SKILL.md` (preserving `description:`, exact 4 `list` lines, zero backticked `` `scripts/...` ``, `apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv` counts, adding CPO-C2 recovery guidance).
- Create `ADR-353-worktree-root-resolution-and-physical-containment.md` (re-verify ordinal against `origin/main`) and add cross-reference in `ADR-099`.

### Phase 4: Adversarial Test Matrix, Existing Suite Alignment & Mutation Verification
- Align the 5 existing test suites: `orphan-reaper-honest-count.test.sh`, `lease-protects-active.test.sh`, `worktree-manager-cleanup-merged-no-worktree.test.sh`, `worktree-manager-cleanup-merged-run-ledger.test.sh`, and `worktree-manager-safe-branch-sanitization.test.sh` (Mutant M1).
- Expand `plugins/soleur/test/resolve-git-root.test.sh` for `--separate-git-dir`, bare linked worktrees, pinned/unpinned linked worktrees, symlink canonicalization, and failure modes (with `assert_fixture_dir` compliance for `plugins/soleur/test/lib/fixture-scan.py`).
- Expand `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh` with strengthened Cases 9/13/18, Case 23, full adversarial layout & SEC-01 same-device outside-sentinel matrix, degraded-mode cases, `.gitignore`/`list` ownership cases, and inline mutation verification (Case 23 deletion + every containment/resolver guard), raising `MIN_ASSERTIONS` to exact `65 + added assertions` (contiguous with `_total` and `if (( _total < MIN_ASSERTIONS )); then` for `scripts/guard-vacuity-floor.test.sh`).
- Run targeted test suites, `git-lock-marker-telemetry.test.ts`, `components.test.ts`, `codex-marketplace.test.ts`, `plugins/soleur/test/lib/fixture-scan.py`, `scripts/guard-vacuity-floor.test.sh`, and affected gates (plus CI's required `test` check on pushed head).

## Architecture Decision (ADR/C4)

### ADR
- Create provisional `knowledge-base/engineering/architecture/decisions/ADR-353-worktree-root-resolution-and-physical-containment.md` (re-derive next-free ordinal from freshly fetched `origin/main` before merge; sweep all branch planning artifacts if renumbered) amending `ADR-099` and referencing `ADR-173`, recording the two-root model, `soleur.mainworktree` pin, physical direct-child containment invariant, degraded-mode verb contract, residuals, and Git 2.56.1 measurement scope (CTO Item T3).
- Add a brief cross-reference bullet in `knowledge-base/engineering/architecture/decisions/ADR-099-git-surface-topology.md`.

### C4 views
- **No C4 impact.** All three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were read and `bash plugins/soleur/test/c4-count-parity.test.sh` passed 13/13.
  - External human actors checked: `founder`, `contributor` — already modeled, no new actor or access change.
  - External systems checked: `codex`, `devin`, `cursorCli`, `soleurMarketplace`, `betterstack`, `sentry` — already modeled; the 3 new `SOLEUR_WORKTREE_*` markers ride the existing `platform.webapp.api` PostToolUse(Bash) telemetry mirror (`model.c4:294`).
  - Containers/data-stores checked: `platform.plugin`, `platform.plugin.skills`, `platform.webapp.api`, `platform.infra.workspacesVolume`, `platform.infra.gitDataStore` — no new container, store, or write surface.
  - Actor ↔ surface access relationships checked: unchanged (strictly tightens existing local filesystem containment).

### Sequencing
- Both `ADR-353` and the `ADR-099` cross-reference ship in this PR alongside the code and tests (`status: accepted` once tests pass).

## Alternative Approaches Considered

| Approach | Why Rejected |
|---|---|
| Harden the 10-line `WORKTREE_DIR` override from `5dd8c2c` inline | Rejected by CTO 2026-12-19: `*/.git` suffix stripping misidentifies `--separate-git-dir` admin dirs and expands SEC-01 reachability to linked worktrees without physical containment. |
| Porcelain-only root resolution (`git worktree list --porcelain -z` without `soleur.mainworktree`) | Measured broken on Git 2.56.1: `--separate-git-dir "$T/decoy/.git" "$T/real-checkout"` emits `worktree $T/decoy` + `HEAD`/`branch` (identical to a normal clone), so porcelain alone cannot identify `real-checkout`. |
| Child-only `-L` check + `rm -rf --one-file-system` | Insufficient for SEC-01: fails against symlinked `.worktrees/` or ancestor symlinks below `SHARED_ROOT`, and `--one-file-system` traverses same-device bind mounts without stopping. |
| Fail-closed `return 1` in `resolve-git-root.sh` on all unpinned non-bare linked worktrees | Rejected by CTO Item T1: breaks all 9 callers (`stop-hook.sh`, `setup-ralph-loop.sh`, `welcome-hook.sh`, `alpha-metrics.sh`, `emit-decision.sh`, community setup scripts, `generate-article-30-register.sh`) in raw `git worktree add` / `EnterWorktree` worktrees. |
| Blanket-reject symlinked ancestors *above* `SHARED_ROOT` | Breaks legitimate environments where `/tmp` or a workspace parent is a symlink. Canonicalize `SHARED_ROOT` to `S_phys` first, then forbid symlinks/mountpoints strictly at or below `S_phys`. |

## User-Brand Impact

- **If this lands broken, the user experiences:** Local recursive cleanup (`worktree-manager.sh cleanup`, `cleanup-merged`, orphan reaper, or failed-create verification cleanup) deletes arbitrary user-writable directories outside the repository (same-device data loss), OR `create` from a linked worktree nests `.worktrees/` inside that worktree, breaks agent workspace paths, and dirties the wrong checkout's `.gitignore`.
- **If this leaks, the user's data / workflow is exposed via:** Uncontained symlink/mountpoint traversal during `copy-env` or recursive `rm -rf` / `git worktree remove --force` reading/copying `.env*` secrets out of or deleting files outside the validated repository root, or raw local filesystem paths leaking into Better Stack telemetry markers.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single occurrence of recursive deletion outside a user's repository (SEC-01) causes irreversible local user-data loss, which is an immediate single-user brand-survival incident rather than a merely aggregate annoyance.
- **Sign-off & review wiring:** `requires_cpo_signoff: true` is set in frontmatter; CPO sign-off completed (`approved-with-conditions` C1–C3, all folded into Component 3, Component 4, Component 8, and AC-4/AC-5/AC-9); `soleur:engineering:review:user-impact-reviewer` will run automatically at `soleur:review` time.

## Observability

```yaml
liveness_signal:
  what: "SOLEUR_WORKTREE_ROOT_UNRESOLVED, SOLEUR_WORKTREE_CONTAINMENT_REFUSED, and SOLEUR_WORKTREE_GITIGNORE_SKIPPED stdout markers mirrored by git-lock-marker-telemetry.ts"
  cadence: "per-invocation of worktree-manager.sh"
  alert_target: "Better Stack pino log.error (sec=true, wedged=true) + Sentry breadcrumb for mode=refused and CONTAINMENT_REFUSED; log.warn for mode=degraded and GITIGNORE_SKIPPED; Layer 7 CLI stdout on local runs"
  configured_in: "apps/web-platform/server/git-lock-marker-telemetry.ts"

error_reporting:
  destination: "Hosted Concierge: PostToolUse(Bash) hook in apps/web-platform/server/git-lock-marker-telemetry.ts -> pino stdout -> journald -> Vector -> Better Stack + Sentry breadcrumb; Local CLI: Layer 7 stdout marker + path-free stdout remedy + actionable stderr"
  fail_loud: "Mutating verbs exit nonzero before the first write with stdout SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=<enum> verb=<verb> mode=refused or SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=<enum> op=<op> plus separate path-free stdout remedy line and stderr diagnostic"

failure_modes:
  - mode: "Unresolved or unpinned worktree root on mutating verb (empty/failed/relative/CR-LF/non-dir Git query, unpinned non-bare linked worktree, invalid soleur.mainworktree pin, failed self-heal)"
    detection: "In-surface stdout marker SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=<enum> verb=<verb> mode=refused mirrored by git-lock-marker-telemetry.ts with wedged=true"
    alert_route: "Better Stack log.error (sec=true) + Sentry breadcrumb on hosted Concierge; nonzero exit + stdout/stderr remedy on local CLI"
  - mode: "Physical containment violation (symlinked or mountpoint .worktrees, symlink/mountpoint candidate, worktrees-evil/out-of-root target, symlinked .gitignore/.env)"
    detection: "In-surface stdout marker SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=<enum> op=<op> mirrored by git-lock-marker-telemetry.ts with wedged=true"
    alert_route: "Better Stack log.error (sec=true) + Sentry breadcrumb on hosted Concierge; nonzero exit + no-mutation stdout confirmation + intact outside sentinel on local CLI"
  - mode: "Read-only verb running under degraded root discovery (list/ls/help/space-report)"
    detection: "In-surface stdout marker SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=<enum> verb=<verb> mode=degraded mirrored by git-lock-marker-telemetry.ts with wedged=false"
    alert_route: "Better Stack log.warn (non-paging) on hosted Concierge; degraded notice on local CLI stdout"
  - mode: "Genuine bare admin dir skipping .gitignore creation"
    detection: "In-surface stdout marker SOLEUR_WORKTREE_GITIGNORE_SKIPPED reason=genuine-bare-admin-dir mirrored by git-lock-marker-telemetry.ts with wedged=false"
    alert_route: "Better Stack log.warn (non-paging) on hosted Concierge; stdout notice on local CLI"

logs:
  where: "Hosted Concierge: journald -> Vector -> Better Stack (child logger git-lock-marker-telemetry, path-free tokens only); Local CLI: terminal stdout/stderr"
  retention: "Better Stack plan retention (hosted); session terminal transcript (local CLI)"

discoverability_test:
  command: grep -oF SOLEUR_WORKTREE_ROOT_UNRESOLVED apps/web-platform/server/git-lock-marker-telemetry.ts
  expected_output: "SOLEUR_WORKTREE_ROOT_UNRESOLVED"
```

## Guard Contract

### Guard 1 — Unified Worktree Root Resolver & Fail-Closed Degraded Gate

**Property.** No mutating verb in `worktree-manager.sh` may proceed past its first write unless `SHARED_ROOT` is resolved and validated via Git queries (bare porcelain `-z` cross-checked against `common_dir`, main-checkout toplevel, or a validated `soleur.mainworktree` pin in shared config), with zero admin-dir suffix guessing and zero `$PWD`/`$GIT_ROOT/.worktrees` fallback.

**Assembly.** Single resolver `_resolve_worktree_roots()` invoked once at script init after `_selfheal_bare_worktree_override()` (replacing lines 241–271 and all 3 `*/.git` strips), feeding the init-time global-flag-aware verb gate (`_extract_cli_verb "$@"`) AND the `_require_resolved_shared_root` guard at the entry of every mutating function (`create_worktree`, `create_for_feature`, `switch_worktree`, `copy_env_to_worktree`, `copy_env_files`, `ensure_gitignore`, `cleanup_worktrees`, `cleanup_merged_worktrees`, `cleanup_orphan_worktree_dirs`, `sync_bare_files`, `create_draft_pr`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Restore the rejected `5dd8c2c` `WORKTREE_DIR="${_common_dir%/.git}/.worktrees"` suffix-stripping override for unpinned linked worktrees | RED (unpinned linked worktree & `--separate-git-dir` decoy cases fail) |
| 2 | Bypass `_require_resolved_shared_root` (or allow `$PWD` / `$GIT_ROOT/.worktrees` fallback when `SHARED_ROOT_STATE=unresolved`) | RED (failed/empty/CR-LF Git query and unpinned linked-worktree refusal cases fail) |
| 3 | Drop `soleur.mainworktree` validation against `common_dir` (`--absolute-git-dir` equality check) so a pin pointing to a second unrelated checkout or linked worktree passes after a valid first checkout | RED (invalid/cross-repo/self-pin rejection cases fail) |
| 4 | Reorder `_resolve_worktree_roots` to run BEFORE `_selfheal_bare_worktree_override` (or drop `--yes` flag skipping in `_extract_cli_verb`) | RED (Case 13 post-heal `WORKTREE_DIR` and degraded `--yes list` fail) |
| 5 | Neuter the test suite's Case 23 block or assertion counter (`MIN_ASSERTIONS` / `PASS+FAIL == CASES`) while keeping the script intact | RED (exact anti-vacuity floor & accounting conservation fail) |
| 6 | Must-PASS non-canonical input: `--separate-git-dir` repo under a symlinked parent root whose path contains spaces and glob characters (`[a*b]`) with valid `soleur.mainworktree` pin and `--yes list` global-flag ordering | PASS (proves guard does not reject legitimate non-canonical paths or flag-prefixed read-only verbs) |

### Guard 2 — Physical Direct-Child Containment (SEC-01)

**Property.** No create, `.env` copy, verification repair/cleanup fallback, interactive cleanup, orphan reap, or merged-worktree reap may write into or remove any path that is not a verified physical direct child of `S_phys/.worktrees` (zero symlinks or mountpoints at or below `S_phys`, revalidated immediately before mutation).

**Assembly.** Single containment chokepoint pair `_validate_shared_worktree_dir()` + `_validate_worktree_child_path()` invoked BEFORE the first write (above `[[ -d ]]` re-entry, `ensure_bare_config`, `heal_stale_branch`, `_relocate_run_ledgers`, and KB archiving) AND revalidated immediately before every write/delete at all 7 mutation sites in `worktree-manager.sh`: `create_worktree`, `create_for_feature`, `copy_env_files`/`copy_env_to_worktree`, `verify_worktree_created` (`git worktree repair` + all 4 `git worktree remove --force || rm -rf` fallbacks), `cleanup_worktrees` (`git worktree remove --force` and `rmdir`), `cleanup_orphan_worktree_dirs` (`rm -rf --one-file-system`), and `cleanup_merged_worktrees` (`git worktree remove`), plus `switch_worktree`'s legacy-nested guard. Every mutation executes exclusively on `$_VALIDATED_WORKTREE_DIR_PHYS` / `$_VALIDATED_CHILD_PHYS`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove symlink/mountpoint check on `WORKTREE_DIR` (`.worktrees -> /outside` or bind-mounted `.worktrees`) while keeping child-only `-L` check | RED (same-device outside sentinel deleted or nonzero refusal absent) |
| 2 | Remove physical direct-child / prefix-boundary check (`worktrees-evil` sibling or out-of-root candidate passed to `verify_worktree_created` / `cleanup_merged_worktrees` / `cleanup_orphan_worktree_dirs`) | RED (outside sentinel deleted or containment refusal absent) |
| 3 | Reorder containment validation to run only at script init (or after `_relocate_run_ledgers` / `[[ -d ]]` re-entry) instead of immediately before mutation | RED (post-init swap / pre-guard mutation deletes or relocates sentinel / misses refusal) |
| 4 | Skip containment check on the second candidate in a two-candidate cleanup/reap batch (compliant first child followed by symlink/out-of-root second child) | RED (second-member containment test fails and sentinel is endangered) |
| 5 | Neuter the sentinel-intact check or skip dispatch of containment helper (`return 0` stub) | RED (outside-sentinel & refusal marker assertions fail; exact assertion floor catches dropped cases) |
| 6 | Must-PASS non-canonical input: repo rooted under a symlinked parent directory (simulating `/tmp` symlink) with spaces and `[a*b]` glob characters in the root name, containing a valid real `.worktrees/feat-ok` direct child | PASS (proves ancestors above `S_phys` are canonicalized rather than blanket-rejected) |

### Guard 3 — Shared-Root `.gitignore` & `list_worktrees` Ownership

**Property.** `ensure_gitignore` writes only to a validated regular non-symlink direct-child `.gitignore` of `SHARED_ROOT` (leaving any linked worktree's `.gitignore` byte-identical and skipping genuine bare admin dirs with `SOLEUR_WORKTREE_GITIGNORE_SKIPPED`), and `list_worktrees` never labels `LOCAL_ROOT` as `Main repository:` or enumerates a fallback root in degraded mode.

**Assembly.** `ensure_gitignore()` (called by `create_worktree` and `create_for_feature`) and `list_worktrees()` (called by `main`, `switch_worktree`, `copy_env_to_worktree`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Point `ensure_gitignore` back to `$GIT_ROOT/.gitignore` instead of `$_VALIDATED_SHARED_PHYS/.gitignore` | RED (linked-worktree `.gitignore` byte-identical assertion fails) |
| 2 | Remove the `SHARED_ROOT_KIND == genuine-bare` skip branch in `ensure_gitignore` | RED (genuine-bare admin dir gains `.gitignore` and `SOLEUR_WORKTREE_GITIGNORE_SKIPPED` marker is absent) |
| 3 | Remove the symlink check (`[[ -L "$ignore_file" ]]`) in `ensure_gitignore` | RED (symlinked `.gitignore -> outside` is written through instead of refused) |
| 4 | Reorder `list_worktrees` back to early-`return` when `.worktrees/` does not exist, OR let `list_worktrees` print `Main repository:` in degraded mode / without `git -C "$SHARED_ROOT"` | RED (T-O1 without `.worktrees/` and degraded `list` assertions fail) |
| 5 | Drop the `.gitignore` / `list_worktrees` assertions from the test harness while keeping the script intact | RED (Guard 4 exact `MIN_ASSERTIONS` floor + `PASS+FAIL == CASES` conservation fail) |
| 6 | Must-PASS non-canonical input: pinned linked worktree under a symlinked parent with spaces and `[a*b]` when `.worktrees/` does not yet exist | PASS (`list` still prints `Main repository: $SHARED_ROOT` and `Current worktree: $LOCAL_ROOT`) |

### Guard 4 — Telemetry Marker Drift & Anti-Vacuity Floor

**Property.** Every `SOLEUR_WORKTREE_*` marker emitted by `worktree-manager.sh` is path-free, `branch=`-free, emitted in `SENTINEL_RE`-discoverable syntax (`echo "` / `printf '`), mirrored in `apps/web-platform/server/git-lock-marker-telemetry.ts` with exact `WEDGE_RE` severity, and every assertion in `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh` is pinned by an exact `MIN_ASSERTIONS` floor + `PASS+FAIL == CASES` conservation check.

**Assembly.** `apps/web-platform/server/git-lock-marker-telemetry.ts` (`MARKER_RE`, `WEDGE_RE`), `apps/web-platform/test/git-lock-marker-telemetry.test.ts` (directory-walking drift guard + per-marker unit tests), `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh` (Case 19 `branch=` pin, contiguous `MIN_ASSERTIONS`, `PASS+FAIL == CASES`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `SOLEUR_WORKTREE_ROOT_UNRESOLVED`, `SOLEUR_WORKTREE_CONTAINMENT_REFUSED`, or `SOLEUR_WORKTREE_GITIGNORE_SKIPPED` from `MARKER_RE` (or switch emission to double-quoted `printf "SOLEUR_..."` invisible to `SENTINEL_RE`) | RED (`git-lock-marker-telemetry.test.ts` directory-walking drift guard fails) |
| 2 | Drop the `mode=refused` lookahead on `SOLEUR_WORKTREE_ROOT_UNRESOLVED` in `WEDGE_RE` (so `mode=degraded` pages, or `mode=refused` stops paging) | RED (`git-lock-marker-telemetry.test.ts` `wedged: true`/`false` tests fail) |
| 3 | Delete Case 23 (or any containment case) from `worktree-manager-bare-in-dotgit-layout.test.sh` without lowering `MIN_ASSERTIONS`, OR add a `branch=foo` token to a new marker/comment | RED (`MIN_ASSERTIONS` exact floor fails on deletion; Case 19 fails on stray `branch=`) |
| 4 | Must-PASS non-canonical input: `[warn] SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned verb=list mode=degraded` (leading prefix + non-wedged mode) and `[error] SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=candidate-symlink op=orphan-reap` | PASS (first mirrors with `wedged: false`; second mirrors with `wedged: true`) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14419] Introduce one resolver with separate `LOCAL_ROOT` and `SHARED_ROOT`. Capture and validate local toplevel, absolute gitdir, common dir, and `git worktree list --porcelain -z` records. Use a validated `soleur.mainworktree` shared-config pin when Git cannot identify the main checkout; never guess from an admin-dir suffix." | Phase 1 / Component 1–2 (`worktree-manager.sh`) / Guard 1 | mapped |
| 2 | "[issue #14419] Preserve local `GIT_ROOT`/`IS_BARE` and ADR-173 config polarity. Assign only `SHARED_ROOT` to `WORKTREE_DIR`, ignore-file ownership, and main-root list output." | Phase 1–2 / Component 2 & 5 (`worktree-manager.sh`) | mapped |
| 3 | "[issue #14419] Before every create, copy, verification fallback, or removal, canonicalize the approved root and require physical direct-child containment. Reject symlink/mountpoint components below the approved root, revalidate immediately before mutation, and preserve an outside sentinel in every destructive negative fixture." | Phase 1–2 / Component 4 (`worktree-manager.sh`) / Guard 2 / Phase 4 | mapped |
| 4 | "[issue #14419] Fail closed with `SOLEUR_WORKTREE_ROOT_UNRESOLVED` before the first write on empty, failed, malformed, relative, CR/LF-containing, or non-directory discovery. Only approved read-only verbs may continue in marked degraded mode." | Phase 1 / Component 3 (`worktree-manager.sh`) / Guard 1 | mapped |
| 5 | "[issue #14419] Assign `.gitignore` and main-list output to the validated shared root; leave the linked worktree’s ignore file byte-identical and skip ignore-file creation for a genuine bare admin dir with an explicit marker." | Phase 2 / Component 5 (`worktree-manager.sh`) / Guard 3 | mapped |
| 6 | "[issue #14419] Require real create rc/output/registration assertions, an exact assertion floor, and the full matrix: normal main/linked clones, clean bare=false/true, genuine bare and bare-in-.git, poisoned self-heal, separate-git-dir with admin paths both ending and not ending `/.git` before/after pinning, spaces/glob characters, symlink canonicalization, root/ancestor/candidate links and mountpoints, `worktrees-evil`, failed Git queries, and failed self-heal. Every destructive case needs a same-device outside sentinel and proof of nonzero refusal before mutation with the sentinel intact." | Phase 4 (`worktree-manager-bare-in-dotgit-layout.test.sh`) / Guard 1–4 | mapped |
| 7 | "[issue #14419] Implement in a new scoped PR with manager, focused tests, `resolve-git-root.sh` alignment if required, and skill documentation. Mutation-test Case 23 deletion and every new containment guard. No production infrastructure is changed by this tooling repair." | Phase 3–4 (`resolve-git-root.sh`, `resolve-git-root.test.sh`, `git-worktree/SKILL.md`, mutation harness) | mapped |
| 8 | "[brief] Keep PR strictly non-destructive (no production infrastructure edits; Ref #14081 only — never Closes #14081)." | Header Refs / Scope discipline (zero `infra/` edits) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh` | asks 1–5, 7 | asked |
| `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh` | asks 6–7 | asked |
| `plugins/soleur/scripts/resolve-git-root.sh` & `plugins/soleur/test/resolve-git-root.test.sh` | "`resolve-git-root.sh` alignment if required" (ask 7) | asked |
| `plugins/soleur/skills/git-worktree/SKILL.md` | "and skill documentation" (ask 7) | asked |
| `apps/web-platform/server/git-lock-marker-telemetry.ts` & `apps/web-platform/test/git-lock-marker-telemetry.test.ts` | — | inferred — justification: CI enforcement contract (`apps/web-platform/test/git-lock-marker-telemetry.test.ts` walks every `plugins/soleur/skills/*/scripts/*.sh` and fails CI if `SOLEUR_WORKTREE_ROOT_UNRESOLVED`, `SOLEUR_WORKTREE_CONTAINMENT_REFUSED`, or `SOLEUR_WORKTREE_GITIGNORE_SKIPPED` is absent from `MARKER_RE`; CTO Item T2). |
| `plugins/soleur/skills/git-worktree/test/orphan-reaper-honest-count.test.sh`, `lease-protects-active.test.sh`, `plugins/soleur/test/worktree-manager-cleanup-merged-no-worktree.test.sh`, `worktree-manager-cleanup-merged-run-ledger.test.sh`, `worktree-manager-safe-branch-sanitization.test.sh` | — | inferred — justification: safety & regression contract — the first 4 existing suites placed positive reap fixtures outside `$SHARED_ROOT/.worktrees` (relying on pre-existing SEC-01 lack of containment), and the 5th suite's Mutant M1 relies on `create` nesting `.worktrees/ci/rule-metrics` which `_validate_worktree_child_path` now blocks unless M1 also neuters the containment helper (ask 3). |
| `knowledge-base/engineering/architecture/decisions/ADR-353-worktree-root-resolution-and-physical-containment.md` & `ADR-099-git-surface-topology.md` | — | inferred — justification: `plan/SKILL.md` §2.10 (`wg-architecture-decision-is-a-plan-deliverable`) requires an ADR deliverable in the same PR when introducing a new resolver/trust boundary and shared-config key (`soleur.mainworktree`), ruled Option A by CTO Item T3. |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur`, `apps/web-platform`, `knowledge-base`
- Planned files: 14 | Estimated changed lines: ~1,150 (implementation ~400 lines across `worktree-manager.sh`, `resolve-git-root.sh`, `git-lock-marker-telemetry.ts`, `SKILL.md`; adversarial test matrix + mutation tests + 5 existing suite alignments ~600 lines; ADR-353 + ADR-099 cross-ref ~150 lines)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — estimated changed lines (~1,150) exceed the 800-line advisory threshold due to the mandated adversarial test matrix + mutation harness; **keep as one atomic PR** because splitting the containment guards from their adversarial tests, telemetry mirror (`git-lock-marker-telemetry.test.ts` CI gate), or aligned existing test suites would break CI on intermediate PRs and violate the 2026-12-19 CTO evidence bar requiring the full matrix + mutation proofs before merge.

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --limit 200` with standalone `jq --arg` across all planned target files (`worktree-manager.sh`, `resolve-git-root.sh`, `git-worktree/SKILL.md`, `worktree-manager-bare-in-dotgit-layout.test.sh`, `resolve-git-root.test.sh`); zero open code-review issues matched. (Open `deferred-scope-out` issue `#13943` touches `worktree-manager.sh`'s `SOLEUR-GUARD-MAINRESET` block and is acknowledged out of scope — `Ref #13943` only.)

## Domain Review

**Domains relevant:** engineering, product (CPO plan-time sign-off for `single-user incident` brand-survival threshold)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Covered by the 2026-12-19 CTO rulings (C1–C6 in `decision-challenges.md`) and 2026-12-23 CTO rulings on T1 (`resolve-git-root.sh` self-contained Option B), T2 (3 path-free/`branch=`-free telemetry markers with outcome-discriminated `WEDGE_RE`), and T3 (standalone provisional `ADR-353` amending `ADR-099`).

### Product (CPO Plan-Time Sign-Off — `single-user incident`)

**Status:** reviewed (`approved-with-conditions` — all 3 conditions C1–C3 folded into plan)
**Assessment:** Confirmed `single-user incident` threshold accuracy for SEC-01 local recursive deletion outside the repo and safe degraded-mode trade-offs. All 3 conditions incorporated: (C1) path-free actionable next-step line on `stdout` separate from the `SOLEUR_WORKTREE_*` marker (honoring `constitution.md` stdout operator-protection rule while keeping `MARKER_RE` path-free); (C2) explicit upgrade / `EnterWorktree` / raw `git worktree add` recovery instructions for `reason=mainworktree-unpinned` on `stdout` and in `SKILL.md`; (C3) explicit "no files were modified or deleted" confirmation on `SOLEUR_WORKTREE_CONTAINMENT_REFUSED`.

### Product/UX Gate

**Tier:** none (no UI surface touched; zero files match `plugins/soleur/skills/brainstorm/references/ui-surface-terms.md`)
**Pencil available:** N/A (no UI surface)

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (Unified two-root resolver):** `worktree-manager.sh` computes separate `LOCAL_ROOT` and `SHARED_ROOT` via one unified `_resolve_worktree_roots()` helper (replacing eager `:241-271` root derivation and all three `*/.git` strips at `:244-245`, `:267-268`, `:805-806`) capturing rc/stdout for `--show-toplevel`, `--absolute-git-dir`, `--path-format=absolute --git-common-dir`, and `git worktree list --porcelain -z` (via `exec {pfd}< <(...)` + `wait`), canonicalizing existing dirs via physical `pwd -P` (`worktree-manager.sh:_resolve_worktree_roots`).
- [ ] **AC-2 (`soleur.mainworktree` shared-config pin):** Main checkouts (normal clone and `--separate-git-dir`) resolve `SHARED_ROOT` to canonical local toplevel and write `soleur.mainworktree` into `$common_dir/config` ONLY during `create`/`feature` via `_pin_shared_mainworktree` (read-first + non-fatal skip when `_config_target_masked` is true or config/dir is not writable on hosted Concierge `#5934` / RO mounts, never writing on read-only verbs). Linked non-bare worktrees validate `soleur.mainworktree` under `env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE` (`is-inside-work-tree == true`, canonical `--show-toplevel == pin_phys`, canonical `--absolute-git-dir == common_dir_phys`, `pin_phys != LOCAL_ROOT`) and fail closed when unpinned or invalid; admin-dir suffix stripping and porcelain-only fallback are absent (`worktree-manager.sh:_validate_mainworktree_pin`, `_pin_shared_mainworktree`).
- [ ] **AC-3 (Bare layouts & ADR-173 preservation):** Genuine bare (`repo.git`) and bare-in-`.git` (ADR-099 row 3) resolve `SHARED_ROOT` via validated bare porcelain `-z` record cross-checked against `common_dir_phys`; `LOCAL_ROOT`/`GIT_ROOT`/`IS_BARE`, `ensure_bare_config` ADR-173 polarity, `_selfheal_bare_worktree_override` (upgrade-only `IS_BARE`, post-write re-probe, canonicalized `wt_gitdir`/`common_dir`), `ensure_git_root_absolute` (kept defined for Test 25, never called on unresolved state), `reap_archive_persist`, `sync_bare_files`, and `SOLEUR-GUARD-MAINRESET` remain intact (`worktree-manager.sh:_resolve_worktree_roots`, `_selfheal_bare_worktree_override`).
- [ ] **AC-4 (Physical direct-child containment across all 7 mutation sites + `switch`):** `_validate_shared_worktree_dir()` and `_validate_worktree_child_path()` canonicalize `SHARED_ROOT` to `S_phys`, require `WORKTREE_DIR` to resolve physically to `S_phys/.worktrees`, reject symlink (live or dangling) or mountpoint components at or below `S_phys` (using `${parent:-/}` in `_is_mountpoint_node`, while allowing symlinked ancestors *above* `S_phys`), require direct-child physical parent == `W_phys` and physical path == `W_phys/<basename>`, run BEFORE the first write (above `[[ -d ]]` re-entry, `ensure_bare_config`, `heal_stale_branch`, `_relocate_run_ledgers`, and KB archiving), guard `verify_worktree_created:1230` (`git worktree repair`) and all 4 removal fallbacks, upgrade `cleanup_merged_worktrees:3722,:3750` to `--porcelain -z` with rc capture, use `--` on all modified commands, reject branch names starting with `-`, and revalidate immediately before every mutation in `create_worktree`, `create_for_feature`, `copy_env_files`/`copy_env_to_worktree`, `verify_worktree_created`, `cleanup_worktrees`, `cleanup_orphan_worktree_dirs`, and `cleanup_merged_worktrees` (propagating nonzero rc through `cleanup_merged_run`), plus hardened `switch_worktree` legacy-nested containment. Every violation emits path-free `SOLEUR_WORKTREE_CONTAINMENT_REFUSED`, a separate stdout no-mutation confirmation line, exits nonzero before mutation, and leaves outside sentinels intact.
- [ ] **AC-5 (Fail-closed degraded discovery):** Empty, failed, malformed, relative, CR/LF-containing, non-directory, failed/skipped-self-heal, or unpinned linked-worktree discovery sets `SHARED_ROOT_STATE=unresolved` and `WORKTREE_DIR=""` (never `$GIT_ROOT/.worktrees` or `$PWD`). Every mutating verb (direct CLI with/without leading global flags and sourced calls to mutating functions) exits nonzero before its first write emitting `SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=<r> verb=<sanitized> mode=refused`, a separate path-free stdout remedy line (including `mainworktree-unpinned` upgrade/`EnterWorktree` instructions), and stderr details. Only `list`/`ls`, empty-command list (`verb=list`), `help`, and `space-report` continue in marked degraded mode (`mode=degraded`), and `list` neither enumerates a fallback root nor prints `Main repository:` (`worktree-manager.sh:_extract_cli_verb`, `_emit_root_unresolved`, `_require_resolved_shared_root`, `list_worktrees`).
- [ ] **AC-6 (`.gitignore` & `list_worktrees` ownership):** `ensure_gitignore` updates only a validated direct-child regular non-symlink `.gitignore` under `SHARED_ROOT`, leaves the linked worktree's `.gitignore` byte-identical, refuses symlinked `.gitignore`, and skips genuine bare admin dirs with `SOLEUR_WORKTREE_GITIGNORE_SKIPPED reason=genuine-bare-admin-dir`. `list_worktrees` labels `SHARED_ROOT`, queries its branch via `git -C "$SHARED_ROOT"`, prints `Current worktree:` for `LOCAL_ROOT` when `LOCAL_ROOT != SHARED_ROOT` (even when `.worktrees/` does not yet exist), and uses physical `LOCAL_ROOT` for active-worktree marking (`worktree-manager.sh:ensure_gitignore`, `list_worktrees`).
- [ ] **AC-7 (`resolve-git-root.sh` alignment):** `plugins/soleur/scripts/resolve-git-root.sh` remains self-contained (Bash 3.2-safe, zero new sourced files, zero shell-option changes, zero leaked `_resolve_*` vars on every return path, Test 3 error text preserved), hardens `GIT_ROOT`/`GIT_COMMON_ROOT` per CTO Item T1 + SpecFlow C6/C7 (`pwd -P`, CR/LF & rc checks, caller-`set -e`-safe sentinel `--porcelain -z`, bare linked worktrees & unborn bare repos supported, `--separate-git-dir` main checkout, validated `soleur.mainworktree` pin first under `env -u GIT_*`, `*/.git` fallback only for unpinned non-bare linked worktrees whose common dir ends in `/.git`, fail-closed `return 1` for unpinned non-`/.git` separate-git-dir linked worktrees), and all 9 existing callers + `codex-marketplace.test.ts` stay green.
- [ ] **AC-8 (Telemetry mirror & drift compliance):** `apps/web-platform/server/git-lock-marker-telemetry.ts` mirrors all 3 path-free/`branch=`-free markers (emitted via `echo "` / `printf '`) in `MARKER_RE` and classifies `SOLEUR_WORKTREE_ROOT_UNRESOLVED` (`mode=refused` only) + `SOLEUR_WORKTREE_CONTAINMENT_REFUSED` in `WEDGE_RE`; `apps/web-platform/test/git-lock-marker-telemetry.test.ts` passes including its directory-walking drift guard; Case 19 `branch=` vocabulary pin in `worktree-manager-bare-in-dotgit-layout.test.sh` stays green.
- [ ] **AC-9 (Skill docs & ADR-353):** `plugins/soleur/skills/git-worktree/SKILL.md` fixes the false `resolve-git-root.sh` claim and documents the new contract + upgrade/`EnterWorktree` recovery while keeping frontmatter `description:`, exact 4 `list` lines, zero backticked `` `scripts/...` ``, `apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv` counts, and `components.test.ts` green. Provisional `ADR-353` and `ADR-099` cross-reference are committed.
- [ ] **AC-10 (Non-destructive PR discipline):** Zero files under `apps/*/infra/` or `.github/workflows/` are edited; PR body uses `Closes #14419` and `Ref #14081` (never `Closes #14081`).

### Quality & Verification Gates

- [ ] **AC-11 (Adversarial test matrix & exact floor):** `plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh` captures rc + combined output + porcelain `-z` registration on every create call in Cases 9, 13, 18, and 23+, covers every layout/adversarial/sentinel/degraded/ownership case listed in Test Scenarios below, pins `MIN_ASSERTIONS` to exact `65 + added assertions` (contiguous above `if (( _total < MIN_ASSERTIONS )); then`) with `PASS+FAIL == CASES` conservation, and passes `plugins/soleur/test/lib/fixture-scan.py` and `scripts/guard-vacuity-floor.test.sh`.
- [ ] **AC-12 (Mutation testing):** Automated mutation checks prove Case 23 deletion, suffix-strip restoration, unresolved-root fallback, containment removal (symlink/mountpoint/sibling/revalidation/second-member), and `.gitignore` ownership regression each drive the suite RED.
- [ ] **AC-13 (Full affected suite green):** All modified & affected tests pass (`worktree-manager-bare-in-dotgit-layout.test.sh`, `worktree-manager-atomic-config.test.sh`, `resolve-git-root.test.sh`, `orphan-reaper-honest-count.test.sh`, `lease-protects-active.test.sh`, `worktree-manager-cleanup-merged-no-worktree.test.sh`, `worktree-manager-cleanup-merged-run-ledger.test.sh`, `worktree-manager-safe-branch-sanitization.test.sh`, `worktree-manager-bare-sync.test.sh`, `no-repo-fail-loud.test.sh`, `create-from-origin-main.test.sh`, `git-lock-marker-telemetry.test.ts`, `components.test.ts`, `codex-marketplace.test.ts`, plus CI's required `test` check on pushed head).

## Test Scenarios

All scenarios live at the `unit` / `integration` pyramid layer (real synthesized `git` repos in `$TMPDIR`, zero network calls, zero e2e needed).

### Root Resolution & Layout Matrix (`integration`)
- **T-L1 (Normal main clone + linked worktree + Concierge masked config):** Given a normal non-bare clone (`core.bare=false`), when `create` runs from main, then `LOCAL_ROOT == SHARED_ROOT == canonical(main)`, `IS_BARE=false`, `soleur.mainworktree` is pinned in `.git/config`, create returns rc=0 with porcelain `-z` registration and zero verify/lease failure markers; when `create` subsequently runs from the linked worktree, `LOCAL_ROOT == linked`, `SHARED_ROOT == main`, `WORKTREE_DIR == main/.worktrees`, new worktree lands under `main/.worktrees/<name>` (zero nesting under linked worktree), linked `.gitignore` is byte-identical, and `main/.gitignore` has `.worktrees`. Also verify masked `.git/config` (`ln -s /dev/null`) on a normal main clone skips `_pin_shared_mainworktree` non-fatally with zero `SOLEUR_GIT_CONFIG_TARGET_MASKED` wedge.
- **T-L2 (Unpinned non-bare linked worktree — normal & clean `core.bare=false` bare-in-`.git`):** Given a linked worktree created by raw `git worktree add` without `soleur.mainworktree` pinned (both normal clone and `bare-in-.git` with `core.bare=false`), when any mutating verb (`create`, `feature`, `copy-env`, `cleanup`, `cleanup-merged`) runs from the linked worktree, then it exits nonzero before its first write, emits `SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned verb=<v> mode=refused` + stdout remedy, creates no `.worktrees`, and leaves an outside sentinel intact; after pinning `soleur.mainworktree`, `create` succeeds under `SHARED_ROOT/.worktrees` (Case 23 pinned arm).
- **T-L3 (Genuine bare & bare-in-`.git`, `core.bare=true`, healthy + poisoned self-heal):** Given genuine bare (`repo.git`), clean bare-in-`.git`, and poisoned bare-in-`.git` (with `extensions.worktreeConfig=true`), when sourced or invoked from root or linked worktree, then `SHARED_ROOT` resolves via validated bare porcelain `-z`, `IS_BARE=true`, ADR-173 config bytes/polarity hold, `create`/`feature` (Cases 9, 13, 18) return rc=0 with porcelain `-z` registration, and genuine bare skips `.gitignore` creation with `SOLEUR_WORKTREE_GITIGNORE_SKIPPED reason=genuine-bare-admin-dir`.
- **T-L4 (`--separate-git-dir` with admin path ending `/.git` AND not ending `/.git`, before/after pinning):** Given both `git init --separate-git-dir "$T/decoy/.git" "$T/real"` (with a same-device outside sentinel in `$T/decoy`) and `git init --separate-git-dir "$T/admin-dir" "$T/real2"`:
  - From linked worktree BEFORE pinning: mutating verbs refuse nonzero with `SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned ... mode=refused`, neither `$T/decoy` nor `$T/admin-dir` is touched, and outside sentinels stay intact.
  - From main checkout (`$T/real` / `$T/real2`): `create` resolves `SHARED_ROOT == canonical($T/real)`, writes `soleur.mainworktree`, creates under `$T/real/.worktrees/<name>` (never `$T/decoy` or `$T/admin-dir`).
  - From linked worktree AFTER pinning: `SHARED_ROOT == canonical($T/real)`, `LOCAL_ROOT == canonical(linked)`, `create` succeeds under `$T/real/.worktrees/<name>`.
  - Invalid pins (pointing to `$T/decoy`, to another repo, to the linked worktree itself, relative path, CR/LF, missing dir): refused nonzero with `reason=mainworktree-pin-invalid`.
- **T-L5 (Spaces, glob characters & symlinked parent above `S_phys`):** Given a repo under a symlinked parent root whose path contains spaces and glob characters (`$TMP/link-root/dir with [a*b] space`), when `create`, `copy-env` (from worktree root and subdirectory), `list`, `cleanup_orphan_worktree_dirs`, and `cleanup-merged` run, then `S_phys` canonicalizes ancestors above the root and all operations succeed with exact physical direct-child paths and zero `[a*b]` subscript/glob errors.

### Physical Direct-Child Containment & SEC-01 Outside-Sentinel Matrix (`integration`)
Every destructive negative fixture below plants a **same-device outside sentinel** (`$OUTSIDE/sentinel.txt`) and asserts: (a) nonzero exit BEFORE mutation (including before `ensure_bare_config`, `_relocate_run_ledgers`, and KB archiving), (b) `SOLEUR_WORKTREE_CONTAINMENT_REFUSED` (or `SOLEUR_WORKTREE_ROOT_UNRESOLVED`) + no-mutation confirmation on stdout, and (c) `$OUTSIDE/sentinel.txt` byte-identical and intact:
- **T-C1 (Symlinked `.worktrees` root — live & dangling):** `.worktrees -> $OUTSIDE` and `.worktrees -> /nonexistent-target` tested across `create` (including re-entry arm!), `copy-env`, `verify_worktree_created` repair/cleanup fallback, `cleanup`, `cleanup_orphan_worktree_dirs`, and `cleanup_merged_worktrees`.
- **T-C2 (Symlinked ancestor / candidate link — live, dangling, trailing `/`):** `.worktrees/wt -> $OUTSIDE` (tested with and without trailing `/`, with and without `.git`) across `create`, `copy-env`, `verify_worktree_created` repair/cleanup fallback, `cleanup`, `cleanup_orphan_worktree_dirs`, and `cleanup_merged_worktrees`; also two-candidate batch (compliant first child + symlink second child).
- **T-C3 (Mountpoint at `.worktrees` or candidate):** Synthesized via `mount --bind` when unprivileged userns / `CAP_SYS_ADMIN` permits, PLUS deterministic `PATH`-prepended `stat` shim fixture intercepting `-c%m` on the target path so unprivileged CI runners exercise the real `_is_mountpoint_node` refusal branch end-to-end without skipping.
- **T-C4 (`worktrees-evil` prefix-sibling & out-of-root target):** Candidate at `$S_phys/.worktrees-evil/victim` or `$OUTSIDE/victim` passed to `verify_worktree_created` fallback, `cleanup_orphan_worktree_dirs` (tampered `WORKTREE_DIR`), and `cleanup_merged_worktrees` (registered sibling worktree outside `S_phys/.worktrees`).
- **T-C5 (Post-init swap / pre-mutation revalidation):** Valid `.worktrees` at script init, swapped to symlink `-> $OUTSIDE` before calling `cleanup_orphan_worktree_dirs` / `cleanup_worktrees` / `create_worktree` -> revalidation catches swap and preserves `$OUTSIDE/sentinel.txt`.
- **T-C6 (Symlinked `.gitignore` and symlinked `.env` / `.env.backup`):** `$S_phys/.gitignore -> $OUTSIDE/sentinel.txt`, live and dangling `$wt/.env -> $OUTSIDE/sentinel.txt`, and `$wt/.env.backup -> $OUTSIDE/sentinel.txt` -> refused nonzero with sentinel byte-identical.
- **T-C7 (`switch_worktree` traversal guard & leading-`-` branch refusal):** `switch ../../../etc` and `create -flag` refused nonzero; legitimate legacy-nested `switch ci/legacy` continues to work.

### Degraded Discovery & Ownership Matrix (`unit` / `integration`)
- **T-D1 (Failed / empty / malformed / relative / CR-LF / non-dir Git queries):** Stubbed `git` returning rc!=0, empty stdout, relative path, CR/LF-bearing path, or non-existent dir for `--show-toplevel`, `--absolute-git-dir`, `--git-common-dir`, or `worktree list --porcelain -z` -> every mutating verb exits nonzero before first write with `SOLEUR_WORKTREE_ROOT_UNRESOLVED ... mode=refused` (no `set -e` crash, no fallback to `$PWD` or `$GIT_ROOT/.worktrees`, outside sentinel intact).
- **T-D2 (Failed self-heal & global-flag verb parsing):** Unwritable `config.worktree` (Case 12) or symlinked `config.worktree` (Case 20): mutating verbs exit nonzero; approved read-only verbs (`list`, `ls`, `help`, `space-report`, empty command mapping to `verb=list`, AND `--yes list`, `--no-install space-report`) continue in marked degraded mode (`mode=degraded`), and `list` prints zero fallback worktrees and zero `Main repository:` / `Bare root:` claim. Hostile newline-bearing verb arg is sanitized in `verb=`.
- **T-O1 (`list_worktrees` ownership):** From linked worktree on branch `feat-x` while main checkout is on `main` (both with and without `.worktrees/` existing), `list` prints `Main repository:` with `Branch: main` and `Path: $SHARED_ROOT`, and prints `Current worktree:` separately with `Branch: feat-x` and `Path: $LOCAL_ROOT`.

### `resolve-git-root.sh`, Telemetry & Mutation Tests (`unit` / `integration`)
- **T-R1 (`resolve-git-root.sh`):** Normal main/linked (unpinned still passes Test 9; pinned uses `soleur.mainworktree`), genuine bare root (including unborn bare repos Tests 2 & 10) & linked worktree of genuine bare repo, bare-in-`.git`, `--separate-git-dir` main checkout (both ending and not ending in `/.git`), `--separate-git-dir` linked worktree (pinned resolves real checkout; unpinned non-`/.git` returns 1), symlinked root canonicalized via `pwd -P`, zero leaked `_resolve_*` vars on both rc=0 and rc=1 paths, shell options unchanged under caller `set -euo pipefail`.
- **T-T1 (`git-lock-marker-telemetry.test.ts`):** `SOLEUR_WORKTREE_ROOT_UNRESOLVED mode=refused` -> `wedged: true`; `mode=degraded` (incl. `[warn] ` prefix) -> `wedged: false`; `SOLEUR_WORKTREE_CONTAINMENT_REFUSED` (incl. `[error] ` prefix) -> `wedged: true`; `SOLEUR_WORKTREE_GITIGNORE_SKIPPED` -> `wedged: false`; directory-walking drift guard passes with zero unmatched markers.
- **T-M1 (Mutation tests):** Sandbox mutations of (1) deleting Case 23, (2) restoring `5dd8c2c` suffix-strip override, (3) disabling `_validate_shared_worktree_dir`, (4) disabling `_validate_worktree_child_path` / symlink check, (5) disabling pre-mutation revalidation, and (6) pointing `ensure_gitignore` back to `GIT_ROOT` MUST each fail the test suite with explicit diff-verified mutation landing (`cmp -s` / exact needle count).

## References

- Issue `#14419` (target P1 repair), `#14081` (Ref only), `#14414` (revert vehicle `e99f77feb71dcc22489c40921b0081fa6bb8dd0a` rejecting `5dd8c2ca882b8ee7a7a0da6e4f59e7e23c3629dc`), `#13943` (Ref only, out of scope).
- `knowledge-base/engineering/architecture/decisions/ADR-099-git-surface-topology.md`
- `knowledge-base/engineering/architecture/decisions/ADR-173-bare-config-polarity-for-linked-worktrees.md`
- `knowledge-base/project/specs/feat-one-shot-14419-worktree-root-containment/decision-challenges.md`
