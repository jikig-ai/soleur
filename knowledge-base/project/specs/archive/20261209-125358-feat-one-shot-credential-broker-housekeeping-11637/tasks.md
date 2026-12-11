# Tasks: credential-broker approval housekeeping (Ref #11637, Ref #11534)

Plan: `knowledge-base/project/plans/2026-12-09-chore-credential-broker-approval-housekeeping-plan.md`
Branch: `feat-one-shot-credential-broker-housekeeping-11637` | Draft PR: #13798 | Rulings: `decision-challenges.md` (H1-H14, H9a, PR-U1)

## Phase 0 — re-probe

- [x] 0.1 Re-probe ordinal 199 (all `origin/*` refs, every `.worktrees/*`, `scripts/dev-ledger-parity.sh`). If it is taken, use the next free ordinal and sweep the plan, these tasks and the ACs.

## Phase 1 — migration 199 (anonymise count, lock_timeout)

- [x] 1.1 RED: `test/supabase-migrations/199-approval-request-anonymise-count.test.ts` + `199-body-edits.ts`. Assert:
  - body = 180 + listed edits (including removal of `GET DIAGNOSTICS affected` if a CTE is used);
  - the verify/180:278-279 substrings are kept;
  - `lock_timeout` comes before the first CREATE, and there is no top-level BEGIN/COMMIT;
  - definer, `search_path = public, pg_temp`, REVOKE/GRANT restated;
  - signature and `RETURNS integer` unchanged;
  - no other function and no `legal_acceptance` text;
  - the down shape (one transaction, `lock_timeout`, `APPLY WITH:`, 180 body verbatim).
- [x] 1.2 RED: add F1-F4 to `test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts`:
  - F1, the parity fixture: returns 4. The user under test is `owner2`; make owner2's personal workspace memberless, and give each team row a distinct action hash;
  - F2, a personal workspace that still has a member: returns 1, deletes nothing;
  - F3, a re-run: returns 0;
  - F4, the H10 settle pin, in both directions: forge `expires_at` in the past and assert only the forged rows.

  Set the `rls-authz-fuzz.yml` vend-surfaces floor (`>= 29` today; the file has 33 cases) to 33 + the added cases. Run `rls-authz-fuzz.yml` on the branch (workflow_dispatch) before any dev apply.
- [x] 1.3 GREEN: write `199_approval_request_anonymise_count.sql` ONCE (it freezes on dev apply): `SET LOCAL lock_timeout` first, then the precondition DO block, then the body with `v_overlap` from the scrub UPDATE's `RETURNING workspace_id` (set_config calls stay outside the CTE) and REVOKE/GRANT. Then `199_approval_request_anonymise_count.down.sql` (180 body verbatim plus REVOKE/GRANT restated, 198-down shape, pointer to the doc section).
- [x] 1.4 `verify/199_approval_request_anonymise_count.sql`, two rows: (i) `to_regprocedure(...)` IS NOT NULL; (ii) the `prosrc` fix predicate.
- [x] 1.5 Battery G199 rows:
  - restore `affected + deleted`;
  - drop the FILTER;
  - overlap outside the memberless branch;
  - remove the scrub UPDATE;
  - remove the memberless DELETE.

  Every row's killer is the 199 shape test (no battery runs rls-fuzz). Add `FLOOR` entries for the 199 shape test and `rpc-client.test.ts`, raise `MIN_MUTANTS` (422), and get `--check-anchors` to zero stale.
- [x] 1.6 180 down:
  - two transactions (CTO H14), each `BEGIN; SET LOCAL lock_timeout='5s'; ... COMMIT;`: the drops, the inbox DELETE and the CHECK added `NOT VALID` in the first, `VALIDATE` in the second; plus `APPLY WITH:`;
  - NOT A HOT ROLLBACK stays in the first 8 lines;
  - add the doc pointer, and mark the ledger-delete sentence DEV only;
  - extend `migration-180-approval-request.test.ts`.

## Phase 2 — rollback docs (AC-A12)

- [x] 2.1 `docs/migration-rollback.md`:
  - reword the opener (the runner never applies downs);
  - step 4: keep the file and the ledger row, and roll forward at the next ordinal;
  - new section "Approval-request migrations (180, 189, 198, 199)" with Step 0 (flag OFF), the single order sentence, the run recipe (Doppler prd `DATABASE_URL`, no SSH, dev rehearsal, re-run after a lock_timeout), the per-migration table (verify files to delete including the verify/184 anonymise row, safe stop points, the 198-alone case), and the verify-fails-after-migrate case;
  - the data snapshot handling (CLO H12): only if a restore is planned, before the first down, encrypted with one owner, deleted within 30 days; a trigger-safe restore, then the 30-day scrub re-run, erasures re-applied from a durable deletion log (no log means no restore), and inbox rows only for existing users; step 5.16 kept in the revert PR, with only 42883/PGRST202 treated as success and mirrored to Sentry;
  - list the 198 column drops (`notify_sent_at`, `shown_action_sha256`) in the 198 row, and the off-peak note for the 180 down's VALIDATE scan;
  - fix the dangling break-glass pointer;
  - first, rehearse the full chain 199 -> 180 on the throwaway DB and confirm the remaining verify set reads bad=0; write the table from that run.
