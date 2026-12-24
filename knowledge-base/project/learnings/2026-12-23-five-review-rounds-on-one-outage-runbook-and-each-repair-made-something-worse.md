---
title: "Five review rounds on one outage runbook: each new repair step made something worse"
date: 2026-12-23
category: engineering
module: knowledge-base/engineering/operations/runbooks/inngest-server.md
tags:
  - review
  - runbook
  - credentials
  - fix-round-cap
issue: 12158
pr: 14562
---

# Learning: five review rounds on one outage runbook, and each new repair step made something worse

## Problem

PR #14562 moves one read-only token from a repository secret to a store that only `main` can read. The workflow, Terraform
and relay code drew no blocking finding in any round. Most of them were about runbook text (the rest were about test guards), in five rounds: the 14-seat panel, two targeted
rounds, and two escalated panels of 13 seats, with two single verification seats.

The P2 findings had one shape. A failure text led to a repair that destroys something which still worked:

- Every `names list exit <N>` read as "the token is dead", so a Doppler outage led to a rotation of a live token.
- The correction sent a `names-read` fault to the same case list, although the step before it had just used the same token.
- `write_token_stale` started with "replace the token". A Doppler fault prints that verdict too.
- The corrected order put the relay script first. That script cannot find the repository since its folder was archived, so the
  order still ended in a replace.
- "Revoke the old slug" after a rotation. The rotation has already revoked it, so the only slug left is the new one.
- A stop before a host replace was written at one of the routes to that replace, and the others did not mention it.

## Root cause

The delivery of the token changed, and with it the meaning of every failure text. Each fix corrected the sentence that a
reviewer had quoted. Nobody listed all messages that can appear, what each one proves, and which repair it allows.

The second cause: corrections were added below the old text and not put in its place. Callers kept pointing at the old
version.

## Solution

- One text for each procedure. Callers only point to it.
- The destructive repair (rotate, replace, revoke) needs positive proof that the thing is broken. Without the proof, the
  repair is the harmless one: dispatch again, wait, or copy again.
- A stop is written at every route that reaches the dangerous step. The routes are found by a search for the command, not from
  memory.
- A repair that names a script says how that script starts today. For an archived script, check the path it computes.

## Key Insight

For a runbook that ends in a destructive step, write the table before the prose: each message, what it proves, and what it
does not prove. A row that proves nothing about the credential must never lead to a rotation. The first three defects above
are one missing row in that table.

## Session Errors

1. **The desktop session ended four times during the work, and I first blamed a process limit.** Recovery: the journal showed
   that the fork errors came after the shutdown had started; the cause was a privileged container of
   `cloud-init-inngest-provision-unit.test.sh` that takes over the host's console, started in another worktree.
   **Prevention:** order the log lines by time before naming a cause, and keep `PU_TIERB=0` for local runs of that suite.
2. **Logs and helper scripts in `/tmp` were lost with each reboot.** Recovery: rebuilt from the session transcript.
   **Prevention:** keep run logs, briefs and scripts in the run folder under `.soleur/runs/`.
3. **Suites that hit a time limit under load looked like failures.** Recovery: run again in the background with a limit of 25
   minutes, four at a time. **Prevention:** rc 124 with no failed line is "no verdict", neither red nor green.
4. **The coverage trailer of the main panel was never emitted.** The fix-round attestations were there, so the gap showed only
   when the evidence comment was due. Recovery: emitted after the last round. **Prevention:** `emit-review-trailer.sh` runs when
   the main panel returns, before the first fix commit.
5. **The first guard canary went to an agent type that the guard does not cover.** Recovery: repeated with a review seat.
   **Prevention:** the canary is always a `soleur:engineering:review:*` seat.
6. **The infra lint, run without file arguments, reported ten old hits from the whole repository.** Recovery: run it on the
   changed files. **Prevention:** pass the changed paths.

## Related

- `knowledge-base/project/learnings/2026-11-27-a-procedure-written-for-a-future-pr-drew-every-review-finding.md`
- `knowledge-base/project/learnings/2026-12-13-each-prose-fix-set-a-new-bound-and-the-next-round-graded-its-edge.md`
