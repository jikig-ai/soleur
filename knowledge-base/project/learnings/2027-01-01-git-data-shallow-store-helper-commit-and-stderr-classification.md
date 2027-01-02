---
title: "Git-data shallow-store helper commit, flag allowlists, and structural stderr abort classification (#15060)"
date: 2027-01-01
category: architecture-and-security
module: apps/web-platform/server/git-data-replication
issue: "#15060"
pr: "#15119"
tags:
  - git-data
  - shallow-clone
  - git-auth
  - stderr-classification
  - review-discipline
---

# Learning: Git-data shallow-store helper commit, flag allowlists, and structural stderr abort classification (#15060)

## Problem

1. **Shallow-store save refusal (`#15060`):** The shared `git-data` bare store is intentionally shallow (ADR-099). When a workspace merges a branch forked below the store's oldest commit, `git push` assumes the store holds full ancestry of every advertised tip and sends deltas against objects the store never had (`remote: fatal: pack has N unresolved deltas` / `missing necessary objects`). Furthermore, `git-receive-pack` only persists the first ref of a push that adds a shallow boundary.
2. **Argv validation bypass class:** Initial guard checks in `git-auth.ts` (`shallowFileBody`) and `git-data-replication.ts` (`transport` Guard 2 chokepoint) filtered push flags via `.filter((a) => !a.startsWith("-"))`. That silently dropped ref-widening flags (`--tags`, `--follow-tags`, `--all`, `--mirror`), separate-value flags (`-o <v>`), and post-`--` dash-prefixed tokens.
3. **Prefix-denylist treadmill on git stderr classification:** Classifying git push refusals from `err.stderr` faced agent-writable `.git/config` multiline value echoing. Enumerating git's `die()`/`error()` config-parse prefixes one by one (`LOCAL_CONFIG_ERR_RE`) missed sibling config callbacks (`bad push.recursesubmodules argument`, `unknown fetch negotiation algorithm`, `error: invalid color value`, `error: unknown hint type for 'core.disambiguate'`) and risked non-fatal `warning:` lines masking genuine remote failures.

## Solution

1. **Single-ref helper commit (`carry`) with temporary `GIT_SHALLOW_FILE`:**
   - Added typed `pushShallowFile` to `hostGitInvocation` (`apps/web-platform/server/host-git.ts`), restricted strictly to `sub === "push"` with an absolute non-NUL path and workspace `cwd`, excluded from `ALLOWED_EXTRA_ENV`.
   - Added `shallowBoundaries` and three `-c push.*` overrides (`push.recurseSubmodules=no`, `push.followTags=false`, `push.gpgSign=false`) to `gitWithPrivateKeyAuth` (`apps/web-platform/server/git-auth.ts`), validated before writing the 0600 SSH private key to disk.
   - Added pure planner/builder/classifier module `apps/web-platform/server/git-data-push-carrier.ts`: pushes one helper commit to `refs/soleur/worktrees/<worktreeId>/carry` alone with the computed cut, runs today's rescue and per-ref CAS pushes unchanged, and deletes `carry` after clearing `backup-pending` using an empty shallow file (`shallowBoundaries: []`).
   - Added read-only Better Stack recovery follow-through probe `scripts/followthroughs/git-data-refused-saves-recovered-15060.sh` (enrolled with `autoclose=never` so partial-host confirmation keeps the hold on the remaining host).
2. **Closed push-flag allowlists + `--` end-of-options parsing:** Both `shallowFileBody` (`git-auth.ts`) and `transport`'s Guard 2 chokepoint (`git-data-replication.ts`) parse arguments past `subcommandOf(args)` with explicit `--` tracking, closed single-token flag regexes (`SAFE_SHALLOW_PUSH_FLAG_RE` / `--force-with-lease=` and `--push-option=`), sparse-array/NUL checks, and exact positional/refspec validation.
3. **Structural first-diagnostic local-abort check:** Replaced `LOCAL_CONFIG_ERR_RE` with `FIRST_DIAG_RE` (anchored with `[^\n\r\u2028\u2029]*` so JS `/m` never crosses `\u2028`/`\u2029`) + `isLocalAbort(stderr)`: any leading local `fatal:` or `error:` (excluding `CONNECTION_RE`, `LOCK_RE`, `DISCONNECT_FATAL_RE`, and `error: remote unpack failed: `) short-circuits to `"other"` / `stopsTheSave: false` / `helperCanCure: false`, with the non-fatal `warning:` multiline-config residual explicitly documented under ADR-050.

## Key Insight

