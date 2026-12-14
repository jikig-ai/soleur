---
title: "perf(ci): reduce tests/scripts/no-tofu-ssh-mutation runtime from 361.9s median to <= 180s"
type: perf
date: 2026-12-14
slug: perf-reduce-no-tofu-ssh-mutation-runtime
branch: feat-one-shot-13881-no-tofu-ssh-mutation-runtime
issue: 13881
priority: p2-medium
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# perf(ci): reduce tests/scripts/no-tofu-ssh-mutation runtime from 361.9s median to <= 180s

## Enhancement Summary

**Deepened on:** 2026-12-14
**Sections enhanced:** 6 (Proposed Solution, Implementation Phases, Guard Contract, Acceptance Criteria, Test Scenarios, Alternative Approaches)
**Research & review agents used:** `soleur:engineering:cto` (Rule interface T1–T3), `research` (Repo Research Analyst + Learnings Researcher), `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:performance-oracle`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:architecture-strategist`

### Key Improvements
1. **Closed 3 P0 false-negative security bypasses before writing code:** added `GIT_LITERAL_PATHSPECS=1` on Stage-2 `git grep --no-index -I`, `_grep_o_files`, `_show()`, and line 518 (Next.js `[id]`/`[...slug]` glob injection); added `-a --encoding none` (without `--crlf`) on Stage-1 `rg` (UTF-16 BOM transcoding & NUL-after-8KB parity); replaced invalid Rust regex `\Q--rehearsal-via\E` with `(?-u:--rehearsal""-via)`.
2. **Closed 5 P1 correctness & parity defects:** unified `os.lstat()` + memoized ancestor-symlink filtering across ALL tracked & untracked entries (fixing Row `G2-TSV-1`'s unstaged `rm -f` causing `rg rc=2` and tracked-file symlink/FIFO swaps); added `knowledge-base/**/*.{tf,tftest.hcl,tf.json,test.sh}` to Guard 2 census scanning; added `DIAL_EXEMPT` to Stage-2 Guard 2 Override filter; preserved 4 separate `DIAL_PATTERNS_{A,W,B,C}` Stage-2 passes for exact multi-match count parity; dropped `--no-messages` so `rc >= 2` errors fail loud with diagnostics.
3. **Improved speed & simplicity simultaneously (projected `~61 s` fast-VM median / `~116 s` slow-VM 1.86× max — 3.0× / 2.6× headroom):** replaced `W=4` static chunk subshells (which risked 16-thread oversubscription and `2000`-file batch doubling) with ONE foreground `rg --no-config -a --encoding none -j "$RG_THREADS"` batch loop (`-n 8000`, empirically `1.57×` faster than `4× -j 1`); replaced `$BACKUPS`/`cp -p` with `git -C "$COPY" checkout -q -- "${_MODIFIED_FILES[@]}"` (`~0.18 s` total, zero backup dir bugs) + `-c core.compression=0` on `git add -A`; consolidated `NO_TOFU_SCANNER=git` parity runs from 6× to 2× (`PARITY-baseline` + `PARITY-multi-red`, plus 150ms `SCAN-auto-fallback` on `$EMPTY`).
4. **Hardened Phase 3 follow-through probe & verification sweep:** enforced `set -uo pipefail`, `$ROOT/scripts/suite-durations.tsv` (CWD-independent + `lint-followthrough-varq-ban.sh` Rule 3 tracked), strict `exit 3` on absent/malformed `suite-durations.tsv` rows, exact doubled-sum median comparison, registration strictly before `scripts/lint-cve-safe-status-live` in `scripts/test-all.sh`, issue-body enrollment on `#13881`, and 4 additional coupled verification suites (`followthrough-exec-bit`, `guard-vacuity-floor`, `lint-orphan-test-suites`, `battery-tag-authorship`).

### New Considerations Discovered
- `knowledge-base/**` holds 16,764 files (vs 8,697 non-KB files); keeping `:(exclude)knowledge-base/**` on the main `git ls-files` plus a tiny scoped `knowledge-base/**/*.{tf,tftest.hcl,tf.json,test.sh}` census call avoids tripling enumeration cost while preserving 100% Guard 2 census parity.
- `SYM-file -> 0-byte file` was vacuous (a buggy symlink-following `rg` still passes on 0 bytes); replaced with non-vacuous `SYM-file-hit` (pointing to `test-no-tofu-ssh.sh`), `SYM-dangling`, `SYM-tracked-swap`, and `SYM-dir`.
- Under `CI=true`, `test-no-tofu-ssh-mutation.sh` must fail loud if `ripgrep` is absent rather than silently skipping `PARITY-*` and regressing back to ~360s.

> **Lane note:** No branch `spec.md` exists (`one-shot` entered planning directly); `lane:` defaulted to `cross-domain` (TR2 fail-closed).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — not modified by this plan)

## Overview

Reduce the CI `merge_group` runtime of `tests/scripts/no-tofu-ssh-mutation` from `337.7s–361.9s` median (`569.6s` slow-VM max after PR `#13684` and PR `#14031`) to **`<= 180s` median** and **`< 300s` worst-run** while keeping every Guard 1, Guard 2, Guard 7, and Guard 8 check and mutation row intact.

Per measured profiling and CTO rulings `T1–T3` (`2026-12-14`), we optimize the root cause directly instead of splitting via ADR-313 `--rows` arms up front:

1. **Optimize `tests/scripts/test-no-tofu-ssh.sh` (~5.8× measured speedup):** collapse 5 separate `git ls-files` walks and 12 full-tree `git grep --untracked` scans (8,697 files / 140.9 MB per guard call × 94 full-tree mutation invocations = ~1,128 full-tree scans) into **one** Python-backed `git ls-files` regular-file enumeration (with `os.lstat` + memoized ancestor-symlink filtering), a **Stage-1** single foreground `env -u RIPGREP_CONFIG_PATH rg --no-config -a --encoding none -j "$RG_THREADS" -l -0` batch loop built verbatim from the guard's own `P_*` pattern variables (narrowing 8,697 files to ~28 matching candidates), and **Stage-2** exact `GIT_LITERAL_PATHSPECS=1 git -C "$ROOT" grep --no-index -I` over only those sorted matching candidates in parallel groups, overlapped concurrently with Guard 7's Python YAML sweep (`~438 ms`), behind a fail-closed `NO_TOFU_SCANNER=auto|rg|git` selector that preserves the exact `git grep` path as fallback and differential oracle.
2. **Optimize `tests/scripts/test-no-tofu-ssh-mutation.sh` harness setup & restore (~21s fast / ~35s slow-VM saved):** add `-c core.compression=0 -c core.looseCompression=0` to `git add -A` (`8.4s → ~1.8s`) and replace ~95 full-tree `_restore` calls (`git checkout -q -- . && git clean -fdq` on 8,697 files) with targeted per-row restore (`rm -f` planted files/symlinks, `rmdir` planted empty dirs, `git -C "$COPY" checkout -q -- "${_MODIFIED_FILES[@]}"` on the 1–2 edited files), guarded by an end-of-suite `git status --porcelain --untracked-files=all` cleanliness assertion plus a tightened 2× `git`-run differential `rg`-vs-`git` parity suite.
3. **Enroll a post-merge 5-run `merge_group` follow-through probe (`scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh`) on `#13881`:** leave `scripts/suite-durations.tsv` row `tests/scripts/no-tofu-ssh-mutation` (`337702 ms`, `measured`) untouched in this PR (ADR-242), use `Ref #13881` (not `Closes #13881`), and auto-close `#13881` only once 5 post-merge `merge_group` runs confirm `median <= 180,000 ms` & `max < 300,000 ms` AND `scripts/suite-durations.tsv` is repriced `<= 180,000 ms` (`src=measured`). If post-merge CI runs still breach the target, the probe exits `1` (FAIL) and triggers an ADR-313 `--rows` arm split as a measured follow-up.

## Problem Statement

During the `#13849` K=12 `test-scripts` shard rebalance (5 green `merge_group` runs `48516153316`, `48463435357`, `48450637398`, `48444516876`, `48436820413`), `tests/scripts/no-tofu-ssh-mutation` (`PRICE_DRIFT_ROW`) jumped **5.8×** from `62,740 ms` committed to `361,931 ms` median (`359,476 / 359,874 / 361,931 / 566,420 / 569,601 ms`; latest `#14042` 5-run median `337,702 ms`, `scripts/suite-durations.tsv:803`). On slow GitHub Actions VMs (`1.57×–1.86×` variance), it reaches `569.6 s` (`9.5 min`) — 30 seconds below `CORPUS_SUITE_CAP_MS=600000` (`10 min`).

Profiling on 2026-12-14 pinpointed the exact bottlenecks:

- `tests/scripts/test-no-tofu-ssh.sh` spawns **18 parallel workers** on every invocation: 5 separate `git ls-files` calls, 12 full-tree `git grep --untracked` processes scanning 7,379–8,697 files (`~140.9 MB`) each (`5,944 ms` cumulative serial grep time; `3,738–4,560 ms` local wall time; `2,717 ms` standalone CI median; `~3.33–3.58 s` inside `$COPY` on fast CI VMs, `~5.5–6.7 s` on slow VMs), and 1 Python Guard 7 YAML sweep (`438 ms`), plus `_show()` / line `518` running `git grep --untracked` on ~65 RED rows and `_line_of()` spawning 20 forks unconditionally per run.
- `tests/scripts/test-no-tofu-ssh-mutation.sh` runs **96 guard invocations** (94 full-tree + Row 2 `$EMPTY` + H-a `exit 0`) against `$COPY` (`tar` `1.72 s` + `git init` `0.01 s` + compressed `git add -A` `8.37 s` = `10.1 s` setup), followed by **~95 `_restore` calls** running `git checkout -q -- . && git clean -fdq` over the 8,697-file tree (`164 ms × 95 = 15.6 s` local, `~25 s` on slow CI VMs).

## Research Insights

### Premise Validation (Phase 0.6)

