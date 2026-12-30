---
title: The tests mocked the step that never produced the input I was fixing
date: 2026-12-30
category: logic-errors
module: soleur-go-runner.ts, kb-document-resolver.ts
tags: [mock, reachability, pdf, chapters, review, fix-rounds]
issue: '#14871'
pr: '#14970'
---

# Learning: The tests mocked the step that never produced the input I was fixing

## Problem

Issue #14871 says that a follow-up question on a long PDF loses its chapter text. The cause named in the issue was right: a follow-up resolves no document, and the
runner read that as "the document is gone". The plan, the tests and the fix all started from a conversation that already has chapters.

No real PDF gets that far. The resolver looks for chapters only after a size check that a real file passes, and on a larger file its second read fails. The tests
of the chapter path mock the resolver, or the PDF reader inside it, so they were green on a path that a real file never takes. A review check that ran the
real resolver on synthesized 400-page PDFs found it (#14980), after the code and one full review.

## Solution

- The runner fix stays: without it, the repair of #14980 would bring #14871 to founders on the first day. The operator chose that order.
- The PR body and ADR-287 say that the path is not reachable today, and list which parts of the change are live.
- #14980 asks for at least one test that runs the resolver without mocks on a synthesized PDF.

## Key Insight

A bug report can be right about the code and still describe a path that nothing reaches. Before planning a fix for "step B handles A's result wrongly", run the real
A once and look at its result. A mock of A in B's tests is evidence about B only. The check here took one short test file.

Second, for fix rounds: two fixes in one commit can each be right and contradict each other. One fix made the agent ask for a deleted file back, the next one made
the runner refuse that file. Eleven of thirteen seats reported it. After a round, read the fixes in pairs: what does one tell the user to do, and does another refuse it?

## Session Errors

1. **The unreachable path was found after the work, not in the plan.** Recovery: measured with the real resolver, filed as #14980, stated in the PR body.
   **Prevention:** the bullet in `plan-sharp-edges.md` on a path whose input comes from a mocked step.
2. **Two fixes of one round contradicted each other.** Recovery: fixed in the next round, with a full panel over it. **Prevention:** read the fixes of a round in
   pairs before the commit.
3. **A narrower text pattern dropped forms that the wider one had handled.** In the last round ten seats reported dropped forms and one
   reported the reverse, that the new pattern can remove the first words of an answer; both are on #14980. **Prevention:** when a
   pattern is narrowed, run the old and the new one on the same list of samples and explain every difference.
4. **Some rules could be removed with the tests still green.** Recovery: tests added or tightened, all red now. **Prevention:** existing practice, remove each new rule once.
5. **The seat guard check said "inactive"**, because it was called without `--loaded-root`. Recovery: called again with it. One-off.
6. **The format check of the review comment gave no verdict**, because `CLAUDE_PLUGIN_ROOT` was not set. Recovery: set for that call, result `ok`. One-off.
7. **The full lint gate was killed for memory, and `tsc` ran into a 250 s limit.** Recovery: eslint on the changed files, `tsc` with 590 s; CI runs the full gate.
   One-off, the machine.
