---
title: "Stage 2 KB Semantic Integration: --deps-dir Hydration, 0-Fork Passive Recall, Lock/Swap Atomicity, and Guard Vacuity"
date: 2026-12-02
category: engineering
tags:
  - kb-semantic
  - shell-hardening
  - test-design
  - sqlite
  - crash-consistency
  - security
issue: 13310
pr: 13344
adr: ADR-337
---

# Stage 2 KB Semantic Integration: `--deps-dir` Hydration, 0-Fork Passive Recall, Lock/Swap Atomicity, and Guard Vacuity

## Context

Issue `#13310` (PR `#13344`, `ADR-337`) wired `kb-search --semantic` and passive phase-boundary recall hooks (`brainstorm`, `plan`, `work`, `review`, `learnings-researcher`) onto the Stage 1 offline hybrid engine shipped in PR `#13281`, while leaving all 4 offline-core modules under `plugins/soleur/lib/kb-semantic/` untouched and shipping lockstep legal notices and atomic register-strict brand/blog copy.

## Root Causes & Reusable Solutions

### 1. Symlink & Override Symmetry Across Wrapper + CLI Layers
- **Problem:** `kb-semantic-recall.sh` initially checked `-L` only on top-level `$INSTALL_DIR`, `node_modules`, and `.soleur-package-lock.sha256`, letting nested symlinks (`@huggingface`, `@huggingface/transformers`, `package.json`, or in-repo `node_modules`) fall through soft `! -L` conditionals into `DEPS_TIER="missing"` (silent exit `0`). Similarly, `--explicit` omitted `--deps-dir` when `DEPS_TIER == "missing"`, allowing bare `import("@huggingface/transformers")` to bypass `SOLEUR_KB_SEMANTIC_INSTALL_DIR` into in-repo `node_modules`.
- **Solution:** Enforce `-L` fail-loud (`E_SYMLINK_REFUSED`) on every checked segment of both `$INSTALL_DIR` and in-repo `$LIB_DIR/node_modules`, plus model-dir symlinks in both passive and `--index` modes. In `--explicit`, pass `--deps-dir "$SCRATCH_DIR/missing-deps"` whenever `DEPS_TIER == "missing"` so `initOptionalEmbedder()` runs fail-loud weight verification first and then degrades deterministically via `ERR_MODULE_NOT_FOUND`.

### 2. Crash-Consistent Dependency Swap & ABA-Free Stale-Lock Reclamation
- **Problem:** Deleting `NM_OLD` before `STAMP_OLD` and writing `STAMP_TMP` after deleting `NM_OLD` created an unrecovered half-state (`NM` + `STAMP_OLD`, no `NM_OLD`, no `LOCK_STAMP`) that aliased pre-swap V1 with post-swap V2 and risked `ENOSPC` after V1 was destroyed. Concurrent stale-lock contenders also raced on `mv "$LOCK_DIR"` (ABA eviction of a newly acquired live lock), `file_mtime_epoch()` returned `0` on `stat` failure, and `tr '[:upper:]' '[:lower:]'` without `LC_ALL=C` can mis-fold ASCII `I` under Turkish locales.
- **Solution:** Pre-create and `chmod 0644` `$STAMP_TMP` before mutating `$LOCK_STAMP`/`$NM`; commit strictly in order `rm STAMP_OLD -> mv STAMP_TMP LOCK_STAMP -> rm -rf NM_OLD`; mirror `STAMP_OLD`-before-`NM_OLD` in Recovery 2 and add Recovery 3 (`NM && !NM_OLD && !LOCK_STAMP && STAMP_OLD`); serialize stale-lock eviction behind an `.hydrate.evict.lock.d` mutex that re-checks staleness inside the mutex; return non-zero from `file_mtime_epoch()` on `stat` failure; scrub npm/node env vars under `LC_ALL=C` and explicitly pin `NPM_CONFIG_REGISTRY=https://registry.npmjs.org/` and `NPM_CONFIG_STRICT_SSL=true`.

### 3. True 0-Fork Passive Bash, Base-10 Arithmetic, and Safe Watchdog Reaping
- **Problem:** Calling `$(strip_trailing_slashes ...)` and eager `$(cd "$(dirname ...)" && pwd)` forked 4–8 subshells before passive "0-fork" short-circuits. Bare `(( LIMIT < 1 || LIMIT > 50 ))` parsed leading zeros as octal (`08`/`09` crashed; `060` passed as octal 48 and forwarded `60`). `timeout` without `-k 2` hung on `SIGTERM`-ignoring native ONNX children, and the Perl watchdog lacked `INT`/`TERM`/`HUP` handlers (orphaning the child process group when cancelled).
- **Solution:** Return via `REPLY` in `strip_trailing_slashes()`, derive `PLUGIN_ROOT` via pure-bash parameter expansion on absolute paths, normalize integer CLI/env inputs via `$((10#$VAR))`, strip `[.,]` on `$EPOCHREALTIME` for comma-decimal locales, pass `-k 2` to `timeout`/`gtimeout` (normalizing `137 -> 124` only when elapsed `SECONDS >= secs`), and install `INT`/`TERM`/`HUP` group-reap handlers + `EINTR` `waitpid` loops in the Perl fallback.

