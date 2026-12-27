---
title: Selection-cache negative controls need file-mode seed parity ($- drift) and unset-array guards under set -u
date: 2026-12-21
category: engineering
tags: [ratchet-lane, selection-cache, bash-set-u, dollar-hyphen, test-fixtures, pre-push]
symptoms:
  - "Pre-seeded selection cache negative control silently misses live runner key when seeder shell flags ($-) drift from bash scripts/test-all.sh (huB or bash -c ehuBc vs file-mode ehuB)"
  - "(( ${#SUITE_GLOBS[@]} > 0 )) aborts under set -u when SUITE_GLOBS is unset or empty on Bash 3.2"
  - "Clean-tree fixture repo fails _sc_store TOCTOU check when cold derive writes untracked .soleur/cache/affected-derive/v1/"
module: scripts
synced_to: []
component: test_runner
problem_type: test_failure
resolution_type: code_fix
root_cause: test_seed_env_parity_and_bash_set_u
severity: medium
---

# Learning: Selection-cache negative controls need file-mode seed parity (`$-` drift) and unset-array guards under `set -u`

## Problem

While implementing and reviewing PR #14477 (`#14437`: window-peak overload sampling, shared tree-keyed selection cache `scripts/lib/test-selection-cache.sh`, `test-affected-kb-consumers.test.sh` signal-exit traps, and `--print-selection` watchdog), three subtle bash testing and portability bugs surfaced across TDD and fix-round reviews:

1. **Vacuous negative control from `$-` shell-flag drift (inline subshell / `bash -c` vs script file):** `scripts/lib/test-selection-cache.sh` hashes `$-` inside `_sc_envfp` (mirroring `_ADC_ENVFP`). In fix-round 1, Row 10 seeded a pre-warmed `.sel` file using an inline `set -uo pipefail` subshell (`$-` = `huB`, missing `e`), and switching to `bash -euo pipefail -c` still diverges because `-c` inserts `c` into `$-` (`ehuBc`) while `bash scripts/test-all.sh` runs a script file (`ehuB`). Because the seeded key did not match the live runner's key, the negative control turned into an ordinary cache miss rather than proving precedence over a matching entry.
2. **Unset/empty array length under `set -u` (`(( ${#SUITE_GLOBS[@]} > 0 ))`):** After replacing five hardcoded glob patterns in `_sc_is_clean()` with `"${SUITE_GLOBS[@]}"`, the guard `(( ${#SUITE_GLOBS[@]} > 0 )) || return 1` passed all live tests (where `scripts/test-all.sh` defines `SUITE_GLOBS`) but aborts under `set -u` when `test-selection-cache.sh` is sourced standalone with `SUITE_GLOBS` unset (and on Bash 3.2 when the array is empty).
3. **Cold derive dirtying clean-tree test fixtures:** Minimal test repos created by `make_mini_repo` lacked `.soleur/` in `.gitignore`. A cold `--print-selection` run created `.soleur/cache/affected-derive/v1/` inside the fixture worktree, which tripped `_sc_store`'s pre-commit clean-tree TOCTOU check (`stored=0 reason=toctou`).

## Solution

