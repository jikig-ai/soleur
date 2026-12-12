---
title: "A health check that passes before login cannot replace the rehearsal that logs in"
date: 2026-12-08
category: workflow-issues
module: plan-review
tags: [plan-review, bastion, ssh, jump-holder, cto-ruling, operator-holds]
issue: 12867
pr: 13763
---

# Learning: a health check that passes before login cannot replace the rehearsal that logs in

## Problem

The J-b/J-c plan (move the CI SSH jump from web-1 to the bastion, with a stacked drain back) went to a seven-seat plan
review. The two panels pulled opposite ways:

- **Simplification (DHH, code-simplicity):** cut J-b1, the rehearsal PR. The flip fails closed, J-c reverses it in one
  merge, and J-b2's first push-apply plus the UF-d probe would prove the same thing.
- **Correctness (Kieran, architecture, spec-flow):** 36 gaps, including a P0 that J-b2's "during" read could pass
  while CI cannot log in.

Each panel was right about its own axis. The plan skill's "prefer delete when both panels fire" heuristic pointed
at cutting J-b1. That would have been wrong.

## Solution

1. **All the conflicts went to the CTO as one numbered batch** (R1-R9, then R10-R13 from the late architecture
   seat), with the counter-evidence attached to each item. They did not go back to the panels and were not decided by
   the planner.
2. **The decisive fact was one test row.** J-a's `bridge-run-bodies.test.sh` expects `jump_up attempt=1 reason=ok
   holder=bastion` printed next to `Permission denied (publickey)`. `reason=ok` proves the host key, not login.
   - Only J-b1's authenticated hop proves `soleur-jump` login and PermitOpen before CI depends on them.
   - The CTO reversed the delete (R1/R2).
3. **The simplification panel was still right about the machinery.** Two existing tests (`terraform-target-parity`'s
   bastion `-target` case and J-a's `bastion_private_ip` literal pin) and J-a's existing `--holder bastion` generator
   mode removed about 40% of J-b1's planned new surface:
   - per-target rehearsal aliases
   - a `served_key` field
   - an `arm=` field with its consumer sweep
   - a new J-c-state suite
4. **Wording the docs against the variable**, naming both admissible values, shrank J-c from roughly seven files to
   three. That made `gh pr update-branch` viable and removed a force-push keeper.

## Key Insight

When the simplification panel says "the later check proves the same thing", read what the later check actually
asserts. A check that passes before authentication cannot stand in for a rehearsal that authenticates. Settle it with
the test row that shows the check passing beside a refused login, not with the general "fails closed, revert is one
merge" argument. Cut the redundant machinery inside the rehearsal; keep the rehearsal.

## Session Errors

1. **The commit hook blocked staging a file that did not exist yet.** The heredoc and `git add` ran in one command.
   Recovery: create the file with Write, then commit. Prevention: one-off; the hook worked as designed.
2. **A grep of `~/.claude/projects/*/memory` was blocked by the hook.** Recovery: read J-a's session-state instead.
   Prevention: already hook-enforced (`hr-never-write-to-claude-code-memory-claude`).
3. **`lint-guard-contract.py` found 0 mutation-matrix rows.** The tables lacked the `**Mutation matrix.**` label.
   Recovery: added the labels. Prevention: already lint-enforced.
4. **`lint-encryption-posture.py` rejected a plan-path argument.** Recovery: none needed; the lint is non-blocking for
   plans. Prevention: one-off.
5. **Stale premise: the brief asked to plan J-a, which was already PR #13684.** Recovery: re-scoped to J-b/J-c.
   Prevention: covered by plan Phase 0.6 premise validation, which caught it.
6. **Plan v1 prescribed an F7 derivation without running it.** The commands returned 8 files, not "roughly thirteen".
   v1 also gated `workflow_call`-only workflows, which never have runs, cited a Sentry monitor that is a Better Stack
   heartbeat, and gave an unsourced 401-execution figure. Recovery: plan review caught all four; the plan now records
   the measured read. Prevention: `plan-sharp-edges.md` already says to run every literal command the plan prescribes;
   apply the catalogue before plan review, not after.
7. **v1 recorded an `Operator-authorizes:` hold for a post-merge dispatch on the PR whose merge it waits for.** That
   is circular. Recovery: the dispatch is bundled into the merge's typed go. Prevention: a bullet routed to
   `plugins/soleur/skills/ship/references/operator-holds.md` §1.
8. **v1 forgot that a committed `credentials_required` moves `BASELINE_DECLARED_PROBES`.** Recovery: bumped 111 → 112
   in this PR. Prevention: already in `plan-sharp-edges.md`.
9. **A closing message said "I'll send…" without sending.** The stop hook fired. Recovery: sent in the same turn.
   Prevention: already hook-enforced (`unkept-promise-hook.sh`).
10. **The J-log watcher's 30-minute cap expired before the first hourly `alive` line.** Recovery: replaced it with a
    background until-loop. Prevention: for a wait longer than 30 minutes, use a `run_in_background` until-loop, not
    Monitor.

## Tags

category: workflow-issues
module: plan-review
