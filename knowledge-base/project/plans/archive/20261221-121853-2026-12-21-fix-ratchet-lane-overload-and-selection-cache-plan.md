---
title: "fix(ratchet-lane): window-peak overload sampling, shared selection cache, kb-consumers signal exit, and print-selection watchdog"
type: fix
date: 2026-12-21
slug: fix-ratchet-lane-overload-and-selection-cache
branch: feat-one-shot-14437-ratchet-lane-overload-and-selection-cache
issue: 14437
closes: 14437
priority: p3-low
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix(ratchet-lane): window-peak overload sampling, shared selection cache, kb-consumers signal exit, and print-selection watchdog

## Enhancement Summary

**Deepened on:** 2026-12-21
**Sections enhanced:** Overview, Proposed Solution (§1–§4), Technical Approach, Files to Create/Edit, Risks & Mitigations (Precedent-Diff), Guard Contract, Scope Check, Acceptance Criteria, Test Scenarios
**Research & review agents used:** `soleur:engineering:cto` (binding rulings T1–T4 + DevEx/Advisor review), `soleur:engineering:research:repo-research-analyst`, `soleur:engineering:research:learnings-researcher`, `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:architecture-strategist`, Sharp Edges verifier (§6.5), Verify-the-Negative & Precedent-Diff verifier (§4.4/§4.45)

### Key Improvements

1. Closed cross-environment selection-cache poisoning (`CI`, `GITHUB_EVENT_NAME`, `VITEST_SHARD`, `SOLEUR_INCIDENT_SKIP`, `--affected-scope=staged`), canonical runner `-ef` verification, `affected-prepass-bench.sh` ADR-242 Decision 16 protection (`SOLEUR_SELECTION_CACHE=0`), and mid-flight clean-tree TOCTOU re-verification before atomic `mv`.
2. Hardened the `pre-push-ratchet-lane.sh` background load sampler against early-abort ordering crashes (defined above `cleanup()` and `pipe_guard_reason()`), `awk` decimal-string stripping (`32.00` vs `32`), `SIGKILL`/OOM eternal orphans (parent-liveness + wall cap), masked-`SIGTERM` `sleep` child orphans (1 s ticks + `pgrep -P` kill), Arm 26 L27 `grep` count pins, and `fixture-dir-operand-assert` end-var guards (`assert_fixture_dir "$LOAD_PEAK_FILE"`).
3. Eliminated `mktemp` from `_sc_store` (keeping `lint-trap-tempfile-ownership.py` Rule (c) clean), added `SELECTION_CACHE` surfacing in `test-affected-kb-consumers.test.sh` Row 1 (instead of `2>/dev/null`), hoisted `_wd_descendants()` + redirected watchdog `sleep` FDs, replaced all raw line-number citations with content anchors, and removed ambient-load flake risks from all ACs and test scenarios (`cq-ac-must-not-depend-on-concurrent-sessions`).

### New Considerations Discovered

