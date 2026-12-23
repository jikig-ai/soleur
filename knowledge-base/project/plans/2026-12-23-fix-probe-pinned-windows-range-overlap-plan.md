---
title: "fix(ci): pin the PR-B precondition probe's windows and judge flagged suites by range overlap"
type: fix
date: 2026-12-23
slug: fix-probe-pinned-windows-range-overlap
branch: feat-one-shot-14545-probe-pinned-windows
issue: 14545
refs: [14545, 14252]
pr: 14577
lane: single-domain
priority: p3
domain: engineering
brand_survival_threshold: none
---

# fix(ci): pin the PR-B precondition probe's windows and judge flagged suites by range overlap

## Enhancement Summary

**Deepened on:** 2026-12-23, with one CTO ruling round and two plan reviews (simplicity, correctness). The wider
agent fan-out was skipped to keep the plan proportionate.

1. An expired artifact vanishes from GitHub's listing, so "green legs, artifacts missing" replaces the `expired`
   flag.
2. A matrix resize or a repeated list row could also break a pinned window; both are now covered.
3. The selection code reuses the existing loop, and duplicate test rows were cut.

## Overview

`scripts/followthroughs/serial-source-ready-14252.sh` decides whether main-health-monitor timings are a
faithful serial price source for PR-B of #14252. Two defects make its verdict unreliable:

- **The per-suite clause is too noisy.** Comparing merge_group with itself, it reports a disagreement in
  305 of 378 5v5 splits (81%).
- **The windows slide.** Each sweep takes the newest 5 runs, so repeated sweeps can eventually pass by chance.

CTO ruling P1 replaces both: fixed windows, and a per-suite failure only when a flagged suite's per-run
values are fully separated between the windows. False alarms fall to 8.7%; detection of a 2x suite is 94%
(was 95%), and of a 1.5x suite 36% (was 51%).

**Merge hold.** This PR is built, reviewed and made green, then held. See `## Merge Hold`.

The PR body uses `Ref #14545` and `Ref #14252`, never `Closes`.

## Research Insights

**Premise validation.** #14545, #14252 and #11556 are open; PR #14577 is this branch's own draft. The probe,
both test files and `qualifying_runs()` exist on the branch as described. Baseline: the probe suite passes
30/30 in 21 s. One premise did not hold, below.

**An expired artifact is not marked expired; it disappears.** Read from the GitHub API at 2026-12-23 07:57 UTC:

| Run (ci.yml merge_group) | Light legs | Light artifacts listed | `expired: true` |
|---|---|---|---|
| 48284722595, created 12-09 10:47 (inside the 14 days) | not read | 12 | 0 |
| 48194744395, created 12-09 00:17 (expired under 8 h earlier) | 12 green | 0 | 0 |
| 9 sampled runs from 12-07 and 12-08 (one more was docs-only) | not read | 0 | 0 |

`run_disqualifier()` counts `expired: true` rows, so it would report an expired pinned run as "0 live, 0
expired" and skip it, and the first-5 selection would slide to a later run. That is the gap to settle.

**Green legs without artifacts were not seen.** Of the newest 45 successful merge_group runs, 36 had 12/12
legs green and 12/12 artifacts, 9 (docs-only) had no leg jobs, and none had green legs with artifacts missing.

**List size.** merge_group has about 20 successful runs a day (peak 27), so today's `-L 20` reaches back about
one day. An unfiltered 500-row list reaches back to 2026-11-26, well past the 14-day retention.

**Code facts the change depends on**

- The probe reads the window's head SHA from `ids[key][0]`, so `qualifying_runs()` must return newest first in
  both modes. Returning oldest first would compare registrations at the wrong commit.
- `drift_violations()` returns strings only. The per-suite form starts `per-suite drift {label!r}: `; the
  total form starts `total measured weight`.
- `fetch_timings_from_dir(dir, LIGHT_ARTIFACT)` already gives one run's `{label: ms}`, by the same merge
  regen prices with. No new parser is needed.
- `api()` labels every regen `die()` as `gh/API failure`.
- The test stub accepts exact `gh run list` argv, so its two run-list cases change with the new query.

**Learnings applied**

- `2026-11-06-a-pinned-floor-needs-its-value-pinned-…`: pin the cutoffs' values. Fixture ids start at
  cutoff + 1, and one row lists the cutoff id itself.
