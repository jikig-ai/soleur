---
title: "Docs-only merge_group wall-clock reduction, Git 2.34.1 Playwright container ownership (#10287), and CI fixture pitfalls"
date: 2026-12-11
category: ci-workflow
module: ci-oracle-lane
tags: [ci, merge-group, wallclock, playwright, safe-directory, git-fixtures, oracle-lane]
issues: [13850, 10287, 11556, 12262]
pr: 13970
---

# Learning: Docs-only `merge_group` Wall-Clock Reduction, Container `safe.directory` (`#10287`), and CI Fixture Pitfalls

## Problem

1. **Docs-only `merge_group` runs took ~33 minutes (`48346297595`):**
   - `oracle-index-check` (5 matrix shards) carried `fetch-depth: 0` + a redundant `Fetch origin/main` step (`#12262`/`#12274`) because `scripts/test-all-affected.test.sh::build_sandbox` injected `SANDBOX_DIFF_NAMES` without defaulting `_diff_detect_ok=1; _diff_head_ok=1`, causing sandbox rows to degrade to `undecidable-diff` whenever `origin/main` was absent.
   - `oracle-index-check` ran all 10 oracle manifest suites even on pure plain-docs diffs that touched neither `scripts/lib/test-affected-paths.sh`, nor oracle data paths, nor `diagrams/*`, nor deletions/exec-mode changes.
   - `e2e` ran for ~8 minutes on every `merge_group` run (because `scripts/ci-e2e-classify.sh` rejected `merge_group`), AND silently fell back to full `e2e` even on docs-only `pull_request` runs (`#10287`) because `mcr.microsoft.com/playwright:v1.58.2-jammy` runs as `uid=0` with Git 2.34.1 on a host `uid=1001` bind mount after `actions/checkout`'s temporary `HOME` vanishes, triggering `fatal: detected dubious ownership`.
2. **Subtle test-fixture and repo-wide ratchet pitfalls surfaced during implementation and ADR-267 fix rounds:**
   - Git 2.34.1 ignores `-c safe.directory` and trailing `/*` globs (requires Git >= 2.46).
   - `git update-index --chmod=+x` updates only the index, leaving the working-tree file `0644`; a later `git add -- <file>` under default `core.filemode=true` silently reverts the index back to `100644`, turning an intended `M:100755:100755` fixture into `M:100755:100644`.
   - Shortening a comment in `plugins/soleur/test/ci-e2e-skip-anchors.test.sh` that named `plugins/soleur/test/ci-shard-totality-skip.test.sh` broke `test-affected-kb-consumers.test.sh` row `b1` (1-hop baseline row).
   - Splitting a `cp` command across lines with `\` tripped `fixture-scan.py --rule relative` because the scanner inspects the last operand on the `cp` line as the destination.

## Solution

1. **Cleared `#12262` `fetch-depth: 0` debt:** Updated `scripts/test-all-affected.test.sh::build_sandbox` so setting `${SANDBOX_DIFF_NAMES+x}` defaults `_diff_detect_ok=1; _diff_head_ok=1` strictly before explicit `SANDBOX_DETECT_OK`/`SANDBOX_HEAD_OK` overrides (`h`, `i`, `p3`, `sc7`), dropped `oracle-index-check` to `fetch-depth: 1`, removed `Fetch origin/main`, and added a committed Guard 3 depth-1 regression test in `scripts/ci-oracle-lane.test.sh`.
2. **Added fail-closed `docs_only` output (`oracle-selection` -> `oracle-index-check`):** Emitted `docs_only=true` from `scripts/ci-oracle-lane.sh` iff `oracle_only=true` and every changed entry is `(A, 000000->100644)` or `(M, 100644->100644)` under non-diagram docs with zero `ORACLE_INDEX` or `is_oracle_data_path` edits. Kept `oracle-index-check` job-level `if:`/`needs:` and the `test` aggregator (`AGG_DIGEST`) byte-identical while skipping checkout and manifest execution strictly after `ORACLE_LEG` validation.
3. **Fixed `#10287` and fast-pathed `e2e` on `merge_group`:** Inside `Classify e2e applicability`, allocated a container-local `/tmp/e2e-classify.XXXXXX` scratch directory (keeping host-mounted `$RUNNER_TEMP` clean), wrote exact `safe.directory=$(pwd -P)` and `core.quotePath=true` via `GIT_CONFIG_GLOBAL`, validated `merge_group` SHAs (`40-hex`, `cat-file -t = commit`, `HEAD == MERGE_GROUP_HEAD_SHA`, `is-ancestor`), diffed `${MERGE_GROUP_BASE_SHA}..${MERGE_GROUP_HEAD_SHA}`, executed base-sourced `scripts/ci-e2e-classify.sh`, returned literal `APPLICABLE=true` on `push`/other events, tightened all 4 heavy/upload step gates to `!= 'false'`, and pinned static `apps/web-platform/e2e/` repo-doc disjointness.

