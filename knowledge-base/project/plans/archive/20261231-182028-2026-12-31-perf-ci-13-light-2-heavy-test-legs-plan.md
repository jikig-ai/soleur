---
title: "perf(ci): run 13 light and 2 heavy test legs instead of 12 and 3"
type: chore
date: 2026-12-31
slug: perf-ci-13-light-2-heavy-test-legs
branch: feat-one-shot-14955-13-light-2-heavy-legs
issue: 14955
closes: 14955
lane: cross-domain
domain: engineering
brand_survival_threshold: none
---

# perf(ci): run 13 light and 2 heavy test legs instead of 12 and 3

Spec lacks valid `lane:` (direct one-shot, no spec.md) — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-31, with the CTO, architecture-strategist and code-simplicity-reviewer agents (three, not the
full panel: the change is small and this machine is overloaded).

- Trap 2 is new: mutation row M9 would fail at two heavy legs, in a job that does not block the merge.
- The leg-count sweep and the "no bound changed" check were rewritten, because both could pass with work left undone.
- Not proven yet: `scripts/ci-push-dedupe.test.sh` hit a time limit in the local trial without a verdict, and the totality
  suite and its mutation battery were not run. CI must show all three green.

## Overview

The slowest light leg sets the length of the required `test` check. The heavy legs finish 990 s or more
earlier. This change moves one of the 15 runners from the heavy matrix to the light one. No suite, price,
timeout, cap or bound changes.

PR body: `Closes #14955`, `Ref #11556`, `Ref #14345`.

| | Now (12 + 3) | After (13 + 2) |
|---|---|---|
| Light legs, predicted from the committed prices | 1241.8 to 1314.4 s, spread 72.6 s | **1126.8 to 1185.2 s, spread 58.4 s**, 91 suites move |
| Heavy legs, predicted | 247.7, 292.1, 354.1 s | **412.1 and 481.7 s**, spread 69.6 s, 2 suites move |
| Slowest light leg, suite time, replayed on 12 real queue runs | median 1534 s | **median 1378 s** (111 to 214 s less in every run) |
| Slowest heavy leg, suite time, same replay | median 355 s, highest 459 s | median 473 s, highest 557 s |

The replay takes the per-suite timings of the 12 merge-queue runs listed on epic #11556 (11 before
`b20d704578`, and 52984175631) and adds them up under the new assignment. Setup adds 76 to 144 s to a light leg and
56 to 75 s to a heavy one, once 237 s. In all 12 replayed runs the light legs stay the slowest by at least 774 s.

## Research Insights

**Premise validation.** #14955, #11556 and #14345 are open. The first check of #14955 holds (last comment on
#11556). #14990 and #15056, which the runbook wording point waited for, are both on main. The only open PR that names
#14955 is this branch's own draft, #15085.

**Property list.** (1) The slowest light leg gets shorter. (2) Every suite still runs on exactly one leg. (3) Every
place that mirrors the leg count agrees. (4) Prices keep their true provenance.

**Cut list.** New guard: not needed, the shard totality and manifest suites already cover (2) and (3). Re-price: not
needed, the prices were regenerated on 29 December (nine runs) and #15056 added six more. ADR amendment: CTO ruled none.

**Learnings applied.** The heaviest light suite is 393.7 s, so no single suite sets the leg length
(`2026-09-25-matrix-k-cannot-split-an-atomic-suite.md`). After a write, compare every number in the docs with the
written tables (`2026-12-10-shard-rebalance-bimodal-window-and-incremental-merge-sync.md`).

Research was done inline, plus a CTO ruling round. The community and functional-overlap searches were skipped: this
is a parameter change to repo-owned CI.

## (a) Every place that names the leg counts

**Required checks: no hazard.** The live ruleset 14145388 (read with
`gh api repos/jikig-ai/soleur/rulesets/14145388`) and `scripts/required-checks.txt` name only `test`, the aggregator.
No ruleset, required-check list or Terraform file names a leg (`git grep -n 'test-scripts' -- infra scripts/required-checks.txt`
prints nothing). The aggregator reads `needs.test-scripts.result`, which rolls up any number of legs.

Main sweep (re-run it after the last merge of main; ignore hits about other jobs or other counts):