- `2026-12-10-cloudflared-pq-timeout-and-followthrough-api-filters`: size the list against live volume.
- `2026-12-01-a-reversible-follow-through-probe-got-a-full-guard-review`: the worst outcome is a wrong issue
  close, undone by reopening. Keep the contract and the review small.

**Property list.** (P1) a window's members never change once chosen; (P2) an unusable pinned window is reported
as such, never replaced; (P3) a flagged suite fails only on separated values or missing evidence; (P4) regen's
own pricing path is unchanged.

**Cut list.** Age test against retention: a clock and a constant for a case that is not observed (ruling P1-A).
Structured return from `drift_violations()`: out of bounds under P1; matching the label prefix is enough.

**Considered, not done.** Taking the newest artifact when one name is listed twice: upload-artifact v4 refuses a
same-name upload, so the case is not expected.

**Not run.** Community and functional-overlap discovery and the external research agents were skipped: this is
an internal one-shot probe with no library or vendor choice.

## The Expired-Run Mechanism

Walk completed runs past the cutoff from oldest to newest:

| Run state | Meaning | Result |
|---|---|---|
| Not completed | It may still qualify, and would then belong in the window | Stop: window short, exit 2 |
| ci.yml run whose conclusion is not `success` | Never qualified | Skip |
| Light legs listed as `(k/M)` with M different from today's leg count | Pinned, but the matrix was resized since | Exit 3, naming the run |
| A light leg missing, skipped, cancelled or red | Never qualified | Skip |
| All 12 legs green, 12 distinct live artifacts | Qualifies | Take it |
| All 12 legs green, fewer than 12 distinct live artifacts | Pinned, evidence lost | Exit 3, naming the run |

The last row needs no clock. A green leg always writes its timing file (`test-all.sh` appends the
`__run_boundary_start__` row as the run starts), and neither upload step has `continue-on-error`, so a failed
upload turns the leg red. Missing artifacts on a green leg therefore mean expired or deleted.

The resize row matters because leg names are matched against today's ci.yml. Without it, going from 12 to 13
legs would make every pinned run read "0/13 legs listed", and the window would silently refill with newer runs.
The matrix has been resized at least four times since September. The rule compares counts instead of storing 12,
so a later re-shard PR does not turn this suite red.

The jobs check runs first and the jobs API outlives the artifacts (it still answered for a 79-day-old run), so
a never-qualified run stays a skip after its artifacts expire. The walk stops at the fifth qualifying run, so
later runs are never examined.

## Implementation Phases

Write the failing rows of each phase first (`cq-write-failing-tests-before`).

### Phase 1: `qualifying_runs(..., after=None)` in `scripts/regenerate-shard-manifest.py`

1. Add `PINNED_LIST_LIMIT = 500` and `class PinnedWindowError(Exception)`, raised when a pinned window can no
   longer be established.
2. Add a helper, `pinned_candidates()`, that lists a population without `--status`
   (`-L 500 --json databaseId,status,conclusion --jq '.[] | [.databaseId, .status, .conclusion] | @tsv'`).
   Split each line on tabs: an uncompleted run has an empty conclusion, which a whitespace split would misread.
   It raises `PinnedWindowError` when the list returned exactly 500 raw rows (counted before de-duplicating)
   and every id is above `after`.
   Otherwise it keeps ids > `after`, once each (paging can repeat a row, and a repeated run would count twice),
   oldest first, cuts the list at the first uncompleted run, and for ci.yml drops conclusions other than
   `success`. `run_list_ids()` is not refactored: regen's pricing path uses it.
3. `run_disqualifier(..., pinned=False)`: in the existing `len(live) != legs` branch, raise
   `PinnedWindowError` when `pinned`, with the run id and the live count. Also when `pinned`, raise before the
   missing-legs return if the run lists `<job> (k/M)` legs with M different from `legs`, naming both counts.
   Match the exact job name: `test-scripts-heavy (k/3)` and the bare `test-scripts` of a docs-only run must not
   trigger it. For ci.yml the conclusion filter runs first, so a rejected re-shard PR's run is only skipped.
