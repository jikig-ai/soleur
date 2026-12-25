---
title: "fix(test): keyward-enroll-readback R3g/R3h count reads on a fake clock, not runner speed"
type: fix
date: 2026-12-25
slug: fix-keyward-enroll-readback-timing-flake
branch: feat-one-shot-14559-keyward-readback-timing-flake
issue: 14559
closes: 14559
priority: p3-low
domain: engineering
lane: single-domain
brand_survival_threshold: none
---

# fix(test): keyward-enroll-readback R3g/R3h count reads on a fake clock, not runner speed

## Overview

In `tests/scripts/test-keyward-enroll-readback.sh`, row R3g gives the readback loop a 4 s real-time budget
(`4` polls x `1` s) against reads that each take 2 s, and requires exactly 2 reads. Read 2 starts at about 3 s, so
1 s of runner delay turns the count into 1. R3h checks the same count in the warning text and fails with it. The
failure has removed unrelated PRs from the merge queue (runs 51158264226 and 51753993435).

The fix runs these rows on a fake clock. After the library is sourced, the script replaces `sleep` and wraps the
library's `kwrb_read`, so bash's `SECONDS` moves by the interval per sleep and by a set number of seconds per read,
and nothing waits. The library reads its deadline from `SECONDS`, so the count stays exactly 2 and no longer depends
on runner speed. The headroom goes from 1 s to about 45 s in one read (the library's own read cap) and
about 100 s in total across the fast row. This is the form after review; see "Review amendment".

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing. Only a CI test changes; a mistake would show as a red or
  weaker `tests/scripts/keyward-enroll-readback` suite.
- **If this leaks, the user's data is exposed via:** no path. Every value in the test is synthetic.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** no shipped code changes, so no user-facing failure is possible.

## Decision: which design

| Design | Exact count kept | Depends on runner speed | Verdict |
|---|---|---|---|
| A. Accept 1 or 2 reads, match R3h on the real count | no | no, for 1 or 2 | Rejected: a loop that always stops after read 1 passes |
| B. Widen the budget | no (2 or 3) | yes | Rejected: same flake with more margin, and slower |
| C. Fake clock | yes | only past about 100 s of delay | **Chosen** |

C also catches a bug today's rows miss: a deadline check that ignores the interval (`SECONDS < deadline`).
The repo already fakes a bash clock this way in `tests/scripts/test-scratch-session.sh` (#14670, `EPOCHSECONDS`).

Ruled by CTO agent, 2026-12-25: design C, and delete the two leftovers in this PR (rows in
`knowledge-base/project/specs/feat-one-shot-14559-keyward-readback-timing-flake/decision-challenges.md`).

## Files to Edit

- `tests/scripts/test-keyward-enroll-readback.sh`
  1. Replace the K2.6 comment, fixture line and R3g call:

     ```bash
     # K2.6: a fake clock, not runner speed (#14559): SECONDS moves READ_S per read and the interval per `sleep`. With
     # 120 s reads in a 10 x 30 s budget, reads start at 0 and 150 s and a third would start at 300 s, the end of the budget.
     # shellcheck disable=SC2016  # expanded by the row's own shell
     CLOCK='sleep() { SECONDS=$(( SECONDS + $1 )); }; eval "real_$(declare -f kwrb_read)"; kwrb_read() { SECONDS=$(( SECONDS + READ_S )); real_kwrb_read "$@"; }'
     d=$(mkshim "0|")
     rc_is "R3g a slow read path still ends rc 0" 0 "$(in_step "$d" "READ_S=120; $CLOCK; keyward_enroll_readback prd 4242 $SINCE 10 30")"
     if [[ "$(wc -l < "$d/count")" == 2 ]]; then _report "R3g no read starts past max_polls x interval_s" ok; else _report "R3g no read starts past max_polls x interval_s" bad "reads=$(wc -l < "$d/count")"; fi
     have "R3h the timeout warning counts the reads actually made, not max_polls (FR-F2)" "within 2 reads over "
     d=$(mkshim "0|")
     rc_is "R3g fast reads still end rc 0" 0 "$(in_step "$d" "READ_S=0; $CLOCK; keyward_enroll_readback prd 4242 $SINCE 4 100")"
     if [[ "$(wc -l < "$d/count")" == 4 ]]; then _report "R3g fast reads use every poll" ok; else _report "R3g fast reads use every poll" bad "reads=$(wc -l < "$d/count")"; fi
     ```

     The slow row (120 s reads, 10 x 30 s, the production interval) makes 2 reads. The fast row (0 s reads,
     4 x 100 s) makes all 4, so a deadline that is too short fails too.
  2. Delete what this leaves unused: the `delay` line in the `mkshim` reader, and the inline `assert_fixture_dir`
     copy with its comment. Its only call was on the replaced fixture line.

## Files to Create

None in the code tree.

## Open Code-Review Overlap

None.

## Research Insights

- **Premise validation:** #14559 is open and its cause is confirmed. The only open PR naming it is this one (#14687).
- **Property list:** (P1) no read starts past `max_polls x interval_s`; (P2) the timeout warning reports the reads
  made, not `max_polls`; (P3) the verdict does not depend on runner speed.
- **Cut list:** none.
- **Clock use:** `keyward_enroll_readback` reads only `SECONDS` and calls plain `sleep`, so a function defined after
  the library is sourced shadows it. Assigning to `SECONDS` is honoured and it keeps ticking from the new value.
- **Measured on scratch copies (2026-12-25) with the first version of the rows, before review:**

  | Run | Current rows | New rows |
  |---|---|---|
  | Library unchanged, 10 suites in parallel | **FAIL, reads=1 (the CI flake)** | 117 passed |
  | Library unchanged, 24 busy loops | not run | 117 passed |
  | Library unchanged, each read really takes 4 s | FAIL, reads=1 | pass |
  | Deadline check removed | FAIL, reads=4 | FAIL, reads=4 |
  | Always stop after read 1 | FAIL, reads=1 | FAIL, reads=1 |
  | Deadline check ignores the interval | **pass (missed)** | FAIL, reads=3 |
  | Warning prints `max_polls` | FAIL (R3h) | FAIL (R3h) |

- **Helper deletion:** in a scratch clone with the full edit, `plugins/soleur/test/fixture-dir-operand-assert.test.sh`,
  which pins the inline copies, passed 71 of 71. `shellcheck` reports the same 7 SC2015 notes before and after.
- **Worst case:** if the library ever bypassed the fake `sleep` (for example `command sleep`), the rows would still
  pass but take about 330 s longer. If it bypassed the clock or the read wrapper, R3g fails with reads=10.
- **Not checked:** the new rows on a CI runner, and `fixture-env-adoption` with the helper deleted (it ran past 55 s
  without a verdict). The PR's own CI run must show both green before merge.

**Deepened on 2026-12-25.** Reviewers: CTO (design ruling and fault search) and code-simplicity. Both re-ran the
mutations and found no mechanism to cut. Two acceptance criteria were tightened. Per-section research agents were not
spawned: the change is about 26 lines in one shell test and was measured directly.

## Review amendment (2026-12-25)

The first version charged the slow time to `sleep`, so reads were free. Three review seats found the same gap: a
deadline that ignores read time passed, and the old row would have caught it. Now the read is charged. Two smaller
gaps closed with it: a deadline of `(max_polls - 1) x interval_s` (new fast row), and a check skipped at intervals of
30 s or less (the slow row now uses the production interval). The final form passes 119 of 119.

The second review round changed the slow reads from 125 s to 120 s, so a deadline a few seconds too long now
fails as well (measured with 9 s). `<=` for `<` fails only if under 1 s of real time passes before the second check;
on the loaded host used here it passed.

Still not caught: a check skipped only for failed reads, only before the last poll, or only at intervals above 30 s
or small poll counts; a sleep less than about 1.5 times the interval; and a deadline short by less than one interval.

## Out of Scope

- `scripts/lib/test-suite-lanes.sh` pins this suite to the serial lane because of this flake. Its comment and reason
  text become out of date here. Un-pinning the suite is a possible follow-up; this PR does not touch the file.
- `keyward_reopen_verify` has no deadline check, so it has nothing for this change to cover.

## Guard Contract

### Guard 1 — R3g and R3h, the poll deadline rows

**Property.** `keyward_enroll_readback` starts no read past `max_polls x interval_s`, and its timeout warning reports
the number of reads it made. The rows show this for two set-ups in which every read answers with no matching row:
slow reads that must stop early, and fast reads that must use all four polls.

**Assembly.** The single poll loop in `keyward_enroll_readback` is the chokepoint: its one deadline check, its one
`sleep`, and the one timeout warning after the loop.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Library: remove the deadline check | RED (R3g, R3h: reads=10) |
| 2 | Library: always break after the first read | RED (R3g, R3h, fast row: reads=1) |
| 3 | Library: drop the interval from the check, so one extra read starts late | RED (R3g, R3h: reads=3) |
| 4 | Library: print `max_polls` in the warning | RED (R3h only) |
| 5 | Library: give read time back to the deadline | RED (R3g, R3h: reads=10) |
| 6 | Library: skip the check at intervals of 30 s or less | RED (R3g, R3h: reads=10) |
| 7 | Library: deadline of `(max_polls - 1) x interval_s` | RED (fast row: reads=3) |
| 8 | Suite: slow row with 0 s reads | RED (R3g, R3h: reads=10) |
| 9 | Suite: 150 s reads instead of 120 s (allowed variation) | GREEN |

All nine were run on scratch copies with the results shown; 5 to 7 on the suite cut after these rows.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "keep the property ("no read starts past the budget") and drop the exact count" [issue #14559] | Files to Edit 1 | mapped — the property stays; the count can stay exact because it no longer depends on load |
| 2 | "drop the dependence on real wall-clock load" [brief] | Files to Edit 1 | mapped |
| 3 | "The assertions must still fail if the deadline check is removed or if the warning prints max_polls" [brief] | Guard Contract rows 1 and 4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files to Edit 1 | "drop the dependence on real wall-clock load" | asked |
| Files to Edit 2 | — | inferred — justification: this change removes the only user of both pieces, so leaving them would leave dead code |

### Split Assessment

- Subsystems touched: 1 — `tests/scripts`
- Planned files: 1 | Estimated changed lines: about 26 (9 added, 17 deleted)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Domain Review

**Domains relevant:** none

No cross-domain implications: a test-only change.

## Acceptance Criteria

- [x] `bash tests/scripts/test-keyward-enroll-readback.sh` ends `119 passed, 0 failed`.
- [x] The R3g script defines the fake `sleep`, and no row in the suite uses a real delay:
      `grep -c '/delay"' tests/scripts/test-keyward-enroll-readback.sh` prints `0`.
- [x] On a scratch copy of the library that passes 119 of 119 unmutated, Guard Contract rows 1 to 4 each fail exactly
      the rows the matrix names, with the read count it names, and no other row. (The library sources
      `git-data-boot-signal-poll.sh` from its own directory, so a copy without that file is red for the wrong reason.)
- [x] `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh` passes (71 of 71).
- [ ] `git diff --name-only origin/main...HEAD -- ':!knowledge-base/project/'` prints only
      `tests/scripts/test-keyward-enroll-readback.sh`.
- [ ] The PR body says `Closes #14559`.

## Test Scenarios

- Given a loaded runner, when R3g runs, then it counts 2 reads and R3h finds `within 2 reads over` (unit).
- Given a library without the deadline check, when the suite runs, then R3g and R3h fail (unit, scratch copy).