- `scripts/audit-suite-reads.sh` initializes an isolated repo in `$CO` (`$CO/.git`), so storing the selection cache under `--git-common-dir` keeps `$CO` 100% uncontaminated by `git status --porcelain --ignored` while not sharing hits across `audit-suite-reads.sh` runs.
- `scripts/test-affected-kb-consumers.test.sh` keeps `assert_fixture_dir "$TESTROOT"` directly above `cleanup()`; edits must anchor on `cleanup()` / `trap cleanup EXIT INT TERM HUP` and leave `assert_fixture_dir "$TESTROOT"` untouched.
- `scripts/test-all-affected.test.sh` `ENV_SCRUB` and `scripts/lib/test-affected-paths.sh` (`AFFECTED_SCRIPTS_TEST_ALL_PARALLEL_CONTENTION_PATHS`, `AFFECTED_SCRIPTS_WORKFLOW_CONSUMER_SUITES_PATHS`, plus the new suite's array) must be updated in lockstep.

## Overview

Fix four related local ratchet-lane reliability and cost defects reported under #14437 (including its CTO-ruled comments 1–3; Comment 4's `branch_bound` widening is handed exclusively to live sibling PR #14476 / Issue #14462 per CTO ruling T1, 2026-12-21):

1. **Window-peak overload sampling (`scripts/pre-push-ratchet-lane.sh`)**: Sample `lane_load1()` across each member's execution window (start, periodic background sampler every `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL` s [default `5`], and kill time) instead of one instantaneous reading at kill time. Classify `overloaded=yes` iff `peak_load1 > cores`, preserving the exact 7-field `member_line` receipt (`load=<peak>/<cores> overloaded=yes|no`) so CPU-starved timeouts route to `UNMEASURED` / `retry=load` rather than false `branch-red`.
2. **Shared tree-keyed selection cache (`scripts/lib/test-selection-cache.sh` + `scripts/test-all.sh`)**: Cache `--print-selection --paths=<P>` stdout for clean trees (`TEST_GROUP=all`, `branch` scope, non-CI, non-incident-skip, non-vitest-shard, canonical repo runner) under `<git-common-dir>/soleur-cache/selection/v1/`, keyed on `(schema, HEAD^{tree}, _PRINT_PATHS, envfp)`. Repeated runs over the same merged tree (lane retries on the same `(branch, origin/main)` merge, sibling worktrees, and future `test-affected-kb-consumers` shards) skip the entire enumerate + derive walk and hit with byte-identical stdout, while leaving `scripts/lib/test-affected-derive-cache.sh` untouched. (First run on a brand-new `HEAD^{tree}` still pays one cold derivation; accepted per CTO ruling T3 dissent.)
3. **Signal-exit hygiene (`scripts/test-affected-kb-consumers.test.sh`)**: Replace `trap cleanup EXIT INT TERM HUP` (where `cleanup()` deletes `$TESTROOT` without exiting, causing 29 cascading `No such file or directory` false failures after `SIGTERM`) with explicit signal-exiting traps (`HUP` 129, `INT` 130, `TERM` 143) plus `trap cleanup EXIT`, keeping `assert_fixture_dir "$TESTROOT"` intact above `cleanup()`.
4. **`--print-selection` runaway kill protection (`scripts/test-all.sh`)**: Arm the runner's existing `_ENUM_WD_PID` deadline watchdog (`SOLEUR_ENUM_DEADLINE_S`, default 900 s, escalating `TERM` -> 5 s -> `SIGKILL` over transitive descendants via hoisted `_wd_descendants()`) on `_PRINT_SELECTION == 1` as well as `_ENUMERATE == 1`, hoist `_enum_wd_disarm()` above `_provisional_scratch_exit()`, and disarm inside `_provisional_scratch_exit()` so `--print-selection` cannot spin indefinitely under bare `timeout` or inherited masked `SIGTERM`.

## Problem Statement

1. **False `branch-red` on CPU-starved TIMEOUTs (PR #14396, PR #14350):** `scripts/pre-push-ratchet-lane.sh › timeout_load()` samples `/proc/loadavg` once AFTER a member is killed at its timeout. On a shared 16-core host, load spiked to 31.03/16 (PR #14396) and 37.12/16 (PR #14350) during `test-affected-kb-consumers`'s 900 s window, then dipped to 10.87–14.97 at kill time. Because the single end-sample read `<= 16`, the lane emitted `overloaded=no` and `verdict=RED`, forcing ready checks into `branch-red ... fix it on the branch` even though the suite passed 32/0 on the same head.
2. **Repeated 80–1,200 s cold `--print-selection` derivation across ephemeral scratch worktrees:** `scripts/lib/test-affected-derive-cache.sh` stores per-record cache files under `<worktree>/.soleur/cache/affected-derive/v1/` with `worktree == $_ADC_ROOT` isolation. Every `pre-push-ratchet-lane.sh` run materializes a fresh `$SCRATCH` worktree, so the derive cache starts 100% cold (projected ~1,200 s across 879 registrations at load 36/16; 80 s at load 27 in #14437; 543 s cold / 108 s warm in ADR-242). Because no tree-keyed selection cache exists under `--git-common-dir`, retries, sibling worktrees, and future shards of `test-affected-kb-consumers` each re-pay the full derivation.
3. **Post-kill cascade in `scripts/test-affected-kb-consumers.test.sh`:** The `trap cleanup EXIT INT TERM HUP` statement below `cleanup() { rm -rf "$TESTROOT"; }` returns 0 on `SIGTERM` without exiting. At the 900 s lane bound, bash deletes `$TESTROOT` (`oracle.py`, `rows-m1.tsv`, `flagged-files.txt`) and continues executing every remaining test case into false failures.
4. **Unbounded `--print-selection` runaways under masked `SIGTERM` / bare `timeout`:** Comment 3 observed `timeout 300 env TEST_GROUP=all bash scripts/test-all.sh --print-selection --paths=docs/zz-not-infra.md` still burning 88% CPU at ~8,800 s with `timeout 300` stuck in state `S`. `scripts/test-all.sh` (`if (( _ENUMERATE == 1 )); then` above `_ENUM_TOP_PID=$$`) arms `_ENUM_WD_PID` only for `_ENUMERATE == 1`, leaving `_PRINT_SELECTION == 1` with zero internal `SIGKILL`-escalating deadline protection when `SIGTERM` is inherited masked.

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs verified live (2026-12-21):**
  - `#14437`: OPEN, 4 comments (all read). Comments add CTO rulings: (a) overload across member's run window, (b) `scripts/test-affected-kb-consumers.test.sh` trap exit on INT/TERM/HUP, (c) `--print-selection` runaway kill protection, (d) Comment 4 widening to `branch_bound` on slow hosts.
  - `#14170` (out-of-scope teardown/bound issue cited in #14437): OPEN.
  - `#14396`: MERGED; `#14383`: CLOSED; `#14350`: OPEN (blocked on #14437).
  - `#14462` / PR `#14476` (`feat-one-shot-14462-ratchet-lane-host-slow-timeout`): OPEN draft, 0 committed files, running in parallel specifically for `branch_bound` / host-slow timeout.
  - Collision precheck: `SOLEUR_COLLISION exit=10 prs=14477,14350 foreign=none` (#14477 is this branch's PR; #14350 is the blocked PR).
- **Cited files & runtime facts verified at HEAD:**
  - `scripts/pre-push-ratchet-lane.sh`: `lane_load1()`, `lane_cores()`, `timeout_load()` sit between `pipe_guard_reason()` and `# __MERGE_BLOCK_BEGIN__`; `cleanup()` + `trap cleanup EXIT` sit earlier; `run_bounded()` already passes `"$TO_BIN" -k 10`; `branch_bound()` sits inside `# __DISPATCH_BLOCK_BEGIN__..END__`.
  - `scripts/test-affected-kb-consumers.test.sh`: `assert_fixture_dir "$TESTROOT"` sits directly above `cleanup() { rm -rf "$TESTROOT"; }` and `trap cleanup EXIT INT TERM HUP` (confirmed empirically via 10-line repro: TERM deletes `$TESTROOT`, prints `CONTINUED_AFTER_TERM`, and runs `cleanup` a second time).
  - `scripts/test-all.sh`: `_ENUM_WD_PID` armed only on `if (( _ENUMERATE == 1 )); then` above `_ENUM_TOP_PID=$$`, NOT `_PRINT_SELECTION == 1`; `--print-selection` exits early at `if (( _PRINT_SELECTION == 1 )); then exit 0; fi` before `_enum_wd_disarm()` and the full `EXIT` trap.
  - `scripts/lib/test-affected-derive-cache.sh`: already exists (#9812), caching per-record derive metadata under `<worktree>/.soleur/cache/affected-derive/v1/` with `worktree == $_ADC_ROOT` isolation.
  - `/proc/pressure/cpu`: present and world-readable on this Linux host (`some avg10=... total=<us>`).
- **ADR corpus check:** `ADR-242` (amendments `#9400`, `#9307`, `#9812` Decision 21, `#13762`, `#14319`, `#14399`) governs the ratchet lane, `UNMEASURED`, `branch_bound`, and derive caching. ADR-242 rejected *suite-result* caches (pass/fail verdicts), NOT selection-metadata caches; this plan extends ADR-242 with a new 2026-12-21 amendment.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. **P1 (Window-contention overload classification):** When a ratchet-lane member hits its timeout bound, `overloaded=yes|no` is decided from CPU contention across the member's execution window rather than a single post-kill load sample, routing CPU-starved timeouts to `UNMEASURED` / `retry=load` while keeping uncontended timeouts `branch-red`.
2. **P2 (Shared tree-keyed selection cache):** Repeated `test-all.sh --print-selection --paths=<P>` invocations on the same clean git tree (across ephemeral `$SCRATCH` worktrees, main/sibling worktrees, lane retries, and future shards) reuse a cached selection stream skipping enumerate + derive with byte-identical stdout, failing safe to fresh derivation on dirty trees, key drift, or corrupt records.
3. **P3 (Signal-exit hygiene in `test-affected-kb-consumers.test.sh`):** Receiving `INT`, `TERM`, or `HUP` deletes `$TESTROOT` once and exits immediately with signal-shaped status (`130`/`143`/`129`), never continuing execution after teardown.
4. **P4 (`--print-selection` runaway kill protection):** A `--print-selection` run is internally bounded by the runner's `SIGKILL`-escalating deadline watchdog (`SOLEUR_ENUM_DEADLINE_S`, default 900 s) so it cannot spin indefinitely even under bare `timeout` (no `-k`) or inherited masked `SIGTERM`.
5. **P5 (Slow-host `branch_bound` adjustment — Comment 4 / #14462 overlap):** Handed exclusively to live sibling PR #14476 (Issue #14462) per binding CTO ruling T1 (2026-12-21).

**Cut List (mechanisms cut before design/research):**

- **Cut 1 — `run_bounded` `-k` wrapper in `scripts/pre-push-ratchet-lane.sh`** -> P4 -> already covered by `scripts/pre-push-ratchet-lane.sh › run_bounded()` (`"$TO_BIN" -k 10 "$_secs" "$@"`) and `scripts/audit-suite-reads.sh › run_bounded()` (`setsid timeout --kill-after=3`).
- **Cut 2 — Relocating/sharing `scripts/lib/test-affected-derive-cache.sh` across worktrees** -> P2 -> rejected by CTO ruling T3: warm per-record validation still pays ~2,600+ forks (~108 s in ADR-242), risks cross-branch `.rec` thrashing, and breaks pinned `_ADC_DIR` / `chmod 700` anchors in `scripts/test-all-affected.test.sh` and `scripts/test-all-group-affected.test.sh`.
- **Cut 3 — `/proc/pressure/cpu` PSI primary/hybrid overload classifier** -> P1 -> rejected by CTO ruling T2: introduces an uncalibrated threshold, breaks Arm 27 / Arm 30 row 8's 7-field `member_line` contract, diverges on macOS, and risks live-host PSI leakage into Arm 27 fixtures.
- **Cut 4 — `branch_bound()` rewrite in PR #14477** -> P5 -> descoped per CTO ruling T1: live sibling PR #14476 (#14462) is the dedicated vehicle for slow-host `branch_bound` semantics; editing `branch_bound()` here creates direct conflicts across `scripts/pre-push-ratchet-lane.sh › branch_bound()` and Arm 30.
- **Cut 5 — Standalone `load_max()` helper** -> P1 -> cut during Plan Review (`code-simplicity-reviewer`): `timeout_load()` computes the numeric maximum across `$LOAD_PEAK_FILE` plus the kill sample in one `LC_ALL=C awk` pass, leaving `load_max()` with zero callers.

### Value-Proposition Measurement (Phase 0.6c)

Measured on this 16-core host on 2026-12-21 (load 36.65/16, `/proc/pressure/cpu` `some avg10=52.57`):

- `env -u CI -u TEST_GROUP SOLEUR_DISABLE_SESSION_STATE=1 bash scripts/test-all.sh --enumerate-commands --paths=README.md all | grep -c '^SUITE_COMMAND<TAB>'`: **947 ms**, **879** runnable registrations.
- Cold `env -u CI -u TEST_GROUP SOLEUR_DISABLE_SESSION_STATE=1 bash scripts/test-all.sh --print-selection --paths=README.md`: reached **102 / 879** registrations in ~140 s (~1.37 s/reg -> ~1,200 s projected cold wall under load 36/16, exceeding the 900 s `COND_TIMEOUT`).
- Historical ADR-242 (2026-11-04) baseline on 731 registrations: **543 s** cold derive, **108 s** warm per-record derive cache; Issue #14437 measured **80 s** at load 27 vs **1 s** for `--enumerate-commands`.
- Tree-keyed selection cache hit (`git rev-parse HEAD^{tree}` + `git status --porcelain --untracked-files=normal --ignore-submodules=none` + `cksum` + `awk` body print): target **< 0.2 s** on an uncontended host (skipping both `--enumerate-commands` and all 879 `_affected_classify_cached` calls).

### Binding CTO Rulings (2026-12-21)

Recorded in full in `knowledge-base/project/specs/feat-one-shot-14437-ratchet-lane-overload-and-selection-cache/decision-challenges.md`:

- **T1 (`branch_bound` overlap):** Ruled by CTO agent, 2026-12-21: descope Comment 4 `branch_bound` from PR #14477 and hand exclusively to sibling PR #14476 (#14462); do not emit a whole-PR `overlap vehicle` row pointing at `14476`.
- **T2 (Overload metric & receipt):** Ruled by CTO agent, 2026-12-21: sample `lane_load1()` at member start, every `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL` s (default `5`), and at kill time; classify `overloaded=yes` iff `peak_load1 > cores`; preserve exact 7-field receipt `load=<peak>/<cores> overloaded=yes|no`; update Arm 27 U8 fixture so `a-to.sh` lowers `$LOADF` before `b` starts.
- **T3 (Selection cache architecture):** Ruled by CTO agent, 2026-12-21: add dedicated `scripts/lib/test-selection-cache.sh` consulted by `scripts/test-all.sh` exclusively for `--print-selection --paths=<P>` with `TEST_GROUP=all` on a clean working tree, stored under `<git-common-dir>/soleur-cache/selection/v1/`, leaving `scripts/lib/test-affected-derive-cache.sh` untouched.
- **T4 (`--print-selection` watchdog):** Ruled by CTO agent, 2026-12-21: arm `_ENUM_WD_PID` for `_PRINT_SELECTION == 1` (`if (( _ENUMERATE == 1 || _PRINT_SELECTION == 1 ))`), hoist `_enum_wd_disarm()` above `_provisional_scratch_exit()`, call it inside `_provisional_scratch_exit()` (keeping `trap _provisional_scratch_exit EXIT` so `test-all-orphan-log-retention.test.sh` stays green), and fix `scripts/test-affected-kb-consumers.test.sh` traps to exit on `INT`/`TERM`/`HUP`.

### Key Repository & Institutional Findings

- **Anchor & Guard Landmines (Repo Research Analyst, 6/6 questions answered; cross-checked by SpecFlow, Architecture Strategist, Sharp Edges, and Verify-Negative):**
  - `plugins/soleur/skills/ship/references/ready-run-wait.md` (`members()` awk parser) requires `$4 == "verdict=TIMEOUT"`, `$NF == "overloaded=yes"`, and `load=<x>/<n>` in fields `5..NF-1`; `scripts/pre-push-ratchet-lane.test.sh` Arm 27 & Arm 30 row 8 pin exact two-decimal `load=32\.00/16` strings and the 7-field line verbatim.
  - `scripts/pre-push-ratchet-lane.sh`: defining load helpers ABOVE `cleanup()` (which is also above `pipe_guard_reason()` and `# __MERGE_BLOCK_BEGIN__`) prevents early-abort `stop_load_sampler: command not found` crashes, keeps Arm 26 L27's `LANE_NG == 6` (`grep` + space count) scan untouched, and preserves Arm 3's reorder splice.
  - `scripts/test-all-orphan-log-retention.test.sh` greps `^trap .*_enum_wd_disarm.*EXIT$ | head -1` — NEVER put `_enum_wd_disarm` inline on the `trap _provisional_scratch_exit EXIT` line; call it inside `_provisional_scratch_exit()`.
  - `scripts/test-all-parallel-contention.test.sh` (C5): reusing `_ENUM_WD_PID` / `_ENUM_TOP_PID` / `_wd_kid` keeps `PROBE_ALLOW`/`SIGNAL_ALLOW` green; adding `scripts/lib/test-selection-cache.sh` sourced by `scripts/test-all.sh` requires adding it to `C5_LIVE_ARGS`, `zero_name`, bumping `EXPECTED_FILES` from `15` to `16`, and updating the pass text.
  - `scripts/test-all-weight-drift.test.sh` (`enumerate_off` mutation) pins `&& (( _ENUMERATE == 0 && _PRINT_SELECTION == 0 ))` verbatim; `scripts/test-affected-derive-cache.test.sh` (T11, T12) pins `AFFECTED_DERIVE_CACHE`, `_affected_classify_cached`, and `source "$_ADC_LIB"` verbatim.
  - `scripts/audit-suite-reads.sh` (`git status --porcelain --ignored`) ignores `.git/`, so storing the selection cache under `--git-common-dir` (`.git/soleur-cache/selection/v1/`) never contaminates `$CO` (note: `audit-suite-reads.sh` builds an isolated `git init` in `$CO`, so its `--git-common-dir` is `$CO/.git`, not the main repo's `.git`).
  - `scripts/affected-prepass-bench.sh` creates linked worktrees sharing `--git-common-dir` and runs repeated `--print-selection --paths=$probe` passes; passing `SOLEUR_SELECTION_CACHE=0` in `run_timed` preserves ADR-242 Decision 16's derive-CPU timing contract.
  - Adding `scripts/lib/test-selection-cache.test.sh` auto-registers via `SUITE_GLOBS` (`scripts/lib/*.test.sh`), avoids `ORACLE_FAMILY_RE` (no `affected` in filename), and MUST be added to `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv` via `python3 scripts/regenerate-shard-manifest.py --incremental --write` so `test-all-corpus-weight-budget` (fast ratchet-lane member) stays green.
  - `scripts/test-all-group-affected.test.sh` Part C scans all `scripts/lib/*.sh` for writes/exports of `TEST_GROUP`; `test-selection-cache.sh` must treat `TEST_GROUP` strictly read-only.
- **Institutional Learnings (Learnings Researcher, 5/5 questions answered):**
  - `knowledge-base/project/learnings/test-failures/2026-10-09-a-memo-that-replays-output-but-not-recorded-inputs-and-a-counter-line-on-a-compared-stream.md`: cache telemetry MUST go to `stderr` (never `stdout`); include `cksum` integrity trailer + `end` marker.
  - `knowledge-base/project/learnings/2026-12-14-atomic-tempfiles-must-avoid-watched-globs-and-shared-log-dirs-need-local-receipts.md` and `knowledge-base/project/learnings/2026-08-10-pipe-buf-atomicity-does-not-apply-to-the-file-i-was-redirecting-into.md`: dot-prefixed tempfiles (`.<key>.tmp.$$`) + `chmod 600` + atomic same-dir `mv`; validate dir ownership (`-d && ! -L && -O`) before writing.
  - `knowledge-base/project/learnings/bug-fixes/2026-09-25-the-watchdog-fixing-the-spin-held-the-pipe-it-guarded.md`: background sampler subshells close/redirect stdout/stderr (`</dev/null >/dev/null 2>&1`), check parent liveness (`kill -0 && stat != Z*`), and disarm with TERM -> bounded poll -> child+parent KILL + `wait` so they never survive masked `SIGTERM` or hold pipes open.
  - `knowledge-base/project/learnings/2026-09-23-a-packed-string-searched-by-glob-is-a-quadratic-map.md`: `scripts/lib/test-selection-cache.sh` is sourced by `scripts/test-all.sh`, so it MUST stay Bash 3.2 compatible (no `declare -A`/`declare -n`, no `${var,,}`, `${arr[@]+"${arr[@]}"}` under `set -u`).
  - `knowledge-base/project/learnings/2026-10-01-a-grep-q-in-a-pipefail-chain-made-the-trigger-miss-its-own-bug-class.md`: never `producer | grep -q` under `set -o pipefail`; grep files or here-strings.
  - `knowledge-base/project/learnings/workflow-issues/2026-12-09-a-runner-edit-makes-the-local-battery-a-four-hour-gate-and-the-new-file-ratchets-fire-only-in-ci.md`: editing `scripts/test-all.sh` triggers `AFFECTED_FALLBACK reason=runner-changed`; verify targeted suites + `pre-push-ratchet-lane.sh` locally and rely on CI's full sharded battery as the merge gate.
- **External Research Decision (Phase 1.6):** Skipped — pure internal bash test/ratchet harness with strong local precedents (`test-affected-derive-cache.sh`, `_ENUM_WD_PID`, `pre-push-ratchet-lane.sh`).
- **Open questions (research not found):** None — all 11 coverage questions across both researchers were answered and spot-checked against source.

## Stack Skills

- `soleur:typescript-node` (detected in repository monorepo; this plan touches only bash scripts and markdown under `scripts/` and `knowledge-base/`, no TypeScript edits)
- `soleur:nextjs-react` (stack=nextjs; dirs=apps/web-platform — no files under `apps/web-platform/` are edited)

## Hypotheses

Triggered by `timeout` in #14437 (`plan-network-outage-checklist.md`, `hr-ssh-diagnosis-verify-firewall`). All four L3–L7 network layers are explicitly opted out with local host verification artifacts because every timeout in #14437 is a local CPU-bound bash test-suite execution timeout with zero SSH, firewall, DNS, or HTTPS path involved:

1. **L3 — Firewall allow-list:** Opt-out — local process execution (`bash scripts/pre-push-ratchet-lane.sh`, `bash scripts/test-all.sh --print-selection`) makes no inbound/outbound SSH or server connections. Verified via live local CPU contention readings (`cat /proc/loadavg` -> `36.65 22.57 11.72` on 16 cores; `cat /proc/pressure/cpu` -> `some avg10=52.57 avg60=42.54 avg300=22.97`).
2. **L3 — DNS / routing:** Opt-out — zero network routing surface involved in local member `timeout` kills (the lane's `git fetch` succeeded with `merge=ok` in all three #14437 incidents before `test-affected-kb-consumers` timed out locally).
3. **L7 — TLS / proxy layer:** Opt-out — no HTTPS endpoint is on the failure path; all failures occurred inside local `bash` / `python3` execution in ephemeral git worktrees.
4. **L7 — Local execution / process-signal layer (verified root causes):**
   - `scripts/pre-push-ratchet-lane.sh › timeout_load()`: single post-kill `/proc/loadavg` sample missed mid-run load spikes (10.47->31.03->10.87 and 10.80->37.12->11.68).
   - `scripts/lib/test-affected-derive-cache.sh › _adc_init()`: per-worktree `.soleur/` cache is 100% cold in every ephemeral `$SCRATCH` worktree (measured 102/879 registrations in ~140 s under load 36/16).
   - `scripts/test-affected-kb-consumers.test.sh › trap cleanup EXIT INT TERM HUP`: deletes `$TESTROOT` without exiting on `SIGTERM` (reproduced empirically: `CONTINUED_AFTER_TERM` printed after `CLEANED`).
   - `scripts/test-all.sh` (`if (( _ENUMERATE == 1 )); then` above `_ENUM_TOP_PID=$$`): `_ENUM_WD_PID` deadline watchdog is armed only for `_ENUMERATE == 1`, leaving `_PRINT_SELECTION == 1` unprotected under masked `SIGTERM` / bare `timeout`.

## Proposed Solution

### 1. Window-Peak Overload Sampling (`scripts/pre-push-ratchet-lane.sh`)

Per CTO ruling T2, replace single-sample `timeout_load()` with a lightweight per-member load-sampling window defined **above `cleanup()`** (which is also above `pipe_guard_reason()` and `# __MERGE_BLOCK_BEGIN__`, eliminating early-abort `command not found` crashes, keeping Arm 26 L27's `LANE_NG == 6` grep-count scan untouched, and preserving Arm 3's reorder splice):

- **New documented test seam (`TEST SEAMS` header in `scripts/pre-push-ratchet-lane.sh`):** `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL` (positive ASCII integer seconds, default `5`; validated with `[[ "${PREPUSH_LANE_LOAD_SAMPLE_INTERVAL:-}" =~ ^[0123456789]{1,6}$ ]] && (( 10#$PREPUSH_LANE_LOAD_SAMPLE_INTERVAL > 0 ))` so `0`, `-1`, `08`, empty, non-digits, and UTF-8 fullwidth digits fall back safely to `5`).
- **Helpers defined above `cleanup()`:**
  - Globals: `LOAD_PEAK_FILE=""`, `LOAD_SAMPLER_PID=""`, `TL_FIELD=""`, `TL_OVER=0`.
  - Move `lane_load1()` and `lane_cores()` above `cleanup()` unchanged.
  - `stop_load_sampler()`:
    1. If `[[ -n "${LOAD_SAMPLER_PID:-}" ]]`: sends `kill -TERM "$LOAD_SAMPLER_PID" 2>/dev/null || true`.
    2. Polls up to 10×0.1 s (`kill -0 "$LOAD_SAMPLER_PID" 2>/dev/null && [[ "$(ps -o stat= -p "$LOAD_SAMPLER_PID" 2>/dev/null)" != Z* ]]`).
    3. Before escalating to `SIGKILL`, snapshots direct children `_sp_kids="$(pgrep -P "$LOAD_SAMPLER_PID" 2>/dev/null || true)"`, sends `kill -KILL` to both `$_sp_kids` and `$LOAD_SAMPLER_PID`, runs `wait "$LOAD_SAMPLER_PID" 2>/dev/null || true`, resets `LOAD_SAMPLER_PID=""`, and returns `0`.
  - `start_load_sampler()`:
    1. Calls `stop_load_sampler` first (re-entry safe).
    2. Sets `LOAD_PEAK_FILE="$PARENT/member-load-peak.txt"` and calls `assert_fixture_dir "$LOAD_PEAK_FILE"` (guarding the chain's END variable for `fixture-dir-operand-assert.test.sh`).
    3. **Truncates** (`>`) `$LOAD_PEAK_FILE` with the initial `lane_load1()` sample (`printf '%s\n' "$(lane_load1)" > "$LOAD_PEAK_FILE"`), ensuring member N never inherits member N-1's peak and fast-killed members always have a start sample.
    4. Captures `local _lane_pid=$$` and wall cap `local _sp_cap=$(( SECONDS + LANE_BUDGET + 60 ))`, resolves validated `interval`, and spawns a background subshell with `</dev/null >/dev/null 2>&1`:
       - Runs with `set +e`, initializes `_sp_sleep=""` BEFORE installing `trap '[[ -n "$_sp_sleep" ]] && kill -TERM "$_sp_sleep" 2>/dev/null; exit 0' TERM` and `trap '' PIPE`.
       - Outer loop checks parent liveness + file existence + wall ceiling: `while kill -0 "$_lane_pid" 2>/dev/null && [[ "$(ps -o stat= -p "$_lane_pid" 2>/dev/null)" != Z* ]] && [[ -f "$LOAD_PEAK_FILE" ]] && (( SECONDS < _sp_cap )); do`.
       - Sleeps in 1 s ticks up to `interval` (`_t=0; while (( _t < interval )); do sleep 1 & _sp_sleep=$!; wait "$_sp_sleep" 2>/dev/null || true; _t=$(( _t + 1 )); kill -0 "$_lane_pid" 2>/dev/null || exit 0; done`) — prevents long-lived orphaned `sleep` children under masked `SIGTERM` and catches parent death within 1 s.
       - Reads `lane_load1()` and appends to `$LOAD_PEAK_FILE` only while `[[ -f "$LOAD_PEAK_FILE" ]]` (`>> "$LOAD_PEAK_FILE" 2>/dev/null || exit 0`).
    5. Records `LOAD_SAMPLER_PID=$!`.
  - `timeout_load()`:
    1. Calls `stop_load_sampler` (idempotent if already stopped after member exit).
    2. Reads one final `lane_load1()` sample at kill time (`l="$(lane_load1)"`), reads `c="$(lane_cores)"`, and computes the numeric peak across `$LOAD_PEAK_FILE` plus `$l` in ONE `LC_ALL=C awk` pass that **preserves the exact raw decimal string** (`$1 ~ /^[0-9]+(\.[0-9]+)?$/ { v = $1 + 0; if (!seen || v > max_v) { max_v = v; max_s = $1; seen = 1 } } END { print (seen ? max_s : "unknown") }`) — keeping `32.00` as `32.00`, never `32`, so Arm 27 and Arm 30 row 8 exact two-decimal regexes stay green.
    3. Compares `peak > cores` numerically via `LC_ALL=C awk` (`TL_OVER=1` iff both valid numeric and `peak + 0 > cores + 0`, else `0`).
    4. Sets `TL_FIELD="load=$peak/$c overloaded=$( (( TL_OVER == 1 )) && echo yes || echo no)"` — byte-identical 7-field receipt shape (`ready-run-wait.md` `members()` and Arm 27 / Arm 30 row 8 stay 100% compatible).
  - `cleanup()` calls `stop_load_sampler` before `rm -rf "$PARENT"`.
- **Dispatch sites (both loops inside `# __DISPATCH_BLOCK_BEGIN__..# __DISPATCH_BLOCK_END__`):**
  - Fast/conditional loop and branch-tier loop both call `start_load_sampler` immediately before `run_bounded`, call `stop_load_sampler` immediately after `run_bounded` (for every verdict, PASS/RED/TIMEOUT), and call `timeout_load` when `mv == TIMEOUT`.
- **Arm 27 test updates (`scripts/pre-push-ratchet-lane.test.sh`):**
  - Update **U8**: have `a-to.sh` lower `$LOADF` from `32.00` to `2.00` before `a` exits (so `a` observes peak `32.00` -> `overloaded=yes` while `b` runs entirely at `2.00` -> `overloaded=no`, preserving the "one overloaded + one non-overloaded -> RED" invariant).
  - Add Arm 27 rows (**U12a**, **U12b**, **U12c**, **U12d**, plus branch-tier mid-run spike **U12e**):
    - **U12a (mid-run spike caught):** `LOADF` starts `1.00`, stub raises `LOADF` to `32.00`, holds `sleep 3` (`PREPUSH_LANE_LOAD_SAMPLE_INTERVAL=1` — 3x scheduling margin), lowers to `2.00` before exit -> asserts `load=32.00/16 overloaded=yes` and `verdict=UNMEASURED` (`rc=3`).
    - **U12b (start-spike caught on fast kill):** `LOADF` starts `32.00`, stub immediately lowers to `2.00` -> asserts `load=32.00/16 overloaded=yes` (`rc=3`).
    - **U12c (clean low window stays RED):** `LOADF` steps `1.00 -> 14.00 -> 2.00` (`<= 16`) -> asserts `load=14.00/16 overloaded=no` and `verdict=RED` (`rc=1`).
    - **U12d (sampler cleanup / no orphan, concurrent-session safe):** run a fast PASS member with PID-unique interval token `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL=$(( 30000 + $$ ))` -> lane exits in `< 10 s` (proving immediate disarm), no sampler subshell for this lane PID survives, and no `member-load-peak.txt` remains after scratch cleanup.
    - **U12e (branch-tier loop wired):** branch-tier TIMEOUT member experiencing `1.00 -> 32.00 -> 2.00` scores `load=32.00/16 overloaded=yes` -> `verdict=UNMEASURED` (`rc=3`).
  - Raise `MIN_ASSERTED` in lockstep with the exact count of added `ASSERTED` increments.

### 2. Shared Tree-Keyed Selection Cache (`scripts/lib/test-selection-cache.sh` + `scripts/test-all.sh`)

Per CTO ruling T3, add a dedicated, Bash 3.2-compatible, advisory-only library `scripts/lib/test-selection-cache.sh` sourced opportunistically by `scripts/test-all.sh` (with `unset -f _sc_try_serve _sc_store 2>/dev/null || true` right before `source "$_SC_LIB" || true` so an exported shell function cannot fake lib presence):

- **Eligibility guard (strict, fail-closed to plain derive):**
  The cache is consulted ONLY when ALL of the following hold:
  1. `(( _PRINT_SELECTION == 1 && _PRINT_PATHS_REQ == 1 ))` (never bare `--print-selection` without `--paths`, never executing `--affected` runs).
  2. `[[ "${TEST_GROUP:-all}" == "all" ]]` and `(( _PRINT_AFFECTED == 0 ))` and `(( _FULL_GATE == 0 ))`.
  3. `[[ "${_AFF_SCOPE:-branch}" == "branch" ]]` (prevents `AFFECTED_SCOPE` / `AFFECTED_RUNNER_IN_SCOPE` stdout divergence under `staged`).
  4. `[[ -z "${CI:-}" && -z "${VITEST_SHARD:-}" && "${SOLEUR_INCIDENT_SKIP:-0}" != "1" ]]` (eliminates `CI` / `GITHUB_EVENT_NAME` / `VITEST_SHARD` / `SOLEUR_INCIDENT_SKIP` cross-environment cache poisoning).
  5. `[[ "${SOLEUR_SELECTION_CACHE:-1}" != "0" && "${SOLEUR_AFFECTED_DERIVE_CACHE:-1}" != "0" ]]`.
  6. `[[ -z "${_aff_fallback:-}" ]]` (never caches or serves degraded/fallback runs).
  7. `git rev-parse --show-toplevel` succeeds, `[[ "$PWD" -ef "$_r" ]]`, AND (when `SOLEUR_SELECTION_CACHE_DIR` is unset) canonical runner & lib identity hold: `[[ "$_SC_RUNNER" -ef "$_r/scripts/test-all.sh" && "${BASH_SOURCE[0]}" -ef "$_r/scripts/lib/test-selection-cache.sh" ]]` (prevents trimmed/out-of-tree sandbox copies from reading or poisoning the shared repo cache).
  8. Working tree is **clean**: `_sc_git status --porcelain --untracked-files=normal --ignore-submodules=none` exits 0 with empty output (scrubbing all 11 `GIT_*` location/config vars including `GIT_COMMON_DIR`, `GIT_OBJECT_DIRECTORY`, `GIT_ALTERNATE_OBJECT_DIRECTORIES`). Any tracked edit, staged edit, dirty submodule, or untracked file bypasses the cache (`SELECTION_CACHE state=on result=skip reason=dirty-tree` on stderr) and falls through to normal derivation + per-record `_ADC` cache.
- **Cache directory:**
  - Default: `$(_sc_git rev-parse --path-format=absolute --git-common-dir)/soleur-cache/selection/$_SC_SCHEMA` (`_SC_SCHEMA="v1"`), with fallback `(cd "$(_sc_git rev-parse --git-common-dir)" && pwd -P)` if git < 2.31 lacks `--path-format=absolute`; validates result is non-empty and starts with `/`.
  - Test override: `SOLEUR_SELECTION_CACHE_DIR` (uses `"$SOLEUR_SELECTION_CACHE_DIR/$_SC_SCHEMA"`).
  - Why `--git-common-dir`: shared automatically across the main checkout, all linked worktrees, and `pre-push-ratchet-lane.sh`'s ephemeral `$SCRATCH` worktrees; AND lives inside `.git/`, so `git status --porcelain --ignored` in `scripts/audit-suite-reads.sh` and `scripts/lib/repo-write-boundary.sh` never see it.
  - Ownership & symlink safety: check `! -L` on every created path component (`soleur-cache`, `selection`, `v1`); `chmod 700` only the created levels (`soleur-cache`, `selection`, `v1` for default; only override dir and `v1` when `SOLEUR_SELECTION_CACHE_DIR` is set); verify `[[ -d "$_SC_DIR" && ! -L "$_SC_DIR" && -O "$_SC_DIR" ]]`; hoist with `_SC_DIRREADY=1`.
- **Cache key (`_sc_key`):**
  Computed via `_sc_git hash-object --stdin` over structured fields (all other axes already invariant by eligibility):
  - `schema=$_SC_SCHEMA`
  - `tree=<_sc_git rev-parse --verify HEAD^{tree}>` (validated `^[0-9a-f]{40,}$` — handles unborn HEAD cleanly and is SHA-256 safe; identical across every `$SCRATCH` merge of the same `(branch, origin/main)` pair even though commit timestamps differ)
  - `paths=<length>:<_PRINT_PATHS>` (refuse caching if `_PRINT_PATHS` contains `$'\t'` or `$'\n'`)
  - `envfp=<same BASH_VERSION|LC_*|LANG|$-|shopt|IFS fingerprint as _ADC_ENVFP>`
  - Output bound-checked via portable `case` to hex digits (`>= 40` chars) before using as filename `<key>.sel`.
- **On-disk record format (`<key>.sel`, zero `mktemp` — atomic dot-prefixed temp write `$_SC_DIR/.$_key.tmp.$$` -> `chmod 600` -> `mv`):**

  ```text
  schema<TAB>v1
  tree<TAB><40+-hex tree oid>
  paths<TAB><_PRINT_PATHS>
  ---BODY---
  AFFECTED_SELECTED<TAB><label><TAB><0|1><TAB><class><TAB><edges>
  ...
  AFFECTED_SUMMARY selected=<n> of=<m> always_on=<a> edge=<e> fallback=none
  ---END-BODY---
  sum<TAB><cksum of everything before sum line>
  end
  ```

- **Read/validate path (`_sc_try_serve` / `_sc_lookup`):**
  1. Checks `[[ -f "$_rec" && ! -L "$_rec" && -O "$_rec" ]]`.
  2. Strict single-section state machine: `header` (`schema`, `tree`, `paths` must match current values exactly) -> `---BODY---` (once) -> body lines matching ONLY `AFFECTED_SELECTED<TAB>*` followed by exactly one final `AFFECTED_SUMMARY * fallback=none` line (never empty, never fallback, never `sum<TAB>` inside body) -> `---END-BODY---` (once) -> `sum<TAB>*` (once) -> `end` (once) -> EOF (zero non-empty trailing lines).
  3. Recomputes POSIX `cksum` over every line before `sum<TAB>` (`awk 'index($0, "sum\t") == 1 {exit} {print}' "$_rec" | cksum`) and requires exact equality with stored `sum`.
  4. On valid hit: prints ONLY the lines strictly between `---BODY---` and `---END-BODY---` to **stdout** (byte-identical to uncached `--print-selection`), emits `SELECTION_CACHE<TAB>state=on<TAB>result=hit<TAB>key=<first-12-hex><TAB>tree=<tree>` to **stderr**, and returns 0.
  5. On miss/corrupt/mismatch: emits nothing to stdout, returns 1 so `scripts/test-all.sh` executes the normal `--print-selection` pre-pass.
- **Write path (`_sc_store`):**
  - Invoked from `scripts/test-all.sh` after the clean, non-fallback, `_aff_ready == 1` `--print-selection --paths=<P>` pass finishes formatting its rows — writes directly from the in-memory `_aff_*` arrays (`_aff_label`, `_aff_sel`, `_aff_cls`, `_aff_edges`, `_aff_selected`, `_aff_cmd_records`, `_aff_n_always`, `_aff_n_edge`) into `$_SC_DIR/.$_key.tmp.$$` (zero `mktemp` calls, avoiding `lint-trap-tempfile-ownership.py` Rule (c), and zero O(N^2) string `+=` accumulation).
  - **Closes mid-flight TOCTOU:** re-verifies clean tree + unchanged `HEAD^{tree}` right before `mv "$_tmp" "$_rec"` (discards `$_tmp` if tree moved during the 80 s derivation).
  - Refuses empty `_sum` and removes `$_tmp` on any write/cksum/mv failure.
  - Runs bounded once-per-process prune (`_SC_PRUNED=1`, `[[ "${_SC_DIR##*/}" == "$_SC_SCHEMA" ]]`): `find "$_SC_DIR" -maxdepth 1 -type f \( -name '*.sel' -mtime +7 -o -name '.*.tmp.*' -mtime +0 \) -delete 2>/dev/null || true`.
  - Emits `SELECTION_CACHE<TAB>state=on<TAB>result=miss<TAB>stored=1|0<TAB>key=<first-12-hex><TAB>tree=<tree>` to **stderr** (never stdout!).
- **Placement inside `scripts/test-all.sh`:**
  - Place `_sc_try_serve` inside the affected pre-pass `else` branch right BEFORE spawning the nested `--enumerate-commands` child (strictly AFTER `SOLEUR_TEST_FORCE_ALL`, `_AFF_LIB_OK`, `_diff_detect_ok`, `runner-changed`, and `${#ALWAYS_ON_SUITES[@]} < _MIN_ALWAYS_ON_DECLARED` checks!). On hit, set `_sc_hit=1` and skip the `--enumerate-commands` + derive loop, letting execution fall through cleanly to the single existing `if (( _PRINT_SELECTION == 1 )); then exit 0; fi` exit site (while emitting the cached body there).
  - Document `SOLEUR_SELECTION_CACHE=0` and `SOLEUR_SELECTION_CACHE_DIR` in `scripts/test-all.sh --help` beside `SOLEUR_AFFECTED_DERIVE_CACHE=0`.
- **Primary consumer observability (`scripts/test-affected-kb-consumers.test.sh`):**
  - Capture `--print-selection` stderr into `"$TESTROOT/rows.err"` instead of `2>/dev/null`; extract `SELECTION_CACHE` `result=` token (if present) into Row 1's `[ok]`/`[FAIL]` line (`cache=hit|miss|skip`), and include the first 3 lines of `rows.err` on Row 1 failure so retained ratchet-lane logs make cache hits/misses directly observable.
- **ADR-242 Decision 16 benchmark protection (`scripts/affected-prepass-bench.sh`):**
  - Pass `SOLEUR_SELECTION_CACHE=0` in `run_timed` so repeat bench runs over linked worktrees still measure real derive CPU time.
- **Lockstep updates:**
  - `scripts/test-all-parallel-contention.test.sh` (C5): add `"test-selection-cache.sh=$REPO_ROOT/scripts/lib/test-selection-cache.sh"` to `C5_LIVE_ARGS`, add `"test-selection-cache.sh"` to `zero_name`, bump `EXPECTED_FILES` from `15` to `16`, and update the C5 pass message (`15` -> `16`).
  - `scripts/lib/test-affected-paths.sh`: add `"scripts/lib/test-selection-cache.sh"` to `AFFECTED_SCRIPTS_TEST_ALL_PARALLEL_CONTENTION_PATHS` and `AFFECTED_SCRIPTS_WORKFLOW_CONSUMER_SUITES_PATHS`, and add `AFFECTED_SCRIPTS_LIB_TEST_SELECTION_CACHE_TEST_SH_PATHS` covering `scripts/lib/test-selection-cache.test.sh`, `scripts/lib/test-selection-cache.sh`, `scripts/test-all.sh`, `scripts/test-affected-kb-consumers.test.sh`, and `scripts/lib/test-affected-paths.sh`.
  - `scripts/test-all-affected.test.sh`: add `-u SOLEUR_SELECTION_CACHE -u SOLEUR_SELECTION_CACHE_DIR` to `ENV_SCRUB`.
  - Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` to register `scripts/lib/test-selection-cache.test.sh` in `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`.
  - Zero grandfathered exemptions in `fixture-relative-assert.baseline.txt` / `fixture-dir-operand-assert.test.sh` for the two new files (`scripts/lib/test-selection-cache.sh` and `scripts/lib/test-selection-cache.test.sh`).

### 3. Signal-Exit Hygiene (`scripts/test-affected-kb-consumers.test.sh`)

Per CTO ruling T4 and Comment 2 (2026-12-20):

- Directly below `assert_fixture_dir "$TESTROOT"` (KEEP `assert_fixture_dir "$TESTROOT"` untouched!), replace `trap cleanup EXIT INT TERM HUP` with:

  ```bash
  cleanup() { rm -rf "$TESTROOT"; }
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap cleanup EXIT
  ```

- Empirically verified via 10-line repro: on `SIGTERM`, bash invokes `exit 143` -> fires `EXIT` trap (`cleanup` runs ONCE) -> exits immediately with zero continuation (eliminating the 29 cascading `No such file or directory` failures).
- Verified compatible with `lint-trap-tempfile-ownership.py` (`TRAP_EXIT` still sees `trap cleanup EXIT` owning `TESTROOT`).

### 4. `--print-selection` Watchdog (`scripts/test-all.sh`)

Per CTO ruling T4:

1. **Hoist `_enum_wd_disarm()` and `_wd_descendants()`** from the pre-lock section to right above `_provisional_scratch_exit()`:
   - Clear `_ENUM_WD_PID=""` after `wait` and end `_enum_wd_disarm()` with `return 0` so double-calls (explicit enumerate disarm + `EXIT` trap) cannot signal a recycled PID.
   - Before escalating to `kill -KILL "$_ENUM_WD_PID"` in `_enum_wd_disarm()`, kill direct children (`for _wd_kid in $(pgrep -P "$_ENUM_WD_PID" 2>/dev/null || true); do kill -KILL "$_wd_kid" 2>/dev/null || true; done` — reuses `_wd_kid`, already in C5 `SIGNAL_ALLOW`!).
2. **Call `_enum_wd_disarm` inside `_provisional_scratch_exit()`**:

   ```bash
   _provisional_scratch_exit() { _soleur_scratch_cleanup || true; _enum_wd_disarm; }
   trap _provisional_scratch_exit EXIT
   ```

   - Keeps `trap _provisional_scratch_exit EXIT` unchanged (NO inline `_enum_wd_disarm` on the `trap` line!) so `scripts/test-all-orphan-log-retention.test.sh`'s `grep -n '^trap .*_enum_wd_disarm.*EXIT$' | head -1` continues to match the full EXIT trap.
3. **Widen the watchdog arm guard** above `_ENUM_TOP_PID=$$` from `if (( _ENUMERATE == 1 )); then` to `if (( _ENUMERATE == 1 || _PRINT_SELECTION == 1 )); then`:
   - Keeps the two-space indented `_ENUM_TOP_PID=$$` assignment as a unique splice line (`scripts/test-all-affected.test.sh`).
   - Redirects `sleep 1 >/dev/null 2>&1 & _wd_sleep=$!` and `sleep 5 >/dev/null 2>&1 & _wd_sleep=$!` inside the watchdog subshell so an orphaned `sleep` can never hold stdout open (while keeping the watchdog's own `printf` to stdout/stderr intact for deadline errors).
   - Uses hoisted `_wd_descendants "$_wd_self" "$_ENUM_TOP_PID"` at fire time so 2-hop `--print-selection` children (`parent -> subshell -> git/awk`) are reaped transitively on `TERM` and `KILL`.
   - Reuses `_ENUM_TOP_PID`, `_ENUM_WD_PID`, `_wd_sleep`, `_wd_kid` (zero C5 allowlist changes needed).

### Research Insights (Design Synthesis)

**Best Practices Applied:**

- Atomic writes use dot-prefixed tempfiles (`.<key>.tmp.$$`) + `chmod 600` + same-dir `mv` with pre-commit clean-tree TOCTOU verification and strict single-section framing on read.
- All cache telemetry goes to `stderr` (`SELECTION_CACHE state=... result=... key=... tree=...`), keeping `--print-selection` `stdout` byte-identical across cold/warm runs.
- Background subshells (both load sampler and watchdog) enforce parent-liveness (`kill -0 && stat != Z*`), close or isolate `sleep` FDs, and reap direct children before `SIGKILL` escalation.

**Edge Cases Resolved:**

- `awk` numeric max preserves raw decimal tokens (`32.00`), never numeric-formatted `32`.
- `CI`, `GITHUB_EVENT_NAME`, `VITEST_SHARD`, `SOLEUR_INCIDENT_SKIP`, `--affected-scope=staged`, and out-of-tree sandbox runners all fail closed to uncached derivation.
- Unborn HEAD (`0` commits), git < 2.31 (`--path-format=absolute` absent), dirty submodules (`--ignore-submodules=none`), and non-ASCII digits in `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL` all degrade safely under `set -euo pipefail`.

## Technical Approach

### Implementation Phases

#### Phase 1: Signal-exit fix in `scripts/test-affected-kb-consumers.test.sh` & `--print-selection` watchdog in `scripts/test-all.sh`

- In `scripts/test-affected-kb-consumers.test.sh` (directly below `assert_fixture_dir "$TESTROOT"`, keeping that line untouched), replace `trap cleanup EXIT INT TERM HUP` with explicit `HUP`/`INT`/`TERM` exit traps (`129`/`130`/`143`) + `trap cleanup EXIT`, and capture `--print-selection` stderr to `"$TESTROOT/rows.err"` to surface `SELECTION_CACHE` in Row 1 output.
- In `scripts/test-all.sh`, hoist `_enum_wd_disarm()` (with `_ENUM_WD_PID=""` reset + `_wd_kid` child kill on `SIGKILL` escalation) and `_wd_descendants()` above `_provisional_scratch_exit()`, invoke `_enum_wd_disarm` inside `_provisional_scratch_exit()`, redirect watchdog `sleep` FDs to `/dev/null`, and widen the watchdog arm guard to `if (( _ENUMERATE == 1 || _PRINT_SELECTION == 1 )); then`.
- Verify `scripts/test-all-orphan-log-retention.test.sh`, `scripts/test-all-parallel-contention.test.sh` (C5), and `scripts/test-all-weight-drift.test.sh`.

#### Phase 2: Window-peak overload sampling in `scripts/pre-push-ratchet-lane.sh` & Arm 27 tests

- Document `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL` in `scripts/pre-push-ratchet-lane.sh`'s `TEST SEAMS` header.
- Move `lane_load1()`/`lane_cores()` and define `start_load_sampler()`, `stop_load_sampler()`, and updated `timeout_load()` **above `cleanup()`** (and above `pipe_guard_reason()` / `# __MERGE_BLOCK_BEGIN__`).
- Wire `stop_load_sampler` into `cleanup()` and wire `start_load_sampler` / `stop_load_sampler` around `run_bounded` in both dispatch loops.
- Update `scripts/pre-push-ratchet-lane.test.sh`: update Arm 27 U8 fixture (`a-to.sh` lowers `$LOADF` before `b` starts), add Arm 27 rows U12a–U12e (mid-run spike, start-spike, low-window RED, PID-unique sampler cleanup, branch-tier mid-run spike), and bump `MIN_ASSERTED` in lockstep.
- Run `bash scripts/pre-push-ratchet-lane.test.sh` and `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh`.

#### Phase 3: Shared tree-keyed selection cache (`scripts/lib/test-selection-cache.sh` + `scripts/test-all.sh` + `scripts/lib/test-selection-cache.test.sh` + lockstep updates)

- Create `scripts/lib/test-selection-cache.sh` (Bash 3.2-safe, zero `mktemp`, advisory-only, `--git-common-dir` default with `< 2.31` fallback, `SOLEUR_SELECTION_CACHE_DIR` seam, kill-switches `SOLEUR_SELECTION_CACHE=0` / `SOLEUR_AFFECTED_DERIVE_CACHE=0`, strict eligibility including `CI`/`VITEST_SHARD`/`SOLEUR_INCIDENT_SKIP`/`branch`-only/canonical-runner `-ef`/clean-tree `--ignore-submodules=none`, `HEAD^{tree}` + `paths` + `envfp` key, dot-prefixed atomic temp write from `_aff_*` arrays, pre-commit TOCTOU re-check, `chmod 700/600`, per-component `! -L` + `-O` checks, strict single-section framing + `cksum` + `end` validation, `-maxdepth 1` 7-day prune, stderr-only `SELECTION_CACHE` telemetry).
- Wire `unset -f _sc_try_serve _sc_store 2>/dev/null || true` + opportunistic `source "$_SC_LIB" || true` + `_sc_try_serve` / `_sc_store` into `scripts/test-all.sh` (and document `SOLEUR_SELECTION_CACHE` in `--help`) without touching `scripts/lib/test-affected-derive-cache.sh` or any pinned sandbox anchor.
- Pass `SOLEUR_SELECTION_CACHE=0` in `scripts/affected-prepass-bench.sh › run_timed()` to preserve ADR-242 Decision 16's derive-CPU benchmark invariant.
- Create `scripts/lib/test-selection-cache.test.sh` (with canonical `assert_fixture_dir()` and AP-023 call-site `cases` + `MIN_CASES` floor) covering all Guard 2 and Guard 3 rows.
- Update lockstep files: `scripts/test-all-parallel-contention.test.sh` (C5 `EXPECTED_FILES=16`, `C5_LIVE_ARGS`, `zero_name`, pass message), `scripts/lib/test-affected-paths.sh` (`AFFECTED_SCRIPTS_TEST_ALL_PARALLEL_CONTENTION_PATHS`, `AFFECTED_SCRIPTS_WORKFLOW_CONSUMER_SUITES_PATHS`, `AFFECTED_SCRIPTS_LIB_TEST_SELECTION_CACHE_TEST_SH_PATHS`), `scripts/test-all-affected.test.sh` (`ENV_SCRUB`), and run `python3 scripts/regenerate-shard-manifest.py --incremental --write` for `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`.

#### Phase 4: ADR-242 Amendment & End-to-End Verification

- Append `## Amendment — 2026-12-21 (#14437)` (and its frontmatter `amended_by:` bullet) to `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`.
- Run all targeted suites, static lints, and `pre-push-ratchet-lane.sh`.

## Files to Create

- `scripts/lib/test-selection-cache.sh` — Bash 3.2-safe, advisory-only whole-selection snapshot cache for clean-tree `--print-selection --paths=<P>` runs, shared under `<git-common-dir>/soleur-cache/selection/v1/`.
- `scripts/lib/test-selection-cache.test.sh` — Guard Contract & mutation battery covering Guard 2 (tree-keyed selection cache across worktrees, invalidation, integrity, dirty/CI/staged/runner bypass) and Guard 3 (`--print-selection` watchdog under masked `SIGTERM` + `test-affected-kb-consumers.test.sh` signal-exit hygiene).

## Files to Edit

- `scripts/pre-push-ratchet-lane.sh` — move `lane_load1()`/`lane_cores()` and add `start_load_sampler()`, `stop_load_sampler()`, updated `timeout_load()`, `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL` above `cleanup()`; wire into `cleanup()` and both dispatch loops.
- `scripts/pre-push-ratchet-lane.test.sh` — update Arm 27 U8 fixture for window-peak semantics, add Arm 27 rows U12a–U12e (Guard 1 coverage), bump `MIN_ASSERTED`.
- `scripts/test-affected-kb-consumers.test.sh` — replace `trap cleanup EXIT INT TERM HUP` with explicit signal-exiting traps (`129`/`130`/`143`) + `trap cleanup EXIT` (preserving `assert_fixture_dir "$TESTROOT"`), and capture/surface `SELECTION_CACHE` stderr in Row 1.
- `scripts/test-all.sh` — hoist `_enum_wd_disarm()` and `_wd_descendants()` above `_provisional_scratch_exit()`, invoke `_enum_wd_disarm` inside `_provisional_scratch_exit()`, redirect watchdog `sleep` FDs, widen watchdog arm guard to `_ENUMERATE == 1 || _PRINT_SELECTION == 1`, opportunistically source `scripts/lib/test-selection-cache.sh`, wire `_sc_try_serve` / `_sc_store`, and document `SOLEUR_SELECTION_CACHE` in `--help`.
- `scripts/affected-prepass-bench.sh` — set `SOLEUR_SELECTION_CACHE=0` in `run_timed()` so ADR-242 Decision 16 derive-CPU benchmarks remain uncached.
- `scripts/test-all-parallel-contention.test.sh` — add `test-selection-cache.sh` to C5 `C5_LIVE_ARGS` and `zero_name`, bump `EXPECTED_FILES` from `15` to `16`, update pass string.
- `scripts/lib/test-affected-paths.sh` — add `scripts/lib/test-selection-cache.sh` to `AFFECTED_SCRIPTS_TEST_ALL_PARALLEL_CONTENTION_PATHS` and `AFFECTED_SCRIPTS_WORKFLOW_CONSUMER_SUITES_PATHS`, and add `AFFECTED_SCRIPTS_LIB_TEST_SELECTION_CACHE_TEST_SH_PATHS`.
- `scripts/test-all-affected.test.sh` — add `-u SOLEUR_SELECTION_CACHE -u SOLEUR_SELECTION_CACHE_DIR` to `ENV_SCRUB`.
- `scripts/suite-shard-legs.tsv` — generated via `python3 scripts/regenerate-shard-manifest.py --incremental --write` for `scripts/lib/test-selection-cache.test.sh`.
- `scripts/suite-durations.tsv` — generated via `python3 scripts/regenerate-shard-manifest.py --incremental --write` (floor row for `scripts/lib/test-selection-cache.test.sh`).
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md` — add `## Amendment — 2026-12-21 (#14437)` + `amended_by:` entry.

## Risks & Mitigations

### Precedent-Diff Matrix (Phase 4.4)

| Pattern | Repo Precedent | This Plan's Shape | Hardening Applied |
|---|---|---|---|
| Atomic cache record + `cksum` + `end` + `0700`/`0600` | `scripts/lib/test-affected-derive-cache.sh` (`_adc_git`, `_adc_init`, `_adc_lookup`, `_adc_store`) | `scripts/lib/test-selection-cache.sh` (`_sc_git`, `_sc_init`, `_sc_lookup`, `_sc_store`) | Scrubs 11 `GIT_*` vars (adding `GIT_COMMON_DIR`); checks `! -L` on every created component + `-O` on dir & file; enforces strict single-section framing; re-verifies clean tree + unchanged `HEAD^{tree}` before `mv` to close mid-flight TOCTOU; zero `mktemp`. |
| Background sleep/watchdog + masked-`SIGTERM` disarm | `scripts/test-all.sh` (`_ENUM_WD_PID`, `_enum_wd_disarm`, `_wd_descendants`) & `scripts/lib/test-contention.sh` (`_tc_wait_heartbeat`) | `start_load_sampler` / `stop_load_sampler` (`pre-push-ratchet-lane.sh`) + hoisted `_enum_wd_disarm` (`test-all.sh`) | Defined above `cleanup()`; parent-liveness (`kill -0 && stat != Z*`) + wall cap prevent `SIGKILL`/OOM eternal orphans; 1 s ticks + `pgrep -P` child reap prevent masked-`SIGTERM` `sleep` orphans; `_ENUM_WD_PID=""` reset prevents double-signaling recycled PIDs; watchdog `sleep` FDs redirected to `/dev/null`. |

### Residual Risks

- **First run on a brand-new `HEAD^{tree}`:** Still pays one cold derivation before retries, sibling worktrees on the same merged tree, or future shards hit the selection cache (accepted per CTO ruling T3 dissent).
- **Short 15–30 s CPU bursts smoothed by 1-minute EMA `load1`:** Remains below `cores` unless sustained; revisit with a `PREPUSH_LANE_PSI_FILE` seam only if post-merge telemetry shows recurrence (CTO ruling T2 dissent).
- **PR #14350 `argv-bearer-sweep` default-bounds pass:** Depends on sibling PR #14476 (#14462) landing slow-host `branch_bound` handling (CTO ruling T1 dissent).

## Open Code-Review Overlap

- `#14072` (`chore: workflow-consumer selector and lane ready flow, P3 residuals from the PR #13966 escalated review`) touches `scripts/pre-push-ratchet-lane.sh`: **Acknowledge** — tracks unrelated `workflow-consumers` selector / ready-flow P3 residuals outside #14437's overload-sampling scope; remains open.
- `#7942` (`Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate`) touches `scripts/test-all.sh`: **Acknowledge** — tracks unrelated `*.mutation.sh` test registration outside #14437's selection-cache/watchdog scope; remains open.

## Alternative Approaches Considered

| Alternative | Disposition | Rationale / Tracking |
|---|---|---|
| Rewrite `branch_bound()` in PR #14477 (raising `measured` rows to `COND_TIMEOUT` 900 s or 3x multiplier) | Descoped / handed to `#14462` (PR `#14476`) | Ruled by CTO agent, 2026-12-21 (T1): live sibling PR #14476 is the dedicated vehicle for slow-host `branch_bound` semantics; avoids direct conflict in `branch_bound()` and Arm 30 and preserves branch-only slowdown detection. Tracked in open issue `#14462`. |
| Use `/proc/pressure/cpu` PSI `some total` delta as primary or hybrid overload signal | Rejected (re-eval on telemetry) | Ruled by CTO agent, 2026-12-21 (T2): avoids uncalibrated PSI threshold, keeps exact 7-field receipt (`ready-run-wait.md`, Arm 27/30), degrades cleanly to `unknown` on macOS, and prevents live-host PSI leakage into Arm 27 fixtures. |
| Relocate/share `scripts/lib/test-affected-derive-cache.sh` into `--git-common-dir` | Rejected | Ruled by CTO agent, 2026-12-21 (T3): warm per-record validation still takes ~108 s (~2,600+ forks), risks cross-branch `.rec` thrashing, and breaks pinned `_ADC_DIR` / `chmod 700` anchors in `test-all-affected.test.sh` and `test-all-group-affected.test.sh`. |
| Fix `--print-selection` runaways only in callers (`timeout -k 10`) without arming `test-all.sh`'s watchdog | Rejected | Ruled by CTO agent, 2026-12-21 (T4): leaves ad-hoc `timeout 300 ... --print-selection` runs unprotected under inherited masked `SIGTERM`. |
| Fix `lane-tmp` teardown cascade / raise member bounds / split `test-affected-kb-consumers` | Out of scope (already tracked) | Explicitly excluded in #14437 body; tracked in open issue `#14170`. |

## User-Brand Impact

- **If this lands broken, the user experiences:** No end-user impact — `scripts/pre-push-ratchet-lane.sh`, `scripts/test-all.sh`, `scripts/lib/test-selection-cache.sh`, and `scripts/test-affected-kb-consumers.test.sh` are developer/CI-only local verification scripts that never run in the hosted web platform or customer plugin installs. A defect would manifest only as a false-RED or missed-cache slowdown on a contributor's local pre-push / ready ratchet lane.
- **If this leaks, the user's workflow is exposed via:** No user data, credentials, or production surface is touched or stored; the local selection cache stores only public-repo suite labels, selection bits, and repo-relative file paths under the developer's local `.git/soleur-cache/selection/v1/` (mode `0700`/`0600`).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Internal local test-harness and pre-push ratchet tooling only; zero user-facing UI, API, auth, credential, billing, or production infrastructure surface is modified (and CI's required `test` context remains the authoritative merge gate per ADR-183).

## Observability

```yaml
liveness_signal:
  what: "RATCHET_LANE member=... verdict=TIMEOUT ... load=<peak>/<cores> overloaded=yes|no on stdout and SELECTION_CACHE state=on|off result=hit|miss|skip on stderr (surfaced in test-affected-kb-consumers Row 1)"
  cadence: "per ratchet-lane run and per clean-tree test-all.sh --print-selection --paths=<P> invocation"
  alert_target: "local operator / ship ready-run-wait.md verdict block (exit 0 PASS, exit 1 RED, exit 2 ABORT, exit 3 UNMEASURED)"
  configured_in: "scripts/pre-push-ratchet-lane.sh (timeout_load, member_line), scripts/lib/test-selection-cache.sh (_sc_try_serve, _sc_store), and scripts/test-affected-kb-consumers.test.sh (Row 1)"

error_reporting:
  destination: "local stdout/stderr receipt stream plus retained member logs under $(git rev-parse --path-format=absolute --git-common-dir)/ratchet-lane/"
  fail_loud: "verdict=RED/ABORT/UNMEASURED exit codes (1/2/3), [selection-cache] stderr degrade notice on unreadable/corrupt cache, and ERROR: enumerate deadline exceeded on watchdog termination"

failure_modes:
  - mode: "mid-run CPU contention spike followed by kill-time load dip misclassified as branch-red"
    detection: "RATCHET_LANE member=<name> ... verdict=TIMEOUT ... load=<peak>/<cores> overloaded=yes|no compared against retained log and Arm 27 U12a-U12e"
    alert_route: "ready-run-wait.md step 3 verdict block (UNMEASURED -> retry ladder)"
  - mode: "corrupt, truncated, stale, or cross-env selection cache record serving wrong selection rows"
    detection: "strict framing + cksum + schema/tree/paths/end validation and CI/scope/runner eligibility checks reject record, log [selection-cache] degrade note to stderr, and fall back to fresh derivation"
    alert_route: "stderr diagnostic + scripts/lib/test-selection-cache.test.sh CI gate"
  - mode: "test-affected-kb-consumers continues running after SIGTERM deletion of $TESTROOT"
    detection: "signal-exit trap exits immediately with rc 143/130/129; no cascading [FAIL] lines after kill"
    alert_route: "retained ratchet-lane log + scripts/lib/test-selection-cache.test.sh signal-exit row"
  - mode: "--print-selection runaway surviving bare timeout under masked SIGTERM"
    detection: "_ENUM_WD_PID fires at SOLEUR_ENUM_DEADLINE_S, prints ERROR: enumerate deadline exceeded, and escalates TERM -> 5s -> SIGKILL over transitive descendants"
    alert_route: "stderr/stdout deadline error + non-zero exit + scripts/lib/test-selection-cache.test.sh watchdog row"

logs:
  where: "stdout/stderr of scripts/pre-push-ratchet-lane.sh and scripts/test-all.sh; retained non-PASS member logs in <git-common-dir>/ratchet-lane/<timestamp>-<member>.log"
  retention: "retained member logs persist in local .git/ratchet-lane/ until manually pruned; selection cache records prune automatically after 7 days (tmp orphans after 1 day)"

discoverability_test:
  command: bash scripts/pre-push-ratchet-lane.sh --print-members
  expected_output: test-affected-kb-consumers
```

## Encryption Posture

```yaml
at_rest:
  - store: "<git-common-dir>/soleur-cache/selection/v1/ (operator-local filesystem, shared across repo worktrees, gitignored by living under .git/)"
    mechanism: plaintext-exception
    evidence: "the writer in scripts/lib/test-selection-cache.sh — contents are public-repo suite labels, selection bits, classes, and anchored edge paths; no credential, no user data, no PII"
    defends_against: "nothing — there is nothing confidential to defend (content is purely derivable from the public tracked tree)"
    does_not_defend: "a local OS user with access to the repository .git directory can read cached selection rows — all already derivable from the public repository (0700 directory and 0600 file modes restrict other local users)"
    disclosed_as: not-publicly-claimed
    live_verification: "available — ls \"$(git rev-parse --path-format=absolute --git-common-dir)/soleur-cache/selection/v1/\" after a clean --print-selection --paths=README.md run"
in_transit: []
exception:
  justification: "the store is an operator-local disposable cache of public-repo selection rows keyed by git tree OID; plaintext is the correct posture and no confidential payload is written"
  tracking_issue: "#14437"
  reevaluate_when: "the cache ever stores content not deterministically derivable from the public git tree"
  expires_on: 2027-03-20
```

## Architecture Decision (ADR/C4)

### ADR

- **Amend `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`** (in-scope deliverable of Phase 4, not deferred): add `## Amendment — 2026-12-21 (#14437)` and its frontmatter `amended_by:` bullet recording:
  1. Window-peak `load1` overload sampling (`PREPUSH_LANE_LOAD_SAMPLE_INTERVAL`, default 5 s) replacing single post-kill sampling in `scripts/pre-push-ratchet-lane.sh`, preserving the 7-field `member_line` contract.
  2. Dedicated tree-keyed selection snapshot cache (`scripts/lib/test-selection-cache.sh`) under `<git-common-dir>/soleur-cache/selection/v1/` for clean-tree, `branch`-scope, non-CI `--print-selection --paths=<P>` runs, leaving per-record `test-affected-derive-cache.sh` unchanged (and `affected-prepass-bench.sh` setting `SOLEUR_SELECTION_CACHE=0` to preserve Decision 16).
  3. Extending `_ENUM_WD_PID` to `_PRINT_SELECTION == 1` (with `_enum_wd_disarm` and `_wd_descendants` hoisted and disarmed inside `_provisional_scratch_exit`) and explicit signal-exit traps in `scripts/test-affected-kb-consumers.test.sh`.
  4. CTO ruling T1 handing Comment 4's `branch_bound` slow-host adjustment exclusively to #14462 (PR #14476).

### C4 views

- **No C4 impact** — verified by reading all three model files (`knowledge-base/engineering/architecture/diagrams/spec.c4`, `views.c4`, and `model.c4`) and running `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS on 2026-12-21):
  - **(a) External human actors checked:** `founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser` — none added, removed, or given new access relationships.
  - **(b) External systems / vendors checked:** `github`, `anthropic`, `cloudflare`, `doppler`, `sentry`, `betterstack`, etc. — zero external systems added or touched (all work is local developer-host bash test tooling).
  - **(c) Containers / data stores checked:** `platform.plugin`, `platform.webapp`, `platform.infra.*` — local `.git/soleur-cache/selection/v1/` is a repo-local developer test cache analogous to `.soleur/cache/affected-derive/` (neither is a platform container or shipped customer-machine plugin write surface under `plugins/soleur/`).
  - **(d) Actor-surface access relationships checked:** unchanged.
  - **Embedded cardinalities checked:** `plugins/soleur/test/c4-count-parity.test.sh` passed 13/13 (zero workflows, cron monitors, Resend emitters, or domain agents changed).

### Sequencing

- The ADR-242 amendment lands in the same PR as the code changes (Phase 4) with `status: active` (no soak-gated rollout).

## Guard Contract

### Guard 1 — Window-peak overload classification (`scripts/pre-push-ratchet-lane.sh`)

**Property.** A ratchet-lane member killed at its timeout bound is classified `overloaded=yes` iff the peak `load1` observed across its execution window (start, periodic samples, and kill time) strictly exceeds the host core count, and `overloaded=no` otherwise, while preserving exact two-decimal `load=<peak>/<cores>` strings, the 7-field `member_line` format, and leaving zero orphan sampler processes.

**Assembly.** Every timed-out member flows through the single pair of dispatch loops inside `# __DISPATCH_BLOCK_BEGIN__..# __DISPATCH_BLOCK_END__` (fast/conditional loop and branch-tier loop) in `scripts/pre-push-ratchet-lane.sh`, calling the shared helpers `start_load_sampler()`, `stop_load_sampler()`, and `timeout_load()` defined above `cleanup()` (above `pipe_guard_reason()` and `# __MERGE_BLOCK_BEGIN__`), plus `cleanup()` on exit/signal.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Replace `timeout_load()` peak lookup with the old single kill-time `lane_load1()` read; run Arm 27 U12a (load `1.00 -> 32.00 -> 2.00` at kill) | RED (U12a gets `load=2.00/16 overloaded=no` and `verdict=RED` instead of `load=32.00/16 overloaded=yes` and `verdict=UNMEASURED`) |
| 2 | Drop the `start_load_sampler` call from the second dispatch loop (branch tier) while keeping it in the first loop (fast/conditional); run U12e (branch-tier mid-run spike) | RED (second loop misses the mid-run spike and reports `overloaded=no`) |
| 3 | Make `timeout_load()` always set `TL_OVER=1` unconditionally (vacuous-always-overloaded guard); run must-PASS non-canonical low-window row U12c (`1.00 -> 14.00 -> 2.00` vs 16 cores) and U8 | RED (U12c / U8 falsely classify uncontended timeout as `UNMEASURED` instead of `RED`) |
| 4 | Reorder `start_load_sampler` AFTER `run_bounded` (order/lifetime mutation — reads load only after the member finishes); run U12a/U12b (`32.00 -> 2.00`) | RED (misses start/mid-run spike observed inside the execution window) |
| 5 | Print `max_v` (`32`) instead of raw `max_s` (`32.00`) in `timeout_load()` `awk` | RED (Arm 27 / Arm 30 row 8 exact two-decimal `load=32\.00/16` pins fail) |
| 6 | Harness row: skip calling `a27_run` or delete the `ASSERTED=$((ASSERTED + 1))` increments in Arm 27 U12a–U12e | RED (`MIN_ASSERTED` floor check fails loudly) |

### Guard 2 — Shared tree-keyed selection cache soundness & integrity (`scripts/lib/test-selection-cache.sh`)

**Property.** `test-all.sh --print-selection --paths=<P>` serves a cached stdout stream from `<git-common-dir>/soleur-cache/selection/v1/` iff the working tree is clean (`--ignore-submodules=none`), the invocation is `branch`-scope / non-`CI` / non-`VITEST_SHARD` / non-`SOLEUR_INCIDENT_SKIP` on the canonical repo runner, the key `(schema, HEAD^{tree}, paths, envfp)` matches exactly, and the record passes strict single-section framing + `cksum` + `end` validation — producing stdout byte-identical to uncached derivation and degrading silently to fresh derivation on any mismatch, corruption, dirty tree, or fallback condition.

**Assembly.** Every eligible `--print-selection --paths=<P>` lookup and store flows through the single chokepoint `_sc_try_serve` / `_sc_store` in `scripts/lib/test-selection-cache.sh`, invoked from `scripts/test-all.sh`'s affected pre-pass `else` branch (strictly after `SOLEUR_TEST_FORCE_ALL`, `_AFF_LIB_OK`, `_diff_detect_ok`, `runner-changed`, and `_MIN_ALWAYS_ON_DECLARED` floor checks).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the clean-tree `git status --porcelain --untracked-files=normal --ignore-submodules=none` check in `_sc_init` / `_sc_try_serve`; edit a tracked suite file without committing and run `--print-selection --paths=README.md` | RED (serves stale cached output from `HEAD^{tree}` instead of `result=skip reason=dirty-tree` + fresh derive) |
| 2 | Omit `_PRINT_PATHS` from `_sc_key`; run `--paths=README.md` (populates cache) then run a second distinct `--paths=scripts/foo.sh` (second-member mutation) | RED (second invocation wrongly returns `README.md`'s selection bits instead of `scripts/foo.sh`'s) |
| 3 | Remove the `CI` eligibility gate; run `CI=1 --print-selection --paths=README.md` then `env -u CI --print-selection --paths=README.md` on the same tree | RED (second invocation wrongly receives `CI=1` selection bits / extra rows instead of uncached non-CI selection) |
| 4 | Remove the `cksum` verification in `_sc_lookup`; flip one byte inside an `AFFECTED_SELECTED` row of the cached `.sel` file and re-run | RED (serves corrupted selection output instead of rejecting and re-deriving) |
| 5 | Emit `SELECTION_CACHE` telemetry to stdout instead of stderr; run repeat-run `cmp -s` determinism check (`cold stdout == warm stdout`) | RED (stdout diverges between cold miss and warm hit) |
| 6 | Hoist `_sc_try_serve` ABOVE the `_MIN_ALWAYS_ON_DECLARED` floor check or `runner-changed` check (order mutation); run with `--paths=scripts/test-all.sh` on a pre-warmed cache | RED (serves cached selection instead of `AFFECTED_FALLBACK reason=runner-changed`) |
| 7 | Harness row: replace cache assertion with a stub that checks only exit 0 without comparing `SELECTION_CACHE` `result=hit` on stderr + byte-identical stdout across two linked worktrees (must-PASS non-canonical cross-worktree hit) | RED (cross-worktree hit assertion fails when `result=hit` is absent) |

### Guard 3 — Signal-exit hygiene & `--print-selection` runaway watchdog (`scripts/test-affected-kb-consumers.test.sh` & `scripts/test-all.sh`)

**Property.** `scripts/test-affected-kb-consumers.test.sh` cleans up `$TESTROOT` once and exits immediately on `INT`/`TERM`/`HUP` without executing subsequent statements, and `scripts/test-all.sh --print-selection` arms `_ENUM_WD_PID` so a stalled run terminates via `SIGKILL` over transitive descendants at `SOLEUR_ENUM_DEADLINE_S` (even under masked `SIGTERM`) while normal exits disarm cleanly without leaking or holding stdout pipes open.

**Assembly.** Signal teardown in `scripts/test-affected-kb-consumers.test.sh` is owned by its single trap block directly below `assert_fixture_dir "$TESTROOT"`; deadline enforcement for `--print-selection` in `scripts/test-all.sh` flows through the single watchdog arm block (`_ENUMERATE == 1 || _PRINT_SELECTION == 1` above `_ENUM_TOP_PID=$$`), hoisted `_enum_wd_disarm()` and `_wd_descendants()`, and `_provisional_scratch_exit()`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Revert `scripts/test-affected-kb-consumers.test.sh` traps back to `trap cleanup EXIT INT TERM HUP` (no `exit`); send `SIGTERM` after ready-file | RED (script continues after deleting `$TESTROOT` and prints post-kill output / `[FAIL]` lines) |
| 2 | Revert `scripts/test-all.sh` watchdog arm from `_ENUMERATE == 1 \|\| _PRINT_SELECTION == 1` back to `_ENUMERATE == 1`; run a hung `--print-selection` with `SOLEUR_ENUM_DEADLINE_S=2` under masked `SIGTERM` | RED (process survives past deadline instead of being killed by watchdog) |
| 3 | Omit `_enum_wd_disarm` from `_provisional_scratch_exit()` in `scripts/test-all.sh`; run a fast `--print-selection` captured in `$(...)` with `SOLEUR_ENUM_DEADLINE_S=30` | RED (captured command blocks past normal completion because watchdog holds stdout pipe open) |
| 4 | Put `_enum_wd_disarm` inline on the `trap _provisional_scratch_exit EXIT` line instead of inside `_provisional_scratch_exit()` | RED (`scripts/test-all-orphan-log-retention.test.sh` fails because its `head -1` matches the provisional trap instead of the full EXIT trap) |
| 5 | Harness row: run the masked-`SIGTERM` watchdog test without verifying `SigBlk` actually masks bit 15 (`SIGTERM`, `0x4000`) in `/proc/self/status` | RED (test asserts `SigBlk` mask bit before spawning so the masked-SIGTERM arm cannot pass vacuously) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14437] 1. **The overload test.** When a member hits its bound, decide `overloaded` on contention during the member's run, not on one load sample. ... A TIMEOUT whose CPU share was starved should go to the existing UNMEASURED retry ladder, not to `branch-red`." | Phase 2 / `scripts/pre-push-ratchet-lane.sh` / `scripts/pre-push-ratchet-lane.test.sh` (FR-1) | mapped |
| 2 | "[issue #14437] 2. **The shared selection cost.** `test-all.sh --print-selection --paths=README.md` took **80 s** at load 27, against 1 s for `--enumerate-commands`. ... Cache it per tree (keyed on HEAD plus the declarations index), so members and any future shards share one derivation." | Phase 3 / `scripts/lib/test-selection-cache.sh` / `scripts/test-all.sh` / `scripts/lib/test-selection-cache.test.sh` (FR-2) | mapped |
| 3 | "[issue #14437 comment 2] The fix PR should (a) decide a timeout's `overloaded` from load across the member's run, not from one sample at kill time, and (b) make the suite's trap exit on INT, TERM and HUP (e.g. `trap 'cleanup; exit 143' TERM`), so a killed run stops after it is killed." | Phase 1 & Phase 2 / `scripts/pre-push-ratchet-lane.sh` & `scripts/test-affected-kb-consumers.test.sh` (FR-1, FR-3) | mapped |
| 4 | "[issue #14437 comment 3] A sibling session's `timeout 300 env TEST_GROUP=all bash scripts/test-all.sh --print-selection --paths=docs/zz-not-infra.md` ... was still running at about 8,800 s elapsed ... Any caller that relies on `timeout` to bound `--print-selection` (this suite does, at its selection step) can leave runaways like this one." | Phase 1 / `scripts/test-all.sh` (`_ENUM_WD_PID` armed on `_PRINT_SELECTION == 1`, hoisted `_enum_wd_disarm` & `_wd_descendants`) (FR-4) | mapped |
| 5 | "[issue #14437 comment 4] The fix scope widens. `branch_bound` must stop using CI-measured duration rows as local bounds without adjusting them, for example by raising a measured row's bound to `COND_TIMEOUT` (900 s) or by applying a host-speed factor. Do not hand-edit the row: the table also drives CI shard balancing." | — | descoped — justification: Ruled by CTO agent, 2026-12-21 (T1): live sibling PR #14476 (Issue #14462) is actively implementing slow-host `branch_bound` semantics in parallel; handing `branch_bound` exclusively to #14462 prevents direct conflicts in `scripts/pre-push-ratchet-lane.sh › branch_bound()` and Arm 30 and preserves branch-only slowdown detection. |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/pre-push-ratchet-lane.sh` (window-peak sampler + `timeout_load`) | asks 1, 3 | asked |
| `scripts/pre-push-ratchet-lane.test.sh` (Arm 27 U8 update + U12a–U12e) | asks 1, 3 | asked |
| `scripts/lib/test-selection-cache.sh` | ask 2 | asked |
| `scripts/test-all.sh` (selection-cache wiring + `_ENUM_WD_PID` on `_PRINT_SELECTION`) | asks 2, 4 | asked |
| `scripts/test-affected-kb-consumers.test.sh` (signal-exit traps + Row 1 `SELECTION_CACHE` surfacing) | asks 2, 3 | asked |
| `scripts/lib/test-selection-cache.test.sh` | — | inferred — justification: Guard Contract & TDD enforcement (`cq-write-failing-tests-before`) require automated regression and mutation tests for the new cache library, `--print-selection` watchdog, and signal-exit trap fix. |
| `scripts/affected-prepass-bench.sh` (`SOLEUR_SELECTION_CACHE=0` in `run_timed`) | — | inferred — justification: preserves ADR-242 Decision 16's derive-CPU timing contract when `affected-prepass-bench.sh`'s linked worktrees share `--git-common-dir`. |
| `scripts/test-all-parallel-contention.test.sh` (C5 `EXPECTED_FILES=16`) | — | inferred — justification: C5 signal-boundary guard explicitly enforces complete enumeration of all libs sourced by `scripts/test-all.sh`; adding `test-selection-cache.sh` requires a lockstep update so C5 stays true to its contract. |
| `scripts/lib/test-affected-paths.sh` (edge declarations for `test-selection-cache.sh` and new suite) | — | inferred — justification: `scripts/lint-orphan-test-suites.sh` requires valid affected-set coverage for the new suite, and `AFFECTED_SCRIPTS_TEST_ALL_PARALLEL_CONTENTION_PATHS` / `AFFECTED_SCRIPTS_WORKFLOW_CONSUMER_SUITES_PATHS` must include the new lib so lib-only edits select their guards. |
| `scripts/test-all-affected.test.sh` (`ENV_SCRUB` for `SOLEUR_SELECTION_CACHE*`) | — | inferred — justification: prevents ambient selection-cache env overrides from leaking into `test-all-affected.test.sh` row `q4` (matching existing `-u SOLEUR_AFFECTED_DERIVE_CACHE`). |
| `scripts/suite-shard-legs.tsv` & `scripts/suite-durations.tsv` (generated via `--incremental --write`) | — | inferred — justification: `scripts/test-all-corpus-weight-budget.test.sh` (fast ratchet-lane member) and `scripts-shard-manifest.test.sh` fail closed on any registered `scripts` suite missing from these generated manifests. |
| `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md` (2026-12-21 amendment) | — | inferred — justification: `plan/SKILL.md §2.10` requires amending ADR-242 in the same PR because this change amends ADR-242's `#13762` overload rule, adds a selection cache beside `#9812`, and extends `#8761`'s watchdog. |

### Split Assessment

- Subsystems touched: 2 — `scripts/`, `knowledge-base/`
- Planned files: 13 (2 created, 11 edited) | Estimated changed lines: ~540
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Functional Requirements

- [ ] **FR-1 (Window-peak overload sampling — `scripts/pre-push-ratchet-lane.sh` `start_load_sampler`, `stop_load_sampler`, `timeout_load`, `cleanup`):** Defined above `cleanup()`, a member killed at its bound (rc 124 or 137) computes numeric peak `load1` (preserving exact raw decimal string, e.g. `32.00`) across member start, periodic 1 s-tick samples (`PREPUSH_LANE_LOAD_SAMPLE_INTERVAL`, default 5 s, ASCII-digit validated), and kill time; classifies `overloaded=yes` iff `peak_load1 > cores`; emits the exact 7-field `member_line` (`load=<peak>/<cores> overloaded=yes|no`) compatible with `ready-run-wait.md`; guards `$LOAD_PEAK_FILE` with `assert_fixture_dir`; and reaps both sampler and direct child `sleep` unconditionally on PASS, RED, TIMEOUT, and `cleanup()` (plus self-exits on parent death/`SIGKILL`).
- [ ] **FR-2 (Shared tree-keyed selection cache — `scripts/lib/test-selection-cache.sh`, `scripts/test-all.sh`, `scripts/affected-prepass-bench.sh`, `scripts/test-affected-kb-consumers.test.sh`):** Eligible clean-tree (`--ignore-submodules=none`), `branch`-scope, non-`CI`, non-`VITEST_SHARD`, non-`SOLEUR_INCIDENT_SKIP`, canonical-runner `test-all.sh --print-selection --paths=<P>` (`TEST_GROUP=all`, non-fallback) stores (zero `mktemp`, pre-commit TOCTOU re-check) and serves byte-identical stdout from `<git-common-dir>/soleur-cache/selection/v1/` (overridable via `SOLEUR_SELECTION_CACHE_DIR`, disabled via `SOLEUR_SELECTION_CACHE=0` or `SOLEUR_AFFECTED_DERIVE_CACHE=0`) across main checkout, linked worktrees, and ephemeral `$SCRATCH` worktrees; validates strict framing, `schema`, `tree` (`HEAD^{tree}`), `paths`, `cksum`, and `end`; writes `SELECTION_CACHE` telemetry to `stderr` only (surfaced in `test-affected-kb-consumers.test.sh` Row 1); leaves `scripts/lib/test-affected-derive-cache.sh` untouched; and `scripts/affected-prepass-bench.sh` sets `SOLEUR_SELECTION_CACHE=0`.
- [ ] **FR-3 (Signal-exit hygiene — `scripts/test-affected-kb-consumers.test.sh` directly below `assert_fixture_dir "$TESTROOT"`):** `HUP` (`129`), `INT` (`130`), and `TERM` (`143`) exit immediately while `EXIT` runs `cleanup()` once, keeping `assert_fixture_dir "$TESTROOT"` intact and preventing post-kill continuation into deleted `$TESTROOT`.
- [ ] **FR-4 (`--print-selection` watchdog — `scripts/test-all.sh` `_enum_wd_disarm`, `_wd_descendants`, `_provisional_scratch_exit`, watchdog arm above `_ENUM_TOP_PID=$$`):** `_ENUM_WD_PID` is armed when `_ENUMERATE == 1 || _PRINT_SELECTION == 1` with `sleep` FDs redirected to `/dev/null` and transitive descendant reap via hoisted `_wd_descendants()`; `_enum_wd_disarm()` is hoisted above `_provisional_scratch_exit()`, resets `_ENUM_WD_PID=""`, kills `pgrep -P "$_ENUM_WD_PID"` via `_wd_kid` on `SIGKILL` escalation, and is called inside `_provisional_scratch_exit()` (leaving `trap _provisional_scratch_exit EXIT` untouched so `test-all-orphan-log-retention.test.sh` stays green).
- [ ] **FR-5 (Lockstep manifests, C5 parity & ADR — `scripts/test-all-parallel-contention.test.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/test-all-affected.test.sh`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`, `ADR-242`):** `test-selection-cache.sh` is registered in C5 (`EXPECTED_FILES=16`), affected-path arrays, and `ENV_SCRUB`; `scripts/lib/test-selection-cache.test.sh` has generated shard/duration rows via `regenerate-shard-manifest.py --incremental --write`; and `ADR-242` carries `## Amendment — 2026-12-21 (#14437)`.

### Non-Functional Requirements

- [ ] **NFR-1 (Structural cache skip — `cq-ac-must-not-depend-on-concurrent-sessions`):** On a warm clean-tree `--print-selection --paths=<P>` run, `SELECTION_CACHE` reports `state=on result=hit` on stderr and proves structurally that the nested `--enumerate-commands` / `_affected_classify_cached` walk is skipped (non-gating uncontended target: `< 0.2 s`).
- [ ] **NFR-2 (Portability):** `scripts/lib/test-selection-cache.sh` is Bash 3.2-safe (no `declare -A`/`declare -n`, no `${var,,}`, safe empty-array expansions under `set -u`, `--path-format=absolute` fallback for git < 2.31); `scripts/pre-push-ratchet-lane.sh`'s load sampler uses portable `awk`, `ps -o stat= -p`, and `sleep`, degrading cleanly to `unknown` on macOS where `/proc/loadavg` is absent.
- [ ] **NFR-3 (Isolation & Safety):** Cache directory lives under `--git-common-dir` (mode `0700`/`0600`, per-component `! -L` + `-O` ownership checks, dot-prefixed atomic temp writes, zero `mktemp`), never contaminates `git status --porcelain --ignored` (`audit-suite-reads.sh`) or `repo-write-boundary.sh`, and never mutates `TEST_GROUP`.

### Quality Gates

- [ ] `bash scripts/pre-push-ratchet-lane.test.sh` passes 0 failed (with updated U8, new U12a–U12e, bumped `MIN_ASSERTED`).
- [ ] `bash scripts/lib/test-selection-cache.test.sh` passes 0 failed (all Guard 2 & Guard 3 rows, with AP-023 `MIN_CASES` floor).
- [ ] `bash plugins/soleur/test/ready-ratchet-lane-fence.test.sh`, `bash scripts/test-all-orphan-log-retention.test.sh`, `bash scripts/test-all-parallel-contention.test.sh`, `bash scripts/test-all-weight-drift.test.sh`, `bash scripts/test-affected-derive-cache.test.sh`, `bash scripts/test-all-corpus-weight-budget.test.sh`, `bash scripts/lint-orphan-test-suites.sh`, `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, and `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh` all pass 0 failed.
- [ ] `bash scripts/pre-push-ratchet-lane.sh` passes on the final pushed head (and CI's required `test` check is the merge gate).

## Domain Review

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** Assessed and bound via `soleur:engineering:cto` rulings T1–T4 (2026-12-21, recorded in `knowledge-base/project/specs/feat-one-shot-14437-ratchet-lane-overload-and-selection-cache/decision-challenges.md`) plus Plan Review DevEx advisory:

- T1: Descope Comment 4 `branch_bound` slice to live sibling PR #14476 (#14462) to avoid direct conflict in `branch_bound()` and Arm 30.
- T2: Window-peak `load1` sampling across member run window (`PREPUSH_LANE_LOAD_SAMPLE_INTERVAL`, default 5 s), defined above `cleanup()`, preserving exact two-decimal 7-field `member_line` receipt and updating Arm 27 U8.
- T3: Dedicated clean-tree whole-selection cache library (`scripts/lib/test-selection-cache.sh`) under `<git-common-dir>/soleur-cache/selection/v1/` (gated on `branch` scope, non-`CI`, non-`VITEST_SHARD`, non-`SOLEUR_INCIDENT_SKIP`, canonical repo runner), leaving `test-affected-derive-cache.sh` untouched.
- T4: Arm `_ENUM_WD_PID` on `_PRINT_SELECTION == 1`, hoist `_enum_wd_disarm()` and `_wd_descendants()`, call `_enum_wd_disarm` inside `_provisional_scratch_exit()`, and fix `test-affected-kb-consumers.test.sh` traps to exit on `INT`/`TERM`/`HUP`.

### Product/UX Gate

No Product/UX impact — zero UI-surface files in `## Files to Create` or `## Files to Edit` (`ui-surface-terms.md` mechanical check: 0 matches; tier: NONE).

## Test Scenarios

### Acceptance Tests (RED phase targets)

1. **`integration` — Arm 27 U12a (mid-run load spike caught):** Given a fixture repo with `PREPUSH_LANE_CORES=16`, `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL=1`, and `LOADF` initialized to `1.00`, when a stub member raises `LOADF` to `32.00`, holds `sleep 3`, lowers `LOADF` to `2.00`, and is scored TIMEOUT (rc 124), then the member line reads `load=32.00/16 overloaded=yes` and the lane exits 3 with `verdict=UNMEASURED`.
2. **`integration` — Arm 27 U12b (start-spike caught on fast kill):** Given `LOADF` initialized to `32.00` on 16 cores, when a stub member immediately writes `2.00` to `LOADF` and is scored TIMEOUT, then the member line reads `load=32.00/16 overloaded=yes` and the lane exits 3 (`UNMEASURED`).
3. **`integration` — Arm 27 U12c (uncontended window stays RED — must-PASS negative control):** Given `LOADF` stepping `1.00 -> 14.00 -> 2.00` on 16 cores (`<= 16` throughout), when a stub member is scored TIMEOUT, then the member line reads `load=14.00/16 overloaded=no` and the lane exits 1 (`verdict=RED`).
4. **`integration` — Arm 27 U12d (sampler cleanup / no orphan, concurrent-session safe):** Given a fast PASS member run with PID-unique `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL=$(( 30000 + $$ ))`, when the lane finishes (well under 10 s), then no sampler process remains for this run and no `member-load-peak.txt` remains after scratch cleanup.
5. **`integration` — Cross-worktree selection cache hit (`scripts/lib/test-selection-cache.test.sh`):** Given a clean fixture git repo with two linked worktrees (`wt-a` and `wt-b`) sharing one `--git-common-dir` at the same `HEAD^{tree}`, when `wt-a` runs `--print-selection --paths=README.md` (cold miss -> `SELECTION_CACHE` `state=on` `result=miss` `stored=1` on stderr) and `wt-b` runs `--print-selection --paths=README.md`, then `wt-b` emits `SELECTION_CACHE` `state=on` `result=hit` on stderr (proving enumerate/derive was skipped) and produces stdout byte-identical (`cmp -s`) to `wt-a`.
6. **`unit` — Dirty-tree, untracked-file, and dirty-submodule bypass (`scripts/lib/test-selection-cache.test.sh`):** Given a warmed selection cache for `HEAD^{tree}`, when a tracked file is modified (uncommitted) OR a new untracked file is created in the worktree, then `--print-selection --paths=README.md` emits `result=skip` `reason=dirty-tree` on stderr and re-derives fresh.
7. **`unit` — Cross-env & runner-identity isolation (`scripts/lib/test-selection-cache.test.sh`):** Given a warmed selection cache for `HEAD^{tree}` under `env -u CI`, when `CI=1`, `VITEST_SHARD=2/2`, `SOLEUR_INCIDENT_SKIP=1`, `--affected-scope=staged`, or a relocated out-of-tree copy of the runner executes `--print-selection --paths=README.md`, then each bypasses the cache (`result=skip`), emits exact uncached stdout (including `AFFECTED_SCOPE` under `staged`), and never overwrites the clean non-CI cache entry.
8. **`unit` — Corrupt / truncated / symlinked cache record rejection (`scripts/lib/test-selection-cache.test.sh`):** Given a cached `.sel` file whose body has a 1-byte flip (invalid `cksum`), a crafted `sum<TAB>` line inside body, a truncated file (missing `end`), or a symlink target, when `--print-selection --paths=README.md` runs, then `_sc_lookup` rejects the record, falls back cleanly to fresh derivation, and emits valid stdout.
9. **`unit` — Key separation & fallback non-caching (`scripts/lib/test-selection-cache.test.sh`):** Given a warmed cache for `--paths=README.md`, when `--paths=scripts/foo.sh` runs it misses and stores under a distinct key; when `--paths=scripts/test-all.sh` runs it still takes `AFFECTED_FALLBACK reason=runner-changed` and writes no cache record; when `SOLEUR_SELECTION_CACHE=0` or `SOLEUR_AFFECTED_DERIVE_CACHE=0` is set, the cache is bypassed completely (`state=off`).
10. **`integration` — `test-affected-kb-consumers.test.sh` signal-exit hygiene (`scripts/lib/test-selection-cache.test.sh`):** Given a deterministic fixture harness extracting and executing the exact trap lines below `assert_fixture_dir "$TESTROOT"` from `scripts/test-affected-kb-consumers.test.sh` with a ready-sentinel written after trap installation, when `kill -TERM` fires after the ready-sentinel appears, then exit status is `143`, `$TESTROOT` is deleted once, and zero post-kill lines or `[FAIL]` lines are printed.
11. **`integration` — `--print-selection` watchdog under masked `SIGTERM` & clean disarm (`scripts/lib/test-selection-cache.test.sh`):** Given a sandboxed `test-all.sh --print-selection --paths=README.md` invoked with `SIGTERM` explicitly masked (`SigBlk` bit 15 = `0x4000` verified via `/proc/self/status`) and `SOLEUR_ENUM_DEADLINE_S=2` over a stalled `sleep 120` derive stub, when the deadline elapses, then `_ENUM_WD_PID` terminates the process tree via `SIGKILL` within `< 25 s`; and on a fast normal `--print-selection` captured via `out="$(...)"` with `SOLEUR_ENUM_DEADLINE_S=30`, the capture returns in `< 15 s` without hanging to the 30 s deadline.

### Regression Tests

- **`integration` — Arm 27 U8 updated fixture (`scripts/pre-push-ratchet-lane.test.sh`):** Given two TIMEOUT members `a` (starts at `32.00`, lowers `$LOADF` to `2.00` before exit) and `b` (runs entirely at `2.00`), when the lane runs, then `a` scores `load=32.00/16 overloaded=yes`, `b` scores `load=2.00/16 overloaded=no`, and the lane ends `verdict=RED` (`rc=1`).
- **`integration` — Arm 27 U12e branch-tier window-peak sampling (`scripts/pre-push-ratchet-lane.test.sh`):** Given a branch-tier TIMEOUT member with a mid-run load spike (`1.00 -> 32.00 -> 2.00`), when the lane runs, then it scores `load=32.00/16 overloaded=yes` and `verdict=UNMEASURED` (`rc=3`), proving both dispatch loops wire the sampler.
- **`integration` — `scripts/test-all-orphan-log-retention.test.sh` & `scripts/test-all-parallel-contention.test.sh` (C5):** Hoisting `_enum_wd_disarm` / `_wd_descendants` and adding `test-selection-cache.sh` keep all trap-order and signal-boundary pins green.

### Edge Cases

- **`unit` — Non-numeric / missing loadavg across window:** `PREPUSH_LANE_LOADAVG_FILE` missing or non-numeric at every sample produces `load=unknown/16 overloaded=no` (`verdict=RED`), matching Arm 27 U5.
- **`unit` — Invalid `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL` (`0`, `-1`, `abc`, `08`, fullwidth digit):** Falls back safely to default `5` under `set -euo pipefail` (no octal crash, no tight zero-sleep spin).
- **`unit` — Deterministic `HEAD^{tree}` across distinct merge commits:** Two scratch worktrees performing independent `git merge origin/main` at different timestamps produce different `HEAD` commit OIDs but identical `HEAD^{tree}` OIDs -> second worktree gets a cache HIT.
- **`unit` — Read-only / unwritable cache dir (`chmod 500`):** Advisory degrade — prints at most one `[selection-cache]` note to stderr and returns fresh valid stdout with exit 0.

## References

- Issue: #14437 (all 4 comments), sibling #14462 / PR #14476 (`branch_bound`), out-of-scope #14170 (`lane-tmp` teardown / bound)
- Prior PRs/issues: #14396, #14350, #14319, #14399, #13762, #9812, #8761
- ADR: `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`
- Decision challenges: `knowledge-base/project/specs/feat-one-shot-14437-ratchet-lane-overload-and-selection-cache/decision-challenges.md`