- [x] 2.2 189 down header: add the doc pointer and the `[[:<:]]` reason comment (no backslash byte); executable text unchanged.
- [x] 2.3 198 down header: add the doc pointer only.
- [x] 2.4 ADR-309: append the 2026-12-09 addendum before `## Diagram` with items:
  - (a) supersedes 180 down list (a)-(e) and the revert-PR alternative, and points to the doc section for the verify set;
  - (b) `lock_timeout`;
  - (c) adapter trigger discharged, with the structural-type limit (CTO H13, #13817);
  - (d) a one-line pointer to the compliance-posture entry, which owns the Gate C-5 checklist.

  The diff adds lines only.

## Phase 3 — one approval RPC adapter (AC-A16)

- [x] 3.1 RED:
  - `test/approval/rpc-client.test.ts`, 3 rows: `this`-preserving call, rejection propagates, identity of name, args and result;
  - `test/approval/rpc-client-single-narrowing.test.ts` (Guard 1): walk every tracked or untracked-not-ignored non-test `.ts`/`.tsx` under `apps/web-platform/`, parse with the TypeScript compiler; red on a cast to `ApprovalRpcClient` or any alias of it, a cast inside a `toApprovalRpcClient(...)` argument, and any cast in `rpc-client.ts` (CTO H13); floor 1060 files (1119 measured) with the four call-site files in the walk; the WS reattach site in `ws-handler.ts` (`client: () => toApprovalRpcClient(supabase)`) must pass.
- [x] 3.2 GREEN:
  - `server/approval/rpc-client.ts` `toApprovalRpcClient(client)`: zero casts, client required, `(fn, args) => client.rpc(fn, args)`;
  - replace the 5 casts, each with the same expression it cast before (route `supabase`, gate `createServiceClient()`, cron `createServiceClient()`, ws reattach `supabase` Proxy, ws decide `tenantDecide`);
  - `decide.ts:69-74` unchanged.
- [x] 3.3 `server/approval/is-obj.ts` leaf: fold the 4 identical `isObj` copies (`service.ts`, `reattach.ts`, `gate-flow.ts`, `view-model.ts`) and keep the `isObj(` spelling. Change route `UUID_PATTERN` to `isUuid`.
- [x] 3.4 Battery: retarget G1-GD26 to `toApprovalRpcClient(createServiceClient())` and add two adapter mutant rows (G1-RPC1, G1-RPC2). `--check-anchors` must be clean. Record before/after `git grep -c` of the guarded literals.

## Phase 4 — records

- [x] 4.1 `knowledge-base/legal/compliance-posture.md`, approval-queue row: add one dated entry covering:
  - the retention bound owed;
  - the trigger: Gate C-5 merge checklist, or 2027-01-31;
  - carrier #11534;
  - the stale enabling gate, which Gate C-5 fixes;
  - what the Gate C-5 PR must ship (the one list of it).
- [x] 4.2 Comment on #11534: discharged, moved, obsolete, by-design and still-open lists.
- [x] 4.3 Comment on #11637: the Gate C-5 carry-forward checklist.
- [x] 4.4 Write `specs/feat-one-shot-credential-broker-housekeeping-11637/pr-body-notes.md` (`ship` reads it into the PR #13798 body): the first line says the merge applies 199 to prd; the count fix and the status-set item; `Ref #11637`, `Ref #11534`, no `Closes`.

## Verification

- [x] V0 `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` exits 0.
- [x] V1 `bash apps/web-platform/scripts/lint-migration-immutability.sh --from-pr-diff` green on the final rebase.
- [ ] V2 vitest (full `apps/web-platform`) and typecheck green.
- [ ] V3 `bash apps/web-platform/test/approval-guard1-mutation.test.sh --check-anchors` (done: anchors 430/430); the CI `test-webplat-mutations` lane is green (full CI lane pending).
- [ ] V4 Ratchet lane with `SOLEUR_SCRATCH_ROOT` outside `$HOME` (#10233).
- [x] V5 `git diff --name-only origin/main...HEAD -- docs/legal plugins/soleur/docs/pages/legal` is empty.
- [ ] V6 (post-merge) The release run log shows 199 applied and verify/199 bad=0 (`gh run view --log`).
