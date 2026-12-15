---
title: "Each prose fix set a new bound, and the next escalated round graded its edge"
date: 2026-12-13
category: engineering
module: knowledge-base/engineering/operations/runbooks/betterstack-log-query.md
tags:
  - review
  - escalation
  - runbook
  - webhook-tls
  - fix-round-cap
issue: 13782
pr: 14086
---

# Learning: each prose fix set a new bound, and the next escalated round graded its edge

## Problem

PR #14086 (#13782 PR 2a) changes the web-1 webhook TLS health line to carry `peer_sessions` and
`self_sessions`. Most of its diff is runbook prose that tells a reader how to interpret those fields.
After the 11-seat panel and one fix round, every later fix was prose. Each fix landed after the
verification pass, so each one escalated to the full class panel. That made five escalated panels, of
11 seats each.

Rounds 3 to 5 had the same shape. A P2 asked for a missing bound. The fix stated a bound. The next
round graded the bound's edge:

- Round 3 added "two rows 5 to 15 minutes apart" to the two-row "parser or webhook is broken" rule. The
  window that rule relies on is the 16-minute journal read. At 15 minutes that leaves about 1 minute of
  slack, and one host stall consumes it. Round 4 raised this as a P2 from git-history, and as P3s from
  six other seats.
- Round 4 replaced the bound with "two consecutive rows" and added the 20000-line cap as a third cause.
  Round 5 found the new wording had no hard gap limit, that the run-list query had no upper date bound,
  and that "the per-connection lines are not shipped" was too strong, because stunnel's
  warning-level lines are shipped.

None of these could cause a false verdict. Each one only made the reader refuse a valid pair, or made
the baseline fail loudly.

## Solution

- State a time bound against a window with at least one timer period of slack, computed rather than
  asserted. Consecutive rows (5 minutes apart) leave about 10 minutes of slack in the 16-minute window.
  A 15-minute limit leaves about 1.
- When an escalated round returns only wording P3s on a runbook section that a stacked sibling PR
  rewrites anyway, carry them into that PR's tasks instead of fixing them here. Here they went to PR 2b
  (#14073) tasks 7.1 to 7.4. Fixing them here would have started a sixth panel for the same class of
  defect.
- Attest every escalated round when it closes, with its seat counts:
  `emit-review-trailer.sh --fix-round --since <base> --mode escalated --agents-ran <N> --agents-expected <M>`.
  `fix-round-cap.sh` counts only escalated attestations that carry seat counts; a bare `escalated`
  value on the `Reviewed-Fix-Round:` key never counts. The emitter's `Reviewed-Fix-Panel: escalated` line, written
  whenever at least one seat ran, is counted. Rounds 1 to 4 were never attested, so the cap later read `escalations=1` while five
  panels had run. Run the copy in the branch's own tree: the installed plugin root predated the cap
  script.

## Key Insight

A prose fix to a review finding is a new claim, and the next round grades it as one. If the fix states
a number at the edge of the mechanism, the next round will find that edge. Pick bounds with real margin,
and route wording-only residuals to the PR that owns the section. Otherwise the escalation loop never
converges. See also
`knowledge-base/project/learnings/2026-12-09-each-fix-round-closed-one-yaml-level-and-the-next-found-the-sibling.md`,
the same treadmill in a YAML guard.

## Session Errors

1. **An awk comment with an apostrophe closed the single-quoted awk program.** The suite went 27/61
   and shellcheck reported SC1011. Recovery: reworded the comment, and the suite returned to 61/61.
   **Prevention:** already covered. shellcheck SC1011 and the suite run before commit both caught it.
   Never use `'` inside a comment in a single-quoted awk, sed or jq program.
2. **A PreToolUse hook blocked a combined `gh pr view` + `git push` call** because the branch had
   unpushed commits. Recovery: pushed in a call of its own. **Prevention:** run `git push` as its own
   Bash call.
3. **`pipeline-tally.sh incr seats 12` ran in the wrong worktree.** It overcounted PR 2b's ledger,
   and the script has no `decr` verb. Recovery: noted in PR 2b tasks 7.5. **Prevention:** when two
   worktrees are live in one session, write every tally call as `cd <worktree> && bash pipeline-tally.sh …`.
4. **I set a time bound at the window's edge**: "5 to 15 minutes" against a 16-minute window. Round 4
   raised it as a P2. Recovery: consecutive rows, about 10 minutes of slack. **Prevention:** compute
   the worst-case slack for any bound written against a window, and keep at least one period of it.
5. **I changed a rule in one sentence of the PR 2b plan (Delivery Sequencing) and missed AC10's copy**
   ("two rows 5 to 15 minutes apart"). Round 5 raised it as a P2 from two seats. Recovery: 694a205e7b.
   **Prevention:** after changing a rule, grep the OLD bound (`5 to 15`) across every live worktree,
   not just the sentence that was edited. Compound's sweep-by-subject bullet already covers this.
6. **Escalation churn.** Five escalated 11-seat panels ran, and rounds 4 and 5 each graded the
   previous round's wording. Recovery: carried the round-5 P3s into PR 2b. **Prevention:** route
   wording-only residuals to the sibling PR that owns the section. Pick bounds with margin (item 4).
7. **Escalated rounds 1 to 4 were never attested, and the installed plugin lacked `fix-round-cap.sh`.**
   The cap could not see four of the five panels. Recovery: attested round 5 and ran the tree's copy of
   the script, which reported `escalate escalations=1`. **Prevention:** attest each escalated round
   when it closes. Run the cap script from the branch's tree before every fix made after the
   verification pass.
8. **`git rev-parse --short` was given two revisions** and exited 128. Recovery: one call per revision.
   **Prevention:** one-off.
9. **Six automatic compactions in one session.** Recovery: none needed mid-pipeline. **Prevention:**
   start a fresh session at the next phase boundary (resume prompt).

## Tags
category: engineering
module: review fix rounds / betterstack-log-query runbook
