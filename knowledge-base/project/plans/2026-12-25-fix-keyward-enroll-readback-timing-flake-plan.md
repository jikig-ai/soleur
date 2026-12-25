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

The fix runs these two rows on a fake clock. After the library is sourced, the script defines a `sleep` function
that sleeps for no time and moves bash's `SECONDS` forward by the interval plus a 200 s slow read path. The library
reads its deadline from `SECONDS`, so the count stays exactly 2 and no longer depends on runner speed. The headroom
goes from 1 s to 299 s.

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
| C. Fake clock | yes | only past 299 s of delay | **Chosen** |

C also catches a bug today's rows miss: a deadline check that ignores the interval (`SECONDS < deadline`).
The repo already fakes a bash clock this way in `tests/scripts/test-scratch-session.sh` (#14670, `EPOCHSECONDS`).

Ruled by CTO agent, 2026-12-25: design C, and delete the two leftovers in this PR (rows in
`knowledge-base/project/specs/feat-one-shot-14559-keyward-readback-timing-flake/decision-challenges.md`).

## Files to Edit

- `tests/scripts/test-keyward-enroll-readback.sh`
  1. Replace the K2.6 comment, fixture line and R3g call:

     ```bash
     # K2.6: a fake clock, not runner speed (#14559). `sleep` moves SECONDS by the interval plus a 200 s slow
     # read path, so in a 400 s budget (4 x 100 s) read 2 starts at 300 s and read 3 would start past the end.
     d=$(mkshim "0|")
     rc_is "R3g a slow read path still ends rc 0" 0 "$(in_step "$d" "sleep() { SECONDS=\$(( SECONDS + \$1 + 200 )); }; keyward_enroll_readback prd 4242 $SINCE 4 100")"
     ```

     The R3g count line and the R3h line do not change. The delay is charged in `sleep` because a read runs in a
     child process, which cannot move the parent's `SECONDS`.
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
- **Measured on scratch copies (2026-12-25), worktree untouched:**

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
  which pins the inline copies, passed 71 of 71. `shellcheck` reports the same 8 findings before and after.
- **Worst case:** if the library ever bypassed the fake (for example `command sleep`), R3g would really sleep for
  about 300 s and then fail with reads=4. `max_polls` bounds the loop, so it cannot hang forever.
- **Not checked:** the new rows on a CI runner, and `fixture-env-adoption` with the helper deleted (it ran past 55 s
  without a verdict). The PR's own CI run must show both green before merge.

**Deepened on 2026-12-25.** Reviewers: CTO (design ruling and fault search) and code-simplicity. Both re-ran the
mutations and found no mechanism to cut. Two acceptance criteria were tightened. Per-section research agents were not
spawned: the change is about 20 lines in one shell test and was measured directly.

## Out of Scope

- `scripts/lib/test-suite-lanes.sh` pins this suite to the serial lane because of this flake. Its comment and reason
  text become out of date here. Un-pinning the suite is a possible follow-up; this PR does not touch the file.
- `keyward_reopen_verify` has no deadline check, so it has nothing for this change to cover.

## Guard Contract

### Guard 1 — R3g and R3h, the poll deadline rows

**Property.** `keyward_enroll_readback` starts no read past `max_polls x interval_s`, and its timeout warning reports
the number of reads it made.

**Assembly.** The single poll loop in `keyward_enroll_readback` is the chokepoint: its one deadline check, its one
`sleep`, and the one timeout warning after the loop.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Library: remove the deadline check | RED (R3g, R3h: reads=4) |
| 2 | Library: always break after the first read | RED (R3g, R3h: reads=1) |
| 3 | Library: drop the interval from the check, so one extra read starts late | RED (R3g, R3h: reads=3) |
| 4 | Library: print `max_polls` in the warning | RED (R3h only) |
| 5 | Suite: fake `sleep` adds no slow-path time (`+ 0`) | RED (R3g, R3h: reads=4) |
| 6 | Suite: slow path of 250 s instead of 200 s (allowed variation) | GREEN |

All six were run on scratch copies with the results shown.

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
- Planned files: 1 | Estimated changed lines: about 20 (4 added, 17 deleted)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Domain Review

**Domains relevant:** none

No cross-domain implications: a test-only change.

## Acceptance Criteria

- [ ] `bash tests/scripts/test-keyward-enroll-readback.sh` ends `117 passed, 0 failed`.
- [ ] The R3g script defines the fake `sleep`, and no row in the suite uses a real delay:
      `grep -c '/delay"' tests/scripts/test-keyward-enroll-readback.sh` prints `0`.
- [ ] On a scratch copy of the library that passes 117 of 117 unmutated, Guard Contract rows 1 to 4 each fail exactly
      the rows the matrix names, with the read count it names, and no other row. (The library sources
      `git-data-boot-signal-poll.sh` from its own directory, so a copy without that file is red for the wrong reason.)
- [ ] `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh` passes (last measured at 74 s).
- [ ] `git diff --name-only origin/main...HEAD -- ':!knowledge-base/project/'` prints only
      `tests/scripts/test-keyward-enroll-readback.sh`.
- [ ] The PR body says `Closes #14559`.

## Test Scenarios

- Given a loaded runner, when R3g runs, then it counts 2 reads and R3h finds `within 2 reads over` (unit).
- Given a library without the deadline check, when the suite runs, then R3g and R3h fail (unit, scratch copy).