```bash
git grep -nE '"[0-9]+/(12|3)"|/12\b|\bn=(12|3)\b|K=(12|3)\b|\b(12|3)-(way|leg)\b|N_LIGHT|heavy-2\b|three legs|(three|3)-(leg|member)|twelve legs|12 \+ 3|9th-12th|one[- ]suite[- ]per[- ]leg|other two members|three cost-heaviest|its own leg|three members' \
  -- .github scripts plugins/soleur knowledge-base/engineering ':!*/suite-*.tsv' | grep -iE 'shard|leg|scripts|heavy|heaviest|members'
```

| Place | Verdict |
|---|---|
| `.github/workflows/ci.yml`, `test-scripts` and `test-scripts-heavy` matrices | **Change** to `1/13`..`13/13` and `1/2`, `2/2` |
| `ci.yml` comments: "K=12", "9th-12th legs", "`test-scripts (1/12)`", "`matrix.shard` is `1/12`", "one suite per leg", "dedicated 3-leg", "twelve legs", "three cost-heaviest", "its own leg", "three members", heavy timeout derivation | **Change**; prefer wording without a count |
| `.github/workflows/main-health-monitor.yml`: both matrices, header comments, block comments, and the step-bound comment with "the other two members" | **Change**. The generator and `main-health-monitor-workflow.test.sh` require the same counts as ci.yml |
| Same file, `EXPECTED_LEGS` | **Change**: add `scripts-12`, remove `heavy-2` (total stays the same) |
| `scripts/suite-shard-legs.tsv`, `scripts/suite-shard-legs-heavy.tsv` | **Regenerate** (section b) |
| `plugins/soleur/test/scripts-shard-totality-mutations.sh` ROW5, ROW5B, ROW5D | **Change** the literals. ROW5B: see trap 1 |
| Same file, row M9 and the comments of M7, M9 and ROW5 | **Change** the M9 fixture. See trap 2 |
| `scripts/ci-push-dedupe.test.sh`, mutant `y-census-matrix-exclude` | **Change** the anchor. See trap 1 |
| `plugins/soleur/test/regenerate-shard-manifest.test.sh`: `N_LIGHT, N_HEAVY = 12, 3`, `files=12`, "12/12" and "11/12" labels | **Change**: derive. Trial result with the new matrices: 5 of 241 checks red |
| `scripts/regenerate-shard-manifest.py`, comments "same 12 + 3 legs" and "one-suite-per-leg atomic floors" | **Change** comments; the code reads the count from ci.yml |
| `scripts/test-all.sh`, four comments ("dedicated 3-leg", "four suites, three legs", "one-suite-per-leg") | **Change** comments, without a count |
| `plugins/soleur/test/scripts-shard-totality.test.sh`, comments "three-leg" and "dedicated 3-leg" | **Change** comments, also the K={2,3} note (K=2 is no longer a non-canonical count) and "eleven legs whose values still say /12"; the code reads the values from ci.yml |
| ADR-240 Consequences, "its own `n=3` table" | **Change** to wording without a count |
| Runbook `ci-test-scripts-sharding.md`: TL;DR, topology table, heavy leg map, drift-watch text on atomic heavy legs | **Change** |
| `shard-balance-watch.yml`, `watch-shard-balance-11564.sh` | **Keep**. They add up suites by the current table, so 12-leg runs from before the merge still read correctly. Predicted ratios 1.01 light and 1.08 heavy, against the 1.30 alarm |
| `wallclock-p90-watch.yml` and its bounds table | **Keep**. Reads required checks only (`test`) |
| `ci.yml` push-dedupe, draft-light, oracle lane, `ci-demand-census.sh`, `ci-oracle-lane.sh` | **Keep**. They group legs by job name without the suffix |
| Follow-through probes `pr-battery-gate-saving-9323`, `ci-leg-balance-9232`, `ci-push-dedupe-soak-9512`, `debug-probe-residue-budget-13882` | **Keep**. They match name prefixes or read the leg from the table; the 13882 fixture names `scripts-11`, still a valid leg; the 9323 read cap counts 15 artifacts, still 15 |
| `test-all.sh` "Two of three legs red", `scripts-shard-totality.test.sh` "all three legs ran leg 1's registrations" and its `1/3` arguments | **Keep**: dated measurements and test input |
| Fixtures with old names, dated run citations (`scripts/lib/test-suite-lanes.sh`, `always-on-justifications.tsv`), measured history, archived plans, other ADRs | **Keep**: history or self-contained fixtures |