- **`#13881`**: OPEN (`gh issue view 13881` verified 2026-12-14; labels `priority/p2-medium`, `type/chore`, `domain/engineering`, `meta/machinery`).
- **`#11556` (parent epic)**: OPEN (`epic: cut PR required-check time from ~1h to 20 min or less, for us and for our users`).
- **`#13684` & `#14031`**: Both MERGED (`2026-12-09` and `2026-12-13`), confirming Guard 2/7/8 + D7/TSV/S3 mutation rows added to `tests/scripts/test-no-tofu-ssh.sh` and `tests/scripts/test-no-tofu-ssh-mutation.sh` (96 total guard invocations).
- **Committed timing & shard state**: `scripts/suite-durations.tsv:802-803` confirms `tests/scripts/no-tofu-ssh = 2717 ms (measured)` and `tests/scripts/no-tofu-ssh-mutation = 337702 ms (measured)`, both pinned on leg `7` (`scripts/suite-shard-legs.tsv:804-805`) after `#14042`. Neither has an entry in `scripts/suite-weight-exemptions.tsv`.
- **Collision pre-check (`collision-precheck.sh 13881`)**: Open PR `#14184` is this branch's own WIP draft PR (`feat-one-shot-13881-no-tofu-ssh-mutation-runtime`). Active standby revert PR `#14049` (`revert(infra): J-c standby drain`) does NOT touch `tests/scripts/test-no-tofu-ssh*.sh` (verified via `gh pr view 14049 --json files`). Foreign `test-all.sh` processes belong to unrelated worktree `feat-cloud-harness-sandbox-eligibility`.
- **ADR corpus check**:
  - `ADR-237` (accepted): mandates Guard 1 no-TOFU scan with exact allow-list counts.
  - `ADR-240` / `ADR-242` (runbook `ci-test-scripts-sharding.md`): prohibits hand-editing `src=measured` weights without 3–5 real post-merge `merge_group` runs; `--incremental --write` pins incumbents verbatim when registering new suites.
  - `ADR-313` (adopting): defines the `--rows` arm-split convention when a suite remains too long after optimization.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. `tests/scripts/no-tofu-ssh-mutation` achieves `<= 180 s` 5-run `merge_group` CI median and `< 300 s` worst-run.
2. Zero Guard 1, Guard 2, Guard 7, or Guard 8 assertions, allow-list checks, or mutation rows are dropped or weakened; every mutation row continues to run the real guard against the full repo universe (minus `knowledge-base/**`, except Guard 2 census globs which span the whole repo).
3. The guard's scan engine stays fail-closed on scanner/enumeration errors (`rc >= 2`), never follows symlinks into duplicate/out-of-tree scans, maintains 100% parity with `git grep -I` across globs/BOMs/NUL bytes, and works identically with `rg` (fast path) and `git grep` (fallback & oracle).
4. Post-merge verification of the 5-run `merge_group` criterion and `scripts/suite-durations.tsv` repricing is automated rather than left to human memory.

**Cut List:**
- **ADR-313 `--rows` arm-split (`-a`/`-b` registration, `DECLARED_TOTAL`, `rows-range.sh`, `src=estimate` seeding, totality/relevance/pr-battery-gate mirrors)** → Property 1 → **Covered by guard scan optimization + targeted restore** (projected `~61 s` CI median / `~116 s` slow-VM max, `3.0× / 2.6×` headroom without duplicating 140 MB temp copies across arms). Deferred conditionally to post-merge T3 follow-through exit `1`.
- **In-harness parallel worker copies (`cp -al` / multi-copy pool in `test-no-tofu-ssh-mutation.sh`)** → Property 1 → **Covered by Option A sequential execution** (avoids duplicating setup, 4-vCPU runner oversubscription, and COW hardlink append hazards; CTO Ruling T1).
- **Separate hand-maintained Stage-1 prefilter regex** → Property 3 → **Replaced by verbatim reuse of `test-no-tofu-ssh.sh`'s own `P_*` variables in Stage-1 `rg`** (zero prefilter-vs-guard regex drift; CTO Ruling T2).
- **Multi-process static chunking (`W=4` chunk files + 4 bash subshells)** → Property 1 → **Replaced by single foreground `rg -j "$RG_THREADS"` batch loop (`-n 8000`)** (empirically `1.57×` faster than `4× -j 1`, avoids 16-thread oversubscription, single regex compile, ripgrep crossbeam work-stealing).
- **`$BACKUPS` directory + `cp -p` backup machinery** → Property 1 → **Replaced by `git -C "$COPY" checkout -q -- "${_MODIFIED_FILES[@]}"`** (`$COPY/.git` already holds pristine copies from `git add -A`; `~0.18 s` total across the 29 tracked-edit rows with zero backup-dir hazards).

### Value-Proposition Measurement (Phase 0.6c)

Commands run 2026-12-14 on this worktree (8,697 non-KB files / 25,461 total files, 140.9 MB text):

| Measurement | Command / Probe | Measured Value |
|---|---|---|
| Baseline single guard (`test-no-tofu-ssh.sh`) | `bash tests/scripts/test-no-tofu-ssh.sh` | `3,738 ms` local; `2,717 ms` CI standalone (`~3.33–3.58 s` inside `$COPY`) |
| Serial sum of 15 `git ls-files`/`git grep` workers | Per-worker timed loop | `5,944 ms` cumulative |
| `Python os.lstat` on 8,689 regular files | `python3 -I` `os.lstat` loop (even at loadavg 52) | `56 ms` (~15 ms idle) |
| `1× rg -j 4` vs `4× parallel rg -j 1` (8,689 files) | Back-to-back timed comparison (loadavg 52) | `1,737 ms` (`1× -j 4`) vs `2,724 ms` (`4× -j 1`) — **`1.57×` faster single-process** |
| Stage-1 `rg` verbatim `P_*` narrowing | `rg --no-config -a --encoding none -l -0` | Narrows `8,689` files → **`28` matching candidates** |
| Stage-2 `git grep --no-index -I` on 28 files | Parallelized 4 groups over 28 sorted candidates | `~40 ms` fast / `~75 ms` slow |
| Guard 7 Python YAML sweep (118 workflows, `CSafeLoader`) | `python3 -I` YAML load loop | `438 ms` (overlapped in parallel with Enum + Stage 1 + Stage 2) |
| Mutation harness setup (`tar` + `git init` + `git add -A`) | Baseline vs `-c core.compression=0` | `10.1 s` → **`~3.8 s` fast / `~6.8 s` slow** |
| Mutation harness `_restore` (`git checkout && git clean`) | Baseline vs targeted `rm -f` + `git checkout -- <1 file>` | `15.6 s` local (`~25 s` slow CI) → **`~0.18 s`** |
| **Projected `no-tofu-ssh-mutation` CI runtime** | `3.8 s` setup + `97 × 0.51 s` (`rg`) + `2 × 3.5 s` (`git` parity) | **`~61 s` CI median** (`3.0×` headroom vs `<= 180 s`), **`~116 s` slow-VM 1.86× max** (`2.6×` headroom vs `< 300 s`) |

### CTO Rulings (`2026-12-14`, persisted in `decision-challenges.md`)

- **T1:** Option A — optimize `test-no-tofu-ssh.sh` + targeted restore in `test-no-tofu-ssh-mutation.sh`, keep mutation rows sequential, defer ADR-313 `--rows` split unless post-merge CI measurements exceed `<= 180s` median / `< 300s` max.
- **T2:** Option A — Stage-1 `rg --no-config` built verbatim from `P_*` (`(?i-u:...)` / `(?-u:...)`) over regular non-symlink files from one `git ls-files` walk, fail-closed on `rg` `rc >= 2`, Stage-2 exact `git grep --no-index -I` on matching candidates, retain full `git grep` path behind fail-closed `NO_TOFU_SCANNER=auto|rg|git`, add `rg`-vs-`git` differential parity test.
- **T3:** Option A with `Ref #13881` — leave `tests/scripts/no-tofu-ssh-mutation` (`337702 ms`, `measured`) untouched in `scripts/suite-durations.tsv` (only incremental regen adding the new follow-through test suite row), use `Ref #13881`, and enroll `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh` directly on `#13881` (`exit 5` until repriced, `exit 0` once 5-run timing AND repricing hold).

## Hypotheses

> **Network-Outage Checklist Opt-Out (Plan §1.4 / Deepen-Plan §4.5 — triggered by `SSH` substring in `no-tofu-ssh`):**
> This task optimizes local static-analysis text scanning (`tests/scripts/test-no-tofu-ssh.sh` and `tests/scripts/test-no-tofu-ssh-mutation.sh`) and has zero network connectivity symptoms.
> - **L3 firewall allow-list:** Not applicable — verified via `tests/scripts/test-no-tofu-ssh.sh:1-606` (only executes local `git`, `rg`, `python3`, `grep`, `sed`, `awk`; zero sockets or SSH dials).
> - **L3 DNS/routing:** Not applicable — same verified static-code artifact (`tests/scripts/test-no-tofu-ssh.sh:1-606`).
> - **L7 TLS/proxy:** Not applicable — no HTTPS requests in the guard or mutation harness (the post-merge follow-through probe calls GitHub API via `gh api` under `scheduled-followthrough-sweeper.yml` using existing `GH_TOKEN` plumbing).
> - **L7 application:** Root cause verified locally via per-worker profiling (`5,944 ms` cumulative `git grep` scans across 18 parallel workers × 94 full-tree mutations + `15.6 s` full-tree `_restore` overhead).

## Proposed Solution

### 1. Single-Pass Two-Stage Scanner in `tests/scripts/test-no-tofu-ssh.sh`

1. **Scanner selection (`NO_TOFU_SCANNER`, default `auto`):**
   - Accepted values: `auto`, `rg`, `git`. Any other value prints `FAIL: unsupported NO_TOFU_SCANNER='<val>' (expected auto, rg, or git)` to stderr and exits `2`.
   - `_has_ripgrep()`: checks `command -v rg >/dev/null 2>&1` AND `env -u RIPGREP_CONFIG_PATH rg --no-config --version 2>/dev/null | awk 'NR==1 && /^ripgrep / {ok=1} END{exit !ok}'` (SIGPIPE-safe, rejects `ugrep` aliases, immune to poisoned `RIPGREP_CONFIG_PATH`).
   - `rg` requested when `_has_ripgrep` is false → prints `FAIL: NO_TOFU_SCANNER=rg requested but ripgrep (rg) is not available` to stderr and exits `2`.
   - `auto` resolves to `rg` when `_has_ripgrep` succeeds, else `git`.
   - Preserve exact stdout format (do NOT append scanner name to stdout, keeping `PARITY-baseline` byte-for-byte identical).
