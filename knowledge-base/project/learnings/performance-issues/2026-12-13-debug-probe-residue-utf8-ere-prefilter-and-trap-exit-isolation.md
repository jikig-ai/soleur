---
title: UTF-8 POSIX ERE Prefiltering, Emit-Anchored Exclusion Controls, and Signal-Trap Exit Isolation
date: 2026-12-13
module: CI Test Suite
problem_type: performance_issue
component: tooling
symptoms:
  - "plugins/soleur/test/debug-probe-residue.test.sh spiked to 54.3-54.6s on slow GitHub Actions VMs (6.4x vs 8.3-9.4s fast VMs), putting its 5-run median at 9,449ms (94.5% of LOCAL_FAST_CAP_MS=10000)"
  - "Local profiling showed 53.3s user CPU (18.55s real) scanning 9,785 tracked files with UTF-8 glibc POSIX ERE without -I"
  - "Review caught two test/cleanup bugs: an unanchored env-read negative left P2_LINE_EXCLUDE vacuously untested, and a combined EXIT INT TERM trap swallowed SIGTERM without exiting"
root_cause: unprefiltered_utf8_ere_scan
resolution_type: optimization
severity: medium
tags: [bash, git-grep, lc-all-c, performance, ci-speed, follow-through, signal-traps, testing]
category: performance-issues
---

# UTF-8 POSIX ERE Prefiltering, Emit-Anchored Exclusion Controls, and Signal-Trap Exit Isolation

## Problem

During the K=12 `test-scripts` shard rebalance (issue #13849 / PR #13877), `plugins/soleur/test/debug-probe-residue.test.sh` exhibited severe bimodal runtime on green `merge_group` runs (`8.3-9.4 s` on fast VMs vs `54.3-54.6 s` on slow VMs), leaving its committed median at `9,449 ms` against `LOCAL_FAST_CAP_MS=10000` (`ALWAYS_ON_SUITES`).

## Investigation

Profiling locally across 9,785 tracked files (with `-I` prohibited by ADR-230 so NUL-byte and `-diff` files are never skipped) showed that glibc POSIX ERE under `en_US.UTF-8` burned `53.27 s` user CPU (`14.26 s` P1 + `41.06 s` P2). Noisy 2-vCPU CI runners stretched that CPU burn to `~54.5 s` wall clock.

## Solution

1. **Two-stage `LC_ALL=C` fixed-string prefilter (CTO ruling Item 1, Option B):**
   - Stage 1 runs `LC_ALL=C git grep --no-color -z -F -li -e '[DEBUG-'` for P1 (6 candidates, `0.087 s`) and `LC_ALL=C git grep --no-color -z -F -l -e 'DEBUG'` for P2 (79 candidates, `0.169 s`), capturing Stage 1 exit status fail-closed via `exec {pre_fd}< <(...)` + `wait "$pre_pid"` (`rc > 1 -> exit 2`).
   - Stage 2 runs bounded chunks (`CHUNK_SIZE=500`) of `LC_ALL=C git --literal-pathspecs grep --no-color` over the literal candidate paths (preserving no-`-I` / NUL-byte / `-diff` coverage and `color.ui=always` safety).
   - Combined user CPU dropped from `53.27 s` to `0.37 s` (~143x speedup; full 11-row suite ~`0.58-2.7 s` locally).
2. **Post-merge 5-run `merge_group` follow-through probe (CTO ruling Item 2, Option 2B):**
   - Enrolled `scripts/followthroughs/debug-probe-residue-budget-13882.sh` + `.test.sh` gated on PR #14120 `merged_at` (`EFFECTIVE_CUTOFF = max(SOLEUR_FT_EARLIEST, merged_at)`), with preferred-leg-first sticky downloads, `MAX_ZIP_DOWNLOADS=60`, `select(.expired != true)`, `-(.id)` re-run tie-breaking, and live 3-column `tmp_delta=` parsing.
3. **Emit-anchored negative control & signal-trap exit isolation:**
   - Added `n-emit-env-read.ts` (`console.log("flag", process.env.<M>);`) so Stage 2 matches it and `P2_LINE_EXCLUDE` (`:[0-9]+:.*process\.env\.SOLEUR_[A-Z_]*DEBUG`) actively drops it (proving both partial filtering and full-drop `grep_rc=1 -> CLEAN`).
   - Replaced combined `trap 'rm -rf -- "$WORK"' EXIT INT TERM` with separate `trap 'rm -rf -- "$WORK"' EXIT`, `trap 'exit 130' INT`, and `trap 'exit 143' TERM` so `SIGTERM` under `timeout -k 10` exits immediately and runs cleanup once.

## Session Errors

1. **Backtick-wrapped Class tokens in `decision-challenges.md`:** The planning subagent wrote `` `technical` `` and `` `taste` `` instead of bare `technical` / `taste`, causing `technical-ruling-gate.sh --branch` to exit 1 (`bad-class`). Fixed before implementation; caught cleanly by the deterministic gate.
   - **Prevention:** Write bare enum tokens (`technical`, `taste`, `operator (<category>)`) in `decision-challenges.md` tables and run `technical-ruling-gate.sh --branch` immediately after planning.
2. **ShellCheck SC2097/SC2098 on inline env assignment:** `PATH="$FIXTURE_DIR/bin:$PATH" FIXTURE_DIR="$FIXTURE_DIR"` triggered SC2097/SC2098 in `debug-probe-residue-budget-13882.test.sh`; fixed by invoking `env "PATH=..." "FIXTURE_DIR=..."`.
   - **Prevention:** Use `env "VAR=..."` whenever one command-prefix assignment expands a variable assigned in the same prefix.
3. **CLI flag mismatches on local lint invocations:** Invoked `lint-trap-tempfile-ownership.py --baseline` (takes paths/`--changed`, not `--baseline`) and `fixture-scan.py --rule dir-operand` (takes `--rule operand`). Fixed immediately from usage output.
   - **Prevention:** Check each linter's `run_suite` line in `scripts/test-all.sh` or `--help` before batching ad-hoc invocations.
4. **Vacuous `P2_LINE_EXCLUDE` control on unanchored negative fixture:** `n-env-read.ts` lacked an emit call-form, so Stage 2 rejected it before `grep -vE "$P2_LINE_EXCLUDE"` ever ran; caught by `test-design-reviewer` and `code-quality-analyst` and fixed by adding emit-anchored `n-emit-env-read.ts` plus anchoring `P2_LINE_EXCLUDE` past `:<lineno>:`.
   - **Prevention:** Whenever a guard has a downstream exclusion stage (e.g., `grep -vE`), ensure at least one negative fixture matches the upstream predicate so deleting the exclusion turns the control RED.
5. **Combined `EXIT INT TERM` trap swallowed `SIGTERM` without exiting:** `trap 'rm -rf -- "$WORK"' EXIT INT TERM` in `debug-probe-residue-budget-13882.sh` deleted `$WORK` on `SIGTERM` and continued the loop instead of exiting under `timeout -k 10`; caught by the ADR-267 fix-round seat and fixed by splitting `EXIT` cleanup from `INT` (`exit 130`) / `TERM` (`exit 143`).
   - **Prevention:** Never attach a non-exiting cleanup handler to `INT` or `TERM`; keep cleanup on `EXIT` only and trap `INT`/`TERM` to explicit `exit 130` / `exit 143`.

## References

- Issue #13882, PR #14120, Epic #11556, Prior issue #13849 / PR #13877, Related issue #13608
- ADR-230, ADR-242, ADR-193, ADR-267
