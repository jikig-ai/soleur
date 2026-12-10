---
title: "fix: eliminate C.9 runner-death watchdog race and retain failure diagnostics (#9791)"
type: fix
date: 2026-12-10
slug: fix-test-all-c9-watchdog-race-diagnostics
branch: feat-one-shot-9791
issue: 9791
closes: 9791
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix: eliminate C.9 runner-death watchdog race and retain failure diagnostics (#9791)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed; no `spec.md` exists — no brainstorm ran on this branch).

## Enhancement Summary

**Deepened on:** 2026-12-10
**Sections enhanced:** Proposed Solution, Observability, Technical Considerations, Implementation Phases, Guard Contract, Acceptance Criteria, Test Scenarios, Dependencies & Risks, References & Research
**Research & review agents used:** `research` (Repo Research Analyst, Learnings Researcher), `soleur-engineering-cto` (Technical Rulings T1/T2 + DevEx Advisory), `soleur-spec-flow-analyzer`, `soleur-architecture-strategist`, `soleur-code-simplicity-reviewer`, `deepen-test-design-reviewer`, `deepen-realism-reviewer` (Phase 4.45 Verify-the-Negative + Self-Audit + Check 10), `deepen-precedent-reviewer` (Phase 4.4 Precedent-Diff + `fixture-scan.py` + Bash Portability)

### Deepen-Plan Halt Verification

- **4.4 Precedent-Diff:** Completed side-by-side against `_ENUM_WATCHDOG` (`scripts/test-all.sh:884-950`), `dump()` (`scripts/test-all-killed-classification.test.sh:314-319`), and `scripts/test-all-runtime-ceiling.test.sh:320-334` — PASS.
- **4.45 Implementation-Realism (Verify-the-Negative + Post-Edit Self-Audit):** All negative claims confirmed with `file:line` citations (0 contradictions); 0 residual dropped symbols in plan body or `tasks.md` — PASS.
- **4.5 Network-Outage / 4.55 Downtime & Cutover:** Not triggered (no SSH/network/terraform/reboot/DDL surface) — N/A.
- **4.6 User-Brand Impact:** Present, threshold `none`, zero sensitive-path matches — PASS.
- **4.7 Observability:** Present, all 5 required YAML fields non-placeholder; `discoverability_test.command` updated to shell-active-free `python3 -c` passing both `probe-verb-gate.sh` and preflight Check 10 Step 10.5 (`SKILL.md:1149`), literal `expected_output: "ok"` — PASS.
- **4.8 PAT-Shaped Variable Sweep:** `0` hits — PASS.
- **4.9 UI-Wireframe / 4.10 Encryption Posture / 4.13 Task Design:** Not triggered — N/A.
- **4.11 Guard Contract:** Present, `python3 scripts/lint-guard-contract.py` PASS (1 entry, 7-row design-derived mutation matrix, structural assembly) — PASS.
- **4.12 Scope Check:** Exactly 1 unfenced `## Scope Check`, all 3 subsections populated, 0 `unmapped`/bare-`inferred` rows, `Recommendation: single PR`, no `status: BLOCKED` — PASS.
- **Citations & Rule IDs:** `#9791` OPEN, `#9034`/`#9687`/`#10787` MERGED with commits `36272b43ed`/`361b20347f`/`b891b9a3e2` verified ancestors of `origin/main`; rule IDs `cq-write-failing-tests-before` and `cq-assert-anchor-not-bare-token` verified ACTIVE in `AGENTS.md`.

### Key Improvements Applied in Deepen Pass

1. **Preflight Check 10 Step 10.5 fix:** Replaced `grep -q ... && grep -q ... && printf` (which fails Check 10 Step 10.5's shell-active `&&` reject at `plugins/soleur/skills/preflight/SKILL.md:1149`) with a single shell-active-free `python3 -c` probe returning literal `ok`.
2. **Closed Mutation Row 5 latent vacuity in C.11:** Placed the synthetic column-0 `ERROR: parent process gone` and `ERROR: runner died untrappably` lines at lines **148–149** of the 150-line fixture (guaranteed inside the last 120 lines retained by `tail -n 120`), added `line-001` absence proof (truncation), and added positive `    | ERROR: ...` gutter survival assertions alongside the `0`-match negative assertion.
3. **Closed `fixture-relative-assert` (`3` -> `4`) and `cleanup_all()` hang hazards:** Pinned `cleanup_all()` strictly **after** `TMP=$(mktemp -d) || exit 2` (upward-only `_chain_root` in `fixture-scan.py:689-704` resolves `rm -rf "$TMP"` to `mktemp-abs` = 0 new hits), swept `sleepfx.sh`/`sleep $SLEEPTOK` first + bounded 1s `TERM`→`KILL` on tracked wrappers (preventing 617s hang if aborted mid-foreground command), and detached C.9's outer wrapper stdio `( ... ) </dev/null >/dev/null 2>&1 &`.
4. **Hardened `dump_arm_diag` against `awk` self-match, unterminated EOF lines, SIGPIPE, and double-dumps:** Passed `_DIAG_SBX` and `_DIAG_TOK` via `ENVIRON` on `awk` (not argv, avoiding self-match and regex metacharacters in `$TMP`/`$SLEEPTOK`), capped process rows inside `awk` (`++n <= 20`, no `head` SIGPIPE), used `awk '{ printf "    | %s\n", $0 }'` on the log tail (clean trailing `\n`), stripped macOS `wc` whitespace, and invoked `dump_arm_diag` once per failing arm *before* killing surviving children/wrappers.
5. **Hardened C.1 & C.10 pins:** Added `grep -q 'kill -TERM "\$_wd_kid"' <<<"$wd_post_code"` alongside `tail -1` (prevents deleting the live-runner child-TERM loop from falling back to `_wd_reap_retained_kids`), stripped comments before slicing `wd_loop`/`wd_post`, parsed `fails_n` from `SOLEUR_TEST_ALL_WD_FAILS_N` in C.10 (with `if`/`elif` isolation in `SHIMBIN/ps`), wrote `runner.pid` strictly before `: > "$sdir_c10/arm"`, and documented copy-paste-ready bash reference snippets.

## Overview

Eliminate the recurring CI failure in `scripts/test-all-orphan-log-retention.test.sh` arm C.9 and fix the underlying `_RUN_WD` parent-death/runner-death race in `scripts/test-all.sh` that leaves in-flight suite children alive holding the advisory flock fd when a runner dies untrappably (`SIGKILL`/OOM) and its synchronous parent exits immediately. At the same time, retain bounded gutter-prefixed failure diagnostics (fixture log tail + process snapshot + shim state) in C.9 and the new deterministic regression arm C.10 before `EXIT` cleanup removes `$TMP`, and parameterize wait budgets so failure messages never drift stale (`within 20s` vs 90s).

## Problem Statement / Motivation

Issue `#9791` (`priority/p2-medium`, `type/bug`, `domain/engineering`, `meta/machinery`) has recurred across months of `merge_group` CI runs — ejecting unrelated PRs (`#9941`, `#10157`, `#13671`, `#13684`, and `48529642468` on 2026-12-10) on shard `test-scripts (3/12)` with the exact two-failure signature (`52 passed, 2 failed`):

```text
FAIL: untrappable runner death produced no 'runner died untrappably' line within 20s
FAIL: suite child survived an untrappable runner death (pid 173804) — retained-snapshot reap failed
[FAIL] scripts/test-all-orphan-log-retention (169098ms)
```

Prior mitigation PR `#10787` (`b891b9a3e2`, `#10649`) hypothesized scheduler starvation >20s and widened C.9's poll budgets from 20s/15s/10s/3s to 90s/60s/30s/6s (leaving the failure string at `within 20s`). Live CI log timestamps from runs `48529642468` (2026-12-10) and `48410022474` (2026-12-09) prove the shard was **not** starved: Parts A–C.8 completed in ~49s, C.9's `MARKER-SLEEP-FX` appeared in ~0.45s, and `kill -KILL` landed cleanly at `+6.45s` — yet C.9 still timed out after the full 90s + 30s = 120s (`~169s` total) with no announcement and a surviving `sleep` child.

Deterministic local reproduction against unmodified `scripts/test-all.sh` proved three interacting defects:

1. **Production watchdog race in `scripts/test-all.sh` (`_RUN_WD`):** When `test-all.sh` dies untrappably (`SIGKILL`/OOM) and its synchronous caller (`lefthook`, a CI step, or a subshell wrapper) immediately reaps it and exits in the window between `kill -0 "$_RUN_WD_TOP_PID"` and `kill -0 "$_RUN_WD_PARENT_PID"` (widened under load by `ps -o lstart= -p "$_RUN_WD_TOP_PID"`, where empty `lstart` is treated as healthy), `_wd_fails` (parent leg) increments to `1/3` while `_wd_top_fails` stays `0/3`. Two polls later `_wd_fails` hits `3/3` while `_wd_top_fails` is `2/3` and `break`s into the post-loop parent-death reap block (`_wd_now="$(ps -o lstart= -p "$_RUN_WD_TOP_PID" ...)"`). That block unconditionally overwrites `_wd_kids` with `_wd_descendants "$_wd_self" "$_RUN_WD_TOP_PID"`, which returns **empty** because `$_RUN_WD_TOP_PID` is already dead and its children reparented to PID 1. Result: **zero suite children are reaped** (re-opening the `#8993` orphan lock-fd hazard), `ERROR: parent process gone` prints instead of `ERROR: runner died untrappably`, and after a 3s sleep the watchdog signals the dead (potentially recycled) `$_RUN_WD_TOP_PID`. Separately, the in-loop runner-liveness leg does not check `stat == Z*` (missing zombie runners whose parent has not `wait()`ed).
2. **Test fixture bug in `scripts/test-all-orphan-log-retention.test.sh` C.9:** C.9's comment claims "kill -KILL the RUNNER while the PARENT stays alive", but `( env ... bash "$SBX_C9/test-all.sh" >"$out" 2>&1; wait ) &` exits immediately once `RUNNER_PID` is killed (`wait` has no background jobs), turning C.9 into a simultaneous runner+parent death race that triggers Defect 1 on ~7–8% of loaded CI shards.
3. **Discarded diagnostics and stale timeout string in `scripts/test-all-orphan-log-retention.test.sh` C.9:** `out-c9.log` is deleted by `trap 'rm -rf "$TMP"' EXIT` without dumping bounded log/process diagnostics on failure, and the failure message still hardcodes `within 20s` despite the 90s budget.

## Proposed Solution

### 1. Fix `_RUN_WD` in `scripts/test-all.sh` (per CTO ruling T1)

Inside the `# --- Orphan watchdog, normal run path (#8993)` block (`_RUN_WD_TOP_PID=$$`..`_RUN_WD_PID=$!`):

1. **Deduplicate retained-snapshot reaping with a subshell-local helper `_wd_reap_retained_kids` defined inside `wd_block` ABOVE `while :; do`** (strictly above `kill -TERM "$_RUN_WD_TOP_PID"`):
   - Emits `ERROR: runner died untrappably — reaping its in-flight suite children (#8993)` verbatim to stderr (`|| true`).
   - Unions `$_wd_kids` with `_wd_descendants "$_wd_self" $_wd_kids`, strips `$_wd_self` via `grep -vxF "$_wd_self" || true`, runs `kill -TERM` → tracked `sleep 2 & _wd_sleep=$!; wait "$_wd_sleep" 2>/dev/null || true` → `kill -KILL`. Keep `_wd_sleep` **non-`local`** so the subshell's `TERM` trap (`5349`) can always terminate it.
2. **Harden the in-loop runner-liveness leg** (between `_wd_top_bad=""` and `if [[ -n "$_wd_top_bad" ]]; then`):
   - Check `! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null` → `_wd_top_bad=kill0`.
   - Else read `_wd_tstat="$(ps -o stat= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)"`:
     - If `[[ "$_wd_tstat" == Z* ]]` → `_wd_top_bad=zombie`.
     - Else if `[[ -z "$_wd_tstat" ]] && ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null` → `_wd_top_bad=kill0`.
     - Else if `[[ -n "$_RUN_WD_TOP_LSTART" ]]`: read `_wd_tlstart="$(ps -o lstart= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)"`; if non-empty and unequal → `_wd_top_bad=lstart`; else if empty and `! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null` → `_wd_top_bad=kill0`.
   - Transient `ps` read failure on a **live** runner (`kill -0` succeeds and `ps` returns empty) remains inconclusive/healthy, matching existing `#9686` semantics.
   - At `(( _wd_top_fails >= _RUN_WD_FAILS_N ))`, call `_wd_reap_retained_kids; exit 0`.
3. **Guard the post-`break` parent-death reap block against an already-dead/zombie runner** (immediately after `done`):
   - Check `if ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null || [[ "$(ps -o stat= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)" == Z* ]]; then _wd_reap_retained_kids; exit 0; fi`.
   - Next read `_wd_now="$(ps -o lstart= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)"`. If `[[ -z "$_wd_now" ]] && ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null` (closing the microsecond gap noted in CTO T1 dissent), also route to `_wd_reap_retained_kids; exit 0`.
   - Otherwise, execute the unchanged live-runner parent-death reap (`ERROR: parent process gone — orphaned test-all run terminating itself and in-flight suite children (#8993)`, live `_wd_descendants`, TERM → 3s → KILL children, TERM → 5s → KILL runner; or `WARN: parent-death reap skipped` on recycled-PID identity mismatch).
4. **Preserve all existing structural invariants:** `arm_count==1`, `arm_line < acq_line`, `tail -1` `kid_kill_line < top_kill_line` plus `wd_post_code` presence, `break_forms==0`, `break_total==1`, `init_counters==5`, all 3 `WARN:` printfs (`parent-liveness`, `runner-liveness`, `parent-death reap skipped`), `ERROR: parent process gone` verbatim, `ERROR: runner died untrappably` verbatim, and zero stdout/stderr on clean runs (`test-all-killed-classification` AC8).

### 2. Fix C.9 fixture, add failure diagnostics, fix stale `20s` text, and add deterministic C.10 regression arm (`scripts/test-all-orphan-log-retention.test.sh`)

1. **Single `cleanup_all()` EXIT trap & bounded gutter-prefixed `dump_arm_diag` helper (defined strictly AFTER `TMP=$(mktemp -d) || exit 2` and `assert_fixture_dir "$TMP"`):**
   - `cleanup_all()` initializes/reads top-scope `C9_WRAP_PID=""`, `C10_WRAP_PID=""`, `FIXTURES=""`, `SLEEPTOK=""` safely under `set -u`; sweeps `$FIXTURES/sleepfx.sh`, `$FIXTURES/napfx.sh`, and `sleep $SLEEPTOK` FIRST; terminates direct children (`pgrep -P`) + sends `kill -TERM` → bounded 1s poll → `kill -KILL` + `wait` on any non-empty tracked wrapper PID (preventing a 617s hang if aborted while a foreground command runs); then runs `rm -rf "$TMP"` (resolves upward to `mktemp-abs`, 0 new `fixture-scan.py` hits).
   - `dump_arm_diag <arm-label> <log-file> <wrap-pid> <runner-pid> <sbx-dir> <phase-summary> [shim-dir]`:
     - Prints header naming the arm, phase timing summary, and log byte & line counts (via `wc -c`/`wc -l` stripped with `tr -d '[:space:]'` for macOS BSD portability, guarded on `[[ -n "$log_file" && -f "$log_file" ]]`).
     - Dumps the **newest** bounded tail via `tail -c 16384 "$log_file" 2>/dev/null | tail -n 120 | awk '{ printf "    | %s\n", $0 }' || true` (preserves newest bytes/lines without `head -c` SIGPIPE, guarantees a clean trailing newline even on unterminated EOF lines).
     - **Non-whitespace gutter (`    | `) is load-bearing:** neutralizes BOTH `.github/workflows/main-health-monitor.yml:1092` (`^ERROR:`) AND `scripts/followthroughs/watchdog-debounce-soak-9686.sh:166` (`^${ts_re}[[:space:]]+ERROR:`).
     - Dumps bounded process-table state: guarded `[[ -n "$wrap_pid" ]]` and `[[ -n "$runner_pid" ]]` `ps -p` queries; when `[[ -n "$sbx_dir" ]]`, `ps -eo pid=,ppid=,stat=,etime=,args= 2>/dev/null | _DIAG_SBX="$sbx_dir" _DIAG_TOK="${SLEEPTOK:+sleep $SLEEPTOK}" awk -v self="$$" ...` using `ENVIRON` + `index()` (zero argv self-match, zero regex metacharacter issues) capped to `++n <= 20` inside `awk` (zero `head` SIGPIPE).
     - When optional 7th `<shim-dir>` exists (`[[ -n "${shim_dir}" && -d "$shim_dir" ]]`), dumps bounded `ls -la` (`NR <= 15`) plus `arm`, `hit`, `*.pid`, `*.count` contents prefixed with `    | `.
     - Invoked **once per failing arm** (`c9_failed=1` / `c10_failed=1`) **BEFORE** `kill -KILL "$leftover"` and `WRAP_PID` teardown so live surviving processes are captured and multi-failure arms do not double-dump.
2. **Parameterize C.9 wait budgets as named constants:**
   - `C9_MARKER_BUDGET_S=60`, `C9_SETTLE_S=6`, `C9_DEATH_BUDGET_S=90`, `C9_REAP_BUDGET_S=30`, `C9_KEEPALIVE_S=$(( C9_DEATH_BUDGET_S + C9_REAP_BUDGET_S + 30 ))` (150s — exceeds full `90+30=120s` poll window with 30s headroom).
   - Interpolate `"within ${C9_DEATH_BUDGET_S}s"` (line 768) and `"within ${C9_REAP_BUDGET_S}s"` (line 786) into C.9's failure strings so stale `within 20s` drift cannot recur.
3. **Fix C.9 wrapper to keep the parent genuinely alive:**
   - Install `_keep=""` and `TERM` trap (guarding `wait "$_keep"` inside `if [[ -n "$_keep" ]]; then ... fi`) BEFORE running `test-all.sh`, detach stdio on both `sleep "$C9_KEEPALIVE_S"` and the outer subshell `( ... ) </dev/null >/dev/null 2>&1 &`, track `C9_WRAP_PID="$WRAP_PID"`, assert `! grep -q 'parent process gone' "$out"`, terminate + wait `WRAP_PID`, clear `C9_WRAP_PID=""`, and sweep both `sleep $SLEEPTOK` and `$FIXTURES/sleepfx.sh` before C.10 starts.
4. **Add deterministic regression arm C.10 (simultaneous runner+parent death race) and diagnostic self-check C.11:**
   - **`SHIMBIN/ps` extension (`runner-lstart-delay`, `if`/`elif` isolated, reusing `WD_SHIM_PIDFILE` + `WD_SHIM_DIR` — zero new env vars):**
     1. Match `mode == "runner-lstart-delay"`, `pid == "$parent"` (read from `WD_SHIM_PIDFILE`, which holds `$sdir_c10/runner.pid`), `fmt == lstart=*`, and one-shot guard `-f "$dir/arm" && ! -f "$dir/hit"`.
     2. Capture live `out_ps="$("$real" "$@" 2>/dev/null || true)"` FIRST while `RUNNER_PID` is still alive.
     3. Touch `"$dir/hit"` BEFORE sleeping.
     4. `sleep 1.5`, then print `"$out_ps"` (guarded on `[[ -n "$out_ps" ]]`) and `exit 0`.
     5. Use `elif` for the existing parent-forge branch so post-hit C.10 `ps` calls never touch `stat.count`/`lstart.count`.
   - **C.10 (simultaneous runner+parent death race):** Derives `fails_n` from `${SOLEUR_TEST_ALL_WD_FAILS_N:-3}` using the same numeric-floor parse as `scripts/test-all.sh:5305-5307`. Launches sandbox under `( env ... bash "$SBX_C10/test-all.sh" >"$out" 2>&1; wait ) &`, tracks `C10_WRAP_PID`, waits for `MARKER-SLEEP-FX` + `C9_SETTLE_S`, writes `RUNNER_PID` to `$sdir_c10/runner.pid` **BEFORE** `: > "$sdir_c10/arm"`, polls `$sdir_c10/hit` at `0.05s` (15s bound), fires `kill -KILL "$RUNNER_PID"` (even if hit timed out, so nothing leaks), and asserts:
     1. `[[ -f "$sdir_c10/hit" ]]` (anti-vacuity: shim fired).
     2. `grep -qE "WARN: parent-liveness poll failed \(leg=(kill0|zombie), ${fails_n}/${fails_n}" "$out"` (anti-vacuity: proves parent-liveness leg actually reached threshold and broke into the post-`break` guard).
     3. `grep -q 'runner died untrappably' "$out"` AND `! grep -q 'parent process gone' "$out"`.
     4. `sleep $SLEEPTOK` is reaped within `${C9_REAP_BUDGET_S}s`.
     On any failure, calls `dump_arm_diag` **once** (with `$sdir_c10`) before cleanup; clears `C10_WRAP_PID=""` and sweeps `sleep $SLEEPTOK` / `$FIXTURES/sleepfx.sh`.
   - **C.11 (diagnostic dump contract):** Generates a 150-line synthetic log under `$TMP`: lines `1..147` = `line-001`..`line-147`, line `148` = `ERROR: parent process gone — synthetic C.11`, line `149` = `ERROR: runner died untrappably — synthetic C.11`, line `150` = `MARKER-DIAG-C11`. Calls `dump_arm_diag "C.11" "$syn_log" "" "" "" "synthetic"` and asserts:
     1. `MARKER-DIAG-C11` present (newest EOF preserved).
     2. `line-001` absent (120-line truncation active).
     3. BOTH `    | ERROR: parent process gone` AND `    | ERROR: runner died untrappably` present (lines survived truncation with gutter).
     4. `grep -cE '^[[:space:]]*ERROR: (parent process gone|runner died untrappably)'` == `0` (neutralizes both `main-health-monitor.yml:1092` and `watchdog-debounce-soak-9686.sh:166`).
     5. Total output lines `<= 160`.
   - **Source-level pin updates (`scripts/test-all-orphan-log-retention.test.sh`):**
     1. Line 71 (`kid_kill_line`): change `head -1` → `tail -1` AND assert `grep -q 'kill -TERM "\$_wd_kid"' <<<"$wd_post_code"` (pins both ordering and non-deletion of the live-runner child-TERM loop).
     2. Slice `wd_block` at `^    while :; do$`..`^    done$` (`wd_loop`) and `^    done$`..end (`wd_post`), strip comments (`grep -vE '^[[:space:]]*#'`), assert both slices non-empty, and assert syntax-anchored matches (`cq-assert-anchor-not-bare-token`):
        - `^[[:space:]]+_wd_tstat="\$\(ps -o stat= -p "\$_RUN_WD_TOP_PID"` in `wd_loop_code` AND `\[\[ "\$\(ps -o stat= -p "\$_RUN_WD_TOP_PID"` in `wd_post_code`;
        - `^[[:space:]]+_wd_reap_retained_kids([[:space:]]*;|[[:space:]]*$)` in BOTH `wd_loop_code` and `wd_post_code`;
        - `\[\[ -z "\$_wd_tlstart" \]\] && ! kill -0 "\$_RUN_WD_TOP_PID"` (or `grep -qF '[[ -z "$_wd_tlstart" ]] && ! kill -0 "$_RUN_WD_TOP_PID"'`) in `wd_loop_code`.

### Research Insights — Reference Implementation Snippets (Deepened 2026-12-10)

#### `_RUN_WD` diff shape (`scripts/test-all.sh`, `set -euo pipefail`)

```bash
    # Reap retained direct-child snapshot + transitive descendants when the
    # runner died untrappably (SIGKILL/OOM). Defined above `while :; do` so
    # both the in-loop threshold arm and the post-break dead-runner guard share
    # one chokepoint without signaling a dead/recycled runner pid (#8993/#9791).
    _wd_reap_retained_kids() {
      printf 'ERROR: runner died untrappably — reaping its in-flight suite children (#8993)\n' >&2 || true
      _wd_kids="$_wd_kids $(_wd_descendants "$_wd_self" $_wd_kids || true)"
      _wd_kids="$(printf '%s\n' $_wd_kids | grep -vxF "$_wd_self" || true)"
      for _wd_kid in $_wd_kids; do
        kill -TERM "$_wd_kid" 2>/dev/null || true
      done
      sleep 2 & _wd_sleep=$!
      wait "$_wd_sleep" 2>/dev/null || true
      for _wd_kid in $_wd_kids; do
        kill -KILL "$_wd_kid" 2>/dev/null || true
      done
    }
    _wd_kids=""
    _wd_fails=0
    _wd_top_fails=0
    while :; do
      _wd_kids_new="$(pgrep -P "$_RUN_WD_TOP_PID" 2>/dev/null | grep -vxF "$_wd_self" || true)"
      [[ -n "$_wd_kids_new" ]] && _wd_kids="$_wd_kids_new"
      _wd_top_bad=""
      if ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null; then
        _wd_top_bad=kill0
      else
        _wd_tstat="$(ps -o stat= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)"
        if [[ "$_wd_tstat" == Z* ]]; then
          _wd_top_bad=zombie
        elif [[ -z "$_wd_tstat" ]] && ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null; then
          _wd_top_bad=kill0
        elif [[ -n "$_RUN_WD_TOP_LSTART" ]]; then
          _wd_tlstart="$(ps -o lstart= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)"
          if [[ -n "$_wd_tlstart" && "$_wd_tlstart" != "$_RUN_WD_TOP_LSTART" ]]; then
            _wd_top_bad=lstart
          elif [[ -z "$_wd_tlstart" ]] && ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null; then
            _wd_top_bad=kill0
          fi
        fi
      fi
      if [[ -n "$_wd_top_bad" ]]; then
        _wd_top_fails=$(( _wd_top_fails + 1 ))
        printf 'WARN: runner-liveness poll failed (leg=%s, %s/%s consecutive) (#9686)\n' \
          "$_wd_top_bad" "$_wd_top_fails" "$_RUN_WD_FAILS_N" >&2 || true
        if (( _wd_top_fails >= _RUN_WD_FAILS_N )); then
          _wd_reap_retained_kids
          exit 0
        fi
      else
        _wd_top_fails=0
      fi
      # ... unchanged parent-liveness leg + deciding-poll re-verify + sleep ...
    done
    if ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null \
        || [[ "$(ps -o stat= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)" == Z* ]]; then
      _wd_reap_retained_kids
      exit 0
    fi
    _wd_now="$(ps -o lstart= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)"
    if [[ -z "$_wd_now" ]] && ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null; then
      _wd_reap_retained_kids
      exit 0
    fi
    if [[ -z "$_RUN_WD_TOP_LSTART" || -z "$_wd_now" \
        || "$_wd_now" == "$_RUN_WD_TOP_LSTART" ]]; then
      # ... unchanged live-runner parent-death reap ...
    else
      printf 'WARN: parent-death reap skipped — runner pid %s no longer names this run (identity changed) (#9686)\n' \
        "$_RUN_WD_TOP_PID" >&2 || true
    fi
```

#### `SHIMBIN/ps` `runner-lstart-delay` branch (`scripts/test-all-orphan-log-retention.test.sh`)

```bash
if [[ "$mode" == "runner-lstart-delay" ]]; then
  if [[ -n "$dir" && -n "$parent" && "$pid" == "$parent" \
        && "$fmt" == lstart=* && -f "$dir/arm" && ! -f "$dir/hit" ]]; then
    out_ps="$("$real" "$@" 2>/dev/null || true)"
    : > "$dir/hit"
    sleep 1.5
    [[ -n "$out_ps" ]] && printf '%s\n' "$out_ps"
    exit 0
  fi
elif [[ -n "$mode" && -n "$dir" && -n "$parent" && "$pid" == "$parent" ]]; then
  # ... existing zstat-* / lstart-forge cases unchanged ...
fi
exec "$real" "$@"
```

#### `cleanup_all()` & `dump_arm_diag()` (`scripts/test-all-orphan-log-retention.test.sh`, placed after `assert_fixture_dir "$TMP"`)

```bash
C9_WRAP_PID=""
C10_WRAP_PID=""
FIXTURES=""
SLEEPTOK=""

cleanup_all() {
  local wp kid i
  if [[ -n "${FIXTURES:-}" ]]; then
    pkill -KILL -f "$FIXTURES/sleepfx.sh" 2>/dev/null || true
    pkill -KILL -f "$FIXTURES/napfx.sh" 2>/dev/null || true
  fi
  if [[ -n "${SLEEPTOK:-}" ]]; then
    pkill -KILL -f "sleep $SLEEPTOK" 2>/dev/null || true
  fi
  for wp in "${C9_WRAP_PID:-}" "${C10_WRAP_PID:-}"; do
    [[ -n "$wp" ]] || continue
    for kid in $(pgrep -P "$wp" 2>/dev/null || true); do
      kill -TERM "$kid" 2>/dev/null || true
    done
    kill -TERM "$wp" 2>/dev/null || true
    i=0
    while (( i < 10 )) && kill -0 "$wp" 2>/dev/null; do
      sleep 0.1; i=$(( i + 1 ))
    done
    kill -KILL "$wp" 2>/dev/null || true
    wait "$wp" 2>/dev/null || true
  done
  rm -rf "$TMP"
}
trap cleanup_all EXIT

dump_arm_diag() {  # <arm-label> <log-file> <wrap-pid> <runner-pid> <sbx-dir> <phase-summary> [shim-dir]
  local arm="${1:-?}" log_file="${2:-}" wrap_pid="${3:-}" runner_pid="${4:-}"
  local sbx_dir="${5:-}" phase="${6:-}" shim_dir="${7:-}"
  local bytes lines ps_row f val
  printf '  --- DIAG [%s] (%s) ---\n' "$arm" "$phase"
  if [[ -n "$log_file" && -f "$log_file" ]]; then
    bytes="$(wc -c "$log_file" 2>/dev/null | awk '{print $1}' || true)"
    lines="$(wc -l "$log_file" 2>/dev/null | awk '{print $1}' || true)"
    printf '    | log=%s bytes=%s lines=%s (tail <=16KiB / <=120 lines)\n' \
      "$log_file" "${bytes:-?}" "${lines:-?}"
    tail -c 16384 "$log_file" 2>/dev/null | tail -n 120 | awk '{ printf "    | %s\n", $0 }' || true
  else
    printf '    | log=%s (missing)\n' "${log_file:-<empty>}"
  fi
  printf '    | --- ps snapshot ---\n'
  if [[ -n "$wrap_pid" ]]; then
    ps_row="$(ps -o pid=,ppid=,stat=,etime=,args= -p "$wrap_pid" 2>/dev/null || true)"
    printf '    | wrap_pid=%s: %s\n' "$wrap_pid" "${ps_row:-<not in process table>}"
  fi
  if [[ -n "$runner_pid" ]]; then
    ps_row="$(ps -o pid=,ppid=,stat=,etime=,args= -p "$runner_pid" 2>/dev/null || true)"
    printf '    | runner_pid=%s: %s\n' "$runner_pid" "${ps_row:-<not in process table>}"
  fi
  if [[ -n "$sbx_dir" ]]; then
    ps -eo pid=,ppid=,stat=,etime=,args= 2>/dev/null \
      | _DIAG_SBX="$sbx_dir" _DIAG_TOK="${SLEEPTOK:+sleep $SLEEPTOK}" awk -v self="$$" '
        BEGIN { sbx = ENVIRON["_DIAG_SBX"]; tok = ENVIRON["_DIAG_TOK"]; n = 0 }
        $1 == self { next }
        (sbx != "" && index($0, sbx) > 0) || (tok != "" && index($0, tok) > 0) {
          if (++n <= 20) printf "    | %s\n", $0
        }
      ' || true
  fi
  if [[ -n "$shim_dir" && -d "$shim_dir" ]]; then
    printf '    | --- shim dir %s ---\n' "$shim_dir"
    ls -la "$shim_dir" 2>/dev/null | awk 'NR <= 15 { printf "    | %s\n", $0 }' || true
    for f in "$shim_dir"/arm "$shim_dir"/hit "$shim_dir"/*.pid "$shim_dir"/*.count; do
      [[ -f "$f" ]] || continue
      IFS= read -r val < "$f" 2>/dev/null || val=""
      printf '    | shim %s=%s\n' "$(basename -- "$f")" "${val:-<empty>}"
    done
  fi
  printf '  --- END DIAG [%s] ---\n' "$arm"
}
```

## Stack Skills

- `soleur:typescript-node` (repo-level `tsconfig.json` detected; no `.ts`/`.tsx` files edited by this plan)
- `soleur:nextjs-react` (`stack=nextjs; app_dirs=apps/web-platform`; no files under `apps/web-platform/` edited by this plan)

## Files to Edit

- `scripts/test-all.sh` — harden `_RUN_WD` runner-liveness leg (`stat == Z*` + empty-`stat`/`lstart` `! kill -0` re-check), extract `_wd_reap_retained_kids` helper inside `wd_block` above `while :; do`, and guard the post-`break` parent-death reap block when `$_RUN_WD_TOP_PID` is already dead/zombie (est. ~45 lines changed).
- `scripts/test-all-orphan-log-retention.test.sh` — add `cleanup_all` EXIT trap (strictly after `assert_fixture_dir "$TMP"`) + `dump_arm_diag` bounded gutter-prefixed diagnostic helper, change line 71 `head -1` → `tail -1` + `wd_post_code` presence pin, add `wd_loop`/`wd_post` comment-stripped sliced C.1 pins, parameterize C.9 budget constants and fix stale `within 20s` failure text, fix C.9 wrapper to keep `WRAP_PID` alive for `C9_KEEPALIVE_S` with detached stdio, extend `SHIMBIN/ps` with `if`/`elif`-isolated single-protocol `runner-lstart-delay`, and add C.10 deterministic simultaneous-death regression arm + C.11 diagnostic-dump contract check (est. ~170 lines changed).

## Files to Create

None.

## Technical Considerations

- **`set -euo pipefail` in `_RUN_WD` subshell (`scripts/test-all.sh:2`):** Every `ps`/`pgrep`/`grep` inside `$( )` MUST carry `|| true`; every conditional assignment uses `if ...; then ...; fi` or `&&` safely; no `(( var++ ))` post-increments; keep `_wd_sleep` non-`local` inside `_wd_reap_retained_kids` so the subshell's `TERM` trap (`5349`) can kill it.
- **Bash 3.2 & POSIX/macOS portability (`scripts/test-all.sh` & test):** No `declare -A`; `$BASHPID` keeps its existing fallback; `tail -c 16384`, `tail -n 120`, `awk`, `ps -eo`, `wc -c`/`wc -l | awk '{print $1}'` are portable across Linux GNU and macOS BSD (no `sed -i`, `timeout`, `stat -c`, or `readlink -f`).
- **`ps` PATH-shim compatibility (`scripts/test-all-orphan-log-retention.test.sh`):** Existing `SHIMBIN/ps` (`lines 569-588`) only intercepts `"$pid" == "$parent"` (`_RUN_WD_PARENT_PID`). Adding `ps -o stat= -p "$_RUN_WD_TOP_PID"` passes straight through to real `ps` for C.4–C.8. C.10's `runner-lstart-delay` sits in its own `if` branch with `elif` guarding the existing `$parent` block and reuses `WD_SHIM_PIDFILE` + `WD_SHIM_DIR` (`$dir/arm`, `$dir/hit`) — zero new env vars.
- **Zero-output clean-run contract (`scripts/test-all-killed-classification.test.sh` AC8):** Neither `_RUN_WD` nor `_run_wd_disarm` may emit any bytes to stdout or stderr on a normal/clean run.
- **Monitor & soak-probe safety:** `.github/workflows/main-health-monitor.yml:1092` greps `^ERROR: parent process gone` and `scripts/followthroughs/watchdog-debounce-soak-9686.sh:166` greps `^${ts_re}[[:space:]]+ERROR: (parent process gone|runner died untrappably)`. `dump_arm_diag` prefixes every dumped line with `    | ` (non-whitespace gutter) so a failing fixture dump can match neither pattern.
- **Fixture-relative-assert baseline (`plugins/soleur/test/fixture-relative-assert.baseline.txt`):** Pinned at `9 scripts/test-all.sh` and `3 scripts/test-all-orphan-log-retention.test.sh` (shrink-only). Because `fixture-scan.py --rule relative` resolves `_chain_root` strictly upward, `cleanup_all()` MUST be defined after `TMP=$(mktemp -d) || exit 2` so `rm -rf "$TMP"` resolves to `mktemp-abs` (0 new hits). `dump_arm_diag` uses no output redirects, keeping counts at `9` and `3` with `plugins/soleur/**` untouched.
- **Tempfile ownership (`scripts/lint-trap-tempfile-ownership.py --check-highwater`):** All new fixture dirs/files in C.10/C.11 live under `$TMP` (owned by `cleanup_all` in the single `EXIT` trap) — zero new `mktemp` sites.
- **No `producer | grep -q` under `pipefail`:** Use `grep -q P <<<"$V"`, `grep -c P >/dev/null`, or `grep -q P "$file"` everywhere in both edited files.
- **Splice-window & anchor uniqueness:** All `_RUN_WD` changes sit ABOVE `tc_acquire "test-all"` (exercised by every sandboxed runner suite). Do NOT quote `tc_acquire "test-all"` or `tc_epilogue "${_TC_RUN_START_ENTRIES:-0}"` verbatim in added comments.
- **Suite runtime & local iteration DX:** C.10 adds ~12–14s (settle + 1.5s shim delay + 3×1s debounce + 2s reap grace), C.11 adds <50ms → ~63–65s total on shard `test-scripts (3/12)` (well within shard budget). For local iteration, run the 6 targeted suites directly rather than `bash scripts/test-all.sh --affected` (which degrades to the full ~40+ min battery on semantic edits to `scripts/test-all.sh`).
- **CTO technical rulings (2026-12-10, recorded in `knowledge-base/project/specs/feat-one-shot-9791/decision-challenges.md`):**
  - **Item T1:** Ruled by CTO agent, 2026-12-10: Adopt Option A — check dead/zombie `$_RUN_WD_TOP_PID` first in the post-`break` block, emit `ERROR: runner died untrappably — reaping its in-flight suite children (#8993)`, reap retained snapshot without signaling dead `$_RUN_WD_TOP_PID`, and add `stat == Z*` + empty-`stat`/`lstart` `! kill -0` re-check to the in-loop runner-liveness leg - because `_run_wd_disarm` waits in the EXIT trap so a dead runner observed by a live watchdog is strictly an untrappable death, and closing the race eliminates both orphan child leaks and false `parent process gone` misattribution. Dissent: two narrow residual boundaries remain (PID recycled before post-`break` check; child born `<1` poll before SIGKILL); helper deduplicating the reap paths must sit inside `wd_block` above `kill -TERM "$_RUN_WD_TOP_PID"`, and the post-`break` `else` branch re-checks `! kill -0` when `-z "$_wd_now"`.
  - **Item T2:** Ruled by CTO agent, 2026-12-10: Adopt Option A — keep `scripts/test-all-orphan-log-retention` excluded in `scripts/ci-oracle-lane-suites.txt:26` and `scripts/ci-oracle-lane.test.sh:1245` untouched in this PR - because ADR-276 requires post-merge soak proof of zero flakes before admitting a suite to the oracle lane and oracle-lane membership is scoped to oracle/selector SUTs. Dissent: none.

### Precedent-Diff Table (Deepen Phase 4.4)

| Pattern | Repo Precedent | This Plan's Implementation | Delta & Justification |
|---|---|---|---|
| Zombie check on watched PID | `_ENUM_WATCHDOG` (`scripts/test-all.sh:904`), `_run_wd_disarm` (`5165`), `_RUN_WD` parent leg (`5434-5435`) | `_wd_tstat="$(ps -o stat= -p "$_RUN_WD_TOP_PID" 2>/dev/null \|\| true)"` + `== Z*` in `wd_loop` and `wd_post` | Adds `\|\| true` (matching `5434`, safer than `904`) + empty-`stat`/`lstart` `! kill -0` re-check so mid-`ps` runner death is caught without false-firing on transient `ps` outages on a live runner |
| Failure log indentation / bounded dump | `dump()` (`scripts/test-all-killed-classification.test.sh:314-319`, `sed 's/^/    /'`) + bounded tail (`scripts/test-all-runtime-ceiling.test.sh:325-332`) | `dump_arm_diag` using `tail -c 16384 \| tail -n 120 \| awk '{ printf "    \| %s\n", $0 }'` + `ENVIRON`-passed `awk` `ps -eo` snapshot | Upgrades plain 4-space indent to `    \| ` gutter because `watchdog-debounce-soak-9686.sh:166` matches `^${ts_re}[[:space:]]+ERROR:` (which 4 spaces still trips); caps newest bytes + lines + 20 ps rows |
| Single `EXIT` trap cleanup | ADR-129 one-trap-per-script (`scripts/test-all.sh:5224`) + `fixture-scan.py` upward `_chain_root` | `cleanup_all()` defined after `assert_fixture_dir "$TMP"` with bounded 1s `TERM`→`KILL` on tracked wrappers | Avoids 617s abort hang on foreground `test-all.sh` and preserves `fixture-relative-assert.baseline.txt` count `3` |

## Implementation Phases

Ordering follows `cq-write-failing-tests-before`: Phase 1 lands the C.10 deterministic race reproduction, C.11 diagnostic-dump contract, C.9 keep-alive wrapper + budget-constant interpolation, and sliced C.1 structural pins FIRST against unmodified `scripts/test-all.sh` so C.10 and the new C.1 pins are demonstrably RED before Phase 2 edits `scripts/test-all.sh`.

### Phase 1 — Diagnostics, C.9 wrapper fix, and RED regression tests (`scripts/test-all-orphan-log-retention.test.sh`)

1.1. Immediately after `TMP=$(mktemp -d) || exit 2` and `assert_fixture_dir "$TMP"`, replace bare `trap 'rm -rf "$TMP"' EXIT` with single `cleanup_all()` EXIT trap (initializes `C9_WRAP_PID=""`, `C10_WRAP_PID=""`, `FIXTURES=""`, `SLEEPTOK=""`, sweeps `sleepfx.sh`/`napfx.sh`/`sleep $SLEEPTOK` first, terminates children + bounded 1s `TERM`→`KILL` + `wait` on tracked wrap PIDs, then `rm -rf "$TMP"`). Add `dump_arm_diag <arm-label> <log-file> <wrap-pid> <runner-pid> <sbx-dir> <phase-summary> [shim-dir]` using `tail -c 16384 "$log_file" 2>/dev/null | tail -n 120 | awk '{ printf "    | %s\n", $0 }' || true`, guarded `ps -p` checks, `ENVIRON`-passed `awk` `ps -eo` capped to 20 lines (excluding `$$`), optional `<shim-dir>` marker/counter dump, and `|| true` guards. Wire it to run **once per failing arm** BEFORE `kill -KILL "$leftover"` and wrapper teardown in C.9 and C.10.
1.2. Extract C.9 wait budgets into named constants (`C9_MARKER_BUDGET_S=60`, `C9_SETTLE_S=6`, `C9_DEATH_BUDGET_S=90`, `C9_REAP_BUDGET_S=30`, `C9_KEEPALIVE_S=$(( C9_DEATH_BUDGET_S + C9_REAP_BUDGET_S + 30 ))`) and update both failure strings (`line 768` → `"within ${C9_DEATH_BUDGET_S}s"`, `line 786` → `"within ${C9_REAP_BUDGET_S}s"`).
1.3. Update C.9's wrapper subshell so `_keep=""` and the `TERM` trap (with `if [[ -n "$_keep" ]]; then ... fi`) are installed BEFORE `env ... bash "$SBX_C9/test-all.sh" >"$out" 2>&1 || true`, followed by `sleep "$C9_KEEPALIVE_S" </dev/null >/dev/null 2>&1 & _keep=$!; wait "$_keep" 2>/dev/null || true`, with outer stdio detached `( ... ) </dev/null >/dev/null 2>&1 &`. Track `C9_WRAP_PID="$WRAP_PID"`, assert `! grep -q 'parent process gone' "$out"`, dump diagnostics once if failed before teardown, terminate + wait `WRAP_PID`, clear `C9_WRAP_PID=""`, and sweep both `sleep $SLEEPTOK` and `$FIXTURES/sleepfx.sh`.
1.4. Update `scripts/test-all-orphan-log-retention.test.sh:71` (`kid_kill_line`) from `head -1` to `tail -1` and add `grep -q 'kill -TERM "\$_wd_kid"' <<<"$wd_post_code"`. Slice `wd_block` at `^    while :; do$`..`^    done$` (`wd_loop`) and `^    done$`..end (`wd_post`), strip comments (`wd_loop_code`/`wd_post_code`), assert both non-empty, and add syntax-anchored C.1 pins asserting `ps -o stat= -p "$_RUN_WD_TOP_PID"` in both slices, `_wd_reap_retained_kids` invocation in both slices, and `[[ -z "$_wd_tlstart" ]] && ! kill -0 "$_RUN_WD_TOP_PID"` in `wd_loop_code`.
1.5. Extend `SHIMBIN/ps` with an `if`/`elif`-isolated `runner-lstart-delay` branch (before the `$parent` forge block, reusing `WD_SHIM_PIDFILE` + `WD_SHIM_DIR` `$dir/arm` / `$dir/hit`) that captures live `out_ps="$("$real" "$@" 2>/dev/null || true)"` first, touches `"$dir/hit"`, sleeps `1.5s`, prints `"$out_ps"` if non-empty, and exits 0.
1.6. Add arm **C.10** (simultaneous runner+parent death race): derives `fails_n` from `${SOLEUR_TEST_ALL_WD_FAILS_N:-3}` using the `scripts/test-all.sh:5305-5307` numeric-floor parse; launches sandbox under `( env ... bash "$SBX_C10/test-all.sh" >"$out" 2>&1; wait ) &`; tracks `C10_WRAP_PID`; waits for `MARKER-SLEEP-FX` + `C9_SETTLE_S`; writes `RUNNER_PID` to `$sdir_c10/runner.pid` **before** `: > "$sdir_c10/arm"`; polls `$sdir_c10/hit` at `0.05s` (15s bound); fires `kill -KILL "$RUNNER_PID"`; asserts: (a) `$sdir_c10/hit` exists, (b) `WARN: parent-liveness poll failed (leg=(kill0|zombie), ${fails_n}/${fails_n}` appears in `$out`, (c) `runner died untrappably` appears and `parent process gone` does NOT appear in `$out`, and (d) `sleep $SLEEPTOK` is reaped within `${C9_REAP_BUDGET_S}s`. On failure, calls `dump_arm_diag` once with `$sdir_c10` before cleanup; clears `C10_WRAP_PID=""` and sweeps `sleep $SLEEPTOK` + `$FIXTURES/sleepfx.sh`.
1.7. Add arm **C.11** (diagnostic dump contract): writes a synthetic 150-line log under `$TMP` with lines `1..147` = `line-001`..`line-147`, line `148` = `ERROR: parent process gone — synthetic C.11`, line `149` = `ERROR: runner died untrappably — synthetic C.11`, line `150` = `MARKER-DIAG-C11`; drives `dump_arm_diag` and asserts: (a) `MARKER-DIAG-C11` present, (b) `line-001` absent, (c) both `    | ERROR: parent process gone` and `    | ERROR: runner died untrappably` present, (d) `grep -cE '^[[:space:]]*ERROR: (parent process gone|runner died untrappably)'` == `0`, and (e) total output lines `<= 160`.
1.8. Run `bash scripts/test-all-orphan-log-retention.test.sh` against unmodified `scripts/test-all.sh` — confirm **RED** on C.10 and the new C.1 pins (while Parts A, B, GC, C.2–C.9, C.11 pass).

### Phase 2 — Fix `_RUN_WD` in `scripts/test-all.sh` — GREEN

2.1. Inside `wd_block` (`scripts/test-all.sh`, `_RUN_WD_TOP_PID=$$`..`_RUN_WD_PID=$!`), define `_wd_reap_retained_kids()` above `while :; do` (keeping `_wd_sleep` non-`local`): emits `ERROR: runner died untrappably — reaping its in-flight suite children (#8993)` verbatim, unions `$_wd_kids` with `_wd_descendants "$_wd_self" $_wd_kids`, strips `$_wd_self`, escalates TERM → tracked 2s sleep → KILL.
2.2. Update the in-loop runner-liveness leg to check `! kill -0`, `stat == Z*`, empty `stat` + `! kill -0`, and `lstart` mismatch (plus empty `lstart` + `! kill -0` re-check); on threshold call `_wd_reap_retained_kids; exit 0`.
2.3. Update the post-`break` parent-death reap block to check `! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null || [[ "$(ps -o stat= -p "$_RUN_WD_TOP_PID" 2>/dev/null || true)" == Z* ]]` first and call `_wd_reap_retained_kids; exit 0`; next read `_wd_now` and route `[[ -z "$_wd_now" ]] && ! kill -0 "$_RUN_WD_TOP_PID" 2>/dev/null` to `_wd_reap_retained_kids; exit 0` before running the unchanged live-runner parent-death reap.
2.4. Update the `_RUN_WD` block comment to document the simultaneous runner+parent death contract and cite `#9791` beside `#8993`/`#9686` (without quoting `tc_acquire` or `tc_epilogue` anchors verbatim).
2.5. Re-run `bash scripts/test-all-orphan-log-retention.test.sh` — confirm **ALL GREEN** (0 failures), and run 5 consecutive full iterations to verify stability.

### Phase 3 — Sibling Suite & Meta-Guard Verification

3.1. `bash -n scripts/test-all.sh scripts/test-all-orphan-log-retention.test.sh`.
3.2. `bash scripts/test-all-killed-classification.test.sh` (verifies AC8 byte-identical clean-run tail and splice compatibility).
3.3. `bash scripts/test-all-runtime-ceiling.test.sh` (verifies splice compatibility).
3.4. `bash scripts/followthroughs/watchdog-debounce-soak-9686.test.sh` (verifies soak probe parity with emitted error strings).
3.5. `bash plugins/soleur/test/fixture-relative-assert.test.sh` (verifies exact baseline counts `9` and `3` unchanged, zero edits to `plugins/soleur/`).
3.6. `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater` and `python3 scripts/lint-shell-capture-exit.py` (verifies 0 violations).

## User-Brand Impact

- **If this lands broken, the user experiences:** internal CI `merge_group` runs continue ejecting unrelated PRs on `test-scripts (3/12)` (noise/merge delay), OR a watchdog regression leaves orphaned suite children holding the repo-wide advisory flock on developer/CI hosts (stalling local/CI gates). No external Soleur end user experiences an outage or data exposure.
- **If this leaks, the user's [data / workflow / money] is exposed via:** none — this change touches only repo-internal test-runner process supervision (`scripts/test-all.sh`) and its test suite (`scripts/test-all-orphan-log-retention.test.sh`); no credentials, user data, network endpoints, or payment flows are touched.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the diff is strictly confined to internal shell test-runner scripts under `scripts/` (zero sensitive paths per preflight Check 6 regex, zero user-facing surfaces); the worst failure mode is internal CI flake or local lock contention, not a user-facing incident.

## Observability

```yaml
liveness_signal:
  what: "scripts/test-all-orphan-log-retention pass/fail status on CI test-scripts (3/12) + _RUN_WD WARN/ERROR diagnostics in durable suite logs"
  cadence: "every PR, push, and merge_group CI run on shard test-scripts (3/12)"
  alert_target: "GitHub required `test` check + merge-queue status (blocks merge on failure)"
  configured_in: ".github/workflows/ci.yml (test-scripts matrix) and scripts/test-all.sh (run_suite scripts/test-all-orphan-log-retention)"

error_reporting:
  destination: "CI job step log + durable suite log under ${SOLEUR_SCRATCH_BASE:-/var/tmp}/soleur-test-all-logs/ (#8940)"
  fail_loud: "on any C.9/C.10 failure, dump_arm_diag emits bounded newest tail (<=16 KiB / <=120 lines) prefixed with '    | ' + WRAP/RUNNER/child ps snapshot + optional shim state before cleanup_all deletes $TMP; _RUN_WD emits per-poll WARN lines and ERROR: runner died untrappably / ERROR: parent process gone"

failure_modes:
  - mode: "Simultaneous runner SIGKILL + parent exit races parent-death ahead of runner-death and leaves suite children unreaped (#9791)"
    detection: "C.10 deterministic ps-delay race arm in scripts/test-all-orphan-log-retention.test.sh asserts parent-liveness reached N/N AND runner died untrappably + child reaped"
    alert_route: "red test-scripts (3/12) CI check"
  - mode: "Live-parent untrappable runner death (including zombie runner) goes undetected"
    detection: "C.9 keep-alive parent arm + C.1 loop/post-break sliced structural pins on stat= -p $_RUN_WD_TOP_PID fail in scripts/test-all-orphan-log-retention.test.sh"
    alert_route: "red test-scripts (3/12) CI check"
  - mode: "C.9/C.10 failure diagnostics lost on EXIT or leak monitor-matching ERROR lines into CI logs"
    detection: "C.11 diagnostic-dump contract arm asserts newest marker retention, line-001 truncation, guttered ERROR survival, line cap, and zero ^[[:space:]]*ERROR: (parent process gone|runner died untrappably) lines"
    alert_route: "red test-scripts (3/12) CI check"

logs:
  where: "CI job logs (gh run view <id> --log) and durable suite logs under ${SOLEUR_SCRATCH_BASE:-/var/tmp}/soleur-test-all-logs/"
  retention: "GitHub Actions log retention (90d); durable local logs age-reaped at 14d by _gc_durable_logs (#9117)"

discoverability_test:
  command: "python3 -c \"print('ok' if '_wd_reap_retained_kids' in open('scripts/test-all.sh').read() and 'dump_arm_diag' in open('scripts/test-all-orphan-log-retention.test.sh').read() else 'fail')\""
  expected_output: "ok"
```

## Research Insights

### Premise Validation (Phase 0.6)

- **Target issue `#9791`:** Verified `OPEN` via `gh issue view 9791`. Six comments confirm ongoing recurrences both before and after PR `#10787` (including merge-group runs `48119466114` on 2026-12-08, `48410022474` on 2026-12-09, and `48529642468` on 2026-12-10).
- **Cited issues & PRs (verified live via `gh` + `git merge-base --is-ancestor`):** `#9701` (`CLOSED`, separate `_ENUM_WATCHDOG` hazard), `#8993` / PR `#9034` (`MERGED`, commit `36272b43ed`), `#9686` / PR `#9687` (`MERGED`, commit `361b20347f` — added `_RUN_WD` debounce + C.9), `#10649` / PR `#10787` (`MERGED`, commit `b891b9a3e2` — widened C.9 wait budgets to 60s/90s/30s + 6s settle, leaving the failure string at `within 20s`).
- **Cited files on `origin/main`:** `scripts/test-all.sh` (`_RUN_WD` block at `_RUN_WD_POLL_S`..`_RUN_WD_PID=$!`) and `scripts/test-all-orphan-log-retention.test.sh` (C.9) exist and match `HEAD` byte-for-byte (`git diff --stat origin/main..HEAD` empty).
- **ADR corpus grep (`watchdog|_RUN_WD|orphan-log-retention`):** No ADR governs `_RUN_WD` internals or rejects this fix. `ADR-276` amendment item 5 (2026-10-16) cites `scripts/test-all-orphan-log-retention` as a known flake (>20 queue-run failures), which is why `scripts/ci-oracle-lane-suites.txt:26` and `scripts/ci-oracle-lane.test.sh:1245` exclude it from the oracle lane.
- **Collision pre-check (`collision-precheck.sh 9791`):**
  - PR `#13902` (`feat-one-shot-9791`, draft, 0 files): this branch's own WIP carrier PR.
  - PR `#9051` (`feat-one-shot-codex-web-live-paths`, draft): unrelated feature PR that hit `#9791` in CI; verified via `gh pr view 9051 --json files` that it touches zero `test-all`/`orphan` files.
  - PR `#13897` (`docs-13318-postmerge-measurements`): touches only `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`.
  - Foreign `test-all.sh` processes running in sibling worktrees (`feat-credential-broker-pr3b-11637`, `feat-one-shot-13849-rebalance-k12-shards`) noted; planning makes zero `test-all.sh` runs.

### Root Cause — Verified Live from CI Logs & Deterministic Local Reproduction

Live inspection of failed CI logs (`gh run view 48529642468 --job 149093691763 --log-failed` and `gh run view 48410022474 --job 148683147799 --log-failed`) disproves the prior `#10649`/`#10787` "scheduler starvation >20s" hypothesis:

- In both December 2026 failures, the runner was completely responsive: Parts A through C.8 completed in ~49s (each `napfx` `sleep 8` arm took ~8.5s), C.9's `MARKER-SLEEP-FX` appeared in ~0.45s, `sleep 6` ran, and `kill -KILL` landed at `+6.45s` (`11:20:04.983Z` / `21:47:35.376Z`).
- Then C.9 waited the **entire 90s death-line budget + 30s child-absence budget (120s total -> ~169s suite runtime)** with zero announcement and the `sleep 617.<pid>` child still alive (`pid 173804` / `pid 172578`).
- **Deterministic reproduction (verified locally against unmodified `scripts/test-all.sh` in `/tmp`):** Pausing `ps -o lstart= -p $RUNNER_PID` via a `PATH` shim for 0.5s while landing `kill -KILL $RUNNER_PID` reproduced the exact failure 100% deterministically and exposed the hidden `out-c9.log`:
  ```text
  MARKER-SLEEP-FX
  WARN: parent-liveness poll failed (leg=kill0, 1/3 consecutive) (#9686)
  WARN: runner-liveness poll failed (leg=kill0, 1/3 consecutive) (#9686)
  WARN: parent-liveness poll failed (leg=kill0, 2/3 consecutive) (#9686)
  WARN: runner-liveness poll failed (leg=kill0, 2/3 consecutive) (#9686)
  WARN: parent-liveness poll failed (leg=kill0, 3/3 consecutive) (#9686)
  ERROR: parent process gone — orphaned test-all run terminating itself and in-flight suite children (#8993)
  === surviving sleep child ===
  3274916 sleep 917.3271701
  ```

### Mechanism Minimality Gate (Phase 0.6b)

- **Property List:**
  - **P1:** When a runner dies untrappably (`SIGKILL`/OOM) and its parent also exits (simultaneous death racing the two watchdog legs), `_RUN_WD` MUST reap the runner's retained-snapshot suite children and their transitive descendants, emit `ERROR: runner died untrappably`, and MUST NOT signal a dead/recycled runner PID.
  - **P2:** When a runner dies untrappably while its parent stays alive (including zombie runner if parent has not reaped it yet, or runner dying mid-`ps`), `_RUN_WD` MUST detect runner death, emit `ERROR: runner died untrappably — reaping its in-flight suite children (#8993)`, and reap retained-snapshot children.
  - **P3:** C.9 MUST keep its wrapper parent genuinely alive across the runner-death window so C.9 tests the live-parent runner-death contract rather than racing parent-death, and a dedicated deterministic regression arm (C.10) MUST pin the simultaneous runner+parent death race through the post-`break` guard.
  - **P4:** On any C.9/C.10 failure, the suite MUST emit bounded, `    | `-prefixed newest `out-*.log` contents and process/shim state before `EXIT` cleanup deletes `$TMP`, without emitting lines that false-trip `main-health-monitor.yml:1092` or `watchdog-debounce-soak-9686.sh:166`.
  - **P5:** C.9 failure messages MUST interpolate the actual wait-budget constants rather than hardcoding stale durations (`within 20s`).
- **Mechanism Audit (grepped `scripts/test-all.sh`, `scripts/test-all-orphan-log-retention.test.sh`, `scripts/*.test.sh`):**
  - `_RUN_WD` post-`break` dead-runner guard + `_wd_reap_retained_kids` + `stat=Z*`/empty-`stat`/`lstart` check on runner leg → buys P1, P2; no existing mechanism covers it (`scripts/test-all.sh:5479-5514` currently clobbers `_wd_kids`).
  - Keep-alive wrapper in C.9 + deterministic simultaneous-death regression arm C.10 (reusing `SHIMBIN/ps` `WD_SHIM_PIDFILE`/`WD_SHIM_DIR`) → buys P3; C.9's `; wait` wrapper currently exits immediately.
  - Bounded `    | `-prefixed `dump_arm_diag` helper + parameterized budget constants + C.11 contract check → buys P4, P5.
- **Cut List:**
  - Separate persistent file copy outside `$TMP` for C.9 diagnostics → **CUT** (P4 is already covered by printing bounded diagnostics into suite output, which `scripts/test-all.sh`'s `#8940` tee automatically retains in durable `scripts__test-all-orphan-log-retention.log` AND surfaces directly in CI job logs).
  - Three extra `WD_SHIM_*` env vars (`WD_SHIM_RUNNER_PIDFILE`, `WD_SHIM_ARM_FILE`, `WD_SHIM_HIT_FILE`) → **CUT** in Plan Review (reuse `WD_SHIM_PIDFILE` + `WD_SHIM_DIR`).
  - Re-enabling `scripts/test-all-orphan-log-retention` in `scripts/ci-oracle-lane-suites.txt` → **CUT** (CTO ruling T2: out of scope for `#9791`; requires post-merge soak evidence per ADR-276).

### Plan Review Revisions Applied (2026-12-10)

Reviewed in parallel by `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:code-simplicity-reviewer`, and `soleur:engineering:cto` (DevEx advisory):

1. **C.10 shim timing fixed (P0 — all 4 reviewers):** Capture live `ps` output *before* touching `$dir/hit` and sleeping `1.5s`, then print the captured live `lstart`, AND assert `WARN: parent-liveness poll failed (leg=(kill0|zombie), N/N` in `$out` so C.10 deterministically forces Poll `N` into the post-`break` dead-runner guard even with Phase 2.2's in-loop empty-`lstart` check active.
2. **Non-whitespace diagnostic gutter `    | ` (P1 — SpecFlow + Architecture):** Plain 4-space indent still matches `watchdog-debounce-soak-9686.sh:166`'s `^${ts_re}[[:space:]]+ERROR:`; switched to `    | ` gutter and tightened C.11's negative assertion to `^[[:space:]]*ERROR: (parent process gone|runner died untrappably)`.
3. **Sliced C.1 pins & `tail -1` on `kid_kill_line` (P1/P2 — Architecture + Simplicity):** Split `wd_block` at `^    done$` into `wd_loop` and `wd_post` so Mutation Row 3 and post-`break` dispatch cannot hide behind sibling occurrences; updated line 71 `head -1` → `tail -1` so Mutation Row 4 still pins the live-runner parent-death loop.
4. **Tail truncation direction & `dump_arm_diag` guards (P2 — all 4 reviewers):** Switched `tail -n 120 | head -c 16384` → `tail -c 16384 | tail -n 120` (keeps newest bytes, avoids SIGPIPE); guarded empty PIDs/paths/`sbx_dir` and switched to `awk`-filtered `ps -eo` capped to 20 lines; added optional 7th `<shim-dir>` arg.
5. **C.9 keep-alive headroom, early trap, stdio detach, and single `cleanup_all` EXIT trap (P2 — all 4 reviewers):** Derived `C9_KEEPALIVE_S=150` (`> 90+30`), installed `TERM` trap before running `test-all.sh`, detached `sleep` stdio, consolidated `EXIT` cleanup into `cleanup_all()`, cleared `C9_WRAP_PID`/`C10_WRAP_PID` post-wait, and aligned C.9 assertion to flake-free `! grep -q 'parent process gone' "$out"`.

### Institutional Learnings Applied

- `knowledge-base/project/learnings/technical-debt/ps-column-padding-pipefail-and-ownpid-probes-can-silently-kill-a-bash-watchdog-20261007.md` (`#9686` / PR `#9687`): guard every `ps`/`pgrep` read in `$( )` with `|| true` under `set -euo pipefail`; strip whitespace from numeric `ps` outputs; keep `$BASHPID` primary own-pid discovery; avoid `producer | grep -q` under `pipefail` + ignored `SIGPIPE`.
- `knowledge-base/project/learnings/2026-09-28-a-watchdogs-own-teardown-order-decides-whether-its-escalation-fires.md` (`#8993` / PR `#9034`): escalate children to completion before signaling the runner; use retained child snapshots when the runner is gone because children reparent to init.
- `knowledge-base/project/learnings/bug-fixes/2026-09-25-the-watchdog-fixing-the-spin-held-the-pipe-it-guarded.md` (`#8761`): `kill -0` returns 0 on unreaped zombies — check `ps -o stat=` for `Z*`; track background sleeps with `_wd_sleep=$!` + `TERM` trap so disarm never leaks a sleep holding inherited stdout.
- `knowledge-base/project/learnings/2026-10-11-a-runner-arm-above-the-splice-window-fires-inside-every-sibling-sandbox.md`: `_RUN_WD` sits above the `tc_acquire`..`tc_epilogue` splice window, so edits execute inside every sandboxed runner suite.

## Research Reconciliation — Spec vs. Codebase

| Issue / prior claim | Codebase reality (verified live) | Plan response |
|---|---|---|
| `#9791` body: "PR #9051 will retain bounded C.9 failure diagnostics ... runtime correction requires evidence from a recurrence" | PR `#9051` (`feat-one-shot-codex-web-live-paths`) is still draft and touches zero `test-all`/`orphan` files; meanwhile 5+ recurrences have occurred and the exact race is now 100% reproduced locally against `origin/main` | Deliver BOTH bounded gutter-prefixed C.9 failure diagnostics AND the verified runtime + fixture fix in one PR |
| `#10649` / PR `#10787`: "on a loaded merge_group shard the 1s watchdog poll and the debounce took >20s" | Live CI logs (`48529642468`, `48410022474`) show C.9's marker in 0.45s and kill at +6.45s, then a full 90s+30s=120s timeout because parent-death beat runner-death and clobbered `_wd_kids` | Fix the actual root cause (post-`break` dead-runner reap + C.9 keep-alive wrapper) while keeping the generous bounded-poll budgets |
| `#9791` comment 6: "The first message's `20s` text is stale relative to the current test body (90s / 30s)" | Confirmed at `scripts/test-all-orphan-log-retention.test.sh:761,768` (`deadline=$(( SECONDS + 90 ))` vs literal `within 20s`) | Parameterize budgets into `C9_*_BUDGET_S` constants and interpolate into both failure strings (`lines 768, 786`) |
| `scripts/test-all-orphan-log-retention.test.sh:730-737`: "kill -KILL the RUNNER while the PARENT stays alive" | `( env ... bash "$SBX_C9/test-all.sh" >"$out" 2>&1; wait ) &` exits immediately when `RUNNER_PID` dies (`wait` returns immediately with 0 background jobs) | Keep `WRAP_PID` alive in C.9 with early-trapped detached `sleep "$C9_KEEPALIVE_S"` (150s), and add C.10 explicitly testing simultaneous runner+parent exit |

## Open Code-Review Overlap

- `#7942` (`Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate`): **acknowledge** — touches `scripts/test-all.sh` only via `SUITE_GLOBS` (`plugins/soleur/test/*.test.sh`). Different subsystem and concern from `_RUN_WD`; remains open.
- `scripts/test-all-orphan-log-retention.test.sh`: `None`.

## Guard Contract

`scripts/test-all-orphan-log-retention.test.sh` is an assertion-based guard certifying `_RUN_WD` process supervision and failure-diagnostic retention.

### Guard 1 — `_RUN_WD` untrappable runner-death reap under live-parent and simultaneous-parent-death

**Property.** An untrappable (`SIGKILL`/OOM) runner death always emits `ERROR: runner died untrappably — reaping its in-flight suite children (#8993)` and reaps the retained-snapshot suite children and their transitive descendants, whether the parent stays alive or exits simultaneously with the runner, and any C.9/C.10 failure prints bounded `    | `-prefixed diagnostics before `$TMP` is deleted.

**Assembly.** Every exit path out of `_RUN_WD`'s `while :; do` poll loop in `scripts/test-all.sh` (the in-loop `_wd_top_fails >= _RUN_WD_FAILS_N` arm AND the post-`break` parent-death reap block) must route an already-dead or zombie `$_RUN_WD_TOP_PID` through the single `_wd_reap_retained_kids` chokepoint inside `wd_block` (above `while :; do`). Verification rides through `wd_loop`/`wd_post` comment-stripped sliced structural pins (C.1), the `tail -1` child-before-runner TERM order pin plus `wd_post_code` presence check, the live-parent runner-death arm (C.9), the deterministic live-`lstart`-delayed simultaneous-death arm (C.10), and the `dump_arm_diag` contract arm (C.11) in `scripts/test-all-orphan-log-retention.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the post-`break` dead-runner guard in `scripts/test-all.sh` so post-`break` unconditionally clobbers `_wd_kids` with `_wd_descendants "$_wd_self" "$_RUN_WD_TOP_PID"` | RED — C.10 forces Poll `N` into post-`break` (returning live pre-kill `lstart` on Poll 1) and fails both assertions (missing `runner died untrappably`, unexpected `parent process gone`, surviving `sleep` child) + C.1 `wd_post` pin fails |
| 2 | Remove `_wd_reap_retained_kids` invocation from the in-loop `_wd_top_fails` threshold arm (guard's own dispatch — runner-death leg stops reaping) | RED — C.9 live-parent runner-death arm fails (no `runner died untrappably` line and surviving child) + C.1 `wd_loop` pin fails |
| 3 | Remove the `ps -o stat= -p "$_RUN_WD_TOP_PID"` zombie check from the in-loop runner-liveness leg (while leaving the post-`break` copy intact) | RED — C.1 `wd_loop_code`-scoped structural pin fails |
| 4 | Reorder or delete the live-runner parent-death child-TERM loop relative to `kill -TERM "$_RUN_WD_TOP_PID"` | RED — `tail -1` `kid_kill_line < top_kill_line` order pin and `wd_post_code` presence pin fail |
| 5 | Replace the `    \| ` gutter in `dump_arm_diag` with plain 4 spaces or drop prefixing | RED — C.11 (which places both `ERROR:` lines at lines 148–149 inside the last 120 lines) fails because `grep -cE '^[[:space:]]*ERROR: (parent process gone|runner died untrappably)'` returns `2 != 0` and positive gutter checks fail |
| 6 | Neuter `runner-lstart-delay` in `SHIMBIN/ps` so it never fires (harness row) | RED — C.10 anti-vacuity hit-marker (`$sdir_c10/hit`) and parent-liveness `N/N` assertions fail |
| 7 | Pass a clean 20-line log without `ERROR:` lines to `dump_arm_diag`, or run C.9/C.10 with `SOLEUR_TEST_ALL_WD_FAILS_N=2` (must-pass non-canonical input permitted by contract; note C.8 hardcodes `N=3` when running the full file) | PASS — `dump_arm_diag` emits `    \| `-prefixed content within line cap; C.9/C.10 still detect and reap under non-default valid `FAILS_N` |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "retain the private fixture log and watchdog process/trace evidence on failure" (`[issue #9791 body]`) | Phase 1.1 (`dump_arm_diag` wired into C.9 & C.10), Phase 1.7 (C.11), AC-4, AC-5 | mapped |
| 2 | "diagnose any recurrence using that evidence; keep the issue open until the underlying failure is explained and a demonstrated correction or concrete workaround is verified" (`[issue #9791 body]`) | Root cause verified live + deterministic repro in `## Research Insights`, Phase 1.3 (C.9 keep-alive wrapper), Phase 1.5–1.6 (C.10 race regression arm), Phase 2.1–2.4 (`_RUN_WD` fix in `scripts/test-all.sh`), AC-1, AC-2, AC-3 | mapped |
| 3 | "The first message's `20s` text is stale relative to the current test body: the code now polls up to 90s for the death line and 30s for child absence, but the failure string still says 20s." (`[issue #9791 comment 6]`) | Phase 1.2 (`C9_*_BUDGET_S` constants interpolated into failure messages), AC-6 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/test-all.sh`: `_wd_reap_retained_kids` + post-`break` dead-runner guard + runner-liveness `stat=Z*`/empty-`stat`/`lstart` check (Phase 2.1–2.4) | asks 2 ("until the underlying failure is explained and a demonstrated correction or concrete workaround is verified") | asked |
| `scripts/test-all-orphan-log-retention.test.sh`: `dump_arm_diag` bounded gutter-prefixed failure diagnostics + `cleanup_all` EXIT trap (Phase 1.1) | asks 1 ("retain the private fixture log and watchdog process/trace evidence on failure") | asked |
| `scripts/test-all-orphan-log-retention.test.sh`: `C9_*_BUDGET_S` constants + updated failure strings (Phase 1.2) | asks 3 ("the code now polls up to 90s for the death line and 30s for child absence, but the failure string still says 20s") | asked |
| `scripts/test-all-orphan-log-retention.test.sh`: C.9 keep-alive wrapper fix (Phase 1.3) | asks 2 ("a demonstrated correction or concrete workaround is verified") | asked |
| `scripts/test-all-orphan-log-retention.test.sh`: C.10 deterministic simultaneous-death regression arm + `SHIMBIN/ps` `runner-lstart-delay` mode (Phase 1.5–1.6) | asks 2 ("a demonstrated correction ... is verified") | inferred — justification: without a deterministic shim-synchronized race arm that returns live pre-kill `lstart` on Poll 1, C.10 cannot reproduce the ~7–8% CI race through the post-`break` guard or prove the Phase 2 `_RUN_WD` fix RED→GREEN (`cq-write-failing-tests-before`) |
| `scripts/test-all-orphan-log-retention.test.sh`: C.11 `dump_arm_diag` contract self-check + sliced C.1 pins & `tail -1` order pin (Phase 1.4, 1.7) | asks 1 & 2 ("retain the private fixture log and watchdog process/trace evidence on failure") | inferred — justification: verifies diagnostic retention is not dead code, pins non-whitespace gutter against `.github/workflows/main-health-monitor.yml:1092` and `scripts/followthroughs/watchdog-debounce-soak-9686.sh:166`, and prevents vacuous whole-block/head-1 pins |

### Split Assessment

- Subsystems touched: 1 — `scripts/`
- Planned files: 2 | Estimated changed lines: ~215
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] AC1 (`scripts/test-all.sh`, `_RUN_WD` post-`break` block & `_wd_reap_retained_kids`): When `$_RUN_WD_TOP_PID` dies untrappably (`SIGKILL`) and its parent exits simultaneously so the parent-liveness leg wins the debounce race and `break`s, `_RUN_WD` detects that `$_RUN_WD_TOP_PID` is dead/zombie, emits `ERROR: runner died untrappably — reaping its in-flight suite children (#8993)` (and NOT `ERROR: parent process gone`), reaps the retained-snapshot suite children and their transitive descendants via TERM → 2s → KILL, and does NOT signal `$_RUN_WD_TOP_PID` — verified deterministically by arm C.10 (including anti-vacuity proof that parent-liveness reached `N/N` before reap; RED before Phase 2, GREEN after Phase 2).
- [ ] AC2 (`scripts/test-all.sh`, `_RUN_WD` in-loop runner-liveness leg): The runner-liveness leg checks `ps -o stat= -p "$_RUN_WD_TOP_PID"` for `Z*` and re-checks `! kill -0 "$_RUN_WD_TOP_PID"` when `ps -o stat=` or `ps -o lstart=` returns empty (while keeping a transient `ps` outage on a live runner inconclusive/healthy by code structure) — verified by comment-stripped `wd_loop_code`/`wd_post_code` sliced C.1 structural pins and C.9/C.10 behavioral runs.
- [ ] AC3 (`scripts/test-all-orphan-log-retention.test.sh`, C.9): C.9's early-trapped wrapper keeps `WRAP_PID` genuinely alive for `C9_KEEPALIVE_S` (150s > 90+30s) with detached stdio across the runner-death and reap window, asserts `! grep -q 'parent process gone' "$out"`, and cleanly terminates `WRAP_PID` + its keep-alive child on normal teardown and abnormal `EXIT` (via `cleanup_all()`).
- [ ] AC4 (`scripts/test-all-orphan-log-retention.test.sh`, `dump_arm_diag` in C.9/C.10): On any C.9 or C.10 failure (unresolved runner PID, missing death announcement, unexpected `parent process gone`, or surviving child), `dump_arm_diag` prints once per failing arm BEFORE killing surviving children/wrappers: the bounded newest tail (`tail -c 16384 | tail -n 120 | awk '{ printf "    | %s\n", $0 }'`), `    | `-prefixed `WRAP_PID`/`RUNNER_PID`/sandbox/sleep `ps` state (guarded for empty PIDs/paths, `ENVIRON`-passed `awk`, capped to 20 lines), and optional shim-dir state before `cleanup_all` removes `$TMP`.
- [ ] AC5 (`scripts/test-all-orphan-log-retention.test.sh`, C.11): Arm C.11 deterministically verifies `dump_arm_diag` preserves `MARKER-DIAG-C11` (line 150), truncates `line-001`, preserves both `    | ERROR: parent process gone` and `    | ERROR: runner died untrappably` (lines 148–149), enforces total lines `<= 160`, and emits zero lines matching `^[[:space:]]*ERROR: (parent process gone|runner died untrappably)`.
- [ ] AC6 (`scripts/test-all-orphan-log-retention.test.sh`, C.9 budget constants): No stale `within 20s` failure text remains in `scripts/test-all-orphan-log-retention.test.sh`; C.9 failure messages interpolate `C9_DEATH_BUDGET_S` (90) at line 768 and `C9_REAP_BUDGET_S` (30) at line 786.
- [ ] AC7 (regression & meta-guard parity): `bash scripts/test-all-orphan-log-retention.test.sh`, `bash scripts/test-all-killed-classification.test.sh` (including AC8 clean-run tail byte-parity), `bash scripts/test-all-runtime-ceiling.test.sh`, `bash scripts/followthroughs/watchdog-debounce-soak-9686.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh` (counts stay `9` and `3`), `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater`, and `python3 scripts/lint-shell-capture-exit.py` all exit 0.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — internal CI/test-runner process-supervision bug fix confined to `scripts/test-all.sh` and `scripts/test-all-orphan-log-retention.test.sh`. Technical design forks (Items T1 and T2) were ruled by `soleur:engineering:cto` on 2026-12-10 and persisted in `knowledge-base/project/specs/feat-one-shot-9791/decision-challenges.md`.

## Test Scenarios

- **S1 (`integration` — C.10 regression, RED before Phase 2 / GREEN after Phase 2):** Given a sandboxed `test-all.sh` running `sleepfx.sh` under a wrapper that exits immediately when `RUNNER_PID` dies and `SHIMBIN/ps` (`runner-lstart-delay`) capturing live `ps -o lstart= -p $RUNNER_PID` first, touching `$sdir_c10/hit`, sleeping 1.5s, and returning that live `lstart`, when `kill -KILL "$RUNNER_PID"` fires after `$sdir_c10/hit` appears, then `$out` contains `WARN: parent-liveness poll failed (leg=(kill0|zombie), ${fails_n}/${fails_n}` AND `ERROR: runner died untrappably — reaping its in-flight suite children (#8993)` (NOT `ERROR: parent process gone`), and `sleep $SLEEPTOK` is reaped within `${C9_REAP_BUDGET_S}s`.
- **S2 (`integration` — C.9 live-parent runner death):** Given C.9's early-trapped keep-alive wrapper holding `WRAP_PID` alive (`S`, unchanged `lstart`) for `C9_KEEPALIVE_S=150s`, when `kill -KILL "$RUNNER_PID"` fires after `MARKER-SLEEP-FX` + settle, then `ERROR: runner died untrappably` appears in `out-c9.log`, `ERROR: parent process gone` does NOT appear, `sleep $SLEEPTOK` is reaped, and `WRAP_PID` plus its detached keep-alive sleep are cleanly terminated at arm teardown.
- **S3 (`unit` — C.11 diagnostic dump contract):** Given a synthetic 150-line log file under `$TMP` with `line-001`..`line-147`, column-0 `ERROR: parent process gone` (line 148), column-0 `ERROR: runner died untrappably` (line 149), and `MARKER-DIAG-C11` (line 150), when `dump_arm_diag` runs, then stdout contains `MARKER-DIAG-C11` and both `    | ERROR: ...` lines, omits `line-001`, has `<= 160` lines, and `grep -cE '^[[:space:]]*ERROR: (parent process gone|runner died untrappably)'` is `0`.
- **S4 (`unit` — C.1 sliced structural pins & order pin):** Given `wd_block` extracted from `scripts/test-all.sh` and comment-stripped into `wd_loop_code` and `wd_post_code`, when structural pins run, then `arm_count==1`, `tail -1` `kid_kill_line < top_kill_line`, `kill -TERM "$_wd_kid"` in `wd_post_code`, `break_forms==0`, `break_total==1`, `init_counters==5`, `ps -o stat= -p "$_RUN_WD_TOP_PID"` in both slices, `_wd_reap_retained_kids` in both slices, and empty-`lstart` `! kill -0` re-check in `wd_loop_code` all hold.
- **S5 (`integration` — sibling suite parity):** Given the edited `scripts/test-all.sh`, when `test-all-killed-classification.test.sh` (AC8), `test-all-runtime-ceiling.test.sh`, `watchdog-debounce-soak-9686.test.sh`, `fixture-relative-assert.test.sh`, `lint-trap-tempfile-ownership.py --check-highwater`, and `lint-shell-capture-exit.py` run, then all exit 0 with zero baseline regressions.

## Dependencies & Risks

- **Risk: `kid_kill_line < top_kill_line` pin masks a reorder or deletion of the live-runner parent-death loop if `head -1` stays.** Mitigation: updated to `tail -1` plus `grep -q 'kill -TERM "\$_wd_kid"' <<<"$wd_post_code"` in Phase 1.4.
- **Risk: C.9 keep-alive `sleep` leaks, hangs `cleanup_all()`, or holds capture pipes open on abort.** Mitigation: install `TERM` trap (guarding `wait "$_keep"` inside `if [[ -n "$_keep" ]]`) before running `test-all.sh`, detach stdio on `sleep` and the outer subshell, sweep `sleepfx.sh`/`sleep $SLEEPTOK` first in `cleanup_all()` with bounded 1s `TERM`→`KILL` on tracked wrappers, and clear `C9_WRAP_PID`/`C10_WRAP_PID` immediately after normal `wait`.
- **Risk: `fixture-relative-assert` count increases from `3` on `scripts/test-all-orphan-log-retention.test.sh`.** Mitigation: define `cleanup_all()` strictly AFTER `TMP=$(mktemp -d) || exit 2` and `assert_fixture_dir "$TMP"` so upward `_chain_root` resolves `rm -rf "$TMP"` to `mktemp-abs`, keep `dump_arm_diag` free of output redirects, and verify with `bash plugins/soleur/test/fixture-relative-assert.test.sh`.
- **Risk: `dump_arm_diag` fails under `set -uo pipefail`, self-matches `awk` argv, or blows past line caps on empty `$sbx_dir`.** Mitigation: guard empty PIDs/paths/`sbx_dir`, use `tail -c 16384 | tail -n 120 | awk` (zero SIGPIPE, clean trailing newline), pass `_DIAG_SBX`/`_DIAG_TOK` via `ENVIRON` on `awk` using `index()` capped to `++n <= 20`, and append `|| true` on every diagnostic pipeline.

## References & Research

- Target issue: `#9791` (`OPEN`, CI runs `37840920141`, `38132432806`, `38315700846`, `38321608189`, `48119466114`, `48410022474`, `48529642468`)
- Related closed issues / PRs: `#8993` / PR `#9034` (`36272b43ed`), `#9686` / PR `#9687` (`361b20347f`), `#10649` / PR `#10787` (`b891b9a3e2`), `#9701`
- Precedent plan: `knowledge-base/project/plans/archive/20261013-062704-2026-10-07-fix-test-all-parent-death-watchdog-debounce-plan.md`
- Learnings: `knowledge-base/project/learnings/technical-debt/ps-column-padding-pipefail-and-ownpid-probes-can-silently-kill-a-bash-watchdog-20261007.md`, `knowledge-base/project/learnings/2026-09-28-a-watchdogs-own-teardown-order-decides-whether-its-escalation-fires.md`, `knowledge-base/project/learnings/bug-fixes/2026-09-25-the-watchdog-fixing-the-spin-held-the-pipe-it-guarded.md`
- Technical rulings: `knowledge-base/project/specs/feat-one-shot-9791/decision-challenges.md`
