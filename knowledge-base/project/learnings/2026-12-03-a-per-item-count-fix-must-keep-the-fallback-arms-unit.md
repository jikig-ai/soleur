---
title: A per-item count fix must keep the fallback arm's unit
date: 2026-12-03
category: logic-errors
module: plugins/soleur/skills/session-retrospective-compound (triage-session.sh)
tags: [triage, counting, fallback-path, red-green, review-coverage]
issues: [13467, 13494]
---

# Learning: a per-item count fix must keep the fallback arm's unit

## Problem

Fix round 1 of #13467 found that `tool_failure` counted regex matches: one failed tool call that
printed two `[FAIL]` lines scored 2 and met the `>= 2` threshold alone. The obvious fix, "count one
per `tool_results` entry", is wrong for the other arm of the same list. When a transcript is not
Claude JSONL, `tool_results` is `[tr_text]`, the whole file as ONE entry, so a per-entry count caps
that arm at 1 and `tool_failure` can never fire on a foreign transcript.

## Solution

Branch the unit on the arm that filled the list: one per entry when `transcript_format` is not
`unrecognized` (each entry is one tool call), match count otherwise (the entry is the whole file).
T19d pins the Claude arm; the existing whole-text rows still pin the fallback. The first draft also
named a variable that did not exist (`claude_format`); grepping the name before running anything
caught it.

## Key Insight

When a list has two producers, "one per item" means two different things. Before changing how a
list is aggregated, grep every assignment to it and name what one item IS on each arm.

## Session Errors

1. **CI red on the panel head (budget ratchet, bare backticked path).** Recovery: the round-1 trim
   plus a markdown link. **Prevention:** run `scripts/lint-skill-body-budget.py --base <merge-base>`
   and `bun test plugins/soleur/test/components.test.ts` before every push that edits a SKILL.md.
2. **`gh issue create` blocked twice by hooks** (body file written in the same call; no consequence
   label). Recovery: write the file first, pass a literal path, add `meta/machinery`.
   **Prevention:** already hook-enforced; write the body file in its own call.
3. **Selection preview timed out (rc 124).** Recovery: ignored, not a measurement.
   **Prevention:** none needed (one-off).
4. **Weekly usage limit stopped 2 of 9 fix-round seats.** Recovery: the lead applied the
   performance and test-design checks inline (T19c timing row, T19a-d RED then GREEN), recorded
   `coverage=degraded`, and re-ran the two seats once spawning worked again; they found one P2 and three P3s: three fixed in the next commit, one not adopted (see decision-challenges.md).
   **Prevention:** covered by the Review-Evidence `coverage` field; never claim `full` for a round
   with a missing seat.
5. **Stop hook flagged an unkept promise.** Recovery: applied the PR body at once.
   **Prevention:** hook-enforced.
6. **Per-call `tool_failure` draft would have capped the fallback arm at 1.** Recovery: per-arm unit
   (above). **Prevention:** grep every assignment to a list before changing its aggregation.
7. **Draft named a nonexistent variable (`claude_format`).** Recovery: grep, then the real
   `transcript_format`. **Prevention:** grep a name before using it in an edit.
8. **RED run from a copied suite in a scratch path showed 18 unrelated failures.** The copy broke
   rows that resolve fixtures relative to the suite's own directory. Recovery: read only the new
   rows' verdicts. **Prevention:** run RED against the pre-fix SUT in the tree (`git show
   HEAD:<sut> > <sut>`, run, restore with `git restore --source=HEAD <sut>`), not a relocated copy.
9. **Forwarded from planning:** the collision check on #13445 found PR #13446 (no shared file;
   `Ref`, not `Closes`); the guard-contract lint failed once (table rows); review corrected draft
   claims. Recovery and prevention are recorded in the spec's decision-challenges.md.

## Tags

category: logic-errors
module: triage-session.sh