4. `qualifying_runs(..., after=None)`: only the candidate list and the return change; the loop body stays.

   ```python
   cands = (run_list_ids(workflow, event, status, scan) if after is None
            else pinned_candidates(workflow, event, after))
   for rid in cands:
       why = run_disqualifier(rid, job, artifact_re, legs, pinned=after is not None)
       ...                                    # existing body
   return out if after is None else out[::-1]  # newest first in both modes
   ```
5. Document `after` in the docstring. `drift_violations()`, `DRIFT_SUITE_FACTOR`, `DRIFT_ABS_MS` and
   `DRIFT_TOTAL_PCT` are not touched, and no CLI flag is added.

### Phase 2: the probe, `scripts/followthroughs/serial-source-ready-14252.sh`

1. Add each cutoff to its `WINDOWS` row: M `51261786894`, G `51229436453`. A comment says they move only by a
   new CTO ruling.
2. Select **both** windows, then judge. `PinnedWindowError` from either gives
   `CANNOT ESTABLISH (pinned window lost): …`, exit 3, not the `gh/API failure` label. Only then does a short
   window give NOT YET (2), listing each short window's count and run ids.
3. The deciding pass's re-listing check becomes exit 3, `pinned window lost`: a pinned window does not refill.
4. After pricing, read each run's `{label: ms}` with `fetch_timings_from_dir` through `api()`.
5. Replace the drift loop. For each violation string, in both directions:

   ```python
   label = next((l for l in common if v.startswith(f"per-suite drift {l!r}: ")), None)
   if label is None:
       findings.append(row)            # the total, or a string no single label explains
       continue
   vals = {k: [s[label] for s in samples[k] if label in s] for k in (new, base)}
   if min(map(len, vals.values())) < WINDOW:
       findings.append(...)            # fewer than 5 values in a window
   elif max(vals[base]) < min(vals[new]):
       findings.append(...)            # separated
   else:
       noise.append(...)               # overlapping: printed, not failed
   ```

   One comparison is enough: a suite is flagged only when its median is higher in `new`, so `new` can never lie
   wholly below `base`. The other direction is the loop's second pass. Equal end points count as overlap
   ("max of one below min of the other"). Each line prints both ranges.
6. Append the noise lines to `summary`. The probe already prints it on PASS, and before the findings on FAIL,
   so findings survive the sweeper's 4 KB tail.
7. Rewrite the header: window definitions, the drift rule, exit codes 1, 2 and 3, and a pointer to ruling P1
   (comment 7984430030). There is still one exit-0 site, at the end.

### Phase 3: tests

**`scripts/followthroughs/serial-source-ready-14252.test.sh`.** The fixture ids become cutoff + 1 upward
(`51261786895…`, `51229436454…`), written as the suite's own literals. That also changes the ids hard-coded in
rows 5, 5b, 5c, 5d, 6b, 8 and 9. Run-list fixtures are tab-separated `id status conclusion`; an in-progress row
ends in an empty field, as `gh` prints it. `mk_window` gains optional per-run profiles. Rows 3a, 3b, 4, 7a and
7b keep their assertions. The file's header text ("newest 5", "expired mid-sweep" under NOT YET) is updated.

| Row | Fixture | Want |
|---|---|---|
| 2, 2b (extended) | 4 qualifying runs past the cutoff, plus a qualifying run AT the cutoff id; M, then G | 2 |
| 7c | 7a's windows swapped (monitor slower) | 1; `window M vs window G as baseline` |
| 11a | suite-01: M = 30,30,30,30,70 s; G = 70 s x5 (ranges touch) | 0; suite listed as noise with both ranges |
| 11b | suite-01 overlaps, suite-02 is separated | 1; names suite-02 |
| 12a, 12b | flagged, overlapping suite with 4 values in M; then in G | 1 |
| 13 | 11a's data, copied regen whose per-suite message is reworded | 1 (cannot be tied to one label) |
| 15 | red run, 5 qualifying, a 6th qualifying, then one in progress | 0; summary reads exactly `runs: <5th>,<4th>,<3rd>,<2nd>,<1st> (head` |
| 16 | second of 6 G runs has green legs and its light artifacts gone from the list; window M is short | 3, not 2; names the run |
| 17 | 500 rows, all above the cutoff; the oldest 5 are the healthy window, so without the check it would pass | 3 |
| 9 (changed) | an artifact disappears between selection and download | 3, stderr `pinned window lost` (was 2, stdout `expired mid-sweep`) |