- **Never parse git CLI flags with `.filter((a) => !a.startsWith("-"))`.** Always walk tokens with `subcommandOf`, `--` end-of-options state, and a closed allowlist of single-token flags.
- **Stop enumerating error prefixes after the first sibling escape.** Replace prefix denylists with a structural invariant (git's local `die()`/`error()` exits before talking to the remote, so the *first* diagnostic line distinguishes local aborts from remote responses — while explicitly exempting SSH disconnect-first races like `fatal: the remote end hung up unexpectedly` before `shallow.lock`, and terminating captures with `[^\n\r\u2028\u2029]*` whenever `/m` regexes inspect the captured slice).
- **`receive-pack` unpacks loose objects *before* failing on `shallow.lock`.** A real-git test for persistent `shallow.lock` must use a branch forked at a *non-root* commit whose missing parent prevents the fallback plain push from succeeding.

## Session Errors

1. **Unreproduced exact production delta count (4 vs 5/7 in replays) (forwarded from `session-state.md`)** — Recovery: accepted as open replay gap while proving exact refusal class on real git (`unpack-objects` and `index-pack`) and live Better Stack rows. — **Prevention:** Pin the failure mechanism (`unresolved delta` / `missing necessary objects`) and both git unpack paths rather than a pack-dependent delta count.
2. **Repair after failed helper and 100-tag cap deferred from plan replays (forwarded from `session-state.md`)** — Recovery: verified via AC9, AC13, AC19, and Phase 7.3 100-tag timing (8.3 s vs 30 s budget) on real git 2.47.3. — **Prevention:** Schedule live-repo timing checks explicitly in Phase 7 whenever a cap is chosen without prior measurement.
3. **`preflight-discoverability-test.test.ts` baseline entry required for new plan (forwarded from `session-state.md`)** — Recovery: added entry in task 0.1 and documented in the follow-through retirement note to keep it permanently because `G1` walks `plans/archive/`. — **Prevention:** Check `preflight-discoverability-test.test.ts` `G1` scope before writing retirement checklists that reference archived plans.
4. **Six failures in inherited `git-data-replication-old-fork-real-git.test.ts` (shallow `usual()` in full-store test, invalid `refs/keep`, root-commit `C1` unpacking before `shallow.lock`, `saveState.failedSaves` cross-test leak, stub `ssh -Q` missing `mlkem768x25519-sha256`, `seed 3` D3 old-ref `ls-remote` count)** — Recovery: fixed all 6 fixtures/assertions and cleared `saveState.failedSaves` in `__resetSaveShutdownForTest()`. — **Prevention:** Reset every module-level `Map`/`Set` in `__reset*ForTest()`, stub modern OpenSSH KEX in fake `ssh`, and fork `shallow.lock` fixtures from non-root commits.
5. **Vitest property assertion `expect("boundaries" in multi && multi.boundaries).toBeUndefined()` returned `false`** — Recovery: switched to `expect(multi).not.toHaveProperty("boundaries")`. — **Prevention:** Use `not.toHaveProperty(...)` instead of `&&` short-circuit expressions in Vitest assertions.
6. **`lint-shell-trace-credential-refusal.test.sh` hung under PTY (`curl -U*` prompting `/dev/tty`)** — Recovery: ran `test-all.sh` and credential-refusal shell suites under `setsid ... < /dev/null`. — **Prevention:** Always launch shell suites that invoke `curl -U*` detached from the controlling TTY (`setsid ... < /dev/null`).
7. **Flag-filtering bypass `.filter((a) => !a.startsWith("-"))` in `shallowFileBody` and duplicated in `transport` Guard 2 chokepoint** — Recovery: structurally replaced both with closed push-flag allowlists, `--` tracking, and exact positional/refspec validation. — **Prevention:** Never validate git argv by stripping `-`-prefixed tokens; reuse closed flag allowlists and `--` end-of-options state at every chokepoint.
8. **Three-round prefix-denylist treadmill on `LOCAL_CONFIG_ERR_RE` + `\u2028` `/m` capture mismatch** — Recovery: replaced the denylist with structural `FIRST_DIAG_RE` (`[^\n\r\u2028\u2029]*`) + `DISCONNECT_FATAL_RE` + `isLocalAbort`, documenting the ADR-050 `warning:` residual. — **Prevention:** Switch to a structural invariant on the first sibling escape, and always exclude `\r\u2028\u2029` from single-line captures fed into `/m` regexes.
9. **Vacuous overflow `backlogRefusal` test assuming `GIT_DATA_MAX_DIFFERING_REFS=200` (actual `256`) and miscounting the Step 2 carried-tags retry** — Recovery: added 60 tags on `D200..D259` (`leftOut.size = 260 > 256`) and asserted `firstOverflowThrewMissing === true` on `postHelperTagCalls === 2` before failing call 3 with `connection`. — **Prevention:** Read chunk-size constants from source rather than memory, and assert that setup calls in multi-step failure tests actually threw the expected prerequisite error.
10. **Transient path/load friction (`plugins/soleur/scripts/format-lint-gate.py`, 16 s real-git timeouts under saturated parallel load, `git diff origin/main` vs `origin/main...HEAD`)** — Recovery: used exact script paths, ran heavy real-git Vitest suites with `--maxWorkers=2`, and used three-dot merge-base diffs (`origin/main...HEAD`). — **Prevention:** Bound parallel Vitest workers when running heavy real-git suites alongside shell batteries, and always use three-dot `origin/main...HEAD` for branch-scope checks.

## Tags
category: architecture-and-security
module: git-data-replication
