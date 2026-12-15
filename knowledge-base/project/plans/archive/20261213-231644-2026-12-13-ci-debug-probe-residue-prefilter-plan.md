---
title: "ci: optimize debug-probe-residue.test.sh via two-stage DEBUG prefilter"
type: fix
date: 2026-12-13
slug: ci-debug-probe-residue-prefilter
branch: feat-one-shot-13882-debug-probe-prefilter
issue: 13882
priority: p3
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# ci: optimize debug-probe-residue.test.sh via two-stage DEBUG prefilter

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-13
**Sections enhanced:** 6 (Proposed Solution, Technical Approach, Guard Contract, Acceptance Criteria, Test Scenarios, Dependencies & Risks)
**Research & review agents used:** Repo & Learnings Researcher (`repo-research-analyst` + `learnings-researcher`), CTO Technical Ruler (`soleur:engineering:cto` Rule interface), Architecture & SpecFlow Reviewer (`architecture-strategist` + `spec-flow-analyzer`), Simplicity & DevEx Reviewer (`code-simplicity-reviewer` + `cto` Assess advisory), Deepen-Plan Specialist Auditor (`performance-oracle` + `security-sentinel` + `test-design-reviewer` + Verify-the-Negative pass)

### Key Improvements

1. **Eliminated pre-merge `merge_group` sample contamination (M-1):** `scripts/followthroughs/debug-probe-residue-budget-13882.sh` now queries PR `#14120` via `gh api "repos/$REPO/pulls/14120"` (authorized by `pull-requests: read` in `scheduled-followthrough-sweeper.yml:58`), returning deterministic `exit 2` (`NOT YET`) while open/unmerged, `exit 3` if closed unmerged, and computing `EFFECTIVE_CUTOFF = max(CUTOFF_EPOCH, MERGED_AT_EPOCH)` once merged.
2. **Preferred-leg-first download + live 3-column `suite-timings.tsv` schema (M-2):** Probe reads 1-based leg `k` from `scripts/suite-shard-legs.tsv` (best-effort) to inspect `suite-timings-scripts-$((k - 1))` first (cutting common-case downloads from 30–60 zips down to 5) while falling through to remaining legs if rebalanced; parser explicitly accepts live 3-column `tmp_delta=*` rows, skips partial/docs-only/`skip=`/`FAIL` runs as non-qualifying (`exit 2`), and uses `per_page=100`.
3. **Closed bash strict-mode, path-parsing, and mutation-kill gaps in `debug-probe-residue.test.sh` (M-4, M-5):** Pinned `local pre_fd="" pre_pid="" pre_rc=0`, per-iteration `chunk_rc=0` reset, blank-line-free `$hits` concatenation, immediate empty-`$hits` CLEAN return before `grep -vE`, newline-delimited `ctrl_hits()` with P1-vs-P2 sed scoping and fail-closed `rc > 1`, phased `CTRL_ROOT` commits + `git --literal-pathspecs rm` cleanup, line-1 `\0` NUL-byte fixtures, `z-noncanonical-debug.ts` sorting last to kill chunk-`rc` overwrites, and Row 8 stderr regex asserting `git grep exited (129|[2-9]|[1-9][0-9]+)` so `wait || true` mutants cannot hide behind the `pre_rc == 0 && empty` check.
4. **Enforced `cq-ac-must-not-depend-on-concurrent-sessions` & repo-guard hygiene (M-3, M-6, M-7):** Rewrote NFR-1 as a deterministic structural candidate-reduction criterion (local/PR wall-clock recorded as informational evidence; binding 5-run `merge_group` `<= 10 s` bar enforced by Guard 2), enforced `PROLOGUE_MAX_CMDS = 0` xtrace refusal across `GH_TOKEN`/`GITHUB_TOKEN`/`GH_ENTERPRISE_TOKEN`, `trap '' PIPE` + stdin-draining `gh`-only stubs (avoiding `PRODUCER_JOIN` and `fixture-relative-assert` `> "$out"` traps), and removed a literal P2 match from Test Scenario 1 prose.

### New Considerations Discovered

- `plugins/soleur/test/lib/fixture-scan.py --rule relative` flags `> "$out"` redirects on positional `$1` parameters (2 grandfathered hits in precedent `ci-leg-balance-9232.test.sh`); writing directly to `"$FIXTURE_DIR/..."` keeps `debug-probe-residue-budget-13882.test.sh` at `0` sites.
- `.claude/hooks/grep-q-pipe-guard.test.sh` derives `PRODUCER_JOIN` / `PJ_TRIPLES` for any pipe consumer stubbed by a test file; stubbing only `gh` (a producer, never a pipe consumer) avoids any baseline churn.
- `scripts/guard-vacuity-floor.test.sh` (`COVERED_DIRS`) automatically covers both `plugins/soleur/test/debug-probe-residue.test.sh` and `scripts/followthroughs/debug-probe-residue-budget-13882.test.sh`; both must use unquoted `$((pass + fail))` in `[FATAL] accounting` and a plain literal `MIN_CASES=<N>` directly above a standalone multi-line `if`.

## Overview

Optimize `plugins/soleur/test/debug-probe-residue.test.sh` by replacing whole-tree POSIX ERE `git grep` scans for Predicate 1 (`[DEBUG-<hex4>]`) and Predicate 2 (`SOLEUR_[A-Z_]*DEBUG` emit forms) with a fail-closed two-stage fixed-string prefilter under `LC_ALL=C`, while preserving every ADR-230 scanning invariant (no `-I`, NUL-byte and `-diff` coverage, tree-wide scope outside `knowledge-base/**/*.md`, ADR-193 anti-vacuity floors, and `--no-color` / `--literal-pathspecs` path safety) so every sampled CI run stays well within the `10 s` `LOCAL_FAST_CAP_MS` fast-tier budget for `ALWAYS_ON_SUITES`.

To satisfy `#13882` Exit Criterion 2 without waiving slow-VM tail verification on a single pre-merge PR run (CTO ruling Item 2, Option 2B), this plan leaves `scripts/suite-durations.tsv` row 238 (`9449<tab>measured`) untouched, ships with `Ref #13882`, and enrolls an automated 5-run `merge_group` follow-through probe (`scripts/followthroughs/debug-probe-residue-budget-13882.sh` + unit test) that auto-closes `#13882` once 5 post-merge `merge_group` runs confirm every sampled run stays `<= 10,000 ms`.

## Stack Skills

- soleur:typescript-node (repository carries `tsconfig.json` / `package.json`; not directly modified by this bash-only plan)
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present; no files under `apps/web-platform` are edited by this plan)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues verified (`gh issue view`):**
  - `#13882`: **OPEN** (`ci: optimize plugins/soleur/test/debug-probe-residue.test.sh (54.5s slow-VM spikes) via DEBUG prefilter for ALWAYS_ON re-promotion (epic #11556)`).
  - `#13849`: **CLOSED** (resolved by merged PR `#13877`, which kept `plugins/soleur/test/debug-probe-residue.test.sh` in `ALWAYS_ON_SUITES` at `9449 ms` committed median and filed `#13882`).
  - `#11556`: **OPEN** (parent epic: cut PR required-check time from ~1h to 20 min or less).
  - Related issue `#13608`: **OPEN** (`scripts: git grep -l output parsed without --no-color breaks under color.ui=always`, explicitly listing `debug-probe-residue.test.sh`).