Row H1 has two calls. Both move to the new argv, each with one defect: `--status completed` added, and `GH_REPO`
unset. Left on the old argv, the second would be refused for the wrong reason. Update the argv assertion on the
PASS row too.

**`plugins/soleur/test/regenerate-shard-manifest.test.sh`.** Call `qualifying_runs()` through importlib with
the RM stub. The stub checks only that argv fragments are present, so compare the whole `run list` line in
`calls.log` with `grep -qxF`. The ci.yml rows need new fixture runs: run 7001 has no jobs file.

- `after=None`, both workflows: the exact current argv, `-L 20` included. RM11 already pins order and skipping.
- `after=X`: ids at or below X ignored; the oldest N returned newest first; a red-leg run skipped.
- Green legs with an artifact dropped from the list raise `PinnedWindowError`.
- An in-progress run inside the window shortens it, with at least N qualifying runs after it.
- A run whose legs are `(k/11)` raises, with N qualifying runs after it. A run with only a bare `test-scripts`
  job and a ci.yml run with a failed conclusion and `(k/11)` legs are skipped. With `after=None`, `(k/11)` legs
  are skipped too.
- N - 1 runs with one id listed twice return N - 1 ids.
- A failed-conclusion run is skipped for ci.yml and kept for the monitor.
- 500 rows all above X raise; 500 rows whose last id is X do not.

Set `MIN_CASES` in both files to the exact new count (now 30 and 208) in the same edit that adds the rows.

### Phase 4: verify

Run the two suites plus `scripts/guard-vacuity-floor.test.sh` and `scripts/lint-shell-trace-credential-refusal.py
--changed --base origin/main`. Then the affected gate and CI's required `test` check on the pushed head.
Do not run the full gate, dispatch a workflow, or run the probe against live data.

## Guard Contract

### Guard 1 — pinned-window readiness probe

**Property.** The probe exits 0 only when the first 5 qualifying runs past each fixed cutoff are all present
with complete timings, their label sets agree under S4, their totals are within 10% both ways, and no flagged
suite is separated or short of evidence.

**Assembly.** Selection has one chokepoint, `qualifying_runs(after=)`, called for both windows. Judgement has
one, the violation loop over both baselines, which sends every string that is not positively shown to be
overlap to `findings`. There is one exit-0 site.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the separation test, so every flagged suite is noise | RED (7a, 7c) |
| 2 | Compare in one direction only | RED (7a or 7c, and 3a or 3b) |
| 3 | Stop after the first flagged suite | RED (11b) |
| 4 | Drop the 5-value minimum, or apply it to one window | RED (12a, 12b) |
| 5 | Treat an unattributable string as noise | RED (13, and 3a and 3b for the total) |
| 6 | Change `> after` to `>= after`, or move a cutoff by one | RED (2 or 2b when lower; the healthy PASS row, whose first ids are cutoff + 1, when higher) |
| 7 | Take the newest 5 past the cutoff | RED (15) |
| 8 | Return ids oldest first | RED (15) |
| 9 | Skip a green-legs run whose artifacts are missing | RED (16) |
| 10 | Report NOT YET before selecting the second window | RED (16) |
| 11 | Drop the truncation check | RED (17) |
| 12 | Ignore in-progress runs, skip a resized run, or count a repeated id twice | RED (one regen unit row each) |
| 13 | Remove the drift loop's dispatch, so nothing is compared | RED (3a, 3b, 7a) |

**Harness rows.** A stub that accepts any argv reds H1. Must-pass inputs that differ from the healthy fixture:
11a (a flagged suite), 15 (skipped, extra and in-flight runs) and H2 (a label registered at one head only).

**Anchor.** The cutoffs are literals in the probe and separately in its test, and both are fixed outside the
commit by the pre-registered comment 7984430030.

## Merge Hold

Ruled by the CTO; not an operator question. The PR stays a draft, with no merge, queue entry or auto-merge,
until the **unchanged** probe's first 5v5 look is recorded on #14545:

| First look | Action |
|---|---|
| Exit 1 | Merge this PR, then amend #14545 |
| Exit 0 | The precondition is met; close this PR unmerged |
| Exit 2 or 3 | Not a look; keep waiting |

