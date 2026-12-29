---
title: "My probe took a missing field for a hidden one"
date: 2026-12-29
category: test-failures
module: credential-broker
issue: 14892
tags:
  - probe-design
  - vacuous-pass
  - positive-control
  - review-process
---

# Learning: my probe took a missing field for a hidden one

## Problem

`graphql-reach.mjs` asks GitHub what a repository-limited token can read of a private repository. The good answer is "nothing".
The first version called a private thing hidden when its value was not there. A field that is missing from the answer and a target
that does not exist give "not there" too, so both passed. (A redirect and a wrong field name in the query were `inconclusive` from
the start.) The first run on GitHub was therefore spent without deciding the gate, and a second one was needed.

## Solution

- Accept only an explicit answer: `null`, an empty list, or an error that says no. A missing field is `inconclusive`, with its own exit code.
- Give each hidden target a twin run: `--confirm` asks the same questions as someone who may see the targets, and passes only if each one is visible.
- Ask for two things that must be readable first. If one is not, nothing after it counts.
- Name the things that the probe never asked, as `not-measured`, in the output and in the decision record.

The same rule had to be applied to each kind of check: the hidden targets first, then the command queries, then the `node` queries and
the commit statuses. Each review round found the next place, because I fixed the place that was named and did not list the others.

## Key Insight

When the good answer of a check is "nothing", every fault of the check looks like success. Before the first real run, feed it an
empty object, an unknown error, and a target that does not exist. None of them may pass, except the last one, and for that one
only a run by someone who can see the target helps.

## Session Errors

1. **The first run on GitHub was started before a review had read the script.** Recovery: a second run after the review. **Prevention:** let one
   reviewer read a probe that costs an outside run, or a throwaway target, before it is sent.
2. **`secret-scan.yml` holds its path list twice, and I changed one.** Recovery: the second list, and a test row for both steps.
   **Prevention:** search for the old value of a list after changing it, not for the new one.
3. **I copied a reviewer's sentence with a wrong number into ADR-325** ("three kinds" were not measured; the section lists six).
   Recovery: corrected after six of twelve reviewers saw it. **Prevention:** count what a proposed sentence counts before using it.
4. **The pre-merge checks were started before this file existed, so they had to start again.** Recovery: restarted on the last commit.
   **Prevention:** write the learning when the last review round starts, not after it.

## Related

- `knowledge-base/project/learnings/2026-08-04-my-probe-passed-against-the-outage-it-was-built-to-detect.md`
- `knowledge-base/project/learnings/2026-12-27-a-watcher-that-counts-must-show-what-it-read-and-that-it-could-read-it.md`

## Tags

category: test-failures
module: credential-broker
