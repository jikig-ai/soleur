---
title: "A second limit with the same answer hid the first from its tests"
date: 2026-12-29
category: test-failures
module: credential-broker
issue: 14892
tags:
  - mutation-testing
  - size-limits
  - test-design
  - review-process
---

# Learning: a second limit with the same answer hid the first from its tests

## Problem

`rewriteGraphqlRead` counts the size of the new query while it walks the old one. The count stops a small query that would grow to
195 MB before that text exists. A review then asked for a check of the finished body as well, because a miscount would otherwise go
unseen. Both checks refuse with `graphql-form`.

From then on the size tests could not see the count. A mutant that charged nothing for a string still gave `graphql-form`, now from
the last check, after the memory was spent. The tests stayed green on the thing they were written for.

The same happened once more in the same round. A test for the cost of arguments that a query leaves out used a fragment 200 times.
That query has more than 1,000 tokens, so the token limit refused it, and two mutants of the size count survived.

## Solution

- For each kind of text whose length the client chooses (strings, names, item addresses, enums, object keys), find the largest query that passes and check that one more use would still have fitted. Then the
  count refused it, not the final check. A count that is too low lets queries through until the final check stops them, and the test turns red.
- For the count itself, use an input where only the count can give the answer: the project-cards bomb is refused with `graphql-form` if the
  walk stops, and with `graphql-projects` if it goes on.
- Keep the input of a limit test below every other limit, and measure it: 100 uses are 842 of 1,000 tokens, 200 are 1,042.
- Run one mutant for each amount that is charged, and read which test turns red. Four small ones have no test of their own: the type of an
  inline fragment, the name in `__type`, `isRequired`, and the 8 bytes for each value. If one of them is wrong, only the early stop
  suffers: the final check still limits what is sent.

## Key Insight

When two checks give the same answer, a test that reads only the answer shows that one of them refused, not which one. Adding or tightening
a check, before or after another, is a change to the tests of both: run the mutants of both again in the same commit.

## Session Errors

- **A test hit another limit than the one it was named for.** Recovery: 100 uses in place of 200. **Prevention:** run the mutant of the line the test is
  for, and measure how far the input is from the other limits.
- **The new final check hid a wrong count.** Recovery: the tests above. **Prevention:** the bullet in `work-test-harness-sharp-edges.md`.
- **A text the CPO had worded broke a test that bans "does not exist".** Recovery: reworded, and approved again. **Prevention:** send the test's banned
  words along with the request for the text.
- **A condition for the type `User` was never used.** Recovery: the table test found it, and the legal memo followed. **Prevention:** none needed; the test exists.
- **Two suites failed locally only, because of a git-ignored build of the hook.** Recovery: CI has no such file. **Prevention:** remove
  `apps/web-platform/infra/egress-hook.mjs` after a local build.
- **Hooks refused scripts and a comment whose text named a merge.** Recovery: the text went into files, or the push came first. **Prevention:** write commit
  messages, scripts and comment bodies to files, and push before posting review evidence.
- **A note for the flag-on decision gave a rate-limit figure without the case it holds for.** Recovery: the CTO recalculated it, and the note now names both cases.
  **Prevention:** write the formula's inputs next to the figure.
- **The evidence check stopped because `CLAUDE_PLUGIN_ROOT` was not set.** Recovery: run again with the root. **Prevention:** set it when a skill's
  block is run from a file.

## Related

- [My probe took a missing field for a hidden one](2026-12-29-my-probe-took-a-missing-field-for-a-hidden-one.md)