The parent session owns that look and every main-health-monitor dispatch. If the full CI set needs the PR out
of draft, it may be marked ready, still without arming a merge.

## On Merge Only: Amend #14545

Edit the issue body and leave the `<!-- soleur:followthrough … -->` line byte-identical:

- **Window M:** the first 5 qualifying monitor runs with id > 51261786894, fixed.
- **Window G:** the first 5 qualifying merge_group runs with id > 51229436453, fixed.
- **Agreement:** the total within 10% both ways; a suite over 1.5x and over 10 s fails only when the windows'
  per-run ranges do not overlap, or a window has fewer than 5 values for it. Overlapping suites are listed.
- **Exit 1:** as above. **Exit 2:** a window is short, or an earlier run is still in progress. **Exit 3:** adds a
  pinned run whose artifacts are gone or whose leg count changed, and a run list cut off before the cutoff.
- Link comment 7984430030 and its clarification.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The probe could close or hold #14545
  wrongly, which starts PR-B too early or delays it; reopening the issue undoes it.
- **If this leaks, the user's data is exposed via:** no user data is read; inputs are CI run metadata and timings.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** none, because the only write the result triggers is an issue close.
- threshold: none, reason: a CI-timing probe and its tests; no user-facing or production path is touched.

## Observability

```yaml
liveness_signal:
  what: the follow-through sweeper runs the probe and comments its verdict and output on #14545
  cadence: every sweeper run while #14545 is open
  alert_target: a comment on #14545
  configured_in: the soleur:followthrough line in #14545 and scripts/sweep-followthroughs.sh
error_reporting:
  destination: the sweeper comment on #14545 and the sweeper's workflow log
  fail_loud: exit 3 with a "CANNOT ESTABLISH (<class>)" line; "pinned window lost" is its own class
failure_modes:
  - mode: a pinned run's artifacts expired, or the run list was cut off before the cutoff
    detection: exit 3, "CANNOT ESTABLISH (pinned window lost)", naming the run or the list limit
    alert_route: comment on #14545; a new CTO ruling must move the cutoff
  - mode: a window never fills
    detection: exit 2, "NOT YET", with each short window's count and run ids
    alert_route: comment on #14545
logs:
  where: the sweeper comment (last 4 KB of output) and the workflow run log
  retention: the comment is permanent; the workflow log follows the repository's log retention
discoverability_test:
  command: grep -o -m1 "pinned window lost" scripts/followthroughs/serial-source-ready-14252.sh
  expected_output: "pinned window lost"
```

## Files to Edit

- `scripts/regenerate-shard-manifest.py`
- `scripts/followthroughs/serial-source-ready-14252.sh`
- `scripts/followthroughs/serial-source-ready-14252.test.sh`
- `plugins/soleur/test/regenerate-shard-manifest.test.sh`

## Files to Create

- `knowledge-base/project/specs/feat-one-shot-14545-probe-pinned-windows/decision-challenges.md` (written with
  this plan: P1 verbatim, plus P1-A to P1-E)

## Open Code-Review Overlap

1 open item touches these files. #14543 (deferred P3 findings from #14513): **acknowledge.** Its probe items
(ancestor check on the head SHA, zip size cap, child processes left at the deadline) are separate from the
decision rule, and it stays open.

## Risks

- **G can expire before M fills.** Pinned artifacts live 14 days. The probe then exits 3 and a new CTO ruling
  must move the cutoff. Checking both windows first makes this visible on the next sweep.
- **A red run re-run to green can still displace a later one.** Accepted in ruling P1-B; the run ids are printed
  with every verdict.
- **A pinned merge_group head may never reach main.** The probe archives the tree at the newest pinned run's SHA.
  If that commit is missing from the checkout it exits 3, `enumerate failure`, on every sweep. Of the newest 100
  successful merge_group runs, 99 heads are on main and the other commit is still present, so this is left as is.
- **A resized light matrix ends the window.** It exits 3 until a new CTO ruling, as for expired artifacts.
- **One overlapping run can hide a real shift**, and 1.5x detection is weaker. Accepted in P1.

