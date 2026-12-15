---
title: "Shard rebalance 5-run windows are bimodal-sensitive — re-verify thresholds after refresh and use --incremental on post-review merge sync"
date: 2026-12-10
category: engineering
tags: [ci-sharding, regenerate-shard-manifest, fast-tier-budget, merge-conflict, bimodal-timing]
symptoms: ["swapping one run in a 5-run merge_group window flipped debug-probe-residue.test.sh from 54.3 s to 9.45 s and pushed a newer window past the 600 s corpus cap", "merging origin/main mid-review conflicted on suite-durations.tsv and suite-shard-legs.tsv"]
module: CI test-scripts sharding (scripts/regenerate-shard-manifest.py)
synced_to: []
component: process
problem_type: workflow_issue
resolution_type: process-correction
root_cause: GitHub Actions runner cohorts have ~1.45x-1.86x slow-VM variance; a 5-run median sits on a discrete 3-vs-2 split, so shifting the window by 1-2 runs can invert threshold crossings (10 s fast-tier, 600 s corpus cap) and widen sticky-LPT spread
severity: medium
---

# Shard rebalance 5-run windows are bimodal-sensitive

## Problem

While executing `#13849` (PR `#13877`, K=12 `test-scripts` shard rebalance under epic `#11556`), two timing-window traps surfaced during the plan-to-work refresh and the post-review `origin/main` merge sync:

1. **One-run shift inverted a fast-tier threshold:** The plan sampled runs `48463435357`..`48431032452`, where `plugins/soleur/test/debug-probe-residue.test.sh` had median `54,318 ms` (3 slow runs, 2 fast runs) and appeared to exceed `LOCAL_FAST_CAP_MS=10000`. When work refreshed to `48516153316`..`48436820413`, one slow run dropped off and the median fell to `9,449 ms` (3 fast `8.3-9.4 s`, 2 slow `54.3-54.6 s`), well under the `10,000 ms` cap. Continuing with the plan's stale demotion would have unnecessarily removed a compliant suite from `ALWAYS_ON_SUITES` and added a 37-entry `AFFECTED_*_PATHS` array.
2. **Re-pricing from a slow-VM-skewed window on post-review merge sync degraded balance:** After review completed, `#13836` landed one new 2 s suite (`scripts/followthroughs/web-platform-node24-pqc-13769`) on `origin/main`, making PR `#13877` `DIRTY` on `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`. Testing a fresh 5-run re-price (`48572693831`..`48537647371`) showed a slow-VM-heavy cohort pushing two suites (`test-all-affected-b` at `768.5 s`, `test-all-affected-c` at `687.7 s`) above the `600 s` corpus cap and widening leg spread from `67.5 s` to `420.7 s`.

## Solution

1. **Re-evaluate every threshold decision on the exact `--write` timing window:** When refreshing the 5-run `merge_group` window at work start, re-check every fast-tier (`10,000 ms`), corpus (`600,000 ms`), and exemption-slack (`1.30x`) decision against the refreshed medians before applying plan-stage demotions. For `#13849`, a CTO re-ruling (Option A) kept `debug-probe-residue.test.sh` (`9,449 ms`) in `ALWAYS_ON_SUITES`, demoted only `scripts/rename-guard` (`13,568 ms`), and tracked the bimodal slow-VM spikes in `#13882`.
2. **Use `--incremental --write` for post-review `origin/main` suite additions:** When `origin/main` adds or removes a handful of suites after a full 5-run rebalance has already been reviewed, resolve the TSV conflict by taking the branch's reviewed 5-run tables and running `python3 scripts/regenerate-shard-manifest.py --incremental --write` on the merged `scripts/test-all.sh`. This registers only the newly landed suite(s) (`#13836`'s 2 s suite landed on leg `2/12`, keeping spread at `69.2 s` and preserving `# growth-acked=`) without invalidating the 834 reviewed medians or rolling the dice on a slow-VM-skewed window.

## Session Errors

1. **Concurrent `origin/main` landings conflicted on shard TSVs (`#13374`, `#13856`, `#13836`):** Resolved via full regeneration during pre-review rebase and `--incremental --write` during post-review merge sync (existing automation gap tracked in `#13533`).
   - **Prevention:** After merging `origin/main` into an already-reviewed rebalance PR, preserve the reviewed `suite-durations*.tsv`/`suite-shard-legs*.tsv` and run `regenerate-shard-manifest.py --incremental --write` instead of hand-merging TSV hunks or re-sampling an unreviewed slow-VM window.
2. **Stale plan-window measurements propagated into implementation docs and tests:** Refreshing the 5-run window shifted `debug-probe-residue.test.sh` (`54.3 s -> 9.45 s`), `lint-orphan-test-suites-mutations-b` (`310.8 s -> 523.8 s`), `no-tofu-ssh-mutation` (`leg 3/12 -> 5/12`), and `pr-battery-gate-saving-9323.test.sh` (`~770 -> ~1070`). Caught by the 9-seat review panel and fresh-eyes verifier, resolved via CTO re-rulings (Option A + Option A1).
   - **Prevention:** Immediately after running `--write`, diff every numeric figure in `plan.md`, `tasks.md`, the sharding runbook, and downstream tests against the newly written TSVs before spawning review seats.
3. **`seat-liveness.sh mark --status completed` failed with `unknown argument --status`:** Caused advisory `sweep` to print `status=crash` even though all 9 review seats returned full reports.
   - **Prevention:** Check `<script> --help` before guessing CLI flag names on unfamiliar helper scripts.
4. **Untracked scratch file `./24` left in worktree after `token-sweep-preflight.sh` run:** Caught by the fresh-eyes verifier before merge sync and removed via `rm -f ./24`.
   - **Prevention:** Always run `git status --porcelain --untracked-files=all` after running test suites or token sweeps and remove suite scratch files before merging or committing (documented in `ready-run-wait.md`).
5. **Tested fresh 5-run re-price (`48572693831`..`48537647371`) after `#13836` merge and abandoned it:** That window had heavy slow-VM skew (two suites `> 600 s`, `420.7 s` spread).
   - **Prevention:** Always dry-run a new 5-run window in scratch and check max suite weight (`<= 600 s`) and leg spread before overwriting a reviewed manifest.
6. **`session-state.md` missed blank lines after headings (markdownlint MD022/MD032):** Caught locally by `npx markdownlint-cli2` before pushing the fix-round trailer.
   - **Prevention:** Run `npx markdownlint-cli2` on every modified markdown file (including `session-state.md`) before committing.

## Related

- Issue `#13849` / PR `#13877` / Epic `#11556`
- Follow-up issues: `#13881` (`tests/scripts/no-tofu-ssh-mutation`), `#13882` (`plugins/soleur/test/debug-probe-residue.test.sh`), `#13533` (`resolve-regenerable-conflicts.sh` shard tables)
- Runbook: `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
