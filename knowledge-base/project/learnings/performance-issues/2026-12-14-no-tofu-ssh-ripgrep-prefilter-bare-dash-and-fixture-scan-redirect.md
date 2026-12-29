---
title: "Two-Stage Ripgrep Prefilter for test-no-tofu-ssh: Bare-Dash Stdin Bypass, Git Pathspec Top-Level Glob, and fixture-scan.py Redirect Traps"
date: 2026-12-14
category: performance-issues
module: tests/scripts, scripts/followthroughs
tags: [ci-performance, ripgrep, git-grep, no-tofu-ssh, mutation-testing, follow-through, fixture-scan, epic-11556]
related_issues: [13881, 11556, 13684, 13849, 14031, 14042, 13882]
related_prs: [14184, 14120, 14157]
---

# Learning: Two-Stage Ripgrep Prefilter for `test-no-tofu-ssh`: Bare-Dash Stdin Bypass, Git Pathspec Top-Level Glob, and `fixture-scan.py` Redirect Traps

## Problem

`tests/scripts/no-tofu-ssh-mutation` jumped to a `337.7 s – 361.9 s` CI `merge_group` median (`569.6 s` worst-run, 30 s below `CORPUS_SUITE_CAP_MS=600000`) after Guards 2, 7, and 8 expanded `tests/scripts/test-no-tofu-ssh.sh` to 21 parallel workers (5 `git ls-files` walks + 15 `git grep --untracked` scans — 12 full-tree over 8,697 files / 140.9 MB + 3 allow-list scans — plus Guard 7 Python YAML) invoked ~96 times per mutation run, alongside ~95 full-tree `git checkout -- . && git clean -fdq` restores in `tests/scripts/test-no-tofu-ssh-mutation.sh`.

While implementing the single-pass Python `git ls-files` + `os.lstat` enumerator, Stage-1 `rg` prefilter, Stage-2 `GIT_LITERAL_PATHSPECS=1 git grep --no-index -I` matcher, targeted `_restore()`, and post-merge 5-run `merge_group` follow-through probe (`scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh`) in PR `#14184` (`Ref #13881`), three non-obvious technical traps surfaced that would recur in future shell/scanner optimizations:

1. **Ripgrep treats a bare `-` operand as `<stdin>` even after `--`:** Passing a tracked/untracked repo-root file named `-` to `rg ... -- "${_batch[@]}"` causes `rg` to read `<stdin>` instead of the file on disk — a silent false-negative security bypass if a file named `-` carries a forbidden SSH option.
2. **`git ls-files -- 'knowledge-base/**/*.tf'` misses top-level `knowledge-base/foo.tf`:** Without `:(glob)` magic, git pathspecs interpret `**` as literal wildcards separated by a required `/`, silently skipping direct children of `knowledge-base/` while matching nested paths.
3. **`fixture-scan.py --rule relative` flags bash `[[ ! "$a" > "$b" ]]` as a shell redirect:** Static regex scanning for `> "$VAR"` inside bash scripts cannot distinguish `[[ ... > ... ]]` lexicographic string comparison from file redirection, tripping `plugins/soleur/test/fixture-relative-assert.test.sh` at pre-push ratchet time.

## Solution

1. **Two-stage `rg` + `git grep` scanner (`tests/scripts/test-no-tofu-ssh.sh`):**
   - Collapsed 5 `git ls-files` calls into one `python3 -I` enumerator launching two parallel `git ls-files -z --cached --others --exclude-standard` queries: non-KB (`-- . ':(exclude)knowledge-base/**'`) and scoped KB census (`-- 'knowledge-base/*.tf' 'knowledge-base/*.tftest.hcl' 'knowledge-base/*.tf.json' 'knowledge-base/*.test.sh'`, which matches both top-level and arbitrarily nested paths under `knowledge-base/`).
   - Filtered every path (tracked and untracked) via `os.lstat` (`S_ISREG`) + memoized ancestor-directory non-symlink checks (`ancestors_ok()`), emitting byte-budgeted `ARG_MAX`-safe batch files with `./`-prefixed paths (`b"./" + p`) so a repo-root file named `-` becomes `./-`.
   - Derived Stage-1 `RG_PATTERNS` programmatically from `ALL_PATTERNS` / `DIAL_PATTERNS` / standalone `P_*` (zero hand-duplicated regexes) and ran one foreground `env -u RIPGREP_CONFIG_PATH rg --no-config -a --encoding none -j "$RG_THREADS" -l -0` (`</dev/null`, `RG_THREADS` clamped to `[1, 4]` with `sysctl` fallback, fail-closed `rc > 1 -> exit 2`), stripping `${_c#./}` before feeding 5 parallel Stage-2 `GIT_LITERAL_PATHSPECS=1 git -C "$ROOT" grep --no-index -I` groups with fixed-string `--and` prefilters.
   - Reduced single guard latency from `2,741 ms` (`git`) to `932 ms` (`rg`) locally with byte-identical stdout.
