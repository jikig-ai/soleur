---
title: "#13199 P4 review: one cause found by three seats, and every restated literal needed a re-derivation"
date: 2026-12-14
category: workflow-issues
module: r2-state-move / r2-p4-fence / review
tags: [review, guard-design, runbook-drift, cli-change, census, parity-test, rollback-order]
issue: 13199
pr: 14137
---

# Learning: the P4 review's defects were restated facts, not wrong logic

## Problem

PR #14137 moves nine Terraform roots' state to the Soleur-account R2 bucket. A 12-seat panel, a 2-seat
fix round and a coverage consult found 0 P1 and 14 P2. Almost every P2 was a fact written in two places
whose copies had drifted, or could drift, with nothing comparing them:

1. **A CLI change broke callers outside the diff's attention.** `r2-state-move.sh` gained a required
   `--group`. Every P3 command in the runbook (an earlier phase's section of the same file) still omitted
   it, so a P3 rollback from the runbook would exit `reason=usage`.
2. **The plan restated script grammar and the copies diverged.** The plan's `verify` and `probe-cross`
   lines had the wrong arity (the runbook had the right one); the step-0 probe lacked a required flag.
3. **The fence census was a restated literal.** `CENSUS=(…)` in `r2-p4-fence.sh` copied the plan's P2
   census of workflows that `terraform init` a moved root. Nothing re-derived it from the tree, so a
   workflow merged before fence day would run unfenced. The re-derivation grep, once written, also found a
   file the plan's census had missed (`.github/actions/infra-credentials/action.yml`, description text).
4. **A parity test pooled its haystack.** The fence suite checked each fake-wrapper line against the
   union of every `say`/`die` format in the real wrapper, so a wording change at a site whose words appear
   in any other mode survived (three of four mutants). Scoped per mode through the call graph, all died.
5. **One rollback-order cause, three reports.** Data-integrity, architecture and user-impact each found
   that a post-merge rollback emptied the new bucket before the revert PR landed. It went to the CTO as one
   ruling (P4-28: revert first, delete after; end state "no copy-set key, native keys untouched", never
   `KeyCount=0`).

## Solution

- Grep every invocation of a script whose CLI you change, repo-wide, and check each against the usage
  arms: `git grep -n 'r2-state-move.sh'` across runbooks, plans and workflows, not only the files in the diff.
- In plans and runbooks, point at the script's usage text (`--help`) for argument grammar; quote a full
  command only where the owner types it, and pin those quotes with a parity row (the fence suite's FH3
  checks every `--help` form appears verbatim in the runbook section).
- Replace a restated set with a derivation plus a classification: the fence suite now runs the plan's
  census grep against the tree and requires every hit to be in CENSUS, GATE or a reasoned excluded class,
  with a positive control (a probe workflow reds by name). Step 0 re-runs the grep at the fence-start SHA.
- Scope a parity check to the producer that actually emits the line, never the union of all producers.
- Batch dissents that share a structural cause into one ruling spawn.

## Key Insight

When a review's findings are mostly "copy A disagrees with copy B", the defect class is the second copy.
For each literal a guard or a document restates (a key set, a workflow list, an argument grammar, an
output format), ask what derives it, and either derive it or add a row that compares the copies. Pooling
the comparison (all modes, all files) is a weaker form of the same mistake.

## Session Errors

1. **Context7 quota exhausted** (planning and the fix-round security seat). Recovery: WebFetch for the R2
   API; documented behaviour for doppler/gh marked unverified. **Prevention:** mark any tool-behaviour claim
   checked only from memory as "not verified" in the seat file, as the seat did.
2. **Pre-push hook blocked commands while a commit was unpushed.** Recovery: prepush scan, then push.
   **Prevention:** push immediately after each commit in review rounds (already the ship convention).
3. **Merge-hold hook matched the merge command text inside unrelated commands** (a heredoc comment).
   Recovery: run from a scratch script file. **Prevention:** keep command text that names the merge verb in
   scratch scripts; already documented hook behaviour.
4. **IaC write guard blocked a tasks.md write.** Recovery: routing-ack marker after terraform-architect
   review. **Prevention:** none needed; the guard worked as designed.
5. **`sleep` blocked.** Recovery: Monitor. **Prevention:** use Monitor or a notified background command for
   waits (hr-monitor-not-run-in-background-for-polling).
6. **`lint-encryption-posture.py` checks only the whole repo.** Recovery: ran it repo-wide.
   **Prevention:** none; noted for plan authors.
7. **The plan cited a branch-only commit SHA that a squash would orphan.** Recovery: citation removed.
   **Prevention:** cite PR numbers or merged SHAs only.
8. **`git stash list` inside a compound command was refused by the guardrail.** Recovery: re-ran alone.
   **Prevention:** never chain stash subcommands in worktrees.
9. **`gh issue create --body-file $VAR` refused** (the gate reads literal paths). Recovery: literal
   absolute paths under `.soleur/runs/`. **Prevention:** always pass a literal absolute `--body-file`.
10. **PR conflicted with main on compliance-posture.md.** Recovery: merged origin/main, kept both header
    comments. **Prevention:** run `git merge-tree` before spawning the panel (review Step 1 already says so).
11. **`cd` to the repo root moved the primary working directory out of the worktree.** Recovery: cd back.
    **Prevention:** never cd outside the worktree; use absolute paths.
12. **Required `--group` broke the runbook's P3 invocations** (problem 1). Recovery: added
    `--group privileged` to each. **Prevention:** grep every invocation repo-wide when a CLI changes.
13. **Plan restated script grammar with wrong arity** (problem 2). Recovery: copied the runbook's forms.
    **Prevention:** point at `--help`; pin owner-typed quotes with a parity row.
14. **Rollback deleted before the revert landed** (problem 5). Recovery: CTO P4-28. **Prevention:** in any
    rollback that empties a destination, order the revert before the delete and state who still points at it.
15. **Census was a restated literal** (problem 3). Recovery: re-derivation test plus a step-0 re-read.
    **Prevention:** derive or compare every restated set.
16. **Parity test pooled every mode's formats** (problem 4). Recovery: per-mode call-graph scoping.
    **Prevention:** scope parity to the emitting producer; mutate a shared-word site to prove it.
17. **Fix agents' mutation loops were auto-backgrounded and overlapped in one sandbox.** Recovery: restored
    the sandbox and re-ran mutants one batch at a time. **Prevention:** in a fix brief, require one sandbox
    per mutation batch and a foreground run under `timeout`.
18. **The harness backgrounded a timed suite run and the lead edited the script under test meanwhile.**
    Recovery: re-ran the suite after the edit. **Prevention:** never edit a file a running suite executes;
    wait for the notification first.
19. **`seat-liveness.sh sweep` reported `crash` for seats that returned.** Cause: the lead never recorded
    each seat's exit, so the deadline arm fired. **Prevention:** record each seat's completion when its
    notification arrives, before the sweep.

## Tags

category: workflow-issues
module: r2-state-move, r2-p4-fence, review
