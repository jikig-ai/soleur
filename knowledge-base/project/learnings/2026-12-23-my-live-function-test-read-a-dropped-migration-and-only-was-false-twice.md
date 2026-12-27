---
title: A "live SQL" test read a dropped function version, and an "only" claim made in two places was false
date: 2026-12-23
category: test-failures
tags: [approval-queue, migrations, source-scan-test, review, deny-text, observability]
module: apps/web-platform/server/approval
problem_type: test_failure
severity: medium
synced_to: [plan]
---

# Learning: A "live SQL" test read a dropped function version, and an "only" claim made in two places was false

PR #14584 (#11534) hardened the approval queue. The code held up in review: no seat found a way to run an action without
approval. The P2 findings were about what the tests, comments and messages claimed.

## Problem

1. **The test read the wrong function.** A test tied the `approval:` message prefix to "the live `decide_approval`". It
   picked the last migration matching `CREATE OR REPLACE FUNCTION public.decide_approval`. Migration 198 drops that function
   and uses plain `CREATE FUNCTION`, so the test read the dropped body in 180. Both bodies raise the same 42501 texts today, so
   it was green. With every raise in 198 reworded it stayed green, 27 of 27.
2. **"The only unbounded wait."** The plan and a comment said `submit` was the only unbounded wait that holds a session
   slot. A second write, which marks the conversation as waiting, holds one too (#14602).
3. **A message that named one cause of two.** The report for a refused decision said the user may not decide. The same
   database code also means that the call itself was refused, for example after a lost grant.
4. **Two instructions that contradicted each other.** A refusal said "correct it and ask once more" while the system prompt
   said "do not retry it". Each was reviewed alone; no test reads them together.

## Solution

1. The pattern accepts `CREATE` with or without `OR REPLACE`, the test asserts which migration file it read, and a reworded
   raise in that file makes it fail (tried in a sandbox).
2. The comment, the plan and ADR-309 name both writes.
3. The report carries a closed tag for the cause, and the message is true for both.
4. The prompt now says to follow what the refusal says about retrying. That needs no list, so a later text cannot conflict.

## Key Insight

A source-scanning test must prove which definition it read. Assert the file name, then change that file and watch the test
fail. Changing the text the test happens to read proves nothing.

"The only", "both" and "never" are claims about a set. Before writing one, list the set with a search.

## Session Errors

1. **The live-function test read a dropped version.** Recovery: pattern and file assertion. **Prevention:** the plan
   sharp-edge added with this learning.
2. **"Only" was written twice without listing the set.** Recovery: reworded. **Prevention:** search for every holder of the
   resource first; see also `2026-08-06-i-shipped-two-unmeasured-causal-claims-inside-the-lint-that-forbids-them.md`.
3. **A changed limit text had three test copies and two were updated.** Recovery: the suite went red and the third was
   fixed. **Prevention:** search for the old literal before running the suites.
4. **A 580 s limit cut off a lane whose own budget is 1800 s**, so the run gave no verdict. **Prevention:** start it only with
   the launcher in ship's `ready-run-wait.md`.
5. **A comparison with main came back empty and was nearly read as "same failure".** Main was red for another reason.
   **Prevention:** an empty comparison is not a match; redo it before naming a cause.
6. **Several review seats sent an unprefixed Bash call before the guard canary**, because the canary rule sat in the brief
   they had to open first. The guard denied each one. **Prevention:** put the canary line in the spawn prompt, not only in
   the brief.
7. **The verification seat died with the session** and was resumed from its transcript. One-off.

## Related

- #12657 (the slot race this PR closes), #14602, #14598
- `knowledge-base/project/learnings/2026-09-18-every-defect-was-in-my-verification-not-the-feature.md`