2. **Targeted per-row restore & tightened parity (`tests/scripts/test-no-tofu-ssh-mutation.sh`):**
   - Added `-c core.compression=0 -c core.looseCompression=0` to `git add -A` and replaced full-tree `_restore` with targeted `rm -f` / deepest-first `rmdir` / `GIT_LITERAL_PATHSPECS=1 git -C "$COPY" checkout -q -- "${_MODIFIED_FILES[@]}"`.
   - Expanded differential/security coverage to 109 rows (`PARITY-baseline`, 8-class `PARITY-multi-red` including root `-`, `[id]` glob, UTF-16 BOM, NUL-after-8KB, KB `.tf` census; non-vacuous `SYM-parity` including ancestor-dir symlink; `SCAN-*`; isolated `<5s` `PERF-longline`), dropping total local wall time from ~`340 s` to `87 s` (`126 s` under load 16+).
3. **Avoid `>` inside `[[ ... ]]` in bash scripts subject to `fixture-relative-assert`:**
   - Replaced `[[ ! "$created" > "$EFFECTIVE_CUTOFF_ISO" ]]` with `[[ "$created" < "$EFFECTIVE_CUTOFF_ISO" || "$created" == "$EFFECTIVE_CUTOFF_ISO" ]]` in `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh`.

## Key Insight

When replacing `git grep` with a ripgrep Stage-1 prefilter in a security guard:
- Prefix every relative path operand with `./` AND close stdin (`</dev/null`) so a repo-root `-` file cannot bypass Stage 1 via ripgrep's stdin convention.
- Always pair `-a --encoding none` (without `--crlf`) on Stage-1 `rg` with `GIT_LITERAL_PATHSPECS=1 git grep --no-index -I` on Stage 2, and assert parity on an 8-class synthetic fixture (`-`, `[id]`, UTF-16 BOM, NUL-after-8KB, KB `.tf`, ancestor symlink).
- In bash scripts scanned by `fixture-scan.py --rule relative`, write `[[ "$a" < "$b" || "$a" == "$b" ]]` instead of `[[ ! "$a" > "$b" ]]`.

## Session Errors

1. **`technical-ruling-gate.sh` failed (`rc=1`) after planning** — `decision-challenges.md` contained unescaped pipes (`NO_TOFU_SCANNER=auto|rg|git`) splitting table cells and an unruled `Brand-survival threshold` technical row.
   - **Recovery:** Removed pipes from the prose cell and spawned `soleur:engineering:cto` to rule on `brand_survival_threshold: none`; re-ran `technical-ruling-gate.sh --branch` (`[PASS]`).
   - **Prevention:** Avoid bare `|` inside Markdown table cells (write `or` or escape `\|`) and verify every `Class: technical` row carries a `Ruled by CTO agent, YYYY-MM-DD:` citation before exiting planning.
2. **`git ls-files -- 'knowledge-base/**/*.tf'` missed top-level `knowledge-base/zz-par-kb.tf`** — Caught by a pre-implementation probe before coding.
   - **Recovery:** Used `'knowledge-base/*.tf'` (and `.tftest.hcl`, `.tf.json`, `.test.sh`), verified matching both top-level and nested paths.
   - **Prevention:** Remember git's default pathspec wildcard `*` crosses `/` while `**/*.ext` requires a subdirectory unless prefixed with `:(glob)`; always probe top-level + nested fixtures against `git ls-files`.
3. **`test-no-tofu-ssh-mutation.sh` failed 1/107 rows (`targeted _restore cleanliness`) & `PERF-longline` took 12 s on first run** — `$COPY` has no initial commit so `git status --porcelain` lists all 8,697 staged `A  ` files; `tests/scripts/lib/` already exists in the repo; and `PERF-longline` used `-p 2200` which matched `P_LPORT` (`-p 22[0-9]{2}`) 4,096 times on a single 160 KB line.
   - **Recovery:** Checked `git diff --name-only` + `git ls-files --others` + specific newly created dirs/files, and switched the benign padding token to `-p 8080` (`PERF-longline` dropped from `12 s` to `<1 s`).
   - **Prevention:** In uncommitted staging repos (`git init && git add -A`), check `git diff --name-only` + `git ls-files --others` rather than `git status --porcelain`; construct negative padding tokens that do not match any sibling guard regex.
