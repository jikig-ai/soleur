---
lane: cross-domain
plan: knowledge-base/project/plans/2026-11-30-chore-retire-inngest-flip-silent-canary-plan.md
---

# Tasks

## 0. Records true today (gh only)
- [ ] 0.1 Late read and correction comment on #12878 (re-read every value first)
- [ ] 0.2 Relabel #12953 (drop p1-high and action-required, add p3-low), one comment, leave it open
- [ ] 0.3 Hold comment for PR 13218 on #12931

## 1. Sibling PR (new worktree, merges first)
- [ ] 1.1 Mirror silence: RED rows, then `file_one`, `handle_paged`, `emit_verdict`; ADR-298; cron-egress-blocked residual B
- [ ] 1.2 Override gate: RED rows, then the hook paragraph scan, denial text, ship SKILL option 3, hooks README
- [ ] 1.3 Probe + suite, three registrations, directive and label on #12878 (fallback: hold the probe in 13218)
- [ ] 1.4 Postmortem closure
- [ ] 1.5 Learning
- [ ] 1.6 Path and D5-REOPEN-REVIEW re-check, review, ship on green

## 2. PR 13218 (build and review, hold as draft)
- [ ] 2.1 Delete the pair and the SQL local; rewrite the comments
- [ ] 2.2 Apply workflow unchanged
- [ ] 2.3 Census INTENDED_DESTROYS, after the ghcr entries
- [ ] 2.4 Counts re-derived from runs
- [ ] 2.5 Flip suite: delete canary-only rows, retarget sole-coverage rows, one named row per surviving check
- [ ] 2.6 Docs and comments
- [ ] 2.7 Draft the ack commit message only (no commit before the go)
- [ ] 2.8 Review, CI green, stop

## 3. Merge gate (recorded on #12878 and #12931)
- [ ] 3.1 Step 6 recorded green; reads 2-6; owner's typed go for 13218
- [ ] 3.2 Rebase, re-run the R3 suites, re-derive counts, ack commit last, enqueue alone

## 4. After the merge
- [ ] 4.1 Apply log: 2 destroyed, only the two addresses; anything else is a stop
- [ ] 4.2 Vendor reads
- [ ] 4.3 Incident leaves the list, mirror closes #12953
- [ ] 4.4 Reads on #12878; clear the #12817 note

## 5. Cleanup PR
- [ ] 5.1 Remove kept targets and census entries; no ack; probe exits 0