1. **Match execution mode and pair every negative control with a positive HIT control:** In `scripts/lib/test-selection-cache.test.sh` Row 10, `seed_valid_sel()` now writes a temporary `.sh` script (`#!/usr/bin/env bash` + `set -euo pipefail`) and runs it via `env "${ENV_SCRUB[@]}" bash "$seed_sh"` (producing identical `ehuB` flags to `bash scripts/test-all.sh`), and Row 10 first proves that a normal `--print-selection` against that seeded file returns `SELECTION_CACHE ... result=hit` before asserting `runner-changed` and `_MIN_ALWAYS_ON_DECLARED` still fall back.
2. **Guard array existence before `${#ARR[@]}` under `set -u`:** Replace `(( ${#SUITE_GLOBS[@]} > 0 )) || return 1` with `[[ -n "${SUITE_GLOBS[*]+x}" ]] && (( ${#SUITE_GLOBS[@]} > 0 )) || return 1`, and add a standalone `set -euo pipefail; unset SUITE_GLOBS; _sc_is_clean` regression check in Row 13 confirming clean `return 1` without aborting.
3. **Ignore `.soleur/` in clean-tree fixture repos:** Add `printf '.soleur/\n' > "$dir/.gitignore"` in `make_mini_repo` (matching the real repository's `.gitignore`) so the per-worktree derive cache does not appear as untracked dirt during selection-cache tests.

## Key Insight

Any test that pre-seeds a cache keyed on shell state (`$-`, `shopt`, `IFS`, locale) must invoke the seeder in the exact same execution mode (script file, not `bash -c`) as the live consumer and prove key parity with a positive `result=hit` control before trusting a negative control. Independently, any Bash 3.2 / `set -u` library function inspecting an array provided by its caller must guard existence with `${ARR[*]+x}` before taking `${#ARR[@]}` and test the unset-array path directly under `set -euo pipefail`.

## Session Errors

1. **Inline `CLAUDE_PLUGIN_ROOT=... bash "${CLAUDE_PLUGIN_ROOT}/..."` expanded empty:** Bash expands parameter references in a simple command before applying inline env prefixes.
   **Prevention:** Export `CLAUDE_PLUGIN_ROOT` on a prior statement (`export CLAUDE_PLUGIN_ROOT=... && ...`) in every fresh shell invocation.
2. **`make_mini_repo` lacked `.soleur/` in `.gitignore`:** Cold derive wrote `.soleur/cache/affected-derive/v1/` and tripped `_sc_store`'s clean-tree TOCTOU guard (`reason=toctou`).
   **Prevention:** Mirror repo-level cache `.gitignore` entries (`.soleur/`) when constructing minimal fixture repositories that assert clean-tree cache writes.
3. **POSIX async-list `SIGINT=SIG_IGN` in Row 15 signal-exit test:** Backgrounding a bash fixture with `&` caused the shell to ignore `INT`.
   **Prevention:** Spawn `SIGINT`-tested subprocesses via `python3` `subprocess.Popen(..., start_new_session=True)` with `try/finally` `os.killpg` teardown rather than bash `&`.
4. **`_sc_ensure_dir` ran `chmod 700` on pre-existing caller-supplied `SOLEUR_SELECTION_CACHE_DIR` before checking `-w`:** Loosened Row 12's `chmod 500` read-only override fixture.
   **Prevention:** Check `-O` and `-w` before mutating permissions, and never `chmod` pre-existing caller-supplied override parent directories.
5. **Trailing blank line in `ADR-242` amendment triggered `markdownlint-cli2` (`MD012`):** Caught locally and fixed immediately.
   **Prevention:** Run `npx markdownlint-cli2` on every modified markdown file before committing.
6. **Copied `assert_fixture_dir()` drifted from `plugins/soleur/test/test-helpers.sh` (`SC2182` / extra `"$1"` on root-refusal `printf`):** Triggered 4 `fixture-relative-assert` sites and `fixture-dir-operand-assert` drift.
   **Prevention:** Copy `assert_fixture_dir()` byte-for-byte from `plugins/soleur/test/test-helpers.sh` and run `fixture-relative-assert.test.sh` + `fixture-dir-operand-assert.test.sh` before pushing new shell tests.
7. **Row 10 `seed_valid_sel()` initially ran under `set -uo pipefail` (`$-` = `huB`, missing `e`), and `bash -euo pipefail -c` also drifts (`ehuBc` vs live `ehuB`):** Rendered the negative-control cache seed vacuous until caught and fixed in fix-round 2. (Null guardrail check: no static lint detects seeder-vs-live `$-` drift; a positive HIT control in the same test row is the durable runtime guard.)
   **Prevention:** Seed cache fixtures via script-file execution under `ENV_SCRUB` and pair every cache-precedence negative control with a positive `result=hit` control using the exact same seeded file.
8. **`(( ${#SUITE_GLOBS[@]} > 0 ))` aborted under `set -u` when `SUITE_GLOBS` was unset (or empty on Bash 3.2):** Caught by fresh-eyes verification pass after fix-round 2. (Null guardrail check: `shellcheck` does not catch unset-array `set -u` aborts; direct unit testing under `set -euo pipefail` with `unset ARR` is the durable guard.)
   **Prevention:** Always guard caller-provided arrays with `[[ -n "${ARR[*]+x}" ]]` before `${#ARR[@]}` and add an explicit `set -euo pipefail; unset ARR` unit test case.
9. **Passed newline-joined `--files "$FILES"` to `review-scan-gate.sh` and left stray untracked file `24` in the worktree:** `review-scan-gate.sh` expected positional file arguments (`unscannable-path`); stray `24` was noticed via `git status --short` and removed before committing.
   **Prevention:** Pass positional file paths to `review-scan-gate.sh` and check `git status --short` before every commit.
