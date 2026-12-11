# Review fix round 2 (fix-round panel on 8e7d372a7d..e1cf398eeb, 11 seats)

Seat reports: /var/tmp/review-13387-fr1-*.md where the seat could write one; the rest are in the
session transcript. Rulings below are the lead's (hr-technical-fork-is-not-an-operator-question)
unless marked CLO.

## Rulings

- R2-1 (members join mid-deletion; data-integrity P3, migration P2, code-quality P3). CTO D1 removed
  the reconciler's TS members check before the CLO co-member ruling existed. The CLO ruling's intent
  is that a workspace with a live member is never reaped. A member present when a peer reconciles
  can only have joined after account-delete step 1.2, so the same intent applies. Ruling: migration
  196 adds `NOT EXISTS (workspace_members)` to the non-retained branch of `owner_gone`, to the
  `list_open` anti-joins and to `open_ages.x_gone`. account-delete re-reads membership immediately
  before its own local reap and store removal; a changed verdict re-records the request as retained
  and skips the remaining reaps. D1's TS-side removal stands; the check lives in SQL.
- R2-2 (roster-drift evidence erased by finalize; data-integrity P2). A `workspace_tree_erasure_hosts
  (host_key PK, last_seen_at)` table, written by `mark_workspace_tree_erasure_done`, never deleted by
  finalize. The guard reads hosts outside the roster seen in the last 24 h.
- R2-3 (canary detection; architecture P2, code-quality P3). Use the host-identity module's own
  canary test, never an empty private IP.
- R2-4 (pause read on a Flagsmith blip; deployment P2). Hold the last Flagsmith-answered value; with
  none known and Flagsmith unanswered, treat as paused and say so on the tick line.
- R2-5 (RECONCILER_OK hides roster faults; deployment P2). roster_invalid / roster_mismatch /
  identity_unverified appear in the tick line's `reasons=`.
- R2-6 (R5 gate spends the path on any completed run; architecture P3). Kept strict, deliberately:
  single use fails closed, and a `-r<n>` copy is the documented re-dispatch path. Every refusal that
  happens after the run is bound to the path gains a `next:` suffix saying the path is spent. Text in
  cf-lb-overlay.yml and runbook line 390 updated to match.
- R2-7 (delete dialog / agent tool / login notice say everything is deleted; user-impact P2).
  Covered by #13419, whose trigger (before team-workspace-invite is enabled for an organisation
  Jikigai does not own) fires before the shared-workspace case can reach an outside user: invites are
  off in production. The agent-tool and login-notice surfaces are added to #13419.
- R2-8 (export dialog bullet; user-impact P2). Fixed here: copy only.

## Units

- A (erasure): R2-1..R2-5; cursor cleared on list error; open_ages split windows; keyset filter in
  an index-usable form; partial index; paused tick prints root=skipped and the probe reads it as
  PAUSED; probe prints `also:` lines; the two account-delete warns log idHashPrefix; strict
  membership fakes; solo drain pinned; stacked-mountinfo row; tick-line/parser parity row; reconciler
  runbook and ADR-338 corrections (operator TTY for create/flip with the --dry-run agent path,
  role:prd segment read, pre-merge flag creation, retained-count recipes, reason→kind map, root
  reasons, full sha for --build, STALE identity cause, rollback steps).
- B (DSAR export): claim binding on started_at; per-call timeouts; bundle removed on post-upload
  failure; repo-missing regex scoped to the wrapper message; signal pinned on the three local git
  calls; README line when the count is unknown; strict membership/lease fakes; export-dialog bullet.
- C (hooks and scripts): backslash-newline continuation; `cd` before the merge segment; census when
  `_census_dropped != 1`; R2-6; worktree-manager BSD nesting undo, cross-fs source removal, BSD arm
  exercised in tests.
- L (legal, CLO): auditor L1–L8, user-impact P3 on the shared-workspace export sentence, PA-36 (f)
  and the transcript PA.

## Declined

- Drain-before-lease log wording (code-quality P3): cosmetic; the drain order is pinned by CTO D1.
- `p_retained_reason` NULL overwrite in a rolling window (migration P3): with R2-1 a cleared reason
  cannot make a workspace with members reapable, because owner_gone reads workspace_members.
