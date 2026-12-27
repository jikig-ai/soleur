---
title: Ratchet-lane --enumerate-commands needs SOLEUR_TEST_FORCE_ALL=1 inline and live parity tests must scrub SCRIPTS_SHARD
date: 2026-12-10
category: engineering
tags: [ratchet-lane, test-all, sharding, enumerate-commands, pre-push]
symptoms:
  - "scripts/test-all.sh --enumerate-commands scripts under env -i emits SUITE_COMMAND_DECLINED for --pr-gated --rows suites"
  - "Live parity test invoking test-all.sh --enumerate-commands scripts fails on CI shard legs when SCRIPTS_SHARD is inherited"
module: scripts
synced_to: []
component: test_runner
problem_type: test_failure
resolution_type: code_fix
root_cause: env_scrub_and_inheritance
severity: medium
---

# Learning: Ratchet-lane `--enumerate-commands` needs `SOLEUR_TEST_FORCE_ALL=1` inline and live parity tests must scrub `SCRIPTS_SHARD`

## Problem

1. `scripts/pre-push-ratchet-lane.sh` executes `--enumerate-commands` under `LANE_ENV` (`env -i`), which strips `CI`. Inside `scripts/test-all.sh`, `_diff_touches --pr-gated` only bypasses local diff filtering during `--enumerate-commands` when `CI` or `SOLEUR_TEST_FORCE_ALL=1` is set. Without inline `SOLEUR_TEST_FORCE_ALL=1`, both live `--rows`-split batteries (`scripts/test-all-affected.test.sh` and `scripts/lint-orphan-test-suites.test.sh`) and all three `scripts-heavy` suites emit `SUITE_COMMAND_DECLINED` instead of `SUITE_COMMAND`, leaving `--rows` and `scripts-heavy` skip detection blind on clean trees.
2. Conversely, a test inside a sharded `test-scripts` CI leg that invokes `scripts/test-all.sh --enumerate-commands scripts` directly inherits `SCRIPTS_SHARD` and `TEST_GROUP`. Because `scripts/pre-push-ratchet-lane.test.sh` runs on shard leg 9 while the two live `--rows` suites sit on legs 2, 3, 8, and 10–12, inheriting `SCRIPTS_SHARD` causes a deterministic CI failure even though local runs pass.

## Solution

1. Pass `SOLEUR_TEST_FORCE_ALL=1` inline on the `--enumerate-commands` probe command only (`"${LANE_ENV[@]}" SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh --enumerate-commands "$_grp"`), never inside `LANE_ENV`, so member and branch-touched executions never inherit it.
2. In `scripts/pre-push-ratchet-lane.test.sh` (arm 13i live producer parity), invoke the live runner inside `( cd "$REPO_ROOT" && env -u TEST_GROUP -u SCRIPTS_SHARD -u SOLEUR_SHARD_MANIFEST SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh --enumerate-commands scripts )`, and verify locally under simulated CI env (`SCRIPTS_SHARD=9/12 TEST_GROUP=webplat`).
3. Parse `SUITE_COMMAND` argv strictly via `IFS=$'\t' read -r -a _etoks <<< "$_eargv"` instead of unquoted `for tok in $_eline`, eliminating glob expansion and label-field bleed.

## Session Errors

1. **Planning subagent wrote `technical (CTO)` as the `Class` column in `decision-challenges.md`:** `technical-ruling-gate.sh` rejected it because `Class` must be literally `technical`, `taste`, or `operator (<category>)`.
   **Prevention:** Validate `decision-challenges.md` against `technical-ruling-gate.sh --branch` immediately after planning and spawn `soleur:engineering:cto` to record `Ruled by CTO agent, YYYY-MM-DD:` rows.
2. **Invoked nonexistent `scripts/lint-shell-trace-credential-refusal.sh` and `select-review-seats.sh`:** The actual scripts are `scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main` and `plugins/soleur/skills/review/scripts/fix-round-seats.sh`.
   **Prevention:** Verify script filenames on disk before invoking them rather than assuming `.sh` extensions or seat-selector names.
3. **First draft of live producer parity test (`LIVE_ENUM`) omitted `env -u SCRIPTS_SHARD -u TEST_GROUP`:** Caught by 6 of 7 review seats before merge (would have deterministically failed on CI shard leg 9).
   **Prevention:** Whenever a `*.test.sh` invokes `scripts/test-all.sh` as a subprocess, always scrub `TEST_GROUP`, `SCRIPTS_SHARD`, and `SOLEUR_SHARD_MANIFEST` and test the suite locally with `SCRIPTS_SHARD=9/12 TEST_GROUP=webplat`.
4. **Stray untracked file `24` left in worktree during review setup:** Caught by fresh-eyes verifier and removed before committing.
   **Prevention:** Check `git status --short` before every commit and before running pre-ready sweeps.
