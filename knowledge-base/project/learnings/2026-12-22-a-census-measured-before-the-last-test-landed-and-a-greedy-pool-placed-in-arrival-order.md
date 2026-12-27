---
title: A census measured before the last test landed, and a greedy pool placed in arrival order
date: 2026-12-22
category: test-failures
module: scripts/workflow-consumer-suites.sh
tags: [census, ci-sharding, scheduling, review, test-population]
issues: ["#14252", "#14513", "#14543"]
---

# Learning: a population census goes stale with every test file you add after it

## Problem

PR #14513 (PR-A of #14252) had two defects, and the review panel found both.

**1. The census went stale.** The work phase measured `workflow-consumer-suites.sh --census-check` as green: 128,211 ms against a 142,000 ms limit. That measurement ran before the last new test file landed: `scripts/followthroughs/serial-source-ready-14252.test.sh`, the precondition probe's suite. The probe test copies `.github/workflows/ci.yml` and `main-health-monitor.yml` into a synthesized tree. That makes it a workflow consumer, and a workflow consumer needs a row in `scripts/workflow-consumer-census.tsv`. On the reviewed head, `--census-check` exited 2 with `census-unclassified`, which is a red ship ready gate. The PR body's census evidence described a tree that no longer existed.

**2. The pool's headroom was thin.** CTO ruling W1 fixed the census wall: free rows may take worker 0 when it is strictly lighter. That ruling was right, but `assign_pool` is an online greedy over rows in *selection order*. Its long pole was set by whichever row arrived last.
- Headroom was 9.7%: 13,789 ms.
- The largest single row is 40,969 ms, bigger than that headroom.
- One repricing of a tail row could turn the check red.
- W1 also let free rows fill worker 0 before a later chain row arrived. That shrank the room left for chain rows from 93.6 s to 36.1 s.

## Solution

- Added the census row (`named-file:` reason). Re-ran `--census-check` on the final head after merging main.
- `assign_pool` now orders the **census prefix** chain-first, then free rows by cost descending (LPT, longest processing time first), with ties in original order. The named suffix keeps the cap's take order, so R1 admission semantics are unchanged.
  - Census wall: 128,211 → 111,218 ms. That is +0.11% over the ideal 444,383 / 4 (111,095.75).
  - New row S38f pins the J=2 anomaly: free 10, free 10, chain 100 must give a wall of 100, not 110.

## Key Insight

A census over a test population is a measurement of one tree. Any test file added after the measurement can invalidate it. This holds even for a test written *for* the feature, because new suites copy real repo files into fixtures. Re-run every population census (`--census-check`, lane census 8b, kb-consumers baseline) on the **final** head, after the last test file lands and after merging main. Never carry an earlier reading forward into the PR body.

A greedy placement's quality depends on arrival order. When the rows are known up front, which is true for a census, sort them first: pinned-class rows first, then by cost descending. That is cheaper than any knob, and it makes the wall stable when one row is inserted.

## Session Errors

1. **The census was measured before the probe test landed.** Recovery: review P1, plus the census row. **Prevention:** re-run `--census-check` and census 8b on the final head, after the last `*.test.sh` is added and after merging main. The ship ready gate catches it, but only one CI cycle later.
2. **The greedy pool left 9.7% headroom (W1 as first implemented).** Recovery: LPT ordering of the census prefix, plus S38f. **Prevention:** when a scheduler sees its whole input up front, sort by cost descending before placing. Measure the headroom, and compare the largest single row against it.
3. **A suite priced near the 300 s foreground cap timed out under load.** `test-affected-kb-consumers` is priced at 281 s serial and ran at load 23. Recovery: re-ran it in the background with a 1500 s timeout; result 32/32. **Prevention:** look up a suite's price in `scripts/suite-durations.tsv` before a foreground run. If it is above about 200 s, run it in the background with a long timeout.
4. **`plan-sharp-edges.md` was too large to read whole (plan phase).** Recovery: read the headings and selected entries. **Prevention:** read the headings first; this one is not recurring.
5. **A wrong claim, "no push-triggered workflow matches PR-A files" (plan phase).** Recovery: corrected with a check after the change landed. **Prevention:** grep the `on.push.paths` of every workflow before asserting this.
6. **The PR-B directive was first drafted on the work issue (plan phase).** Recovery: CTO S6 moved it to a separate tracker. **Prevention:** a follow-through closes its own issue on PASS, so never put one on an epic.
7. **The AC3 census wall went over budget (143,210 > 142,000).** Recovery: CTO ruling W1. **Prevention:** see item 2. A lock-population change shifts pool load, so re-measure the wall in the same commit.
8. **Repo-wide ratchets went red during work:** lint-shell-capture-exit on `a13_rows`, the kb-consumers baseline, fixture-relative-assert, and a surviving mixed.sh mutant. Recovery: each was fixed. **Prevention:** a file-selected suite set cannot see a repo-wide ratchet, so run the ratchet lane before review, and again after every review fix round: on this PR the same lint-shell-capture-exit ratchet went red a second time, on five `$(grep …)` captures added in fix rounds, and only the C4 run on the post-review head caught it (fixed in fa70d17724).
9. **The affected gate refused (rc=4), and the full battery was SIGKILLed at 2400 s under contention.** Recovery: the bounded-wait recipe, a per-launch rc file, and an isolated re-run of `scratch-residue` (RC=0). **Prevention:** a diff that edits the runner forces a full battery, so schedule it once, on an idle host, before ready.
10. **Hooks blocked `pgrep -f`, a `rm -f` inside `bash -c`, and a Monitor call while commits were unpushed.** Recovery: rewrote each call. **Prevention:** none needed; the hooks worked as designed.
11. **Reviewer tooling friction.** The seat-liveness sweep reported `crash`/`alive` for seats that had finished. `review-seats-token` takes `structural-enumeration`, not `general-purpose`. `--check` takes only `--expect-count`/`--missing`. Recovery: used the right names and flags. **Prevention:** run `fix-round-seats.sh --print-registry` before building the seats list.
12. **The deferred-P3 filing was blocked by the user-impact hook.** Recovery: added the `meta/machinery` label. **Prevention:** label findings about guards and probes `meta/machinery` from the start.

## Tags

category: test-failures
module: scripts/workflow-consumer-suites.sh