2. **Parallel overlap ordering (Guard 7 overlaps Enum + Stage 1 + Stage 2):**
   - Launch Guard 7 (`python3 -I` YAML parser) **first** into background (`_G7_PID`, tracked in `_PIDS`).
   - Split `trap` cleanly into `trap '... cleanup ...' EXIT`, `trap 'exit 130' INT`, `trap 'exit 143' TERM`, preserving `mktemp -d -t no-tofu-scan.XXXXXX` and byte-identical `assert_fixture_dir()` (`fixture-dir-operand-assert.test.sh` arm C).
3. **Single Python-backed `git ls-files` universe enumeration (regular-file + leaf/ancestor symlink safe):**
   - Inside one `python3 -I` helper (operating on raw `bytes`, `check=True`), launch two fast `git -C "$ROOT" ls-files -z --cached --others --exclude-standard` queries in parallel via `subprocess.Popen`:
     1. Main non-KB universe: `-- . ':(exclude)knowledge-base/**'` (8,697 files; avoids walking 16,764 KB markdown files while keeping `:(exclude)knowledge-base/**` for `test-affected-kb-consumers.baseline.txt:416`).
     2. Scoped KB census + allow-list universe: `-- 'knowledge-base/**/*.tf' 'knowledge-base/**/*.tftest.hcl' 'knowledge-base/**/*.tf.json' 'knowledge-base/**/*.test.sh'` plus any `G2_DIAL_PATHS`/`G2_OVR_ALL_PATHS` entries if under `knowledge-base/` (0 files today, ~15 ms — closes Guard 2 census parity gap SEC-4 / SpecFlow F6).
   - Deduplicate paths by raw bytes (handles merge-conflict index stages `1/2/3`).
   - Compute exact pre-`lstat` counts and membership sets matching `NO_TOFU_SCANNER=git`:
     - `$_SCAN_TMP/g1_scanned` (total non-KB paths),
     - `$_SCAN_TMP/g2_dial_scanned` (non-KB paths excluding `*.md`, `DIAL_EXEMPT`, `G2_DIAL_PATHS`),
     - `$_SCAN_TMP/g2_census_scanned` (all paths matching `*.tf`, `*.tftest.hcl`, `*.tf.json`, `*.test.sh` across both queries),
     - `$_SCAN_TMP/g2_dial_exist` and `$_SCAN_TMP/g2_ovr_exist` (NUL-delimited exact membership matches from the universe set).
   - For Stage-1 `rg` inputs (`$_SCAN_TMP/rg_files.z`), check **every** path (tracked AND untracked) via `os.lstat()` + memoized ancestor-directory non-symlink cache (`dir_ok = {b"": True}`, checking components relative to `$ROOT` only): emit path into `rg_files.z` **if and only if** every parent dir inside `$ROOT` is `stat.S_ISDIR` (not `S_ISLNK`) AND leaf `os.lstat` succeeds with `stat.S_ISREG` (cleanly skips unstaged deletions like Row `G2-TSV-1`, symlinks like `.grok/plugins/soleur`, gitlinks, FIFOs, and tracked→symlink/dir swaps!).
4. **Stage-1 single foreground `rg` batch loop (verbatim `P_*`, raw-byte superset, fail-closed):**
   - Build `RG_PATTERNS` directly from the existing `P_*` variables in `test-no-tofu-ssh.sh`:
     - 19 case-insensitive arms wrapped in `(?i-u:<pattern>)`: `P_STRICT`, `P_USERKH`, `P_KHC`, `P_KS_REDIR`, `P_KS_SINK`, `P_KS_KH`, `P_HKA`, `P_PROXY`, `P_ROOTLO`, `P_NAT`, `P_CFSSH`, `P_W`, `P_WVAR`, `P_WSSH`, `P_LROOT`, `P_LPORT`, `P_LPORTFWD`, `P_OVR`, `P_TF_BASTION`.
     - 4 case-sensitive arms wrapped in `(?-u:<pattern>)`: `P_J`, `P_ROLE`, `P_HJUMP`, and `(?-u:--rehearsal""-via)` (concatenated; NO `\Q...\E`, which Rust `regex` rejects!).
   - Compute `RG_THREADS` = `max(1, min(3, nproc - 1))` (leaving 1 core for Guard 7 Python; `nproc` via `nproc 2>/dev/null || echo 2`).
   - Run in a subshell/function: `cd "$ROOT" || exit 2` ONCE before the loop; if `[[ -s "$_SCAN_TMP/rg_files.z" ]]`, read batches of `8000` paths via `while mapfile -u 3 -d '' -t -n 8000 _batch && (( ${#_batch[@]} > 0 ))` (1 invocation for 8,689 files, `~480 KB` argv < 2 MB `ARG_MAX`; `E2BIG`-safe at 50k+ files; explicit array-length EOF guard for Bash 5.2.21):
     ```bash
     _rc=0
     env -u RIPGREP_CONFIG_PATH rg --no-config -a --encoding none -j "$RG_THREADS" -l -0 "${RG_PATTERNS[@]}" -- "${_batch[@]}" >>"$_SCAN_TMP/rg_cand.z" || _rc=$?
     if (( _rc > 1 )); then
       printf 'FAIL: stage-1 rg scanner failed (rc=%d)\n' "$_rc" >&2
       exit "$_rc"
     fi
     ```
     *(No `--no-messages` so any real `rc >= 2` error prints diagnostics to stderr; `-a --encoding none` without `--crlf` guarantees exact raw-byte superset parity with `LC_ALL=C git grep -I`; `lint-shell-capture-exit.py` S1/S3/S4 compliant.)*
   - Deduplicate and sort candidates deterministically: `LC_ALL=C sort -z -u "$_SCAN_TMP/rg_cand.z" -o "$_SCAN_TMP/rg_cand_sorted.z"`.
5. **Stage-2 exact `GIT_LITERAL_PATHSPECS=1 git -C "$ROOT" grep --no-index -I` on sorted candidates (~28 files):**
   - Pre-truncate all 15 Stage-2 result files (`: > "$_SCAN_TMP/g1_strict"` ... `g8_all`) so empty candidate sets (and Row 2 `$EMPTY`) never cause `No such file or directory`.
   - Partition `$_SCAN_TMP/rg_cand_sorted.z` in-memory into per-guard candidate arrays honoring every guard's exact pathspec/allowlist rules:
     - `CAND_G1`: excludes `knowledge-base/*`.
     - `CAND_G2_DIAL`: excludes `knowledge-base/*`, `*.md`, `DIAL_EXEMPT`, `G2_DIAL_PATHS`.
     - `CAND_G2_DIAL_ALLOW`: intersection with `G2_DIAL_PATHS`.
     - `CAND_G2_OVR`: excludes `knowledge-base/*`, `*.md`, **`DIAL_EXEMPT`**, `OVERRIDE_EXEMPT`, `G2_OVR_PATHS`.
     - `CAND_G2_OVR_ALLOW`: intersection with `G2_OVR_ALL_PATHS`.
     - `CAND_G2_TF`: matches `*.tf|*.tftest.hcl|*.tf.json` (including `knowledge-base/*`).
     - `CAND_G2_ROLE`: matches `*.tf|*.tftest.hcl|*.tf.json|*.test.sh` (including `knowledge-base/*`).
     - `CAND_G8`: excludes `knowledge-base/*`, `*.md`.
   - Define `_git_grep_lit_files()` batching at `2000` files (for `ARG_MAX` safety) with `GIT_LITERAL_PATHSPECS=1 _git_grep --no-index -I ... -- "${_chunk[@]}"` (never passing `:(literal)` magic with `--no-index`, never invoking with 0 files).
   - Run Stage-2 exact `git grep` in **4 parallel groups** (keeping all 4 separate `DIAL_PATTERNS_A`, `DIAL_PATTERNS_W`, `DIAL_PATTERNS_B`, `DIAL_PATTERNS_C` passes for exact multi-match count parity per SpecFlow F7):
     - Group 1: `g1_strict`, `g1_khc`, `g1_ks`.
     - Group 2: `g2_dial_a`, `g2_dial_w`, `g2_dial_b`, `g2_dial_c`, `g2_dial_hit`, `g8_all`.
     - Group 3: `g2_ovr_o`, `g2_ovr_j`, `g2_ovr_hit_o`, `g2_ovr_hit_j`.
     - Group 4: `g2_tf_bastion`, `g2_role`.
   - Wait for all Stage-2 groups AND `_G7_PID`; if any enum/Stage-1/Stage-2 worker fails, print `FAIL:` to stderr and `exit 2` immediately (before reading `$_SCAN_TMP/*`).
6. **Diagnostic & evaluation hygiene (both `rg` and `git` paths):**
   - Switch `_grep_o_files` (`:131`), `_show()` (`:448`), and line `518` to `GIT_LITERAL_PATHSPECS=1` (and `--no-index -I` on `_show` and line `518` — fixes Next.js `[id]` display and saves ~3–5s across ~65 RED mutation rows).
   - Lazy-evaluate `_line_of()` (`:457,472`) only on failure branches, and replace the 3 `sed`/`grep` forks parsing `g7_out` (`:581-585`) with a pure-bash `while IFS= read -r` loop.
   - Preserve exact `^set -euo pipefail$`, `^ALLOWLIST=`, `^OVERRIDE_EXEMPT=(`, exact 5 Guard 1 self-hits in `test-no-tofu-ssh.sh`, and `NO_TOFU_SCANNER=git` fallback verbatim.

