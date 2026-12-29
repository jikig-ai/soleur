---
title: "GitHub's tarball 302 says nothing about the SHA"
date: 2026-12-23
category: integration-issues
module: fr-s2-probe
tags: [github-api, codeload, probe, test-stubs, credential-safety]
related_issues: [14599, 13946, 11637]
related_prs: [14600, 14350]
---

# Learning: GitHub's tarball 302 says nothing about the SHA

## Problem

The FR-S2 public-pair probe asks whether a token scoped to the parent repository can read a commit that exists only in a fork, through the parent's path, and compares that with an anonymous read. It says nothing about private forks. Its codeload shape read a 302 from `GET /repos/<repo>/tarball/<sha>` as "the token can read this commit". Run 51358576317 then failed two negative controls: a SHA that does not exist and a SHA from an unrelated repository both answered 302. The whole codeload shape was `inconclusive`.

GitHub answers that endpoint with a redirect without checking the object. The answer about the commit comes from `codeload.github.com`.

## Solution

`http_attempt` in `scripts/fr-s2-probe.sh` now follows the token request's 302 once and classifies codeload's answer:

- 200 with gzip magic `1f8b` is success, 404 is deny, everything else is inconclusive.
- The follow carries no credential. The Location must be the exact codeload path of the leg's own repository and SHA; any other value is refused and nothing is requested.
- The Location can carry a grant in its query. It reaches curl on stdin only and is never printed; the output says `follow=<word> grant=<none|present>`.
- When the Location carries no grant, the followed answer is an anonymous answer. Two anonymous answers that disagree are therefore `inconclusive`, not `token_delta`.

## Key Insight

A redirect is an answer about routing, not about the resource. When a probe classifies a vendor status, each class needs a control that would give a different status if the class meant what the probe assumes. Here the nonexistent-SHA control did that job: the probe reported `inconclusive` instead of a false finding, the read lines of the failed controls showed the 302, and one measurement of codeload's own answer confirmed the cause. That measurement used a user token and anonymous requests; the Location an App installation token receives was not measured before the merge.

Related: `knowledge-base/project/learnings/2026-10-06-a-permission-table-is-not-the-endpoint-and-the-first-real-run-found-it.md`.

The second insight is about the test. A curl stub that ignores options it does not know turns every credential path it does not model into a pass. The first review found that a token on `--oauth2-bearer`, or a Location in a `Referer`, left the suite green. Making the stub fail closed closed most of these. It still could not judge header values or a second URL, so the one line that sends the followed Location is also pinned whole. That pin is what caught a token placed in the User-Agent.

## Session Errors

1. **The 302 was assumed to depend on the SHA.** Recovery: this fix. Prevention: already covered by the plan skill's sharp edges ("a plan claim about a vendored service's behavior is a claim to measure", "before a plan asserts which status code a vendor returns"). The control matrix caught it.
2. **CI's `lint-bot-statuses` read `grep -r` over a temp directory as a repository-wide corpus walk.** Recovery: the line was removed. Prevention: name the files in a test's grep instead of using `-r`; the lint already enforces this.
3. **A new test block turned two ratchet suites red** (`fixture-relative-assert`, `grep-q-pipe-guard`), because stub functions inside a `bash -c` string wrote to `$STATE_DIR`. Recovery: the rows now drive the real request functions through the suite's existing curl stub. Prevention: extend the existing stub before adding a second, inner one; the ratchets already enforce the rest.
4. **A mutation helper failed on a missing `plugins/soleur/test/lib/`.** Recovery: the helper copies it. Prevention: one-off.
5. **Session restarts killed foreground suites, review seats and the affected gate.** Recovery: seats were resumed by message; suites ran detached in a copy with an exit-code file. Prevention: run any suite longer than a few minutes that way from the start.
6. **The affected gate reached its 2400 s budget with 118 of 323 suites done.** Recovery: a full CI run on the final head is the gate instead (`battery-owed.sh` accepts it). Prevention: on a host already loaded by another session, dispatch the full CI run at once instead of waiting for the local budget to expire.
7. **`scratch-residue` failed in that gate because its `sh-ship-unpushed` leaf timed out.** Recovery: the leaf suite passes alone (279 of 279). Prevention: rerun a leaf that ends with 124 alone before reading it as a regression.
8. **Seven review messages sent in one batch with a shell call were all refused**, because the permission check could not confirm the batch. Recovery: they were sent again one at a time. Prevention: send agent messages in calls of their own.
9. **Hooks refused four commands** (a self-matching `ps` pipeline, a nested shell holding its script in a variable, and two that ran before a push or a commit was settled). Recovery: rewritten in the form each hook names. Prevention: already hook-enforced.
10. **Two sentences written with the T5 amendment said too much.** Recovery: a dated correction in `decision-challenges.md`. Prevention: for each "only" or "still" in a ruling, name the input that would falsify it and run it.

## Tags

category: integration-issues
module: fr-s2-probe
