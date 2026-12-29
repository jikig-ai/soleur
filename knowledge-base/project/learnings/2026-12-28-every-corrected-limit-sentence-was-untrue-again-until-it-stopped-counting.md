---
title: Every corrected limit sentence was untrue again until it stopped counting
date: 2026-12-28
category: workflow-issues
tags: [review, fix-rounds, documentation-claims, affected-prepass, bash, mutation-testing]
issue: 14651
pr: 14833
---

# Every corrected limit sentence was untrue again until it stopped counting

## Problem

The affected pre-pass in `scripts/test-all.sh` read four `grep`/`sed`/`sort` feeds through process substitution, whose exit status bash does not report. A killed tool or a NUL byte looked like "no edges", so a suite could be left out without a message.

The code fix held: after the first panel, no later round found a P1 or P2 in the runner. The texts about it did not hold. The verification pass, the 12-seat round and the last reviewer each found a P3 in a sentence that the fix before it had just corrected.

## Solution

- Each feed is read into a variable with its status checked. A failure gives `AFFECTED_FALLBACK reason=extraction-failed`: everything runs and nothing is stored.
- `-a` and the C locale make the feeds read a line that holds a NUL or an invalid byte.
- The proof is a comparison of every selected suite, edge, probe and read before and after, against a list of 58 differences that was committed before the first run (ADR-242 decision 16).

## Key insights

1. **A sentence with "one place", "four places" or "whatever its status" is a census, and it needs a scan.** The three forms were each written from memory while fixing a finding about the sentence before. Five of twelve seats then found the same extra places. The text became stable when it gave examples and said that they are examples. Count only what a command has listed, and name the command.
2. **A list of steps is a decision table; walk every state through it.** "Take the one step that fits" was wrong three times: a refused commit hook fitted two steps, a second failure at another file fitted none, and a hook that is still running fits two. One table of states against steps, written before the text, finds all of them at once.
3. **A stand-in that does not read its input can make a row green for the wrong reason.** In T30 the stand-in for `awk` returned at once, so the `printf` in front of it could die of SIGPIPE, and the row passed on that status and not on the check under test. Let the stand-in read its input (`cat > /dev/null`), then remove the check and see the row red.
4. **Pin the condition of an advice text, not only the advice.** Row 26 matched "stop this run and commit again" and not "If a commit hook started this run", so the condition could be lost unseen.
5. **Records of a tree change when a comment in that tree changes.** The byte comparison between two runs ended with status 1 because one probe quotes a comment of the runner. Compare the declared list first and print its verdict; explain the rest row by row.

## Session Errors

1. **The issue text named two suites that reach a NUL file and 148 files.** Recovery: measured again, with other results. **Prevention:** re-measure each number of an issue before planning on it.
2. **A corrected sentence was untrue again, in three rounds.** Recovery: examples in place of counts. **Prevention:** the bullet added to `risk-tier-and-fix-rounds.md` with this learning.
3. **T30 could pass without its check, and row 26 did not hold the condition.** Recovery: both rows changed and seen red. **Prevention:** insights 3 and 4.
4. **A finished comparison was reported as failed.** An extra `cmp` was the last command, so its status became the status of the job. Recovery: read the verdict line and explained the one row. **Prevention:** end such a script with the status of the check that counts, and print the others.
5. **A task was ticked for a review that had not reported.** Recovery: the report came with no P1 or P2. **Prevention:** tick a review task only with its counts in the line.
6. **A hook refused a command twice while commits were not pushed.** Recovery: secret scan and push first. **Prevention:** push the attestation commit before writing briefs or evidence.
7. **The scratch directory was lost in a reboot**, because it is on tmpfs. Recovery: scripts written again. **Prevention:** keep the script and the results of a long measurement in the run directory of the worktree.
8. **`session-state.md` announced the last round as `escalated 1/12`; the trailer says `degraded 1/12 agents`.** Recovery: a line under it. **Prevention:** quote the trailer after it is written.

## Related

- `knowledge-base/project/learnings/2026-12-26-an-acknowledgement-belongs-to-one-erase-and-my-corrected-sentence-was-wrong-again.md`: the same mistake two days earlier. It was written down and not routed to the review rules, so it came back.
- `knowledge-base/project/learnings/2026-12-24-none-found-came-from-a-scan-that-had-stopped-early-and-the-prefilters-had-no-guard-row.md`: the speed-up of the same code.
- Open points: #14837.
