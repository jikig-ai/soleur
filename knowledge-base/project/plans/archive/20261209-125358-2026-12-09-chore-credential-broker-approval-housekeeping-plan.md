---
title: "chore(approval): credential-broker housekeeping before any flip - migration 199 (anonymise count, lock_timeout), rollback docs for 180/189/198/199, one approval RPC adapter"
date: 2026-12-09
slug: chore-credential-broker-approval-housekeeping
branch: feat-one-shot-credential-broker-housekeeping-11637
issue: 11637
type: chore
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

## Enhancement Summary

**Deepened on:** 2026-12-09
**Sections enhanced:** 6. Phase 1 (1.1, 1.2 F1/F4, 1.3, the 199 down), Phase 2.1 rollback table and snapshot handling, AC2/AC6, Research Insights learnings, and Scope Check provenance.
**Agents used:**
- precedent-diff plus verify-the-negative plus post-edit self-audit (general-purpose, standard tier);
- `soleur:engineering:review:data-integrity-guardian`;
- `soleur:legal:clo` (ruling H12);
- inline citation checks: rule ids, issue and PR states, the #8583 attribution.

**Halt gates:** 4.6, 4.7, 4.8, 4.9 (no UI), 4.10, 4.11 (`lint-guard-contract.py` rc=0), 4.12 and 4.13 (no scheduler) all pass. `technical-ruling-gate.sh --branch` exits 0.

### Key Improvements
1. **199's shape now matches the 198/189 precedent exactly.** `SET LOCAL lock_timeout` comes first, then the precondition DO block. The down restates REVOKE/GRANT. The overlap is pinned to the scrub UPDATE's `RETURNING`, as `v_overlap`, with `set_config` kept outside the CTE.
2. **The F1 and F4 fixtures are buildable on the existing harness.** The user under test is `owner2`, its personal workspace is made memberless, each team row has a distinct action hash, and F4 forges a past `expires_at` and asserts only the forged rows.
3. **The rollback recipe is data-safe.** The snapshot is taken before the first down; the 198 column drops are disclosed; the trigger-safe restore is documented; and the CLO's Art. 17 handling of the snapshot (H12) is followed. The off-peak note for the 180 down's VALIDATE scan is added (an I/O note since H14 split the down into two transactions).

### New Considerations Discovered
- The distinct-count formula is exact in every case, including a row inserted concurrently before the DELETE (data-integrity review). F1 returns 4; 180 returns 5.
- A rollback snapshot is a personal-data copy that later erasures never reach. Restoring it is allowed only with a durable deletion log; without one, the snapshot is deleted.
- Two more byte-identical `isObj` copies exist outside the approval scope (`legal-acceptance/service.ts:42`, `cron-keyward-deploy-watch.ts:112`). They are deliberately left alone (P6 is scoped to approval-local helpers).

# chore(approval): credential-broker housekeeping before any flip

Spec lacks valid lane: (no spec.md on this branch); defaulted to cross-domain (TR2 fail-closed).

## Overview

Task 8.1 of the archived PR-3 task list for epic #9842 / issue #11637 (`knowledge-base/project/specs/archive/20261207-201555-feat-credential-broker-pr3-11637/tasks.md`): the follow-up PR that CTO ruling F25 (2026-12-05) placed before any `credential-broker` flag flip. Draft PR #13798. `Ref #11637` and `Ref #11534` only; this PR closes neither.

Three strands, all on the approval-request substrate of ADR-309:

1. **Migration 199, the migration-180 P3s** carried on #11534: `anonymise_approval_request` stops counting a row twice when it anonymises it and then deletes it; the new migration and its down carry their own `lock_timeout`, and the hand-run 180 down gains one. The third P3 ("inbox settle fyi on decided rows") is **held out** by CLO ruling H9: today's code matches the published Privacy Policy sentence that an expired request's entry, "whether or not it had been approved", becomes an information entry deleted after 90 days (`docs/legal/privacy-policy.md:356`), so changing it needs the policy edit, which only the Gate C-5 legal PR (task 9.1) may make. This PR pins today's disclosed behaviour with a test instead (CTO H10).
2. **Rollback docs (AC-A12):** one section of `apps/web-platform/docs/migration-rollback.md` holds the order (flag OFF is the production rollback; for a full revert, the revert PR merges and its release passes verify-migrations, then the downs are hand-run newest first, keeping every migration file and `_schema_migrations` row); the 180, 189, 198 and 199 down headers and an ADR-309 addendum point to it.
3. **One approval RPC adapter (AC-A16):** the five `as unknown as ApprovalRpcClient` casts become calls to one adapter module; the approval-local duplicates that are true duplicates are folded.

Not in this PR: task 9.1 (Gate C-5 legal PR; `docs/legal/**` is frozen here), PR-3b, PR-3c, #13706, #10082, the 19 pending-operator retrospective proposals.

## Research Reconciliation — Spec vs. Codebase

