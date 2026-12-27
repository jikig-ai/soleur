---
title: My performance fix stopped the leak scan before the leak
date: 2026-12-07
category: logic-errors
module: deploy-channel-absent-check follow-through probe
issues: [13587, 10390, 13222]
pr: 13640
tags: [follow-through, leak-scan, fix-round, early-exit, per-run-classification, scan-gate, closed-set-guard]
---

# Learning: my performance fix stopped the leak scan before the leak

## Problem

PR #13640 added a check, `deploy-channel-absent-check` in `scheduled-terraform-drift.yml`, that holds a Doppler
token. It reads only secret names; it never reads their values. A follow-through probe,
`scripts/followthroughs/deploy-channel-first-run-log-13587.sh`, reads the public step log of every run since
merge. It exits 5 when any log line is outside the closed set of expected lines, and passes after two clean runs.

The review panel found no P1. Fix round 1 then added three defects to the probe:

1. **An early `break`.** It came from a performance P3: stop reading runs once two qualify. A leak in the third run
   would never be read, so the probe would PASS while a token-holding job's public log carried a value. That is the
   defect class the probe exists to catch.
2. **A cancelled step set a probe-wide "cannot measure" flag.** A runner cancel is a property of one run. Making it
   global meant one cancelled run stopped the probe from ever passing.
3. **The exit-5 output capped location lines at 20.** That cap counts lines, not runs, so one noisy run filled
   every slot and hid other leaking run IDs inside `and <k> more`.

## Solution

- Round 2 deleted the `break`. Every listed run is read, and off-list locations are collected across all runs.
  Exit 5 wins over 3. Rows R5g and R5h put the leak in run 3 and run 4. Row R3s pins the probe's newest-first sort.
- A cancelled or timed-out step now makes only its own run "not measured". Its lines are still checked, so a
  leak line next to a cancel line still exits 5 (row R8d).
- The exit-5 output prints `runs: <id> <id> …` with every distinct leaking run ID before the pointer, and the
  pointer stays the last line (row R10b). The verifier seat found this after round 2 was otherwise clean.

## Key Insight

A performance fix inside a loop that hunts for bad input is a coverage change. "Stop after N good ones" is only
safe when the input after N cannot matter, and in a leak scan the later input is exactly what matters. The same
holds for "summarise after N lines": cap by the unit the reader acts on (here, one log to delete per run), not by
lines. Routed to `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`.

## Session Errors

1. **The review scan gate refused.** shellcheck on the 8.3k-line `scripts/test-all.sh` timed out (rc 124/137) at
   host load 23-55. Recovery: the CTO ruled a hunk-only receipt (rc 0) with no zero-finding SAST claim, recorded on
   #13222. **Prevention:** #13222 tracks a per-file timeout or size budget for the gate. Until then, a gate refuse on
   timeout routes to a CTO ruling, never a re-run loop.
2. **Fix round 1's early `break` reintroduced the leak-miss class.** Recovery: round 2 removed it, and rows R5g and
   R5h cover it. **Prevention:** new bullet in `review/references/risk-tier-and-fix-rounds.md`: treat a perf fix in a
   scanning loop as a coverage change.
3. **A per-run cancel set a probe-wide sticky flag, so the probe could never pass.** Recovery: the cancel is
   classified per run (row R8e). **Prevention:** for each new flag, ask what it describes. A flag about one run is
   reset per run.
4. **The PR body's post-merge item lacked the `- [ ] ⏳` marker.** Ship Step 3.5 enrolls only `⏳` items, so
   the follow-through would not have been filed. Recovery: the line was rewritten to the marker form.
   **Prevention:** ship's prose-soak gate (ship SKILL.md, the soak-class counterpart to Step 3.5) already detects
   this. Run it before `gh pr ready`.
5. **The PR test plan called for a post-merge dispatch the decision record had replaced.** A stale checkbox
   nearly authorised an early run of a token-holding job. Recovery: the item was replaced with "No early dispatch".
   **Prevention:** before ready, diff every test-plan item against the latest ruling in `decision-challenges.md`. A
   checkbox is an instruction to the shipper.
6. **A workflow comment spelled the inert PR-plan fixture file by its full name.** That tripped check 6a in
   `apps/web-platform/infra/pr-plan-inert-tfvars.test.sh`, a closed-set guard in a suite this PR did not touch.
   Recovery: the comment was reworded. **Prevention:** before writing comments in shared workflow files, run
   `git grep -l '<fixture or stem name>' -- '*.test.sh'` and avoid names a closed-set guard counts. It recurred in the first draft of this learning, which spelled the name too: a learning is a repo file like any other.
7. **Ruling F4 (no email on `present`) was amended after the user-impact seat dissented.** Recovery: the CTO's
   Q1/Q2 amendments send email on `present` and once when a could-not-read issue is created. **Prevention:** a
   dissenting seat on a ruling is routed back to the ruler, never overruled by the orchestrator.
8. **The exit-5 location cap hid other leaking run IDs.** Recovery: commit 220363fee4 and row R10b.
   **Prevention:** cap output by the unit the reader acts on (runs), not by lines.
9. **Tooling friction.** A Monitor output file vanished mid-poll. `gh` run from `/var/tmp` needs `-R
   jikig-ai/soleur`. The session hit 10 context compactions. **Prevention:** always pass `-R` to `gh` outside a
   repo cwd. At this compaction count, end at a phase boundary with a resume prompt.

## Related

- `knowledge-base/project/learnings/2026-12-06-my-fix-round-narrowed-the-guards-view-and-dropped-a-form-round-one-caught.md`
- `knowledge-base/project/learnings/2026-12-06-the-parser-i-wrote-to-catch-install-drift-had-its-own-drift.md` (Part A, #13619)

## Tags

category: logic-errors
module: deploy-channel-absent-check follow-through probe
