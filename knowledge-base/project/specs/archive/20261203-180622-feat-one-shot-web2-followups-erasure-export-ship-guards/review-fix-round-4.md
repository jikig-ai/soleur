# Review fix round 4 (escalated full class panel on the cumulative fix diff 8e7d372a7d..eb39207ec0, 15 seats)

Round 3 was the third fix round, so the full class panel re-reviewed the cumulative fix diff.
Seat reports: /var/tmp/review-13387-fr3-*.md where written; all are summarised in the session
scratchpad fr3p/. Scan gate: `ok files=48 findings=151 unscannable=0`; the SAST seat traced the 6
range-added hits to deliberate test code (no defect). Rulings are the lead's unless marked CLO.

## Rulings

- R4-1 (P1, migration seat; CI `tenant-integration` red). Shared dev applied migration 196 at
  6497744e57 (blob a643a659). An applied migration is immutable, merged or not
  (`dev-ledger-parity.sh`). Restore 196 `.sql` and `verify/196` to their 6497744e57 bodies, and the
  196 `.down.sql` to the down for that body. Every round-2 and round-3 schema change moves to a new
  migration 197 (`197_workspace_tree_erasure_hosts_and_late_members.sql`, its down and verify). The
  verify file asserts one `pg_proc` per name for every function 197 defines, grants and search_path.
  Tests, parity test, integration test, runbook rollback (197, then 196, then 195; three tracking
  rows), ADR-338 and legal/register references to "migration 196" items that are now 197 follow.
  The 195 down header's `PGOPTIONS` line is corrected (down files are not ledgered).
- R4-2 (P2 user-impact; P3 data-integrity, user-impact, security, code-quality, architecture).
  Revoke and membership read become one SECURITY DEFINER RPC in 197,
  `revoke_invitations_and_read_members(p_workspace_id uuid) RETURNS TABLE (revoked integer,
  member_user_ids uuid[])`, so a read failure rolls the revoke back. account-delete calls it at the
  step-3.0 point on BOTH the solo and the kept-workspace path: every pending invitation of the
  deleting owner's workspace is revoked (only an owner can create one, so they are all the deleting
  user's; anonymisation nulls the invitee email, which disables 090's intended-invitee check). The
  comments say the revoke closes the invitation-accept path; a direct owner add (058/063) or a later
  invitation is caught by finalize. A sentinel test fails on any caller of `invite_workspace_member`
  or `add_workspace_member_attestation` under server/, app/, lib/ other than their wrappers. The
  pre-existing NULL-email accept bypass in 090 gets its own issue.
- R4-3 (P3 legal; code). `reapIfOwnerGone` re-checks `owner_gone` after the drain and before the
  reap, so a member who joins during a peer's drain keeps that peer's copy.
- R4-4 (P3 data-integrity). Finalize's roster-mismatch done-row check counts only non-retained
  requests; integration case added.
- R4-5 (P3 architecture). Finalize returns a `retained` count; the reconciler emits a closed kind
  `request-retained-late-member` (throttled) and a tick-line word `retained_late_member`.
- R4-6 (P3 pattern, performance). `mark_workspace_tree_erasure_done` drops its hosts upsert (the
  heartbeat covers liveness; the seeded rows stay). A STABLE SQL helper
  `workspace_tree_erasure_user_rows_gone(uuid)` replaces the four inline copies in the 197 bodies.
  A partial index on `workspace_invitations (workspace_id)` for pending rows.
- R4-7 (P3 agent-native, deployment, code-quality, pattern, architecture). Reconciler: paused path
  adds `roster_invalid`; the heartbeat failure carries a closed cause (`heartbeat_absent` for a
  missing function, `heartbeat_failed` otherwise) and mirrors to Sentry under the hourly tick-failed
  throttle; a prod host whose identity fell back while claiming a `web-N` key still heartbeats under
  that key (a heartbeat only makes finalize refuse); the `request-stale-owner` message names the
  member-row cause.
