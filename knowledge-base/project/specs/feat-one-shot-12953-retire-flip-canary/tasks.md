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
- [ ] 3.1 Step 6 recorded green (the freeze ended 2026-11-30T19:37:21Z); reads 2-6; PR 13240 merged (ruling Q)
- [ ] 3.2 Rebase, re-run the R3 suites, re-derive counts
- [ ] 3.3 Mandatory plan read on the rebased pre-ack head: a run on that head SHA, exit 0, not truncated; the full
      address-and-action list equals baseline (a) plus exactly the two canary deletes
- [ ] 3.4 Owner's typed go for 13218 (voided only by a changed address or action list)
- [ ] 3.5 Ack commit last, tree-identical (empty diff) to the planned head
- [ ] 3.6 At enqueue, after a fresh `git fetch origin main` and with every read at rc 0: repeat reads 3 and 4 (read 3 needs a
      complete `Plan:` summary line); PR 13240 merged (`gh pr view 13240 --json state,mergedAt`) and the dead-man up and
      unpaused; `git log <base>..origin/main -- <every apply push path>` empty; no push-path PR queued; else rebase and
      reread; enqueue alone; a push-path PR joining later means dequeue

## 4. After the merge
- [ ] 4.1 Apply log of one run: the `Apply complete!` line reads 2 destroyed, both canary destroy lines, no state-save error;
      only the two addresses, any other is a stop. 1+1, a recovery or a state-save error makes 4.5 a gate
- [ ] 4.2 Vendor reads (ruling S): absent = in one session, one token: exploration 892368 = 200; 905828 = 404;
      `/api/v2/alerts` = 200, walked to `pagination.next: null`, with 2988725419 present and neither id 2988798454 nor its
      canary name present. 905828 = 200, or the canary listed: not absent, stop. UNREADABLE outcomes are listed in plan 4.2:
      stop, reread
- [ ] 4.3 Incident read by id, `resolved_at` recorded (resolved but #12953 open after one whole mirror run
      created past `resolved_at` = mirror fault, the mirror runs every 15 min; open with both absent = orphan, needs 4.2
      only; non-200 = unreadable); the mirror closes #12953
- [ ] 4.4 Reads on #12878; clear the #12817 note
- [ ] 4.5 Drift read (rulings T and U): gates Phase 5 only if no single run met 4.1; otherwise 4.1 + 4.2 suffice. A
      `scheduled-terraform-drift.yml` run on main, created after the apply completed, `headSha` containing 13218 unreverted
      (person-dispatched counts; never dispatch one for this without a typed go). Exit 0 passes: the web-platform job log
      prints `No drift detected in web-platform`. Exit 2: the #10835 comment at the `#issuecomment-` URL that job log prints,
      with a `Plan:` line, both production refresh lines and no canary address. Missing URL or `Plan:` = UNREADABLE. Failed
      leg or UNREADABLE: next run

## 5. Cleanup PR (ready or enqueued only after 4.1-4.3, and 4.5 when it gates)
- [ ] 5.1 Remove kept targets and census entries (and the census comment); update betterstack-logs-alerts.tf, the flip suite
      header, the structure-suite apply-parity comment, the rationale runbook, inngest-server.md and betterstack-log-query.md
      ("Until the destroy is applied"); the ADR pointers stay; no ack; probe exits 0
