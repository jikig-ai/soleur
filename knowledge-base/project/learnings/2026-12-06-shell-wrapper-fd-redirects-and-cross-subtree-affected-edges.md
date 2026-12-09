---
title: "Shell wrapper FD redirects, env-hijack guards, and cross-subtree affected edges"
date: 2026-12-06
category: shell-patterns
tags: [shellcheck, flock, bash, test-harness, affected-tests, suite-durations]
module: plugins/soleur/scripts/lib/shellcheck-polite.sh
pr: 13637
---

# Learning: shell wrapper FD redirects, env-hijack guards, and cross-subtree affected edges

## Problem

While building the shared dual-mode polite `shellcheck` wrapper (`plugins/soleur/scripts/lib/shellcheck-polite.sh`) and making `review-scan-gate.sh` load-aware (#13636 / PR #13637), four subtle shell and repo-test-harness traps surfaced during implementation and review:

1. Writing `exec 9>&- 2>/dev/null` without braces permanently redirects FD 2 of the current shell to `/dev/null`, silently discarding all later stderr diagnostics in sourced callers.
2. Sourced bash libraries guarded only by `if [[ -n "${_LOADED:-}" ]]; then return 0; fi` can be bypassed by an exported env var or `BASH_FUNC_*%%` function definition inherited from the environment.
3. Three-level `REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"` paths in `plugins/soleur/test/*.test.sh` do not auto-derive `--affected` edges for files outside `plugins/soleur/` because `scripts/test-all.sh` `_affected_edge_token`'s single-pass D1 regex resolves only the inner `$(cd ...)` and falls through to the greedy `$_fdir` fallback on the outer `$(cd ...)`.
4. Writing a measured seed weight with source column `floor` in `scripts/suite-durations.tsv` is a no-op: `scripts/regenerate-shard-manifest.py` ignores `floor` rows during packing and re-assigns `floor_ms`.

## Solution

1. **Brace FD redirects on `exec`:** Always write `{ exec 9>&-; } 2>/dev/null || true` and `{ exec 9>>"$lock_file"; } 2>/dev/null` so the `2>/dev/null` applies only to the compound command, not the rest of the shell process. Pin stderr liveness in a unit test.
2. **Pin include guards to `$$` and clear ambient functions:** Set `_SOLEUR_SHELLCHECK_POLITE_LOADED="$$"` (rejecting `declare -p` attributes containing `x`), `unset -f` library functions before sourcing, and gate `EXIT` cleanup on a local `_POLITE_LOADED=1` flag.
3. **Declare explicit `AFFECTED_*_PATHS` for cross-subtree test suites:** When a `plugins/soleur/test/*.test.sh` verifies callers in `scripts/` or `apps/`, declare `AFFECTED_<LABEL>_PATHS` in `scripts/lib/test-affected-paths.sh` (including self-inclusion) and verify the array entries exist.
4. **Use `estimate` for seeded weights in `scripts/suite-durations.tsv`:** Use `estimate` (not `floor`) for locally measured weights of new suites so `regenerate-shard-manifest.py` preserves them without polluting measured-only CI medians.

## Key Insight

Bash `exec` without a command modifies the shell's own file descriptors for the remainder of the process, and test-harness invariants (`--affected` edge selection, `suite-durations.tsv` source tags, and `fixture-scan.py` `assert_fixture_dir`) only protect what you verify against the real consumer script—not what a comment asserts.

## Session Errors

1. **Bare `exec 9>&- 2>/dev/null` in `shellcheck_polite_lock_release` permanently redirected FD 2 (stderr) to `/dev/null`.** Recovery: wrapped in `{ exec 9>&-; } 2>/dev/null || true` and added T13 `stderr-still-open` assertion. **Prevention:** Always brace FD-modifying `exec` redirections (`{ exec ...; } 2>/dev/null`) and assert stderr remains writable after calling library teardown helpers.
2. **Test harness wrote stub through a symlink to `/usr/bin/find` (`cat > "$d/bin/find"`).** Recovery: added `rm -f "$d/bin/find"` before writing the stub. **Prevention:** Always `rm -f` a target path in a temp `$arm/bin/` directory before redirecting a stub into it when `new_arm` populates symlinks.
3. **`env -i` test arms placed env var assignments before `env -i`, wiping them.** Recovery: moved `SOLEUR_SHELLCHECK_LOCK_DIR` and `T14C_LOG` after `env -i`. **Prevention:** Put every preserved env var as an operand after `env -i`, never as a shell prefix before it.
4. **Comment in `shellcheck-polite.test.sh` tripped `lint-orphan-test-suites.sh` repo-wide-idiom classifier.** Recovery: rephrased the comment to omit literal `git ls-files / find . / grep -r` tokens. **Prevention:** Run `scripts/lint-orphan-test-suites.sh` whenever adding a new test suite under `plugins/soleur/test/`.
5. **`fixture-scan.py --rule relative` flagged split `sh_out` binding, `: >>"$lock_file"`, and unguarded `cat >"$d/bin/sleep"`.** Recovery: moved `sh_out` immediately after `mktemp -d`, used atomic `umask 077` around `{ exec 9>>"$lock_file"; }`, and added `assert_fixture_dir "$d"`. **Prevention:** Run `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative` on every new or edited `.sh` file before committing.
6. **Fixed `sleep` synchronization in `review-scan-gate.test.sh` flaked under host load and raced `_read_load1`.** Recovery: replaced fixed sleeps with event-driven sentinel files (`lock.held`, `waiting.flag`, and `load.waiting` touched by a `write_sleep_sentinel` `$arm/bin/sleep` stub). **Prevention:** Synchronize concurrent shell test coordinators on sentinel files touched by the exact code path under test, never on wall-clock sleeps.
7. **`IFS= read -r -n 64 v _` prevented whitespace splitting of `/proc/loadavg` in `_read_load1`.** Recovery: dropped `IFS=` so `read` splits the first loadavg field cleanly. **Prevention:** Never prefix `IFS=` when using `read` to split fields on whitespace; test with real multi-field `/proc/loadavg` strings.
8. **Fix Round 1 used `floor` instead of `estimate` in `scripts/suite-durations.tsv` and relied on auto-derivation for 5 cross-subtree callers in `ROUTED_CALLERS`.** Recovery: changed column 3 to `estimate` and declared `AFFECTED_PLUGINS_SOLEUR_TEST_SHELLCHECK_POLITE_TEST_SH_PATHS` in `scripts/lib/test-affected-paths.sh`. **Prevention:** Verify both `regenerate-shard-manifest.py` dry-run output and `test-all.sh`'s edge resolution whenever adding a new test suite that checks files outside its own directory.
9. **CLI flag mismatches (`prepush-secret-scan.sh --range`, `pipeline-tally.sh add`) and running `completion-floor.sh --phase review` after `--fix-round` trailer.** Recovery: re-ran with `--base` / `incr`; confirmed `Reviewed-Coverage: full 9/9 agents` on `dc1eaad6f6`. **Prevention:** Run `completion-floor.sh --phase review` immediately after emitting the main panel trailer, before emitting any `--fix-round` trailer.
