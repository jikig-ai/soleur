---
title: "Every review round found the next untested hop, because all fixtures shared one name"
date: 2026-12-29
category: test-failures
module: apps/web-platform credential broker
issue: 14893
pr: 14940
tags: [test-design, mutation-testing, handshake, fixtures, ci, review-rounds]
---

# Learning: walk a value hop by hop, once for a name and once for null, before the first review

## Problem

PR #14940 carries one value, the repository's default branch, through seven hops: the dispatcher's read, admission, the spawn input, the
handshake schema, the hook's channel client, the interceptor and the classifier. Null must stay null, because null refuses every push.

Each hop had tests, and the suites were green. Still, three review rounds found one-line edits that broke the rule unseen:

| Round | Hop | Edit that stayed green |
|---|---|---|
| first panel | the hook's `createInterceptor`; the spawn | `main` in place of the value; `?? "main"` |
| escalated panel | the channel client | `?? "main"` |
| escalated panel | the classifier | the check skipped for a gzip body |
| second escalated panel | the schema | `.toLowerCase()` (still open, listed on #14893) |

## Solution

- A test for each hop that sends null. `channel-client.test.ts` compares the whole message; `egress-chain.test.ts` and `protocol.test.ts`
  compare only `defaultBranch`.
- The refusal rows run for both body encodings, because the sender picks the encoding.
- Hand mutants on the live code, each with its red count.

## Key Insight

The gaps were one gap: nobody had listed the hops. The test-design seat ended the search with one table, "hop, test for a name, test for
null", and the last open hop stood out at once. The fixtures between the two ends used only lowercase names, so no test in
between could see a change of case. Write that table before the first review, and give the fixtures a name that shows each transform the
code must not make (`Trunk+next`, not `trunk`).

## Session Errors

1. **A CI-only row was red for three pushes and I did not see it.** I had moved two test pushes to one shared branch, so git rejected the
   second before it reached the hook. The row runs only in `egress-chain-measure.yml`, which is not a required check, and `CI` was red
   anyway because a draft skips the heavy jobs.
   **Recovery:** each clone pushes to a branch of its own. **Prevention:** after each push, list every workflow of the head with its
   conclusion and explain each red one. A draft's expected red hides nothing but its own.
2. **I edited the tree while the mutation battery compared it.** Two failures, no verdict.
   **Recovery:** reran it with the tree held still. **Prevention:** draft the edits as a script outside the tree while a battery runs.
3. **I pushed a commit after a test timed out, because the command chain did not stop.**
   **Recovery:** ran the test alone; it passed. **Prevention:** `set -e` in every chain that ends in a commit or a push.
4. **A rewritten runbook table guessed at causes.** An alert that needs a live session cannot be explained by lost access.
   **Recovery:** cut it to the first step and what the logs hold. **Prevention:** for each cause in a runbook row, ask whether the alert
   could still be sent if the cause were true.
5. **The local gate ran out of its 40 minutes with 315 suites not run.**
   **Recovery:** ran the one failed suite alone (236 of 236), and left the rest to the full CI run. **Prevention:** none proposed; the
   machine ran other sessions too.
6. **Four commands were refused by hooks** (a commit in a repository that did not exist yet, a script piped into `bash`, a background
   poll, a mention of a banned git command). **Recovery:** split or reworded each. **Prevention:** already enforced by the hooks.

## Related

- `knowledge-base/project/learnings/2026-09-14-i-tested-both-endpoints-and-left-the-wire-between-them-unpinned.md`
- `knowledge-base/project/learnings/2026-08-06-my-class-closing-invariant-closed-a-subset-and-my-battery-had-a-red-control.md`