Architecture record: no ADR or C4 change. This adjusts an existing probe's rule and adds no component, actor,
store or connection. No infrastructure, regulated data or new persistent store is involved.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "FAIL (exit 1) = S4 label rule fails (unchanged) OR drift_violations() total over 10% in either direction (unchanged) OR a drift_violations() per-suite row … whose per-run value ranges do not overlap" | Phase 2.5 | mapped |
| 2 | "Flagged suites that overlap are printed as noise, not failed." | Phase 2.5, 2.6 | mapped |
| 3 | "A flagged suite with fewer than 5 values in either window fails; a violation string that cannot be tied to one label fails." | Phase 2.5 | mapped |
| 4 | "Window M = FIRST 5 qualifying monitor runs with id > 51261786894; window G = FIRST 5 qualifying merge_group ci.yml runs with id > 51229436453; never sliding." | Phase 1.4, 2.1 | mapped |
| 5 | "Expired artifacts on a pinned run, or a run list truncated before the cutoff, = exit 3." | Phase 1.2, 1.3, 2.2, 2.3 | mapped |
| 6 | "Never exit 0 on an empty or partial window. Update header text and exit semantics." | Phase 2.2, 2.7 | mapped |
| 7 | "new rows (overlap passes and is listed; separated fails in both directions; …); keep rows 3a, 3b, 4, 7a/7b; move fixture run ids above the cutoffs; raise MIN_CASES" | Phase 3 | mapped |
| 8 | "optional after= argument on qualifying_runs() returning the oldest N after an id; default behaviour identical. drift_violations() and its three constants stay untouched." | Phase 1 | mapped |
| 9 | "rows for after= and for the unchanged default" | Phase 3 | mapped |
| 10 | "This PR's own decision-challenges.md … carries this row verbatim" | Files to Create | mapped |
| 11 | "On merge only: amend #14545's body" | On Merge Only | mapped |
| 12 | "State the mechanism and test it." | The Expired-Run Mechanism; row 16 | mapped |
| 13 | "NOT merged, queued or auto-merge armed until the unchanged probe's first 5v5 look is recorded on #14545 as exit 1" | Merge Hold | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Four files to edit, one to create | asks 1–10 | asked |
| Stop at an in-progress run | "never sliding" | asked (ruling P1-B) |
| Select both windows before judging | — | inferred — justification: ruling P1-C; NOT YET would hide a window that can never recover |
| Resized-matrix check; each run counted once | "never sliding"; "Never exit 0 on an empty or partial window" | asked |
| `PinnedWindowError` | — | inferred — justification: the CTO requires expired and truncated cases not to carry the gh/API label |

### Split Assessment

- Subsystems touched: 3 — scripts, plugins/soleur, knowledge-base
- Planned files: 5 | Estimated changed lines: about 450, mostly tests
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge

- [ ] Both suites pass, and `MIN_CASES` in each equals the count it reports.
- [ ] Every row of the Phase 3 table exists; rows 3a, 3b, 4, 7a and 7b keep their expected exit codes and strings.
- [ ] Each mutation in the matrix was applied to a scratch copy and turned the named row red; results are in the
      PR body.
- [ ] `git diff origin/main -- scripts/regenerate-shard-manifest.py` has no hunk inside `drift_violations()` or
      on the three `DRIFT_` constants, and no change to the argument parser.
- [ ] The `after=None` rows assert the exact argv used before this change.
- [ ] The P1 row in `decision-challenges.md` is verbatim; the archived 20261222-145839 spec directory has no diff.
- [ ] The PR body has `Ref #14545` and `Ref #14252`, no closing keyword, and states the merge hold.
- [ ] CI's required `test` check is green on the pushed head; the PR is not queued and auto-merge is off.

### Post-merge (only if the first look exits 1)

- [ ] #14545's body carries the amended bullets, and its follow-through line is byte-identical.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO ruled on expiry detection, in-progress runs and window order and matrix resizes (P1-A to P1-C, P1-E), set four
constraints (newest-first return, exit 3 mid-sweep, a separate error label, unchanged default), and worded a
clarification of P1 for #14545. All are in the phases above.

No user-facing surface, so no Product/UX gate.

## Test Scenarios

The Phase 3 table is the scenario list; every row is an integration test against a stubbed `gh`, except the
`qualifying_runs()` rows, which are unit tests.
