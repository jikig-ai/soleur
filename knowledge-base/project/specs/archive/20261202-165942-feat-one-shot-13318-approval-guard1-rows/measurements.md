# Measurements — approval-guard1 row split planning

Retrieved 2026-12-02 from same-day GitHub `merge_group` CI runs. Durations are job runtimes (`started_at` to `completed_at`), not queue time, unless labelled otherwise.

## Fresh critical-path sample

Across complete 2026-12-02 merge-queue runs measured earlier in this planning session:

- approval-guard1 duration: median 1258s (20.97min), min 1185s (19.75min), max 1482s (24.7min).
- approval completion latency: median 1295s, max 2226s.
- latest prerequisite latency: median 2050s.
- In every complete run the latest prerequisite was a `test-scripts (x/12)` leg, not approval-guard1.
- approval finished before the latest prerequisite by median 475s; observed margin range 264–1010s.
- approval queue delay was usually low (median 41s), with outliers 587s and 968s.

Interpretation: approval is already at or above the 20min PR goal and above the 15min merge-queue goal even at its minimum, but splitting it produces little or no immediate umbrella wall-clock improvement while `test-scripts` remains later. The issue's forecast branch is satisfied because approval becomes binding once the sibling lane improves by more than the observed margin.

## Detailed per-row timings

Three same-day approval job logs were parsed by matching the embedded mutant table's 374 ids in order and taking completion-time deltas. `rowsum` excludes the shared setup and control-file pass; `control` is the measured sum of the 36 distinct control-file runs.

| job | full job duration | row-loop sum | all-control sum | row 159 cost | optimal 3-way row maxima | optimal 2-way row maxima |
|---|---:|---:|---:|---:|---|---|
| 143465255093 | 1258s | 1070.5s | 77.6s | 173.1s | 358.6s | 582.6s |
| 143434970505 | 1453s | 1279.5s | 94.8s | 173.5s | 429.8s | 714.7s |
| 143405505858 | 1272s | 1110.2s | 86.5s | 173.3s | 374.1s | 623.9s |
| 143354633849 | 1207s | 1043.1s | 76.1s | 173.1s | 349.9s | 570.4s |

The slow sample's simple additive model reproduces the observed job: 1279.5 row-loop + 94.8 controls + about 105s pre-battery runner/setup ≈ 1479s versus 1453–1482s observed depending on the run/job pairing. This validates measuring fixed duplication instead of assuming linear division.

## Fixed candidate ranges

Candidate `1-148`, `149-241`, `242-374` contiguously tiles 374 rows. Row-loop cost by sample:

| job | 1-148 | 149-241 | 242-374 | worst arm |
|---|---:|---:|---:|---:|
| 143434970505 | 429.8s | 422.8s | 426.9s | 429.8s |
| 143405505858 | 392.1s | 383.1s | 334.9s | 392.1s |
| 143354633849 | 381.2s | 378.4s | 283.5s | 381.2s |

Adding the worst measured all-control pass (94.8s) and approximate 105s pre-battery setup gives a conservative worst arm estimate of about 630s (10.5min). A two-way split can reach about 915s on the slow sample before queueing or runner variance, so it does not safely satisfy the 15min merge-queue goal. A four-way split saves only about another minute of worst-arm wall while adding a runner and another copy of setup/control cost.

## Control-scope tradeoff

Measured control duplication: all 36 control files cost 76.1–94.8s per arm. In the initial candidate partition, running only controls needed by each arm was estimated to save about 28–51s per arm. Because even the all-controls arm remains near 10.5min, the initial design chooses all controls in every arm for simpler exact accounting and independent detector-existence evidence. This is a deliberate cost tradeoff, not an assumption of linear halving.

## Verdict and assertion baseline