### 4. Store vs. Embedder Error Isolation & Pre-Store Integrity Validation
- **Problem:** `openStore()` ran before `initOptionalEmbedder()`, creating `.soleur/` before failing loud on tampered weights or bad `--deps-dir`. `wrapStoreAsync()` also wrapped embedder calls, letting embedder `EACCES`/`EPERM`/`EROFS` degrade silently as `E_READONLY_WORKSPACE`. And `closeSync(fd)` before `lstatSync`/`renameSync` unpinned the staging inode while a loop back-edge tripped Semgrep `js-file-system-race-sync-check-then-read`.
- **Solution:** Check `isBareGitRepo()` -> `resolveModelDir()` -> `initOptionalEmbedder()` before `openStore()`; isolate embedder errors with `protectEmbedderErrors()` (`E_EMBEDDER_FAILED`); extract `downloadAndStageWeightFile()` keeping `fd` open across `fstatSync`/`lstatSync`/`renameSync` and clearing `createdTmp = false` before throwing on tamper.

### 5. Eliminating Test & Stub Vacuity on Guards
- **Problem:** Weak assertions (`rc == 0 && -z out` on a hanging stub, substring checks on `SCOPE_PREFIXES`, helper-only tests without `runCli()` wiring, fall-through stubs exiting `0` on unmatched `(mode, cmd)`, and stdout-only timeout sentinels discarded on `rc == 124`) let major implementation deletions stay green.
- **Solution:** Require file-backed startup + expiry sentinels (`STUB_HANG_MARKER`, `STUB_SURVIVED_MARKER`, `STUB_VERIFY_MARKER`), fail-closed stub `else { process.exit(1); }`, argv-validating stubs (`STUB_EXPECT_QUERY`, `STUB_EXPECT_DEPS_DIR`, exact `npm ci` argv), exact-set parsing of comment-stripped shell `case` arms, `runCli()` production-binding tests, and `env -u` isolation in probes.

## Session Errors

1. **Destination pre-validation order in `ensureModelWeights()`:** `!existing.isFile()` test threw `E_WEIGHT_SHA256_MISMATCH` on an earlier manifest file before checking `config.json`.
   - **Prevention:** Validate all destination paths before starting the first fetch or emitting `onBeforeFirstFetch`.
2. **Initial ShellCheck / `fixture-scan.py` lints on new scripts:** Extra `"$1"` on root arm of `assert_fixture_dir` (`SC2182`) and missing `assert_fixture_dir "$LIB_DIR"` inside `run_staged_install`.
   - **Prevention:** Copy `assert_fixture_dir` verbatim from `plugins/soleur/test/test-helpers.sh` and run `shellcheck -s bash` + `fixture-relative-assert.test.sh` + `fixture-dir-operand-assert.test.sh` immediately after authoring shell scripts.
3. **`probe-kb-semantic-stage2.sh` `REPO_ROOT` precedence bug (`|| ... && pwd`):** Printed a two-line `REPO_ROOT` when `git rev-parse` succeeded.
   - **Prevention:** Always write multi-line `if [[ -z "$VAR" ]]; then ... fi` fallbacks instead of chaining `||` and `&&`.
4. **`test-affected-kb-consumers.test.sh` fixture & 1-hop violations:** Bare `"knowledge-base/..."` test literals and a 1-hop ref to `scripts/learning-retrieval-bench.sh` in `kb-search-lockstep.test.sh` tripped the dropped-consumer ratchet.
   - **Prevention:** Prefix all fixture KB variables/paths with `fixture`/`sandbox` and keep checks on a script with KB refs inside that script's own test suite (`scripts/learning-retrieval-bench.test.sh`).
5. **Semgrep loop back-edge hit (`kb-semantic-cli.mjs:604`):** `lstatSync(tmpPath)` at loop bottom matched `openSync(tmpPath)` at loop top.
   - **Prevention:** Extract per-iteration staging/rename bodies into a standalone helper function so static race detectors see linear `open -> fstat -> lstat -> rename` ordering.
6. **Wrapper symlink/octal/fork/explicit-fallback defects surfaced by 14-seat review:** Caught across 7 converging seats and closed inline.
   - **Prevention:** Enumerate every path segment for `-L`, normalize integer inputs with `10#`, use `REPLY` helpers on 0-fork paths, and pair every `"falling back to lexical search"` banner with an executable fallback path in `SKILL.md`.
7. **Hydration crash-consistency, ABA lock eviction, and locale-sensitive `tr`:** Caught by `data-integrity-guardian`, `security-sentinel`, and Coverage Consult.
   - **Prevention:** Trace every SIGKILL crash point between two `mv`/`rm` steps, serialize stale-lock eviction behind a dedicated mutex that re-reads staleness, and prefix `tr` with `LC_ALL=C`.
8. **Vacuous watchdog, `--no-embed-sync`, `SCOPE_PREFIXES`, and CLI stub fall-through assertions:** Caught by `test-design-reviewer`, `structural-enumeration`, and `fresh-eyes-verifier`.
   - **Prevention:** End every programmable test stub with a fail-closed `else` exit `1` and use file-backed positive/negative execution markers whenever the SUT discards child stdout.
9. **`run-health-emit.sh` invoked with `--step` instead of `--phase`:** Immediately corrected on retry.
   - **Prevention:** Check CLI flags before chaining helper invocations.
10. **`ro-cache-ws` read-only test chmodded `kb-semantic` instead of `.soleur/cache`:** Owner `chmodSync(0o700)` inside `paths.mjs` restored write bits on the leaf directory.
   - **Prevention:** Chmod the non-leaf parent (`.soleur/cache`) read-only so `mkdirSync` fails with `EACCES` even when owned by the test UID.
