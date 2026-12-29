---
title: A repo-wide count went red on a PR that never ran its suite
date: 2026-12-28
category: workflow-issues
module: infra/ci
tags: [repo-global-ratchet, path-filter, infra-validation, inherited-cause, bastion]
issue: 14901
pr: 14907
---

# Learning: a repo-wide count went red on a PR that never ran its suite

## Problem

Infra Validation went red on `main` right after #14800 merged (run 52380274205). `web-hosts-generic.test.sh`
counts copies of web-1's private address across the repo, and read 294 against a ceiling of 292.

#14800 was not the cause. #14832 had added three copies in `apps/web-platform/test/s5-netns-egress-spike/`,
taking the count from 291 to 294. Infra Validation's `paths:` filter does not list that folder, so the workflow
ran neither on #14832's head nor on its merge commit. #14800 was the next merge to touch the infra folder, so it
was the first to show the red.

## Solution

PR #14907 removes two of the three copies and leaves the ceiling alone. The deny-list row uses web-3's address
(#12910); the probe names web-1's address once in a constant, because it has to dial the real host.

The workflow does not run on #14907 either, or on its merge. The evidence is the suite run locally, red before
and green after. The CI gap is tracked in #6480, the local test-selection gap in #13898.

## Key Insight

When a path-filtered suite measures the whole repo, the run that turns red names the next PR that touched the
filtered paths, not the PR that broke the count. Find the cause by measuring the count at each merge, and ask
whether the workflow ran on the suspect commit before explaining why it did not block:
`gh api "repos/<owner>/<repo>/actions/runs?head_sha=<full sha>"`.

Related: [every new kind of construct I added entered a census I never ran](2026-12-10-every-new-kind-of-construct-i-added-entered-a-census-i-never-ran.md).

## Session Errors

1. **Wrong reason copied into the PR body.** #14901 says the merge was possible because the check is not
   required; I repeated it. The check never ran. Recovery: listed the workflow runs per commit and corrected the
   PR body. **Prevention:** list the runs for the commit before writing why a check did not block.
2. **Wrong tracker named.** I cited #14449 for the CI gap from its title; its scope note excludes workflow paths.
   Recovery: read both issues and cited #6480. **Prevention:** read an issue's scope before citing it as a tracker.
3. **Rehearsal dispatched without its window.** I offered the git-data rung-2 dispatch without saying it needs a
   keyward `rehearsal` window; run 52169775607 failed with `class=no_window` and was torn down.
   **Prevention:** read "The first window" in the `git-data-rung2-rehearsal.md` runbook before offering the command.
4. **Merge effects understated.** I first described the #14800 merge without its web deploy and infrastructure
   apply. Recovery: corrected before the owner approved. **Prevention:** read `on.push.paths` of the release and
   apply workflows against the diff before describing a merge.
5. **Release reported as deployed too early.** "Web Platform Release" runs twice per merge: the push run only
   builds the version, and the `workflow_run` run after CI deploys. I read the first as the deploy.
   **Prevention:** wait for the `workflow_run` run, then check the version production serves.
6. **First push made before the secret scan.** The later scan was clean. **Prevention:** run
   `prepush-secret-scan.sh` in the same step as every push, the first included.
7. **Two commands hit their time limit.** `tsc --noEmit` and the affected-test preview ran past 280 s under a load
   average near 50. **Prevention:** start them in the background, alone, on a loaded machine.
8. **Calls refused by hooks.** A background poll, and one call that pushed and posted the review evidence
   together. **Prevention:** use Monitor for waiting, and push in its own call before the evidence comment.
9. **#14800 dropped from the merge queue once** on a network error in `blog-link-validation`. One-off; it merged
   when queued again. **Prevention:** none needed beyond reading the failed job before queueing again.

## Tags

category: workflow-issues
module: infra/ci
