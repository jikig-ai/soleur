---
title: "A guard row pinned a term the ruling never had"
date: 2026-12-21
category: logic-errors
module: ratchet-lane
tags: [ratchet-lane, guard-contract, cto-ruling, budget, ready-run-wait, basename-collision]
issue: 14462
pr: 14476
---

# Learning: a guard row pinned a term the ruling never had

## Problem

#14462 fixes the ratchet lane's pre-ready check on hosts slower than CI. When a branch-tier member times out, the
lane now re-runs it from a detached `origin/main` worktree to see whether main times out too. CTO ruling T3 set the
budget trigger: "if the remaining LANE_BUDGET is less than BB_BOUND, the line gets `main=unchecked`".

The plan's Guard Contract (Guard 1, row 19) instead pinned `remaining < bound + MEMBER_TIMEOUT` before the first
worktree add, as an allowance for the add's own time. Implementation, the tests and the mutation battery all
enforced that row, and every gate was green. Two design-pass seats (architecture-strategist, code-quality-analyst)
then computed what the extra term meant on a slow host: the comparison runs only when the branch member starts
within about 102 s (default bounds) or 204 s (the retry). On the hosts #14462 exists for, the comparison would
almost never run. The fix would ship and rarely produce its evidence.

Second defect, same review: `members()` in `ready-run-wait.md` looked up each member's `main=` field by name, and a
name is a suite's basename. Six basenames repeat in the tree, so a RED member could inherit a sibling line's
`main=timeout` and print "host-slow, not a branch defect" while its own branch-red line never printed.

## Solution

- **Budget:** the code now does exactly what T3 says: `remaining < bound` means `unchecked`.
  - The first add is bounded by `min(MEMBER_TIMEOUT, remaining - bound)`.
  - An add killed at that budget-derived bound counts as `unchecked`; any other add failure stays `unavailable`.
  - The budget is checked again after the add.
  - Rows R6, R12, R13 and R13 (a)/(b)/(c) each kill their own mutant.
  - The CTO spawn cap (2) was already spent, so no new ruling was possible. The dissent was resolved by making the
    code match the existing ruling, and that is recorded in `decision-challenges.md`.
- **Name collisions:** `members()` makes one awk pass over the member LINES, and each line is decided from its own
  fields. Rows R51 and R51b put two members with the same basename in both orders.
- **Same commit everywhere:** `origin/main` is pinned to one SHA (`refs/remotes/origin/main^{commit}`) after the
  fetch. The merge, the `cat-file` presence check and the worktree add all use that SHA.

## Key Insight

A Guard Contract row is a SPEC. When it contradicts the ruling it implements, the tests enforce the contradiction,
and every downstream gate turns green on it. Before work starts, take every formula a guard row pins (thresholds,
budgets, reservations) and recompute the ruling's trigger from it. A term the ruling does not contain is a ruling
change. It needs the ruling owner, not a footnote.

The second insight generalizes too. A consumer that looks up "the line for member X" by a display name inherits
every collision in that name space. Iterate the producer's rows instead of re-finding them by name.

## Session Errors

1. **A python edit assertion fired on a no-op replacement (planning).** Recovery: reran without it. **Prevention:** assert the post-edit content, not that a replacement happened.
2. **The technical-ruling gate rejected rows with a bad shape.** Recovery: rewrote them in the `Ruled by CTO agent, <date>:` form. **Prevention:** already gate-enforced.
3. **`| tail` hid an exit code.** Recovery: reran with the rc written to a file. **Prevention:** existing rule (never pipe a command whose exit code is the result).
4. **A hook blocked `pgrep -f`.** Recovery: `proc.sh list_runs`. **Prevention:** already hook-enforced.
5. **A re-run used a wrong suite path (`tests/scripts/scratch-residue.test.sh`, rc 127).** Recovery: reran `tests/scripts/test-scratch-residue.sh` (232/232). **Prevention:** take suite paths from the gate's own log, never from memory.
6. **The affected gate hit its 2400 s budget under load (about 34 on 16 cores).** It killed four suites, and scratch-residue and pencil also failed. Recovery: isolated re-runs. Lane, fence, ci-head-verdict and dcg-hook/mutation passed; scratch-residue passed 232/232. **Prevention:** the gate already says what it killed; re-run each named suite in isolation before attributing it.
7. **The pencil adapter suite timed out under load (tests this diff does not touch).** Recovery: evidence added to #12853. **Prevention:** tracked in #12853.
8. **Guard 1 row 19 pinned a `MEMBER_TIMEOUT` reservation that ruling T3 does not contain.** Recovery: the code now implements T3 as written, with mutation-killing rows. **Prevention:** plan sharp-edges bullet (recompute the ruling's trigger from every formula a guard row pins).
9. **`members()` looked members up by basename, and basenames collide.** Recovery: line-level iteration with R51/R51b. **Prevention:** a consumer of per-member rows iterates the rows; the remaining P3 siblings are in #14492.
10. **A hook blocked `gh issue create`, and the heredoc that wrote its body file in the same command never ran.** The retry then failed with "no such file". Recovery: wrote the body with Write, then filed #14492. **Prevention:** write a body file in its own call before any hook-gated `gh` command.
11. **A hook blocked `gh pr comment` because the trailer commit was unpushed.** Recovery: secret scan, push, then comment. **Prevention:** already hook-enforced.
12. **The code-quality seat's `git fetch` was denied (RS-NET).** Recovery: none needed; the seat used the local `origin/main`. **Prevention:** by design (ADR-339); the lead fetches before the panel.

## Tags

category: logic-errors
module: ratchet-lane
