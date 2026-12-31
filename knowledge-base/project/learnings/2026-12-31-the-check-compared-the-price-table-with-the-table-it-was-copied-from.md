---
title: The check compared the price table with the table it was copied from
date: 2026-12-31
category: logic-errors
module: knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md
tags: [ci, shard-pricing, runbook, vacuous-check, evidence]
issue: 14480
---

# Learning: The check compared the price table with the table it was copied from

## Problem

#14480 added a runbook recipe that turns a few `floor` prices into measured ones. A script copied each price from a
scratch table (`fresh.tsv`) into a seed, and the generator wrote the seed into the committed table. The last step compared
the seed with the written table, while the runbook, the ADR and the plan called a comparison with the scratch table "the
real check", which no step ran. Neither could fail for a wrong price: every value was a copy of the `fresh.tsv` row. A
scratch table left over from other runs would have passed.

Six of nine review seats found it. The recipe had been rehearsed for refusal in five cases (bad labels, too few timed
runs, an extra registered suite), and none of them gave it a bad price.

## Solution

- The block builds the scratch table itself, from the same run directories in which it counts timed runs.
- It refuses to start, and refuses to write, when either table differs from `HEAD`.
- It checks a dry run before the only write, so a refusal has nothing to restore (a write that itself fails still does). The old one printed "tables restored" even
  when `git checkout` had failed.
- It prints the values of every run, takes their median itself, and refuses when the generator's price differs.

The last point came from the second review round. After the first fix, the count and the price read the same directories
through two different filters, and five of eight seats noticed that a 0 ms row or a flat timing file split them.

## Key Insight

For each check in a recipe, name the wrong value it exists to stop, trace that value to both sides, and feed it in once.
If it reaches both sides, the check compares a copy with its source. When a recipe prints evidence for a number, let it
compute the number from that evidence: then a difference between the two readers is a refusal, not a footnote.

## Session Errors

1. **The recipe's final comparison could not fail for a wrong price.** Recovery: rewritten as above. **Prevention:**
   rehearse a recipe with a wrong value in every input it copies, not only with missing or malformed inputs.
2. **Generator output was retyped into a commit message, with two lines swapped and a word added.** Recovery: the exact
   output is in the PR body. **Prevention:** the recipe now says pasted, not retyped.
3. **Dated records were corrected in place.** Recovery: original sentences restored, corrections appended.
   **Prevention:** existing rule in `soleur:work` ("A DATED record is APPEND-ONLY"); check it before editing an archived file.
4. **A reboot emptied `/tmp`: the exact generator output and the five runs' artifacts were gone.** Recovery: output read
   back from the session transcript, artifacts downloaded again. **Prevention:** keep evidence the PR body needs in the
   run directory under `.soleur/runs/`, not in the scratch directory.
5. **The shell scan and the 9323 suite timed out at load 50 to 120, and the ratchet lane read `UNMEASURED`.** Recovery:
   run again when the load fell. **Prevention:** read the load before a long check; a timeout under load is no verdict.
6. **A background scan was stopped for low memory.** Recovery: run in the foreground after the restart. **Prevention:** as 5.
7. **`cd` into a scratch clone moved the shell back to the main checkout, where the first edit script then started.** It
   stopped at its first assertion and wrote nothing. Recovery: absolute path. **Prevention:** give an edit script its
   target directory as an argument and let it assert the old text first.
8. **The commit hook refused commands with no commit in them** (the word next to `bash -s`, a temporary file that
   vanished while it looked). Recovery: split the calls. **Prevention:** tracked in #14549.
9. **A PR comment was refused because an attestation commit was not pushed yet.** Recovery: push as its own call first.
   **Prevention:** push before any `gh pr` write.
10. **A probe printed the exit code of an `echo`, not of the test.** Recovery: status saved in a variable, probe
    repeated. **Prevention:** save `$?` on the line right after the command.
11. **`format-lint-gate.py check` stopped at a 100 s limit I had set.** Recovery: run again with more time.
    **Prevention:** as 5.
12. **`--print-selection` did not finish in 110 s at load 38 while planning** (forwarded from the plan phase). Recovery:
    run to the end in the work phase. **Prevention:** as 5.

## Related

- [[2026-12-28-i-froze-the-commit-and-priced-it-before-the-review-that-would-edit-it]]
- [[2026-12-30-a-proof-that-nothing-was-read-ran-on-an-empty-list]]
- ADR-242, amendment 2026-12-31

## Tags

category: logic-errors
module: ci-test-scripts-sharding
