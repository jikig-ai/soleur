---
title: "A merge condition of a held PR had a fix that could not merge"
date: 2026-12-31
category: workflow-issues
module: factory-orchestrator-infra
tags: [terraform, staged-apply, merge-hold, runbook, plan, review, fail-arm]
related_issues: [14503]
related_prs: [15061, 15026, 14742]
---

# Learning: A merge condition of a held PR had a fix that could not merge

## Problem

PR #15061 commits the `access` stage of the factory runner. `runner-apply.sh` reads the stage only from `origin/main`, and it
refuses the set `none` once `access` is there. So the PR is held until Apply 0 has run. The plan had four merge conditions, and
the PASS side of each was right. The review found that the FAIL side of three rules did not work:

1. **Capacity.** "If `cx23` has no capacity, change the type in this PR." Two things made that impossible: this PR cannot merge
   before Apply 0, and a capacity FAIL stops Apply 0. Also, the preflight reads the pair from `origin/main`, so it could never probe
   the new pair. The runbook had said the same since it was written.
2. **Recovery.** "If a Worker change merges in the window, restore the old stage by PR." That is right only while no A1 apply has
   started. After a partial apply, the restore plans deletes that the guards refuse.
3. **Heartbeat.** The first wording of the new condition asked for no `absent-live` line in a CI log. A run that could not reach the
   provider prints no such line either.

The first fix of item 2 then said "no result file holds the `started` line". The file is on a tmpfs, so a killed run and a logout
look the same as "never started".

## Solution

- Capacity: a separate tfvars PR from `main`, which can merge and which the preflight can probe.
- Recovery: only before the apply has started. Each go is recorded on the tracking issue first, and a missing file proves nothing.
- Heartbeat: require the positive line `SOLEUR_HEARTBEAT_RECONCILE_OK surface=heartbeats`.

## Key Insight

For a PR that is held, walk the FAIL side of every merge condition to its end. Name the branch the fix lands on, check that this
branch can merge in that state, and check that the tool can see the fix from where it reads. A fix that lives in the held PR is a
deadlock when the hold waits for the same condition.

The rule about absence is not new. It is the third record in a week (see the two files below), and it came back inside a fix that was
written to close a state gap. Search for "no line", "no file" and "not listed" in each new condition before the commit.

## Session Errors

1. **The comment in the prepared patch named the tfvars file and failed one row of `pr-plan-inert-tfvars.test.sh`** (forwarded from
   planning). Recovery: a corrected patch. **Prevention:** run the suites that scan a file's text, not only the tests of its values,
   before a patch is called ready.
2. **`runner-scripts.test.sh` was cut off by a time limit** (forwarded from planning). Recovery: a full run later, 535 passed.
   **Prevention:** record a cut-off run as "not run", as the plan did; the full run is owed before review ends.
3. **The capacity fix could not merge or be probed.** Recovery: ruling R2. **Prevention:** the planning rule under Routing.
4. **The recovery step ignored a partial or killed apply.** Recovery: ruling R4 and fix round 1. **Prevention:** walk each recovery
   step through not started, running, killed, partial and done.
5. **The ruled heartbeat check would have passed an unreachable provider.** Recovery: the script was read before the text was
   written, and the positive line is required. **Prevention:** read what the tool prints on "could not check" before a ruling's wording
   goes into a file.
6. **A fix read a missing result file as "not started".** Four of five seats reported it. Recovery: a missing file proves nothing.
   **Prevention:** the search named under Key Insight.
7. **A CI job log came back empty**, because `gh api` holds back terminal escape codes. Recovery: `--allow-escape-sequences`, then
   strip them. **Prevention:** an empty log is "not read", never "no error".
8. **Hooks refused `git add` with `git commit`, `gh` in one call with a push, and `rm` with a glob.** Recovery: separate calls and
   exact names. **Prevention:** already enforced by the hooks.

## Routing

Proposed line for `plugins/soleur/skills/plan/references/plan-sharp-edges.md`, beside "A first-match list of cases":

> **For a PR that is held behind a step, walk the FAIL side of each merge condition.** Name the branch the fix lands on, check that it
> can merge while the hold is in place, and that the tool reads the fix from there. **Why:** #14503/PR #15061.

It is not applied here: AC1 of #15061 allows four files outside `knowledge-base/`. The token-rehearsal PR of #14503 already edits that
file for VFY-1, so it takes this line too.

## See also

- `knowledge-base/project/learnings/2026-12-26-a-first-match-repair-table-read-a-missing-line-as-nothing-happened.md`
- `knowledge-base/project/learnings/2026-12-30-a-clean-up-that-reads-absence-as-permission-needs-proof-that-it-looked.md`
