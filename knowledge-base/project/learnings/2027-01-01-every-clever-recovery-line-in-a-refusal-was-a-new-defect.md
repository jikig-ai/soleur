---
title: "Every clever recovery line in a refusal was a new defect, and a documented per-name write removed a whole guard"
date: 2027-01-01
category: integration-issues
module: scripts/r2-state-pair.sh
tags: [doppler, r2, cloudflare, key-rotation, operator-script, review]
issue: 14331
pr: 15080
---

# Learning: recovery text in an operator script (#14331 step O1)

## Problem

`scripts/r2-state-pair.sh` replaces the live Terraform state key pair. R2 shows a secret once, so a wrong write
can lose the only copy. Two things went wrong in the first versions:

1. The script wrote with `doppler secrets upload`, whose effect on names outside the file is not documented. Two
   rounds of guards (name lists before and after, a proof upload in staging, three refusals) grew around that
   unknown, and a late-landing upload still got past them.
2. Each refusal printed a helpful repair command. In states with a damaged copy those commands named each other in
   a loop (retain, flip old, retain), or told the operator to mint again when prd already held the staged pair.

## Solution

- Write one name per call with the per-name command that `scripts/r2-mint-receive.py` already used. Its request
  holds only the given names, so the unknown and all its guards went away.
- One overwrite rule for both directions: a live value that has the shape of a key is overwritten only when it
  equals a staged value, and R2 must have answered 200 for the pair to write.
- A refusal ends in one of three ways: a command that works in that state, "the same command again" for a fault
  that can pass, or a plain stop. Rare damaged states get the stop.
- A sweep row walks the start states and follows each printed command until it ends. That found the loops; rows
  written one message at a time had pinned them as correct.

## Key Insight

Recovery text is code that a person runs. Test it by running it from the state that printed it. When a state is
rare and damaged, a stop is the safer answer than a command.

Before building guards around an undocumented effect, look for a sibling call whose request cannot have it.

## Session Errors

1. **The first version guarded an undocumented upload instead of avoiding it.** Recovery: read the CLI source, and
   switched to the per-name call. **Prevention:** when a guard exists only because a vendor call is undocumented,
   read the client's source for an alternative before the second guard.
2. **The fix agent of round 1 wrote the script before the rows and never ran the new rows against the old script.**
   Recovery: round 2 committed the failing rows first (274 red). **Prevention:** the fix brief asks for the red count
   and its commit.
3. **The machine rebooted in the middle of round 2; the agent had saved nothing and the helper script in `/tmp` was
   gone.** Recovery: resumed the agent, and put the helper under the worktree's ignored `.soleur/`. **Prevention:** a
   long fix brief asks for a commit after the red rows, and a file that the operator will run does not live in `/tmp`.
4. **At least ten of 15 guard-scope seats made another call before the canary, which was described only in the brief file.** Recovery:
   the guard denied those reads, so it was proven active anyway. **Prevention:** the spawn prompt itself carries the
   literal canary call (routed to the seat-briefing reference).
5. **A green draft was reported as if the shell suites had run.** A draft PR skips the heavy test groups and ends with
   a red `test` check by design. Recovery: corrected to the operator. **Prevention:** before quoting a count of passed
   checks, read which groups were skipped.
6. **The operator was told that the shared browser was not signed in; it was, an hour later.** Recovery: looked again,
   and minted both tokens there. **Prevention:** read the sign-in state again right before asking the operator to do
   the step by hand.
7. **`emit-review-trailer.sh` refused `--risk-tier 'none (undeclared)'`.** Recovery: passed `none`. One-off.

## See also

- `2026-12-14-r2-p3-pilot-leak-free-mint-and-unmeasured-runbook-claims.md`
- `integration-issues/2026-11-28-cloudflare-dashboard-edge-refuses-in-page-writes.md`: why the two token writes went
  through `page.request`
