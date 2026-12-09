---
title: "chore: route shellcheck through a niced, host-locked wrapper and make review-scan-gate load-aware"
type: chore
date: 2026-12-06
slug: chore-shellcheck-polite-wrapper-and-load-aware-scan-gate
branch: feat-one-shot-13636-shellcheck-polite
issue: 13636
closes: [13636]
priority: p2-medium
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# chore: route shellcheck through a niced, host-locked wrapper and make review-scan-gate load-aware

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-06
**Sections enhanced:** Technical Approach, Files to Edit, Guard Contract, Scope Check, Acceptance Criteria, Test Scenarios, Implementation Phases, Risks & Mitigations
**Research & review agents used:** `soleur:engineering:cto` (Rule interface), `soleur:engineering:research:repo-research-analyst`, `soleur:engineering:research:learnings-researcher`, `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:test-design-reviewer`

### Key Improvements

1. **Closed 13 SpecFlow/Security/Test-Design defects before coding:** resolved `sleep` absence from `new_arm()` PATH (avoiding 100% CPU busy-spin via `type -P sleep` + `python3 -I` fallback), fixed `write_timeout` Python stub (`close_fds=False`, `SIGTERM` child termination, `flock` duration honoring), fixed bash 3.2 empty-array `${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"}` and centi-unit arithmetic, closed trailing-slash symlink bypass on `SOLEUR_SHELLCHECK_LOCK_DIR`, tracked `_SP_FD_OPEN=1` for `SIGTERM` during lock wait, and fixed `fixture-scan.py` function-placement and `lint-shell-capture-exit.py` S3/S4 traps.
2. **Discovered 3rd `actionlint` site & missing CI manifest files:** Verify-the-Negative found `plugins/soleur/skills/verification-scaffold/test/manifest.test.sh:121` (routed in Phase 3) and confirmed `scripts/suite-durations.tsv` + `scripts/suite-shard-legs.tsv` must be regenerated via `scripts/regenerate-shard-manifest.py` so `test-all-corpus-weight-budget.test.sh` and `scripts-shard-manifest.test.sh` stay green.
3. **Measured exact operational baselines:** empirically verified serialized `actionlint` across all 112 workflows (`75 s` uncontended -> raised `lint-workflows.sh` timeout to `300 s`), verified `.github/workflows/cla.yml` has 0 `run:` steps (replaced vacuous test with a synthesized `run:`-bearing fixture), and measured `plugins/soleur/skills/review/SKILL.md` byte-budget headroom (`682` bytes remaining -> budgeted delta well under `+632` bytes).

### New Considerations Discovered

- `plugins/soleur/skills/review/scripts/review-scan-gate.sh` currently runs `timeout` in the foreground, causing bash to defer `trap 'exit 143' TERM` for up to 30 s; switching lock wait, scan execution, and load sleep to async `& pid=$!; wait` makes `SIGTERM` exit in `0.02 s` with empty `TMPDIR`, zero orphaned `shellcheck`, and released lock.
- Unreadable `POLITE_LIB` in `review-scan-gate.sh` degrades open loudly with a stderr warning (per ADR-178 §5) inside the shell arm only, so `--probe`, `skip`, and `semgrep`-only runs never fail or emit `command not found` in `_cleanup()`.

## Overview

