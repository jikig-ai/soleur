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
- [x] 2.1 Delete the pair and the SQL local; rewrite the comments
- [x] 2.2 Apply workflow unchanged
- [x] 2.3 Census INTENDED_DESTROYS, after the ghcr entries
- [x] 2.4 Counts re-derived from runs
- [x] 2.5 Flip suite: delete canary-only rows, retarget sole-coverage rows, one named row per surviving check
- [x] 2.6 Docs and comments
- [x] 2.7 Draft the ack commit message only (no commit before the go)
- [ ] 2.8 Review, CI green, stop

## 3. Merge gate (recorded on #12878 and #12931)
- [ ] 3.1 Plan Phase 3 items 1-4 and 6, with their notes; PR 13240 merged (ruling Q)
- [ ] 3.2 Rebase, re-run the R3 suites, re-derive counts
- [ ] 3.3 Plan read of the rebased pre-ack head, from that head's own run log (plan Phase 3 amendment)
- [ ] 3.4 Owner's typed go for 13218 (plan Phase 3 item 7; the amendment says what voids it)
- [ ] 3.5 Ack commit last; tree and message checks in `ack-commit-draft.md`
- [ ] 3.6 `parked` label off, only after 3.4 (plan Phase 3 items 6 and 8); enqueue reads (amendment); enqueue alone

## 4. After the merge
- [ ] 4.1 Apply log of one run, step `Terraform apply` of job `apply` (plan 4.1, stop line included)
- [ ] 4.2 Vendor reads (plan 4.2, production checks included): absent or UNREADABLE as the silence-alert bullet of `inngest-server.md` defines them
- [ ] 4.3 Incident read by id, `resolved_at` recorded; the mirror, scheduled every 15 minutes, closes #12953 (plan 4.3)
- [ ] 4.4 Reads on #12878; clear the #12817 note
- [ ] 4.5 Only if no single run met 4.1: drift read of job `drift-check (apps/web-platform/infra)` (plan 4.5)

## 5. Cleanup PR (plan Phase 5 says when)
- [ ] 5.1 Remove kept targets and census entries (and the census comment); update betterstack-logs-alerts.tf, the flip suite
      header, the structure-suite apply-parity comment, the rationale runbook, inngest-server.md and betterstack-log-query.md
      ("Until the destroy is applied"); the ADR pointers stay; no ack; probe exits 0