## Key Insight

- **Container Git 2.34.1 `safe.directory` rule:** Never rely on `-c safe.directory`, trailing `/*` globs, or `actions/checkout`'s transient `HOME` inside older Ubuntu Jammy containers; write `safe.directory = $(pwd -P)` into a container-local `/tmp` config exported as `GIT_CONFIG_GLOBAL` and verify it with a non-vacuous `git` shim over a symlinked repo path.
- **Fixture mode preconditions:** Whenever a git fixture claims to test a preserved executable mode (`M:100755:100755`), `chmod +x` the working-tree file AND assert the raw diff header (`^:100755 100755 `) directly so `core.filemode=true` cannot silently downgrade the fixture into a duplicate of `100755 -> 100644`.

## Session Errors

1. **`test-affected-kb-consumers.test.sh` `b1` failure after comment edit in `ci-e2e-skip-anchors.test.sh`** — Recovery: restored the comment reference to `plugins/soleur/test/ci-shard-totality-skip.test.sh` and re-ran `test-affected-kb-consumers.test.sh` (32/32 PASS). — **Prevention:** Before editing comments in registered `*.test.sh` files, check `scripts/test-affected-kb-consumers.baseline.txt` for 1-hop path references and run `scripts/test-affected-kb-consumers.test.sh`.
2. **Assumed nonexistent `scripts/lib/test-relevance.sh` in Guard 3 `cp`** — Recovery: read `REL_LIB=` in `scripts/test-all-affected.test.sh` (`scripts/lib/test-relevance-paths.sh`) and updated the copy loop. — **Prevention:** Always read variable definitions (`REL_LIB=`) directly from the source script instead of inferring filenames from memory.
3. **Multi-line `cp ... \` tripped `fixture-relative-assert.test.sh` (`2 -> 3` sites)** — Recovery: replaced the line-continued `cp` with a single-line `for` loop whose destination is `"$_d1/sbx/lib/"` on the same line (63/63 PASS). — **Prevention:** Keep `cp`/`mv` invocations on a single line with a guarded fixture destination, and run `fixture-relative-assert.test.sh` after editing any `*.test.sh`.
4. **Restricted `PATH="$BIN"` caused `test-all.sh` sandbox to exit 1 in Guard 3** — Recovery: passed full `PATH`, `SOLEUR_DISABLE_SESSION_STATE=1`, and `TEST_TIMING_LOG` matching `test-all-affected.test.sh::run_arm` (6798/6798 PASS). — **Prevention:** Mirror the target suite's exact `run_arm` environment when extracting and driving a sibling test harness.
5. **`mod_exec_doc` fixture silently reverted to `100644` on `git add --` (caught in ADR-267 fix-round 1)** — Recovery: added `chmod +x` before initial commit, asserted `^:100755 100755 ` raw diff precondition, and added a 42nd mutant widening `M:100644:100644` (42/42 killed). — **Prevention:** Pair `git update-index --chmod=+x` with `chmod +x` on the working-tree file and assert the fixture's raw `git diff --raw` mode header explicitly.
6. **Attempted to invoke nonexistent `scripts/prepush-secret-scan.sh`** — Recovery: ran `gitleaks protect --staged --no-banner` (0 leaks). — **Prevention:** Check exact script path before invoking pre-push helpers (`gitleaks protect --staged` and `scripts/pre-push-ratchet-lane.sh`).
7. **`tg6` in `scripts/test-all-affected-c` hit `timeout 300` in depth-1 clone under shared-host load ~28** — Recovery: re-ran the exact `tg6` `--print-selection` command directly in the same depth-1 `origin/main`-absent repo without `timeout 300` (327s, `RC=0`, `MATCHES=9`). — **Prevention:** On heavily contended shared hosts, distinguish `timeout 300` wall-clock starvation from functional depth-1 failures by re-running the isolated command directly inside the same depth-1 clone.

## Tags

- category: ci-workflow
- module: ci-oracle-lane
