---
title: "The lookup I added to a runbook listed ten events and said 24 hours"
date: "2026-12-25"
category: integration-issues
module: knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md
problem_type: documentation_gap
component: documentation
symptoms:
  - "Four Sentry events queries in the broker runbook answered HTTP 410"
  - "A new command that promised the events of the last 24 hours returned ten, with more pages waiting"
  - "A guard whose header said no workflow may name an environment let API calls and merge keys through"
root_cause: missing_validation
resolution_type: documentation_update
severity: medium
tags: [sentry, runbook, pagination, guard-reach, review-fix-rounds]
issue: 13946
pr: 14682
synced_to: ["soleur:review"]
---

# Learning: The lookup I added to a runbook listed ten events and said 24 hours

## Problem

PR #14682 retired the FR-S2 probe and tidied the runbook that sends an on-call reader from a refused repository to its Sentry event.
Three of its texts promised more than the mechanism behind them did:

1. The runbook's organization `/events/` queries had no `dataset=`, so Sentry answered 410. #14247 had fixed that class in code and
   pinned it with a test, but the test does not read runbooks, and five copyable queries stayed broken for a week.
2. A review fix added a command for "the issue's events of the last 24 hours". It had been run against live Sentry and it worked. It
   returned ten events. Sentry pages `issues/<id>/events/?full=true` at ten and ignores `per_page` and `limit`; the `Link` header said
   `rel="next"; results="true"`.
3. The TR4 test said no workflow may name `fr-s2-probe`, and judged job bindings only. Its floor of 21 files stood in for "read them all"
   next to 127 real files.

## Solution

1. `dataset=errors` in all five queries, and the rule in `followthrough-convention.md`.
2. The command takes `start=` and `end=` a minute around the refusal, so the page limit cannot hide the event. Checked by picking an
   event that was not the newest and finding it in the window.
3. Any mention of the name is a finding, ignoring case, and the live test compares the files it read with the full directory listing.

## Key Insight

A command that runs is not a command that returns everything it says it returns. Before writing "lists the events of X", read the paging
answer (`Link`, `next`, `has_more`) on an object with more rows than one page. When the page size is fixed, narrow the question instead of
paging.

The same shape holds for a fixed defect class: ask which copies the pinning test does not read. Code had a guard, prose with copyable
commands had none.

## Session Errors

1. **The first mutation battery was void.** Every mutant went red, and so did the unmutated control, because the sandbox has no
   `node_modules`. Recovery: linked them and ran it again; control green, nine mutants red. **Prevention:** `work-scratch-sandboxes.md`
   already says to pass `--link-node-modules` for bun and vitest batteries. The control row is what showed it.
2. **A query was called working after a run on a small sample.** Recovery: two seats asked about paging, and the `Link` header settled it.
   **Prevention:** the bullet added to the review reference.
3. **The local affected gate ended red without a defect of this PR.** `adhoc-npm-install-pin-table` read the temporary copy of a mutation
   suite, and two tests hit their time limit under load. Recovery: the three files pass alone (50 tests). **Prevention:** #14699.
4. **The gate's time budget ran out again** (172 of 479 suites) and left a mutation copy in the worktree. Recovery: inspected and
   removed the copy; CI runs the full battery at ready. **Prevention:** #14699 covers the leftover.
5. **A commit was refused because the same call exported `CLAUDE_PLUGIN_ROOT` before `git add`.** Recovery: stage in one call, commit in the
   next. **Prevention:** hook-enforced; the message names the repair.
6. **A `cd` into the seat folder moved the shell and made parallel reads fail.** Recovery: went back to the worktree root.
   **Prevention:** use a subshell or absolute paths. One-off.
7. **A review seat reported two test rows as missing that exist.** Recovery: checked the file before acting on the finding.
   **Prevention:** already a rule: a seat's claim is run before it is applied.
8. **`pgrep` with the full-command-line flag, and an issue without a consequence label, were each refused once.** Recovery: used
   `ps`, and the label `meta/machinery`. **Prevention:** hook-enforced.
9. **A heading without a blank line reached the lint step.** Recovery: fixed before the commit. One-off. **Prevention:** the lint caught it.
10. **The plan quoted byte and test counts of an earlier commit.** Recovery: measured again at the named commit. **Prevention:** already a
    rule: a measured number names the tree it was measured on.

## Related

- `knowledge-base/project/learnings/2026-12-18-sentry-dataset-migration-constraint-first-scanner-scope.md`
- `knowledge-base/project/learnings/2026-10-29-sentry-events-sort-optional-pin-it-for-coverage-arguments.md`

## Tags

category: integration-issues
module: credential-broker-alerts runbook