Parallel agent sessions on a shared host can stack concurrent `shellcheck` processes (~880–944 MB RSS and a full CPU core each), degrading interactive responsiveness and causing `plugins/soleur/skills/review/scripts/review-scan-gate.sh` to emit false `unscannable-timeout` refusals on scripts that finish in ~3–4 s on a quiet machine. This plan introduces one shared, bash 3.2-safe dual-mode wrapper (`plugins/soleur/scripts/lib/shellcheck-polite.sh`, per ADR-178) that serializes `shellcheck` runs behind a per-UID host-wide `flock` lock and lowers scheduling priority with `nice -n 19` and `ionice -t -c3`, routes every local `shellcheck` invocation (the review scan gate, `scripts/lint-workflows.sh`, the 5 direct-`shellcheck` test suites, and `verification-scaffold/test/manifest.test.sh`'s `actionlint` call) through it, makes `review-scan-gate.sh` exclude lock wait from its 30 s scan bound and early-kill `137` check, adds a bounded single high-load wait-and-retry with `load=<load1>/<ncpu>` reporting and non-splitting `next:` advice on high-load timeout refusals, and updates `plugins/soleur/skills/review/SKILL.md`, `ADR-324`, the shard manifests, and the test suites to match.

## Research Insights

### Premise Validation (Plan Phase 0.6)

- **Target issue `#13636`:** OPEN (`gh issue view 13636`). Own draft PR `#13637` is open on `feat-one-shot-13636-shellcheck-polite`; no colliding foreign PR exists (`collision-precheck.sh` reported only our own `#13637` and unrelated `test-all.sh` processes in another worktree).
- **Cited refs:** `#13098` CLOSED (per-file bounded scanning in `review-scan-gate.sh`); `#13222` OPEN (`cutover-inngest-workflow.test.sh` splitting — explicitly out of scope); PR `#13614` OPEN (motivated this issue after 4 consecutive `unscannable-timeout` refusals under load).
- **ADR corpus check:**
  - `ADR-178` (`knowledge-base/engineering/architecture/decisions/ADR-178-shared-bash-primitives-ship-in-plugin.md`): mandates that shared bash primitives consumed by shipped plugin code live inside `plugins/soleur/scripts/lib/` with single-source-of-truth (no repo-root mirror) and `$SCRIPT_DIR`-relative resolution from in-plugin scripts. This governs the wrapper path (`plugins/soleur/scripts/lib/shellcheck-polite.sh` rather than #13636's illustrative `scripts/lib/shellcheck-polite.sh`).
  - `ADR-324` (`knowledge-base/engineering/architecture/decisions/ADR-324-review-scan-evidence-is-the-orchestrator-read.md`): defines the `SOLEUR_REVIEW_SCAN_GATE` stdout receipt contract, per-file 30 s bounded scanning, `unscannable-<reason>` rows, and static ASCII `next:` remedies. Will be amended in-scope.
  - `ADR-156` (enforced by `.claude/hooks/hook-input-contract.test.sh:441-505` `a1_idiom_ban`): bans `eval` in all non-test `.sh` files under `plugins/soleur/scripts/lib/`. Fixed FD `9` guarantees zero `eval`.
- **Call-site census (`git grep` across all `.sh`, `.bash`, `.ts`, `.js`, `.py`, `.yml`, `.yaml`, `Makefile`, `package.json`):**
  - **Direct `shellcheck` execution sites (6 total):** `plugins/soleur/skills/review/scripts/review-scan-gate.sh:340,354`, `apps/web-platform/infra/inngest-key-rotate-workflow.test.sh:208`, `apps/web-platform/infra/inngest-link-flip-workflow.test.sh:143`, `apps/web-platform/infra/inngest-nic-wait.test.sh:584,586`, `apps/web-platform/infra/key-rotate-workflow.test.sh:378`, `plugins/soleur/test/pr-overlap-preflight.test.sh:1191-1192`.
  - **Refuted premise (`fix-round-seats.sh`):** `plugins/soleur/skills/review/scripts/fix-round-seats.sh:53,157` only emits the seat leaf-name `shellcheck` from `SEAT_REGISTRY` and never invokes `shellcheck`.
  - **Indirect via `actionlint` (3 total):** `scripts/lint-workflows.sh:68` (local shared-host entry point — routes via `actionlint -shellcheck="$SHELLCHECK_POLITE"`), `plugins/soleur/skills/verification-scaffold/test/manifest.test.sh:121` (local test calling `actionlint -oneline` — also routed via `-shellcheck="$SHELLCHECK_POLITE"` when `shellcheck` is installed), and `.github/workflows/ci.yml:736` (isolated GitHub runner — stays unchanged).
  - **Prompt-only / unwired:** `plugins/soleur/skills/review/workflows/review.workflow.js:87-88` (LLM prompt text only; `review-scan-gate.test.sh:1149-1154` pins it unwired).

### Mechanism Minimality Gate (Plan Phase 0.6b)

**Property List:**

1. At most one `shellcheck` process per OS user executes at a time across concurrent sessions, worktrees, and repos on the shared host.
2. Every routed `shellcheck` process runs at lowest CPU and idle I/O scheduling priority (`nice -n 19`, `ionice -t -c3`) without failing when `nice`, `ionice`, or `flock` is absent or restricted.
3. Callers invoking the wrapper directly (`actionlint`, tests, CLI) observe identical stdin, stdout, stderr, and exit codes to bare `shellcheck`.
4. `review-scan-gate.sh` excludes host-lock wait time from both its 30 s `timeout -k 5s 30s` scan bound and its `SECONDS - sh_start < SH_BOUND` early-kill `137` classifier.
5. When a `review-scan-gate.sh` file scan times out while host load is high, the gate releases the lock, waits (bounded) for load to drop, retries at most once if load drops, and refuses with the measured `load=<load1>/<ncpu>` and non-splitting `next:` advice if load stays high or the retry times out under high load.
6. The wrapper resolves identically from both a repository checkout and an installed Soleur plugin cache without mirroring.

**Cut List (mechanisms checked against existing repo machinery and cut before design):**

- **Repo-root mirror `scripts/lib/shellcheck-polite.sh` + parity guard** -> Property 6 -> Cut: `plugins/soleur/scripts/lib/` already ships in both repo checkouts and marketplace installs per ADR-178; repo scripts already reach into `plugins/soleur/scripts/lib/` (`.claude/hooks/lib/incidents.sh:19,34`, `apps/web-platform/scripts/audit-sentry-extra-text-references.sh:79`).
- **Reusing `plugins/soleur/scripts/lib/session-state.sh` `acquire_lock`** -> Property 1 -> Cut: `session-state.sh` anchors locks to `git-common-dir` (per-repo, not machine-wide), requires bash 4+ associative arrays (`declare -gA`) and `eval` fd closing, and fails with rc 99 when `flock` is absent (breaking macOS/hermetic PATH).
- **Editing `plugins/soleur/skills/review/scripts/fix-round-seats.sh`** -> Property 1 -> Cut: `fix-round-seats.sh` never invokes `shellcheck`.
- **Routing `.github/workflows/ci.yml` `actionlint` step through the wrapper** -> Property 1 -> Cut: CI runs on an isolated single-job GitHub runner with no sibling agent contention; serializing goroutines there risks confounding the #7002 120 s deadlock guard.

### Empirical Host Measurements & Benchmarks

- **`actionlint -shellcheck=<wrapper>` verification (2026-12-06, `actionlint 1.7.7`, `shellcheck 0.11.0`):**
  - `actionlint` invokes `<wrapper> --norc -f json -x --shell <bash|sh> -e SC1091,SC2194,SC2050,SC2154,SC2157,SC2043 -` over **stdin** and parses JSON on **stdout**. Paths containing spaces were empirically verified to work intact without word-splitting.
  - Passing an executable wrapper when `shellcheck` is absent causes `actionlint` to exit `rc=3` (fatal error in `lint-workflows.sh:89-92`), whereas omitting `-shellcheck` when `shellcheck` is absent preserves `actionlint` `rc=0`.
  - **Serialized wall-clock benchmark:** running `actionlint -shellcheck=<locked-wrapper> .github/workflows/*.yml` across all **112 workflows** took **75 s** uncontended (`rc=1`, 1,040 output lines). Against `scripts/lint-workflows.sh:68`'s current `timeout 120`, 75 s leaves only 45 s of contention headroom — raising `lint-workflows.sh`'s timeout to `300` s prevents false #7002 `rc=124` deadlock alarms when another session holds the shellcheck lock.
- **`SIGTERM` & `flock` empirical matrix (GNU bash 5.3.20, coreutils 9.12, util-linux 2.42.4):**
  - Current `review-scan-gate.sh:354` runs `timeout` in the foreground, causing bash to defer `trap 'exit 143' TERM` until the 30 s timeout expires (`STILL ALIVE after 3.06s`). Switching the per-file scan invocation to background + `wait` (`& _scan_pid=$!; wait "$_scan_pid"`) with an `_cleanup` trap killing `$_scan_pid` and releasing the lock exits in **0.02 s** (`rc=143`, `tmp_left=0`, `sc_alive=NO`, `lock_free_after=YES`).
  - Standalone CLI `exec` mode (`{ exec 9>>"$lock"; } 2>/dev/null; timeout -k 5s N flock -E 75 -w M -x 9; exec nice -n 19 ionice -t -c3 "$SHELLCHECK_BIN" ${1+"$@"}`) keeps stdin untouched for `actionlint`, leaves zero intermediate wrapper PID, and releases FD 9 immediately in the kernel on `SIGTERM` or `SIGKILL` (`0.02s`, `sc_alive=NO`, `lock_free_after=YES`).
  - Blocked `SIGALRM` (`SigBlk: 0000000000002000`, #7697): bare `flock -w 1` hung past 3.5 s; wrapping `flock -w 1` in `timeout -k 1 3` unblocked `SIGALRM` and returned cleanly at 1.0 s.
  - `flock` default conflict exit code is `1`, which collides with `shellcheck`'s `rc=1` (findings). Passing `-E 75` separates lock conflict from `shellcheck` findings.
  - `ionice -c3` without `-t` aborts before exec (`rc=1`) on `EPERM` in restricted containers; `ionice -t -c3` ignores `ioprio_set` failure and execs `shellcheck` cleanly.
  - Under `review-scan-gate.test.sh`'s `new_arm()` minimal PATH (`env -i PATH="$arm/bin"`), `nice`, `ionice`, `flock`, `nproc`, `sysctl`, `awk`, `id`, `find`, AND `sleep` are ALL absent. Graceful `type -P` degradation + bash `$UID` + pure-bash `/proc/loadavg` + pure-bash `/proc/cpuinfo` + `python3 -I` stat/sleep fallbacks keep all hermetic arms working with zero extra required binaries.
- **`plugins/soleur/skills/review/SKILL.md` byte budget (`plugins/soleur/test/skill-body-budget.json:11`):**
  - Current size `475,239` bytes against ceiling `475,921` bytes (**682 bytes** remaining). Keep the line-38 update concise (delta well under `+632` bytes to leave `>= 50` bytes spare for merge-queue headroom) and verify with `python3 scripts/lint-skill-body-budget.py --base origin/main`.

### Applicable Institutional Learnings

- `knowledge-base/project/learnings/2026-12-03-i-copied-the-runners-hit-step-and-called-it-parity.md:53` — Adding refusal reasons/remedies to `review-scan-gate.sh` MUST update the exact remedy-count (`16 -> 18`), reason-count (`15 -> 17`), regex extraction, and `SH_BOUND` source pins in `review-scan-gate.test.sh:1061-1089` in the same commit.
- `knowledge-base/project/learnings/test-failures/2026-10-14-the-fix-for-an-unbounded-wait-introduced-its-own-writes-and-four-seats-found-them.md` — Wrap `flock -w` in `timeout -k` (#7697 blocked `SIGALRM`), check `-L` and `! -f` before `open(2)` on lock paths, never follow symlinks.
- `knowledge-base/project/learnings/bug-fixes/2026-09-22-exec-redirection-is-permanent-and-fd-inheritance-outlives-the-owner.md` — Always wrap `exec 9>>"$lock_file"` in `{ exec 9>>"$lock_file"; } 2>/dev/null` (never bare `exec 9>>"$f" 2>/dev/null`, which permanently redirects shell stderr); close FD `9>&-` in non-`exec` child spawns.
- `knowledge-base/project/learnings/2026-05-12-pgid-inheritance-and-bash-trap-defer-on-foreground-commands.md` — Never `kill -TERM 0` (hits parent PGID); track specific child PIDs and use async `& pid=$!; wait "$pid"` so `SIGTERM` traps fire immediately.
- `knowledge-base/project/learnings/2026-08-20-my-test-suite-reaped-the-live-box-and-every-gate-was-green.md` — Validate numeric env/file inputs with `^[0-9]+$` / `^[0-9]+(\.[0-9]+)?$` and use `10#` base-10 prefix before any arithmetic (prevents octal errors and `(( ))` variable expansion).
- `knowledge-base/project/learnings/best-practices/2026-06-02-shellcheck-comment-directives-and-cross-dir-sourced-bash-helpers.md` — Never begin prose comments with `# shellcheck ` (parsed as broken SC1072/SC1073 directive).

### CTO Technical Rulings (persisted in `decision-challenges.md`)

All 5 technical forks were ruled by `soleur:engineering:cto` on 2026-12-06 (full records in `knowledge-base/project/specs/feat-one-shot-13636-shellcheck-polite/decision-challenges.md`):

1. **Canonical paths (ADR-178):** `plugins/soleur/scripts/lib/shellcheck-polite.sh` (`0755`, no mirror) and `plugins/soleur/test/shellcheck-polite.test.sh` (auto-discovered via `SUITE_GLOBS`).
2. **Call-site scope:** Skip `fix-round-seats.sh` (never runs `shellcheck`); route `scripts/lint-workflows.sh` via `actionlint -shellcheck="$SHELLCHECK_POLITE"` when `shellcheck` is installed; leave `.github/workflows/ci.yml` unchanged.
3. **Lock/bound/SIGTERM ordering:** Dual-mode bash 3.2-safe wrapper (sourced lock/prefix helpers for `review-scan-gate.sh` + standalone `exec` CLI mode for `actionlint`/tests); `sh_start=$SECONDS` captured strictly AFTER lock acquisition; lock released immediately after each attempt (never held across load-drop sleep or across files); async child + `wait` for immediate `SIGTERM` cleanup.
4. **Load threshold, retry, and refusal contract:** Pure-bash centi-unit check `load1 * 100 >= ncpu * 75` (`0.75 * ncpu`); on high-load timeout, release lock and poll up to 60 s (every 5 s) — retry once ONLY if load drops, else refuse immediately as `timeout-high-load`; emit `<file>:0 unscannable-timeout load=<load1>/<ncpu>` (reason `timeout`), `<file>:0 unscannable-timeout-high-load load=<load1>/<ncpu>` (reason `timeout-high-load`), and `<file>:0 unscannable-lock-timeout` (reason `lock-timeout`), with static ASCII `next:` lines.
5. **Lock path & degradation:** `${SOLEUR_SHELLCHECK_LOCK_DIR:-/tmp/soleur-shellcheck-${UID:-$(id -u 2>/dev/null || echo 0)}}/shellcheck.lock` (never `$TMPDIR`, never branching on `XDG_RUNTIME_DIR`), validated owned non-symlink 0700 dir + non-symlink regular file; `type -P` resolution for `nice -n 19`, `ionice -t -c3`, and `flock` with silent omission when absent.

## Research Reconciliation — Spec vs. Codebase

| Issue #13636 Claim | Codebase Reality | Plan Response |
|---|---|---|
| "One shared wrapper, for example `scripts/lib/shellcheck-polite.sh`" | `review-scan-gate.sh` ships inside `plugins/soleur/` (installed in plugin caches without repo-root `scripts/lib/`). `ADR-178` mandates shared bash primitives consumed by shipped plugin code live in `plugins/soleur/scripts/lib/` with no duplicate. | Place the single canonical executable wrapper at `plugins/soleur/scripts/lib/shellcheck-polite.sh` and its suite at `plugins/soleur/test/shellcheck-polite.test.sh` (CTO Ruling Item 1). |
| "Route every direct shellcheck call through it: `plugins/soleur/skills/review/scripts/fix-round-seats.sh`" | `fix-round-seats.sh:53,157` only lists `shellcheck` as a seat leaf-name in `SEAT_REGISTRY` and never executes `shellcheck`. | No edit to `fix-round-seats.sh`; documented as `descoped` in Scope Check (CTO Ruling Item 2). |
| "Route every direct shellcheck call through it: `scripts/lint-workflows.sh`" | `scripts/lint-workflows.sh:68` executes `timeout 120 actionlint "${TARGETS[@]}"`, which spawns internal `shellcheck` goroutines (`actionlint -shellcheck=<path>`). Serialized run across 112 workflows measured 75 s uncontended. | Pass `-shellcheck="$SHELLCHECK_POLITE"` when `type -P shellcheck >/dev/null` (requiring `-x "$SHELLCHECK_POLITE"`), omit when `shellcheck` is absent, and raise timeout from `120` to `300` s (CTO Ruling Item 2 + empirical benchmark). |
| Additional indirect `actionlint` site in tests | `plugins/soleur/skills/verification-scaffold/test/manifest.test.sh:121` also invokes `actionlint -oneline` on a rendered workflow (spawns `shellcheck` when on `PATH`). | Route `manifest.test.sh:121` through `-shellcheck="$SHELLCHECK_POLITE"` when `type -P shellcheck >/dev/null` so no local `actionlint` call bypasses the lock. |
| `apps/web-platform/infra/inngest-nic-wait.test.sh:586` direct `shellcheck` call | Mutation row 10 (`L753-757`) copies the test file itself into `$WORK/suite.mutant.sh` under `$TMPDIR` and runs it with `NICWAIT_INFRA_DIR="$SCRIPT_DIR"`. | Resolve wrapper from `$SCRIPT_DIR/../../../plugins/soleur/scripts/lib/shellcheck-polite.sh` (NOT `BASH_SOURCE[0]`) so mutation row 10 still resolves the wrapper. |
| `review-scan-gate.sh` `SIGTERM` handling & `write_timeout` stub | Current foreground `timeout` defers `trap 'exit 143' TERM` for up to 30 s; `write_timeout` in `review-scan-gate.test.sh:237-288` uses `close_fds=True` (closing FD 9), overrides `flock`'s duration with hardcoded `DEADLINE`, and has no `SIGTERM` handler (orphaning `shellcheck`). | Run lock wait, scan `timeout`, and load sleep asynchronously with `wait` + tracked PID cleanup in `_cleanup`; update `write_timeout` (`close_fds=False`, `SIGTERM` handler terminating/reaping `proc`, duration-honoring for `flock`). |
| New test suite registration | `plugins/soleur/test/shellcheck-polite.test.sh` auto-discovers via `SUITE_GLOBS`, but `scripts/test-all-corpus-weight-budget.test.sh:102-140` + `plugins/soleur/test/scripts-shard-manifest.test.sh:324` require committed entries in `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`. | Add `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` to `Files to Edit` and run `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write` in Phase 4. |

## Problem Statement / Motivation

Measured on 2026-12-06 on the shared 16-core / 32 GB host with 7 concurrent Claude sessions (load 7–77):

- `shellcheck 0.11.0` on a 3,101-line shell test (`plugins/soleur/test/destructive-command-guard-hook.test.sh`) took 3.8–4.2 s when quiet but exceeded 30–60 s (timing out) under contention, holding 880–944 MB RSS per process.
- Multiple sessions stacking 1 GB `shellcheck` processes degraded interactive host responsiveness (forcing manual kills), triggered `systemd-oomd` kills (`rc=137`), and caused `review-scan-gate.sh` to refuse PR `#13614` four times in a row with `unscannable-timeout` and misleading `"split the file"` advice on a healthy file.
- Runtime Haskell RTS memory caps (`+RTS -M1g`) are compiled out of the installed `shellcheck` binary (`Most RTS options are disabled`).

## Proposed Solution & Technical Approach

### 1. Shared Dual-Mode Wrapper: `plugins/soleur/scripts/lib/shellcheck-polite.sh` (`0755`)

Bash 3.2-safe, zero `eval` (ADR-156 compliant), `set -u` safe when sourced, `set -uo pipefail` in standalone CLI mode, double-source guarded ONLY when sourced (`if [[ "${BASH_SOURCE[0]}" != "$0" && "${_SOLEUR_SHELLCHECK_POLITE_LOADED:-}" == "1" ]]; then return 0; fi`). Initialize state globals at load time: `_SP_LOCK_HELD=0`, `_SP_FD_OPEN=0`, `_SP_WAIT_PID=""`, `_SP_LAST_WAIT_S=300`, `_SP_POLITE_PREFIX=()`.

**Sourced API (consumed by `review-scan-gate.sh` and internally by CLI mode):**

- `shellcheck_polite_build_prefix`: resets `_SP_POLITE_PREFIX=()` and populates using `type -P` only:
  - If `type -P nice` resolves -> append `"$NICE_BIN" -n 19`.
  - If `type -P ionice` resolves -> append `"$IONICE_BIN" -t -c3` (`-t` ignores `ioprio_set` `EPERM` in containers).
  - Callers MUST expand as `${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"}` for bash 3.2/4.3 `set -u` safety when empty.
- `shellcheck_polite_lock_acquire`:
  - Idempotent: if `[ "$_SP_LOCK_HELD" -eq 1 ]`, return `0`.
  - Resolves `FLOCK_BIN="$(type -P flock 2>/dev/null || true)"`. If absent -> returns `0` immediately (silent unlocked degradation for stock macOS / minimal test PATH).
  - Resolves `lock_dir="${SOLEUR_SHELLCHECK_LOCK_DIR:-/tmp/soleur-shellcheck-${UID:-$(id -u 2>/dev/null || echo 0)}}"`:
    - Strip trailing slashes (`while [[ "$lock_dir" == */ && "$lock_dir" != "/" ]]; do lock_dir="${lock_dir%/}"; done`) BEFORE `[ -L ]` so a trailing slash can never bypass symlink detection.
    - Prefix relative `lock_dir` with `./` (`case "$lock_dir" in /*) ;; *) lock_dir="./$lock_dir" ;; esac`) so leading `-` / `!` / `(` never parses as a `find` flag.
  - Safety checks before opening FD `9` (mirroring `monitor-lock.sh:68-84` & `session-state.sh:111-118`, resolving `mkdir`/`find`/`python3` via `type -P`):
    1. Reject `[ -L "$lock_dir" ]`.
    2. If `[ ! -e "$lock_dir" ]`, resolve `mkdir_bin="$(type -P mkdir 2>/dev/null || true)"` and create via `( umask 077; "$mkdir_bin" -p -- "$lock_dir" ) 2>/dev/null`.
    3. Verify `[ ! -L "$lock_dir" ] && [ -d "$lock_dir" ] && [ -O "$lock_dir" ] && [ -w "$lock_dir" ]`.
    4. Verify group/other write bits (`022`) are clear:
       - If `find_bin="$(type -P find 2>/dev/null || true)"` is non-empty: `loose="$("$find_bin" "$lock_dir" -maxdepth 0 \( -perm -020 -o -perm -002 \) 2>/dev/null)" || { warn; return 0; }` (fail closed on non-zero `find` exit, never `|| true`) and reject if `[ -n "$loose" ]`.
       - Else if `py_bin="$(type -P python3 2>/dev/null || true)"` is non-empty: pass `"$lock_dir"` as `sys.argv[1]` (never interpolated) to `"$py_bin" -I -c 'import os,stat,sys; st=os.lstat(sys.argv[1]); sys.exit(0 if (stat.S_ISDIR(st.st_mode) and not stat.S_ISLNK(st.st_mode) and st.st_uid==os.geteuid() and (st.st_mode & 0o022)==0) else 1)' "$lock_dir"` (reject on non-zero exit).
       - Else reject.
    5. Define `lock_file="$lock_dir/shellcheck.lock"`; reject `[ -L "$lock_file" ]` or `{ [ -e "$lock_file" ] && [ ! -f "$lock_file" ]; }`.
    6. On any safety rejection: emit `shellcheck-polite: unsafe lock path, running unlocked` to **stderr** (never stdout) and return `0` without opening the path.
  - Opens fixed FD `9` via `{ exec 9>>"$lock_file"; } 2>/dev/null` (braced so `2>/dev/null` never permanently redirects shell stderr; note `9>>` also satisfies `fixture-scan.py`'s `RELATIVE_REDIR` rule). On open failure, warn to stderr and return `0`. Immediately set `_SP_FD_OPEN=1`.
  - Parses wait budget `wait_s="${SOLEUR_SHELLCHECK_LOCK_WAIT_S:-300}"`; validates `[[ "$wait_s" =~ ^[0-9]+$ ]] || wait_s=300`; normalizes `wait_s=$(( 10#$wait_s ))`; saves `_SP_LAST_WAIT_S="$wait_s"`.
  - Resolves `to_bin="$(type -P timeout 2>/dev/null || type -P gtimeout 2>/dev/null || true)"`. Runs `"$FLOCK_BIN" -E 75 -w "$wait_s" -x 9` wrapped in `"$to_bin" -k 5s "$(( wait_s + 15 ))s"` when `to_bin` is present (#7697 blocked-`SIGALRM` defense), asynchronously (`& _SP_WAIT_PID=$!; rc=0; wait "$_SP_WAIT_PID" || rc=$?; _SP_WAIT_PID=""`) so `SIGTERM`/`SIGINT` interrupts immediately and `set -e` callers never abort on non-zero `wait`.
  - On `rc == 0`: sets `_SP_LOCK_HELD=1` and returns `0`.
  - On `rc != 0` (`75`, `124`, `137`, or `1`): calls `shellcheck_polite_lock_release` (closing FD `9` and resetting `_SP_FD_OPEN=0`/`_SP_LOCK_HELD=0`) and returns `124` (lock-wait timeout).
- `shellcheck_polite_lock_release`: if `[ "$_SP_FD_OPEN" -eq 1 ] || [ "$_SP_LOCK_HELD" -eq 1 ]`, runs `exec 9>&- 2>/dev/null || true` and resets `_SP_FD_OPEN=0; _SP_LOCK_HELD=0`. Never unlinks `$lock_file` (avoids `flock` inode-split races).
- `shellcheck_polite_cleanup`: if `[ -n "$_SP_WAIT_PID" ]`, runs `builtin kill -TERM "$_SP_WAIT_PID" 2>/dev/null || true; wait "$_SP_WAIT_PID" 2>/dev/null || true; _SP_WAIT_PID=""`; then calls `shellcheck_polite_lock_release`.

**Standalone CLI mode (`if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then ...`):**

- `set -uo pipefail` (leave `SHELLCHECK_OPTS` untouched for transparent passthrough per FR-3).
- Resolves real `shellcheck` via `type -aP shellcheck 2>/dev/null`, picking the first candidate where `[ ! "$cand" -ef "${BASH_SOURCE[0]}" ]` (bash 3.2 builtin inode/device check — prevents self-recursion if symlinked/placed on PATH as `shellcheck`, with zero external `readlink`/`realpath` binaries). If none exists: print `shellcheck-polite: shellcheck not found on PATH` to stderr and exit `127`.
- Installs `EXIT`/`INT`/`TERM` traps calling `shellcheck_polite_cleanup` (exiting `130`/`143` on `INT`/`TERM`).
- Calls `acq_rc=0; shellcheck_polite_lock_acquire || acq_rc=$?`; on `acq_rc == 124`, prints `shellcheck-polite: timed out waiting for host shellcheck lock after ${_SP_LAST_WAIT_S}s` to stderr and exits `124`.
- Calls `shellcheck_polite_build_prefix` and runs:
  `exec ${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"} "$SHELLCHECK_BIN" ${1+"$@"}`
  (`exec` discards non-ignored shell traps automatically, preserves stdin for `actionlint -`, stdout JSON, stderr, and exact exit code; kernel releases FD `9` immediately when `shellcheck` exits or receives `SIGTERM`/`SIGKILL`; zero extra wrapper process).

### 2. Load-Aware, Lock-Isolated `plugins/soleur/skills/review/scripts/review-scan-gate.sh`

- **Source wrapper `$SCRIPT_DIR`-relative ONLY (ADR-178), inside the shell block:**
  ```bash
  POLITE_LIB="$SCRIPT_DIR/../../../scripts/lib/shellcheck-polite.sh"
  ```
  - Never sourced before `--probe`, `skip`, or `semgrep`-only arms.
  - Inside `if [ "${#shells[@]}" -gt 0 ]`: if `[ -r "$POLITE_LIB" ]`, `. "$POLITE_LIB"` and call `shellcheck_polite_build_prefix`. If unreadable (per ADR-178 §5 — advisory serialization degrades open loudly), emit `review-scan-gate: shellcheck-polite.sh unreadable at $POLITE_LIB, running unlocked` to stderr and define no-op stubs (`_SP_POLITE_PREFIX=()`, `shellcheck_polite_lock_acquire() { return 0; }`, `shellcheck_polite_lock_release() { return 0; }`, `shellcheck_polite_cleanup() { return 0; }`).
- **Signals & cleanup (defined strictly BELOW `TMP="$(mktemp -d)"` for `fixture-scan.py` compliance):**
  ```bash
  TMP="$(mktemp -d)" || refuse mktemp
  _scan_pid=""
  _cleanup() {
    if [ -n "$_scan_pid" ]; then
      builtin kill -TERM "$_scan_pid" 2>/dev/null || true
      wait "$_scan_pid" 2>/dev/null || true
      _scan_pid=""
    fi
    if declare -F shellcheck_polite_cleanup >/dev/null 2>&1; then
      shellcheck_polite_cleanup
    fi
    if [ -n "${TMP:-}" ]; then
      rm -rf "$TMP"
    fi
  }
  trap '_cleanup' EXIT
  trap '_cleanup; exit 130' INT
  trap '_cleanup; exit 143' TERM
  ```
  (Uses `builtin kill -TERM` against `BASH_FUNC_kill%%`, `if` block instead of `&&` tail for `lint-shell-capture-exit` S4, and guards `shellcheck_polite_cleanup` so `semgrep`-only runs never fail on EXIT.)
- **Portable load, core-count, and sleep helpers (pure bash + `type -P` fallbacks, zero `awk`/`bc`):**
  - `_read_load1`:
    1. If `[ -n "${SOLEUR_SCAN_GATE_LOADAVG_FILE:-}" ]`: read first token from `"$SOLEUR_SCAN_GATE_LOADAVG_FILE"` if readable; validate `^[0-9]+(\.[0-9]+)?$`; if unreadable or invalid, return `unknown` immediately (never fall through to live `/proc/loadavg` when an explicit test override was set).
    2. Else if `[ -r /proc/loadavg ]`: `read -r v _ < /proc/loadavg`.
    3. Else if `sysctl_bin="$(type -P sysctl 2>/dev/null || true)"` is non-empty: strip `{`/`}` (`raw="${raw//[\{\}]/}"`) from `LC_ALL=C "$sysctl_bin" -n vm.loadavg` and `read -r v _ <<<"$raw"`.
    4. Else if `uptime_bin="$(type -P uptime 2>/dev/null || true)"` is non-empty: extract first token after `load average(s):` under `LC_ALL=C` and strip trailing comma (`v="${v%,}"`).
    5. Validate `[[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]]` -> print `$v`; else `unknown`.
  - `_read_ncpu`:
    1. If `[ -n "${SOLEUR_SCAN_GATE_NCPU:-}" ]`: validate `[[ "$SOLEUR_SCAN_GATE_NCPU" =~ ^[1-9][0-9]*$ ]]` -> print `$(( 10#$SOLEUR_SCAN_GATE_NCPU ))`; else return `unknown` immediately (never fall through to live `nproc` on explicit invalid override).
    2. Else `type -P nproc`, else `type -P sysctl` (`-n hw.ncpu`), else `type -P getconf` (`_NPROCESSORS_ONLN`), else pure-bash `/proc/cpuinfo` line loop (`while IFS= read -r l; do case "$l" in processor*) n=$((n + 1)) ;; esac; done < /proc/cpuinfo`).
    3. Validate `[[ "$n" =~ ^[1-9][0-9]*$ ]]` -> print `$(( 10#$n ))`; else `unknown`.
  - `_is_high_load <load1> <ncpu>`: returns 1 if either is `unknown` or fails regex; normalizes fractional digits via:
    ```bash
    case "$load1" in
      *.*) whole="${load1%%.*}"; frac="${load1#*.}00"; frac="${frac:0:2}" ;;
      *)   whole="$load1"; frac="00" ;;
    esac
    (( 10#$whole * 100 + 10#$frac >= 10#$ncpu * 75 ))
    ```
  - `_sleep_async <seconds>`: resolves `SLEEP_BIN="$(type -P sleep 2>/dev/null || true)"`; if present, runs `"$SLEEP_BIN" "$1" &`; else if `PY_BIN="$(type -P python3 2>/dev/null || true)"` is present, runs `"$PY_BIN" -I -c 'import sys,time; time.sleep(float(sys.argv[1]))' "$1" &`; else returns `1` (caller breaks wait loop — never busy-spins!). Tracks `_scan_pid=$!; wait "$_scan_pid" 2>/dev/null || true; _scan_pid=""`.
  - Wait tunables (validated):
    - `LOAD_WAIT_S="${SOLEUR_SCAN_GATE_LOAD_WAIT_S:-60}"`; `[[ "$LOAD_WAIT_S" =~ ^[0-9]+$ ]] && LOAD_WAIT_S=$(( 10#$LOAD_WAIT_S )) || LOAD_WAIT_S=60`.
    - `LOAD_POLL_S="${SOLEUR_SCAN_GATE_LOAD_POLL_S:-5}"`; `[[ "$LOAD_POLL_S" =~ ^[0-9]+(\.[0-9]+)?$ && "$LOAD_POLL_S" =~ [1-9] ]] || LOAD_POLL_S=5` (rejects `0`, `0.0`, `0.00`).
- **Per-file scan helper `_run_one_shellcheck <sh_file>` (defined below `TMP="$(mktemp -d)"`, writing to global `sh_out="$TMP/sh-one.json"` so `fixture-scan.py` reports 0 hits):**
  1. `acq_rc=0; shellcheck_polite_lock_acquire || acq_rc=$?` -> if `[ "$acq_rc" -eq 124 ]`, sets `_ONE_KIND="lock-timeout"` and returns.
  2. `sh_start=$SECONDS` (**strictly AFTER** lock acquisition).
  3. `"$TIMEOUT_BIN" -k 5s "${SH_BOUND}s" ${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"} "$SHELLCHECK_BIN" --norc -f json -- "$sh_file" >"$sh_out" 2>/dev/null 9>&- </dev/null & _scan_pid=$!; sh_rc=0; wait "$_scan_pid" || sh_rc=$?; _scan_pid=""`.
  4. `sh_elapsed=$((SECONDS - sh_start))`.
  5. `shellcheck_polite_lock_release` (**immediately**, before any sleep, retry, or next file).
  6. Classifies `sh_rc` (`_ONE_RC="$sh_rc"`): `0|1` -> `_ONE_KIND="ok"`; `124` -> `_ONE_KIND="timeout"`; `137` -> `_ONE_KIND="killed"` if `[ "$sh_elapsed" -lt "$SH_BOUND" ]` else `_ONE_KIND="timeout"`; `*` -> `_ONE_KIND="scanner-status"`.
- **High-load timeout retry flow (per file, keeping literal `unscannable "$sh_file" <reason>` calls so `review-scan-gate.test.sh:1072` extracts every reason):**
  - Run attempt 1 via `_run_one_shellcheck "$sh_file"`.
  - If `_ONE_KIND == "timeout"`:
    - Probe `load1="$(_read_load1)"` and `ncpu="$(_read_ncpu)"`.
    - If `! _is_high_load "$load1" "$ncpu"`:
      - Record `unscannable "$sh_file" timeout "load=${load1}/${ncpu}"`; `continue`.
    - Else (high load):
      - Lock is ALREADY released. Reset `load_dropped=0` on every file; `wait_start=$SECONDS`.
      - While `[ "$((SECONDS - wait_start))" -lt "$LOAD_WAIT_S" ]`:
        - Compute remaining `rem=$((LOAD_WAIT_S - (SECONDS - wait_start)))`; clamp integer `LOAD_POLL_S` to `rem` if integer and larger than `rem`.
        - `_sleep_async "$poll_use" || break`
        - Re-probe `load1="$(_read_load1)"`; `ncpu="$(_read_ncpu)"`.
        - If `! _is_high_load "$load1" "$ncpu"`: `load_dropped=1; break`.
      - If `[ "$load_dropped" -eq 0 ]` (wait cap expired while load is STILL high):
        - Record `unscannable "$sh_file" timeout-high-load "load=${load1}/${ncpu}"`; `continue` (no retry onto a still-saturated host).
      - Else (load dropped):
        - Run attempt 2 (**exactly once**) via `_run_one_shellcheck "$sh_file"`.
        - If `_ONE_KIND == "timeout"`: re-probe `load1`/`ncpu`; if `_is_high_load "$load1" "$ncpu"`, record `unscannable "$sh_file" timeout-high-load "load=${load1}/${ncpu}"`, else `unscannable "$sh_file" timeout "load=${load1}/${ncpu}"`; `continue`.
  - Dispatch remaining non-`ok` `_ONE_KIND` values using literal reason names (`lock-timeout`, `killed`, `"scanner-status-rc$_ONE_RC"`) and `continue`, so every subsequent file in `"${shells[@]}"` is still attempted.
  - On `ok`: fall through to existing JSON validation (`python3 -I`) and findings aggregation using `sh_rc="$_ONE_RC"`.
- **Refusal rows & static `next_step` remedies:**
  - `unscannable()` accepts optional 3rd token: `unscannable_rows+=("$1:0 unscannable-$2${3:+ $3}")`; `add_reason "${2%-rc[0-9]*}"` keys strictly on `$2`.
  - Existing `timeout` remedy stays unchanged (`split the file` applies only when load was NOT high).
  - New `timeout-high-load` remedy (static ASCII, 138 chars <= 200):
    `next: the host was under high load at the timeout (see load= in the row); wait for load to drop and rerun the gate; leave the file as is`
  - New `lock-timeout` remedy (static ASCII, 145 chars <= 200):
    `next: another shellcheck run held the host lock past the wait cap; wait for sibling sessions to finish and rerun the gate; leave the file as is`
  - Status line `SOLEUR_REVIEW_SCAN_GATE ...` format is UNCHANGED (`git-lock-marker-telemetry.ts` `MARKER_RE` needs zero edit).

### 3. Routing Every Local `shellcheck` (and Local `actionlint`) Call Site

1. **`scripts/lint-workflows.sh`:**
   - Derive `SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"` and `SHELLCHECK_POLITE="$SCRIPT_DIR/../plugins/soleur/scripts/lib/shellcheck-polite.sh"`.
   - Build `ACTIONLINT_ARGS=()`: if `type -P shellcheck >/dev/null 2>&1` (immune to exported functions), require `[[ -x "$SHELLCHECK_POLITE" ]]` (else print error to stderr and `exit 1` — never silently fall back to bare un-locked `shellcheck`) and append `ACTIONLINT_ARGS+=(-shellcheck="$SHELLCHECK_POLITE")`. If `shellcheck` is not installed, omit `-shellcheck` so `actionlint` preserves its existing `rc=0` no-shellcheck behavior.
   - Invoke `timeout 300 actionlint ${ACTIONLINT_ARGS[@]+"${ACTIONLINT_ARGS[@]}"} "${TARGETS[@]}" > "$out" 2>&1` (raising timeout from `120` to `300` s based on the measured 75 s serialized run across 112 workflows).
2. **`plugins/soleur/skills/verification-scaffold/test/manifest.test.sh:121`:**
   - When `type -P shellcheck >/dev/null 2>&1`, pass `-shellcheck="$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"` to `actionlint -oneline` (omitting `-shellcheck` when `shellcheck` is absent).
3. **`apps/web-platform/infra/inngest-key-rotate-workflow.test.sh:208`:**
   - Replace `shellcheck "$BODY"` with `"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh" "$BODY"` (keeping the `command -v shellcheck` check).
4. **`apps/web-platform/infra/inngest-link-flip-workflow.test.sh:143`:**
   - Replace `shellcheck "$BODY"` with `"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh" "$BODY"`.
5. **`apps/web-platform/infra/inngest-nic-wait.test.sh:586`:**
   - Replace `shellcheck -s sh "$HELPER"` with `"$SCRIPT_DIR/../../../plugins/soleur/scripts/lib/shellcheck-polite.sh" -s sh "$HELPER"` (anchoring to `$SCRIPT_DIR` rather than `BASH_SOURCE[0]` so mutation row 10's temp copy with `NICWAIT_INFRA_DIR="$SCRIPT_DIR"` still resolves the wrapper).
6. **`apps/web-platform/infra/key-rotate-workflow.test.sh:378`:**
   - Replace `shellcheck "$BODY"` with `"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh" "$BODY"` (preserving the fail-closed `elif [[ -n "${CI:-}" ]]; then bad ...` branch at L379).
7. **`plugins/soleur/test/pr-overlap-preflight.test.sh:1192`:**
   - Replace `shellcheck -S warning "$SCRIPT"` with `"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh" -S warning "$SCRIPT"` (preserving `print_results 1084` floor).

### 4. Documentation, Architecture & Manifest Updates

1. **`plugins/soleur/skills/review/SKILL.md` (line 38):**
   - Update the scan-gate paragraph concisely (well under the `682`-byte budget headroom, leaving `>= 50` bytes spare; verified by `python3 scripts/lint-skill-body-budget.py --base origin/main`) to note that shell inputs serialize on a host-wide polite lock (lock wait excluded from the 30 s per-file scan bound), retry once after a bounded wait when a timeout occurs under high host load, and report `load=<load1>/<ncpu>` on timeout refusals (`unscannable-timeout-high-load` and `unscannable-lock-timeout` leave the file as is).
2. **`knowledge-base/engineering/architecture/decisions/ADR-324-review-scan-evidence-is-the-orchestrator-read.md`:**
   - Add a 2026-12-06 amendment line in `## Status` (`#13636`), update `## Decision` with polite host-locked execution, lock-wait exclusion from the 30 s bound and early-`137` check, high-load single wait-and-retry (`0.75 * ncpu`, 60 s cap), `load=<load1>/<ncpu>` timeout rows, and the two new refusal reasons (`timeout-high-load`, `lock-timeout`) and their non-splitting remedies, and note in `## Consequences` that per-file worst-case latency scales per failing shell input (`N * (lock_wait + 30s + 60s + 30s)`).
3. **`scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`:**
   - Regenerate via `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write` so `plugins/soleur/test/shellcheck-polite.test.sh` has committed weight and shard-leg entries (required by `scripts/test-all-corpus-weight-budget.test.sh` and `plugins/soleur/test/scripts-shard-manifest.test.sh`).

## Files to Create

- `plugins/soleur/scripts/lib/shellcheck-polite.sh` — Executable (`0755`) dual-mode bash 3.2-safe polite `shellcheck` wrapper (host-wide per-UID `flock`, `nice -n 19`, `ionice -t -c3`, sourced primitives + standalone `exec` CLI mode).
- `plugins/soleur/test/shellcheck-polite.test.sh` — Hermetic unit + mutation test suite for `shellcheck-polite.sh` + `scripts/lint-workflows.sh` 3-branch test (auto-discovered by `scripts/test-all.sh` via `plugins/soleur/test/*.test.sh`).

## Files to Edit

- `plugins/soleur/skills/review/scripts/review-scan-gate.sh` — Source `shellcheck-polite.sh` `$SCRIPT_DIR`-relative inside shell arm, serialize per-file scans with post-lock `sh_start` and immediate lock release, add async `wait` `SIGTERM` handling, add portable load/ncpu/sleep helpers + high-load wait-and-retry + `load=<load1>/<ncpu>` + `timeout-high-load` / `lock-timeout` reasons and remedies.
- `plugins/soleur/skills/review/test/review-scan-gate.test.sh` — Update `write_timeout` (`close_fds=False`, `SIGTERM` child termination, `flock` duration handling), pin `SOLEUR_SHELLCHECK_LOCK_DIR="$arm/lock"` + quiet load defaults in `run_gate` (plus extra env array + `L1047`), update existing exact-match assertions (`L635`, `L669`, `L900-902`, `L993-996`, `L1061-1074` 18/17 counts + regex, `L1079-1089` `arm137`/`SH_BOUND` pin), and add cases for lock-wait exclusion, early-`137` after lock wait, lock-timeout, high-load wait+retry recovery (verifying lock released during wait), high-load wait-cap refusal, quiet-load retry timeout, quiet-load immediate timeout, multi-file continuation after refusal, and `SIGTERM` under lock/load/scan.
- `scripts/lint-workflows.sh` — Route `actionlint` via `-shellcheck="$SHELLCHECK_POLITE"` when `type -P shellcheck >/dev/null` (fail loud if wrapper missing/non-executable), omit when absent, raise timeout `120` -> `300` s.
- `plugins/soleur/skills/verification-scaffold/test/manifest.test.sh` — Route `actionlint -oneline` at line 121 through `-shellcheck="$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"` when `type -P shellcheck >/dev/null`.
- `apps/web-platform/infra/inngest-key-rotate-workflow.test.sh` — Route `shellcheck` call at line 208 through `"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"`.
- `apps/web-platform/infra/inngest-link-flip-workflow.test.sh` — Route `shellcheck` call at line 143 through `"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"`.
- `apps/web-platform/infra/inngest-nic-wait.test.sh` — Route `shellcheck` call at line 586 through `"$SCRIPT_DIR/../../../plugins/soleur/scripts/lib/shellcheck-polite.sh"`.
- `apps/web-platform/infra/key-rotate-workflow.test.sh` — Route `shellcheck` call at line 378 through `"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"`.
- `plugins/soleur/test/pr-overlap-preflight.test.sh` — Route `shellcheck` call at line 1192 through `"$REPO_ROOT/plugins/soleur/scripts/lib/shellcheck-polite.sh"`.
- `plugins/soleur/skills/review/SKILL.md` — Update scan-gate paragraph (line 38, delta well under `+632` bytes) to document host-locked polite execution, lock-wait exclusion, high-load wait-and-retry, and `load=` / `timeout-high-load` / `lock-timeout` refusal semantics.
- `knowledge-base/engineering/architecture/decisions/ADR-324-review-scan-evidence-is-the-orchestrator-read.md` — Add 2026-12-06 amendment for #13636.
- `scripts/suite-durations.tsv` — Register measured duration for `plugins/soleur/test/shellcheck-polite.test.sh` via `regenerate-shard-manifest.py`.
- `scripts/suite-shard-legs.tsv` — Register shard leg assignment for `plugins/soleur/test/shellcheck-polite.test.sh` via `regenerate-shard-manifest.py`.

## Open Code-Review Overlap

None — queried all 102 open `code-review` GitHub issues (`gh issue list --label code-review --state open --json number,title,body --limit 200`); zero open issues touch any planned file.

## Stack Skills

- soleur:typescript-node (repo carries `tsconfig.json`; this change touches bash scripts, TSV manifests, and markdown only, no TypeScript source edits)
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform — this change touches only bash test scripts under `apps/web-platform/infra/*.test.sh`, not Next.js/React code)

## User-Brand Impact

- **If this lands broken, the user experiences:** Soleur review scan gates (`review-scan-gate.sh`) or local workflow linting either refuse valid PRs falsely (e.g., spurious `unscannable-lock-timeout` or `actionlint` `rc=3`) or allow concurrent `shellcheck` runs to saturate CPU/RAM on the operator's workstation.
- **If this leaks, the user's workflow is exposed via:** No user data, credentials, or external network traffic are handled; the only local filesystem state is an empty advisory lock file under `/tmp/soleur-shellcheck-<uid>/shellcheck.lock` (mode `0700` dir, owned-non-symlink validated before open).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Internal verification/linting tooling on the local development host with no customer data, auth, billing, or hosted production mutation surface; a defect delays a local review/test run rather than causing a single-user data or brand incident.
- *Scope-out override:* `threshold: none, reason: The four files under apps/web-platform/infra/ are local bash unit-test suites (*.test.sh) swapping their shellcheck linter invocation to the shared polite wrapper; no Terraform, cloud-init, secret, or production runtime surface is modified.`

## Observability

```yaml
liveness_signal:
  what: "SOLEUR_REVIEW_SCAN_GATE stdout receipt line (ok|skip|refuse|probe) and unscannable-timeout / unscannable-timeout-high-load load=<load1>/<ncpu> / unscannable-lock-timeout refusal rows"
  cadence: "per review / fix-round scan gate execution"
  alert_target: "review orchestrator tool result (stops review phase on refuse) and agent PostToolUse telemetry mirror (MIRRORED-NOT-PAGED in apps/web-platform/server/git-lock-marker-telemetry.ts)"
  configured_in: "plugins/soleur/skills/review/scripts/review-scan-gate.sh and apps/web-platform/server/git-lock-marker-telemetry.ts"

error_reporting:
  destination: "review orchestrator stdout receipt + static next: remedy lines (and stderr diagnostics in shellcheck-polite.sh CLI mode)"
  fail_loud: "review-scan-gate.sh exits 1 with SOLEUR_REVIEW_SCAN_GATE refuse, file:0 unscannable-<reason> [load=<load1>/<ncpu>], and one static next: line per distinct reason; shellcheck-polite.sh CLI exits 127 on missing shellcheck and 124 on lock-wait timeout"

failure_modes:
  - mode: "Host lock held past SOLEUR_SHELLCHECK_LOCK_WAIT_S (default 300 s) or wedged holder with blocked SIGALRM"
    detection: "timeout -k 5s around flock -E 75 -w returns 124; review-scan-gate.sh emits file:0 unscannable-lock-timeout + next: remedy; CLI wrapper prints stderr diagnostic and exits 124"
    alert_route: "review orchestrator stops phase and surfaces next: line to operator"
  - mode: "ShellCheck exceeds 30 s scan bound under high host load (>= 0.75 * ncpu)"
    detection: "review-scan-gate.sh probes load1/ncpu, releases lock, waits up to 60 s for load drop, retries once if dropped; emits file:0 unscannable-timeout-high-load load=<load1>/<ncpu> with leave-file-as-is next: line if wait expires or retry times out under load"
    alert_route: "review orchestrator stops phase with load-attributed refusal (no false split-file advice)"
  - mode: "Unsafe / symlinked / group-writable /tmp/soleur-shellcheck-<uid> lock path"
    detection: "shellcheck_polite_lock_acquire refuses to open the path, writes 'shellcheck-polite: unsafe lock path, running unlocked' to stderr, and proceeds unlocked under nice/ionice"
    alert_route: "stderr diagnostic visible to operator/CI logs without corrupting stdout JSON"

logs:
  where: "Stdout receipt captured in review orchestrator tool output and mirrored by createGitLockMarkerHook; stderr diagnostics in caller terminal/CI logs"
  retention: "Session transcript lifetime (local) / CI job log retention (GitHub Actions)"

discoverability_test:
  command: bash plugins/soleur/skills/review/scripts/review-scan-gate.sh --probe
  expected_output: "SOLEUR_REVIEW_SCAN_GATE"
```

## Architecture Decision (ADR/C4)

### ADR

- **Amend `ADR-324`** (`knowledge-base/engineering/architecture/decisions/ADR-324-review-scan-evidence-is-the-orchestrator-read.md`) in-scope with a 2026-12-06 amendment recording:
  1. ShellCheck scans in `review-scan-gate.sh` execute through the shared polite host-locked wrapper (`plugins/soleur/scripts/lib/shellcheck-polite.sh`, per ADR-178) under `nice -n 19` and `ionice -t -c3`.
  2. Host-lock wait time is excluded from both the 30 s `timeout -k 5s 30s` scan bound and the early-kill `137` (`< 30 s`) discriminator; lock-wait expiry refuses as `unscannable-lock-timeout`.
  3. On timeout under high host load (`load1 >= 0.75 * ncpu`), the gate releases the lock, waits up to 60 s for load to drop, and retries at most once if load drops; timeout rows carry `load=<load1>/<ncpu>`, and high-load timeouts emit `unscannable-timeout-high-load` with a static ASCII `next:` remedy that advises waiting and leaving the file as is (never splitting).
- **`ADR-178`** is followed directly without amendment (`plugins/soleur/scripts/lib/shellcheck-polite.sh` + `$SCRIPT_DIR`-relative resolution).

### C4 views

No C4 edit required. Verified by reading all three C4 source files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) and running `bash plugins/soleur/test/c4-count-parity.test.sh` (13 passed, 0 failed):

- **External human actors:** `founder` (local operator running reviews/tests) — already modeled; no new external human actor.
- **External systems / vendors:** none introduced (`shellcheck`, `flock`, `nice`, `ionice`, `actionlint` are local OS/developer CLI binaries, not external network services).
- **Containers / data stores:** `platform.plugin` (`plugins/soleur/`) already models shipped shared bash primitives under `plugins/soleur/scripts/lib/` (ADR-178) and `platform.plugin.review` models the review skill; `/tmp/soleur-shellcheck-<uid>/shellcheck.lock` is an ephemeral local advisory lock inode, not a persistent data store.
- **Actor↔surface access relationships:** unchanged; no skill/agent/command/workflow/monitor count changes (`c4-count-parity.test.sh` green 13/13).

### Sequencing

All code, test, manifest, skill doc, and ADR-324 amendment changes land together in this single PR.

## Guard Contract

### Guard 1 — Review Scan Gate ShellCheck Bound, Lock-Wait Isolation, and Load-Aware Refusal

**Property.** `review-scan-gate.sh` refuses every incomplete shell scan with an accurate reason (`timeout`, `timeout-high-load`, `lock-timeout`, `killed`, `parse`, `malformed-json`, `scanner-status`) while excluding lock wait from the 30 s scan bound and never advising file splitting on a high-load timeout or early kill.

**Assembly.** The single shell-scan chokepoint in `plugins/soleur/skills/review/scripts/review-scan-gate.sh` (`_run_one_shellcheck` + per-file `for sh_file in "${shells[@]}"` loop + `_read_load1`/`_read_ncpu`/`_is_high_load`/`_sleep_async` + `unscannable()` + `next_step()` + `refuse()`), sourcing `plugins/soleur/scripts/lib/shellcheck-polite.sh` `$SCRIPT_DIR`-relative, validated by `plugins/soleur/skills/review/test/review-scan-gate.test.sh` (per-reason remedy census, `SH_BOUND` source pin, hermetic PATH arms, lock/load/retry/SIGTERM fixtures).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move `sh_start=$SECONDS` BEFORE `shellcheck_polite_lock_acquire` (or wrap `shellcheck_polite_lock_acquire` inside `"$TIMEOUT_BIN"`) so lock wait eats into `SH_BOUND` and `sh_elapsed` | RED (lock-wait + scan-within-bound test with elapsed >= 1 s and lock-wait + early-137 test fail) |
| 2 | Drop `timeout-high-load` or `lock-timeout` from `next_step()`, or include `"split the file"` inside `timeout-high-load`'s `next:` line | RED (remedy census count/reason loop `18`/`17` and negative `split the file` assertion fail) |
| 3 | Make `_is_high_load` always return 1 (never retry on high load) OR always return 0 (retry even on quiet load) OR feed unparseable/unknown `SOLEUR_SCAN_GATE_LOADAVG_FILE` expecting quiet-load refusal | RED (high-load retry recovery arm, quiet-load single-attempt arm, and unknown-load arm fail) |
| 4 | Hold FD `9` across the load-drop sleep loop (move `shellcheck_polite_lock_release` after retry), OR forget to reset `load_dropped=0` between files | RED (sibling `flock -n` probe during load-drop wait observes lock still held; multi-file high-load test fails) |
| 5 | Add a second shell file `b.sh` after a compliant `a.sh` where `b.sh` hits `timeout-high-load`, OR narrow the reason extraction regex in `review-scan-gate.test.sh:1072` so `n_reasons < 17` (harness row) | RED (second-file refusal row fails; `n_reasons -eq 17` floor fails on narrowed dispatch) |
| 6 | Non-canonical must-PASS input: two shell files where the first times out under high load, load drops below `0.75 * ncpu`, retry succeeds with findings, and the second scans clean -> receipt is `ok` with `scanned=2 unscannable=0` and preserved findings | PASS |

### Guard 2 — Polite ShellCheck Wrapper Serialization, Safety, and Transparent Passthrough

**Property.** Every invocation of `plugins/soleur/scripts/lib/shellcheck-polite.sh` serializes across concurrent same-UID callers behind a validated non-symlink lock path, runs `shellcheck` under `nice -n 19` and `ionice -t -c3` when available, never leaks wrapper noise onto stdout, and forwards stdin, stdout, stderr, and exit codes unchanged.

**Assembly.** The dual-mode chokepoint `plugins/soleur/scripts/lib/shellcheck-polite.sh` (`shellcheck_polite_lock_acquire`, `shellcheck_polite_lock_release`, `shellcheck_polite_cleanup`, `shellcheck_polite_build_prefix`, CLI `exec` entrypoint) and every local caller (`review-scan-gate.sh`, `scripts/lint-workflows.sh`, `plugins/soleur/skills/verification-scaffold/test/manifest.test.sh`, and the 5 direct-`shellcheck` `.test.sh` files), validated by `plugins/soleur/test/shellcheck-polite.test.sh` (with `MIN_CASES` floor per ADR-193) and `.claude/hooks/hook-input-contract.test.sh` (ADR-156 zero-`eval` scan).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `flock` acquisition (or omit `-E 75` so lock timeout returns `1`) in `shellcheck_polite_lock_acquire` | RED (concurrency serialization test observes overlapping critical sections; lock-timeout test observes `rc=1` instead of `124`) |
| 2 | Remove `-L` symlink check, trailing-slash stripping, or `022` mode validation (or add `|| true` to `find`) before `{ exec 9>>"$lock_file"; }` | RED (planted symlink, trailing-slash symlink, and group-writable lock-dir security tests fail) |
| 3 | Drop `ionice -t` flag (bare `ionice -c3`) or drop graceful omission when `flock`/`nice`/`ionice` is absent from PATH | RED (stubbed `ionice` EPERM test and minimal-PATH macOS-like test fail) |
| 4 | Emit lock/wait diagnostic text to stdout instead of stderr, or run `shellcheck` with background `&` without stdin preservation in CLI mode | RED (`actionlint`-style stdin-pipe + pure-JSON stdout passthrough test fails) |
| 5 | Revert any routed call site (`scripts/lint-workflows.sh`, `manifest.test.sh`, or any of the 5 test suites) back to bare `shellcheck`, OR drop test rows below `MIN_CASES` in `shellcheck-polite.test.sh` (harness row) | RED (explicit-array call-site wiring check fails; `MIN_CASES` floor fails) |
| 6 | Non-canonical must-PASS input: `shellcheck-polite.sh --norc -f json -s bash -` fed a script with SC2086 via stdin under minimal PATH without `ionice` -> exits `1` with pure JSON findings on stdout and empty stderr | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "1. One shared wrapper, for example `scripts/lib/shellcheck-polite.sh`. It: holds a machine-wide lock (`flock`), so parallel sessions queue instead of stacking 1 GB processes; runs shellcheck under `nice -n 19 ionice -c3`, so interactive work goes first; passes through shellcheck's arguments and exit code unchanged." | `plugins/soleur/scripts/lib/shellcheck-polite.sh` (ADR-178 location per CTO Ruling Item 1), Phase 1, FR-1–FR-3 | mapped |
| 2 | "2. Route every direct shellcheck call through it: `plugins/soleur/skills/review/scripts/review-scan-gate.sh`" | `review-scan-gate.sh` edit, Phase 2, FR-4 | mapped |
| 3 | "`plugins/soleur/skills/review/scripts/fix-round-seats.sh`" | — | descoped — justification: `fix-round-seats.sh` (`L53,157`) only outputs the seat leaf-name `shellcheck` from `SEAT_REGISTRY` and never invokes `shellcheck` (ADR-324:35, CTO Ruling Item 2). |
| 4 | "`scripts/lint-workflows.sh`" | `scripts/lint-workflows.sh` edit (`actionlint -shellcheck="$SHELLCHECK_POLITE"` + 300 s timeout), Phase 3, FR-8 | mapped |
| 5 | "the test suites that call shellcheck directly (`git grep -nE '(^\|[^a-z-])shellcheck( \|$)' -- '*.sh'`)" | Edits to the 5 enumerated direct-`shellcheck` test files (`inngest-key-rotate-workflow.test.sh`, `inngest-link-flip-workflow.test.sh`, `inngest-nic-wait.test.sh`, `key-rotate-workflow.test.sh`, `pr-overlap-preflight.test.sh`) + `manifest.test.sh` indirect `actionlint` site, Phase 3, FR-9 | mapped |
| 6 | "3. Make the scan gate tell load apart from a slow file. Do not count time spent waiting for the lock against the 30 s cap." | `review-scan-gate.sh` `_run_one_shellcheck` post-lock `sh_start` + `timeout` ordering, Phase 2, FR-4 | mapped |
| 7 | "When a file times out while load is high, wait for load to drop and retry it once." | `review-scan-gate.sh` `_read_load1`/`_read_ncpu`/`_is_high_load`/`_sleep_async` + bounded wait-and-retry loop, Phase 2, FR-5 | mapped |
| 8 | "The refusal line reports the load at the moment of the timeout, so its `next:` advice does not tell the operator to split a file that is fine." | `review-scan-gate.sh` `unscannable-timeout load=<load1>/<ncpu>`, `unscannable-timeout-high-load load=<load1>/<ncpu>`, static non-splitting `next:` remedy, Phase 2, FR-6 | mapped |
| 9 | "4. Update the docs and the tests to match: the review skill, ADR-324, and the scan gate's suite (cases for lock wait, retry and the load field)." | Edits to `plugins/soleur/skills/review/SKILL.md`, `ADR-324`, `plugins/soleur/skills/review/test/review-scan-gate.test.sh`, plus `plugins/soleur/test/shellcheck-polite.test.sh`, Phase 4, FR-10–FR-11 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/scripts/lib/shellcheck-polite.sh` | "One shared wrapper, for example `scripts/lib/shellcheck-polite.sh`. It: holds a machine-wide lock (`flock`) ... runs shellcheck under `nice -n 19 ionice -c3` ... passes through shellcheck's arguments and exit code unchanged." (ask 1) | asked |
| `plugins/soleur/test/shellcheck-polite.test.sh` | — | inferred — justification: `cq-write-failing-tests-before` and repo unit/mutation standards require dedicated test coverage for the new shared concurrency primitive under `plugins/soleur/test/*.test.sh`. |
| `scripts/suite-durations.tsv` & `scripts/suite-shard-legs.tsv` | — | inferred — justification: `scripts/test-all-corpus-weight-budget.test.sh:102-140` and `plugins/soleur/test/scripts-shard-manifest.test.sh:324` fail CI on any new registered `plugins/soleur/test/*.test.sh` suite lacking committed weight and shard-leg rows. |
| `plugins/soleur/skills/review/scripts/review-scan-gate.sh` | asks 2, 6, 7, 8 | asked |
| `plugins/soleur/skills/review/test/review-scan-gate.test.sh` | "the scan gate's suite (cases for lock wait, retry and the load field)" (ask 9) | asked |
| `scripts/lint-workflows.sh` | "`scripts/lint-workflows.sh`" (ask 4) | asked |
| `plugins/soleur/skills/verification-scaffold/test/manifest.test.sh` | — | inferred — justification: Verify-the-Negative audit found this local test invokes `actionlint` (which spawns `shellcheck`); routing it closes the last local unserialized `shellcheck` caller. |
| `apps/web-platform/infra/inngest-key-rotate-workflow.test.sh` | "the test suites that call shellcheck directly" (ask 5) | asked |
| `apps/web-platform/infra/inngest-link-flip-workflow.test.sh` | "the test suites that call shellcheck directly" (ask 5) | asked |
| `apps/web-platform/infra/inngest-nic-wait.test.sh` | "the test suites that call shellcheck directly" (ask 5) | asked |
| `apps/web-platform/infra/key-rotate-workflow.test.sh` | "the test suites that call shellcheck directly" (ask 5) | asked |
| `plugins/soleur/test/pr-overlap-preflight.test.sh` | "the test suites that call shellcheck directly" (ask 5) | asked |
| `plugins/soleur/skills/review/SKILL.md` | "the review skill" (ask 9) | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-324-review-scan-evidence-is-the-orchestrator-read.md` | "ADR-324" (ask 9) | asked |
| `unscannable-lock-timeout` reason & remedy in `review-scan-gate.sh` | — | inferred — justification: bounded `flock` wait (#7697) needs a distinct fail-closed refusal reason so lock-wait expiry cannot collide with `shellcheck` `rc=1` or emit a misleading `"split the file"` remedy. |
| Raising `scripts/lint-workflows.sh` timeout `120` -> `300` s | — | inferred — justification: empirical measurement showed serialized `actionlint` across 112 workflows takes 75 s uncontended; keeping 120 s leaves only 45 s headroom and would trigger false #7002 `rc=124` deadlock failures under sibling contention. |

### Split Assessment

- Subsystems touched: 4 — `plugins/soleur`, `scripts`, `apps/web-platform`, `knowledge-base`
- Planned files: 15 (2 create, 13 edit) | Estimated changed lines: ~750
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — `plugins/soleur` + `knowledge-base` (wrapper + scan gate + docs/ADR) vs `scripts` + `apps/web-platform` (call-site routing + shard manifests)
- **Single-PR rationale (keeping together):** While path prefixes span 4 roots, `knowledge-base` is one 15-line ADR-324 amendment explicitly requested in #13636, `scripts` is a 10-line `-shellcheck=` change plus two 1-line generated manifest rows, and `apps/web-platform` is four 1-line linter-invocation swaps in `*.test.sh` files. Shipping all 15 files in one ~750-line PR directly closes #13636 atomically without leaving unrouted `shellcheck` callers behind.

## Acceptance Criteria

### Functional Requirements

- [ ] **FR-1 (Wrapper lock & politeness):** `plugins/soleur/scripts/lib/shellcheck-polite.sh` (`0755`, bash 3.2-safe, zero `eval`) acquires a per-UID host-wide exclusive `flock` on `${SOLEUR_SHELLCHECK_LOCK_DIR:-/tmp/soleur-shellcheck-${UID:-$(id -u 2>/dev/null || echo 0)}}/shellcheck.lock` (bounded by `SOLEUR_SHELLCHECK_LOCK_WAIT_S`, default `300`, wrapped in `timeout -k 5s` for #7697 blocked-`SIGALRM` protection, using `-E 75` to prevent `rc=1` collision) and invokes `shellcheck` under `nice -n 19` and `ionice -t -c3` (resolved via `type -P` only, expanded bash-3.2 `set -u` safely via `${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"}`).
- [ ] **FR-2 (Wrapper safety & graceful degradation):** After stripping trailing slashes on `lock_dir` and before opening FD `9`, `shellcheck-polite.sh` verifies `lock_dir` is a user-owned, non-symlink directory with group/other write bits clear (`022`, failing closed on `find` error or using `python3 -I` with `sys.argv[1]`) and `lock_file` is not a symlink or non-regular file; unsafe paths emit a stderr warning and run unlocked without opening the path. Missing `flock`, `nice`, or `ionice` degrades silently without failing; missing `shellcheck` (or self-recursion symlink) exits `127` with a stderr error.
- [ ] **FR-3 (Transparent passthrough):** Standalone `shellcheck-polite.sh` preserves stdin (including `actionlint`'s `-` stream), stdout, stderr, `SHELLCHECK_OPTS`, and `shellcheck`'s exact exit codes (`0`, `1`, `2`, etc.), emitting zero wrapper noise on stdout, and releases the lock immediately on exit, `SIGTERM`, or `SIGKILL` (via `exec` + `_SP_FD_OPEN` tracking during wait).
- [ ] **FR-4 (Lock-wait exclusion & early-`137` accuracy in `review-scan-gate.sh`):** `plugins/soleur/skills/review/scripts/review-scan-gate.sh` sources `$SCRIPT_DIR/../../../scripts/lib/shellcheck-polite.sh` inside the shell block (degrading open loudly on stderr if unreadable), acquires the host lock BEFORE capturing `sh_start=$SECONDS` and starting `"$TIMEOUT_BIN" -k 5s "${SH_BOUND}s"`, releases the lock immediately after each attempt (never held across load-drop waits or across files), and classifies `rc=137` with `sh_elapsed < SH_BOUND` as `killed` even after a long lock wait. Lock-wait expiry emits `<file>:0 unscannable-lock-timeout`.
- [ ] **FR-5 (High-load wait-and-retry in `review-scan-gate.sh`):** On a scan timeout (`124` or late `137`), `review-scan-gate.sh` reads 1-minute load and CPU count via portable pure-bash / `type -P` probes (explicit non-empty invalid `SOLEUR_SCAN_GATE_LOADAVG_FILE` / `SOLEUR_SCAN_GATE_NCPU` returns `unknown` without falling back to live `/proc/loadavg` or `nproc`; `SOLEUR_SCAN_GATE_LOAD_POLL_S` rejects `0`/`0.0`; `_sleep_async` uses `type -P sleep` with `python3 -I` fallback). When `load1 * 100 >= ncpu * 75`, it releases the lock, polls until load drops or the 60 s wait cap expires (resetting `load_dropped=0` per file), and retries the file **at most once** if load drops (refusing immediately if the wait cap expires while load is still high).
- [ ] **FR-6 (Load-attributed refusal rows & static `next:` remedies):** Quiet/unknown-load timeouts emit `<file>:0 unscannable-timeout load=<load1>/<ncpu>` (reason `timeout`, existing remedy). High-load timeouts emit `<file>:0 unscannable-timeout-high-load load=<load1>/<ncpu>` (reason `timeout-high-load`, static ASCII `next:` remedy <= 200 chars saying to wait for load to drop and leave the file as is — never `"split the file"`). Lock-wait timeouts emit `<file>:0 unscannable-lock-timeout` (reason `lock-timeout`, static ASCII `next:` remedy <= 200 chars saying to wait for sibling sessions and leave the file as is). Subsequent shell files in the argv list are still attempted after a refusal.
- [ ] **FR-7 (`SIGTERM` responsiveness):** `SIGTERM` delivered to `review-scan-gate.sh` during lock wait, active scan, or load-drop sleep terminates in <2 s with exit `143`, no stdout receipt, empty `TMPDIR`, no orphaned `shellcheck`, and released host lock.
- [ ] **FR-8 (`scripts/lint-workflows.sh` routing):** `scripts/lint-workflows.sh` passes `-shellcheck="$SHELLCHECK_POLITE"` to `actionlint` when `type -P shellcheck >/dev/null 2>&1` (failing loudly with exit 1 if the wrapper is missing/non-executable), omits `-shellcheck` when `shellcheck` is absent, and uses timeout `300` s.
- [ ] **FR-9 (Direct test-suite & local `actionlint` call sites):** All 5 direct-`shellcheck` test suites (`apps/web-platform/infra/inngest-key-rotate-workflow.test.sh`, `inngest-link-flip-workflow.test.sh`, `inngest-nic-wait.test.sh`, `key-rotate-workflow.test.sh`, `plugins/soleur/test/pr-overlap-preflight.test.sh`) and `plugins/soleur/skills/verification-scaffold/test/manifest.test.sh` invoke `plugins/soleur/scripts/lib/shellcheck-polite.sh`, preserving `inngest-nic-wait.test.sh`'s `NICWAIT_INFRA_DIR` mutation row 10, `key-rotate-workflow.test.sh`'s CI fail-closed branch, and `pr-overlap-preflight.test.sh`'s 1084 assertion floor.
- [ ] **FR-10 (Docs & ADR-324):** `plugins/soleur/skills/review/SKILL.md` (line 38, passing `python3 scripts/lint-skill-body-budget.py --base origin/main` with `>= 50` bytes spare) and `ADR-324` are updated to reflect host-locked polite scanning, lock-wait exclusion, high-load single retry, `load=` reporting, and the two new refusal reasons.
- [ ] **FR-11 (Test suites, manifests & repo guards green):**
  - `bash plugins/soleur/test/shellcheck-polite.test.sh` passes (with `MIN_CASES` floor per ADR-193, covering serialization, `nice`/`ionice`, `ionice -t` EPERM, stdin/exit passthrough, zero-arg passthrough, symlink + trailing-slash symlink + group-writable + FIFO lock safety, missing-binary degradation, `#7697` blocked-`SIGALRM`, `SIGTERM` lock release, self-recursion check, `scripts/lint-workflows.sh` 3-branch synthesized workflow test, and explicit-array routed-call-site wiring pin).
  - `bash plugins/soleur/skills/review/test/review-scan-gate.test.sh` passes (all existing cases updated + `write_timeout` updated + new cases for lock wait >= 1 s, early-`137` after lock wait, lock-timeout, high-load wait+retry recovery with concurrent `flock -n` probe during wait, high-load wait-cap refusal, quiet-load retry timeout, quiet-load `load=` row, unknown-load row, multi-file continuation, extended `BASH_FUNC_*` loop, and `SIGTERM` under lock/load/scan).
  - `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` updated via `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write`, and `scripts/test-all-corpus-weight-budget.test.sh` + `plugins/soleur/test/scripts-shard-manifest.test.sh` pass.
  - All 6 routed test suites (`inngest-*`, `key-rotate-*`, `pr-overlap-preflight`, `manifest.test.sh`), `.claude/hooks/hook-input-contract.test.sh`, `scripts/lint-orphan-test-suites.sh`, `python3 scripts/lint-trap-tempfile-ownership.py`, `python3 scripts/lint-shell-capture-exit.py`, `plugins/soleur/test/fixture-relative-assert.test.sh`, `plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `scripts/guard-vacuity-floor.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, `apps/web-platform/test/git-lock-marker-telemetry.test.ts`, and `shellcheck` on all new/edited `.sh` scripts pass.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO (`soleur:engineering:cto`) issued binding rulings on all 5 architectural/technical forks (wrapper location under ADR-178, call-site scope including `fix-round-seats.sh` exclusion and `lint-workflows.sh` `actionlint -shellcheck=` behavior, dual-mode FD-9 lock/bound/`SIGTERM` architecture, `0.75 * ncpu` load threshold + 60 s bounded wait + distinct `timeout-high-load`/`lock-timeout` reasons, and per-UID `/tmp/soleur-shellcheck-<uid>` safety contract). Persisted in `knowledge-base/project/specs/feat-one-shot-13636-shellcheck-polite/decision-challenges.md`.

Product/UX Gate: NONE — zero UI surfaces touched.

## Test Scenarios

### Unit Tests (`plugins/soleur/test/shellcheck-polite.test.sh`)

- **[unit]** Given two concurrent `shellcheck-polite.sh` invocations against a stub `shellcheck` that writes `START`/`END` timestamps while sleeping 0.4 s, when launched in parallel with the same `SOLEUR_SHELLCHECK_LOCK_DIR`, then the second starts strictly after the first ends (zero overlap).
- **[unit]** Given a stub `shellcheck` on `PATH` and stub `nice` + `ionice` recording argv, when `shellcheck-polite.sh --norc -f json -` runs with a script on stdin, then `nice` receives `-n 19`, `ionice` receives `-t -c3`, `shellcheck` receives exact stdin and `--norc -f json -`, stdout is pure JSON, and exit codes `0`, `1`, `2`, `4` pass through verbatim (plus zero-arg invocation under `set -u` succeeds without unbound error).
- **[unit]** Given `ionice` stubbed to simulate container `EPERM` (ignores failure when `-t` is passed, fails rc=1 without `-t`), when `shellcheck-polite.sh` runs, then it passes `-t` and `shellcheck` executes cleanly (`rc=0`).
- **[unit]** Given a minimal `PATH` omitting `flock`, `nice`, and `ionice` (macOS / hermetic container simulation), when `shellcheck-polite.sh` runs, then it degrades silently (empty stderr) and returns `shellcheck`'s stdout and exit code.
- **[unit]** Given `shellcheck` absent from `PATH`, OR a PATH entry symlinking `shellcheck` to `shellcheck-polite.sh` with no other `shellcheck`, when `shellcheck-polite.sh` runs in standalone CLI mode, then it prints a diagnostic to stderr and exits `127` without recursing.
- **[unit]** Given a symlinked `lock_dir`, a trailing-slash symlinked `lock_dir/`, a group-writable (`0770`) `lock_dir`, a failing `find` stub, a symlinked `shellcheck.lock`, or a FIFO at `shellcheck.lock`, when `shellcheck-polite.sh` runs, then it does NOT follow/open the path, warns on stderr (`unsafe lock path, running unlocked`), leaves stdout untouched, and still returns `shellcheck`'s exit code.
- **[unit]** Given another process holding `shellcheck.lock` and `SOLEUR_SHELLCHECK_LOCK_WAIT_S=1`, when `shellcheck-polite.sh` runs (including with `SIGALRM` blocked via `SigBlk` to cover #7697), then it exits `124` (never `1`!) with a stderr diagnostic and does not invoke `shellcheck`.
- **[unit]** Given `shellcheck-polite.sh` waiting on a held lock or running a hanging `shellcheck`, when sent `SIGTERM`, then it exits `143` within 2 s, leaves no orphaned `shellcheck`, and releases the lock (including closing FD `9` when killed mid-wait).
- **[unit]** Given an exported bash function `shellcheck() { echo hijacked; }`, when `shellcheck-polite.sh` runs, then `type -aP` bypasses the function and runs the real binary.
- **[unit]** Given a synthesized workflow YAML containing a `run:` step with an intentional SC2086 finding, when `scripts/lint-workflows.sh` runs under (a) `shellcheck` present (invokes wrapper via `-shellcheck=`, reports SC2086), (b) `shellcheck` present + non-executable wrapper (exits 1 loudly), and (c) `shellcheck` absent from PATH (omits `-shellcheck`, exits 0), then all 3 branches behave as specified.
- **[unit]** Given an explicit array of `scripts/lint-workflows.sh`, `manifest.test.sh`, and the 5 direct-`shellcheck` test suites (no `git ls-files`/`find .`/`grep -r`), when scanned (comment-stripped), then every file references `shellcheck-polite.sh` and zero bare executable `shellcheck` calls remain.

### Integration Tests (`plugins/soleur/skills/review/test/review-scan-gate.test.sh` + routed suites)

- **[integration]** Given real `flock` linked into `$arm/bin/flock`, a sibling process holding `$arm/lock/shellcheck.lock` for 2 s, and `write_timeout` deadline 1.5 s (shorter than lock wait), when `review-scan-gate.sh` scans a clean file, then elapsed time is >= 1 s (proving wait really occurred), the scan completes inside the 1.5 s bound, and receipt is `ok` (proving lock wait does NOT count against `SH_BOUND`).
- **[integration]** Given real `flock` linked, a sibling holding the lock for 2 s followed by a `shellcheck` stub killed with `SIGKILL` (`rc=137`) after 0.1 s, when `review-scan-gate.sh` runs, then `sh_elapsed < SH_BOUND` still holds and the gate refuses as `unscannable-killed` (NOT `unscannable-timeout`).
- **[integration]** Given real `flock` linked and a sibling holding the lock longer than `SOLEUR_SHELLCHECK_LOCK_WAIT_S=1`, when `review-scan-gate.sh` runs on `a.sh` and clean `b.sh`, then `b.sh` is still attempted, and refusal emits `<a.sh>:0 unscannable-lock-timeout` with a static ASCII `next:` line containing `leave the file as is` and NOT `split the file`.
- **[integration]** Given real `flock` linked, a hanging-first / clean-second `shellcheck` stub, `SOLEUR_SCAN_GATE_NCPU=16`, and a load fixture starting at `20.00` (high >= 12.00) that drops to `4.00` during the wait (`SOLEUR_SCAN_GATE_LOAD_WAIT_S=5`, `SOLEUR_SCAN_GATE_LOAD_POLL_S=0.2`), when `review-scan-gate.sh` runs, then a background `flock -n` probe confirms the host lock is FREE during the wait, retry runs once after load drops, and receipt is `ok` with `scanned=1 unscannable=0`.
- **[integration]** Given an always-hanging `shellcheck` stub, `SOLEUR_SCAN_GATE_NCPU=16`, and load pinned at `24.50` across the entire wait cap (`SOLEUR_SCAN_GATE_LOAD_WAIT_S=1`, `SOLEUR_SCAN_GATE_LOAD_POLL_S=0.2`), when `review-scan-gate.sh` runs, then attempt count is 1 (no retry onto saturated host), refusal emits `<file>:0 unscannable-timeout-high-load load=24.50/16`, and its `next:` line contains `high load` and `leave the file as is` and does NOT contain `split the file`.
- **[integration]** Given an always-hanging `shellcheck` stub where load drops from `20.00` to `2.5` (1-decimal fractional normalization test!) before retry so retry runs on quiet load and still times out, when `review-scan-gate.sh` runs, then attempt 2 runs once and refuses with `<file>:0 unscannable-timeout load=2.5/16` (and the quiet-host split-file `next:` remedy).
- **[integration]** Given a hanging `shellcheck` stub and (a) quiet load `1.25` on 16 cores or (b) explicit unreadable `SOLEUR_SCAN_GATE_LOADAVG_FILE=/nonexistent`, when `review-scan-gate.sh` runs, then it does NOT wait or retry and refuses immediately with `load=1.25/16` / `load=unknown/16` respectively.
- **[integration]** Given `SIGTERM` sent to `review-scan-gate.sh` during (a) lock wait, (b) active hanging scan, and (c) high-load wait sleep (without `sleep` on PATH, exercising `python3 -I` sleep fallback!), then each exits `143` in <2 s with no receipt, empty `$arm/tmp`, no orphaned `shellcheck`, and released lock.
- **[integration]** Given exported `BASH_FUNC_*` functions for `timeout python3 semgrep shellcheck flock nice ionice nproc sleep`, when `review-scan-gate.sh` runs, then none replaces its binary.
- **[integration]** Given each of the 6 routed test suites (`inngest-key-rotate-workflow.test.sh`, `inngest-link-flip-workflow.test.sh`, `inngest-nic-wait.test.sh`, `key-rotate-workflow.test.sh`, `pr-overlap-preflight.test.sh`, `manifest.test.sh`), when run directly, then all assertions pass (including `inngest-nic-wait.test.sh` mutation row 10 and `pr-overlap-preflight.test.sh` 1084 floor).

## Implementation Phases

### Phase 1: Shared Polite Wrapper & Unit Suite

- Write `plugins/soleur/test/shellcheck-polite.test.sh` (RED first per `cq-write-failing-tests-before`, with `MIN_CASES` floor per ADR-193 and canonical `assert_fixture_dir`).
- Implement `plugins/soleur/scripts/lib/shellcheck-polite.sh` (`0755`, dual-mode sourced + CLI, bash 3.2-safe, zero `eval`, FD `9` lock with `#7697` `timeout -k` + `-E 75`, trailing-slash strip + fail-closed `find`/`python3 -I` checks, `_SP_FD_OPEN` tracking, `nice -n 19`, `ionice -t -c3`).
- Verify `bash plugins/soleur/test/shellcheck-polite.test.sh` and `.claude/hooks/hook-input-contract.test.sh` pass.

### Phase 2: Load-Aware, Lock-Isolated `review-scan-gate.sh` & Suite

- Update `plugins/soleur/skills/review/test/review-scan-gate.test.sh` (`write_timeout` fixes, `run_gate` lock/load defaults + extra env array, `L635`/`L669`/`L900-902`/`L993-996`/`L1047`/`L1061-1089` updates, plus all new lock/load/retry/`SIGTERM` cases).
- Implement the `review-scan-gate.sh` changes (sourcing `shellcheck-polite.sh` inside shell arm with loud open degrade, `_cleanup` + `_run_one_shellcheck` placed below `TMP="$(mktemp -d)"` with global `sh_out`, post-lock `sh_start`, immediate lock release, async `wait` `SIGTERM` cleanup, portable load/ncpu/sleep helpers, high-load single wait-and-retry, `load=<load1>/<ncpu>` rows, literal `timeout-high-load` and `lock-timeout` reasons/remedies).
- Verify `bash plugins/soleur/skills/review/test/review-scan-gate.test.sh` passes 100%.

### Phase 3: Route Remaining Local Call Sites

- Update `scripts/lint-workflows.sh` (`-shellcheck="$SHELLCHECK_POLITE"` when `type -P shellcheck >/dev/null`, fail loud if wrapper missing/non-executable, timeout `300` s).
- Update `plugins/soleur/skills/verification-scaffold/test/manifest.test.sh` (line 121) and the 5 direct-`shellcheck` test files (`inngest-key-rotate-workflow.test.sh`, `inngest-link-flip-workflow.test.sh`, `inngest-nic-wait.test.sh`, `key-rotate-workflow.test.sh`, `pr-overlap-preflight.test.sh`).
- Verify all 6 suites and the `lint-workflows.sh` 3-branch test in `shellcheck-polite.test.sh` pass.

### Phase 4: Docs, ADR-324 Amendment, Shard Manifests & Verification Guards

- Update `plugins/soleur/skills/review/SKILL.md` (line 38, keeping well under `+632` byte delta) and `knowledge-base/engineering/architecture/decisions/ADR-324-review-scan-evidence-is-the-orchestrator-read.md`.
- Regenerate shard manifests: `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write` (updates `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`).
- Run full verification battery: `shellcheck` on all new/modified `.sh` files, `python3 scripts/lint-skill-body-budget.py --base origin/main`, `scripts/lint-orphan-test-suites.sh`, `scripts/test-all-corpus-weight-budget.test.sh`, `plugins/soleur/test/scripts-shard-manifest.test.sh`, `python3 scripts/lint-trap-tempfile-ownership.py`, `python3 scripts/lint-shell-capture-exit.py`, `plugins/soleur/test/fixture-relative-assert.test.sh`, `plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `scripts/guard-vacuity-floor.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, `apps/web-platform/test/git-lock-marker-telemetry.test.ts`, and `review-scan-gate.test.sh`.

## Alternative Approaches Considered

| Option | Verdict |
|---|---|
| Place wrapper at `scripts/lib/shellcheck-polite.sh` (issue example) | Rejected (CTO Item 1): breaks marketplace-installed plugin caches where repo-root `scripts/lib/` does not exist (ADR-178). |
| Mirror wrapper in both `scripts/lib/` and `plugins/soleur/scripts/lib/` | Rejected (CTO Item 1, ADR-178 §3): silent drift in a `flock`/FD primitive is unacceptable. |
| Wrap `shellcheck-polite.sh` inside `timeout -k 5s 30s` in `review-scan-gate.sh` | Rejected (CTO Item 3): charges lock wait against the 30 s scan cap and corrupts early-`137` kill classification. |
| Anchor lock to `${XDG_RUNTIME_DIR:-/tmp}` or `$TMPDIR` | Rejected (CTO Item 5): splits interactive vs headless/`env -i` sessions across two lock files and breaks `review-scan-gate.test.sh`'s empty-`TMPDIR` leak check. |
| Retry once anyway after the 60 s high-load wait cap expires | Rejected (CTO Item 4): piles another 1 GB `shellcheck` onto an already-saturated host; immediate `timeout-high-load` refusal keeps worst-case bounded. |

## Risks & Mitigations

### Precedent-Diff: Advisory Lock Acquisition (`shellcheck-polite.sh` vs `session-state.sh` & `monitor-lock.sh`)

| Aspect | `plugins/soleur/scripts/lib/session-state.sh` | `plugins/soleur/scripts/lib/monitor-lock.sh` | `plugins/soleur/scripts/lib/shellcheck-polite.sh` (this plan) |
|---|---|---|---|
| Lock scope | Per-repo (`git-common-dir/soleur-session-state/locks/`) | Per-(repo, PR) under `$XDG_RUNTIME_DIR` or `/tmp` | Machine-wide per-UID (`/tmp/soleur-shellcheck-${UID}/shellcheck.lock`) so all repos/worktrees/headless sessions converge on one inode |
| Lock primitive | `flock` on dynamic `exec {fd}>>` + `eval "exec ${fd}>&-"` (bash 4+) | Atomic symlink `ln -sn` (bash 3.2, non-blocking) | `flock -E 75 -w` on fixed FD `9` (`{ exec 9>>...; } 2>/dev/null`, zero `eval`, bash 3.2-safe, queuing) |
| `#7697` blocked `SIGALRM` defense | `timeout -k 5 "$((timeout_s + slack))" flock -w ...` | Not used (symlink lock) | Matches `session-state.sh`: `timeout -k 5s "$((wait_s + 15))s" flock -E 75 -w "$wait_s" -x 9` |
| Symlink / mode defense | Refuses `-L` and `! -f` on lock file | Refuses `-L`, checks `-d && -O && -w` and `find` `022` clear | Matches both (trailing-slash strip + `monitor-lock.sh` fail-closed `find` check + `python3 -I` fallback + `session-state.sh` file check) |
| Missing `flock` behavior | Hard fail `return 99` | Not used (symlink lock) | Silent unlocked degradation (keeps stock macOS and minimal-PATH test arms green) |

### Key Risks

- **Risk: `review-scan-gate.test.sh` flakes on a loaded host.** *Mitigation:* `run_gate` pins `SOLEUR_SHELLCHECK_LOCK_DIR="$arm/lock"`, `SOLEUR_SCAN_GATE_LOADAVG_FILE="$arm/loadavg"` (initialized to `0.50 0.50 0.50 1/100 1`), and `SOLEUR_SCAN_GATE_NCPU=16` by default (with extra env array support for overrides) so existing tests are 100% deterministic regardless of live host load.
- **Risk: `scripts/lint-workflows.sh` serializing 112 workflows exceeds timeout.** *Mitigation:* Empirically measured 75 s uncontended across 112 workflows; raising timeout to `300` s preserves #7002 hang detection with 4× headroom.
- **Risk: `review-scan-gate.test.sh` exact-source pins (`L635`, `L669`, `L900-902`, `L1061-1089`) fail after edits.** *Mitigation:* Update all exact-match assertions, remedy count (`18`), reason count (`17`), reason regex (`timeout-high-load|lock-timeout`), `write_timeout` stub, and `SH_BOUND`/`arm137` pins in the same commit (`2026-12-03` learning).
- **Risk: `inngest-nic-wait.test.sh` mutation row 10 copies test file into `$TMPDIR`.** *Mitigation:* Resolve wrapper via `$SCRIPT_DIR/../../../plugins/soleur/scripts/lib/shellcheck-polite.sh`, never `BASH_SOURCE[0]`.
- **Risk: `scripts/lint-trap-tempfile-ownership.py`, `scripts/lint-shell-capture-exit.py`, or `fixture-scan.py` flags new/edited `.sh` files.** *Mitigation:* Never pass literal `/tmp` to `mktemp`; include owning `trap` for any `mktemp`; define `_cleanup()` and `_run_one_shellcheck()` below `TMP="$(mktemp -d)"` with global `sh_out="$TMP/sh-one.json"`; use `rc=0; cmd || rc=$?` and `if [ -n "${TMP:-}" ]; then rm -rf "$TMP"; fi`; use canonical `assert_fixture_dir` before `rm -rf` in `shellcheck-polite.test.sh`; avoid secret-shaped variable names in `shellcheck-polite.sh`.
- **Risk: `plugins/soleur/skills/review/SKILL.md` exceeds its byte ceiling (`682` bytes remaining).** *Mitigation:* Keep the line-38 addition concise (<= +600 bytes, leaving >= 50 bytes spare) and gate with `python3 scripts/lint-skill-body-budget.py --base origin/main`.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Filled with concrete values and the `SENSITIVE_PATH_RE` scope-out override for `apps/web-platform/infra/*.test.sh`.
- Every `review-scan-gate.sh` `next:` remedy line must stay <= 200 chars, pure printable ASCII, with no `$`, backticks, `SOLEUR_`, or `:<digits> `.
- Never start a prose comment with `# shellcheck ` (SC1072/SC1073).
- Never use `exec 9>>"$f" 2>/dev/null` without braces `{ exec 9>>"$f"; } 2>/dev/null`.
- Never use `git ls-files`, `find .`, or `grep -r` in `shellcheck-polite.test.sh`'s call-site wiring check (iterate an explicit array so `lint-orphan-test-suites.sh`'s repo-wide-idiom classifier does not require an `AFFECTED_*_PATHS` entry).