4. **`lint-followthrough-varq-ban.sh` failed (`rc=1`) on Rule 3** — `TARGET_SUITE="tests/scripts/no-tofu-ssh-mutation"` matched Rule 3's `tests/scripts/...` repo-path extractor even though it is a suite-ID key in `suite-durations.tsv`.
   - **Recovery:** Annotated the line with `# repo-path: runtime (suite-id key in suite-durations.tsv, not a file path)`.
   - **Prevention:** Run `bash scripts/lint-followthrough-varq-ban.sh` immediately after authoring any `scripts/followthroughs/*.sh` script and annotate non-path suite-ID literals explicitly.
5. **`workflow-consumer-suites.test.sh` failed 2/94 (`L2`/`L4` `reason=unresolved`)** — New `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh` was registered in `scripts/test-all.sh` while still untracked (`??`), making it invisible to `git ls-files`.
   - **Recovery:** `git add`-ed the new follow-through files; `workflow-consumer-suites.test.sh` passed `94/94`.
   - **Prevention:** `git add` newly created test suites before running manifest/consumer verification suites (`workflow-consumer-suites.test.sh`, `scripts-shard-manifest.test.sh`).
6. **`review-scan-gate.sh` repo copy hit transient `unscannable-timeout-high-load` on `scripts/test-all.sh` (`load=13.76/16`)** — High sibling-worktree load caused one file timeout.
   - **Recovery:** Re-ran once per its `next:` directive; returned `ok scanned=5 unscannable=0`.
   - **Prevention:** Honor `review-scan-gate.sh`'s built-in retry guidance when host load spikes rather than treating a transient timeout as a permanent defect.
7. **Unintended multi-occurrence `edit_file` replacement on `set -euo pipefail` in `test-no-tofu-ssh-mutation.sh`** — Adding `unset NO_TOFU_SCANNER` after `set -euo pipefail` also replaced the `sed` literal inside Row `H-a`.
   - **Recovery:** Immediately caught via `git diff` and reverted the `H-a` line.
   - **Prevention:** Include surrounding context lines in `edit_file` `Target` strings whenever targeting common lines like `set -euo pipefail`, and inspect `git diff` after every edit.
8. **Multi-seat review panel findings (`c5c237af7a`)** — Surfaced a nonexistent `--from-runs` flag in the `exit 5` remediation hint, bare `-` ripgrep stdin bypass even after `--`, vacuous `SCAN-auto-fallback` on `$EMPTY`, unexercised `ancestors_ok()` in `SYM-parity`, missing `SCAN-rg-stage1-error`, hand-duplicated `RG_PATTERNS`, missing Stage-2 `--and` prefilters, `RG_THREADS` throttling, and follow-through test boundary/diagnostic gaps.
   - **Recovery:** Fixed all 14 deduplicated P1/P2/P3 findings in `c5c237af7a` and re-verified with 5 targeted fix-round review seats (`0 P1 / 0 P2`).
   - **Prevention:** Verify every CLI flag mentioned in remediation messages against the target script's `--help`/argparse source before committing, prefix `rg` file operands with `./` + `</dev/null`, and test `auto`-fallback on a non-empty violation fixture rather than an empty tree.
9. **`pre-push-ratchet-lane.sh` caught `fixture-relative-assert` RED on `c5c237af7a`** — `[[ ! "$created" > "$EFFECTIVE_CUTOFF_ISO" ]]` triggered `fixture-scan.py`'s `> "$VAR"` redirect detector.
   - **Recovery:** Rewrote as `[[ "$created" < "$EFFECTIVE_CUTOFF_ISO" || "$created" == "$EFFECTIVE_CUTOFF_ISO" ]]` in `473bb1cb04`; `fixture-relative-assert.test.sh` passed `63/63`.
   - **Prevention:** Avoid `>` inside bash `[[ ... ]]` string comparisons in scripts covered by `fixture-relative-assert`; use `<` + `==`, and run `scripts/pre-push-ratchet-lane.sh` before review finalization.
10. **Stray untracked file `24` left in worktree after `token-sweep-preflight.sh`** — Contained the Guard 8 rehearsal flag, tripping Guard 8 census.
    - **Recovery:** Inspected and deleted `24`; `test-no-tofu-ssh.sh` passed immediately.
    - **Prevention:** Run `git status --short` before invoking repo-scanning guards so stray temporary files do not pollute `--untracked` censuses.

## Tags
category: performance-issues
module: tests/scripts, scripts/followthroughs