The same three logs all end with `mutants selected=374 killed=368 equivalent-survivors=4 residual-gaps=2 unresolved=0; checks=801 pass=801 fail=0`. The current file's `MIN_CHECKS=797` is therefore a floor below the observed straight-line count, not an exact count. A range-aware partial-arm floor must be derived from the actual unconditional assertion count (801 - 374 mutant-row assertions = 427) plus the arm's executed-row count: 575 for rows 1-148, 520 for rows 149-241, and 560 for rows 242-374, assuming the chosen all-controls design keeps the control and detector-existence assertions unconditional. The implementation must re-derive this at write time rather than copying the stale comment arithmetic.

The explicit class membership today is equivalent `G1-R4-allow-on-unknown-outcome`, `G1-W6-abort-during-sleep-not-honoured`, `G1-GD24-factory-head-shape-unchecked`, `G1-ISO7b-hardened-child-cwd-before-the-option-spread`; residual `G1-F5-flag-truthy-is-on`, `G1-DB3-template-built-rpc-name-in-a-tool-builder`. For the proposed ranges this yields: rows 1-148 = 145 must-kill, 2 equivalent, 1 residual; rows 149-241 = 91 must-kill, 1 equivalent, 1 residual; rows 242-374 = 132 must-kill, 1 equivalent, 0 residual.

## Runner/concurrency cost

The current `test-webplat-mutations` job has three matrix children. Splitting approval into three arms raises that to five children: two additional concurrent runners on every non-skipped run. Total approval compute rises because checkout/setup/toolchain installation and all controls are duplicated three times. The compensation is worst-arm runtime falling from roughly 20–25min to roughly 10.5min. Post-merge measurement must compare both per-arm durations and queue delay on the currently binding `test-scripts (x/12)` lane.
## Required-context topology

Planning-time verification, 2026-12-02: `gh api repos/jikig-ai/soleur/rulesets/14145388` shows the active `CI Required` branch ruleset requires aggregate `test` plus named non-matrix contexts (`oracle-review-required`, `tenant-integration-required`, `guards-ruleset`, `e2e`, `quality-guards`, `secret-guards`, `skill-security-scan PR gate`, `vendor-pin-required`, `dependency-review`, `sentry-destroy-required`, `rundevoo-destroy-required`). No `test-webplat-mutations` matrix-child context is directly required. Re-check at PR-ready because rulesets are mutable outside the branch.


## Implementation validation timing

Local authoritative validation run, 2026-12-02 (`--rows 1-148`, rc=0): selected=148, killed=145, equivalent-survivors=2, residual-gaps=1, unresolved=0; checks=575 pass=575 fail=0; elapsed 888s. This host run was concurrent with other focused test suites, so it is a correctness/accounting measurement and a conservative ceiling input, not a clean GitHub-runner duration measurement. The CI timeout ceilings therefore use the fresh CI-derived 10.5min worst-arm model with the repository x1.5+roundup5 rule (20min step), not the contended local 14.8min observation.

## Post-merge-base re-split (2026-12-09)

Merging current `main` grew the upstream mutant table from 374 to 430 rows. The 56 new rows are inserted early in the ordinal space (positions 29-62 and 88-109), so the original ranges could not be retained by renumbering alone.

Fresh local accounting on the merged table:

- `--rows 1-1`: green, selected=1 killed=1, checks=491/491, unconditional-check-base=488, elapsed 145s.
- `--rows 29-34`: green, selected=6 killed=6, checks=496/496, unconditional-check-base=488, elapsed 136s. This sample covers six representative newly inserted migration-SQL rows and shows that those rows are lightweight relative to the legacy websocket outlier.
- Full `scripts-shard-totality-mutations.sh`: 42/42 declared rows executed, 55/55 verdicts passed.

The rebalanced ranges are `1-180`, `181-285`, and `286-430`. The balance model uses the fresh 2026-12-02 per-row CI timing distribution, preserves the measured websocket-mutation outlier, maps legacy rows through the upstream insertions, and treats the newly inserted rows as lightweight using the local sample above. Under that model the three row-loop costs differ by roughly 13-16s rather than the roughly 104s imbalance of the initial mechanically renumbered ranges. Exact postmerge CI durations remain the acceptance measurement.
