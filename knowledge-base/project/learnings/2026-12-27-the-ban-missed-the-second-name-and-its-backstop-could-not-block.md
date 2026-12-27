---
title: "The ban missed the retired token's second name, and the suite that covered it could not block a merge"
date: 2026-12-27
category: workflow-patterns
module: infra-guards
tags: [guard, retirement, required-check, advisory-job, ci, terraform, review, sources]
related_issues: [12158, 12229, 12738, 10390]
related_prs: [14793, 14722, 14706]
---

# Learning: the ban missed the second name, and its backstop could not block a merge

## Problem

PR #14793 cleans up after the Inngest arm token was destroyed. One part ends the exemption in the `A12-arm-token` check, so that no workflow
can target the token again. The token had two Terraform addresses with two names: the GitHub secret (`DOPPLER_TOKEN_INNGEST_ARM`) and the
Doppler service token (`INNGEST_ARM_WRITE`). The check knew only the first one.

The gap was seen before the code was written, and accepted: the preflight suite refuses the declaration of the second name. That is true, but
the suite runs in `deploy-script-tests`, which is not a required check. A red run there does not stop a merge. The scope suite that holds the
check is behind the required `test` check.

## Solution

- `A12-arm-token` refuses both names at both places where it tests a line, through one helper. Each name has its own mutant row, and the
  assertion floor counts both.
- The OK message says only what the check reads. The forms it cannot see are listed in the suite header.

## Key Insight

- **"Another suite covers it" is two claims.** The suite refuses the case, and its job can stop a merge. Check the second one on its own: read
  the ruleset or `gh pr checks <PR> --required`, not the workflow file.
- **Count the names before you write the ban.** A retired credential has a name in each system that holds it: resource address, secret name,
  provider-side name. List them, write one mutant for each name that the ban must catch, and state the ones it does not catch.
- **A correction needs a source like any other claim.** The PR corrected a sentence in an older learning with two figures from a handoff
  message. A reviewer could not check them. The text now says where they come from and what is only probable.

## Session Errors

1. **An accepted gap rested on a suite that cannot block a merge.** Recovery: the CTO agent amended the ruling after the panel; second name
   and row added. **Prevention:** when a ruling or plan names another suite as cover, write down its CI job and whether that job is required.
2. **A correction in a learning gave two figures without a source.** Recovery: the source and the host journal's suspend times were added.
   **Prevention:** name the source in the same sentence as the figure.
3. **Two review findings described a state that live reads refute** (the date of the destroy run and the state of #12229). Recovery: run
   52041368175 and the issue were read again; no change. **Prevention:** settle a finding about a live state with a live read before editing.
4. **The seat-guard preflight printed INACTIVE because `--loaded-root` was missing.** Recovery: run again with the flag; active, and the
   canary was denied. **Prevention:** copy the call with its arguments from the review skill.
5. **`seat-liveness.sh sweep` printed `status=crash` for seats that had all reported.** Recovery: the reports were counted by hand.
   **Prevention:** check how the seats were registered first; a `crash` for every seat at once points there, not to lost seats.
6. **Four T18 rows of `sweep-followthroughs.test.sh` fail in a scratch clone, with and without the edits.** Recovery: 382 of 382 pass in the
   worktree. **Prevention:** run that suite in the worktree, and compare with an unedited copy before blaming a diff.
7. **Local suites ran on a host that other sessions already loaded.** The operator asked to use CI instead. Recovery: local runs stopped.
   **Prevention:** read the load before starting a suite; above the core count, leave it to CI and say which suites that covers.
8. **Hooks refused four calls:** a PR comment in the same call as an unpushed commit, a full-command-line process search, the same search
   named in a heredoc, and the removal of two scratch clones. Recovery: push first, use `list_runs`, use the Write tool, leave the clones.
   **Prevention:** none needed; the hooks did their job.

## Proposal, not applied

`pr14793-c1`, for the plan skill's sharp edges: "When a gap is accepted because another suite covers it, name that suite's CI job and state
whether it is a required check." It is not in PR #14793, because the merge ruling limits what that PR may contain.

## Tags

category: workflow-patterns
module: infra-guards
