---
title: "A note shown to agents must be read as each reader sees it, and its clauses change together"
date: 2026-12-27
category: integration-issues
module: apps/web-platform/server/untrusted-content
issue: 11076
pr: 14831
adr: ADR-287
tags:
  - posttooluse-hook
  - agent-prompts
  - review-fix-rounds
  - test-census
---

# Learning: a note shown to agents must be read as each reader sees it, and its clauses change together

## Problem

#11076 adds a short, fixed note after an agent reads a file from the workspace's `attachments/` folder. The note is off in production. The code was small and the tests were green, but the review found the same kind of gap three times, each time in a sentence:

1. The first note said "the user's own messages decide what you do". A subagent never sees those messages; it sees only the task it was given. The older GitHub note already named the task.
2. The fix added the task to the first clause. The closing clause, which lists what file text must never be treated as, was left as it was, so the two clauses no longer matched.
3. The same fix added this to the plan: "both cases are in the comparison owed on #10195 before enablement". The comparison was a list in two files, and only one of the two cases was on it. Three seats found that independently.

## Solution

- The note names both authorities, and the closing clause covers both (CTO rulings V1 and V6 in the spec's `decision-challenges.md`).
- The missing case is now on both lists.
- One test pins the reworded sentence as a whole, so the two clauses cannot drift apart again.
- An `afterEach` checks that every mirror call in the test file passes `null` and a message. This covers every op, not the two that had their own test.
- The one-rewriter test names the hooks that stay silent instead of counting the ones that answer.

## Key Insight

Before writing text for an agent, list who will read it and what each one can see: the main turn, a subagent that has only its task, and a turn where the user sent a file and typed nothing. Check each sentence from each of those positions. When one clause of such a text changes, re-read the clauses that depend on it.

A sentence that says "X is covered by list Y" is a claim about Y. Open Y and find X before writing the sentence.

A count in a test says how many, not which. When the set is small, assert the set.

## Session Errors

- **The test expected `[4, 6, 4]` answering hooks and got `[4, 5, 4]`** — two Skill hooks answer different skills. Recovery: drive one input for each. Prevention: assert which hooks stay silent, as the test now does.
- **A fix sentence cited a list that did not hold the case** — Recovery: added to the ADR and the plan. Prevention: covered by the `soleur:work` rule that "propagated" is a measurement across every site; open the cited list first.
- **`emit-review-trailer.sh --fix-round` without seat counts recorded `unknown`** — Recovery: re-emitted before the push with 14 of 14. Prevention: always pass `--agents-ran` and `--agents-expected`; the script's own help says so.
- **A compound command was refused because it held a needless `git stash list`** — Recovery: re-ran without it. Prevention: hook-enforced already (`guardrails.sh`).
- **A PR comment was refused while a commit was unpushed, because its text named a merge** — Recovery: scan, push, then post from a script file. Prevention: hook-enforced already; push before posting.
- **A `sed` replacement used `#` as its delimiter on a URL that holds `#`** — Recovery: used `|`. Prevention: one-off.
- **`fix-round-seats.sh` was called with a flag that does not exist (`--findings-seats`)** — Recovery: not needed for the verification pass. Prevention: one-off; the flag is `--finding-seats`.
- **A test edit started to read the repository outside the app and was not registered in `test/repo-wide-suites.ts`** — the edit came with the first fix commit, and two fix rounds passed because no test list named `repo-wide-containment.test.ts`; ship's ready guards found it before CI did. Recovery: one manifest line, then an escalated round. Prevention: already written in `risk-tier-and-fix-rounds.md` (the repo-global ratchets bullet); run that list on the combined tree before the fix-round panel, also when the operator says CI is the gate.
- **The Skill tool loads the main checkout's older skill text** — Recovery: used the worktree's own references and scripts. Prevention: known; the resume brief already says it.

## Related

- [ADR-287](../../engineering/architecture/decisions/ADR-287-untrusted-content-annotate-not-block-heuristic-first.md), addendum 2026-12-27
- #11076, #10194, #10195, epic #9601