- **Collision pre-check (`collision-precheck.sh 13882`):** Hit only PR `#14120` (this branch's own draft PR on `feat-one-shot-13882-debug-probe-prefilter`); `foreign=none`.
- **Cited files & symbols verified on worktree:**
  - `plugins/soleur/test/debug-probe-residue.test.sh` exists (294 lines); `P1_RE`, `P2_RE`, `P2_LINE_EXCLUDE`, `EXCLUDE`, `scan()`, `ctrl_hits()`, `ctrl_scan()`, `[FATAL] accounting`, `MIN_CASES=6`, `MIN_POPULATION="${2:-2500}"` all present.
  - `scripts/lib/test-affected-paths.sh:231` registers `"plugins/soleur/test/debug-probe-residue.test.sh"` in `ALWAYS_ON_SUITES`; `scripts/always-on-justifications.tsv:60` carries its justification; `scripts/suite-durations.tsv:238` carries `9449<tab>measured`; `scripts/suite-shard-legs.tsv:240` assigns leg `6`; `scripts/test-all-fast-tier-budget.test.sh:30-31` pins `LOCAL_FAST_CAP_MS=10000` and `LOCAL_FAST_TOTAL_CAP_MS=300000`; `scripts/test-all.sh:7543` has `scripts/lint-cve-safe-status-live` as the final `want_scripts` line; `.github/workflows/scheduled-followthrough-sweeper.yml:58` grants `pull-requests: read` alongside `actions: read` and `issues: write`.
  - GitHub label `follow-through` verified via `gh label list --search follow-through`.
- **ADR corpus verified:**
  - `ADR-230` (`knowledge-base/engineering/architecture/decisions/ADR-230-temporary-debug-probes-are-debug-hex4-never-soleur-sentinels.md`): rejects prefix-only grep as the FINAL predicate (because `\[DEBUG-` matches docs naming `<hex4>`), does NOT reject fixed-string prefiltering before the exact `P1_RE`/`P2_RE` regex; mandates no `-I` (NUL-byte and `-diff` files must still be scanned), case-insensitive P1, all 11 P2 emit forms with line-level `process.env.SOLEUR_*DEBUG` exclusion, and `knowledge-base/**/*.md`-only exclusion.
  - `ADR-242` (`knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`, Amendment 2026-11-26): local standalone walls never go into `scripts/suite-durations.tsv`; `measured -> estimate` downgrades are flagged by `scripts/regenerate-shard-manifest.py`.
  - `ADR-193` (`knowledge-base/engineering/architecture/decisions/ADR-193-anti-vacuity-floor-contract.md`): direct `printf >&2` + `exit 1` for floors and `[FATAL] accounting`, call-site `cases=$((cases + 1))` outside `ok()`/`bad()` and outside `$(...)`, `MIN_CASES=<literal>` directly above standalone multi-line `if`.
- **C4 diagrams verified:** `model.c4`, `views.c4`, `spec.c4` contain zero references to `debug-probe-residue.test.sh` or its scan algorithm; no external human actors, external systems, containers, or access relationships change; `bash plugins/soleur/test/c4-count-parity.test.sh` passed 13/13.

### Mechanism Minimality Gate (Phase 0.6b)

- **Property List:**
  1. Every tracked file outside `knowledge-base/**/*.md` containing a `[DEBUG-<hex4>]` tag (either case) or emitting a `SOLEUR_[A-Z_]*DEBUG` marker on any of the 11 call-forms (excluding `process.env.SOLEUR_[A-Z_]*DEBUG` reads) is detected identically to the baseline guard, including files carrying NUL bytes, `-diff` gitattributes, or pathspec metacharacters (`:(top)`, `[...]`, `*`, leading `-`, spaces), and under `color.ui=always`.
  2. Any Stage 1 or Stage 2 `git grep` tool error (`rc > 1`) aborts fail-closed with `[FATAL]` and exit code 2 (never silently yielding CLEAN).
  3. Local and slow-VM CI runtime of `plugins/soleur/test/debug-probe-residue.test.sh` stays stably `<= 10,000 ms` across 5 post-merge `merge_group` runs so it remains inside `ALWAYS_ON_SUITES` without risking `test-all-fast-tier-budget.test.sh` failure on future re-prices.
  4. Closure of `#13882` is backed by automated post-merge 5-run `merge_group` verification via the existing daily follow-through sweeper (`scheduled-followthrough-sweeper.yml`).
- **Cut List:**
  - *Hand-editing `scripts/suite-durations.tsv` row 238 (`9449 -> estimate`)* -> property 3 -> already covered by `9449 <= 10000` passing `test-all-fast-tier-budget.test.sh` and periodic shard rebalances (ADR-242 forbids local wall-clock hand-edits; CTO Item 2 rejected Option 2C).
  - *Shared case-insensitive `-F -li -e 'DEBUG'` single prefilter* -> property 3 -> cut empirically (538 candidate files, 6.28 s–20.19 s locally; CTO Item 1 rejected Option A).
  - *P2 `--and` two-pattern prefilter (`-e 'SOLEUR_' --and -e 'DEBUG'`)* -> property 3 -> cut empirically (3.8× higher stage-1 user CPU than single-pattern `-e 'DEBUG'`; CTO Item 1 rejected Option C).
  - *New `AFFECTED_*_PATHS` array in `scripts/lib/test-affected-paths.sh`* -> property 4 -> unnecessary because `scripts/followthroughs/debug-probe-residue-budget-13882.sh` matches `ci-leg-balance-9232.sh` (`$HERE/../suite-shard-legs.tsv` optional leg hint, zero `test-affected-paths.sh` rows needed, avoiding `runner-changed` fallback).

### Value-Proposition Measurement (Phase 0.6c)

Measured on worktree `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13882-debug-probe-prefilter` (9,785 tracked files in predicate scope, `LANG=en_US.UTF-8`, `git version 2.56.1`, GNU bash 5.3.20):

| Measurement | Command | Wall (`real`) | CPU (`user`) | Candidates |
|---|---|---:|---:|---:|
| Baseline full suite | `time bash plugins/soleur/test/debug-probe-residue.test.sh` | `18.547 s` | `53.267 s` | 9,785 |
| Baseline P1 (`-liE`) | `time git grep --no-color -liE -e '\[DEBUG-[0-9a-f]{4}\]' -- . ':!knowledge-base/**/*.md'` | `2.453 s` | `14.256 s` | 9,785 |
| Baseline P2 (`-nE`) | `time git grep --no-color -nE -e '<P2_RE>' -- . ':!knowledge-base/**/*.md'` | `21.016 s` | `41.055 s` | 9,785 |
| Option A (shared `-F -li DEBUG`) | `git grep -z -F -li -e 'DEBUG'` + stage 2 | `6.278 s` | `7.953 s` | 538 |
| Option B P1 stage 1 (`LC_ALL=C -F -li '[DEBUG-'`) | `LC_ALL=C git grep --no-color -z -F -li -e '[DEBUG-' -- . ':!knowledge-base/**/*.md'` | `0.087 s` | `0.121 s` | 6 |
| Option B P1 stage 2 (`LC_ALL=C -liE`) | `LC_ALL=C git --literal-pathspecs grep --no-color -liE -e "$P1_RE" -- "${c1[@]}"` | `0.015 s` | `0.013 s` | 6 |
| Option B P2 stage 1 (`LC_ALL=C -F -l 'DEBUG'`) | `LC_ALL=C git grep --no-color -z -F -l -e 'DEBUG' -- . ':!knowledge-base/**/*.md'` | `0.169 s` | `0.177 s` | 79 |
| Option B P2 stage 2 (`LC_ALL=C -nE`) | `LC_ALL=C git --literal-pathspecs grep --no-color -nE -e "$P2_RE" -- "${c2[@]}"` | `0.024 s` | `0.060 s` | 79 |
| **Option B combined P1+P2** | Sum of Option B stages | **`0.295 s`** | **`0.371 s`** | 6 / 79 |

**Root cause confirmed:** Two compounding costs caused the `54.5 s` slow-VM spikes: (1) glibc POSIX ERE under `en_US.UTF-8` running multibyte matching/backtracking across all 9,785 tracked files (including large JSON/lock/binary files because `-I` is prohibited by ADR-230), burning `55.3 s` user CPU; (2) noisy 2-vCPU CI VMs stretching `55 s` CPU to `54.5 s` wall clock (`6.4×` vs fast VMs). Option B cuts user CPU by **~149×** (`55.3 s -> 0.37 s`) and wall clock by **~60×–79×**, putting even a `6.4×` slow-VM multiplier at **~2.0–2.5 s** (well under `10,000 ms`).

### Applicable Institutional Learnings & Structural Constraints

- `knowledge-base/project/learnings/workflow-issues/2026-12-10-shard-rebalance-bimodal-window-and-incremental-merge-sync.md`: origin of `#13882`; use `regenerate-shard-manifest.py --incremental --write` when registering a new suite without perturbing existing measured medians.
- `knowledge-base/project/learnings/2026-12-06-two-fixes-reopened-the-defects-they-were-written-to-close.md`: two-stage `git grep -l -z -F` prefilter failed open under `color.ui=always` — must pass `--no-color` AND test `git -C "$CTRL_ROOT" config color.ui always` in the fixture's local `.git/config` (because `git_fixture_env` scrubs `GIT_*` env vars).
- `knowledge-base/project/learnings/2026-07-25-a-stale-presence-guard-fails-green-and-an-unknown-model-id-halves-max-tokens.md`: `mapfile < <(...)` silently discards the producer's exit code unless `wait "$pid"` checks it; must capture and enforce `rc > 1 -> exit 2`.
- `knowledge-base/project/learnings/2026-09-19-cleanup-on-failure-is-a-property-of-the-window-not-the-arms.md`: preserve all 11 P2 emit forms + line-level env-read exclusion + `git_fixture_env` hermeticity.
- `knowledge-base/project/learnings/workflow-issues/2026-10-02-early-exit-pipe-consumers-sigpipe-under-pipefail.md` & `.claude/hooks/grep-q-pipe-guard.test.sh`: never pipe a producer into `grep -q`, `grep -m`, or `awk ... exit`; never stub a pipe consumer (stub only `gh`).
- `knowledge-base/project/learnings/test-failures/2026-12-01-my-failable-stubs-exited-without-reading-and-ci-ignores-sigpipe.md`: follow-through `.test.sh` runs the probe under `trap '' PIPE`, drains stdin in failable stubs, and asserts exact exit code + stdout content/line count.
- `scripts/guard-vacuity-floor.test.sh`: covers both `.test.sh` files; keep `MIN_CASES=<literal>` (no `readonly`, no `$(`) directly above standalone multi-line `if`, keep `[FATAL] accounting` with unquoted `$((pass + fail))` before `MIN_CASES`, never increment `cases` inside `ok()`/`bad()` or `$(...)`, avoid bare `<<TAG` lookalikes above the floor.
- `scripts/lint-followthrough-varq-ban.sh` & `scripts/lint-shell-trace-credential-refusal.py`: no `${VAR:?}` / `${VAR?}` in `scripts/followthroughs/*.sh`; xtrace refusal (`exit 78`) BEFORE any command other than `set`/`shopt` (`PROLOGUE_MAX_CMDS = 0`) checking `GH_TOKEN`/`GITHUB_TOKEN`/`GH_ENTERPRISE_TOKEN`; strict ISO-8601 UTC check on `SOLEUR_FT_EARLIEST`; `RETIREMENT:` header listing full footprint.
- `plugins/soleur/test/lib/fixture-scan.py`: in `debug-probe-residue-budget-13882.test.sh`, write directly to `"$FIXTURE_DIR/..."` (never `> "$out"` on positional arg `$1`) so `fixture-relative-assert.test.sh` stays at 0 sites.
- `.claude/hooks/ship-soak-followthrough-gate.sh`: extracts `(Ref|Tracks) #[0-9]+` from unfenced PR body + linked plan whenever its trigger regex matches; keep `Ref #13882` (the enrolled tracker) and cite unrelated issues as `epic #11556`, `prior issue #13849`, `related issue #13608` (never with `Ref #` / `Tracks #`).

### CTO Technical Rulings (2026-12-13)

Persisted in `knowledge-base/project/specs/feat-one-shot-13882-debug-probe-prefilter/decision-challenges.md`:

- **Item 1 (Prefilter & Locale Design):** Ruled **Option B** — `LC_ALL=C` + per-predicate fixed-string prefilters (`[DEBUG-` with `-F -li` for P1; `DEBUG` with `-F -l` for P2) feeding chunked `LC_ALL=C git --literal-pathspecs grep --no-color` stage-2 regex checks, with `LC_ALL=C` also on P2's `grep -vE`, preserving no `-I` / NUL-byte / `-diff` scanning and extending in-suite controls through `scan()`.
- **Item 2 (Exit Criterion 2 Closure Bar & `suite-durations.tsv`):** Ruled **Option 2B** — leave `scripts/suite-durations.tsv` row 238 at `9449<tab>measured`, ship with `Ref #13882`, and enroll `scripts/followthroughs/debug-probe-residue-budget-13882.sh` (+ `.test.sh` registered in `scripts/test-all.sh` + `--incremental --write` manifest row) so the daily sweeper verifies 5 post-merge `merge_group` runs all `<= 10,000 ms` and auto-closes `#13882`.

## Problem Statement / Motivation

During the K=12 `test-scripts` shard rebalance (prior issue `#13849`, PR `#13877`), `plugins/soleur/test/debug-probe-residue.test.sh` exhibited severe bimodal runtime across green `merge_group` runs: `8,335 / 8,888 / 9,449 ms` on fast GitHub Actions VMs versus `54,318 / 54,648 ms` (**6.4×**) on slow VMs (`40%` of runs in that window, `60%` in the prior window). Its committed 5-run median sits at `9,449 ms` (`94.5%` of `LOCAL_FAST_CAP_MS=10000`). Any future 5-run rebalance window where 3 of 5 sampled runs land on slow VMs flips its median to `~54.3 s` and breaks `scripts/test-all-fast-tier-budget.test.sh`, threatening eviction from `ALWAYS_ON_SUITES`.

Local profiling proves the suite burns `53.3 s` user CPU (`14.3 s` P1 + `41.1 s` P2) scanning all 9,785 tracked files with glibc POSIX ERE under `en_US.UTF-8` without a fixed-string prefilter. Eliminating that ~55 s CPU cost keeps every sampled CI run (fast or slow VM) far below `10 s` while preserving all ADR-230 residue detection invariants.

## Proposed Solution

1. **Two-stage `LC_ALL=C` fixed-string prefilter in `plugins/soleur/test/debug-probe-residue.test.sh` (`scan()`):**
   - **Stage 1 (fixed-string candidate discovery):** Declare `local pre_fd="" pre_pid="" pre_rc=0` and run `LC_ALL=C git grep --no-color -z -F "$pre_flags" -e "$pre_lit" -- . "$EXCLUDE"` via `exec {pre_fd}< <(...)`, `pre_pid=$!`, `mapfile -d '' -t candidates <&"$pre_fd"`, `exec {pre_fd}<&-`, `wait "$pre_pid" || pre_rc=$?`.
     - Predicate 1 uses `P1_PREFILTER='[DEBUG-'` with `pre_flags='-li'` (case-insensitive 7-byte ASCII superset of `P1_RE='\[DEBUG-[0-9a-f]{4}\]'`).
     - Predicate 2 uses `P2_PREFILTER='DEBUG'` with `pre_flags='-l'` (case-sensitive 5-byte ASCII superset of `P2_RE='...SOLEUR_[A-Z_]*DEBUG'`).
     - No `-I` flag on Stage 1 or Stage 2, preserving ADR-230 NUL-byte and `-diff` scanning.
     - Fail-closed exit handling: `pre_rc -gt 1` prints `[FATAL] $label (stage 1): git grep exited $pre_rc -- a tool error, not a verdict.` to stderr and exits `2`; `pre_rc -eq 1` returns `1` (CLEAN); `pre_rc -eq 0 && ${#candidates[@]} -eq 0` prints `[FATAL] $label (stage 1): git grep exited 0 with zero candidate paths.` and exits `2`.
   - **Stage 2 (exact regex check over literal candidate paths):** Iterate `candidates` in bounded chunks (`CHUNK_SIZE=500`) to avoid `ARG_MAX` (`E2BIG`) on arbitrarily large repos, resetting `chunk_rc=0` inside every loop iteration and running `LC_ALL=C git --literal-pathspecs grep --no-color "$flags" -e "$re" -- "${chunk[@]}"` (`-liE` for P1, `-nE` for P2). Check `chunk_rc -gt 1 -> [FATAL] + exit 2` on every chunk. Accumulate non-empty `$chunk_hits` without leading/trailing blank lines: `hits="${hits:+${hits}$'\n'}${chunk_hits}"`.
   - **P2 line-level env-read exclusion:** Immediately return `1` (CLEAN) if `[[ -z "$hits" ]]` (never pipe empty `$hits` into `grep -vE`, because `printf '%s\n' ""` emits a blank line that `grep -vE` matches with `rc=0`). Otherwise, when `$lx` (`P2_LINE_EXCLUDE`) is non-empty, run `grep_rc=0; hits="$(printf '%s\n' "$hits" | LC_ALL=C grep -vE "$lx")" || grep_rc=$?`, aborting `[FATAL] + exit 2` if `grep_rc -gt 1`, and returning `1` (CLEAN) if `$hits` is now empty. Note that on binary (NUL-byte / `-diff`) files in P2 `-nE` mode, `git grep` emits `Binary file <path> matches`, which passes through `grep -vE "$P2_LINE_EXCLUDE"` fail-closed (matching baseline behavior).
   - **In-suite controls routed through `scan()`:** Refactor `ctrl_hits()` so it invokes `scan()` directly (no longer bypassing `scan()` with raw `git grep -nE`), keeps output **newline-delimited** (dropping `tr '\n' ' '` so `p-space name.ts` is unambiguous), captures `scan()`'s exit status explicitly (`scan_rc -gt 1 -> [FATAL] + exit 2`, never masking exit 2 with `|| true`), and strips `:[0-9]+:.*$` **only** in P2 (`-nE`, non-empty `$lx`) mode while stripping only the `residue (<label>):` prefix and `^Binary file (.*) matches$` in P1 (`-liE`) mode. Stage `CTRL_ROOT` fixtures in explicit phases and clean up all positive files via `git --literal-pathspecs -C "$CTRL_ROOT" rm -q -f -- "${POSITIVE_FILES[@]}"`.

2. **Post-merge 5-run `merge_group` follow-through probe (CTO Item 2, Option 2B):**
   - Create `scripts/followthroughs/debug-probe-residue-budget-13882.sh` modeling `scripts/followthroughs/ci-leg-balance-9232.sh`:
     - Xtrace refusal (`exit 78`) **immediately after `set -uo pipefail`** (`PROLOGUE_MAX_CMDS = 0` per `scripts/lint-shell-trace-credential-refusal.py`), checking `${GH_TOKEN:+x}${GITHUB_TOKEN:+x}${GH_ENTERPRISE_TOKEN:+x}`.
     - No banned `${VAR:?}` / `${VAR?}` forms (`scripts/lint-followthrough-varq-ban.sh`).
     - Strict ISO-8601 UTC (`YYYY-MM-DDTHH:MM:SSZ`) validation + `iso_epoch` parse check on `SOLEUR_FT_EARLIEST` (`exit 2` if unset/unparseable/invalid calendar date).
     - **PR `#14120` merge-gate (`M-1`):** Queries `gh api "repos/$REPO/pulls/14120"` (authorized by `pull-requests: read` at `.github/workflows/scheduled-followthrough-sweeper.yml:58`). If `.merged_at == null` and `.state == "open"` -> `exit 2` (`NOT YET: PR #14120 not yet merged`); if `.merged_at == null` and `.state != "open"` -> `exit 3` (`CANNOT ESTABLISH: PR #14120 closed without merge`); otherwise computes `EFFECTIVE_CUTOFF = max(CUTOFF_EPOCH, MERGED_AT_EPOCH)` so pre-merge `merge_group` runs can never contaminate the sample.
     - Queries completed/success `merge_group` runs of `ci.yml` (`per_page=100`, URL query params only, no `-f`) strictly after `EFFECTIVE_CUTOFF`.
     - **Preferred-leg-first download (`performance-oracle`):** Reads current 1-based leg `k` for `plugins/soleur/test/debug-probe-residue.test.sh` from `MANIFEST="$HERE/../suite-shard-legs.tsv"` (best-effort; fallback to ascending order if absent/unparseable), lists `suite-timings-scripts-[0-9]+` artifacts via `gh api --paginate` without `--jq` piped into `jq -s`, orders `suite-timings-scripts-$((k - 1))` first, and downloads zips until locating the `suite-timings.tsv` row for `plugins/soleur/test/debug-probe-residue.test.sh` (cutting common-case downloads from 30–60 down to 5).
     - **Live 3-column `suite-timings.tsv` parser:** Accepts `len(f) >= 2` with `f[0] == "plugins/soleur/test/debug-probe-residue.test.sh"`, `f[1].isdigit()`, and column 3 absent or starting with `tmp_delta=` (rejecting `skip=*`, `FAIL`, `KILLED`, `TRIPWIRE`, or any unexpected column-3 token as non-qualifying). Runs with 0 `suite-timings-scripts-*` artifacts (docs-only `merge_group` runs) OR runs where all uploaded zips are valid `suite-timings.tsv` files without a qualifying row for `debug-probe-residue.test.sh` (partial upload or skipped/failed row) are skipped as non-qualifying (fail-safe -> `exit 2` if `< 5` qualifying runs). API failures, corrupt zips, or zips missing `suite-timings.tsv` exit `3` (`CANNOT ESTABLISH`).
     - Requires `MIN_RUNS=5` qualifying runs (`< 5` -> `exit 2`, `NOT YET`). Exits `1` (`FAIL`) if any of the 5 sampled runs exceeds `CAP_MS=10000`; exits `0` (`PASS`) only when all 5 sampled runs are `<= 10000 ms`, printing all 5 run IDs, durations, median, and max.
     - Carries a `RETIREMENT:` header enumerating all 5 sites (probe `.sh`, `.test.sh`, `scripts/test-all.sh` line, `scripts/suite-durations.tsv` row, `scripts/suite-shard-legs.tsv` row) and `git grep debug-probe-residue-budget` re-census.
   - Create `scripts/followthroughs/debug-probe-residue-budget-13882.test.sh` running the probe under `trap '' PIPE`, stubbing **only `gh`** (stdin-draining on error arms, avoiding `PRODUCER_JOIN` / `PJ_TRIPLES`), writing fixtures directly to `"$FIXTURE_DIR/..."` (zero `fixture-relative-assert` sites), using `\ttmp_delta=0` in column 3 of PASS fixtures, with ADR-193 instrument self-test + `[FATAL] accounting` (unquoted `$((pass + fail))`) + `MIN_CASES` directly above standalone multi-line `if`.
   - Register `run_suite "scripts/followthroughs/debug-probe-residue-budget-13882" bash scripts/followthroughs/debug-probe-residue-budget-13882.test.sh` in `scripts/test-all.sh` immediately above `scripts/lint-cve-safe-status-live` and run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (leaving row 238 `9449<tab>measured` byte-identical).

## Technical Approach

### Implementation Phases

#### Phase 1: Two-Stage Prefilter & Extended Controls in `plugins/soleur/test/debug-probe-residue.test.sh`

1. Update header comments (`ASSEMBLY`, `ANTI-VACUITY`) to document the two-stage `LC_ALL=C` fixed-string prefilter, `--no-color`, `--literal-pathspecs`, chunked Stage 2, fail-closed Stage 1 exit handling, and binary-file P2 behavior (avoiding any literal four-hex tag or emit-form `SOLEUR_*DEBUG` token in comments or code).
2. Add `P1_PREFILTER='[DEBUG-'`, `P2_PREFILTER='DEBUG'`, and `CHUNK_SIZE="${CHUNK_SIZE:-500}"` constants beside `P1_RE`/`P2_RE`, plus a concise comment noting the superset invariant (any future widening of `P1_RE`/`P2_RE` must remain a subset of its Stage 1 literal and case sensitivity).
3. Update `scan()` to `scan <label> <pre-flags> <pre-literal> <stage2-flags> <regex> [<line-exclude>]`:

   ```bash
   scan() { # <label> <pre-flags> <pre-literal> <stage2-flags> <regex> [<line-exclude>]
     local label="$1" pre_flags="$2" pre_lit="$3" flags="$4" re="$5" lx="${6:-}"
     local pre_fd="" pre_pid="" pre_rc=0
     local -a candidates=()
     exec {pre_fd}< <(LC_ALL=C git grep --no-color -z -F "$pre_flags" -e "$pre_lit" -- . "$EXCLUDE")
     pre_pid=$!
     mapfile -d '' -t candidates <&"$pre_fd"
     exec {pre_fd}<&-
     wait "$pre_pid" || pre_rc=$?
     if [[ "$pre_rc" -gt 1 ]]; then
       printf '[FATAL] %s (stage 1): git grep exited %d -- a tool error, not a verdict.\n' "$label" "$pre_rc" >&2
       exit 2
     fi
     if [[ "$pre_rc" -eq 1 ]]; then
       return 1
     fi
     if [[ "${#candidates[@]}" -eq 0 ]]; then
       printf '[FATAL] %s (stage 1): git grep exited 0 with zero candidate paths.\n' "$label" >&2
       exit 2
     fi

     local hits="" offset=0 chunk_hits="" chunk_rc=0
     local -a chunk=()
     for (( offset = 0; offset < ${#candidates[@]}; offset += CHUNK_SIZE )); do
       chunk=( "${candidates[@]:offset:CHUNK_SIZE}" )
       chunk_rc=0
       chunk_hits="$(LC_ALL=C git --literal-pathspecs grep --no-color "$flags" -e "$re" -- "${chunk[@]}")" || chunk_rc=$?
       if [[ "$chunk_rc" -gt 1 ]]; then
         printf '[FATAL] %s (stage 2): git grep exited %d -- a tool error, not a verdict.\n' "$label" "$chunk_rc" >&2
         exit 2
       fi
       if [[ "$chunk_rc" -eq 0 && -n "$chunk_hits" ]]; then
         hits="${hits:+${hits}$'\n'}${chunk_hits}"
       fi
     done

     [[ -n "$hits" ]] || return 1
     if [[ -n "$lx" ]]; then
       local grep_rc=0
       hits="$(printf '%s\n' "$hits" | LC_ALL=C grep -vE "$lx")" || grep_rc=$?
       if [[ "$grep_rc" -gt 1 ]]; then
         printf '[FATAL] %s (exclude): grep -vE exited %d -- a tool error, not a verdict.\n' "$label" "$grep_rc" >&2
         exit 2
       fi
       [[ -n "$hits" ]] || return 1
     fi
     printf '%s\n' "$hits" | sed "s|^|  residue ($label): |"
     return 0
   }
   ```

4. Update Row 1 (`scan "predicate 1" -li "$P1_PREFILTER" -liE "$P1_RE"`) and Row 2 (`scan "predicate 2" -l "$P2_PREFILTER" -nE "$P2_RE" "$P2_LINE_EXCLUDE"`).
5. Refactor `ctrl_hits()` to route directly through `scan()`, keep output newline-delimited, fail closed on `scan_rc > 1`, and scope `:[0-9]+:.*$` stripping strictly to P2 (`-nE`, non-empty `$lx`):

   ```bash
   ctrl_hits() { # <pre-flags> <pre-literal> <stage2-flags> <regex> [<line-exclude>]
     local lx="${5:-}" raw="" scan_rc=0
     raw="$(cd "$CTRL_ROOT" && scan "ctrl" "$@")" || scan_rc=$?
     if [[ "$scan_rc" -gt 1 ]]; then
       printf '[FATAL] ctrl_hits: scan exited %d\n' "$scan_rc" >&2
       exit 2
     fi
     [[ "$scan_rc" -eq 0 ]] || return 0
     if [[ -n "$lx" ]]; then
       printf '%s\n' "$raw" \
         | sed -E 's/^  residue \([^)]*\): //; s/^Binary file (.*) matches$/\1/; s/:[0-9]+:.*$//' \
         | LC_ALL=C sort -u
     else
       printf '%s\n' "$raw" \
         | sed -E 's/^  residue \([^)]*\): //; s/^Binary file (.*) matches$/\1/' \
         | LC_ALL=C sort -u
     fi
   }
   ```

6. Stage `CTRL_ROOT` fixtures in explicit phases (keeping all `git -C "$CTRL_ROOT"` and redirections inline against `"$CTRL_ROOT"` so `fixture-scan.py` stays at `0` sites) and bump `MIN_CASES` directly above its standalone multi-line `if` from `6` to `10`:
   - **Phase A initial commit:** 11 P2 emit positives + `p-tag.ts` (uppercase tag) + `p-tag-lower.ts` (lowercase tag) + permanent negatives (`n-env-read.ts`, `knowledge-base/notes/n-quoted-tag.md`, `z-noncanonical-debug.ts` containing bare `DEBUG` and `[DEBUG-xyz]` non-hex text).
     - **Row 4 (through `scan()`):** P2 names exactly the 11 positive emit forms and not `n-env-read.ts` / `z-noncanonical-debug.ts`.
     - **Row 5 (through `scan()`):** P1 names exactly `p-tag-lower.ts` and `p-tag.ts`, and not `knowledge-base/notes/n-quoted-tag.md` / `z-noncanonical-debug.ts`.
   - **Phase B commit:** Add `p-nul-p1.ts` (`printf 'hdr\0\nconst t = "%s";\n' "$TAG_LOWER"` — NUL byte on line 1, probe on line 2), `p-nul-p2.sh` (`printf 'hdr\0\necho "%s"\n' "$M"`), `p-diffattr.ts` (both tag and emit), and `.gitattributes` (`p-diffattr.ts -diff`).
     - **Row 6 (ADR-230 NUL-byte & `-diff` invariants):** `scan()` catches `p-nul-p1.ts` + `p-diffattr.ts` for P1 and `p-nul-p2.sh` + `p-diffattr.ts` for P2 (proving no `-I` on Stage 1 or Stage 2).
   - **Phase C commit:** Add `:(top)p-meta.ts`, `p-glob[1].ts`, `-p-dash.ts`, and `p-space name.ts` (each carrying both tag and emit), set `git -C "$CTRL_ROOT" config color.ui always`.
     - **Row 7 (metacharacter paths & `color.ui=always`, related issue `#13608`):** Under local `color.ui=always`, `scan()` catches all 4 metacharacter files for both P1 and P2 AND still excludes `n-env-read.ts` (killing `--no-color` removal on EITHER Stage 1 or Stage 2 and `--literal-pathspecs` removal on Stage 2). Then unset `color.ui`.
   - **Row 8 (Stage 1 fail-closed tool error):** Run `( cd "$CTRL_ROOT" && scan "control err" --not-a-real-flag "$P1_PREFILTER" -liE "$P1_RE" )` capturing stderr and rc; assert BOTH `rc -eq 2` AND stderr matches `git grep exited (129|[2-9]|[1-9][0-9]+)` (so swallowing `wait "$pre_pid"` via `|| true` fails instead of hitting the `pre_rc == 0 && empty` diagnostic).
   - **Row 9 (Stage 2 chunk boundary):** Run `CHUNK_SIZE=4` in a subshell over `CTRL_ROOT` (where `z-noncanonical-debug.ts` sorts last so the final chunk returns `chunk_rc=1` after earlier matching chunks) and assert exact parity of P1 and P2 hit sets against `CHUNK_SIZE=500`.
   - **Row 10 (negatives-only Stage 1 -> Stage 2 CLEAN):** Remove every positive file + `.gitattributes` via `git --literal-pathspecs -C "$CTRL_ROOT" rm -q -f -- "${POSITIVE_FILES[@]}"`, commit, and assert `ctrl_scan` returns `rc 1/1` with `n-env-read.ts`, `knowledge-base/notes/n-quoted-tag.md`, and `z-noncanonical-debug.ts` still tracked (proving Stage 1 produces candidates and Stage 2 filters them CLEAN for both P1 and P2).
7. Verify locally:
   - `bash plugins/soleur/test/debug-probe-residue.test.sh` (10 passed, 0 failed; record local `time` real/user CPU and Stage 1 candidate counts as informational evidence).
   - `bash scripts/guard-vacuity-floor.test.sh` (`FIRES` and `CONSERVING`), `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `python3 scripts/lint-shell-capture-exit.py`, `python3 scripts/lint-trap-tempfile-ownership.py`, `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash plugins/soleur/test/fixture-env-adoption.test.sh`.

#### Phase 2: Post-Merge 5-Run `merge_group` Follow-Through Probe & Unit Suite

1. Create `scripts/followthroughs/debug-probe-residue-budget-13882.sh` (`chmod +x`):
   - `#!/usr/bin/env bash` + `set -uo pipefail`, immediately followed by the Rule A xtrace refusal block (`PROLOGUE_MAX_CMDS = 0`, checking `${GH_TOKEN:+x}${GITHUB_TOKEN:+x}${GH_ENTERPRISE_TOKEN:+x}`, printing `[FATAL]` to stderr and exiting `78`).
   - Header documents purpose, exit contract (`0=PASS`, `1=FAIL`, `2=NOT YET`, `3=CANNOT ESTABLISH`, `78=xtrace refusal`), credential posture (`secrets=GH_TOKEN`, read-only `actions:read` + `pull-requests:read`), `SOLEUR_FT_EARLIEST`, and `RETIREMENT:` footprint (all 5 sites + `git grep debug-probe-residue-budget` re-census).
   - Tool/env checks without `${VAR:?}`: `GH_TOKEN`, `gh`, `jq`, `python3`.
   - Strict ISO-8601 UTC (`^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$`) + `iso_epoch` calendar validation on `SOLEUR_FT_EARLIEST` (`exit 2` if invalid).
   - PR `#14120` merge-gate: `gh api "repos/$REPO/pulls/$PR_NUM"` (with `PR_NUM=14120`):
     - API failure -> `exit 3` (`CANNOT ESTABLISH`).
     - `.merged_at == null` and `.state == "open"` -> `exit 2` (`NOT YET: PR #14120 not yet merged`).
     - `.merged_at == null` and `.state != "open"` -> `exit 3` (`CANNOT ESTABLISH: PR #14120 closed without merge`).
     - Otherwise `MERGED_AT_EPOCH="$(iso_epoch "$merged_at")"` and `EFFECTIVE_CUTOFF` = `max(CUTOFF_EPOCH, MERGED_AT_EPOCH)`.
   - `WORK="$(mktemp -d)"`, guarded with `case "$WORK" in /?*) : ;; *) echo "CANNOT ESTABLISH: mktemp failed" >&2; exit 3 ;; esac`, plus `trap 'rm -rf -- "$WORK"' EXIT`.
   - Best-effort preferred leg lookup from `MANIFEST="$HERE/../suite-shard-legs.tsv"`: extract 1-based leg `k` for `plugins/soleur/test/debug-probe-residue.test.sh` -> `PREFERRED_ART="suite-timings-scripts-$((k - 1))"` (empty if unavailable).
   - Fetch completed/success `merge_group` runs (`repos/$REPO/actions/workflows/$WORKFLOW/runs?event=merge_group&status=completed&per_page=100`, URL params only, no `-f`) strictly after `EFFECTIVE_CUTOFF`.
   - For each run: fetch paginated artifacts (`gh api --paginate "repos/$REPO/actions/runs/$id/artifacts?per_page=100" | jq -s --arg pref "$PREFERRED_ART" '[.[].artifacts[] | select(.name | test("^suite-timings-scripts-[0-9]+$")) | {id: .id, name: .name}] | sort_by([(.name != $pref), (.name | ltrimstr("suite-timings-scripts-") | tonumber)])'`). If length is `0`, skip run (docs-only `merge_group`).
   - Download each artifact zip in preferred-first order and run Python to extract `plugins/soleur/test/debug-probe-residue.test.sh` from `suite-timings.tsv`:
     - Missing `suite-timings.tsv` or corrupt zip -> `CANNOT-READ` -> `exit 3`.
     - Found row with `len(f) >= 2`, `f[1].isdigit()`, and (`len(f) == 2` or `f[2] == ""` or `f[2].startswith("tmp_delta=")`) -> record `ms = int(f[1])`, break out of artifact loop for this run.
     - Found row with `skip=*`, `FAIL`, `KILLED`, `TRIPWIRE`, or any other non-`tmp_delta=` verdict -> mark run non-qualifying (`SKIP-ROW`), break out of artifact loop and skip run.
     - Row not found in any uploaded zip -> skip run as non-qualifying (partial shard upload).
   - Stop collecting once `qualifying == 5` (`MIN_RUNS=5`).
   - If `qualifying < 5` -> `exit 2` (`NOT YET`). Compute sorted median and max across the 5 sampled durations; if any sampled run `> 10000` (`CAP_MS=10000`) -> `exit 1` (`FAIL`) naming all 5 runs, median, max, and breaching run(s); else `exit 0` (`PASS`) naming all 5 runs, median, and max.
2. Create `scripts/followthroughs/debug-probe-residue-budget-13882.test.sh` (`chmod +x`):
   - Runs probe under `trap '' PIPE` (CI ignored-SIGPIPE fidelity).
   - Stubs **only `gh`** on `PATH` (never `jq`/`sed`/`awk`/`python3`, avoiding `PRODUCER_JOIN` / `PJ_TRIPLES`), drains stdin on error arms (`[ -t 0 ] || cat >/dev/null`), logs unexpected argv with exit `64`.
   - Writes every fixture directly under `"$FIXTURE_DIR/..."` (where `FIXTURE_DIR="$WORK/fx"`, `WORK="$(mktemp -d)"`, guarded by `case "$WORK" in /?*)`) — never `> "$out"` on positional `$1` (`fixture-relative-assert` = `0` sites).
   - PASS fixtures carry live 3-column rows (`plugins/soleur/test/debug-probe-residue.test.sh\t<ms>\ttmp_delta=0`).
   - Instrument self-test (`pass()`/`fail()` direction), `[FATAL] accounting` with unquoted `$((pass + fail))` BEFORE `MIN_CASES=<N>` directly above standalone multi-line `if`.
   - Covers: PASS boundary (`[820, 1450, 2100, 10000, 990]` + preferred-leg 5-download count check via `calls.log`), FAIL slow-VM spike (`10001 ms`), PR open/unmerged (`rc 2`), PR closed/unmerged (`rc 3`), run between `SOLEUR_FT_EARLIEST` and `merged_at` ignored (`rc 2`), `< 5` qualifying runs (`rc 2`), docs-only run (0 artifacts) skipped (`rc 2`), partial-leg upload (target row absent across zips) skipped (`rc 2`), `skip=affected` and `FAIL` verdict rows ignored (`rc 2`), multi-leg fallback (target on non-preferred leg `suite-timings-scripts-11` -> found & PASS), unset/non-canonical/invalid-calendar `SOLEUR_FT_EARLIEST` (`now`, `2026-02-31T00:00:00Z` -> `rc 2`), unset `GH_TOKEN` (`rc 2`), `gh api` error / corrupt zip / missing `suite-timings.tsv` (`rc 3`), xtrace refusal (`bash -x` with `GH_TOKEN`, `GITHUB_TOKEN`, `GH_ENTERPRISE_TOKEN` -> `rc 78` with zero token leak in combined stdout/stderr). Assert exact exit code AND stdout summary line on every case.
3. Register in `scripts/test-all.sh`: add a single comment + `run_suite "scripts/followthroughs/debug-probe-residue-budget-13882" bash scripts/followthroughs/debug-probe-residue-budget-13882.test.sh` immediately above `run_suite "scripts/lint-cve-safe-status-live"` (satisfying `G2-anchor` and `registration-only`).
4. Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` and verify via `git diff scripts/suite-durations.tsv scripts/suite-shard-legs.tsv` that ONLY the new `scripts/followthroughs/debug-probe-residue-budget-13882` row was added and `plugins/soleur/test/debug-probe-residue.test.sh<tab>9449<tab>measured` is byte-identical.

#### Phase 3: Tracker Enrollment, Dry-Run & Verification Gates

1. Run local verification gates:
   - `bash scripts/followthroughs/debug-probe-residue-budget-13882.test.sh`
   - `bash scripts/lint-followthrough-varq-ban.sh`
   - `python3 scripts/lint-shell-trace-credential-refusal.py`
   - `bash scripts/test-all-fast-tier-budget.test.sh`
   - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
   - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
   - `bash scripts/guard-vacuity-floor.test.sh`
   - `bash scripts/lint-orphan-test-suites.sh`
   - `bash scripts/test-all.sh --affected`
2. Enroll `#13882` before PR ready:
   - Add `follow-through` label and append unfenced column-0 directive `<!-- soleur:followthrough script=scripts/followthroughs/debug-probe-residue-budget-13882.sh earliest=<PR-ready-UTC-ISO8601> secrets=GH_TOKEN -->` to `#13882` body (verifying no prior directive exists; note `followthrough-convention.md` worktree caveat if `.claude/hooks/follow-through-directive-gate.sh` checks main checkout). Because the probe gates on PR `#14120`'s `.merged_at` (`EFFECTIVE_CUTOFF = max(CUTOFF_EPOCH, MERGED_AT_EPOCH)`), `earliest=` never needs manual post-merge editing and never leaks pre-merge runs.
3. Push branch and execute live sweeper dry-run:
   - `gh workflow run scheduled-followthrough-sweeper.yml --ref feat-one-shot-13882-debug-probe-prefilter -f dry_run=true`
   - Inspect run log to confirm `#13882` executes `debug-probe-residue-budget-13882.sh` and returns deterministic `exit=2` (`NOT YET: PR #14120 not yet merged`) cleanly with zero errors.
4. Keep PR body using `Ref #13882` (NOT `Closes #13882`) and citing parent epic `#11556` / related issue `#13608` without `Ref #` prefixes so `.claude/hooks/ship-soak-followthrough-gate.sh` checks only `#13882` (enrolled) and passes cleanly.

## Files to Create

- `scripts/followthroughs/debug-probe-residue-budget-13882.sh` — post-merge 5-run `merge_group` timing probe verifying every sampled run of `plugins/soleur/test/debug-probe-residue.test.sh` after PR `#14120` merges stays `<= 10,000 ms` (CTO ruling Item 2, Option 2B).
- `scripts/followthroughs/debug-probe-residue-budget-13882.test.sh` — hermetic fixture suite for the follow-through probe (ADR-193 floor & conservation, `trap '' PIPE`, stdin-draining `gh`-only stubs, 3-column `tmp_delta=` fixtures).

## Files to Edit

- `plugins/soleur/test/debug-probe-residue.test.sh` — implement Option B two-stage `LC_ALL=C` fixed-string prefilter (`[DEBUG-` for P1, `DEBUG` for P2), `--no-color`, `--literal-pathspecs`, chunked Stage 2, fail-closed Stage 1 exit checking, and route/extend phased synthetic controls through `scan()` (bumping `MIN_CASES` from `6` to `10`).
- `scripts/test-all.sh` — register `run_suite "scripts/followthroughs/debug-probe-residue-budget-13882" bash scripts/followthroughs/debug-probe-residue-budget-13882.test.sh` immediately above `scripts/lint-cve-safe-status-live`.
- `scripts/suite-durations.tsv` — incremental manifest update ONLY via `python3 scripts/regenerate-shard-manifest.py --incremental --write` (adds new probe suite row; row 238 `plugins/soleur/test/debug-probe-residue.test.sh<tab>9449<tab>measured` remains byte-identical).
- `scripts/suite-shard-legs.tsv` — incremental manifest update ONLY via `python3 scripts/regenerate-shard-manifest.py --incremental --write` (assigns leg for the new probe suite; `plugins/soleur/test/debug-probe-residue.test.sh<tab>6` remains untouched).

## Open Code-Review Overlap

Checked `gh issue list --label code-review --state open --limit 200` against all 6 planned files:

- `plugins/soleur/test/debug-probe-residue.test.sh`: **None**. (Note: open non-`code-review` issue `#13608` lists `debug-probe-residue.test.sh` among 7 scripts needing `--no-color` on `git grep -l`; this PR satisfies `#13608` for `debug-probe-residue.test.sh` while leaving `#13608` open for the remaining 6 files.)
- `scripts/test-all.sh`: `#7942` (*Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate*) — **Acknowledge**: unrelated pre-existing `*.mutation.sh` naming/glob issue; this PR only appends one `run_suite` registration line for the new follow-through test suite.
- `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `scripts/followthroughs/debug-probe-residue-budget-13882.sh`, `scripts/followthroughs/debug-probe-residue-budget-13882.test.sh`: **None**.

## Alternative Approaches Considered

| Alternative | Verdict | Why rejected |
|---|---|---|
| Option A: Single shared UTF-8 `git grep -F -li -e 'DEBUG'` prefilter | Rejected (CTO Item 1) | Matches 538 files (includes large files with lowercase `debug`); measured `6.28 s`–`20.19 s` locally, failing to guarantee `<= 10 s` on slow CI VMs. |
| Option C: P2 two-pattern `git grep -F -l -e 'SOLEUR_' --and -e 'DEBUG'` | Rejected (CTO Item 1) | `--and` disables git's single-pattern fast path, burning 3.8× more Stage 1 user CPU (`0.84 s` vs `0.22 s`) for zero correctness benefit over Option B. |
| Option D: `LC_ALL=C` alone without prefilter | Rejected (CTO Item 1) | Still runs ERE across all 9,785 files (`1.58 s`–`3.47 s` CPU), offers far less slow-VM headroom, and violates `#13882` Exit Criterion 1. |
| Option 2A: PR-verified direct `Closes #13882` without follow-through probe | Rejected (CTO Item 2) | A single pre-merge PR run cannot prove a 5-run `merge_group` median and slow-VM tail `<= 10 s` against 40–60% slow-VM variance. |
| Option 2C: Hand-edit `scripts/suite-durations.tsv` row 238 to `src=estimate` | Rejected (CTO Item 2) | Violates ADR-242 Amendment 2026-11-26; `measured -> estimate` is flagged as a downgrade by `regenerate-shard-manifest.py` and unnecessary because `9449 <= 10000`. |

## User-Brand Impact

- **If this lands broken, the user experiences:** Internal CI guard regressions — either a false-CLEAN prefilter allowing temporary `[DEBUG-<hex4>]` or `SOLEUR_*DEBUG` probes to ship into tracked plugin/webapp code (potentially leaking diagnostic values to logs, CWE-532 per ADR-230), or a broken `test-scripts` / local `--affected` gate blocking contributor PRs.
- **If this leaks, the user's workflow is exposed via:** A bypassed residue guard allowing temporary debug log lines to survive into deployed web-platform or plugin releases; no direct user PII, credential store, auth boundary, or billing surface is modified by this PR.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** This change optimizes an internal bash CI guard and adds a read-only GitHub Actions timing probe with no customer-facing runtime surface, authentication path, or user data store; `aggregate pattern` or `single-user incident` would over-classify an internal test-speedup change.

*Scope-out override:* `threshold: none, reason: edits touch only internal CI test scripts under plugins/soleur/test/ and scripts/followthroughs/ plus shard manifest registration, with zero end-user runtime or regulated-data surface.`

## Observability

```yaml
liveness_signal:
  what: "CI test-scripts (6/12) execution of plugins/soleur/test/debug-probe-residue.test.sh emitting suite-timings.tsv row + daily scheduled-followthrough-sweeper.yml run grading #13882"
  cadence: "per-PR and per-merge_group for test-scripts; daily at 18:00 UTC for scheduled-followthrough-sweeper.yml"
  alert_target: "PR / merge_group required `test` status check and GitHub issue #13882 sweeper comment"
  configured_in: ".github/workflows/ci.yml and .github/workflows/scheduled-followthrough-sweeper.yml"

error_reporting:
  destination: "GitHub Actions job logs (test-scripts leg and scheduled-followthrough-sweeper) plus #13882 issue comment on FAIL/CANNOT ESTABLISH"
  fail_loud: "debug-probe-residue.test.sh prints `[FATAL]` to stderr and exits 2 on git grep tool error (rc > 1) or exits 1 on residue/floor violation; debug-probe-residue-budget-13882.sh exits 1 (FAIL) on any sampled run > 10000 ms and exits 3 (CANNOT ESTABLISH) on API/zip/parse errors"

failure_modes:
  - mode: "Stage 1 or Stage 2 git grep tool error (rc > 1)"
    detection: "wait $pre_pid / chunk_rc > 1 check prints `[FATAL]` to stderr and exits 2, failing test-scripts"
    alert_route: "CI required `test` check blocks PR/merge_group"
  - mode: "Slow-VM runtime spike > 10,000 ms post-merge"
    detection: "scripts/followthroughs/debug-probe-residue-budget-13882.sh exits 1 on 5-run merge_group sample"
    alert_route: "scheduled-followthrough-sweeper.yml posts FAIL comment on #13882 and leaves issue open"
  - mode: "Prefilter false-negative on NUL-byte, -diff, metacharacter path, or color.ui=always"
    detection: "In-suite synthesized control rows 4-10 in plugins/soleur/test/debug-probe-residue.test.sh fail on every run"
    alert_route: "Local --affected and CI test-scripts fail immediately"

logs:
  where: "GitHub Actions run logs and suite-timings-scripts-* workflow artifacts (ci.yml) plus scheduled-followthrough-sweeper.yml run logs"
  retention: "GitHub Actions default 90-day log/artifact retention"

discoverability_test:
  command: "grep -F plugins/soleur/test/debug-probe-residue.test.sh scripts/suite-durations.tsv"
  expected_output: "plugins/soleur/test/debug-probe-residue.test.sh"
```

## Guard Contract

### Guard 1 — Debug probe residue prefiltered scan (`plugins/soleur/test/debug-probe-residue.test.sh`)

**Property.** No tracked file outside `knowledge-base/**/*.md` containing a `[DEBUG-<hex4>]` tag (either case) or emitting a `SOLEUR_[A-Z_]*DEBUG` marker on any listed call-form (excluding `process.env.SOLEUR_[A-Z_]*DEBUG` reads) passes CLEAN, regardless of NUL bytes, `-diff` gitattributes, pathspec metacharacters, `color.ui=always`, or candidate count exceeding a single Stage 2 chunk.

**Assembly.** Both tree-wide predicates (`Row 1` for `P1_RE`, `Row 2` for `P2_RE` + `P2_LINE_EXCLUDE`) AND every positive/negative in-suite control (`ctrl_hits`, `ctrl_scan`, rows 4–10) flow through the single `scan()` chokepoint in `plugins/soleur/test/debug-probe-residue.test.sh`, executing Stage 1 (`LC_ALL=C git grep --no-color -z -F`) -> fail-closed `wait "$pre_pid"` exit verification (`rc > 1 -> exit 2`) -> chunked Stage 2 (`LC_ALL=C git --literal-pathspecs grep --no-color`) -> `LC_ALL=C grep -vE` exclusion; backed by `population` vs `predicate_scope` index checks (`git ls-files`), `[FATAL] accounting`, `MIN_CASES` (adjacent literal), and `MIN_POPULATION` (default `2500`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `-I` to Stage 1 or Stage 2 `git grep` in `scan()` (ADR-230 NUL-byte / `-diff` regression) | RED (Row 6 fails on `p-nul-p1.ts`, `p-nul-p2.sh`, `p-diffattr.ts`) |
| 2 | Drop `--no-color` from Stage 1 or Stage 2 `git grep`, or drop `--literal-pathspecs` from Stage 2 `git grep` | RED (Row 7 fails on metacharacter filenames or `n-env-read.ts` exclusion under local `color.ui=always`) |
| 3 | Replace `wait "$pre_pid" \|\| pre_rc=$?` with `wait "$pre_pid" \|\| true` so Stage 1 tool errors (`rc=129`) are swallowed into `pre_rc=0` | RED (Row 8 asserts `rc == 2` AND stderr matches `git grep exited (129\|[2-9]\|[1-9][0-9]+)`, catching swallowed `pre_rc=0`) |
| 4 | Mutate Stage 2 chunk loop to stop after chunk 1 OR overwrite accumulated hits/rc when the final chunk (`z-noncanonical-debug.ts`) exits `1` (second-member / trailing-clean-chunk defect) | RED (Row 9 with `CHUNK_SIZE=4` fails when positive files in chunks 2..N are dropped) |
| 5 | Harness mutation: neuter `bad()` so it stops incrementing `fail`, or delete a control row without updating `MIN_CASES` | RED (instrument self-test / `[FATAL] accounting` / `MIN_CASES` floor exits 1 directly via `printf >&2`) |
| 6 | Must-PASS non-canonical input: synthesized repo with only `n-env-read.ts`, `knowledge-base/notes/n-quoted-tag.md`, and `z-noncanonical-debug.ts` (bare uppercase `DEBUG` and `[DEBUG-xyz]` non-hex text) | PASS (Stage 1 yields candidates for both P1 and P2, Stage 2 returns CLEAN rc 1/1) |

### Guard 2 — Post-merge 5-run `merge_group` fast-tier budget probe (`scripts/followthroughs/debug-probe-residue-budget-13882.sh` + `.test.sh`)

**Property.** `scripts/followthroughs/debug-probe-residue-budget-13882.sh` exits `0` (authorizing sweeper auto-close of `#13882`) if and only if PR `#14120` is merged AND at least 5 completed, successful `merge_group` runs of `ci.yml` strictly after `max(SOLEUR_FT_EARLIEST, PR #14120 merged_at)` each carry a valid non-skipped/non-failed `suite-timings.tsv` duration row for `plugins/soleur/test/debug-probe-residue.test.sh` and every one of the 5 sampled runs is `<= 10,000 ms`.

**Assembly.** Every live sweeper run dispatches `scripts/followthroughs/debug-probe-residue-budget-13882.sh` via `scripts/sweep-followthroughs.sh` (using `#13882`'s column-0 unfenced directive with `secrets=GH_TOKEN` and `SOLEUR_FT_EARLIEST`); the script's single verdict path enforces Rule A xtrace refusal (`exit 78`), ISO-8601 cutoff validation (`exit 2`), PR `#14120` merge-gate (`exit 2` open / `exit 3` closed-unmerged), paginated `gh api` preferred-leg-first artifact fetch (`exit 3` on API/zip/parse failure), 3-column `suite-timings.tsv` grading, and 5-run `<= 10000 ms` gating (`exit 0` vs `exit 1` vs `exit 2`). Verified offline by `scripts/followthroughs/debug-probe-residue-budget-13882.test.sh` (registered in `scripts/test-all.sh`) under `trap '' PIPE` with stdin-draining `gh`-only stubs and ADR-193 accounting/floor checks.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change `CAP_MS=10000` to `CAP_MS=60000` (or check only median instead of every sampled run) so 4 fast runs + 1 `10001 ms` slow-VM spike passes | RED (FAIL slow-VM spike test arm expects exit 1, gets exit 0) |
| 2 | Remove `MIN_RUNS=5` guard or skip PR `#14120` `merged_at` cutoff (vacuous dispatch on `< 5` runs or pre-merge `merge_group` contamination) | RED (NOT YET `< 5` runs, open-PR, and pre-merge-run arms expect exit 2, get exit 0) |
| 3 | Stop scanning `suite-timings-scripts-*` artifacts after the preferred leg when the target row moved to another leg (second-member / non-first leg defect) | RED (multi-leg fallback fixture arm where target sits in `suite-timings-scripts-11` fails) |
| 4 | Harness mutation: remove `fail()` increment or delete a test case without updating `MIN_CASES` in `debug-probe-residue-budget-13882.test.sh` | RED (ADR-193 self-test / `[FATAL] accounting` / `MIN_CASES` exits 1 directly) |
| 5 | Must-PASS non-canonical input: PR `#14120` merged + 5 post-merge runs with 3-column `\ttmp_delta=0` durations `[820, 1450, 2100, 10000, 990]` interspersed with 1 pre-merge `54648 ms` run (`SOLEUR_FT_EARLIEST < created_at <= merged_at`) and 1 docs-only run carrying zero `suite-timings-scripts-*` artifacts | PASS (pre-merge and docs-only runs ignored; boundary `10000 ms` and 3-column `tmp_delta=0` accepted; exits `0` with `PASS:` summary) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Apply a two-stage DEBUG prefilter to P2/P1 in debug-probe-residue while preserving ADR-230 no--I / NUL-byte scanning invariants." `[issue #13882]` | Phase 1 / `plugins/soleur/test/debug-probe-residue.test.sh` / Guard 1 | mapped |
| 2 | "Reduce the 5-run merge_group CI median and slow-VM tail so every sampled run stays <= 10 s, keeping plugins/soleur/test/debug-probe-residue.test.sh stably inside ALWAYS_ON_SUITES." `[issue #13882]` | Phase 1 (`LC_ALL=C` + Option B prefilter cutting CPU 149x) + Phase 2 (`scripts/followthroughs/debug-probe-residue-budget-13882.sh` 5-run `merge_group` verification probe) + Phase 3 (tracker enrollment & dry-run) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/test/debug-probe-residue.test.sh` (two-stage `LC_ALL=C` prefilter, chunked Stage 2, `--literal-pathspecs`, phased controls) | Asks 1–2 ("Apply a two-stage DEBUG prefilter to P2/P1 in debug-probe-residue while preserving ADR-230 no--I / NUL-byte scanning invariants." / "stays <= 10 s") | asked |
| `--no-color` on Stage 1 & Stage 2 `git grep` + `color.ui=always` control row | — | inferred — justification: safety invariant for two-stage `git grep -l -z` path piping (without `--no-color`, `color.ui=always` corrupts Stage 1 filenames and causes silent fail-open, per `2026-12-06-two-fixes-reopened-the-defects-they-were-written-to-close.md` and related issue `#13608`). |
| `scripts/followthroughs/debug-probe-residue-budget-13882.sh` & `.test.sh` | Ask 2 ("Reduce the 5-run merge_group CI median and slow-VM tail so every sampled run stays <= 10 s") | inferred — justification: binding CTO ruling Item 2 (Option 2B) + `followthrough-convention.md` / `.claude/hooks/ship-soak-followthrough-gate.sh` require automated post-merge 5-run `merge_group` verification before closing `#13882` (a single pre-merge PR run cannot sample 5 `merge_group` runs or rule out slow-VM spikes). |
| `scripts/test-all.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` (1 new `run_suite` line + `--incremental --write`) | — | inferred — justification: repo registration/totality contract (`scripts/lint-orphan-test-suites.sh`, `scripts-shard-manifest.test.sh`, `scripts-shard-totality.test.sh`) requires every new `scripts/followthroughs/*.test.sh` to be registered in `scripts/test-all.sh` and seated in the shard TSVs via `--incremental --write`. |

### Split Assessment

- Subsystems touched: 2 — `plugins/soleur`, `scripts`
- Planned files: 6 | Estimated changed lines: ~420
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

<!-- founder-stated check: headless pipeline invocation from #13882 exit criteria -->

### Functional Requirements

- [ ] **AC-1 (Two-stage prefilter & locale — `plugins/soleur/test/debug-probe-residue.test.sh:scan()`):** Predicate 1 runs Stage 1 `LC_ALL=C git grep --no-color -z -F -li -e '[DEBUG-' -- . "$EXCLUDE"` and Predicate 2 runs Stage 1 `LC_ALL=C git grep --no-color -z -F -l -e 'DEBUG' -- . "$EXCLUDE"`, each passing NUL-delimited candidates to chunked (`CHUNK_SIZE=500`, resetting `chunk_rc=0` per iteration and accumulating without blank lines) Stage 2 `LC_ALL=C git --literal-pathspecs grep --no-color` regex checks and `LC_ALL=C grep -vE "$P2_LINE_EXCLUDE"` for Predicate 2 (returning `1` immediately when `$hits` is empty), with NO `-I` flag on any invocation.
- [ ] **AC-2 (Fail-closed Stage 1 & Stage 2 error handling — `plugins/soleur/test/debug-probe-residue.test.sh:scan()`):** Stage 1 declares `local pre_fd="" pre_pid="" pre_rc=0` and captures `git grep`'s exact exit code via `exec {pre_fd}< <(...)` + `wait "$pre_pid"`; any `rc > 1` in Stage 1, Stage 2, or `grep -vE` (or `pre_rc == 0` with zero candidate paths) prints `[FATAL]` (including `git grep exited <rc>` for Stage 1/2 errors) to stderr and exits `2`.
- [ ] **AC-3 (ADR-230, `#13608`, and chunk-boundary controls — `plugins/soleur/test/debug-probe-residue.test.sh`):** `ctrl_hits()` routes through `scan()` directly (newline-delimited output, fail-closed `scan_rc > 1`, P2-only `:[0-9]+:.*$` stripping), and phased in-suite controls verify: all 11 P2 positive emit forms + env-read negative, P1 uppercase/lowercase tags + `knowledge-base/**/*.md` exclusion, line-1 NUL-byte files + `-diff` `.gitattributes` files for both P1 and P2, metacharacter filenames (`:(top)p-meta.ts`, `p-glob[1].ts`, `-p-dash.ts`, `p-space name.ts`) + `n-env-read.ts` exclusion under local `git config color.ui always`, Stage 1 `rc > 1` fail-closed `exit 2` with `git grep exited (129|[2-9]|[1-9][0-9]+)` stderr check, multi-chunk Stage 2 (`CHUNK_SIZE=4` with `z-noncanonical-debug.ts` sorting last), and Row 10 cleanup via `git --literal-pathspecs rm` leaving `n-env-read.ts`, `knowledge-base/notes/n-quoted-tag.md`, and `z-noncanonical-debug.ts` CLEAN (`rc 1/1`). `MIN_CASES=10` sits directly above its standalone multi-line `if`, after `[FATAL] accounting` (unquoted `$((pass + fail))`).
- [ ] **AC-4 (Follow-through probe & unit suite — `scripts/followthroughs/debug-probe-residue-budget-13882.sh` & `.test.sh`):** Probe implements Rule A xtrace refusal (`exit 78`, checking `GH_TOKEN`/`GITHUB_TOKEN`/`GH_ENTERPRISE_TOKEN` before any non-`set`/`shopt` command), no banned `${VAR:?}`/`${VAR?}`, strict ISO-8601 + calendar validation on `SOLEUR_FT_EARLIEST`, PR `#14120` merge-gate (`EFFECTIVE_CUTOFF = max(CUTOFF_EPOCH, MERGED_AT_EPOCH)`, `exit 2` open / `exit 3` closed-unmerged), preferred-leg-first paginated `merge_group` (`per_page=100`) `suite-timings-scripts-*` artifact inspection (`MIN_RUNS=5`, `CAP_MS=10000`, live 3-column `tmp_delta=` parser skipping docs-only/partial/`skip=*`/`FAIL`/`KILLED`/`TRIPWIRE` runs), `RETIREMENT:` header, and passes its registered hermetic `.test.sh` (`trap '' PIPE`, stdin-draining `gh`-only stubs, direct `"$FIXTURE_DIR/..."` writes, ADR-193 floor + `[FATAL] accounting`).
- [ ] **AC-5 (Manifest & fast-tier integrity — `scripts/test-all.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`):** New `.test.sh` is registered in `scripts/test-all.sh` immediately above `scripts/lint-cve-safe-status-live` and seated via `python3 scripts/regenerate-shard-manifest.py --incremental --write`; `plugins/soleur/test/debug-probe-residue.test.sh` stays in `ALWAYS_ON_SUITES` (`scripts/lib/test-affected-paths.sh:231`) with row 238 (`9449<tab>measured`) byte-identical in `scripts/suite-durations.tsv`.
- [ ] **AC-6 (Tracker enrollment & dry-run — `#13882`):** Issue `#13882` carries label `follow-through` and an unfenced column-0 `<!-- soleur:followthrough script=scripts/followthroughs/debug-probe-residue-budget-13882.sh earliest=<PR-ready-UTC-ISO8601> secrets=GH_TOKEN -->` directive; live `gh workflow run scheduled-followthrough-sweeper.yml --ref feat-one-shot-13882-debug-probe-prefilter -f dry_run=true` executes the probe cleanly and logs deterministic `exit=2` (`NOT YET: PR #14120 not yet merged`); PR body uses `Ref #13882` (not `Closes #13882`).

### Non-Functional Requirements

- [ ] **NFR-1 (Deterministic candidate reduction & timing evidence):** Deterministically, Stage 1 narrows Stage 2's regex scan from full `predicate_scope` (`9,785` tracked files) to only files matching the fixed-string prefilter (`[DEBUG-` for P1, `DEBUG` for P2 — verified in `CTRL_ROOT` fixtures and `< 5%` of `predicate_scope` on the live tree). Local `time` (`real` / `user` CPU) and PR CI `suite-timings.tsv` duration are recorded as informational evidence (not ambient wall-clock flakiness gates); the binding `<= 10,000 ms` 5-run `merge_group` median and slow-VM tail verification is enforced by Guard 2 (`debug-probe-residue-budget-13882.sh`).
- [ ] **NFR-2 (Meta-guard & lint compliance):** All repo ratchets pass: `scripts/guard-vacuity-floor.test.sh`, `scripts/test-all-fast-tier-budget.test.sh`, `scripts/lint-followthrough-varq-ban.sh`, `python3 scripts/lint-shell-trace-credential-refusal.py`, `plugins/soleur/test/scripts-shard-manifest.test.sh`, `plugins/soleur/test/scripts-shard-totality.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, `scripts/lint-shell-capture-exit.py`, `scripts/lint-trap-tempfile-ownership.py`, `plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`, `plugins/soleur/test/fixture-env-adoption.test.sh`, and `scripts/lint-orphan-test-suites.sh`.
- [ ] **NFR-3 (Self-population & portability):** `plugins/soleur/test/debug-probe-residue.test.sh` and `scripts/followthroughs/debug-probe-residue-budget-13882.*` stay clean on `debug-probe-residue.test.sh` (no literal `[DEBUG-<hex4>]` or emit-form `SOLEUR_*DEBUG` in code or comments) and use only bash `>= 4.4` syntax compatible with CI's bash `5.2.21` (`ubuntu:24.04`).

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** Assessed and ruled by `soleur:engineering:cto` (Rule interface, 2026-12-13; persisted in `decision-challenges.md`) and reviewed by Architecture/SpecFlow, Simplicity/DevEx, and Deepen-Plan Specialist panels. Item 1 ruled Option B (`LC_ALL=C` + per-predicate fixed-string prefilters `-F -li '[DEBUG-'` / `-F -l 'DEBUG'` feeding chunked `--literal-pathspecs` Stage 2, cutting user CPU ~149× while preserving ADR-230 NUL-byte/`-diff` invariants). Item 2 ruled Option 2B (enroll 5-run `merge_group` follow-through probe via `scheduled-followthrough-sweeper.yml` gated on PR `#14120` merge, leave `suite-durations.tsv` row 238 untouched at `9449<tab>measured`, ship with `Ref #13882`). No Marketing, Operations, Product/UX, Legal, Sales, Finance, or Support surface is touched (Product/UX Gate: `NONE`, mechanical UI-surface override checked against all 6 planned paths with 0 matches).

## Test Scenarios

### Guard 1 — `plugins/soleur/test/debug-probe-residue.test.sh` (`unit` / `integration`)

1. **`unit` (ADR-230 NUL-byte & `-diff` parity):** Given a synthesized git repo containing `p-nul-p1.ts` (line-1 `\0` + line-2 lowercase tag), `p-nul-p2.sh` (line-1 `\0` + line-2 `echo "$M"` where `M` is assembled at runtime via `"SOLEUR_PROBE_DEB""UG"`), and `p-diffattr.ts` (marked `-diff` in `.gitattributes`, carrying both probes), when `scan()` runs for P1 and P2, then both predicates report all three files as residue (rc `0`).
2. **`unit` (pathspec metacharacters + `color.ui=always`, related issue `#13608`):** Given local `git config color.ui always` in `CTRL_ROOT` and tracked probe files named `:(top)p-meta.ts`, `p-glob[1].ts`, `-p-dash.ts`, and `p-space name.ts` alongside `n-env-read.ts`, when `scan()` runs for P1 and P2, then `--no-color` and `--literal-pathspecs` preserve every filename verbatim, both predicates report all 4 probe files (rc `0`), and `n-env-read.ts` stays excluded.
3. **`unit` (Stage 1 fail-closed tool error):** Given an invalid `git grep` flag (`--not-a-real-flag`) passed to `scan()`, when Stage 1 exits `> 1` (`129`), then `scan()` exits `2` AND writes stderr matching `git grep exited (129|[2-9]|[1-9][0-9]+)` (distinct from the `pre_rc == 0 && empty` diagnostic).
4. **`unit` (chunked Stage 2 parity):** Given `CHUNK_SIZE=4` over `CTRL_ROOT` with >15 positive probe files and `z-noncanonical-debug.ts` sorting last (forcing a trailing non-matching chunk `chunk_rc=1`), when `scan()` runs for P1 and P2, then every positive file across all chunks is reported identically to `CHUNK_SIZE=500`.
5. **`unit` (non-canonical must-PASS negative controls):** Given Row 10's negatives-only `CTRL_ROOT` retaining `n-env-read.ts`, `knowledge-base/notes/n-quoted-tag.md`, and `z-noncanonical-debug.ts` (bare uppercase `DEBUG` and `[DEBUG-xyz]` non-hex text), when `scan()` runs for P1 and P2, then Stage 1 produces candidates for both predicates and Stage 2 returns CLEAN (`rc 1/1`).
6. **`integration` (differential equivalence & candidate reduction on real repo):** Given the real Soleur repository (`9,785` tracked files outside `knowledge-base/**/*.md`), when `bash plugins/soleur/test/debug-probe-residue.test.sh` runs, then all 10 rows pass (`10 passed, 0 failed`), Stage 1 candidate sets are `< 5%` of `predicate_scope`, and verdicts match unprefiltered `git grep` (`rc 1/1`).

### Guard 2 — `scripts/followthroughs/debug-probe-residue-budget-13882.test.sh` (`unit` / `integration`)

7. **`unit` (PASS boundary + preferred-leg efficiency):** Given PR `#14120` merged + 5 post-merge green `merge_group` runs with 3-column `\ttmp_delta=0` durations `[820, 1450, 2100, 10000, 990]` on preferred leg `suite-timings-scripts-5`, plus 1 pre-merge `54648 ms` run (`SOLEUR_FT_EARLIEST < created_at <= merged_at`) and 1 docs-only run (0 `suite-timings-scripts-*` artifacts), when the probe runs under `trap '' PIPE`, then it exits `0`, prints `PASS:` with all 5 run IDs, median `1450`, and max `10000`, and `calls.log` confirms only 5 zip downloads (preferred-leg-first).
8. **`unit` (FAIL slow-VM spike):** Given 4 runs at `900 ms` and 1 run at `10001 ms` (median `900 ms`, max `10001 ms`), when the probe runs, then it exits `1` and prints `FAIL:` naming the breaching run ID and `10001`.
9. **`unit` (PR merge-gate, NOT YET, skip/fail exclusion, & multi-leg fallback):** Given PR `#14120` open/unmerged (`rc 2`), closed/unmerged (`rc 3`), `< 5` qualifying post-merge runs (`rc 2`), partial-leg upload lacking target row (`rc 2`), `skip=affected` or `FAIL` verdict row (`rc 2`), unset/non-canonical/invalid-calendar `SOLEUR_FT_EARLIEST` (`now`, `2026-02-31T00:00:00Z` -> `rc 2`), or unset `GH_TOKEN` (`rc 2`), the probe returns the exact expected code; given target row moved to non-preferred leg `suite-timings-scripts-11`, the probe falls through and exits `0`.
10. **`unit` (CANNOT ESTABLISH & Rule A xtrace refusal):** Given a `gh api` failure (runs, PR, artifacts, or zip), unreadable/corrupt zip, or zip missing `suite-timings.tsv`, the probe exits `3` (`CANNOT ESTABLISH`); given `bash -x` with any of `GH_TOKEN`, `GITHUB_TOKEN`, or `GH_ENTERPRISE_TOKEN` set, the probe exits `78` with zero token values in combined stdout/stderr.
11. **`integration` (live sweeper branch dry-run):** Running `gh workflow run scheduled-followthrough-sweeper.yml --ref feat-one-shot-13882-debug-probe-prefilter -f dry_run=true` executes `debug-probe-residue-budget-13882.sh` for `#13882` and logs deterministic `exit=2` (`NOT YET: PR #14120 not yet merged`) cleanly with zero API/syntax errors.

## Dependencies & Risks

- **Bash version skew (local 5.3 vs CI 5.2.21):** Both `exec {fd}< <(...)`, `mapfile -d ''`, and `wait "$pid"` on process substitutions have been stable since bash `4.4`. Avoid any bash `5.3`-only features (`${| ...; }`).
- **Soak-followthrough PreToolUse hook trap (`.claude/hooks/ship-soak-followthrough-gate.sh`):** That hook scans unfenced PR body + linked plan for `(Ref|Tracks) #[0-9]+` and rejects any OPEN referenced issue lacking the `follow-through` label and directive. Mitigation: use `Ref #13882` ONLY for `#13882` (which IS enrolled), and cite `#11556` / `#13608` / `#13849` without `Ref #` / `Tracks #`.
- **Worktree directive-hook caveat (`followthrough-convention.md`):** Before running `gh issue edit 13882` to embed the directive, verify whether `.claude/hooks/follow-through-directive-gate.sh` resolves `script=` against the main checkout vs worktree (copying untracked script to main checkout temporarily only if required, and cleaning up before commit).
- **Shard manifest merge conflicts on `origin/main` sync:** Per `2026-12-10-shard-rebalance-bimodal-window-and-incremental-merge-sync.md`, if `origin/main` lands new suites before this PR merges, resolve `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` by taking `origin/main` and re-running `python3 scripts/regenerate-shard-manifest.py --incremental --write`.
- **Self-population hazard (ADR-230):** Never write a concrete 4-hex `[DEBUG-...]` tag or emit-form `SOLEUR_*DEBUG` literal in `debug-probe-residue.test.sh` or `debug-probe-residue-budget-13882.*` (including comments).
- **Sharp Edges note (`plan/SKILL.md` §2.6):** A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.

## References

- Target issue: `#13882` (enrolled tracker; ship with `Ref #13882`)
- Parent epic: `#11556`
- Prior shard rebalance: `#13849` / PR `#13877`
- Related `--no-color` issue: `#13608`
- Draft PR: `#14120`
- ADRs: `knowledge-base/engineering/architecture/decisions/ADR-230-temporary-debug-probes-are-debug-hex4-never-soleur-sentinels.md`, `ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md`, `ADR-193-anti-vacuity-floor-contract.md`
- Runbooks: `knowledge-base/engineering/operations/runbooks/followthrough-convention.md`, `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
- Precedent probe: `scripts/followthroughs/ci-leg-balance-9232.sh` & `.test.sh`
- Decision ledger: `knowledge-base/project/specs/feat-one-shot-13882-debug-probe-prefilter/decision-challenges.md`