#### Research Insights (Phase 1)
- **Empirical `rg` benchmark:** `1× rg -j 4` beat `4× parallel rg -j 1` by `1.57×` (`1,737 ms` vs `2,724 ms` under load 52) because ripgrep compiles the 23-pattern DFA once and dynamically work-steals across files via crossbeam.
- **Regex & encoding soundness:** Security Sentinel audited all 23 patterns (`19` `(?i-u:...)` + `4` `(?-u:...)`); POSIX ERE `LC_ALL=C` and Rust `regex` are 100% equivalent iff `rg` uses `-a --encoding none` without `--crlf` and Stage-2 uses `GIT_LITERAL_PATHSPECS=1`.
- **Edge Cases closed:** Unstaged tracked file deletion (`G2-TSV-1`), merge-conflict index stages `1/2/3`, tracked→symlink/FIFO/dir swaps, empty repo `$EMPTY` (Row 2), Bash 5.2 `mapfile -n` EOF returning `0`, `cd "$ROOT" || exit 2` masking, and `lint-shell-capture-exit.py` `NONZERO_IS_AN_ANSWER` rules for `rg`.

### 2. Targeted Restore & Tightened Differential Parity in `tests/scripts/test-no-tofu-ssh-mutation.sh`

1. **Fast setup + targeted per-row restore (zero `$BACKUPS` directory needed):**
   - Line 131: change `git -C "$COPY" add -A` to `git -C "$COPY" -c core.compression=0 -c core.looseCompression=0 add -A >/dev/null 2>&1` (`8.4 s → ~1.8 s`).
   - Split `trap` at `:117` into `EXIT`, `INT` (`exit 130`), `TERM` (`exit 143`).
   - Track `_PLANTED_FILES=()`, `_PLANTED_DIRS=()`, `_MODIFIED_FILES=()`, and `declare -A _MODIFIED_SET=()`.
   - Update `_plant <relpath> <content>`: assert `[[ ! -e "$COPY/$1" && ! -L "$COPY/$1" ]]` (prevents overwriting/unlinking a tracked file), walk non-existent parent dirs up to `$COPY` recording deepest-first into `_PLANTED_DIRS`, create dirs and write file, append `$1` to `_PLANTED_FILES`.
   - Add `_plant_symlink <relpath> <target>`: same non-existence guard + parent dir tracking, runs `ln -s "$2" "$COPY/$1"`, appends `$1` to `_PLANTED_FILES` (so `rm -f "$COPY/$f"` with no trailing slash unlinks directory symlinks safely).
   - Add `_track_edit <path>`: normalizes `${1#"$COPY"/}`, asserts `[[ "$rel" != /* ]]`, deduplicates via `_MODIFIED_SET["$rel"]`, appends `"$rel"` to `_MODIFIED_FILES`. Call `_track_edit` inside `_mutate_bridge`, `_mutate_line`, AND before all 22 direct tracked-file edits/deletes (including `rm -f` in `G2-TSV-1` and both edits in `H-a`). Route all 8 direct `printf >` / `mkdir -p` sites (Rows 3, 8, 9, A-pass, 10, H-b, K-pass, G8-3) through `_plant`.
   - Rewrite `_restore()`:
     - `(( ${#_PLANTED_FILES[@]} > 0 )) && for _f in "${_PLANTED_FILES[@]}"; do rm -f "$COPY/$_f"; done`
     - `(( ${#_PLANTED_DIRS[@]} > 0 )) && for _d in "${_PLANTED_DIRS[@]}"; do rmdir "$COPY/$_d" 2>/dev/null || true; done`
     - `(( ${#_MODIFIED_FILES[@]} > 0 )) && GIT_LITERAL_PATHSPECS=1 git -C "$COPY" checkout -q -- "${_MODIFIED_FILES[@]}"`
     - Reset `_PLANTED_FILES=()`, `_PLANTED_DIRS=()`, `_MODIFIED_FILES=()`, `_MODIFIED_SET=()`.
   - End-of-suite cleanliness invariant: assert `[[ -z "$(git -C "$COPY" status --porcelain --untracked-files=all)" ]]` AND `[[ ! -d "$COPY/tests/scripts/lib" ]]`.
2. **Tightened differential parity & security regression rows (only 2× `NO_TOFU_SCANNER=git` runs total):**
   - **CI `rg` non-degradation assertion:** if `[[ "${CI:-}" == "true" ]]` and `env -u RIPGREP_CONFIG_PATH rg --no-config --version 2>/dev/null | awk 'NR==1 && /^ripgrep /{ok=1} END{exit !ok}'` fails, fail loud (`_report "CI ripgrep available" bad`) instead of silently degrading to 360s `git` mode and skipping parity.
   - **`PARITY-baseline` (1× `git`, 0× extra `rg`):** reuse baseline `rg` stdout captured at line 164; run `NO_TOFU_SCANNER=git bash "$GUARD"` once on clean `$COPY` and assert exit `0` + byte-for-byte identical stdout.
   - **`PARITY-multi-red` (1× `git`, 1× `rg`):** plant 7 simultaneous violations in one row — G1 (`scripts/zz-par-g1.sh`), G2 dial + override (`scripts/zz-par-g2.sh`), G8 (`scripts/zz-par-g8.sh`), Next.js glob path (`scripts/zz-glob-[id]/evil.sh`), UTF-16 BOM (`\xff\xfe\n` + `${SHKC}=no`), NUL-after-8KB (8,100 bytes + `\0` + `\n${SHKC}=no\n`), and Guard 2 KB census (`knowledge-base/zz-par-kb.tf` with `bastion_host = "10.0.1.70"` + `jump = true`) — run `NO_TOFU_SCANNER=rg` and `NO_TOFU_SCANNER=git` once each and assert both exit `1`, both name all 7 planted paths, and `LC_ALL=C sort`-normalized diagnostics match identically!
   - **`SCAN-invalid`, `SCAN-rg-missing`, `SCAN-auto-fallback` (~0.15 s total, 0× full-tree `git`):**
     - `NO_TOFU_SCANNER=bogus bash "$GUARD"` → exits `>= 2` naming `unsupported NO_TOFU_SCANNER`.
     - Fake `rg` shim (`printf 'ugrep 6.0.0\n'`) prepended to `PATH` + symlinked `$WORK/no-rg-bin` excluding `rg`:
       - `NO_TOFU_SCANNER=rg` → exits `>= 2` naming `not available`.
       - `NO_TOFU_SCANNER=auto NO_TOFU_ROOT="$EMPTY"` with fake `ugrep` shim → falls back cleanly to `git` and emits `scanned files: 0` (proving `ugrep` rejection + `auto -> git` fallback in ~150 ms).
   - **`SYM-parity` (non-vacuous, 1× `rg` PASS row):** plant simultaneously:
     - `SYM-dir`: `_plant_symlink scripts/zz-sym-dir ../apps/web-platform/infra`
     - `SYM-file-hit`: `_plant_symlink scripts/zz-sym-hit ../tests/scripts/test-no-tofu-ssh.sh` (target has 5 Guard 1 hits — following it would fail RED!)
     - `SYM-dangling`: `_plant_symlink scripts/zz-sym-dangling /nonexistent-no-tofu-target` (passing to `rg` would fail `rc=2`!)
     - `SYM-tracked-swap`: `_track_edit scripts/zz-tracked-target` (using an existing clean tracked file e.g. `apps/web-platform/package.json`), `rm -f` and `ln -s ../../tests/scripts/test-no-tofu-ssh.sh` (proves `lstat` filters tracked entries too!)
     - Assert `NO_TOFU_SCANNER=rg bash "$GUARD"` exits `0` with exact baseline allow-list counts.
   - **`PERF-longline` (1× `rg` RED row):** construct a ~100 KB single line via 12 bash string doublings (`< 1 ms`) containing benign `-o`/`port`/`jump` tokens ending in `"${SHKC}=no"` (concatenated so `test-no-tofu-ssh-mutation.sh` retains 0 Guard 1 hits!) and assert RED in `< 5 s`.

#### Research Insights (Phase 2)
- **Exhaustive 30-site mutation audit:** SpecFlow F9 + Security Sentinel SEC-8 inventoried all 8 direct `printf >`/`mkdir -p` sites and all 22 direct tracked-file edits (plus `_mutate_bridge` and `_mutate_line`). Using `git -C "$COPY" checkout -q -- "${_MODIFIED_FILES[@]}"` eliminates `$BACKUPS` directory creation, double-backup clobbering, and `G2-TSV-1` `rm -f` special cases in one stroke.
- **CI timing discipline:** Collapsing 6 full-tree `git` runs down to 2 (`PARITY-baseline` + `PARITY-multi-red`) saves `~11–18 s` fast / `~18–34 s` slow VM with zero loss of parity coverage.

### 3. Post-Merge Follow-Through Probe & Enrollment (CTO Ruling T3)

