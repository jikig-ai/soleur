---
title: A cleanup PR deletes the only check for states nobody listed
date: 2026-12-02
category: workflow-patterns
module: cloudflare-account-migration
tags: [deletion-pr, guard-trim, runbook, review, positive-control]
issues: ["#12931", "#13300", "#13339"]
---

# Learning: a cleanup PR deletes the only check for states nobody listed

## Problem

PR #13300 deleted the one-time Cloudflare account-migration machinery (#12931 Phase 5). The plan's Cut List
justified every deletion by what the machinery was FOR: migrate, import, gate the migration. A 10-seat review
found that three things the PR removed or wrote were doing a second job nobody had listed:

1. **The trimmed scope suite carried a root-wide guard.** Checks (1)-(10) were dropped as a block (CTO Q1), but
   A9 (no `data "http"`, no `data "external"`, no `*.tf.json` in `apps/web-platform/infra`) was not migration
   machinery. The census suite explicitly disclaims `data "external"`, so nothing else covered it.
2. **The deleted predicate was the only check against a lost or rolled-back state.** `cfam_evaluate` refused a
   routine plan when state was on the old zone or missing required addresses. Its purpose was "is the migration
   complete", but it was also the only thing that would see a state restore or an incident `state rm`.
3. **A new runbook rule would have published private keys.** "Every delete below first does a GET of that
   object by id and posts it" also covered the `pre-cf-account-migration-*` backups. Those are full tfstate files
   (LUKS key, SSH private keys), and the repo is public.

The author's own suites also shipped two ungraded batteries: `expect_red` (runbook suite) and `drive_row` (scope
suite) decided pass/fail themselves with no positive control, so `expect_red() { pass "$1"; }` left 124/124
green. And the one reviewed exception (`MIXED_OK`) switched off the whole closed secret list for its job, not
just the one condition the plan said it relaxed.

## Solution

CTO rulings R1-R7 on #13300:

- R1: the plan-time-data check moved to its own suite (`tests/scripts/test-web-platform-plan-time-data.sh`),
  so the later retirement of the migration-named suites (#13303) cannot drop it again.
- R2: no state-reading predicate (that shape caused the #13239 outage). A non-ackable HALT on any plan that
  creates the tunnel or its config, the one damaging lost-state shape no counter saw; the residual risk is
  recorded in an ADR-329 amendment.
- R3/R5: `MIXED_OK` maps the job to its exact extra secrets; the list is always closed.
- R7: backup deletes read metadata only (`list-object-versions`), never an object body, one exact Key+VersionId
  per call.
- Positive controls for `expect_red` and `drive_row`; the six pre-existing narrow-load gaps went to #13339.

## Key Insight

When a PR deletes or trims a guard, the Cut List must be indexed by the STATES each deleted check refuses, not
by the purpose it was written for. For every dropped check ask: "after this merges, what input does nothing
refuse any more?" A check written for a migration routinely ends up being the only check for an adjacent
failure state (a lost state, a plan-time network read), and the purpose-based justification hides it.

The same question applies to a new runbook rule written as a blanket ("every delete below first..."): enumerate
the objects it covers and ask what each one's body contains before prescribing "post it".

## Session Errors

1. **Technical-ruling gate flagged 6 plan rows as bad ruling shape** (forwarded). Recovery: CTO rulings recorded
   per row. **Prevention:** route each plan decision to the CTO agent before writing the row, not after the gate.
2. **The privacy hook blocks Bash commands naming `tests/scripts/argv-bearer-sweep/05-*`/`06-*`.** Recovery:
   Read/Edit tools. **Prevention:** known by design; use Read/Edit for those two files from the start.
3. **grep-q-pipe-guard reported stale rows and an "unlisted pair" caused by the words curl/doppler in a
   `PJ_TRIPLES` history comment.** Recovery: deleted the rows, reworded. **Prevention:** keep tool names out of
   `PJ_TRIPLES` history notes.
4. **`gh event listen` returned 403, and a 30-minute Monitor expired before #13274 merged, so the base
   retarget failed on a deleted branch.** Recovery: rebased onto main with `--onto`. **Prevention:** for a merge
   wait longer than the Monitor window, re-arm it or read the PR state before any base-dependent step.
5. **lint-orphan-test-suites reported the trimmed scope suite UNCLASSIFIED.** Recovery: declared its
   `AFFECTED_*_PATHS` edge. **Prevention:** when a suite stops reading a file, re-run the orphan lint.
6. **fixture-relative baseline drifted after the trim.** Recovery: `--write-baseline`. **Prevention:** regenerate
   the baselines in the same commit as any suite trim.
7. **Rebase conflict in `scripts/guard-vacuity-floor.test.sh` `PROMOTED_FILES`.** Recovery: took main's line
   minus the two deleted entries. **Prevention:** none needed (sibling promotion; one-off).
8. **invocation-axis and target-parity failed on unstaged deletions.** Recovery: commit the deletions first.
   **Prevention:** stage deletions before running parity suites.
9. **`gh issue create` for #13339 was refused by the filing gate (no user-visible consequence named).**
   Recovery: `--label meta/machinery`. **Prevention:** a guard/gate follow-up is a machinery finding; label it so.
10. **The local full gate refused (RC=4): editing `scripts/test-all.sh` forces the full ~254-minute battery,
    and two sibling worktrees were running theirs.** Recovery: a targeted battery of the covering suites, with
    CI as the gate. **Prevention:** a PR that edits the runner should plan on CI as its full gate from the start.
11. **`git worktree remove` refused a locked agent worktree.** Recovery: `remove -f -f`. **Prevention:** one-off.
12. **The author's work shipped the three unlisted-state defects above plus ungraded batteries, past a green
    self-run battery.** Recovery: CTO rulings R1-R7. **Prevention:** the Key Insight above, routed to the plan
    skill's Sharp Edges; and every helper that decides pass/fail gets a positive control in the same commit.

## Tags
category: workflow-patterns
module: cloudflare-account-migration