**Trap 1: an anchor that stops being unique.** With two heavy legs the line `shard: ["1/2", "2/2"]` appears twice in
`ci.yml`, because `test-webplat` is a 2-way matrix too. Both mutation harnesses refuse an anchor that matches twice.

- ROW5B: anchor on the shard line plus the next line, `    # Same silent-bound reasoning as test-scripts`. Keep that
  comment line start when rewriting the timeout comment.
- `y-census-matrix-exclude`: anchor on the shard line plus the next line, `    steps:`, and put `exclude:` between them.

**Trap 2: mutation row M9 stops testing anything.** M9 gives the guard a heavy table without rows and expects RED,
because at n=3 the four hashed labels land on legs 2, 2, 3, 3 and leg 1 gets nothing. At n=2 they land on legs 2, 2, 1, 2,
so no leg is empty, the guard stays green and M9 fails. Checked with the runner itself (`--enumerate scripts-heavy`, trial tables):

| Heavy table | Leg 1/2 | Leg 2/2 |
|---|---|---|
| No rows (M9 today) | exit 0, 1 suite | exit 0, 3 suites |
| Without `battery-tag-authorship-mutations` (M7) | exit 0, 1 suite | exit 0, 3 suites: still green, as M7 expects |
| Every label on leg 1 | exit 0, 4 suites | **exit 2, refused** |

M9 takes the last form (CTO ruling): derive the fixture from `HMANIFEST_FILE`, keep the `#` lines, set column 2 to 1, and
name it in the `-s` check in place of `hmanifest-empty.tsv`. It keeps the property (a stale table that starves a leg fails
closed) and does not depend on hashes or on the leg count. Bind the verdict too: give `hfrow` an optional fifth argument,
pass it on to `_score_row_rc` as `want_sig`, and give M9 `enumerate child exited 2`, so that another red cannot satisfy the row.
`DECLARED_TOTAL` stays 42.
`shard-totality-mutations` is not a required check, so without this fix the PR could merge with that job red.

## (b) Generator runs

Change both matrices first: the generator reads the leg count from `ci.yml` and refuses to write a different one. Then:

```bash
W="$(mktemp -d)"
python3 scripts/regenerate-shard-manifest.py \
  --durations scripts/suite-durations.tsv --durations-out "$W/light.tsv" --write
python3 scripts/regenerate-shard-manifest.py --group heavy \
  --durations scripts/suite-durations-heavy.tsv --durations-out "$W/heavy.tsv" --write
diff <(grep -v '^#' "$W/light.tsv") <(grep -v '^#' scripts/suite-durations.tsv)        # no output
diff <(grep -v '^#' "$W/heavy.tsv") <(grep -v '^#' scripts/suite-durations-heavy.tsv)  # no output
git diff --stat -- scripts/suite-durations.tsv scripts/suite-durations-heavy.tsv       # no output
```