- R4-8 (P2 security; P3 security, pattern, simplicity). Merge hook: the shell-directory parser
  (`_CD_PL`, `_merge_pre`) is removed. A relative body file is always scanned at `$WORK_DIR/<path>`
  when it exists, and when any command text precedes the merge's `gh` the hook also prints a notice
  that the merge may run elsewhere and to pass an absolute path. Scanning an extra file can only add
  blocks. The entry gate accepts an empty assignment value and opens when either the joined or the
  quote-encoded copy matches; `_GH_GFLAGS`, `_MERGE_BOUNDARY` and `_MERGE_PREFIX` move to
  `.claude/hooks/lib/` and both hooks use them. `PR_REF` is the first positional argument from the
  flag walk. The header states the contract (advisory scanner of agent-authored merges) and its
  residuals; the ship gate's residual header is corrected to name which hook has which gap.
- R4-9 (P3 performance, code-quality, simplicity). DSAR export: the claim stamp runs in its own
  `try` before the main one (claimToken is non-null after); an errored `failed` UPDATE re-reads the
  row under the claim and emails by the state read (`completed` → ready, `failed` → failed, unknown
  → nothing, Sentry); `bundlePathHeldElsewhere` makes one read of `status, started_at`. The
  "retried 3 times" comment says three attempts.
- R4-10 (docs). Runbooks: DSAR failed-job rows for `workspace_source_unavailable` and
  `bundle_too_large`, step-4 bullet narrowed; R5 runbook names the `run_name_unbound` exception;
  reconciler runbook: stale-owner query returns the RLS flag in an always-present row, paused
  `last_reason` is a sorted union, the 404/405 fallback drops `/read-only` instead of linking a
  command-line token recipe, a "Retiring a web host" step, rollback step 4 without the plain 195
  run, rollback order for 197, heartbeat causes, the new kind and word. ADR-338 items. tasks.md
  says 195/196/197. Plan User-Brand Impact gains the round-3/4 entries and drops "a retry is safe".
- R4-11 (tests). `rls-authz-fuzz.yml` gets an executed-not-skipped floor for the erasure-ledger
  integration file; the integration assertion at the late-joiner row is scoped to the test's
  workspace; an rls-fuzz row executes the 197 down refusal; the reconciler parity block gains real
  paused-escalation and heartbeat-failure lines.
- R4-12 (CLO). compliance-posture #13366 "three attempts" and the complete list of no-file outcomes;
  #13364 row gains the late-joiner clause; PP 4.16 / GDPR 3.18 / DPD 10.3(b) + mirrors + PA-2/PA-36
  follow R4-2 (kept path revoked too) and R4-3 (peer re-check); PP §6 and DPD 2.3(ai) gain the
  retained-row basis with the 6(1)(f) fallback; a Register Maintenance item tracks the counsel
  question and LIA; migration references move to 197.

## Declined

- Renaming reason words and Sentry kinds (pattern P3): each word has a runbook row; renaming ripples
  through six files for no behaviour change.
- One shared `raceTimeout` helper across four modules (pattern P3): two of the sites are outside
  this PR's scope; the DSAR sites are pinned by tests.
- One shared `gh pr merge` flag-walk library (pattern P3): beyond R4-8's shared prefix pieces, the
  two walks agree and are pinned by their suites.
- A poller re-queue for a running row older than the job timeout, after a claim-stamp failure
  (user-impact P3): a live slow worker would be double-run; the stamp failure is mirrored to Sentry
  and the failed-job runbook carries the manual re-queue with its 30-minute check.
- `R3-5 (c)` refusal staying in 196's down (data-migration): moves to 197's down with R4-1.

## Units

- M4 (erasure code and SQL): R4-1, R4-2, R4-3, R4-4, R4-5, R4-6, R4-7, R4-11 (except the hook row).
- B4 (DSAR): R4-9.
- C4 (hooks): R4-8.
- D4 (docs, after M4): R4-10.
- L4 (CLO, after M4): R4-12.
