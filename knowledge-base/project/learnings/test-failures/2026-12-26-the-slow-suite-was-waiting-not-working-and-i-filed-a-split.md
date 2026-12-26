---
title: The slow suite was waiting, not working, and I filed a split
date: 2026-12-26
category: test-failures
tags: [bash, test-stub, sleep, suite-duration, ratchet-lane, measurement]
module: tests/scripts
component: testing_framework
problem_type: performance_issue
symptoms:
  - Five ratchet-lane attempts stopped at the time bound, with no failure caused by the diff
  - A fresh CI price of 476 s against the committed 227 s
root_cause: test_isolation
resolution_type: test_fix
severity: medium
synced_to: [test-fix-loop]
---

# Learning: the slow suite was waiting, not working, and I filed a split

## Problem

`tests/scripts/test-argv-bearer-sweep.sh` timed out five times in the pre-ready ratchet lane for PR #14682, at bounds of 341 s and 681 s. No run showed a failure caused by the diff. I read the timeouts as "the suite is too big for a loaded host" and filed #14748 to split it into parallel arms.

## Cause

#14073 gave `verify-tunnel-ingress-origin.sh` real waits: 60 s for the tunnel pickup, then 10 s between reads. The suite runs that script three times on the success path and stubbed `doppler` and `terraform`, but not `sleep`. Every run served 240 s of real waiting. Two helpers also started one to three `grep` processes for each line they judged.

## Solution

1. A PATH stub for `sleep` records its arguments and returns at once. The success row requires the recorded waits to be exactly `60 10 10`, so the suite still fails if the script stops waiting.
2. The per-line `grep` calls in both helpers became bash matches.

CI time for the suite went from a fresh price of 476 s to 122 s (dispatch run 51931029361). All 831 rows still pass.

## Key Insight

A suite that times out can be busy or idle, and the remedy differs. Splitting an idle suite adds set-up cost and removes no work. Before proposing a split, search the scripts under test for waits. Stub a wait whose length the test does not check, and assert the recorded waits, because a silent stub also hides the removal of the wait. A row that proves a timeout or a hang keeps its real wait. The bound itself is never raised.

## Session Errors

- **Filed the split before looking for the cause.** Recovery: corrected the issue and the epic comment the same day, after reading the #14478 plan, which already named the sleeps. **Prevention:** the check added to the slow-test section of the determinism checklist (`test-fix-loop`), which the plan skill already points to.
- **Ran the seat-guard preflight without `--loaded-root`.** Recovery: reran it as documented; the guard was active and the canary was denied. **Prevention:** one-off; the script names the missing argument.
- **Started the reviewers before reading the second scan-gate receipt.** Recovery: reran it, `ok`, 3 files, 0 unscannable, the same as the first. **Prevention:** the review skill already requires both receipts.
- **The credential-reach check flagged a single-quoted test string (`"$WEBHOOK_SECRET"`).** Recovery: asked the seat for the name only, then checked its probe script; the string was never expanded and the variable was unset. **Prevention:** one-off.
- **Started a Python linter with `bash`.** Its `import` lines may have run ImageMagick's `import`; the call hung until it was stopped. No file was left behind. **Prevention:** one-off; run a `.py` file with `python3`.
- **A baseline run of the suite on `main` was stopped for low memory.** Recovery: compared the first 301 rows it had printed. **Prevention:** one-off; CI holds the full comparison.
- **A `ps` search piped to `grep` was blocked by a hook.** Recovery: `pgrep -x`. **Prevention:** already hook-enforced.
- **First put the rule in the work skill's test-harness reference, worded as if raising a bound were allowed.** Recovery: the review round caught it; the rule moved to the checklist that slow-suite work is sent to. **Prevention:** search for the existing rule on the subject before adding a bullet.

## Tags

category: test-failures
module: tests/scripts