1. **Create `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh`** (`chmod +x`, `100755`), mirroring `scripts/followthroughs/debug-probe-residue-budget-13882.sh` + `inngest-flip-canary-retired-12878.sh`:
   - `set -uo pipefail` (NOT `-e`, per Arch F1.1 & `lint-shell-capture-exit.py`).
   - Rule A xtrace refusal (`exit 78`, `PROLOGUE_MAX_CMDS=0`, checking `GH_TOKEN`, `GITHUB_TOKEN`, `GH_ENTERPRISE_TOKEN` via `:+x`).
   - Resolve `ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"`, `DURATIONS="$ROOT/scripts/suite-durations.tsv"`, `MANIFEST="$ROOT/scripts/suite-shard-legs.tsv"` (CWD-independent under `env -i` AND statically validated by `lint-followthrough-varq-ban.sh` Rule 3!).
   - Required `GH_TOKEN`, `SOLEUR_FT_EARLIEST` (canonical ISO-8601 UTC), PR `#14184` merge gate (`effective_cutoff = max(SOLEUR_FT_EARLIEST, merged_at)`).
   - Over-fetches up to `100` recent completed successful `merge_group` `ci.yml` runs (bounded by `MAX_ZIP_DOWNLOADS=60`), excludes `expired == true` artifacts, sorts preferred leg first then numeric leg ascending then newest attempt `-(.id)`, parses `suite-timings.tsv` via `python3 -I -` checking ALL trailing columns `f[2:]` (`all(c == "" or c.startswith("tmp_delta=") for c in f[2:])`) and rejecting zero/non-int/skip/fail rows, collects `MIN_RUNS=5` qualifying post-merge runs.
   - Thresholds: `MEDIAN_CAP_MS=180000`, `MAX_CAP_MS=300000` (strict `< 300000`), computed via exact doubled-sum comparison in `python3 -I -` (no even-count `int()` truncation!).
   - Precedence & exit codes:
     - `78`: xtrace refusal with live GitHub token.
     - `2` (NOT YET): PR `#14184` still open, `< 5` qualifying post-merge runs, zip cap reached, or missing clock/token/CLI.
     - `3` (CANNOT ESTABLISH): PR `#14184` closed unmerged, `gh api` error, corrupt zip, or missing/unreadable/absent-row/duplicate-row/non-3-column/non-positive-integer/unknown-`src` `scripts/suite-durations.tsv`.
     - `1` (FAIL): `>= 5` qualifying runs AND (`median > 180000` OR `max >= 300000`) — evaluated BEFORE reading `suite-durations.tsv` (signals ADR-313 `--rows` split is required).
     - `5` (ACTION REQUIRED): `>= 5` qualifying runs AND `median <= 180000` AND `max < 300000`, BUT committed `suite-durations.tsv` row has `ms > 180000` OR `src in ("floor", "estimate")` — prints `< 4 KB` summary with the 5 run IDs, per-run ms, median, max, and exact ADR-242 reprice line.
     - `0` (PASS): `>= 5` qualifying runs AND `median <= 180000` AND `max < 300000` AND committed `suite-durations.tsv` row has `ms <= 180000` AND `src == "measured"` (sweeper auto-closes `#13881`).
   - Header includes `RETIREMENT:` checklist naming all 5 footprint sites (`no-tofu-ssh-mutation-runtime-13881.sh`, `.test.sh`, `scripts/test-all.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`) plus the 14-day closed-issue `follow-through` label sweep.
2. **Create `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh`** (`chmod +x`, `100755`, `set -uo pipefail`):
   - Hermetic fixture staging: copies the probe into `$FIXTURE_DIR/scripts/followthroughs/` alongside synthesized `$FIXTURE_DIR/scripts/suite-durations.tsv` and `$FIXTURE_DIR/scripts/suite-shard-legs.tsv` and executes the staged copy under `env -i` (zero extra env vars in production probe; exercises real `$ROOT` resolution).
   - Includes ADR-193 instrument self-test, `cases=$((cases + 1))` + `pass + fail == cases` conservation check, and literal `MIN_CASES=<N>` flush against `if [[ "$cases" -lt "$MIN_CASES" ]]` (for `scripts/guard-vacuity-floor.test.sh`).
   - Covers all 6 exit codes (`0`, `1`, `2`, `3`, `5`, `78`), `trap '' PIPE` SIGPIPE safety, pre-merge exclusion, expired-artifact exclusion, skip/zero/4th-col-FAIL exclusion, `max == 300000` (`exit 1`), `median == 180000 && max == 299999` (`exit 0`), stale `337702 measured` (`exit 5`), `floor`/`estimate` (`exit 5`), and absent/duplicate/0ms/corrupt `suite-durations.tsv` (`exit 3`).
   - Does NOT cite `test-no-tofu-ssh*.sh` in executable lines (prevents 1-hop `knowledge-base` consumer inheritance in `test-affected-kb-consumers.test.sh`).
3. **Register & incrementally regen manifest:**
   - Insert `run_suite "scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881" bash scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh` into `scripts/test-all.sh` **strictly BEFORE** `run_suite "scripts/lint-cve-safe-status-live" python3 -I ...` (right between `debug-probe-residue-budget-13882` and `lint-cve-safe-status-live` to preserve the G2-anchor `-live` tail invariant).
   - Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` so ONLY the new follow-through test suite row is added to `scripts/suite-durations.tsv` (`src=floor`) and `scripts/suite-shard-legs.tsv`; verify `git diff scripts/suite-durations.tsv` leaves `tests/scripts/no-tofu-ssh-mutation` (`337702	measured`) byte-identical.
4. **Enroll directive in `#13881` issue BODY (during `soleur:work` / pre-ship):**
   - Ensure `follow-through` label is present on `#13881` and append a column-0 unfenced directive to `#13881`'s **issue body** (NOT a comment — `scripts/sweep-followthroughs.sh:2` parses issue bodies only):
     `<!-- soleur:followthrough script=scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh earliest=<YYYY-MM-DDTHH:MM:SSZ> secrets=GH_TOKEN -->`
   - No new workflow secret needed (`GH_TOKEN` is already wired into `.github/workflows/scheduled-followthrough-sweeper.yml`).

#### Research Insights (Phase 3)
- **Precedent diff (`debug-probe-residue-budget-13882.sh` + `inngest-flip-canary-retired-12878.sh`):** Using `$ROOT/scripts/suite-durations.tsv` instead of `$HERE/../suite-durations.tsv` closes `lint-followthrough-varq-ban.sh` Rule 3's `..` blind spot. Staged fixture copying in `.test.sh` avoids adding non-standard env vars to the production probe.

## Implementation Phases

### Phase 1: Single-Pass Two-Stage Scanner (`tests/scripts/test-no-tofu-ssh.sh`)
- Add `NO_TOFU_SCANNER` (`auto|rg|git`) fail-closed validation and `_has_ripgrep()` (`env -u RIPGREP_CONFIG_PATH rg --no-config --version` starts with `ripgrep `).
- Split `trap` into `EXIT`, `INT` (`exit 130`), `TERM` (`exit 143`) while preserving `mktemp -d -t no-tofu-scan.XXXXXX` and byte-identical `assert_fixture_dir()`.
- Launch Guard 7 (`_G7_PID`) first so it overlaps Enum + Stage 1 + Stage 2.
- Implement single `python3 -I` enumerator launching parallel `git ls-files -z --cached --others --exclude-standard` (non-KB + scoped KB census), deduplicating paths, computing exact file-count floors & allow-list existence files, and filtering `rg_files.z` via `os.lstat` (`S_ISREG`) + memoized ancestor non-symlink cache.
- Implement Stage-1 single foreground `env -u RIPGREP_CONFIG_PATH rg --no-config -a --encoding none -j "$RG_THREADS" -l -0` batch loop (`-n 8000` with `&& (( ${#_batch[@]} > 0 ))` EOF guard, `cd "$ROOT" || exit 2` prior to loop, no `--no-messages`, `(?i-u:...)` / `(?-u:...)` verbatim `P_*` + `(?-u:--rehearsal""-via)`, fail-closed `exit $_rc` on `_rc >= 2`), sorted via `LC_ALL=C sort -z -u`.
- Pre-truncate all 15 Stage-2 files, partition sorted candidates in-memory (including `DIAL_EXEMPT` in G2-ovr exclusion and KB census in `CAND_G2_TF`/`CAND_G2_ROLE`), and run Stage-2 `GIT_LITERAL_PATHSPECS=1 git -C "$ROOT" grep --no-index -I` in 4 parallel groups (preserving 4 separate `DIAL_PATTERNS_{A,W,B,C}` passes).
- Switch `_grep_o_files`, `_show()`, and line `518` to `GIT_LITERAL_PATHSPECS=1` (`--no-index -I` on `_show` and line `518`), lazy-evaluate `_line_of()`, replace `g7_out` `sed`/`grep` forks with pure bash, keep `NO_TOFU_SCANNER=git` fallback verbatim, and verify exact 5 Guard 1 self-hits.

### Phase 2: Mutation Harness Optimization & Differential/Security Tests (`tests/scripts/test-no-tofu-ssh-mutation.sh`)
- Add `-c core.compression=0 -c core.looseCompression=0` to `git -C "$COPY" add -A`; split `trap` into `EXIT`/`INT`/`TERM`.
- Implement `_plant` (overwrite guard + ancestor dir tracking), `_plant_symlink`, `_track_edit` (idempotent `$COPY/` normalization), targeted `_restore()` (`rm -f`, `rmdir`, `GIT_LITERAL_PATHSPECS=1 git -C "$COPY" checkout -q -- "${_MODIFIED_FILES[@]}"`), and migrate all 8 direct `printf >`/`mkdir -p` writes + all 22 direct tracked-file mutations (+ `_mutate_bridge`, `_mutate_line`).
- Add end-of-suite cleanliness assertions (`git -C "$COPY" status --porcelain --untracked-files=all` empty AND `[[ ! -d "$COPY/tests/scripts/lib" ]]`).
- Add CI `rg` availability check (`CI=true`), `PARITY-baseline`, `PARITY-multi-red` (7 simultaneous violations: G1, G2 dial+ovr, G8, `[id]` glob, UTF-16 BOM, NUL-after-8KB, KB `.tf` census), `SCAN-invalid`, `SCAN-rg-missing` (fake `ugrep` shim + no-`rg` bin dir), `SCAN-auto-fallback` (on `$EMPTY`), `SYM-parity` (`SYM-dir`, `SYM-file-hit`, `SYM-dangling`, `SYM-tracked-swap`), and `PERF-longline` (12 doublings + `"${SHKC}=no"`).
- Benchmark local `bash tests/scripts/test-no-tofu-ssh.sh` and `bash tests/scripts/test-no-tofu-ssh-mutation.sh` before vs after.

### Phase 3: Post-Merge Follow-Through Probe & Manifest Registration
- Write `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh` (`100755`, `set -uo pipefail`) and `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh` (`100755`, `set -uo pipefail`, staged fixture copy under `env -i`, ADR-193 + conservation + flush `MIN_CASES`).
- Register in `scripts/test-all.sh` strictly BEFORE `scripts/lint-cve-safe-status-live` and run `python3 scripts/regenerate-shard-manifest.py --incremental --write`.
- Enroll the `follow-through` label and column-0 `<!-- soleur:followthrough ... -->` directive in `#13881`'s **issue body**.

