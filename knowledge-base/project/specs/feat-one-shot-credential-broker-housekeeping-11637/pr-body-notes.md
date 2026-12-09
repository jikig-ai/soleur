**Merging this PR applies migration 199 (`199_approval_request_anonymise_count.sql`) to production.** It replaces one function, `anonymise_approval_request`, with the same signature; the running app keeps calling it unchanged.

Ref #11637
Ref #11534

Task 8.1 of the archived PR-3 task list (epic #9842): the housekeeping PR that CTO ruling F25 placed before any `credential-broker` flip. It closes neither issue.

## What changes

- **Migration 199 (the migration-180 P3s on #11534).** `anonymise_approval_request` now returns the number of distinct rows it anonymised or deleted. Migration 180 returned `affected + deleted`, which counted a personal-workspace row twice when the scrub anonymised it and the memberless DELETE then removed it. What the function erases is unchanged. The only caller (account deletion, saga step 5.16) reads only the error. 199 and its down carry `SET LOCAL lock_timeout = '5s'`, and the hand-run 180 down is now one transaction with the same timeout.
- **One rollback order for the approval migrations (AC-A12).** The order lives in one place: `apps/web-platform/docs/migration-rollback.md`, section "Approval-request migrations (180, 189, 198, 199)". The 180, 189, 198 and 199 down headers and an ADR-309 addendum point to it. The table was written from a full-chain rehearsal on a throwaway local Supabase. Step 4 of the generic procedure no longer tells the reader to delete a migration's record.
- **One approval RPC adapter (AC-A16).** The five `as unknown as ApprovalRpcClient` casts are replaced by `toApprovalRpcClient(...)` in `server/approval/rpc-client.ts`, which has no cast and no default client. Each call site passes the expression it cast before. A Guard 1 test fails on any new cast. The four byte-identical approval `isObj` copies are folded into `server/approval/is-obj.ts`, and the decide route uses `isUuid`.

## Held out

- **"Inbox settle fyi on decided rows"** moves to the Gate C-5 legal PR (CLO ruling H9). Today's behaviour matches the published Privacy Policy, so changing it needs the policy edit, and `docs/legal/**` is frozen here. rls-fuzz F4 pins today's behaviour. The checklist is in the ADR-309 2026-12-09 addendum, item (d).
- **The status set** (`APPROVAL_STATUSES` and `APPROVAL_WIRE_STATUSES`) stays as two copies, by design (CTO H6): the wire copy is client-safe and `wire-parity.test.ts` enforces equality. It stays open on #11534.

## Verification

- 199 shape test: 15 rows. Its body equals 180's plus the reviewed edits in `199-body-edits.ts`.
- rls-fuzz F1 to F4 were added to `approval-request-vend-surfaces.integration.test.ts`, and the workflow floor went from 29 to 37. They ran 37/37 green on a throwaway local Supabase before any dev apply. F1 was RED on 180: it returned 5, not 4.
- verify/180, verify/184, verify/198 and verify/199 all read bad=0 after apply. The 199 down followed by the up flips verify/199 to bad=1 and back to 0.
- The 180 down fails in 5 s when another session holds a lock on `inbox_item`, rolls back fully, and succeeds on a re-run.
- Mutation battery: G199-1 to G199-5 and G1-RPC1/2 are killed, G1-GD26 was retargeted, and `--check-anchors` reports all 429 rows apply.