| Spec claim (archived plan item / #11534 row) | Reality on origin/main 2cd4506ee2 | Plan response |
|---|---|---|
| "six `as unknown as ApprovalRpcClient` casts" | Five remain: `app/api/approvals/[id]/decide/route.ts:52`, `server/approval/gate.ts:73`, `server/inngest/functions/cron-approval-expiry.ts:52`, `server/ws-handler.ts:1824`, `:2961` | Consolidate the five |
| "12-column select x2" | Two lists of different width by design: 14 columns at `app/(dashboard)/dashboard/approvals/[id]/page.tsx:26-27` (with `requested_by_user_id`), 13 at `server/approval/inbox-enrich.ts:23` (without) | Left as is (CTO H6: data minimisation, not a duplicate) |
| "`viewerRole` read x2" | Two different queries: `is_workspace_owner` RPC (`gate.ts:127-137`) and `workspace_members.role` for the requester label (`requester-label.ts:129`) | Not a duplicate; left as is |
| "`SHA_RE`" | No approval `SHA_RE`; the shared `APPROVAL_SHA256_HEX_RE` (`lib/approval-wire.ts:19`) exists; inline 64-hex at `canonical.ts:328`, `workspace-head.ts:97` | Left as is (CTO H6: the two inline copies check different values) |
| "`nounFromSingleUse` parsing a display sentence" | Gone: a structured `noun` field replaced it (`server/approval/render.ts:94-95`, `lib/types.ts:362-364`) | Stale premise; recorded as already discharged on #11534 |
| "UUID regex x5" | One approval literal left: `UUID_PATTERN` at `decide/route.ts:33`; `lib/is-uuid.ts` `isUuid` already used by approval code | Route uses `isUuid` |
| "migration 199" (mentioned in archived F25 as deleted) | 199 is free on origin/main, all 174 origin refs and every local worktree (max is 198; 190-194 never used) | New migration takes 199; re-probe at the last rebase |
| Migration 198 is "the next migration that changes an `approval_request` function" (ADR-309:718 trigger (b)) | 198 shipped without the 180 P3s (CTO F25 moved them here) | 199 discharges them |
| "the 189 down's `[[:<:]]` gets a reason comment" | Reason is CTO F35 of PR-1 (`specs/archive/20261129-152754-feat-one-shot-credential-broker-core-pr1/decision-challenges.md:74`): no backslash byte anywhere in the file | Comment cites F35 and itself contains no backslash |
| Rollback doc step 4 "Remove the migration record"; ADR-309:262 step (d) deletes 180's ledger row | Both predate the migration-immutability gate (`apps/web-platform/scripts/lint-migration-immutability.sh`, #8583): a migration on main cannot be removed, so a deleted ledger row re-applies it on the next release | Superseded by an appended ADR-309 addendum and a rewritten step 4 |

## Research Insights

### Premise Validation

Checked 2026-12-09 against origin/main 2cd4506ee2. Stale premise caught mid-plan: the brief-derived claim that no disclosure covers approval inbox-row retention was false; `docs/legal/privacy-policy.md:356` (mirror `plugins/soleur/docs/pages/legal/privacy-policy.md:365`) covers it, which moved the settle fix out (H9). #11637, #9842 and #11534 are OPEN; PR #13798 is this branch's draft. The collision pre-check found only #13798 for #11637 and nothing for #11534. The PR-3b worktree (`feat-credential-broker-pr3b-11637`) carries a plan only (4 commits, one file) and prescribes no migration and no edit to the five cast sites, so there is no ordinal or file race with it. Ordinal 199 is free on every origin ref and worktree. Held: migrations 180 and 189 up files are frozen and on main; their `.down.sql` files are editable (`lint-migration-immutability.sh:26-28` exempts `*.down.sql`; `run-migrations.sh` never applies them). Stale: `nounFromSingleUse` (gone), "six casts" (five), "12-column select x2" (14 and 13, different by design), "`viewerRole` read x2" (two different queries). The original #11289 review text behind the three migration-180 P3 phrases is not persisted anywhere (searched the archived hitl spec, plan, learnings, PR #11289 body and comments); their meaning is reconstructed from the code below and ruled by the CTO.

### What each migration-180 P3 means, from the code

- **Inbox settle fyi on decided rows.** `approval_request_inbox_settle` (`180_approval_request.sql:413-439`): mode `acted` sets `acted_at`, `read_at`, `status='read'` and leaves `severity='action_required'`; mode `fyi` sets `severity='info'` where `severity='action_required'`, with no `acted_at` predicate. Callers of `fyi`: `sweep_approvals` expiry loop (expires `pending` AND `approved` rows), `anonymise_approval_request` (expires the user's `pending` AND `approved` rows), and in 198 the `create_approval_request` stale path and the `decide_approval` expired-at-decide path. An approved row was already settled `acted`, so its later unconsumed expiry demotes an acted item to `info`. Inbox retention (`122_inbox_item.sql:246-253`, pg_cron `inbox_item_retention`) deletes rows older than 90 days where `status='archived' OR severity='info'`; so today an approved-then-expired approval's inbox row is purged at 90 days while consumed / rejected / revoked ones are kept until archived. UI effect is nil: `lib/inbox-severity.ts` `outstanding` = `action_required AND acted_at IS NULL`, and the row renders approval state from enrichment.
- **`lock_timeout` on 180's items.** 180 set no `lock_timeout` (its `inbox_item` CHECK swap and table create). 189 (`SET LOCAL lock_timeout = '5s'`, line 28) and 198 (line 41) set their own; 198's down uses `BEGIN; SET LOCAL lock_timeout = '5s'; ... COMMIT;` with an `APPLY WITH` line. 180's down (hand-run only; DROP TABLE + `inbox_item` CHECK swap, both ACCESS EXCLUSIVE) has neither.
- **Anonymise return count.** `anonymise_approval_request` (`180:961-1012`) returns `affected + deleted`; a row anonymised by the UPDATE and then deleted with the memberless personal workspace is counted twice. The only caller (`server/account-delete.ts:1522-1525`) destructures only `error`; no test asserts the count (`test/account-delete.test.ts:934-944`). The integration row `test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts:582-596` asserts `1` for a team-workspace member and stays true.

### Relevant files

- Migrations: `apps/web-platform/supabase/migrations/180_approval_request.sql` (+ `.down.sql`), `189_approval_request_credential_vend.down.sql`, `198_approval_request_vend_surfaces.sql` (+ `.down.sql`); verify: `apps/web-platform/supabase/verify/180_approval_request.sql` (definer / search_path / grant rows for `approval_request_inbox_settle` at :227-235 and `anonymise_approval_request` at :191-207, by `regprocedure`), `verify/198_*.sql` (precedent for a 199 sentinel).
- Shape tests: `test/approval/migration-180-approval-request.test.ts` (reads 180's file only; `settleIssues` at ~:718 pins 180's fyi WHERE; down header "NOT A HOT ROLLBACK" in the first 8 lines at :651), `test/supabase-migrations/198-approval-request-vend-surfaces.test.ts` + `198-body-edits.ts` (precedent: the new body equals the 180 body plus a reviewed edit list), `test/supabase-migrations/189-approval-request-credential-vend.test.ts` (pins the 189 down's EXECUTABLE text; comments are free).
- Integration: `test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts`, run by `.github/workflows/rls-authz-fuzz.yml` on any `supabase/migrations/**` or `test/rls-fuzz/**` change.
- Mutation battery: `test/approval-guard1-mutation.test.sh` (content-anchored `E(a, r, count=1)`; `--check-anchors` at :120/:135/:856-863). Anchors this PR moves: G1-GD26 (:615, `createServiceClient() as unknown as ApprovalRpcClient` in `gate.ts`), G1-D2a/D2b (:557-558, `export const APPROVAL_STATUSES =`), G1-5l (:528, `if (isObj(d) && d.consumed === true)` in `service.ts`), G1-1f (:529).
- Adapter targets: `server/approval/service.ts:36-45` (`RpcResult`, `ApprovalRpcClient`), `:86` (`isObj`); `isObj` copies at `reattach.ts:57`, `gate-flow.ts:146`, `view-model.ts:55`; `decide/route.ts:33` `UUID_PATTERN` vs `lib/is-uuid.ts`; status sets `service.ts:19` `APPROVAL_STATUSES` and `lib/approval-wire.ts:21` `APPROVAL_WIRE_STATUSES`, parity `test/approval/wire-parity.test.ts:28`; the shown-hash-only-when-non-null rule `server/approval/decide.ts:69-74`, tests `test/approval/service.test.ts:335-341`, `test/server/approval-decide-route.test.ts:173-174`.
- Docs: `apps/web-platform/docs/migration-rollback.md` (107 lines; "no automated down-migrations" at :8-9; step 4 at :47-55; a dangling pointer to a nonexistent "break-glass note in 'Rollback Procedure' above" at :67-69); `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md` (rollback section :247-264, 189 order :717, trigger (a) :718 and :730).
- Same cast pattern outside approval (`LegalRpcClient`, `server/legal-acceptance/service.ts:27`, four route casts): out of scope, noted only.

### Institutional learnings applied

- `knowledge-base/project/learnings/2026-11-29-an-unmerged-migration-is-frozen-once-the-dev-lane-applied-it.md`: the 199 up file freezes once the dev lane applies it; write it once, RED shape test first; fixes after that go to the down, verify and docs.
- `2026-12-07-a-shape-row-anchored-on-the-effect-cannot-see-its-guard-disabled.md`: mutation rows for 199 anchor the condition (`acted_at IS NULL`, the overlap term) together with the effect.
- `2026-11-08-a-credentialed-helper-must-run-its-verified-copy-and-a-refactor-strands-the-batteries-that-guard-it.md` and `2026-07-16-a-mutation-battery-only-covers-what-you-mutate.md`: moving the casts strands G1-GD26 and the status/isObj anchors; re-drive `--check-anchors` and give the adapter its own row.
- `2026-07-20-adding-a-second-copy-of-a-guarded-literal-disarms-the-first.md`: the adapter must not add a second copy of a guarded literal; count occurrences origin/main vs HEAD.
- `2026-05-06-supabase-default-privileges-defeat-revoke-from-public.md`: re-state `REVOKE ALL ... FROM PUBLIC, anon, authenticated, service_role` (and the `service_role` grant on anonymise) after each `CREATE OR REPLACE`; verify by catalog, not by text: verify/180:191-207 re-checks the grants and definer on every release (`CREATE OR REPLACE` keeps the oid), and the 1.1 shape test pins the restated text.
- `2026-07-18-rls-initplan-wrap-breaks-verify-sentinels-and-dev-prod-policy-divergence.md`: verify/199 carries one presence row and exactly one `prosrc` predicate row for the fix; the `pg_proc` attributes stay with verify/180.
- `2026-05-31-worm-bypass-migration-comment-literal-trips-comment-stripped-test.md`: no retired symbol inside a SQL string literal.
- `2026-04-27-cc-soleur-go-cleanup-six-fix-bundle.md` (rule `cq-pg-security-definer-search-path-pin-pg-temp`): `SET search_path = public, pg_temp` on both bodies.
- `2026-05-30-migration-number-collision-and-stale-plan-current-state.md`: re-probe 199 at the last rebase (origin refs, worktrees, dev ledger).

### Property List (Phase 0.6b)

- P1. (Revised by H9/H10.) An expired approval's inbox item, decided or not, becomes an info item, as the published Privacy Policy says; this PR pins that and does not change it.
- P2. A hand-run 180 down (ACCESS EXCLUSIVE on `inbox_item` and `approval_request`) fails fast on lock contention instead of queueing readers; 199 and its down carry the same `lock_timeout` for consistency (199's `CREATE OR REPLACE` takes no table lock).
- P3. `anonymise_approval_request` returns the number of distinct approval rows it anonymised or deleted, and its erasure effect (scrub, null the user columns, delete a memberless personal workspace's rows and inbox rows) is unchanged.
- P4. One section of the rollback doc gives the order for a production down and says: keep the migration file and its ledger row; the approval down headers and ADR-309 point to it rather than restating it.
- P5. No non-test source casts a Supabase client to `ApprovalRpcClient`; the run-time narrowing is `toApprovalRpcClient`. A bare client passed to a service function still type-checks, since the type is structural (CTO H13, #13817).
- P6. Each approval-local helper that the code uses in several copies has one definition, where the copies have the same meaning.
- P7. A tool-call decide still sends exactly `{p_id, p_decision}` (the shown hash only when non-null).

### Cut List (Phase 0.6b)

- `nounFromSingleUse` consolidation -> P6 -> already gone on main (structured `noun` field).
- Merging the two select lists -> P6 -> not a duplicate: the inbox list omits `requested_by_user_id` by design (data minimisation of the inbox feed).
- Merging the two role reads -> P6 -> not a duplicate: owner gate vs requester label are different queries.
- Single-sourcing the status set -> P6 -> the two copies are by design (`lib/approval-wire.ts:4-6`, client-safe) and `test/approval/wire-parity.test.ts:28` already enforces equality (CTO H6); stays open on #11534.
- Folding the two inline 64-hex checks into `APPROVAL_SHA256_HEX_RE` -> P6 -> different values with different meanings (CTO H6).
- Re-creating `approval_request_inbox_settle`, `sweep_approvals` or `decide_approval` in 199 -> P1 -> held out by H9/H10; the published policy describes today's behaviour.
- A new Sentry op or alert for the count -> P3 -> the caller discards the integer; the existing `art17-approval-anonymise-failed` alert covers the failure path.

### Value-proposition measurement (Phase 0.6c)

Not applicable: the PR's case is correctness and pre-flip hygiene (CTO F25), not a cost saving.

### External research

Skipped: strong local precedent (migrations 189 and 198, their shape tests and verify files) covers every mechanism. Functional-overlap discovery returned only generic Supabase migration guidance (nothing applicable, nothing installed). Postgres fact relied on: `CREATE OR REPLACE FUNCTION` keeps the owner and ACL and re-assigns `SECURITY DEFINER` / `SET` clauses from the new text (PostgreSQL docs, CREATE FUNCTION, "Notes"); the plan still re-states REVOKE/GRANT and verify/199 asserts the live ACL.

## Decisions (rulings)

Every fork is ruled in `knowledge-base/project/specs/feat-one-shot-credential-broker-housekeeping-11637/decision-challenges.md` (rows H1-H11): CTO agent for technical forks, CLO agent for H9, CPO agent sign-off H11. Headline: migration 199 replaces only `anonymise_approval_request` (H3, H10); the inbox-settle change is held out (H9); rollback order is "revert PR merged and past verify-migrations, then downs by hand in reverse order 199, 198, 189, 180, keep every ledger row" (H5); one wrapper adapter, minimal duplicate scope (H6, H7).

## Open Code-Review Overlap

4 open code-review issues mention `server/ws-handler.ts`: #2191 (session timers), #2961 (repo_url immutability trigger), #3243 (cc-dispatcher decomposition), #3374 (slot_reclaimed frame). **Acknowledge** all four: different concerns; this PR changes two cast expressions in that file and nothing they track. No open code-review issue names any other planned file (checked migrations 180/189, migration-rollback.md, ADR-309, the five cast files, the battery, `anonymise_approval_request`, `ApprovalRpcClient`, `isObj`).

## Implementation Phases

Work in this worktree (fresh off origin/main; never the main checkout, whose `.mcp.json` has unrelated local changes). Tests first in every phase (`cq-write-failing-tests-before`). Applied plan-review findings are marked [PR-n] (see `## Plan Review Log`).

### Phase 0 — re-probe

0.1 Re-probe ordinal 199 at the start and at the last rebase: every `origin/*` ref, every worktree under `.worktrees/`, and the dev ledger read path (`apps/web-platform/scripts/dev-ledger-parity.sh`). If taken, use the next free ordinal and sweep this plan, tasks.md and every AC that names 199.

### Phase 1 — migration 199 (H2, H3, H4, H10, H11.3)

1.1 RED shape test, `apps/web-platform/test/supabase-migrations/199-approval-request-anonymise-count.test.ts`, plus `199-body-edits.ts` (follows the 198 precedent). It asserts:
- 199's `anonymise_approval_request` body equals 180's body (read from `180_approval_request.sql`) plus exactly the listed edits. The edit list includes removing 180's `GET DIAGNOSTICS affected = ROW_COUNT;` if the count moves into a CTE, because a leftover one would count the SELECT's single row [PR-5].
- The body still contains, verbatim, the strings that `verify/180_approval_request.sql:278-279` checks on every release: `DELETE FROM public.approval_request WHERE workspace_id = p_user_id`, the memberless `NOT EXISTS (SELECT 1 FROM public.workspace_members ...)`, and `app.approval_erase` [PR-3]. Rewriting the DELETE would block every prd deploy, and the frozen 199 could not be corrected.
- `SET LOCAL lock_timeout = '5s'` comes before the first `CREATE`, and the up has no top-level BEGIN/COMMIT.
- `SECURITY DEFINER` and `SET search_path = public, pg_temp`. 180's `REVOKE ALL ... FROM PUBLIC, anon, authenticated, service_role` and `GRANT EXECUTE ... TO service_role` are restated.
- The signature (`p_user_id uuid`) and `RETURNS integer` are unchanged, so the running app keeps calling it [PR-10].
- 199 defines no other function, and the body has no `legal_acceptance` text (`verify/184:149-150`).
- The down restores 180's body verbatim inside exactly one `BEGIN;` ... `COMMIT;`, with `SET LOCAL lock_timeout = '5s'`, an `APPLY WITH:` header line and the REVOKE/GRANT restated.
- 199 (up and down) does not contain `approval_request_inbox_settle` (H9/H10: the settle helper stays 180's). No `\r` anywhere.

1.2 RED live-database rows. Add them to the EXISTING `apps/web-platform/test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts` (same harness, same workflow trigger), and set its executed-not-skipped floor in `.github/workflows/rls-authz-fuzz.yml` (currently `numPassedTests >= 29`, below the file's 33 cases today) to the file's new case count, 33 plus the cases added here [PR-4, sharp-edges]. Cases:
- **(F1) Erasure parity fixture** (CPO H11.3, spec-flow gaps 1 and 3). In a memberless personal workspace: one row the user requested. In a team workspace: one row the user requested, one row another member requested that the user only decided, and one pending row the user requested.
  - Afterwards, no row holds the user's id in `requested_by_user_id`, `decided_by` or `revoked_by`.
  - The team rows the user requested have `canonical_action` NULL. The decided-only row keeps its `canonical_action` and the other requester's id.
  - The pending row ends `expired` with `expired_at` set, and its inbox item ends `severity='info'`.
  - The personal row and its `approval_required` inbox rows are gone.
  - The return is 4, the number of distinct rows (180 returns 5).
  - *Construction* [deepen data-integrity]: the file's `seed()` workspace `ws` is the owner's personal workspace with members added, and a plain `member` cannot decide (`decide_approval` returns 42501). So the user under test is `owner2`. Create a conversation and its row in owner2's personal workspace, then delete owner2's own membership row to make it memberless. Give each team row its own action hash, because `approval_request_live_uniq` allows one live row per (conversation, hash).
  - *Expected arithmetic* (confirmed by the data-integrity review): `affected` = 4, `v_overlap` = 1, `deleted` = 1, return 4. 180's `affected + deleted` returns 5.
- **(F2) Personal workspace that still has a member** (spec-flow gap 2). The user requested one row there. The function returns 1 and deletes nothing, so the overlap is subtracted only inside the memberless branch.
- **(F3) Re-run** (spec-flow gap 4). A second call for the same user returns 0 and raises nothing.
- **(F4) H10 disclosed-behaviour pin.** An approved row whose inbox was settled `acted`, then expired by `sweep_approvals()`, ends `severity='info'` with `acted_at` set. An un-acted pending row expired by the sweep ends `severity='info'` with `acted_at` NULL. (The Gate C-5 PR flips the first half if it changes the rule.) *Construction* [deepen data-integrity]: each scenario runs in one rolled-back transaction, so `now()` is frozen and `sweep_approvals()` runs over the whole database (`LIMIT 500 ORDER BY expires_at`, SKIP LOCKED). Forge `expires_at = now() - interval '1 second'` with an earlier `created_at` (CHECK `expiry_after_create`), and assert only the forged rows' state, never the sweep's returned counts.
- The existing AC-A18 row stays as is and still returns 1.

Run these on the throwaway local Supabase of `rls-authz-fuzz.yml`, by a workflow_dispatch on the branch, before the dev lane applies 199. Never run them on dev first.

1.3 GREEN: write `apps/web-platform/supabase/migrations/199_approval_request_anonymise_count.sql` ONCE; it freezes when the dev lane applies it. It holds:
- `SET LOCAL lock_timeout = '5s'` as the first statement after the header, then the header's `-- Transaction wrapping: NO top-level BEGIN/COMMIT` line, matching 198:39-41 and 189:26-28 [deepen precedent-diff];
- a precondition DO block (`to_regprocedure('public.anonymise_approval_request(uuid)')` IS NULL -> `RAISE EXCEPTION 'Precondition failed: migration 180 ... must be applied before 199'`, the 198:47 shape);
- `CREATE OR REPLACE FUNCTION public.anonymise_approval_request(p_user_id uuid) RETURNS integer` with the distinct count. Kieran confirmed the arithmetic: put the anonymise `UPDATE ... RETURNING workspace_id` in a CTE that yields `affected` and `overlap = count(*) FILTER (WHERE workspace_id = p_user_id)`. The memberless branch returns `affected - overlap + deleted` and the other branch returns `affected`. H3 leaves the style free, but two points are fixed [deepen data-integrity]. The overlap can only come from the scrub UPDATE's `RETURNING workspace_id`: a later SELECT cannot find those rows, because their user columns are already NULL. Name the variable `v_overlap`, declared next to 180's `affected integer;` / `deleted integer := 0;`. Keep the `PERFORM set_config('app.approval_scrub' ...)` / `('app.approval_erase' ...)` statements as separate statements outside the CTE, exactly where 180 has them. 180's lines after the UPDATE are `GET DIAGNOSTICS affected = ROW_COUNT;` and, after the DELETE, `GET DIAGNOSTICS deleted = ROW_COUNT;`. The first is replaced by the CTE's count, and the second stays;
- a header comment naming the fix, #11534 and the pointer to the rollback doc section;
- the REVOKE/GRANT.

The down is `199_approval_request_anonymise_count.down.sql`: 180's body verbatim, in the 198-down shape (header ending `-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 199_approval_request_anonymise_count.down.sql`, then `BEGIN;`, `SET LOCAL lock_timeout = '5s';`, the body, then 180's REVOKE/GRANT restated as the 198 down does after each restored function, then `COMMIT;`), with the same pointer [deepen precedent-diff].

1.4 `apps/web-platform/supabase/verify/199_approval_request_anonymise_count.sql` [PR-2, PR-8], two rows only. verify/180:191-207 already checks definer, search_path and grants by `regprocedure` on every release, and `CREATE OR REPLACE` keeps the same oid.
- (i) `to_regprocedure('public.anonymise_approval_request(uuid)') IS NOT NULL`. This row kills a missing or re-signatured function.
- (ii) A `prosrc` predicate for the fix: the body contains the overlap term chosen in 1.3 and does not contain `affected + deleted`. This is the live-catalog proof the prd function is the fixed one.

1.5 Mutation battery (`apps/web-platform/test/approval-guard1-mutation.test.sh`), with G199 rows anchored on condition plus effect (learning 2026-12-07):
- restore `affected + deleted`, killed by 1.1 and 1.2 F1;
- drop the overlap `FILTER`, killed by 1.1 and 1.2 F1, not F2 [PR-6];
- subtract the overlap outside the memberless branch, killed by 1.2 F2;
- remove the scrub UPDATE (CPO H11.3), killed by 1.2 F1;
- remove the memberless DELETE (CPO H11.3), killed by 1.2 F1 and verify/180:278.

No battery can run the rls-fuzz file (`approval-guard1-mutation.test.sh:310`), and every row needs a local test file with a `FLOOR[...]` entry or the run halts (`HALT: no control floor`). So every G199 row names the 199 shape test as its killer (body equality catches each of the five edits); the rls-fuzz rows F1-F2 are the behavioural second line, not the battery's killer [sharp-edges]. Add `FLOOR` entries for `test/supabase-migrations/199-approval-request-anonymise-count.test.ts` and `test/approval/rpc-client.test.ts`, raise `MIN_MUTANTS` (422 today) by the rows added, and `--check-anchors` must report zero stale rows.

1.6 180 down (H2; transaction shape amended by CTO H14). Split it into two transactions, each `BEGIN; SET LOCAL lock_timeout = '5s'; ... COMMIT;`: tx1 (order per CTO H14a) refuses while a later migration is applied or an unexpected inbox source exists, drops the RPCs, deletes the `approval_required` inbox rows, re-adds `inbox_item_source_check` `NOT VALID`, and LAST drops the table (its FK triggers also briefly lock `public.users` and `public.workspaces`, held only until the immediate COMMIT) and the guard function; tx2 runs `VALIDATE CONSTRAINT` (SHARE UPDATE EXCLUSIVE: blocks neither reads nor writes, I/O-heavy, so off-peak). If tx2 fails (a straggler row), re-run the whole file. Add an `APPLY WITH: psql -v ON_ERROR_STOP=1 -f 180_approval_request.down.sql` line. In the header:
- keep "NOT A HOT ROLLBACK" within the first 8 lines (`migration-180-approval-request.test.ts:651`);
- add the pointer to the rollback doc section;
- label the ledger-row delete sentence "DEV reset only" [PR-9].

Keep every DROP the 180 shape test asserts (`migration-180-approval-request.test.ts`, the down-file DROP assertions), and extend that test with the two-transaction and lock_timeout assertions.

### Phase 2 — rollback docs (AC-A12, H5)

The order lives in ONE place, the new section of `migration-rollback.md`. Every approval down header (180, 189, 198, 199) and the ADR-309 addendum carry a one-line pointer to that section heading, not a copy of the text [PR-7, CTO devex P2].

2.1 `apps/web-platform/docs/migration-rollback.md`:
- **(a) Opener.** Reword it: the runner never applies `*.down.sql` (`scripts/run-migrations.sh`, and the exemption in `lint-migration-immutability.sh`). Down files are hand-run on prd, one file at a time, with `ON_ERROR_STOP=1`; each file sets its own transaction boundaries (the 180 down is two transactions, H14). On dev, `dev-ledger-reconcile.yml` runs a closed-unmerged PR's paired down automatically.
- **(b) Step 4.** Replace it: for any migration on main, KEEP the file and its `_schema_migrations` row. Deleting the row re-applies the migration on the next release, and the immutability gate forbids removing the file. To go forward again, write a new migration at the next free ordinal. Deleting a ledger row is a DEV-reset step only.
- **(c) New section, "Approval-request migrations (180, 189, 198, 199)"** [CTO devex P1, spec-flow 8-10, arch P1/P2]:
  - **Step 0.** The production rollback is a flag OFF (`credential-broker`, then `approval-queue`), and the schema stays. The downs exist only to fully revert the feature.
  - **The order sentence**, the one source: "Merge the PR that reverts the app code and deletes the matching verify files; once its release has passed verify-migrations, hand-run the downs in reverse order from the newest applied, stopping at the target (199, 198, 189, 180), keep every ledger row, and reload the PostgREST schema cache."
  - **How to hand-run.** Use `doppler run -p soleur -c prd -- psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f <file>`, run from the repo checkout. No SSH (`hr-no-ssh-fallback-in-runbooks`). Rehearse on dev first. A `lock_timeout` failure rolls the whole file back, so re-running it is safe.
  - **A table**, one row per migration, with columns for what the down refuses or drops, which verify files the revert PR deletes, the safe stop point, and notes:
    - **199:** restores 180's anonymise; no data effect; delete verify/199; safe to stop after it alone.
    - **198:** refuses while a vend row exists. Data effect: it drops `notify_sent_at` and `shown_action_sha256` (`198 down:439-440`) from every row, vend or not [deepen data-integrity]. app rollback before the 198 down; delete verify/198 and keep verify/180. This keeps the 198-alone case its header already describes, distinct from the full chain [arch P2].
    - **189:** refuses while a vend row exists. If it refuses after the 198 down has succeeded, stop at 198; that state is consistent. Delete verify/189.
    - **180:** NOT a hot rollback. The data snapshot is taken before the FIRST down of the chain (199), not here, because the 198 down has already dropped two columns by this point (see the dump handling below). It runs as two transactions (CTO H14): the first does the brief ACCESS EXCLUSIVE work, adds the CHECK `NOT VALID`, and drops the table last (CTO H14a), committing at once; the second VALIDATEs under SHARE UPDATE EXCLUSIVE, which blocks neither reads nor writes, so the off-peak note is for I/O only [deepen data-integrity; superseded the earlier one-transaction shape, whose VALIDATE blocked inbox reads for a full scan]. It breaks account deletion if the app is live. Delete the verify/068 edits and verify/180, and delete (a `to_regprocedure` conversion reads bad=1 once the function is gone) the `anonymise_approval_request` row of `verify/184_legal_acceptance.sql:149-150`, which casts with a bare `::regprocedure` and would ERROR, blocking every release [arch P1].
  - **Data snapshot handling for a full revert** (CLO ruling H12, 2026-12-09, after the data-integrity deepen review):
    1. Take the snapshot only when a restore is really planned, and take it before the first down of the chain. It covers `approval_request` plus the `approval_required` inbox rows, via `\copy (SELECT ... WHERE source='approval_required')` for the inbox, because pg_dump cannot filter rows.
    2. Keep it encrypted at rest, never in the repo, a ticket or chat, with one named owner (the engineer running the downs).
    3. Delete it within 30 days or on restore, whichever comes first.
    4. To restore, use `session_replication_role = replica` (or `pg_restore --data-only --disable-triggers`). The `approval_request_guard` INSERT branch rejects non-pending rows, so an ordinary restore fails. Right after the restore:
       - re-run the 30-day action-text scrub;
       - re-apply every account deletion processed since the snapshot (`anonymise_approval_request` for each erased user id), taking the ids from a durable deletion log. If no such log exists, delete the snapshot and do not restore;
       - re-insert inbox rows only for users who still exist.
    5. The revert PR keeps account-delete step 5.16. It treats only the undefined-function error (42883 / PGRST202) as success, mirrored to Sentry through `reportSilentFallback`, so erasures between the revert release and the down are not skipped and real failures still abort.
  - **The failure case "verify-migrations fails after 199's migrate committed"** [spec-flow 10]: deploy is blocked and prd runs the new function under the old app, which is compatible because the signature is unchanged. Recovery is a forward fix at the next ordinal, or the 199 down plus deleting verify/199 in the revert PR.
- **(d)** Fix the dangling "break-glass note in 'Rollback Procedure' above" pointer.
- **(e) Rehearse before writing the table** [sharp-edges]: on the throwaway rls-fuzz Supabase (no vend rows), hand-run the full chain 199 -> 198 -> 189 -> 180 with the doc's recipe, then run the verify set minus the files the table says to delete and confirm bad=0 (and no ERROR). Write the table from what that run showed.

2.2 `189_approval_request_credential_vend.down.sql` header:
- add the pointer to the 2.1 section;
- add a comment above the regex: "POSIX word boundaries, so this file holds no backslash byte (CTO F35, PR-1 decision-challenges)". The comment itself must contain no backslash.
- The executable text stays unchanged (`189-approval-request-credential-vend.test.ts` pins it).

2.3 The `198_approval_request_vend_surfaces.down.sql` header gains the pointer. Its existing order text stays, since it is the 198-alone case.

2.4 ADR-309: append `## Addendum — 2026-12-09 (Ref #11637, Ref #11534): rollback order, migration 199, the approval RPC adapter` before `## Diagram`. No earlier text is edited. It covers:
- **(a)** It supersedes the WHOLE 180 schema-down list (a)-(e) at ADR-309:259-264 (deploy the previous image first, delete the ledger row, revert verify edits after the down) and the "revert PR that removes migration" alternative. These conflict with the immutability gate and with the new order [arch P1]. It points to the doc section and names the full verify set: 068 edits, 180, the 184 anonymise row, 189, 198 and 199. The DEV-reset sentence stays, DEV only.
- **(b)** 180's applied up file stays without a `lock_timeout`; the 180 and 199 downs now set their own (transaction shape: the doc section).
- **(c)** Trigger (a) of the 2026-11-19 and 2026-12-07 addenda is discharged by `server/approval/rpc-client.ts` and Guard 1.
- **(d)** "fyi on decided rows" moves to the Gate C-5 PR (H9/H10). The checklist that PR must ship lives in one place, the approval-queue entry of `knowledge-base/legal/compliance-posture.md`; the ADR item is a pointer to it [arch P2; review simplicity P2].

The count fix and the status-set item are recorded in the PR body and the #11534 comment, not in the ADR [PR-7 simplicity].

### Phase 3 — one approval RPC adapter (AC-A16, H6, H7, H11.5)

3.1 RED:
- `apps/web-platform/test/approval/rpc-client.test.ts`, three rows only [arch P2]:
  - a fake whose `rpc` reads `this` still works through the wrapper (the method-call form is preserved);
  - a rejecting `rpc` rejects through the wrapper, never resolving to `{data:null,error:null}`;
  - the result object is returned by identity, and the name and args are forwarded exactly.
- `apps/web-platform/test/approval/rpc-client-single-narrowing.test.ts` (Guard 1).
- The existing route tests already cover forwarding and fail-closed behaviour through the client mock (`test/server/approval-decide-route.test.ts:141`, `:146-159`). After 3.2 they run through the adapter, so CPO H11.5's route condition is met by existing tests and no new route test is added [PR-simplicity 1].

3.2 GREEN: `apps/web-platform/server/approval/rpc-client.ts` exports `toApprovalRpcClient(client: { rpc(fn: string, args?: Record<string, unknown>): PromiseLike<RpcResult> })`, which returns `{ rpc: (fn, args) => client.rpc(fn, args) }`.
- **Zero narrowings.** Kieran ran `tsc --strict` against the installed supabase-js 2.99.2 and `@supabase/ssr`: the SSR, service and tenant clients assign structurally with no cast [PR-2 Kieran]. The wrapper exists for H7's runtime narrowing, not for the type checker.
- The client parameter is required. There is no default and no fallback to the service client (a fallback would change whose `auth.uid()` decides) [arch P2].
- Replace the five casts. At each site the expression passed to `toApprovalRpcClient(...)` is exactly the expression that was cast before (spec-flow 5):

  | Site | Expression |
  |---|---|
  | `decide/route.ts:52` | `supabase` |
  | `gate.ts:73` | `createServiceClient()` |
  | `cron-approval-expiry.ts:52` | `createServiceClient()` |
  | `ws-handler.ts:1824` | `supabase` (the lazy Proxy) |
  | `ws-handler.ts:2961` | `tenantDecide` |

- `decide.ts:69-74` is unchanged (P7; `service.test.ts:335-341` stays green).

3.3 Duplicates (H6 minimal):
- All four approval `isObj` copies (`service.ts:86`, `reattach.ts:57`, `gate-flow.ts:146`, `view-model.ts:55`) are byte-identical [PR-7 Kieran]. Fold them into a leaf module, `apps/web-platform/server/approval/is-obj.ts`, not into `service.ts`: `view-model.ts` is imported by the approvals landing page, and the leaf keeps `service.ts` out of the page's import graph. Keep the call spelling `isObj(` at every call site (G1-5l anchor).
- `decide/route.ts:33` `UUID_PATTERN` becomes `isUuid` from `lib/is-uuid.ts` (the same regex, case-insensitive).
- Left alone by design: the inline 64-hex checks, the two select lists, the two role reads, the status set, and `gate.ts:75`'s `as unknown as Promise<TenantLike>` (an owner-check client, not an `ApprovalRpcClient`; out of P5's scope).

3.4 Battery:
- Retarget G1-GD26 to `toApprovalRpcClient(createServiceClient())` with its invariant unchanged (the default gate client is the service client).
- Add one adapter row (mutant: `const { rpc } = client; return { rpc: (fn, args) => rpc(fn, args) }`, or the wrapper drops `args`), killed by 3.1.
- `bash apps/web-platform/test/approval-guard1-mutation.test.sh --check-anchors` must print `anchors: all N rows apply`.
- Before/after occurrence count of every guarded literal the new modules could duplicate (learning 2026-07-20): `git grep -c` on origin/main vs HEAD.

### Phase 4 — tracking and records (H8, H9)

4.1 `knowledge-base/legal/compliance-posture.md`, approval-queue Active Items row (line ~260): append one bracketed, dated entry conditioned on this PR's merge. It says:
- a time bound for decided approval inbox rows is owed (Art. 5(1)(e));
- re-evaluate at the merge checklist of the Gate C-5 legal PR (task 9.1), with a backstop of 2027-01-31, whichever comes first (CLO H9 re-pin, 2026-12-09; the old flag trigger already fired on 2026-11-09);
- the engineering carrier is #11534;
- the "fyi on decided rows" change, if made, ships only in the Gate C-5 PR together with the amended Privacy Policy sentence;
- the row's enabling gate is stale (the queue is ON everywhere) and is corrected in the Gate C-5 PR.

No `docs/legal/**` edit.

4.2 Comment on #11534, after the PR is pushed. It lists:
- **discharged here:** the anonymise count, lock_timeout on 199 and the 180 down, the cast adapter, `isObj`, the route UUID check;
- **moved to Gate C-5:** "fyi on decided rows" (H9/H10);
- **discharged earlier:** "sliding notify window", by 198;
- **obsolete:** `nounFromSingleUse`;
- **by design, not duplicates:** the 64-hex checks, the select lists, the role reads;
- **still open:** per-requester sub-cap, requester naming, poll back-off, `notifications.ts` bare catch, ws 42501 level, `bindFailed` level, the 4 shape-test survivors, status-set consolidation, and the decided-row inbox retention bound.

4.3 Comment on #11637: the Gate C-5 PR's added scope, the same checklist as ADR addendum (d).

4.4 PR #13798 body: `ship` rewrites the whole body, so the content goes in `knowledge-base/project/specs/feat-one-shot-credential-broker-housekeeping-11637/pr-body-notes.md`, which `ship` reads into the body [sharp-edges]. Its first line states that the merge applies migration 199 to production; it records the count fix and the status-set item, carries `Ref #11637` and `Ref #11534`, and has no `Closes`.

## Files to Create

- `apps/web-platform/supabase/migrations/199_approval_request_anonymise_count.sql`
- `apps/web-platform/supabase/migrations/199_approval_request_anonymise_count.down.sql`
- `apps/web-platform/supabase/verify/199_approval_request_anonymise_count.sql`
- `apps/web-platform/test/supabase-migrations/199-approval-request-anonymise-count.test.ts`
- `apps/web-platform/test/supabase-migrations/199-body-edits.ts`
- `apps/web-platform/server/approval/rpc-client.ts`
- `apps/web-platform/server/approval/is-obj.ts`
- `apps/web-platform/test/approval/rpc-client.test.ts`
- `apps/web-platform/test/approval/rpc-client-single-narrowing.test.ts`

## Files to Edit

- `apps/web-platform/supabase/migrations/180_approval_request.down.sql` (down files are editable; H2)
- `apps/web-platform/supabase/migrations/189_approval_request_credential_vend.down.sql` (comments only)
- `apps/web-platform/supabase/migrations/198_approval_request_vend_surfaces.down.sql` (header pointer only)
- `apps/web-platform/test/approval/migration-180-approval-request.test.ts` (180 down transaction assertions)
- `apps/web-platform/test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts` (F1-F4)
- `.github/workflows/rls-authz-fuzz.yml` (set the vend-surfaces executed floor to the file's new case count, 33 + added; no other change)
- `apps/web-platform/test/approval-guard1-mutation.test.sh` (G199 rows, G1-GD26 retarget, adapter row, floors)
- `apps/web-platform/app/api/approvals/[id]/decide/route.ts`
- `apps/web-platform/server/approval/gate.ts`
- `apps/web-platform/server/inngest/functions/cron-approval-expiry.ts`
- `apps/web-platform/server/ws-handler.ts` (two expressions)
- `apps/web-platform/server/approval/service.ts`, `reattach.ts`, `gate-flow.ts`, `view-model.ts` (`isObj` import)
- `apps/web-platform/docs/migration-rollback.md`
- `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md` (appended addendum)
- `knowledge-base/legal/compliance-posture.md` (one appended entry on the approval-queue row)

No SKILL.md, `apps/*/infra/**` or `docs/legal/**` file is edited, so `lint-skill-body-budget.py` and the description budget do not apply. The one workflow edit changes a single integer floor.

## User-Brand Impact

**If this lands broken, the user experiences:** (a) account deletion failing closed for every user (saga step 5.16 aborts if `anonymise_approval_request` raises, e.g. a 199 body that does not compile or loses its grant); (b) every Owner's Approve/Deny on the chat card, the approvals landing page and the WS path failing, and the 5-minute expiry sweep stopping, if the adapter wrapper breaks the `rpc` call; (c) a production migrate job failing (deploy blocked, no data change) if 199 does not compile or its `lock_timeout` fires, or a release blocked by verify/180:278-279 if 199 reshapes the DELETE text (pinned by the 1.1 shape test).

**If this leaks, the user's data is exposed via:** a rewritten `anonymise_approval_request` that loses its scrub UPDATE or its memberless DELETE leaves an erased user's ids and action text in `approval_request` (and the personal workspace's inbox rows), i.e. an Art. 17 erasure that silently fails for one user. An adapter that swallowed an RPC `error` as success would show an Owner "approved" for a decision the database refused.

**Brand-survival threshold:** single-user incident

**Rollback-time exposures (only in a deliberate full revert; `apps/web-platform/docs/migration-rollback.md`, section "Approval-request migrations (180, 189, 198, 199)"):**

- The H12 data snapshot is a copy of action text and user ids that later erasures never reach. Handled there: taken only when a restore is planned, encrypted at write time, deleted within 30 days, restored only for workspaces that still exist, with `anonymise_approval_request` called in the same transaction for every referenced user who no longer exists (ids are never nulled first, so the function can still find the rows), and erasures re-applied from a durable deletion log (no log, no restore).
- The 180 down drops `anonymise_approval_request`; an app still calling it fails every account deletion closed at step 5.16. Handled by the order rule (the app revert merges and releases before any down) and by the revert PR adding a 42883/PGRST202-as-success branch to step 5.16, mirrored to Sentry. That branch does not exist in `server/account-delete.ts` today (any RPC error aborts); the revert PR must add it.
- The 198 down drops `shown_action_sha256` and `notify_sent_at` from every row, vend or not: the record of which action an Owner was shown when approving, and the notification coalescing timestamps, are lost. Only in a full revert; take the snapshot before the 199 down if they must be restored.

**Pre-existing, not changed here:** inbox rows of consumed, rejected or revoked approvals are kept with no time bound (Art. 5(1)(e)). Set aside by CLO H9 because the published policy describes today's behaviour; re-checked at the Gate C-5 PR merge checklist or on 2027-01-31, whichever comes first (`decision-challenges.md` H9a).

- CPO sign-off: yes-with-conditions (H11); conditions are AC5, AC6, AC11 below. `soleur:engineering:review:user-impact-reviewer` runs at review.
- No UI or copy change, and no token-handling claim is added to any copy.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-309 with an appended addendum (Phase 2.4): it supersedes the whole 180 schema-down list (a)-(e) and the "revert PR that removes migration" alternative (both conflict with the migration-immutability gate and the new order), discharges the adapter trigger, and carries the Gate C-5 checklist. No new ADR: no new boundary, substrate or trust edge.

### C4 views

No C4 impact. Checked all three files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`): the actors and systems this PR touches are already modeled and no relationship changes. Human actors: the workspace Owner (`model.c4:102`) and the erased user (same actor). Containers / stores: `webapp` and `engine` (edges `webapp -> approvalStore` :745, `engine -> approvalStore` :746), `approvalStore` "Approval Requests" (:409-412), `operationalInbox` (:405-408, edge :738). External systems: Supabase only (already modeled; no new vendor, webhook or store). The adapter is an in-process TypeScript module (below C4 Component granularity in this model). No element description is falsified by this PR (the `approvalStore` text's "eight gated agent tools" and "24 h expiry" were already stale after 189/198; not this PR's change). `bash plugins/soleur/test/c4-count-parity.test.sh` on this tree: `ALL TESTS PASSED` (Failed: 0).

### Sequencing

Lands before PR-3b and before any `credential-broker` flip (CTO F25). The Gate C-5 PR owns the settle change if it changes the rule (H10 (b)).

## Observability

```yaml
liveness_signal:
  what: the web-platform-release migrate job applying 199, then verify-migrations running supabase/verify/199_approval_request_anonymise_count.sql (any bad=1 fails the deploy); after deploy, the existing account-delete and approval ops (art17-approval-anonymise-failed issue alert, approval decide/sweep ops) unchanged
  cadence: per release for migrate/verify; per account deletion for anonymise; every 5 minutes for the sweep (scheduled-approval-expiry Sentry cron monitor)
  alert_target: web-platform-release workflow run status (migrate/verify jobs); Sentry issue alert art17-approval-anonymise-failed; Sentry cron monitor scheduled-approval-expiry
  configured_in: apps/web-platform/supabase/verify/199_approval_request_anonymise_count.sql; apps/web-platform/server/account-delete.ts (reportSilentFallback on anonymise error); infra/sentry (existing alert and monitor)
error_reporting:
  destination: Sentry web-platform project (SENTRY_DSN) and the GitHub Actions run log
  fail_loud: 199's lock_timeout raises and fails the migrate job instead of queueing readers; verify/199 bad=1 fails verify-migrations; an anonymise error aborts the deletion saga with a Sentry op; an adapter error reaches the existing decide/sweep error paths unchanged (the wrapper passes the result through)
failure_modes:
  - mode: 199 blocked on a lock at deploy (unlikely - CREATE OR REPLACE FUNCTION takes no table lock; kept for parity with 189/198)
    detection: lock_timeout 5 s raises; the migrate job fails with the psql error in its log (layer 6, workflow-run log)
    alert_route: web-platform-release run failure status and its migrate-job log
  - mode: 199 catalog drift (function missing, the fix missing, or definer/search_path/grant lost)
    detection: verify/199 (presence, fix) or verify/180:191-207 (definer, search_path, grants) returns bad=1 in verify-migrations (layer 6, workflow-run log)
    alert_route: web-platform-release run failure; deploy blocked
  - mode: anonymise raises after 199 (account deletion aborts)
    detection: account-delete reportSilentFallback op (feature=account-delete op=anonymise-approval-request) to Sentry, release-tagged (layers 2 and 5)
    alert_route: Sentry issue alert art17-approval-anonymise-failed
  - mode: adapter breaks the rpc call (Approve/Deny or sweep fail)
    detection: existing decide-route / WS approval error ops and the sweep step error through reportSilentFallback (layer 2), release-tagged (layer 5); sweep failure misses the scheduled-approval-expiry check-in
    alert_route: existing approval issue alerts; Sentry cron monitor scheduled-approval-expiry goes missed
logs:
  where: app container stdout to journald, Vector to Better Stack (unchanged); GitHub Actions logs for migrate/verify
  retention: Better Stack retention of the web-platform source (existing); Actions log retention (repository default)
discoverability_test:
  command: git grep -l "anonymise_approval_request" -- apps/web-platform/supabase/verify/199_approval_request_anonymise_count.sql
  expected_output: "apps/web-platform/supabase/verify/199_approval_request_anonymise_count.sql"
```

## Encryption Posture

```yaml
at_rest:
  - store: supabase.prd (approval_request and inbox_item; no new table or column, function bodies only)
    mechanism: provider-managed:supabase-postgres-aes256
    evidence: ledger row `supabase.prd` in scripts/encryption-posture-ledger.json (attestation https://supabase.com/docs/guides/security)
    defends_against: physical-media compromise of the managed Postgres storage
    does_not_defend: a leaked service-role key, an RLS bypass, or any read through a legitimate connection; WAL and backups keep pre-erasure row versions until their own retention (ADR-309 "Retention and WAL")
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable: tracked in #6911 (ledger row); no customer-side probe of provider disk encryption"
# No new connection: the adapter wraps the existing server -> Supabase clients (service, tenant, SSR) unchanged.
in_transit: []
```

## Guard Contract

### Guard 1 — single approval-client narrowing (`test/approval/rpc-client-single-narrowing.test.ts`)

**Property.** No tracked non-test `.ts`/`.tsx` source file under `apps/web-platform/` (not only `server/` and `app/`: `lib/`, `components/`, `hooks/`, `scripts/`, `middleware.ts` and `instrumentation.ts` too) narrows a value to the approval RPC client type by a cast; `server/approval/rpc-client.ts` itself contains no `as` cast at all.

**Assembly.** The chokepoint is the file walk, not a list of today's five sites: every tracked `.ts`/`.tsx` file under `apps/web-platform/` (`git ls-files`, excluding `test/`, `e2e/` and `*.test.*`), comments stripped with `stripComments` from `apps/web-platform/test/approval/source-scan.ts` [CTO devex P1]. Two forms: a cast whose target type text is `ApprovalRpcClient` (`as ApprovalRpcClient`, `as unknown as ApprovalRpcClient`), and, in `rpc-client.ts` only, any `as` cast. Type annotations such as `client: ApprovalRpcClient` are not narrowings and are not matched [CTO devex P2]. The call-argument form of the first draft is dropped: it false-positives on `ws-handler.ts:1826` (`createRequesterLabeler(() => supabase as unknown as RequesterQueryClient)`) and on payload casts [Kieran P1, CTO devex P1, simplicity 3].

**Mutation matrix.**

| # | Edit | Expected |
|---|---|---|
| M1 | Restore `createServiceClient() as unknown as ApprovalRpcClient` in `gate.ts` | RED, names gate.ts |
| M2 | Add `x as ApprovalRpcClient` in a new file under `app/` that the walk must discover | RED, names the new file |
| M3 | Own dispatch: point the walk at an empty or wrong root | RED via the floor (scanned files >= 300; there are about 693 under `server/` and `app/` alone today) and the presence of `rpc-client.ts` in the walk |
| M4 | Second member: a compliant first file, then a second violating file later in walk order | RED, both reported |
| M5 | Add `as unknown as` inside `rpc-client.ts` | RED |

**Harness rows.** Checked once during work, not kept as permanent tests [simplicity 7]: replace the matcher with one that never matches and confirm M1 stays green, which shows the harness is live; and confirm the must-PASS input `ws-handler.ts:1826` (a cast to another type) passes on the finished tree.

**Anchor.** The allowlist (none) and the floor live in the test and change only in a reviewed diff. AC7's `git grep` is the independent outside check.

### Guard 2 — migration 199 (`199-approval-request-anonymise-count.test.ts`, `199-body-edits.ts`, `verify/199_*.sql`, rls-fuzz F1-F3, battery G199 rows)

**Property.** The live `anonymise_approval_request` is 180's body plus exactly the reviewed count edits, still contains the substrings verify/180 pins, and returns the distinct row count without changing what it erases.

**Assembly.** One function, three layers:
- the SQL text of 199's up and down (body equality against 180's applied text, plus the verify/180:278-279 substrings);
- the live catalog after apply (verify/199's two rows and the existing verify/180 rows);
- behaviour (rls-fuzz F1-F3).

180 is frozen by the immutability gate, so the 199 file is the only path that changes the function in this PR.

**Mutation matrix.**

| # | Edit | Expected |
|---|---|---|
| M1 | Restore `RETURN affected + deleted;` | RED: body equality, verify/199 row (ii), F1 |
| M2 | Drop the overlap `FILTER` | RED: body equality, F1 (F2 cannot see it) |
| M3 | Subtract the overlap outside the memberless branch | RED: body equality, F2 |
| M4 | Remove the scrub UPDATE | RED: body equality (battery killer), F1 |
| M5 | Remove the memberless DELETE | RED: body equality (battery killer), shape-test substring, F1, verify/180:278 |
| M6 | Reorder: `SET LOCAL lock_timeout` after the `CREATE OR REPLACE` | RED: shape test |
| M7 | Own dispatch: wrong signature in 199 | RED: verify/199 row (i), shape-test signature check |
| M8 | Second member: an unlisted edit after a listed one in the body | RED: body equality |

**Harness rows.** Checked once during work: make the body comparison compare 199 to itself and confirm M1 is no longer caught, which shows the comparison is live. Must-PASS: a reflowed header comment in 199 passes, because comments are stripped and the comparison covers the function body only.

**Anchor.** The "from" side of every body edit is 180's applied text on main, which the immutability gate forbids changing. verify/199 and verify/180 read the live catalog, which no diff edits. The battery rows (Phase 1.5) and the G1-GD26 retarget are checked by `--check-anchors` (zero stale) and the CI `test-webplat-mutations` lane. The separate Guard 3 section of the first draft is folded in here [DHH 3].

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Mig-180 P3s (inbox settle fyi, `lock_timeout` on 180 items, anonymise count)" [brief / archived tasks.md 8.1] | Phase 1 (anonymise count, lock_timeout on 199 and the 180 down); inbox settle fyi: rls-fuzz F4 pins today's behaviour | mapped (inbox settle fyi change descoped — justification: CLO ruling H9, the published Privacy Policy describes today's behaviour and this PR may not edit docs/legal; it moves to the Gate C-5 PR, H10) |
| 2 | "rollback docs for 189/198" [brief] | Phase 2 (2.1, 2.2, 2.3) | mapped |
| 3 | "adapter consolidation (AC-A12, A16)" [brief] | Phase 3 (AC-A16); AC-A12 is Phase 2 | mapped |
| 4 | "this PR must not touch docs/legal/**" [brief] | Files to Edit has no docs/legal path; AC10 | mapped |
| 5 | "Ref #11637, never Closes" [brief] | Phase 4.4 | mapped |
| 6 | "verify each premise against current origin/main before planning a change (an item may already be done)" [brief] | Research Reconciliation; Premise Validation | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Migration 199 + down + verify + shape test + body edits + rls-fuzz rows F1-F3 (in the existing vend-surfaces file) | asks 1 | asked |
| rls-fuzz row F4 (disclosed settle behaviour pin) | asks 1 ("inbox settle fyi") | asked (held-out change replaced by a pin, H10) |
| `rls-authz-fuzz.yml` floor integer | — | inferred — justification: the executed-not-skipped floor must equal the file's case count or added cases can be silently skipped (Kieran P1) |
| 180 down transactions + lock_timeout | asks 1 ("`lock_timeout` on 180 items") | asked |
| migration-rollback.md, 189 down header, ADR-309 addendum | asks 2-3 | asked |
| rpc-client.ts, rpc-client.test.ts (3 rows), Guard 1 scan test, the five call sites, is-obj.ts leaf, route isUuid | asks 3 | asked |
| 198 and 180 down header pointers | asks 2 ("rollback docs for 189/198") | asked |
| Mutation battery rows | — | inferred — justification: the battery pins the moved lines (G1-GD26, G1-5l); without the retarget the CI lane goes stale |
| compliance-posture.md entry | — | inferred — justification: CLO ruling H9 names this row as the tracking location for the deferred retention bound (`wg-when-deferring-a-capability-create-a`) |
| #11534 and #11637 comments | — | inferred — justification: the deferral and carry-forward must be visible where the next PRs read (H8, H10) |
| erasure parity fixture F1, battery rows for scrub/DELETE | — | inferred — justification: CPO sign-off condition H11.3 (single-user-incident threshold) |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform` (supabase, server, app, test, docs), `knowledge-base` (ADR, legal posture), `.github/workflows` (one floor integer)
- Planned files: 27 (9 to create, 18 to edit, counting the four `isObj` importers separately) | Estimated changed lines: ~600
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (as CTO F25 ruled one follow-up PR); the file count crosses 25 only because each `isObj` importer and each one-line pointer header is listed, and the estimated lines stay well under 800

## Acceptance Criteria

### Pre-merge (PR)

- [ ] AC1 Migration 199 exists with its down and verify files and is the only up migration this PR adds. `bash apps/web-platform/scripts/lint-migration-immutability.sh --from-pr-diff` (its add-collides identity check against `origin/main`) is green on the final rebase. (The Phase 0.1 re-probe of sibling refs and worktrees is a work step, not an AC: its result depends on other sessions, not on this diff.)
- [ ] AC2 199 replaces only `anonymise_approval_request`; the 199 file defines no other function. The function:
  - keeps its signature `(p_user_id uuid)` and `RETURNS integer`;
  - is `SECURITY DEFINER` with `SET search_path = public, pg_temp`;
  - follows `SET LOCAL lock_timeout = '5s'`, which comes before the first DDL, with no top-level BEGIN/COMMIT in the up;
  - restates 180's REVOKE/GRANT;
  - still contains the three substrings `verify/180_approval_request.sql:278-279` checks.
- [ ] AC3 The 199 body equals 180's body plus exactly the edits in `199-body-edits.ts`. The 199 down restores 180's body verbatim inside `BEGIN; SET LOCAL lock_timeout = '5s'; ... COMMIT;` with an `APPLY WITH:` line.
- [ ] AC4 On the throwaway local Supabase, after apply: verify/180, verify/184, verify/198 and verify/199 all read bad=0. verify/199 reads bad=1 on Guard 2 M1 and M7.
- [ ] AC5 rls-fuzz F1 returns 4 and leaves the state described in 1.2. F2 returns 1 and deletes nothing. F3 returns 0. The existing AC-A18 row still returns 1. The `rls-authz-fuzz.yml` vend-surfaces floor equals the file's new case count. All of this is green on an `rls-authz-fuzz.yml` run of the branch before the dev lane applies 199.
- [ ] AC6 rls-fuzz F4:
  - an approved-then-expired row's inbox item ends `severity='info'` with `acted_at` set;
  - an un-acted expired row ends `severity='info'` with `acted_at` NULL;
  - neither 199 file contains `approval_request_inbox_settle` (1.1 shape test), so the live settle helper stays 180's definition.
- [ ] AC7 (AC-A16) `git grep -nE 'as (unknown as )?ApprovalRpcClient' -- apps/web-platform ':!apps/web-platform/test' ':!apps/web-platform/e2e'` exits 1. Guard 1's test passes. `rpc-client.ts` contains no `as` cast. Each of the five call sites passes `toApprovalRpcClient(...)` the same expression it cast before (route: `supabase`; gate and cron: `createServiceClient()`; WS reattach: the lazy `supabase` Proxy; WS decide: `tenantDecide`).
- [ ] AC8 The 180 down:
  - is two transactions (H14), each with `SET LOCAL lock_timeout = '5s'`, the CHECK added `NOT VALID` in the first and validated in the second, plus an `APPLY WITH:` line;
  - still says NOT A HOT ROLLBACK in its first 8 lines;
  - carries the doc pointer and labels its ledger-delete sentence DEV only;
  - still passes `migration-180-approval-request.test.ts`.
- [ ] AC9 (AC-A12) `migration-rollback.md`:
  - contains the single order sentence ("... once its release has passed verify-migrations, hand-run the downs in reverse order from the newest applied, stopping at the target (199, 198, 189, 180), keep every ledger row ...");
  - contains Step 0 (flag OFF is the production rollback) and the run recipe (Doppler prd `DATABASE_URL`, no SSH, dev rehearsal, re-run after a lock_timeout);
  - contains the per-migration table, including the verify/184 note and the safe stop points;
  - contains the verify-fails-after-migrate case;
  - contains the data snapshot handling of CLO ruling H12 (restore only with a durable deletion log, 30-day deletion, trigger-safe restore, step 5.16 kept with only 42883/PGRST202 as success), the 198 column drops, and the off-peak note for the 180 down;
  - no longer says "There are no automated down-migrations", and its step 4 no longer tells the reader to delete the record of a migration on main;
  - has no dangling "break-glass note" pointer.

  The 180, 189, 198 and 199 down headers and the ADR-309 addendum each name the section heading (`grep -l` over the five files finds the heading text in all five). The 189 down has the `[[:<:]]` reason comment, still contains no backslash byte (`grep -c '\\' 189_approval_request_credential_vend.down.sql` prints 0), and its executable text is unchanged (189 shape test green).
- [ ] AC10 `git diff --name-only origin/main...HEAD -- docs/legal plugins/soleur/docs/pages/legal` prints nothing.
- [ ] AC11 `rpc-client.test.ts` passes its three rows (`this`-preserving call, rejection propagates, identity of name, args and result). `test/server/approval-decide-route.test.ts:141` and `:146-159` stay green running through the adapter (CPO H11.5). `decide.ts:69-74` is unchanged and `service.test.ts:335-341` is green.
- [ ] AC12 `bash apps/web-platform/test/approval-guard1-mutation.test.sh --check-anchors` prints `anchors: all N rows apply`, with N equal to the old count plus the added rows. `MIN_MUTANTS` and the `FLOOR` entries for the 199 shape test and `rpc-client.test.ts` are raised/added. The CI `test-webplat-mutations` lane is green with every G199 row and the adapter mutant killed.
- [ ] AC13 ADR-309 has the 2026-12-09 addendum appended before `## Diagram`, with items (a)-(d) of Phase 2.4. `git diff` shows only added lines in that file.
- [ ] AC14 Records:
  - #11534 has the discharge comment (4.2);
  - #11637 has the Gate C-5 carry-forward comment (4.3);
  - the compliance-posture approval-queue row has the dated entry (4.1) with the re-pinned trigger (Gate C-5 merge checklist, or 2027-01-31);
  - the PR body (via `pr-body-notes.md` and `ship`) says `Ref #11637` and `Ref #11534` and contains no `Closes`.
- [ ] AC15 The full `apps/web-platform` vitest suite and typecheck are green in CI. The ratchet lane is run locally with `SOLEUR_SCRATCH_ROOT` outside `$HOME` (#10233).
### Post-merge

- [ ] AC16 (post-merge) The web-platform-release run for the merge commit shows migrate applied `199_approval_request_anonymise_count.sql` and verify-migrations reports verify/199 bad=0. Read from the workflow log with `gh run view --log`; no SSH.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled H1-H8 and H10 (decision-challenges.md). Minimal mechanism: one function replaced in 199, the helper left alone, one wrapper adapter with a regression test, docs aligned to the immutability gate.

### Legal

**Status:** reviewed
**Assessment:** CLO agent ruled H9: the inbox-settle change would falsify `docs/legal/privacy-policy.md:356`, so it is held out and moves to the Gate C-5 PR with the sentence; a retention bound for decided approval inbox rows is a non-blocking deferral on the compliance-posture approval-queue row and #11534. The anonymise count fix changes no erasure effect and no disclosure. gdpr-gate (plan time, 2026-12-09, advisory): 0 Critical, 0 Important. GDPR-Art-6 / Art-5e / Art-9 / Chapter-V did not fire: there is no new column, table, vendor or special-category field. GDPR-Art-17 / Art-17-caller did not fire: there is no new FK, and the call site exists (`server/account-delete.ts:1522`). Two Suggestions: (1) the rewritten erasure function must keep its exact effect, covered by AC5 and Guard 2 M3/M4; (2) Art. 5(1)(e): decided approval inbox rows have no time bound, which CLO H9 already deferred to the compliance-posture approval-queue row. Re-run gdpr-gate on the diff at work-phase exit.

### Product/UX Gate

**Tier:** none (no UI-surface file in Files to Create/Edit; mechanical override did not fire)
**Decision:** reviewed (CPO plan-time sign-off for the single-user-incident threshold)
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO: yes-with-conditions (H11); conditions folded into AC5, AC6, AC11 and the threshold.

## Test Scenarios

0. Full-chain rehearsal (Phase 2.1e): downs 199 -> 180 on the throwaway DB, then the remaining verify set reads bad=0 with no ERROR.
1. On a fresh local Supabase, apply migrations through 199: verify/180, verify/184, verify/198 and verify/199 all read bad=0.
2. F1, the erasure parity fixture: the call returns 4. No row holds the user's id. The team rows the user requested have their text NULLed, while the decided-only team row keeps its text and the other requester's id. The pending row ends `expired`, with its inbox item set to info. The personal row and its inbox rows are deleted.
3. F2, a personal workspace that still has a member: the call returns 1 and deletes nothing.
4. F3, a second call for the same user: returns 0 and raises nothing.
5. AC-A18 (a team member with one vend row): returns 1, unchanged.
6. F4: an approved row, then `sweep_approvals()` after expiry, leaves the inbox at `severity='info'` with `acted_at` set. A pending row leaves `severity='info'` with `acted_at` NULL.
7. Hand-run the 199 down and then 199 up on the throwaway DB. After the down, verify/199 row (ii) reads bad=1 and verify/180 still reads bad=0. After the up, both read bad=0.
8. Hand-run the 180 down while another session holds a lock on `inbox_item`. It fails within about 5 s with a lock_timeout error, the first transaction rolls back and the schema is intact. A re-run after the lock is released succeeds.
9. With the WS reattach lazy service Proxy, the Proxy target is created only on the first `rpc` call. This follows from the wrapper form; no dedicated test is added.
10. Run Guard 1 M1-M5 and Guard 2 M1-M8 once during work. Each goes RED, and the harness checks behave as stated.

## Risks and Sharp Edges

- 199's up file freezes once the dev lane applies it. Write it once, only after 1.1 and 1.2 are RED, and run `rls-authz-fuzz.yml` on the branch first (learning 2026-11-29). After that, fixes go to the down, the verify file and the docs only.
- verify/180:278-279 checks the anonymise body text on every release. A 199 that rewrites the DELETE or the memberless `NOT EXISTS` blocks every prd deploy (1.1 asserts this).
- If the count moves into a CTE, delete 180's `GET DIAGNOSTICS affected = ROW_COUNT;`. A leftover one counts the SELECT's single row.
- `CREATE OR REPLACE` cannot change the return type; keep `RETURNS integer` exactly.
- `CREATE OR REPLACE FUNCTION` takes no table lock, so 199's `lock_timeout` is for consistency with 189 and 198. It is not a mitigation for a known hazard [arch P2].
- The 189 down's reason comment must not contain a backslash byte (CTO F35, PR-1). Write "POSIX word boundaries" in words.
- The 199 up must have no top-level BEGIN/COMMIT, because the runner wraps it. Each down must have exactly one BEGIN/COMMIT pair.
- verify files resolve functions with `to_regprocedure`, never a bare `::regprocedure`, so a missing function reads bad=1 instead of raising an error. verify/184's bare cast is a known rollback trap, recorded in the doc table.
- The anonymise body must not mention `legal_acceptance` (verify/184:149-150).
- `isObj` moves to the leaf `server/approval/is-obj.ts`, not to `service.ts`. Keep the call spelling `isObj(` (G1-5l).
- The adapter must contain no cast and must have no default client.
- Do not change `approval_request_inbox_settle` in this PR: the published Privacy Policy describes today's behaviour (H9).
- If the registry proxy image's product name ever needs naming, write `<proxy>`. Keep the retired token-guarantee tagline (quoted in the operator brief) out of all copy.
- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6.

## Alternatives Considered

| Alternative | Why not | Disposition |
|---|---|---|
| Fix "fyi on decided rows" in the helper here (CTO H1 option A) | Falsifies privacy-policy.md:356; docs/legal frozen in this PR (CLO H9) | Moved to the Gate C-5 PR, only if that PR changes the rule; carry-forward on #11637 (Phase 4.3) |
| Demote every decided row to info (H1 option B) | Re-creates `decide_approval`; a retention change for every decided row is a legal decision | Rejected; the retention bound is deferred on the compliance-posture row + #11534 |
| Move the count fix into the Gate C-5 PR's migration | Delays an erasure-path correctness fix for no gain (CTO H10 (a)) | Rejected |
| Single-source the status set | Two copies by design, parity-tested; edits next to D2a/D2b anchors (CTO H6) | Deferred; stays open on #11534 |
| Relabel the client with one central cast | Keeps the full client surface; the wrapper narrows at runtime (CTO H7) | Rejected |

## Plan Review Log

Panel, 2026-12-09 (single-user-incident threshold, so the full panel ran): `soleur:engineering:review:dhh-rails-reviewer`, `kieran-rails-reviewer`, `code-simplicity-reviewer`, `architecture-strategist`, `soleur:product:spec-flow-analyzer`, and the named devex reviewer `soleur:engineering:cto`. The CPO had already signed off (H11); the CMO and UX panels were not relevant (no UI-surface file, no copy). Both the simplification axis (DHH, simplicity) and the correctness axis (Kieran, architecture, spec-flow) fired on the tests. Where they overlapped, the plan took the delete-over-fix resolution: fold the tests into existing files and drop duplicate checks, keeping the rows that kill real mutants.

Applied (mechanical):
- **Tests folded and trimmed.** The rls-fuzz rows moved into the existing vend-surfaces file, with its workflow floor raised. The new route test and the 4 redundant adapter unit rows were cut (existing route tests at :141 and :146-159 cover them). Guard 3 was folded into Guard 2. The Guard harness self-checks run once rather than as permanent tests.
- **verify/199 trimmed.** It is now two rows; verify/180 already checks definer, search_path and grants.
- **Guard 1 rebuilt on `source-scan.ts`.** The form-3 call-argument match is dropped (it false-positives on `ws-handler.ts:1826`), and annotations are no longer counted as narrowing.
- **Zero casts in the adapter**, since supabase-js assigns structurally (measured by Kieran). The adapter has no default client, and each call site passes the same expression it cast before.
- **The verify/180:278-279 body substrings** are pinned in the 199 shape test, and the `GET DIAGNOSTICS` leftover trap is noted.
- **`isObj` moves to a leaf module.** All four copies are identical, which corrects the earlier claim that one differed.
- **Rollback docs.** There is one order sentence with pointers to it from four down headers and the ADR. The doc gains Step 0 (flag OFF), a "from the newest applied, stopping at the target" clause, a roll-forward note, a run recipe (Doppler, no SSH, dev rehearsal), safe stop points, the verify/184 bare-cast trap, and the verify-fails-after-migrate case.
- **The ADR addendum** supersedes the whole 180 down list (a)-(e), carries the Gate C-5 checklist, and moves the changelog items to the PR body and the #11534 comment.
- **Tests and ACs.** The spec-flow edge rows were added (decided-only row, a workspace that still has a member, re-run, live row expired). AC1 is restated deterministically (standing check `cq-ac-must-not-depend-on-concurrent-sessions`). The `lock_timeout` overstatement is softened, and a post-merge AC16 is added.
- **Re-pinned H9 trigger.** The CLO re-pinned the retention-bound trigger to the Gate C-5 merge checklist, or 2027-01-31 at the latest, because the old flag trigger had already fired.

Not applied (persisted to decision-challenges.md):
- **DHH #1, "drop migration 199; fix the count in the next migration that touches the function".** This would drop scope the operator asked for ("anonymise count"), and the CTO ruled the fix stays (H3, H10). Classed User-Challenge; the operator's stated direction is the default.
- **Spec-flow #7 (decide racing erasure).** This is pre-existing behaviour, not changed by this PR; out of scope.
- **Spec-flow #6 (adapter error tests on the WS, sweep and gate paths).** The adapter returns the result by identity and propagates rejection (AC11), so the existing error-path tests of those modules stay valid unchanged.

Sharp-edges pass (2026-12-09, against `plugins/soleur/skills/plan/references/plan-sharp-edges.md`; about 22 applicable edges already handled, 6 gaps applied):
- `decision-challenges.md` reshaped so `technical-ruling-gate.sh --branch` exits 0. Rulings now lead with `Ruled by CTO|CLO agent, <date>:`; the CLO rows are `technical` with a CLO ruling; PR-U1 is `taste`.
- Battery rows killed through the 199 shape test, with `FLOOR` entries and a `MIN_MUTANTS` raise. The earlier "CI-lane tag" precedent does not exist.
- The rls-fuzz floor is set to the true case count (33 + added).
- Guard 1 and AC7 cover every tracked non-test file under `apps/web-platform/`.
- A full rollback-chain rehearsal comes before the doc table.
- The PR-body content goes through a spec artifact that `ship` reads.
- The ACs are split into pre-merge and post-merge.