### Phase 4: Verification & Ratchet Gate Sweep
- Run `bash tests/scripts/test-no-tofu-ssh.sh` under both `NO_TOFU_SCANNER=rg` and `NO_TOFU_SCANNER=git`, diffing stdout byte-for-byte.
- Run `bash tests/scripts/test-no-tofu-ssh-mutation.sh` (timed) and `bash scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh`.
- Run all coupled static/ratchet/manifest suites (exact list in AC5) plus affected-path gate (`scripts/test-all.sh --affected`).

## Files to Edit

- `tests/scripts/test-no-tofu-ssh.sh` — single-pass Python `git ls-files` + `os.lstat` enumerator + Stage-1 foreground `rg -a --encoding none -j $RG_THREADS` verbatim-`P_*` loop + Stage-2 parallel `GIT_LITERAL_PATHSPECS=1 git grep --no-index -I` + `NO_TOFU_SCANNER=auto|rg|git` fail-closed fallback + lazy `_line_of` / `--no-index` `_show` (~160 lines changed).
- `tests/scripts/test-no-tofu-ssh-mutation.sh` — `core.compression=0` setup + targeted per-row restore (`rm -f` / `rmdir` / `git checkout -- <files>`) + cleanliness invariant + 2×-`git` differential parity, scanner fail-closed, non-vacuous symlink, and long-line rows (~130 lines changed).
- `scripts/test-all.sh` — register `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881` strictly before `scripts/lint-cve-safe-status-live` (+2 lines).
- `scripts/suite-durations.tsv` — incremental regen adding only `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881` (`src=floor`); incumbent `tests/scripts/no-tofu-ssh-mutation` untouched (+1 row).
- `scripts/suite-shard-legs.tsv` — incremental regen placing only `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881` (+1 row).

## Files to Create

- `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh` — post-merge 5-run `merge_group` timing & repricing follow-through probe (~290 lines).
- `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh` — hermetic staged-fixture test covering all 6 exit codes, ADR-193 self-test, conservation, and flush `MIN_CASES` (~350 lines).

## Open Code-Review Overlap

None — verified on 2026-12-14 via two-stage `gh issue list --label code-review --state open --json number,title,body --limit 200` + standalone `jq --arg path` across `tests/scripts/test-no-tofu-ssh.sh`, `tests/scripts/test-no-tofu-ssh-mutation.sh`, `tests/scripts/test-no-tofu-ssh-allowlist.tsv`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv` (0 matches).

## Alternative Approaches Considered

| Option | Summary | Disposition |
|---|---|---|
| **Option B (in-harness parallel worker pool)** | Run 2–4 worker copies of `$COPY` inside `test-no-tofu-ssh-mutation.sh` | Rejected (CTO T1): duplicates setup per worker, oversubscribes 4-vCPU CI runners, adds COW hardlink write hazards, unnecessary when Option A has 2.6×–3.0× headroom. |
| **Option C (ADR-313 `--rows` `-a`/`-b` arm split)** | Split mutation battery into two registered `--rows` arms now | Conditionally deferred (CTO T1 & T3): duplicates full-tree temp copies across arms and touches 6+ manifest/totality/relevance files; automatically re-triggered if post-merge follow-through `no-tofu-ssh-mutation-runtime-13881.sh` exits `1` (tracking issue `#13881` stays open via `Ref #13881`). |
| **Option 2B (pure `git grep` only)** | Optimize only `git grep` without optional `rg` fast path | Rejected (CTO T2): `git grep` cannot combine case-insensitive and case-sensitive arms in a single pass and lacks `rg`'s multi-literal SIMD prefilter (`1× git grep -P` measured `2,277 ms` vs `rg` `~294 ms`). |
| **Option 2C (delete `git grep` fallback)** | Replace Stage-2 `git grep` completely with `rg` | Rejected (CTO T2): introduces a hard `rg` dependency on minimal dev environments and forfeits exact POSIX ERE + `git grep -I` binary parity and the permanent differential oracle. |
| **Perf #8 (`taste` — Guard 7 raw-text `"cf-tunnel-ssh-bridge"` prefilter before `yaml.load`)** | Skip `yaml.load` on non-bridge `.github/workflows/*.yml` files (saves ~16s fast / ~31s slow) | Deferred (taste tradeoff recorded in `decision-challenges.md`): slightly relaxes Guard 7's `UNPARSEABLE` error on malformed non-bridge YAML; mechanical fixes alone already project ~61s median / ~116s max (3.0× / 2.6× headroom), so we keep 100% behavioral parity on Guard 7. |

## User-Brand Impact

- **If this lands broken, the user experiences:** A silent false-negative hole in `tests/scripts/test-no-tofu-ssh.sh` could allow an unpinned SSH host-key option (`StrictHostKeyChecking=no|accept-new`), raw SSH dial, or missing bridge teardown to merge into CI/infra workflows, weakening the ADR-237 host-key pinning guarantee protecting user git-data and web hosts; a false-positive breaks CI merges.
- **If this leaks, the user's workflow is exposed via:** No user data, secrets, or production runtime surface is touched by this PR (CI test scripts and a read-only GitHub Actions timing probe only); indirect exposure is strictly limited to a broken static guard failing to catch a future unsafe SSH commit.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** This change modifies only CI test/guard machinery (`meta/machinery`, zero production app/infra/auth/secret files) and preserves the authoritative Stage-2 `git grep -I` matcher plus a live differential parity suite against the unmodified `git` fallback; a defect is caught immediately in CI before reaching any user surface.

`threshold: none, reason: edits are confined to tests/scripts/ and scripts/followthroughs/ CI verification machinery with zero production runtime or sensitive-path changes.`

## Observability

```yaml
liveness_signal:
  what: "CI test-scripts shard uploads suite-timings-scripts-* artifacts recording tests/scripts/no-tofu-ssh and tests/scripts/no-tofu-ssh-mutation durations; weekly shard-balance-watch and daily scheduled-followthrough-sweeper.yml run scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh against 5 post-merge merge_group runs."
  cadence: "per merge_group CI run (timing artifacts) and daily via scheduled-followthrough-sweeper.yml"
  alert_target: "GitHub issue #13881 (sweeper FAIL exit 1 / ACTION REQUIRED exit 5 comments) and CI required check test-scripts"
  configured_in: ".github/workflows/ci.yml (test-scripts job) and .github/workflows/scheduled-followthrough-sweeper.yml"

error_reporting:
  destination: "GitHub Actions job logs (test-scripts) and issue #13881 follow-through sweeper comments"
  fail_loud: "test-no-tofu-ssh.sh exits non-zero (rc=1 guard violation, rc>=2 scanner/enumeration/invalid-knob error with stderr diagnostics); follow-through probe exits 1 (threshold breach), 3 (API/parse failure), 5 (reprice required), or 78 (xtrace with token)"

failure_modes:
  - mode: "Stage-1 rg prefilter errors (rc >= 2), rg disappears on CI, or invalid NO_TOFU_SCANNER"
    detection: "Per-batch exit code check in test-no-tofu-ssh.sh (printing rg stderr, exiting >=2) plus CI=true rg assertion and SCAN-* rows in test-no-tofu-ssh-mutation.sh"
    alert_route: "CI test-scripts job goes red immediately (merge-blocking)"
  - mode: "rg fast-path diverges from git grep fallback (false negative on [id]/BOM/NUL/KB-census or symlink duplicate)"
    detection: "PARITY-baseline, PARITY-multi-red, and SYM-parity rows in tests/scripts/test-no-tofu-ssh-mutation.sh"
    alert_route: "CI test-scripts job goes red immediately (merge-blocking)"
  - mode: "Post-merge CI merge_group median > 180s or max >= 300s on slow VMs"
    detection: "scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh exits 1 after 5 post-merge green merge_group runs"
    alert_route: "scheduled-followthrough-sweeper.yml posts FAIL comment on #13881 and keeps #13881 open to trigger ADR-313 --rows split"
  - mode: "Post-merge timing passes (<= 180s med / < 300s max) but scripts/suite-durations.tsv remains stale at 337702 ms"
    detection: "scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh exits 5 (ACTION REQUIRED) printing the 5 run IDs and per-run ms"
    alert_route: "scheduled-followthrough-sweeper.yml posts ACTION REQUIRED comment on #13881 until ADR-242 one-row reprice merges"

logs:
  where: "GitHub Actions run logs and suite-timings-scripts-* artifacts for ci.yml; scheduled-followthrough-sweeper.yml workflow logs"
  retention: "14 days for suite-timings-scripts-* artifacts; 90 days for GitHub Actions workflow logs"

discoverability_test:
  command: bash scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh
  expected_output: "PASS"
  credentials_required: "GH_TOKEN (read-only actions:read + pull-requests:read) — reads post-merge merge_group ci.yml suite-timings artifacts via the GitHub Actions API; no unauthenticated local substitute exists"
```

## Guard Contract

### Guard 1 — Stage-1/Stage-2 `no-tofu-ssh` scan equivalence and fail-closed dispatch

**Property.** For every regular non-symlink file in the repo universe (`git ls-files --cached --others --exclude-standard` minus `knowledge-base/**`, plus Guard 2 census globs across `knowledge-base/**`), `NO_TOFU_SCANNER=rg` produces the exact same Guard 1, Guard 2, Guard 7, and Guard 8 verdict, file-count floors, and violation diagnostics as `NO_TOFU_SCANNER=git`, and fails closed (`rc >= 2`) on any scanner/enumeration error or invalid `NO_TOFU_SCANNER` value.

