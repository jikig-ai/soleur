---
title: My list of affected tests stayed green while a test I did not list pinned the line I changed
date: 2026-12-24
category: test-failures
module: apps/web-platform, soleur:review
tags: [test-selection, vitest, fix-rounds, source-shape-test, scratch-files]
issues: [13946, 13950]
pr: 14634
---

# Learning: my list of affected tests stayed green while a test I did not list pinned the line I changed

## Problem

A review fix put one line inside a block of `apps/web-platform/server/cc-dispatcher.ts`. `test/cc-github-read-prompt.test.ts` reads that file as text and pins the shape of the block, so it went red. Five more commits, two of them empty, landed before anyone saw it:

- The fix rounds ran a list of 35 test files that I had built at the start. It passed every time (2,131 tests) and did not hold this file.
- CI could not show it. A draft PR here skips the web-platform unit suite, so `test` is red only with "full battery owed at ready".
- Two nine-seat panels read the diff, briefed to start no suite.

The affected gate found it. I had started it earlier and stopped it each time the tree was about to change.

The rule already existed. `risk-tier-and-fix-rounds.md` says to search `test/` for the old text and to run the affected gate on the combined tree before spawning seats (#10892). It is addressed to a fix agent, and I wrote this fix myself, so I did not apply it.

## Solution

- Moved the expression into the call that uses it. The block has its pinned shape again and behaviour is unchanged.
- Replaced the list with `./node_modules/.bin/vitest related --run --project unit <changed server files>`: 383 files instead of 35, in about 2 minutes.

## Key Insight

A list of affected tests is a claim made when it was written. Each fix can make it false, and a green run over the list cannot show that. Compute the set again after each fix, from the files that changed.

`vitest related` follows imports. A test that opens the source with `readFileSync` and imports nothing related is outside it. Add `git grep -l '<changed file name>' -- test/` or run the whole suite. This test was found only because it also imports a changed module.

On a draft PR, check what CI skipped before you read its result as cover for a local gap.

## Session Errors

1. **The affected-test list was never recomputed after a fix.** Recovery: `vitest related` over the changed files. **Prevention:** the bullet added to `risk-tier-and-fix-rounds.md` in this PR, which puts the lead's own fixes under the #10892 rule.
2. **A review seat left a file at `/tmp/x`, and `git-auth.test.ts` uses that path as a folder.** The seat redirected to an unset variable, and its fallback wrote to `/tmp/x`. Another session hit the same path earlier that day. Recovery: matched the file to a committed ADR version, then deleted it. **Prevention:** #13950 (use a created temporary folder in that test).
3. **I recorded the CLO's correction with the wrong object** ("attestations" instead of "legal documents"). Recovery: the CLO read the record and corrected it. **Prevention:** have the owner of a ruling read the recorded text, not only the diff.
4. **Merging two catch lines broke the plan's discoverability command.** Recovery: command repaired and run. **Prevention:** run that command after every edit to the file it greps.
5. **CTO rulings replaced the planner's dispositions in `decision-challenges.md`.** Recovery: restored beside the rulings. **Prevention:** append to a dated record; do not edit it in place.
6. **Gate runs were started and then stopped because the tree was about to change.** Recovery: rerun on a settled head. **Prevention:** start the full gate only after the last seat has reported.
7. **The affected gate hit its 2,400 s limit while another worktree ran heavy suites.** Every suite that failed on a timeout passed alone, or is rerun alone. **Prevention:** none here; check the load before starting it.
8. **One of three dev token requests in planning lost its connection before the reply, so any token minted there could not be revoked.** It would have been read-only, for one public repository, and expired within an hour. **Prevention:** none needed.
9. **The plan used one review panel of seven for both plan review and deepening, and no committed copy of the CLO L9b result exists.** Recovery: both are stated in `session-state.md`. **Prevention:** commit a domain ruling's text when it is received.

## Tags

category: test-failures
module: apps/web-platform