The generator handles both pairs, but only the two legs tables change. The durations tables stay byte for byte the
same, because nothing was measured (CTO ruling; say this in the PR, since #14955 says "both pairs"). The legs headers
then read `generated-from-run=durations:suite-durations.tsv` and `durations:suite-durations-heavy.tsv`, which is true.

Predicted light legs 1 to 13: 1182.8, 1151.6, 1184.5, 1171.7, 1167.4, 1185.2, 1181.2, 1185.2, 1175.5, 1152.7,
1149.8, 1172.2 and 1126.8 s.

**After any later merge of main that touched a `scripts/` shard table:** take main's four tables with
`git checkout origin/main -- <the four files>` and run the same two commands again. The result depends only on
main's tables. Update the numbers in the runbook and the PR.

## (c) Can two heavy legs be balanced?

Yes, as well as four whole suites allow. The generator's split is the best of all possible ones:

| Leg | Suites | Predicted | Highest seen for each suite in the 12 runs |
|---|---|---|---|
| 1/2 | `.github/scripts/test/run-all.sh`, `battery-tag-authorship-mutations` | 412.1 s | 459 s, 68 s |
| 2/2 | `jump-flip-preflight`, `registry-gate-mutation-battery` | 481.7 s | 361 s, 207 s |

An even split would be 446.9 s, so it costs 35 s that nothing waits for.

**Margins, all bounds unchanged.**

| Bound | Work it must exceed | Margin |
|---|---|---|
| `ci.yml` heavy job, 60 min | Measured: 13.4 min (highest of both suites plus the 237 s setup outlier, 805 s) | 46 min |
| Same | Declared battery budget 41.67 + highest measured partner (`run-all`, 7.65) + setup 5 = 54.3 min | 5.7 min |
| Monitor heavy step, 65 min | Declared battery budget 41.67 + highest measured partner 7.65 = 49.3 min | 15.7 min |
| `ci.yml` light job, 60 min | Highest light leg in the replay 1464 s plus setup 144 s = 26.8 min | 33 min, more than today |

The current comment derives 60 as declared work times 1.2. That no longer holds (54.3 x 1.2 = 65). Rewrite it: the
rule is that the bound sits above the declared budget plus the highest measured partner. The monitor's step comment
(1.5 x 41.67, "the other two members") gets the same rewrite; 65 stays.

## (d) Pull requests opened before the merge

- **In the queue** the merged tree is tested, so an old PR runs 13 + 2 legs with main's tables. Nothing has to be
  rebased for the split itself.
- **PR runs already finished** keep their old leg names on their old commit. Nothing reads those names, and "re-run
  failed jobs" uses the workflow and tables of the original commit, which agree with each other.
- **A PR that adds a light suite** carries a leg from 1 to 12, all still valid. The new suite may sit on a leg that is
  not the lightest; the next re-pack fixes that.
- **A PR that adds a heavy suite on leg 3** would stop with exit 2, loudly, before running a suite. No open PR touches
  the heavy tables.
- **A PR that conflicts in the tables** follows merge-pr section 3.2b, as today.
- **Pricing pause:** `--workflow main-health-monitor.yml` accepts only runs with the current leg count, so it finds none
  until the monitor has run once on the new split. The default ci.yml source only warns. Note this in the runbook.

Trial merge of the open PRs with the 13 + 2 tree, 31 December (`git merge-tree`):

| PR | Table change | New conflicts from this change |
|---|---|---|
| 15080 (draft) | one light suite, leg 5 | none |
| 15071 | infra tables only | none |
| 14987 (draft) | none (`test-all.sh`) | none (already conflicts elsewhere) |
| 7390 (WIP) | two light suites, leg 1 | none (already conflicts in nine files) |

The trial did not include the comment edits in `scripts/test-all.sh`. Repeat it with the real tree before marking ready.

## Implementation Phases

1. **Sync and matrices.** Merge main. Edit both matrices in `ci.yml` and `main-health-monitor.yml`, and `EXPECTED_LEGS`.
   Run `scripts-shard-manifest.test.sh` and see it go red on the leg count.
2. **Tables.** Run the commands of section (b). The manifest suite goes green.
3. **Tests.**
   - ROW5: 13 legs, mutant 12 legs that still say /13. ROW5B: 2 legs with the anchor of trap 1, mutant `["1/2"]`.
     ROW5D: same anchor as now, only the literal `"1/3"` becomes `"1/2"`.
   - M9 with the fixture of trap 2, and true comments at M7 and M9.
   - `y-census-matrix-exclude` with the anchor of trap 1.
   - `regenerate-shard-manifest.test.sh`: pass the existing `$N` and `$CI_N_H` into the monitor fixture's heredoc as
     arguments, use `js[N_LIGHT]` for the bad heavy leg, `files=$N` in RM12, and labels without counts.
4. **Comments and records.** The comment rows of section (a), the ADR-240 sentence, and the runbook: TL;DR, topology
   table, heavy leg map, drift-watch text, the pricing pause, and one Measured-history entry with the legs, the spread and the
   replay.
5. **Three leftovers from #14955.**
   - Runbook, "Re-price one row", step 4: say that a repeat run without `--allow-growth`, on a table that already carries
     the ack, prints `wrote`, not `already in parity`.
   - `scripts/followthrough-exec-bit.test.sh`, comment "LOWERING it is legitimate too": lower the floor by exactly the
     number of deleted probes, as the message below it says, not to the newly reported count.
   - `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`, comment "tsv-mode": `full` = the 13 gated labels of
     `FULL_LABELS`, not every one.
6. **Before ready.** Repeat the sweep, the list of open PRs that edit a shard table, and the trial merge. Repeat section (b) if main
   moved a table.
7. **After the merge.** Once five queue runs contain the merge commit, post one comment on #11556: slowest and average
   light leg, slowest heavy leg and whole run, for this PR's own queue run and as a median, next to the before numbers.

No admin merge. Re-run `tenant-integration` at most once (#14845). Apply nothing from `.soleur/retrospective-proposals`.

## Files to Edit

- `.github/workflows/ci.yml`
- `.github/workflows/main-health-monitor.yml`
- `scripts/suite-shard-legs.tsv`, `scripts/suite-shard-legs-heavy.tsv` (generator only)
- `scripts/regenerate-shard-manifest.py` (comments)
- `scripts/test-all.sh` (comments)
- `scripts/ci-push-dedupe.test.sh`
- `scripts/followthrough-exec-bit.test.sh` (comment)
- `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` (comment)
- `plugins/soleur/test/regenerate-shard-manifest.test.sh`
- `plugins/soleur/test/scripts-shard-totality-mutations.sh`
- `plugins/soleur/test/scripts-shard-totality.test.sh` (comments; the review added the `enumerate_leg` status order)
- `knowledge-base/engineering/architecture/decisions/ADR-240-shard-assignment-is-checked-in-derived-data.md`
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`

Added by the review and by compound: `scripts/followthroughs/pr-battery-gate-saving-9323.sh` and
`scripts/followthroughs/watchdog-debounce-soak-9686.sh` (comments), `plugins/soleur/skills/work/SKILL.md`,
`plugins/soleur/skills/work/references/work-test-harness-sharp-edges.md`, and one learning.

## Files to Create

None, apart from this plan and its spec files.

## Open Code-Review Overlap

None. No open `code-review` issue names one of these files.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A suite that runs on no leg could let a bug reach a
  release; the totality suite and its mutation battery exist to stop that.
- **If this leaks, the user's data is exposed via:** no path. The change handles no user data, secret or credential.
- **Brand-survival threshold:** none
  - threshold: none, reason: the change only redistributes existing CI test suites over the same runners.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on five forks on 2026-12-31; they are in
`knowledge-base/project/specs/feat-one-shot-14955-13-light-2-heavy-legs/decision-challenges.md`. It found the same two anchor breaks on its own.

Gates that do not apply: the network-connectivity checklist ("timeout" here means a CI job bound), infrastructure, GDPR, encryption, task
design (no new scheduled task), guard contract (no new guard; existing guards keep their property), and ADR/C4 (no
decision changes; the leg counts are not in the C4 model).

## Observability

```yaml
liveness_signal:
  what: "the required check `test`, which rolls up all 13 light and 2 heavy legs"
  cadence: "every pull request push and merge-queue run"
  alert_target: "a red `test` blocks the merge; shard-balance-watch.yml files an issue when a leg passes 1.30 times the mean"
  configured_in: ".github/workflows/ci.yml, .github/workflows/shard-balance-watch.yml"
error_reporting:
  destination: "GitHub Actions job result and log"
  fail_loud: true
failure_modes:
  - mode: "a suite is on no leg, or on two"
    detection: "scripts-shard-totality.test.sh, inside `test`"
    alert_route: "red required check"
  - mode: "the monitor's leg count differs from ci.yml"
    detection: "main-health-monitor-workflow.test.sh, inside `test`"
    alert_route: "red required check"
  - mode: "a mutation row no longer catches its defect"
    detection: "shard-totality-mutations job"
    alert_route: "red job, not required: read by name before the merge"
logs:
  where: "GitHub Actions logs and the suite-timings artifacts"
  retention: "14 days for the monitor's artifacts; repository default for logs"
discoverability_test:
  command: "grep -m1 -E '^# n=' scripts/suite-shard-legs.tsv"
  expected_output: "n=13"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "run 13 light and 2 heavy test-scripts legs instead of 12 and 3, on the same 15 runners" | Phases 1 and 2 | mapped |
| 2 | "Take along the three wording points in the comments of #14955" | Phase 5 | mapped |
| 3 | "Refresh this list and trial-merge them before marking ready." | Phase 6 | mapped |
| 4 | "every place that hard-codes the leg counts 12/3 or 15, or job names" | Section (a) | mapped |
| 5 | "the exact generator invocations for both pairs of tables, and the predicted light and heavy leg totals with 13/2" | Section (b) | mapped |
| 6 | "whether 2 legs can be balanced, and each leg's margin under its unchanged timeout" | Section (c) | mapped |
| 7 | "how PRs opened before the merge, which still use the old split, behave in the merge queue" | Section (d) | mapped |
| 8 | "After the merge, comment before and after merge-queue numbers on epic 11556." | Phase 7 | mapped |
| 9 | "The runbook [...] records the legs and the spread." [issue #14955] | Phase 4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `ci.yml`, tables, runbook | asks 1, 5, 9 | asked |
| Exec-bit and battery-gate comments | ask 2 | asked |
| `main-health-monitor.yml` | — | inferred — justification: the generator and the monitor suite refuse a leg count that differs from ci.yml |
| Three test files with literal counts or anchors | — | inferred — justification: they go red otherwise |
| Comments and the ADR-240 sentence | ask 4 | asked |

### Split Assessment

- Subsystems touched: 4 — `.github`, `scripts`, `plugins/soleur/test`, `knowledge-base/engineering`
- Planned files: 14 | Estimated changed lines: about 400, half of them generated table rows
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the matrices, tables and tests must change together or CI is red; the rest is comments.

## Acceptance Criteria

### Before the merge

- [x] `ci.yml` and `main-health-monitor.yml` both declare 13 light and 2 heavy legs, and `EXPECTED_LEGS` lists
      `scripts-0` to `scripts-12`, `heavy-0` and `heavy-1`.
- [x] Both legs tables come from the generator (`# n=13`, `# n=2`); both durations tables are unchanged against main.
- [x] No timeout, cap, budget or bound differs from main. Run this after the last merge of main:

      ```bash
      changed() { git diff origin/main -- "$@" | grep -E '^[+-]' | grep -vE '^(\+\+\+|---) ' | grep -vE '^[+-][[:space:]]*(#|$)'; }
      changed .github                # exactly 10 lines: old and new of the four matrices and of EXPECTED_LEGS
      changed scripts/test-all.sh    # nothing: comments only
      ```

      In `scripts/regenerate-shard-manifest.py` only comment text changes: `MONITOR_WORKFLOW`, `drift_report_group` and `run_disqualifier`.
- [ ] Green locally, one at a time: `scripts-shard-manifest`, `main-health-monitor-workflow`,
      `regenerate-shard-manifest`, `followthrough-exec-bit`. Green in CI on the pushed head: `test`, and the
      `shard-totality-mutations` legs. That job is not a required check, so read it by name.
- [x] Every "Change" row of section (a) is done, and each remaining hit of the sweep is a "Keep" row or about something else.
- [x] The three wording points are in the diff.
- [x] The open-PR list and trial merge were repeated on the final tree.
- [x] Every number in the runbook and the PR matches the generator output of the final tree.

### After the merge

- [ ] After five queue runs that contain the merge commit, one comment on #11556 gives this PR's own run and the median, next to the before numbers.

## Test Scenarios

- Matrices changed, tables not: the manifest suite is red on the leg count.
- Fixture still at 12 and 3: 5 of 241 generator checks are red (seen in the trial).
- `ci.yml` one leg short, light or heavy: ROW5 and ROW5B turn the totality guard red.
- Heavy table with every label on leg 1: leg 2/2 refuses with exit 2, and M9 is red as expected.
- Merge-queue run of this PR: 13 `test-scripts` and 2 `test-scripts-heavy` jobs, `test` green.

## Risks

| Risk | Answer |
|---|---|
| Runner speed hides the gain in one run (it moves a leg by 0.74x to 1.27x) | Compare medians of five or more queue runs |
| The battery's declared budget (41.67 min) is far above its present time (2 to 3.5 min) | CTO: re-measure it in a separate change; not here |
| Undo | Revert the PR. Matrices and tables go back together |