**Assembly.** All file-universe inputs flow through one Python enumeration chokepoint in `tests/scripts/test-no-tofu-ssh.sh` (`git ls-files -z --cached --others --exclude-standard` for non-KB + scoped KB census, deduplicated by raw bytes, with `os.lstat` regular-file + memoized ancestor non-symlink filtering), which feeds (a) the file-count floors and allow-list existence checks, (b) a single foreground `env -u RIPGREP_CONFIG_PATH rg --no-config -a --encoding none -j "$RG_THREADS" -l -0` batch loop constructed verbatim from `P_*` (`(?i-u:...)` / `(?-u:...)`, sorted via `LC_ALL=C sort -z -u`), and (c) 4 parallel Stage-2 `GIT_LITERAL_PATHSPECS=1 git -C "$ROOT" grep --no-index -I` groups over per-guard filtered candidate arrays (preserving all 4 separate `DIAL_PATTERNS_{A,W,B,C}` passes and `DIAL_EXEMPT` exclusion in G2-ovr), with `NO_TOFU_SCANNER=git` retaining the full `git grep --untracked` scan as fallback and differential oracle.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Flip `write-ssh-config.sh`'s `StrictHostKeyChecking yes` to `accept-new` (Row 1) under both `NO_TOFU_SCANNER=rg` and `NO_TOFU_SCANNER=git` | RED |
| 2 | Run guard against an empty git tree (`NO_TOFU_ROOT=$EMPTY`, 0 files scanned — own dispatch anti-vacuity check, Row 2 / G2-5 / G7-5) | RED |
| 3 | Plant a compliant file plus a second, new file carrying a raw dial (`-W 10.0.1.11:22`, G2-2), or Next.js `[id]` glob path / UTF-16 BOM / NUL-after-8KB / KB `.tf` census violation (`PARITY-multi-red`) under both `rg` and `git` | RED |
| 4 | Set `NO_TOFU_SCANNER=bogus` or `NO_TOFU_SCANNER=rg` with `rg` absent or shadowed by a `ugrep` shim on `PATH` | RED (`rc >= 2`) |
| 5 | Plant non-vacuous symlinks (`SYM-dir -> ../apps/web-platform/infra`, `SYM-file-hit -> ../tests/scripts/test-no-tofu-ssh.sh`, `SYM-dangling -> /nonexistent`, `SYM-tracked-swap`) — must-PASS parity control | PASS |
| 6 | Stub the guard's verdict to `exit 0` at `^set -euo pipefail$` (harness row H-a) | RED (harness fails) |
| 7 | Plant a ~100 KB single line of benign `-o`/`port`/`jump` tokens ending in `${SHKC}=no` (defeats skip-long-lines shortcuts) | RED |

**Anchor.** Stage-1 patterns are constructed directly from the `P_*` variables in `tests/scripts/test-no-tofu-ssh.sh` (no duplicate hand-maintained list) and cross-checked on every CI run against the retained `NO_TOFU_SCANNER=git` oracle inside `tests/scripts/test-no-tofu-ssh-mutation.sh`.

### Guard 2 — Post-merge 5-run `merge_group` timing and repricing follow-through probe

**Property.** `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh` exits `0` (closing `#13881`) if and only if PR `#14184` is merged, 5 post-merge non-expired artifact-bearing green `merge_group` `ci.yml` runs measure `tests/scripts/no-tofu-ssh-mutation` at `median <= 180,000 ms` and `max < 300,000 ms`, AND `$ROOT/scripts/suite-durations.tsv` records `tests/scripts/no-tofu-ssh-mutation` at `<= 180,000 ms` with `src=measured`.

**Assembly.** Every verdict flows through `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh` (`set -uo pipefail`) in strict order: Rule A xtrace refusal (`exit 78`, `PROLOGUE_MAX_CMDS=0`) → prerequisite/clock checks (`exit 2`) → PR `#14184` merge gate (`effective_cutoff = max(SOLEUR_FT_EARLIEST, merged_at)`) → paginated `merge_group` run + non-expired artifact zip sweep (`MAX_ZIP_DOWNLOADS=60`, preferred leg from `$ROOT/scripts/suite-shard-legs.tsv`, `python3 -I` `suite-timings.tsv` parser rejecting skip/fail/zero rows across all `f[2:]` columns) → exact doubled-sum threshold verdict (`exit 1` on `median > 180000` or `max >= 300000`) → `$ROOT/scripts/suite-durations.tsv` strict 3-column parse (`exit 3` on absent/duplicate/malformed/unknown-`src`, `exit 5` if stale `> 180000` or `floor`/`estimate`, `exit 0` if `<= 180000` & `measured`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Run probe under `bash -x` with `GH_TOKEN=dummy` set | RED (`exit 78`) |
| 2 | Supply 4 qualifying post-merge runs plus 2 pre-merge runs (`created_at <= merged_at`) — own dispatch floor | NOT YET (`exit 2`, never `0`) |
| 3 | Supply 4 fast runs (`80,000 ms`) plus a 5th run at `300,000 ms` (boundary `< 300s`) | FAIL (`exit 1`) |
| 4 | Supply 5 qualifying runs (`75,000–120,000 ms`) while `$ROOT/scripts/suite-durations.tsv` still has `337702	measured` or `1746	floor` | ACTION REQUIRED (`exit 5`, never `0`) |
| 5 | Supply 5 qualifying runs (`median == 180,000 ms`, `max == 299,999 ms`) with missing/duplicate/0ms `suite-durations.tsv` row | CANNOT ESTABLISH (`exit 3`, never `0`) |
| 6 | Supply 5 qualifying runs (`median == 180,000 ms`, `max == 299,999 ms`) with `$ROOT/scripts/suite-durations.tsv` repriced to `180000	measured` (must-PASS boundary) | PASS (`exit 0`) |

**Anchor.** Probe thresholds (`180000`, `300000`, `MIN_RUNS=5`) are verified by hermetic staged-fixture unit tests in `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh` (with ADR-193 self-test, conservation, and flush `MIN_CASES`) registered in `scripts/test-all.sh`, and executed live by `.github/workflows/scheduled-followthrough-sweeper.yml` against real GitHub Actions artifacts.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13881] Reduce the 5-run `merge_group` CI median of `tests/scripts/no-tofu-ssh-mutation` (or each split arm) to **`<= 180 s`** and worst-run to **`< 300 s`**." | Phase 1 (`tests/scripts/test-no-tofu-ssh.sh`), Phase 2 (`tests/scripts/test-no-tofu-ssh-mutation.sh`), Phase 3 (`scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh`) | mapped |
| 2 | "[issue #13881] Profile and optimize `tests/scripts/test-no-tofu-ssh.sh` scan cost first before splitting via `--rows` (to avoid duplicating full-tree temp copies across arms)." | Research Insights (Value-Proposition Measurement), Phase 1 (`tests/scripts/test-no-tofu-ssh.sh`), Phase 2 (`tests/scripts/test-no-tofu-ssh-mutation.sh`) | mapped |
| 3 | "[issue #13881] If split via `--rows`, follow the ADR-313 arm-split checklist in `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` (`src=estimate` seeding, distinct-legs totality pass, and zero dropped G1/G2/G7 mutation rows)." | — | descoped — justification: conditional ask ("If split via `--rows`"); measured profiling (~5.8× single-guard speedup + targeted restore) projects ~61s CI median and ~116s slow-VM worst-run (3.0× / 2.6× headroom under <=180s / <300s), so CTO Ruling T1 defers any ADR-313 `--rows` split unless post-merge follow-through `no-tofu-ssh-mutation-runtime-13881.sh` exits 1. Zero G1/G2/G7/G8 rows are dropped. |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `tests/scripts/test-no-tofu-ssh.sh` (single `git ls-files` + `os.lstat` + Stage-1 verbatim-`P_*` `rg -a --encoding none` + Stage-2 `GIT_LITERAL_PATHSPECS=1 git grep --no-index -I` + `NO_TOFU_SCANNER` fallback) | "Profile and optimize `tests/scripts/test-no-tofu-ssh.sh` scan cost first before splitting via `--rows`" (ask 2) | asked |
| `tests/scripts/test-no-tofu-ssh-mutation.sh` (`core.compression=0` setup + targeted per-row restore + differential parity / fail-closed / non-vacuous symlink / long-line rows) | "Reduce the 5-run `merge_group` CI median of `tests/scripts/no-tofu-ssh-mutation` ... to **`<= 180 s`** and worst-run to **`< 300 s`**" (ask 1) | asked |
| `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh` & `.test.sh` | — | inferred — justification: required by plan §2.9.1 (Soak Follow-Through Enrollment Gate) and CTO Ruling T3 because Ask 1's exit criterion is a post-merge 5-run `merge_group` CI measurement plus ADR-242 `suite-durations.tsv` repricing; without an automated probe enrolled on `#13881`, post-merge verification and repricing would rot. |
| `scripts/test-all.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` (incremental registration of follow-through unit test only) | — | inferred — justification: required by `scripts/lint-orphan-test-suites.sh` and `plugins/soleur/test/scripts-shard-manifest.test.sh` so the new `.test.sh` is registered (before `lint-cve-safe-status-live`) and tabled in parity without altering incumbent `tests/scripts/no-tofu-ssh-mutation` (`337702 ms`). |

### Split Assessment

- Subsystems touched: 2 — `tests`, `scripts`
- Planned files: 7 (5 edited, 2 created) | Estimated changed lines: ~935 (of which ~640 are the new follow-through probe + its unit test, mirroring `debug-probe-residue-budget-13882`)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the core optimization diff (`tests/scripts/test-no-tofu-ssh.sh` + `tests/scripts/test-no-tofu-ssh-mutation.sh`) is ~290 lines across 2 files; the remaining ~640 lines are the mandatory §2.9.1 post-merge follow-through probe and its fixture test that must land in the same PR so `soleur:ship` Phase 5.5 Soak Follow-Through Gate passes atomically.

## Acceptance Criteria

