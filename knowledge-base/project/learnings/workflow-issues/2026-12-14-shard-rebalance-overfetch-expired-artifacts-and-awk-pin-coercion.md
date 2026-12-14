---
title: "Shard rebalance over-fetch expired artifacts, bearing-check parity, and awk pin coercion"
date: 2026-12-14
category: workflow-issues
module: CI Sharding & Balance Watch
tags: [ci, sharding, rebalance, github-artifacts, awk, mutation-testing, watch-script]
symptoms:
  - "docs-only merge_group runs starved 5-run shard rebalance and balance-watch windows"
  - "4x over-fetch walked into older runs whose GitHub Actions artifacts had expired: true"
  - "file-existence bearing check counted suite-timings.tsv files with only __run_boundary/skip=/FAIL/KILLED/TRIPWIRE rows that merge_tsv() drops"
  - "hostile awk regex-pin fixture used badnl (coerces to 0), making it vacuous when the regex was removed"
---

# Learning: Shard rebalance over-fetch expired artifacts, bearing-check parity, and awk pin coercion

## Problem

While executing Epic `#11556` Lever A (`#14042`, PR `#14157`) to rebalance the `K=12` `test-scripts` light shards and `K=3` heavy shards from 5 fresh `merge_group` runs, three subtle defects surfaced across the implementation and two targeted review rounds:

1. **Expired artifacts under 4x over-fetch:** Extending `scripts/regenerate-shard-manifest.py --runs N` to fetch `max(4*N, 20)` candidate runs so leading/interleaved docs-only `merge_group` runs could be skipped also pushed the scan deeper into older runs. In GitHub Actions, older runs can still list `suite-timings-*` artifact objects with `"expired": true`. Attempting to download expired artifact objects inside `fetch_timings_from_run()` caused an uncaught failure instead of skipping the run like an artifact-less run.
2. **Bearing-check parity drift:** In `scripts/watch-shard-balance-11564.sh`, the initial `bearing=1` predicate checked only whether any `suite-timings.tsv` file existed after `gh run download`. A run whose downloaded TSV contained only `__run_boundary`, `skip=`, `FAIL`, `KILLED`, or `TRIPWIRE` rows (which `regenerate-shard-manifest.py`'s `merge_tsv()` skips) was miscounted as bearing, starving the 5-run sample silently.
3. **Vacuous awk regex-pin fixtures and exact-equality redirect baselines:**
   - `scripts/watch-shard-balance-11564.sh` is pinned to an exact redirect-arm count (`5`) in `plugins/soleur/test/fixture-relative-assert.baseline.txt`, so adding a second `>> "$WORK/legs.txt"` arm breaks `plugins/soleur/test/fixture-relative-assert.test.sh`.
   - When adding a hostile test fixture (`S28b`) to pin the `^[0-9]+$` regex guard on `GROUP_SHAPE` / `LEG_PREDICTED`, using `badnl` coerced to `0` in `awk`, which passed the assertion even if the regex guard was deleted.

## Solution

1. **Skip expired artifacts under `allow_empty=True` (keep explicit `--run` fail-closed):** In `scripts/regenerate-shard-manifest.py` `fetch_timings_from_run()`, filter out expired `suite-timings-*` entries (`a.get("expired")` truthy) so `--runs N` (`allow_empty=True`) skips runs with only expired artifacts and continues walking the `max(4*N, 20)` pool, while an explicit `--run <id>` (`allow_empty=False`) still calls `die()` when zero usable artifacts exist.
2. **Match `merge_tsv()` exactly in the shell bearing predicate:** In `scripts/watch-shard-balance-11564.sh`, validate run IDs against `^[0-9]+$` under `while IFS= read -r rid`, pin `-R "$GH_REPO"`, bound with client-side `SCAN_LIMIT`, and check downloaded `$ARTIFACT_NAME_RE` directories' `suite-timings.tsv` files via an `awk` predicate matching `merge_tsv()`'s usable-row filter (`NF>=2 && $1 !~ /^__run_boundary/ && $2 ~ /^[0-9]+$/ && $3 !~ /^skip=/ && $3 != "FAIL" && $3 != "KILLED" && $3 != "TRIPWIRE"`).
3. **Fold redirects to preserve exact baselines and mutation-test hostile awk pins:**
   - Fold `GROUP_SHAPE` into the single existing `>> "$WORK/legs.txt"` arm in `scripts/watch-shard-balance-11564.sh` so the baseline count remains `5`.
   - Use leading-digit malformed tokens (`2bad`, which `awk` coerces to `2` instead of `0`) and a real `LEG_PREDICTED light;evil` injection row in `S28b`, and assert both the numeric outcome and `"$OUT" != *'evil'*` so removing the regex immediately breaks the test.

## Key Insight

- **Over-fetching widens the age horizon, not just the run count:** Any GitHub Actions artifact scanner that walks past N runs must treat `"expired": true` as non-bearing in auto-discovery while keeping explicit `--run <id>` fail-closed.
- **Upstream prefilters must match downstream acceptance predicates:** File existence is weaker than usable-row existence; if the downstream consumer (`merge_tsv()`) filters `__run_boundary`, `skip=`, and failed rows, the upstream bearing counter must apply the same filter.
- **In `awk`, leading-alpha strings coerce to `0`, hiding missing regex guards:** Always test numeric-validation pins with leading-digit junk (like `2bad`) and verify the test fails when the regex is removed.

## Session Errors

- **`emit-review-trailer.sh --pr 14157` exited 2 (`unknown argument '--pr'`)** — Recovery: inspected `--help` and ran without `--pr`. — Prevention: inspect `--help` on plugin helper scripts before passing assumed flags (one-off).
- **Bash syntax error (`unexpected token '-q'`) from misplaced `]]` in `S29a` of `scripts/watch-shard-balance-11564.test.sh`** — Recovery: fixed conditional syntax and re-ran `39/39` assertions. — Prevention: run `bash -n` and execute the edited test file immediately after edits (one-off).
- **Misquoted merge-base weight (`559,517 ms` vs actual `529,375 ms`) for `scripts/test-all-group-affected` in runbook and plan prose** — Recovery: verified exact value from `git show origin/main:scripts/suite-durations.tsv` and updated both docs. — Prevention: extract committed TSV numbers directly from `origin/main` rather than copying figures from intermediate research notes (recurring; null guardrail: none).
- **Round-1 review caught unquoted `for rid in $runs`, missing `-R "$GH_REPO"`, file-existence bearing check, and expired-artifact crash in over-fetch** — Recovery: fixed all four in commit `1d9d06560f` and verified `0/0/0` across five targeted seats. — Prevention: covered by `plugins/soleur/test/regenerate-shard-manifest.test.sh` (`Z10a`–`Z10g`) and `scripts/watch-shard-balance-11564.test.sh` (`S25`–`S29b`).
- **Initial `S28b` hostile pin (`badnl`) was vacuous under `awk` numeric coercion** — Recovery: replaced with `2bad` + `LEG_PREDICTED light;evil` in commit `5b2360c46e` and re-verified `0/0/0` with `test-design-reviewer`. — Prevention: mutation-test regex pins with leading-digit malformed tokens (`2bad`) rather than leading-alpha strings (covered by `S28b`).
- **Stray untracked file `24` left in worktree root** — Recovery: deleted `24` after fresh-eyes verification pass flagged it. — Prevention: run `git status --short` before emitting review trailers and before staging commits (one-off).

## Tags

category: workflow-issues
module: ci-sharding
