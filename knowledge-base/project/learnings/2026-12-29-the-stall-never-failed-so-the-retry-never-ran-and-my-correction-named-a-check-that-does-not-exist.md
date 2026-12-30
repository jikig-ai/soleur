---
title: "A stalled fetch never fails, so the retry around it never runs; and a correction can name a check that does not exist"
date: 2026-12-29
category: integration-issues
module: .github/workflows, scripts/probe-merge-group-coverage.sh
issue: 14911
pr: 14920
tags: [github-actions, checkout, merge-queue, git, timeout, retry, review, postmerge]
---

# Learning: a stalled checkout fetch, and a wrong correction (`#14911`)

## Problem

A `git fetch` inside `actions/checkout` sometimes stopped receiving data. The job ran to its time limit, the required check
went red, and the merge queue removed a green PR. The action makes three attempts when a fetch fails. A stall is not a
failure, so the second attempt never started.

## Solution

Set `GIT_HTTP_LOW_SPEED_LIMIT: "1000"` and `GIT_HTTP_LOW_SPEED_TIME: "60"` as workflow-level `env:`. git then ends a fetch that
receives under 1000 bytes/s for 60 s, and the action's own retry starts. No new step and no new retry code.

Limits that were measured or read from source:

- A stalled TLS handshake is not covered. It ends only at curl's 300 s.
- The variables also reach `git fetch` in `run:` steps. Nothing retries those. Some steps tolerate the failure,
  others still fail the job.
- Some workflows are not covered. The ADR-270 addendum of 2026-12-29 names them, and `#14929` tracks them.

## Key Insight

1. Before you add a retry, ask whether the failure mode ever returns an error. If it can hang, the missing part is the bound,
   and an existing retry may be enough.
2. A sentence that says "skill X checks this after the merge" is a claim about code. The first review fix wrote that
   `soleur:postmerge` checks the first 20 runs. No built-in phase does that, and a plan's own steps run only in Phase 5.85.
   `plan-agent-steps.sh --list` printed `none` for this plan.
3. A correction needs the same check as the sentence it replaces. The same fix wrote "This is not #12030" into an ADR whose
   own #12030 addendum records a checkout hang. Read the record that you name before you write what it says.

## Session Errors

1. **The planner told the CTO that two Terraform plans run on every PR; they run only when their own files change.** Recovery: corrected and ruled again. **Prevention:** read the workflow's `paths:` and `if:` before a ruling depends on when it runs.
2. **The planner's working directory moved to another worktree.** Recovery: nothing was written there. **Prevention:** start each shell call with a literal `cd` to the worktree.
3. **The planner skipped the discovery agents, the advisor consult and the full deepen-plan fan-out.** Recovery: stated in the session state; the full review panel ran. **Prevention:** state a skipped phase where the next phase reads it.
4. **CI's `lint-bot-statuses` went red on a quoted operator constraint in `session-state.md`.** Recovery: `lint-infra-ignore` markers with a reason. **Prevention:** run `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` before the push that adds `## Operator Constraints`.
5. **Eleven CI rows looked like failures and were cancelled runs.** Each PR-body edit starts a new run and cancels the old one. **Prevention:** read the job's `conclusion` before you call it a failure, and edit the PR body once per push.
6. **The first review fix added untrue sentences to the ADR.** Recovery: the fix round found them, and the second fix corrected them. The first version of this learning had the same fault. **Prevention:** Key Insight 2 and 3; the first is now a bullet in the plan skill's sharp edges.
7. **A stricter exemption rule broke two existing rows with small fixture trees.** Recovery: reverted to the narrower check. **Prevention:** run the whole suite before you keep a tightening that no finding needs.
8. **Test rows covered a LIMIT override but not a missing LIMIT at workflow level.** Recovery: row B3 now requires the full message, and the mutant is caught. **Prevention:** for a guard on N values at M levels, list the N x M cells and name the row for each.
9. **A hook refused the evidence comment because two trailer commits were not pushed.** Recovery: scan, push and post as three calls. **Prevention:** `emit-review-trailer.sh` creates commits, so scan and push come before the comment.
10. **`scripts/guard-vacuity-floor.test.sh` hit its time limit on the busy machine.** Recovery: reported as no result; CI runs it. **Prevention:** none needed, one-off.
11. **The seat sweep printed `status=crash` for seats that had reported.** The lead ran a bare sweep after their deadline. **Prevention:** sweep each returned seat with `--seat <id> --stop-class completed`.

## Tags

category: integration-issues
module: .github/workflows