- [ ] **AC1 (Guard scan optimization & zero parity drift):** `tests/scripts/test-no-tofu-ssh.sh` performs a single Python-backed `git ls-files` universe enumeration (non-KB + scoped KB census, deduplicated, with `os.lstat` regular-file + memoized ancestor-symlink filtering), launches Guard 7 concurrently, runs a single foreground `env -u RIPGREP_CONFIG_PATH rg --no-config -a --encoding none -j "$RG_THREADS" -l -0` batch loop (`-n 8000`) built verbatim from `P_*` (`(?i-u:...)` / `(?-u:...)` + `(?-u:--rehearsal""-via)`, no `--no-messages`), sorts candidates via `LC_ALL=C sort -z -u`, runs Stage-2 `GIT_LITERAL_PATHSPECS=1 git -C "$ROOT" grep --no-index -I` in 4 parallel groups (preserving 4 separate `DIAL_PATTERNS_{A,W,B,C}` passes and `DIAL_EXEMPT` exclusion in G2-ovr), switches `_grep_o_files`/`_show()`/line `518` to `GIT_LITERAL_PATHSPECS=1`, lazy-evaluates `_line_of()`, retains `NO_TOFU_SCANNER=auto|rg|git` fail-closed fallback, keeps exact 5 Guard 1 self-hits, and emits byte-identical stdout under `NO_TOFU_SCANNER=rg` vs `NO_TOFU_SCANNER=git` (`tests/scripts/test-no-tofu-ssh.sh`).
- [ ] **AC2 (Mutation harness restore optimization, zero dropped rows, & regression coverage):** `tests/scripts/test-no-tofu-ssh-mutation.sh` uses `-c core.compression=0 -c core.looseCompression=0` on `git add -A`, replaces full-tree `_restore` with targeted per-row restore (`rm -f`, `rmdir`, `GIT_LITERAL_PATHSPECS=1 git -C "$COPY" checkout -q -- "${_MODIFIED_FILES[@]}"`) + end-of-suite cleanliness assertions (`git status --porcelain --untracked-files=all` empty + `[[ ! -d "$COPY/tests/scripts/lib" ]]`), retains 100% of existing Guard 1/2/7/8 and H-a/H-b/K-pass rows, asserts `ripgrep` availability under `CI=true`, and passes `PARITY-baseline`, `PARITY-multi-red` (G1, G2 dial+ovr, G8, `[id]` glob, `\xff\xfe` BOM, NUL-after-8KB, KB `.tf` census), `SCAN-*`, `SYM-parity` (`SYM-dir`, `SYM-file-hit`, `SYM-dangling`, `SYM-tracked-swap`), and `PERF-longline` (`tests/scripts/test-no-tofu-ssh-mutation.sh`).
- [ ] **AC3 (Local runtime verification):** `bash tests/scripts/test-no-tofu-ssh.sh` completes in `< 1.5 s` on an unloaded local check (down from `3.74 s` baseline) and `bash tests/scripts/test-no-tofu-ssh-mutation.sh` completes in `< 120 s` locally (projected `~61 s` CI median / `~116 s` slow-VM max, well below `<= 180 s` / `< 300 s`).
- [ ] **AC4 (Post-merge follow-through enrollment & manifest parity):** `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh` and `.test.sh` (both `100755`, `set -uo pipefail`) pass all 6 exit-code scenarios (`0`, `1`, `2`, `3`, `5`, `78`) + `trap '' PIPE` + ADR-193 self-test/conservation/flush `MIN_CASES`, are registered in `scripts/test-all.sh` strictly BEFORE `scripts/lint-cve-safe-status-live`, are tabled via `python3 scripts/regenerate-shard-manifest.py --incremental --write` leaving `tests/scripts/no-tofu-ssh-mutation` byte-identical at `337702	measured`, and `#13881`'s **issue body** carries the `follow-through` label and column-0 directive while the PR body uses `Ref #13881` (not `Closes #13881`).
- [ ] **AC5 (All coupled linters, ratchets, & shard suites green):** all 16 suites exit `0`:
  - `python3 scripts/lint-trap-tempfile-ownership.py --check-highwater`
  - `python3 scripts/lint-shell-capture-exit.py`
  - `python3 scripts/lint-shell-trace-credential-refusal.py`
  - `bash scripts/lint-followthrough-varq-ban.sh`
  - `bash scripts/followthrough-exec-bit.test.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/battery-tag-authorship.test.sh`
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bash scripts/test-all-corpus-weight-budget.test.sh`
  - `bash scripts/test-all-fast-tier-budget.test.sh`
  - `bash scripts/workflow-consumer-suites.test.sh`
  - `bash scripts/test-affected-kb-consumers.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO (`soleur:engineering:cto`) ruled on all three technical forks (2026-12-14):
- **T1:** Option A — optimize `test-no-tofu-ssh.sh` + targeted restore in `test-no-tofu-ssh-mutation.sh`, sequential rows, defer ADR-313 `--rows` split unless post-merge CI runs breach `<= 180s` median / `< 300s` max.
- **T2:** Option A — verbatim `P_*` in Stage-1 `rg --no-config` (`(?i-u:...)` / `(?-u:...)`) over regular non-symlink files from one `git ls-files` walk, Stage-2 `git grep --no-index -I`, fail-closed `NO_TOFU_SCANNER=auto|rg|git` + differential parity test.
- **T3:** Option A with `Ref #13881` — leave `tests/scripts/no-tofu-ssh-mutation` (`337702 ms`) untouched in `scripts/suite-durations.tsv` and enroll `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh` (`exit 5` until repriced, `exit 0` once 5-run timing & repricing both hold).

All other 7 business domains (Marketing, Operations, Product, Legal, Sales, Finance, Support) assessed: not relevant (internal CI verification script optimization; zero user-facing UI, copy, vendor, legal, or financial impact). Product/UX Gate: `NONE` (no UI-surface files touched).

## Test Scenarios

### Differential Migration Loop (Oracle = `NO_TOFU_SCANNER=git`)

Per `differential-migration-testing.md`, `NO_TOFU_SCANNER=git` is the retained control oracle and `NO_TOFU_SCANNER=rg` is the treatment engine:
- **Approved-changes ledger:** Empty — zero behavioral divergence is permitted between `rg` and `git` on any repo input (stdout, file counts, allow-list verdicts, and sorted violation diagnostics must match verbatim under `LC_ALL=C`).

### Acceptance & Regression Scenarios

1. **[integration] Differential baseline parity (`PARITY-baseline`):** Given unmutated `$COPY`, when `NO_TOFU_SCANNER=rg` (reused from baseline) and `NO_TOFU_SCANNER=git` run, then both exit `0` and emit byte-identical stdout.
2. **[integration] Differential 7-class RED parity (`PARITY-multi-red`):** Given simultaneous mutations across G1 (`scripts/zz-par-g1.sh`), G2 dial + override (`scripts/zz-par-g2.sh`), G8 (`scripts/zz-par-g8.sh`), Next.js glob path (`scripts/zz-glob-[id]/evil.sh`), UTF-16 BOM (`\xff\xfe\n` + `${SHKC}=no`), NUL-after-8KB (8,100 bytes + `\0` + `\n${SHKC}=no\n`), and KB `.tf` census (`knowledge-base/zz-par-kb.tf` with `bastion_host = "10.0.1.70"` + `jump = true`), when `NO_TOFU_SCANNER=rg` and `NO_TOFU_SCANNER=git` each run once, then both exit `1`, both report all 7 paths, and `LC_ALL=C sort`-normalized outputs match.
3. **[integration] Full mutation battery with targeted restore:** Given all 96 existing G1/G2/G7/G8 + H-a/H-b/K-pass rows (including `G2-TSV-1` `rm -f` on tracked TSV and `G8-3` creating `tests/scripts/lib`), when `tests/scripts/test-no-tofu-ssh-mutation.sh` runs end-to-end, then 0 rows fail, `git -C "$COPY" status --porcelain --untracked-files=all` is empty, and `tests/scripts/lib` does not exist.
4. **[unit] Fail-closed scanner knob & `ugrep` fallback (`SCAN-*`):** Given `NO_TOFU_SCANNER=bogus`, `NO_TOFU_SCANNER=rg` with a fake `ugrep 6.0.0` `rg` shim or symlinked no-`rg` `PATH`, `test-no-tofu-ssh.sh` exits `>= 2` with stderr diagnostic; given `NO_TOFU_SCANNER=auto` + fake `ugrep` shim against `NO_TOFU_ROOT="$EMPTY"`, it falls back cleanly to `git` and reports `scanned files: 0`.
5. **[integration] Non-vacuous symlink parity (`SYM-parity`):** Given `SYM-dir` (`-> ../apps/web-platform/infra`), `SYM-file-hit` (`-> ../tests/scripts/test-no-tofu-ssh.sh`, 5 Guard 1 hits), `SYM-dangling` (`-> /nonexistent-no-tofu-target`), and `SYM-tracked-swap` (tracked file swapped for symlink to `test-no-tofu-ssh.sh`), when `NO_TOFU_SCANNER=rg bash "$GUARD"` runs, then it exits `0` with exact baseline allow-list counts (zero duplicate hits, zero `rc=2` crashes).
6. **[integration] Pathological long line (`PERF-longline`):** Given a ~100 KB single line of repeated benign `-o`/`port`/`jump` tokens ending in `"${SHKC}=no"`, when `NO_TOFU_SCANNER=rg bash "$GUARD"` runs, then it exits `1` in `< 5 s` naming the planted file.
7. **[unit] Follow-through probe exit matrix (`no-tofu-ssh-mutation-runtime-13881.test.sh`):** Given staged probe + synthesized `suite-durations.tsv` / `suite-shard-legs.tsv` run under `env -i` and `trap '' PIPE`, verify `exit 78` (`bash -x` + `GH_TOKEN`), `exit 2` (PR open / `< 5` post-merge runs / pre-merge runs filtered out / zip cap), `exit 3` (PR closed unmerged / `gh api` error / corrupt zip / absent, duplicate, 0ms, or unknown-`src` `suite-durations.tsv`), `exit 1` (`median > 180000` or `max == 300000`), `exit 5` (`median <= 180000` and `max < 300000` with stale `337702	measured` or `1746	floor`), and `exit 0` (`median == 180000` and `max == 299999` with repriced `180000	measured`).

## References

- Issue: `#13881` (Epic `#11556`)
- Related PRs: `#13684`, `#13849`, `#14031`, `#14042`, `#14120` (sibling `#13882`), `#14184` (this branch's draft PR)
- ADRs: `ADR-237`, `ADR-240`, `ADR-242`, `ADR-313`
- Runbooks: `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`, `knowledge-base/engineering/operations/runbooks/followthrough-convention.md`
- Precedent probes: `scripts/followthroughs/debug-probe-residue-budget-13882.sh`, `scripts/followthroughs/inngest-flip-canary-retired-12878.sh`
