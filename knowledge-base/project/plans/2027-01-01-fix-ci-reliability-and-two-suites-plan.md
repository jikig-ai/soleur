---
title: "fix: tenant-integration reliability and shard guards, then two suites at a time in light test-scripts legs"
date: 2027-01-01
slug: fix-ci-reliability-and-two-suites
branch: feat-one-shot-11556-ci-reliability-two-suites
issue: 11556
type: bug
lane: cross-domain
priority: p1
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
closes: [15031, 14956, 15088]
refs: [11556, 14345, 14845, 14252, 14539, 12905]
---

## Enhancement Summary

**Deepened on:** 2027-01-01. **Seats:** CTO (rulings), CPO (sign-off), data-migration-expert, architecture-strategist, code-simplicity-reviewer,
test-design-reviewer, and a fact check of the plan against the code. The full list of more than 40 agents that the skill suggests was not run: the
other seats match nothing here (no interface, no Rails, no new service).

What changed because of it:

1. The zero-start refusal counted declines for the whole group. As first written it would have turned heavy leg 1 red on ordinary pull requests.
2. A red outside `test-scripts` no longer counts against two suites at a time.
3. The trial runs only in measured quiet hours, over at most two nights.
4. A third byok suite that leaves a user behind was found (22 + 1 + 1 = 24).
5. Migration 217 has its own limits, and a check on dev and on production, because normal releases skip the verify job.
6. Guard 1 would have deleted the function bodies it reads; several other guard rows could not have failed for the reason they name.

## Overview

One pull request (#15121) for epic #11556, in two parts.

**Part A, reliability.** The required tenant-integration check failed 33 of 181 times in the last three days (18%). The cause is measured: on
the shared dev database, five things are slow or collide, and each has its own small fix. None of them raises a timeout. Part A also closes
the eight holes in the shard guards (#15088).

**Part B, speed.** Run two suites at a time in the 13 light `test-scripts` legs (`SOLEUR_TEST_JOBS: "2"`), only if a new trial of 8 pairs of
CI runs passes four gates fixed in advance. If it does not, the line is removed and Part A ships alone.

All technical choices below were ruled by the CTO agent on 2027-01-01; the table is in
`knowledge-base/project/specs/feat-one-shot-11556-ci-reliability-two-suites/decision-challenges.md` (technical rows A1 to C4, operator rows D1 and D2).

## Research Insights

All database numbers were read on 2027-01-01 from the **dev** project only, inside `begin transaction read only ... rollback`, with the
project ref checked against the production ref first. No row was changed. No test suite was run locally.

### Premise validation

| Premise from the brief | Check | Result |
|---|---|---|
| tenant-integration fails at random because calls hit the 8 s limit and users leak | 181 executed jobs, 2026-12-29T22:28Z to 2027-01-01T12:22Z | Holds, with a cause: 33 failed (18%), 32 of them in this class. The calls are slow for five separate, fixable reasons below; the leaked users are not the main one |
| "at least 38,270" leftover users | count by e-mail prefix | Stale: about 355,000 synthetic users |
| Same suite fails each time | 17 of 33 failures are one remote procedure in `template-authorizations-worm` | Holds: it is the first teardown of the run |
| 13 light and 2 heavy legs, 10 min draft runs | `ci.yml`, manifests | Holds |
| Comment-only `test-all.sh` mention takes the exclusive lock | `_lane_derive` in `scripts/lib/test-suite-lanes.sh` | **Already fixed on main** by PR 14513, with a guard (section 8 of `scripts/lib/test-suite-lanes.test.sh`). Nothing to build |
| The old Part B trial failed on flakes, not on speed | `ab-measurements.md` on `origin/feat-one-shot-14252-pr-b-test-jobs-2` | Holds: series 3 and 4 ended on a red in a serial run; the four named flakes are closed |
| #15101 main red on 975effe839 | issue comments | The cause of the red run on `975effe839` (2026-12-31 20:57Z) is **not identified** there. The expired date is a second, later cause, already renewed by PR 15037. Check only |

### What makes the calls slow (measured)

1. **Dev runs a function body that is not on main.** `public.anonymise_agent_engine_data(uuid)` on dev is the body of an unmerged
   migration of open draft PR 9051, applied to dev by that PR's own CI between 2026-09-28 and 2026-09-30. It walks the whole
   `workspaces` table (603,292 rows) because of `WHERE EXISTS (...) OR EXISTS (...) ORDER BY w.id FOR UPDATE`. 240,753 calls, mean
   505 ms, max 7,997 ms, 438,414 buffers per call. The same lookup written as `w.id IN (SELECT ... UNION SELECT ...)`: 0.07 ms
   against 112 to 120 ms (`EXPLAIN ANALYZE`, read only, quiet). Main's own body (`138_agent_engine_runs.sql`) is two UPDATEs and is
   what production runs. Ledger rows `143_...` to `152_...` are the traces; PR 9051 has renumbered its files to 218 to 234, and its
   `228_agent_engine_erasure_lock_order.sql` still has the slow body (same git blob as the dev row `152_...`). Its CI cannot put the body
   back by itself: the step "Assert unmerged migrations match the dev ledger" refuses a file renamed after it was applied. If PR 9051 merges
   unchanged, production gets the slow body.
2. **Two missing indexes on main.** `anonymise_organization_membership` reads `organizations.owner_user_id` (616,743 rows) and
   `workspaces.organization_id` without an index: 42 ms and 53 ms per scan when quiet, several scans per call, mean 146 ms, max
   7,950 ms. Production has the same gap with few rows.
3. **Two tenant reads with no founder filter.** `test/server/scope-grants/cross-tenant-read-denied.test.ts` reads `scope_grants` and
   `audit_byok_use` as a tenant, so row security calls `is_workspace_member()` once per row: 55,080 active grants (54,705 already
   anonymised and never deletable). 4,824 ms measured, max 7,980 ms; 0.04 ms with a founder filter. They are the only two tenant-role
   statements above 100 ms mean in `pg_stat_statements`.
4. **Lock upgrade deadlock (40P01).** `forge()` in `approval-request.tenant-isolation.test.ts` runs `ALTER TABLE ... DISABLE TRIGGER`
   after the transaction already wrote the table. `legal-acceptance` locks first, except for its one `DROP CONSTRAINT` case, which
   upgrades again to `ACCESS EXCLUSIVE`; that exact pair (`AccessExclusiveLock` against `RowExclusiveLock` on `legal_acceptance`) is in
   the log of run 52837775166 attempt 2.
5. **Growth.** Each run leaves 24 users. 22 come from `byok-delegations` (12) and `byok-delegation.atomicity` (10), and one is the founder of
   `byok-kill-switch.atomicity`; all three skip teardown on purpose ("WORM rows, FK RESTRICT, sweeper #3934"). One comes from
   `workspace-members.test.ts`, which pops member `m2` from the fixture after the removal test, so that auth user is never deleted. A successful teardown also leaves one ownerless organization and
   its workspace behind by design: 616,743 organizations, 263,826 ownerless. Deleting leftover users alone would not shrink what is scanned.

Failure count by signature (one job can have two): teardown `anonymise_agent_engine_data` 17; `cross-tenant-read-denied` 9;
approval-request 40P01 5; teardown `anonymise_organization_membership` 2; `legal-acceptance` 2; 20 s hook timeout 2; one failure
(`compound-promote-create-persist`) is not in this class. By overlapping jobs: none 5 of 62, one 9 of 54, two 15 of 51, three or
more 4 of 14. The dev mutex was held without waiting in most failed runs, so most failures do not need a second run to happen.
Cold cache as the reason why the first call is the slow one is well supported (only the first teardown's first user fails; live
samples show `IO:DataFileRead`) but was **not timed directly**: that is the first task of Part A.

`authenticator` carries `statement_timeout = 8s` and `lock_timeout = 8s`; the test limits (16 s per test, 20 s per hook) stay as they are.

### #15088 facts

`scripts-shard-totality.test.sh` reads `ci.yml` with `awk`, so it cannot see a matrix `exclude:`, a step-level `SCRIPTS_SHARD`, a job
or workflow-level `SOLEUR_SHARD_MANIFEST*`, or the heavy run step's group. `legs_ok` in `ci.yml` pins only the
`test-webplat-mutations` child count (5). The guard runs on light leg 10 only. Mutation rows are scored by
`scripts-shard-totality-mutations.sh` (`DECLARED_TOTAL=42`, three `rows:` ranges, `extra_row` for more verdicts at an existing site).

### Baseline for the done-when (13 light legs)

15 green merge-queue runs: slowest light leg median 1,530 s, range 1,416 to 1,638, sd 63; total of the light legs about 16,300 s; slowest
heavy leg 397 to 732 s. The next-longest job that `test` waits for is `test-webplat-mutations` at 1,063 to 1,113 s, so no change to the
light legs can take more than about 30% off the queue. Queue position 1 to merged about 29 min; PR checks about 31 min. Tenant-integration: 33 of 181 failed.

### Learnings applied

- `workflow-patterns/2026-12-17-tenant-integration-teardown-timeouts-are-shared-dev-db-latency.md`: it called this "shared latency". The
  measurement above replaces that with five named causes.
- `2026-05-21-dev-supabase-drift-from-unmerged-feature-branch-migrations.md`: repair procedure for drift left on dev.
- `2026-08-13-every-guard-i-shipped-was-satisfiable-by-a-guard-that-asserts-nothing.md`: every new guard row names its arm.
- Migration 132 dropped unused indexes to cut write IO on the small production instance, so new indexes must be few.

### Property list

P1 No call the tenant suites make grows with the number of leftover rows. P2 A run leaves no user behind. P3 Two runs at once cannot
deadlock on a test's own table lock. P4 A leg, group or manifest change that stops a suite from running turns a guard red. P5 The light
legs finish sooner without a new kind of failure, or the setting is not shipped.

### Cut list

- Bulk deletion of leftover users as the fix: buys no property here (cause 1 and 2 scan organizations and workspaces). Operator item, separate.
- A new scheduler lane for comment-only mentions: already on main.
- Raising a timeout, or a retry around the teardown call: forbidden, and it hides P1.
- Narrowing the tenant-integration test set (#12905): a different property (job length), own issue.

## Research Reconciliation: brief against codebase

| Claim | Reality | Plan response |
|---|---|---|
| "CALL STILL UNKNOWN: why the two calls are slow" | Measured: one unmerged function body on dev, two missing indexes, two unfiltered reads, one lock upgrade, 24 leaked users per run | Fix all five (Phases 2 and 3) |
| Leftover users are the growth that slows the calls | Partly: each finished teardown also leaves an organization and a workspace, and those are the scanned tables | Make the calls independent of table size; purge stays an operator item |
| #15088: "new rows also change `DECLARED_TOTAL`" | Parsed-YAML rows fit better in one TypeScript file that runs off the light legs, with in-memory mutations | New file; the bash battery is not touched (C1) |
| #15088 item 8: "make every suite of one heavy leg `--pr-gated`" is an edit that would slip through | It is already the live state: heavy leg 1 holds two suites, both `--pr-gated`. ADR-262 makes the decline on a pull request intentional | Guard the real harm: a leg that starts zero suites outside a pull request is refused (C4) |
| #14252 item 3: comment-only mention takes the exclusive lock | Fixed on main by PR 14513, with a guard | Nothing to build; say so on the issue |
| Re-opening the Part B trial | Only a material change reopens it; going from 12 to 13+2 legs is one | New series, 8 pairs, last attempt at this topology (B1) |

## Hypotheses

The word "timeout" triggers the network checklist. Layers in order:

1. **L3 firewall, L3 DNS and routing, L7 TLS.** Not the cause. Opt-out artifact: every failure is a completed HTTP response carrying a Postgres
   SQLSTATE (`57014` or `40P01`) in the job log, for example job 164265652087. The request reached the database and came back.
2. **L7 application (Postgres).** Verified: `57014` is Postgres cancelling the statement at `authenticator`'s `statement_timeout = 8s`.
3. **Full scans of `workspaces` and `organizations` inside two erasure functions.** Verified by `EXPLAIN ANALYZE` and `pg_stat_statements`.
4. **First call of a run is the slow one because the cache is cold.** Supported, not timed. Task 1.1 measures it.
5. **Lock waits between two runs.** Verified for `40P01` only; no blocked session in a 50 s sample during a run for the teardown calls.

## Implementation Phases

Order matters. Everything that changes code is reviewed and final before the Part B head is frozen.

### Phase 1: measure and set the baseline (first task of Part A)

1.1 Time the cold call. Precondition: `gh run list --workflow tenant-integration.yml --status in_progress` is empty, and the Doppler dev
project ref is `mlwiodleouzwniehynfz`. In one psql session: `begin; set local statement_timeout = '30s';`
`set local role service_role; select set_config('request.jwt.claims', '{"role":"service_role"}', true);`
`explain (analyze, buffers) select public.anonymise_agent_engine_data('<id of one leftover tenant-isolation user>'::uuid); rollback;`
Run it twice with no pause. Record time and `shared read` against `shared hit` for both. One user only, about a minute in all.
The second reading repeats the whole block from `begin`, because `rollback` ends the role and the claims.
The same pair for `anonymise_organization_membership`. This is the "before" row; repeat it after 217 is on dev for the "after" row.
If both readings are warm (`shared read` near 0), record that and do not retry more than once: the fix does not depend on this number.

1.2 Save `calls` and `total_exec_time` of both functions from `pg_stat_statements` (read only) as the baseline for the deltas.

### Phase 2: database (A1, A2)

2.1 Write the guard first: `apps/web-platform/test/supabase-migrations/anonymise-scan-shape.test.ts` (Guard 1). Every definition on main is already
clean, so the failing-first proof is mutation row 1, not the tree. Export `ANONYMISE_SEQUENCE` for its floor. The same file compares the body in
217 with the one in 138 (AC5).

2.2 Post the comment on PR 9051 **before** the first push that carries 217. It says: dev gets main's own body back; that PR should add a **new,
higher-numbered** migration, not edit `228_...`; the new file carries the **whole** 228 body, including the `DELETE` from
`agent_engine_recovery_checkpoints` and the run row lock, and changes only the `workspaces` lookup to the predicate below. Until then dev does not
delete those checkpoint rows, and a body copied from main would leave them behind after an account deletion.

```sql
WHERE w.id IN (
  SELECT r.workspace_id FROM public.agent_engine_runs r WHERE r.created_by = p_user_id
  UNION
  SELECT s.workspace_id FROM public.workspace_engine_settings s WHERE s.updated_by = p_user_id)
ORDER BY w.id FOR UPDATE OF w
```

2.3 `apps/web-platform/supabase/migrations/217_erasure_calls_index_support.sql`, in this order: `SET LOCAL lock_timeout = '5s';` and
`SET LOCAL statement_timeout = '15s';` at the top (206 sets its lock limit the same way); `CREATE OR REPLACE` of `public.anonymise_agent_engine_data(uuid)`, byte for byte the
body in `138_agent_engine_runs.sql`, with the same `REVOKE` and `GRANT`; then
`CREATE INDEX IF NOT EXISTS organizations_owner_user_id_idx ON public.organizations (owner_user_id) WHERE owner_user_id IS NOT NULL;` and
`CREATE INDEX IF NOT EXISTS workspaces_organization_id_idx ON public.workspaces (organization_id);`.
No `CONCURRENTLY`: the runner applies each file in one transaction (`psql --single-transaction`), so the file has no transaction lines of its own.
The statement limit is a new bound on how long writers can wait, not a raised one. No migration on main indexes these columns today (checked); check
`pg_indexes` on dev before writing. Header comment: why, the lawful basis (Art. 17 erasure keeps working, no new data), and that production should
already have this function body (main defines it once, in 138).

2.4 Down file: drop the two indexes only, by name; the function body stays because it is main's.
`supabase/verify/217_erasure_calls_index_support.sql` returns `check_name`, `bad`. For each index: `to_regclass` finds it, `pg_index.indisvalid` is
true, and `pg_get_indexdef` names the right table and column (`IF NOT EXISTS` also passes on a same-named index with other columns). For the
function: `to_regprocedure` finds it and `prosrc !~* '\mor\s+exists\M'`. Normal releases skip the verify job (#9471, open), so this file is run on
dev after the first apply and on production after the release, each a read-only query, and both outputs go in the PR.

2.5 217 is final before the first push that carries it: once CI applies it to dev it cannot be edited or renamed (`dev-ledger-parity.sh` refuses
both). Review the SQL first (`data-migration-expert` and `data-integrity-guardian` seats), check that no branch uses 217 (PR 9051 holds 218 to 234),
then push. If main takes 217 later, keep our file name: `run-migrations.sh` only warns on a shared prefix.

### Phase 3: test suites (A3, A4, A5)

3.1 `test/server/scope-grants/cross-tenant-read-denied.test.ts`: both reads get `.in("founder_id", [userA.id, userB.id])`, so the query
still asks for B's row and still proves it is hidden. Two additions keep the coverage the filter removes: the service client runs the same filter
and must see both A's and B's rows (so "A sees one" cannot pass because B's row is missing), and tenant A reads one already anonymised row by
primary key, in `scope_grants` **and** in `audit_byok_use` (founder NULL, id found by the service client, `limit(1)`), and gets nothing with `error` null. If the service
client finds no such row, the test fails loudly: dev always has them.

3.2 `test/server/approval-request.tenant-isolation.test.ts`, `forge()`: `set local session_replication_role = replica`, the one `UPDATE`,
`set local session_replication_role = origin`. No `ALTER TABLE`, so no table lock. The same suite already uses this setting on the same
connection. Add Guard 5. Only time columns may be forged this way, plus `status = 'expired'` at the one call that does so today; never a
foreign-key column, because replica mode also skips foreign-key checks.

3.3 `test/server/legal-acceptance.tenant-isolation.test.ts`: the one tamper case that drops a constraint ("choice (alone)") takes
`lock table public.legal_acceptance in access exclusive mode` as its first statement; the others keep the weaker lock. The replay
stays, and it would hide a lost lock, so put the choice in a small function `lockModeFor(pre)` and test it next to the file's existing tests that
need no database: the strong mode when the case drops a constraint, the weaker one otherwise, and the lock as the first statement of the scenario.
Mutation: always return the weaker mode, RED.

3.4 `test/server/byok-delegations.tenant-isolation.test.ts` and `byok-delegation.atomicity.tenant-isolation.test.ts`: record `{id, email}` in a list
right after `createUser` returns, before any assertion, so a failed assertion cannot lose a user. Keep two lists,
passed in by the caller, one per test and one shared: with a single list the first `afterEach` would delete the shared users. Drain the per-test list in
`afterEach(..., 60_000)` and the shared users in `afterAll`, both through `tearDownTenantUsers`. Cleanup inside the test body does not work: it is
skipped on a failure and shares the test's own limit. `byok-kill-switch.atomicity.tenant-isolation.test.ts` gets the same teardown for its one
founder in `afterAll`. Keep `EXPECTED_TEST_CASES = 9`. Correct the stale "WORM rows" and "deletes nothing" comments.
The 60 s cap of `afterAll` stays. Write this after 217 is live and measure. If it does not fit, create fewer users. If that fails too, move
the byok part to a follow-up issue; it must not hold Part A.

3.5 `test/server/workspace-members.test.ts`: keep the removed member `m2` in its own list and tear it down in `afterAll`.

3.6 `test/helpers/tenant-isolation-teardown.ts`: print one line per teardown: total milliseconds, the slowest `anonymise_*`
call and its time, the `deleteUser` time as its own field, and the user id. It never fails on time, and it prints no e-mail address beyond what the helper already prints.

### Phase 4: shard guards (#15088, C1 to C4)

4.1 New file `plugins/soleur/test/ci-shard-wiring.test.ts` (Guard 2). It parses `ci.yml` and `main-health-monitor.yml` once, reads
`scripts/test-all.sh` and the two shard tables, and holds one mutation row per item, made in memory. It runs in the `test-bun` job through
`bun test plugins/soleur/`, so it survives the deletion of any light or heavy leg. It does not touch `terraform-target-parity.test.ts`, which
PRs 14987 and 15026 both edit.

4.2 `ci.yml`, `push-dedupe`, `legs_ok` (Guard 3): add exact child counts next to the existing one. Keep the existing
`test-webplat-mutations ... == 5` expression byte for byte, because `scripts-shard-totality.test.sh` greps it. Counts today: test-webplat 2,
test-webplat-mutations 5, test-bun 1, test-scripts 13, test-scripts-heavy 2, web-platform-build 1, shard-totality-mutations 3.
Write each count as its own comparison in the form of the existing one, not as a map: the mutants in `scripts/ci-push-dedupe.test.sh` need their
anchors once. In that suite:

- The `m-leg-dropped-*` loop then finds `"<job>"` twice. Use the anchor `"<job>",` for the first six jobs and `"shard-totality-mutations"]` for the last.
- Every row that expects a skip uses one bare child per job today (`test-webplat-mutations` already has five). Build one full child list with the real names; use it in `GOOD_JOBS`, `seven_ok`
  and the two literal lists. `seven_ok`'s override changes one child and keeps the rest. The 4-child row becomes 13.
- Rows that expect no skip would otherwise pass only because the count is short. Add a mutant that drops the `all(...; .ok)` test and must be caught.
- Add one short-by-one row per matrix job, and one row with 14 light children, so that `>=` instead of `==` is caught.
- `m-six-leg-check-gone` must also delete the new shard-totality count, or it goes red for another reason. Require the row
  `R18-leg-absent-shard-totality-mutations` by name, not any R18 row.

4.3 `scripts/test-all.sh` (Guard 4): count suites that really start, in `run_suite` after every decline check; set the counter to 0 next to
the top-level `_pj_mode=0` (the first of two). The refusal is the last `elif` of the final exit chain, after the `_ceiling_declined` arm, with `exit 3`, so the breakdown and the
summary line still print. Condition: `CI` set, `${_SHARD_N:-0} > 0`, not `--enumerate`, suites assigned, `${_suites_started:-0}` is 0. It reads `_SHARD_N`
because the runner unsets `SCRIPTS_SHARD` before the first suite; the `:-0` defaults matter because `repo-write-boundary.test.sh` runs that tail
under `set -u`. On `pull_request`, and only when every suite was declined on purpose, print a counted notice and stay green; anything else is refused, an unset
event name too. "On purpose" needs a new per-leg counter, raised in `skip_suite` after the shard filter and the enumerate return and only for
the reason `relevance`, and compared with `_shard_assigned`. Do not use `_relevance_declined`: it is raised before the shard filter and counts
the whole group, so heavy leg 1 would read 3 against 2 and go red on ordinary pull requests. This pull request would not show that, because its own
diff selects every battery. Update the header's list of `exit 3` producers from two to
three. Do not repeat the line `elif (( _ceiling_declined > 0 )); then`: `test-all-runtime-ceiling.test.sh` needs it exactly once.

4.4 Regenerate the shard tables only if a suite label was added or removed: `python3 scripts/regenerate-shard-manifest.py --incremental
--write` with the right `--group`. No hand edit. As planned no label changes: the new rows live in `test-bun` and in existing suites.

### Phase 5: prove Part A

5.1 Push. Collect three executed tenant-integration jobs in a row on this branch that meet AC3: the pull request runs plus
`workflow_dispatch` runs with `--ref` set to this branch.
A failed check is re-run at most once. Write into the PR: the plans before and after, the mean per call from the deltas, the slowest teardown call, the
number of users created by the run and still present after it.

5.2 If the bar is missed:

- A red with one of the signatures in AC3, or a missed limit of AC2 or AC3: one fix round (a database fix is a new migration), then the count of
  three starts again. A second miss goes back to the CTO agent.
- A job is void, neither a pass nor a miss, when every `anonymise_*` call above 1 s in it is a proven wait on another branch's table lock
  (CTO ruling A7a). Proven means all four: the call is `anonymise_approval_request`; the commit of an overlapping run still has `disable trigger` in
  `approval-request.tenant-isolation.test.ts`; the timing line's time minus `delete_user_ms` falls 0 to 0.5 s after a case with `forge()` finished in
  that run's log; the call was shorter than that case. A `57014` in the same function is void under the same lock. Nothing excuses a `40P01`, or a
  `57014` in a function 217 repairs. Void jobs do not break the row. The next miss, or a third further void, goes back to the CTO agent.
- Any other red: re-run once. Red again: file an issue and use another job for the count.
- A teardown `57014` in a function 217 does not touch: its own issue, it does not block, but #14845 and #15031 then become `Ref`. Exception: if
  the new teardowns of 3.4 cause it, fix it here or drop the byok part.
- AC2 to AC5 hold before the Part B head is frozen.

5.3 From the moment 217 is committed on dev until merge, count the executed tenant-integration jobs of every branch that started after it; the count
restarts after a database fix. 27 clean jobs in a row would be 95% evidence; report the number, do not wait for it. A new teardown `57014` in one of
the two functions of 217 goes through 5.2. If a fix is needed while the trial runs, finish the series, then push the reviewed fix: the verdict stands
if it touches only migrations and tests under `apps/web-platform/`. Push at once, which ends the trial as NO VERDICT, only if dev is worse than
before 217 or the fix reaches beyond those paths.

5.4 #15101: look at the failing step of the run on `975effe839`. Its cause is not in the thread; the
expired date came three hours later. Comment what the log shows. Build nothing here; if it is a defect, it stays open as #15101.

### Phase 6: prepare Part B and freeze

6.1 Refresh the list of open PRs on the same files (today: 15100, 15091, 14987, 7390, 15026, and 9051 for the database) and trial-merge them.

6.2 `ci.yml`, step env of the light run step only: `SOLEUR_TEST_JOBS: "2"` plus a two-line comment. Never `--jobs=2` on the `run:` line, never
in the heavy job or the monitor. Guard 2 accepts "absent or exactly 2" in `test-scripts` and "absent" everywhere else.

6.3 Evaluator: copy `ab_gates.py` from `origin/feat-one-shot-14252-pr-b-test-jobs-2` into this feature's spec folder; it is not added to
`scripts/`. Changing constants is not enough: its loader calls a probe that exists only on the old branch and reads only `test-scripts`. The new loader
reads every job in the `needs` of `test` and uses `completed_at - started_at` (no queue time). `gate1` loses EXTEND and the 5-pair case, `gate2` is
rewritten to the red rules below, and `selftest` gets one case per red rule and per early stop.

6.4 Write the frozen flake table: every open issue that names a suite which went red in a **serial** light leg in the last 14 days, with the run
link and the failure signature. Nothing is added after the freeze, except a signature seen in this series' own serial arm.

6.5 Amend ADR-238 (see below), the runbook `ci-test-scripts-sharding.md`, write `scripts/followthroughs/two-suites-14252.sh`, and finish
`soleur:review` with all findings fixed. The script is written now so that a PASS changes no reviewed code.

6.6 Merge main and push. The pull request stays a draft until Phase 9, and a draft's pull request run is red by design while
`CI_DRAFT_LIGHT` is on ("full battery owed at ready"), so do not wait for it: dispatch the smoke run at width 2 with
`gh workflow run ci.yml --ref feat-one-shot-11556-ci-reliability-two-suites`, which runs every leg (without `--ref` it runs main). Green: freeze that commit
and create and push the throwaway branch `ab-11556-w1` = frozen commit minus the one env line; the serial arm runs with `--ref ab-11556-w1`. Red: fix the head or dispatch again, once. A second red
smoke: no trial, go to the FAIL branch of Phase 8.

### Phase 7: the trial

8 pairs by `workflow_dispatch`, one CI run at a time, alternating which arm goes first, in quiet hours. Quiet hours are 00:05 to 10:00 UTC: on
weekdays the median number of CI runs started per hour is 0 to 10 then, and 7 to 26 in the rest of the day (2026-12-21 to 2026-12-31). The last
dispatch of a night is 09:30, so a pair starts no later than about 08:55. On weekend nights the same window holds (median 7 over the two weekends
measured), but 08:00 to 10:00 was busy (10 to 30): start no pair after 07:00 there. Refresh these numbers before the smoke; if a weekend night's
median is above 10, skip it.

A night holds about 17 runs. If pairs are missing, the series continues in the next eligible night. A pair is never split over two nights: if a
replacement no longer fits, repeat the whole pair the next night, which costs one replacement, and log the discarded green run.
Watch each run with a Monitor, not a poll. Before each pair, check main for the four changes named in Phase 8; a hit is NO VERDICT at once. Any push to
this branch ends the series.

### Phase 8: verdict

- **PASS:** keep the line and put the measured numbers in the PR. The follow-through directive goes on #14252 after the merge (AC13).
- **FAIL or NO VERDICT:** delete the env line, its comment and the follow-through script, leave Guard 2 as is (absent is allowed), say so in ADR-238
  and on #14252.
- Either way: after the verdict main is merged only if there is a real conflict. If main changed the scheduler, the lanes library, the light
  **matrix** or the runner size during the series, the verdict no longer applies: delete the line, do not measure again. A change of the shard
  tables alone does not count. Check this again right before the merge.
- Delete `ab-11556-w1`.

### Phase 9: ship and report

Refresh the list of open PRs, trial-merge them, mark the pull request ready and wait for the full run. Merge through the queue (no admin merge),
release, run `verify/217` read-only on production, postmerge. Arm a Monitor on merge-queue runs that contain this change and re-arm it until
five have finished; then post **one** comment on #11556 with before and after: slowest leg, queue position 1 to merged, tenant-integration
failures. Before: 1,530 s median slowest leg, about 29 minutes, 33 of 181. If the session has to end first, the resume prompt carries this step.

## Trial Rules

Fixed here, before the smoke run. The evaluator implements exactly this.

| Gate | Passes when |
|---|---|
| 1 speed | On 8 pairs, the median cut (4th smallest of the 8) is at least 15% and at least 7 of 8 are positive. The measured value is the **longest job among all jobs `test` needs**, not only the light legs |
| 2 reliability | The red rules below end without FAIL or NO VERDICT |
| 3 balance | Mean change of the per-run ratio (longest light leg / mean light leg) is at most 0.15 over 13 legs, and no new price-drift label (from `scripts/watch-shard-balance-11564.sh`) |
| 4 completeness | 13 light and 2 heavy timing files per run; light files stamped with their arm's width, heavy ones with 1; same job set in both arms |

No early success. Stop early as FAIL at the second pair that is not positive, or at the fourth cut below 15%.

**Red rules.** A red is a job in the `needs` of `test` that did not succeed, except jobs skipped for the event. Before any replacement is granted,
check whether gates 1 and 3 can still pass; if not, FAIL.

- Red outside `test-scripts`, in either arm, or red in a serial run: replaceable. The setting reaches only the `test-scripts` step of the other arm, so
  width 2 cannot cause it. A runner lost in such a job belongs here too.
- Red in a `test-scripts` leg of a width-2 run: replaceable once in the series, and only if the same suite **and** the same failure signature is in the
  frozen table or already went red in this series' serial arm. Anything else is FAIL. A second one of any kind is FAIL.
- A run with both kinds of red follows the stricter rule.
- The same suite red twice under the first rule: NO VERDICT, the head is broken.
- At most 3 replacements for both rules together, plus 2 for jobs that died before the test step. Needing more is NO VERDICT, or FAIL if the one
  width-2 replacement was already used.
- Only the red run is replaced, with a fresh dispatch as the next run, never "re-run failed jobs". Its timings are logged as discarded.

**Hard stop.** The end of the second eligible night. A run already in progress may finish. If 8 pairs are then complete they are evaluated;
otherwise NO VERDICT. No cap on the number of runs: the replacement limits already bound it. There is no restart and no second series in this PR.
FAIL and NO VERDICT both mean: the line goes out and Part A ships.

## Files to Create

- `apps/web-platform/supabase/migrations/217_erasure_calls_index_support.sql` and `.down.sql`
- `apps/web-platform/supabase/verify/217_erasure_calls_index_support.sql`
- `apps/web-platform/test/supabase-migrations/anonymise-scan-shape.test.ts`
- `plugins/soleur/test/ci-shard-wiring.test.ts`
- `knowledge-base/project/specs/feat-one-shot-11556-ci-reliability-two-suites/` : `ab_gates.py`, `ab-measurements.md`
- `apps/web-platform/test/server/approval-request-no-table-lock.test.ts` (Guard 5, rows 1 to 4)
- `scripts/followthroughs/two-suites-14252.sh` (at most about 60 lines; removed again unless the trial passes)

## Files to Edit

- `apps/web-platform/test/server/scope-grants/cross-tenant-read-denied.test.ts`
- `apps/web-platform/test/server/approval-request.tenant-isolation.test.ts`
- `apps/web-platform/test/server/legal-acceptance.tenant-isolation.test.ts`
- `apps/web-platform/test/server/byok-delegations.tenant-isolation.test.ts`
- `apps/web-platform/test/server/byok-delegation.atomicity.tenant-isolation.test.ts`
- `apps/web-platform/test/server/byok-kill-switch.atomicity.tenant-isolation.test.ts`
- `apps/web-platform/test/server/workspace-members.test.ts`
- `apps/web-platform/test/helpers/tenant-isolation-teardown.ts` (timing line; export `ANONYMISE_SEQUENCE`)
- `.github/workflows/ci.yml` (`legs_ok`; the trial line)
- `scripts/ci-push-dedupe.test.sh`
- `scripts/test-all.sh` (zero-start refusal)
- `knowledge-base/engineering/architecture/decisions/ADR-238-test-group-taxonomy-carries-the-ci-matrix-topology.md`, ADR-262 (one note)
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
- `knowledge-base/project/learnings/workflow-patterns/2026-12-17-tenant-integration-teardown-timeouts-are-shared-dev-db-latency.md` (correct its cause)

Not edited on purpose: `main-health-monitor.yml`, `scripts/suite-durations*.tsv`, `scripts/dev-suite-mutex.sh`, the rls-fuzz copy of `forge()`
(local database), any `timeout`, cap or bound.

## Open Code-Review Overlap

2 open scope-outs touch these files: #15088 (folded in, this PR), #7942 (two mutation batteries named `*.mutation.sh` run in no gate;
acknowledged: a different hole, in files this PR does not touch). #3220 names the migrations folder in general; acknowledged, unrelated.

## Guard Contract

### Guard 1 — erasure functions do not scan whole tables

**Property.** No live definition of an `anonymise_*` function reads `workspaces`, `organizations` or `users` through OR-ed `EXISTS` tests.

**Assembly.** Every `CREATE [OR REPLACE] FUNCTION public.anonymise_*` in `apps/web-platform/supabase/migrations/*.sql` except `.down.sql`; per
function name the highest-numbered file wins. Chokepoint: one function that returns the map name to (file, body), built with `lexSql` from
`test/helpers/sql-lex.ts`: keep the `code` tokens (they include `$$` bodies, which a literal stripper would delete), then match
`/\bor\s+exists\b/i`. Three functions that `server/account-delete.ts` also calls have another
prefix and are added by name: `erase_egress_audit_rollup`, `erase_credential_broker_b1_b11_user`, `factory_erase_tenant_state`. None has the slow
shape today.

**Threat model.** Accidental drift: another branch merges the slow shape without knowing. Accepted: a different slow shape (a function call per
row, a `LEFT JOIN`) passes here and shows only in the timing line of the teardown helper.

**Mutation matrix.**

| # | Edit | Expected |
|---|---|---|
| 1 | Add a file 999 that redefines `anonymise_agent_engine_data` with the body of PR 9051's 228 | RED, names file 999 |
| 2 | Same slow body, written with plain `CREATE FUNCTION` after a `DROP` | RED |
| 3 | A compliant redefinition first, then a second function in the same file with the slow shape | RED (does not stop at the first) |
| 4 | The slow body in lower case, with line breaks between `OR` and `EXISTS` | RED |
| 5 | Dispatch: the migrations folder path points to an empty folder; separately the parser skips only `anonymise_agent_engine_data` | RED, each, naming what is missing: every name in `ANONYMISE_SEQUENCE` must be a key of the map (a count is not enough: 24 names, 29 functions) |
| 6 | Slow body in file 100, compliant body in the later 217 | GREEN (the latest wins) |

**Harness rows.** Suite edit that must go RED: the matcher returns no findings for any input (row 1 fails). Must-PASS input that is not the
canonical one: the `UNION` form of the same lookup, a body whose only `OR EXISTS` is inside a comment, and the `AND NOT EXISTS` form of
`215_workspace_repo_disconnected_at.sql`. Row 1 also fails if the `$$` body is stripped.

**Anchor.** The guard compares no stored value; it reads the tree.

### Guard 2 — the shard wiring of both workflows

**Property.** Every leg listed in a shard table is a real job that runs the intended group with its own shard, in both workflows.

**Assembly.** Parsed YAML of `ci.yml` and `main-health-monitor.yml`, jobs `test-scripts` and `test-scripts-heavy`: the whole `strategy.matrix`
mapping, `env` at workflow, job and step level, the run step, `if` and `continue-on-error`, and the aggregator's `needs`. Plus
`scripts/test-all.sh`: every `want_*` name and every column-0 `if ... then` block that registers a suite. Plus the `# n=` header of both tables.

The runner reads `TEST_GROUP` from the environment before its argument. So `ci.yml` needs the exact `run` string and no `TEST_GROUP` at any level; the
monitor needs step-env `TEST_GROUP` equal to the job's group, one `bash scripts/test-all.sh` call without a group argument, and its `exit "$rc"`.

**Threat model.** Accidental drift in a workflow or runner edit. Accepted: a rename of the whole test runner, and a required check removed in the
repository settings. `test-bun` can itself be skipped by oracle selection; that skip already forces a full run elsewhere.

**Mutation matrix.**

| # | Edit (issue item) | Expected |
|---|---|---|
| 1 | Heavy step: `scripts-heavy` becomes `scripts` (1) | RED |
| 2 | Heavy step: add `\|\| true`; separately `continue-on-error: true`; separately a step `if:` (1) | RED, each |
| 3 | `exclude: [{shard: '13/13'}]`, single quotes, in `ci.yml`; separately in the monitor (2) | RED, each: only the key `shard` is allowed |
| 4 | Delete the entry `"10/13"` from the light matrix (4) | RED: values must be exactly 1/N to N/N with N from the table header |
| 5 | `SCRIPTS_SHARD: "1/13"` in the run step's env, in each workflow (5) | RED |
| 6 | `if want_script_heavy; then` around a new suite (6); separately `if want_scripts && false; then` | RED, each: the line must equal `if want_<group>; then` for one of the five defined groups |
| 7 | `SOLEUR_SHARD_MANIFEST` or `..._HEAVY` in workflow, job or step env of either workflow (7) | RED, each level |
| 8 | `SOLEUR_TEST_JOBS: "3"` in `test-scripts`; `"2"` in the heavy job; `"2"` in the monitor | RED, each |
| 9 | Drop `test-scripts-heavy` from the aggregator's `needs` | RED |
| 10 | Dispatch: the job lookup returns nothing (job renamed) | RED: two workflows times two jobs must be found |
| 11 | `TEST_GROUP: scripts` in the heavy job's env in `ci.yml`; separately the monitor's heavy `TEST_GROUP` changed to `scripts` | RED, each |
| 12 | `SOLEUR_TEST_JOBS` absent from `test-scripts` | GREEN (the serial arm of the trial) |

**Harness rows.** Suite edit that must go RED: a mutation whose text does not land (each row asserts that the text changed and that the named
defect is reported, not any defect). Must-PASS inputs: the matrix written as a block list with single quotes, and a trailing comment on the run step.

**Anchor.** N comes from the shard table header, which the generator writes; the matrix is hand-written. Changing both together is the intended
way to re-split, and the totality guard then checks the union.

### Guard 3 — child counts in push-dedupe

**Property.** A push to main skips the battery only if the merge-queue run had every child of every skippable job, all green.

**Assembly.** The `legs_ok` expression in `ci.yml` and the seven job names it lists. The expected count per job is derived in
`ci-shard-wiring.test.ts` from the parsed matrix (product of its axes, or the length of `include`, or 1). A matrix
with `exclude`, or with both axes and `include`, fails the derivation instead of giving a wrong count.

**Threat model.** Accidental drift: a re-split that forgets the count. It fails safe in one direction (a stale count runs the battery again).

**Mutation matrix.**

| # | Edit | Expected |
|---|---|---|
| 1 | Jobs list with 12 of 13 light children, all green (`ci-push-dedupe.test.sh`) | RED: no skip |
| 2 | 1 of 2 heavy children; separately 2 of 3 `shard-totality-mutations`; separately 1 of 2 `test-webplat` | RED, each |
| 3 | Change the matrix to 14 legs without the count (`ci-shard-wiring.test.ts`) | RED |
| 4 | Remove one job's count from the expression | RED: seven counts must be present |
| 5 | 14 children for a 13-leg job | RED: exact, not "at least" |
| 6 | `exclude` on the matrix of `test-webplat` | RED |
| 7 | The expression no longer tests that every child succeeded; full list with one failed child | RED |
| 8 | The real full list, children in another order | GREEN |

**Harness rows.** Suite edit that must go RED: the fixture builder emits one child per job (the full-list row then fails). Must-PASS: row 8.

**Anchor.** The matrix in the same file; consistency only. The union check of the totality guard is the independent side.

### Guard 4 — a leg that starts nothing is refused

**Property.** In CI, a sharded leg that started zero suites never ends green, except on a pull request where every suite was declined on purpose.

**Assembly.** `scripts/test-all.sh`: the one place in `run_suite` where a suite really starts (serial path and worker-pool path both pass it),
and the last arm of the final exit chain. Both groups, both widths. The rows live in `plugins/soleur/test/ci-shard-wiring.test.ts`, which runs a copy
of the runner with bash: the real `run_suite`, `skip_suite`, `_diff_touches` and exit chain, with two stub suites.

**Fixture rules.** A throwaway git repository with its own `origin/main` and an unrelated diff, because in the real checkout this pull request's diff
selects every battery. `scripts/lib` is copied and `tc_acquire` and `tc_preamble` are neutered, as `build_runner` in
`scripts/test-all-pr-battery-gate.test.sh` does. The environment is built from nothing (no inherited `CI`, `GITHUB_*`, `SOLEUR_*`, `TEST_*`, `TC_*`,
`SCRIPTS_SHARD`, `GIT_*`). Bun's limit is 5 s per test and one runner copy takes longer, so this new file sets its own
`setDefaultTimeout(120_000)` and 60 s per `spawnSync`, as `pqc-crypto-lint.test.ts` does; no existing limit changes. A `null` exit status is an
instrument error, never RED. Every refusal row asserts three things: no stub ran, exit 3, the refusal text.

**Threat model.** Accidental drift: a decline rule that reaches beyond pull requests. Accepted: on a pull request, heavy leg 1 may still run
nothing (ADR-262), now with a printed notice. Also accepted: a leg with one ungated suite stays green when its gated ones are wrongly declined;
`test-all-pr-battery-gate.test.sh` (`ev-merge-group`) covers that rule directly. A suite handed to the pool that never starts is already red (UNACCOUNTED).

**Mutation matrix.**

| # | Edit | Expected |
|---|---|---|
| 1 | Delete the whole `pull_request` condition from `_diff_touches`, event `merge_group`, all suites of the leg gated; width 1 and width 2 | RED, each |
| 2 | Same mutant, event name unset | RED: unset counts as not a pull request |
| 3 | Counter moved to the top of `run_suite`, together with an early return right before the real start | The shipped position refuses; the moved one ends green, so the row must catch it |
| 4 | The condition reads `${SCRIPTS_SHARD:-}` instead of `_SHARD_N` | RED: always empty at that point |
| 5 | `pull_request`, and `run_suite` returns early; once above and once below `suites=$((suites + 1))` | RED, each: not declined on purpose |
| 6 | Shard 1/2 on `pull_request`, all its suites declined on purpose, and one more gated suite on leg 2 | GREEN with the counted notice (RED if the group-wide counter is used) |
| 7 | One of two suites starts on `merge_group`, at width 1 and at width 2 | GREEN |
| 8 | `--enumerate` with zero starts | GREEN |

Width 2 rows set `CI=true`, leave `SOLEUR_DISABLE_SESSION_STATE` unset and require `[parallel] mode engaged — width=2` in the output; a host that falls
back to one slot is an instrument error, not a pass.

**Harness rows.** Suite edit that must go RED: the fixture leg contains one ungated suite (rows 1 and 2 then pass wrongly, and the row's own
"zero started" assertion catches it). Must-PASS: rows 6 to 8.

**Anchor.** None stored. The rows never run the real heavy suites.

### Guard 5 — the approval suite takes no table lock

**Property.** No statement in `approval-request.tenant-isolation.test.ts` alters or locks a table.

**Assembly.** The suite's text with comments removed, read by a separate file that needs no database
(`approval-request-no-table-lock.test.ts`), so it always runs and does not match its own patterns: `alter table`, `disable trigger`, and `lock` with or without the optional word `table` (`\block\s+(table\s+)?(only\s+)?public\.`), any letter case. Chokepoint for forged
rows: `forge()`, and its 10 call sites.

**Threat model.** Accidental drift: a later case copies the old pattern.

**Mutation matrix.**

| # | Edit | Expected |
|---|---|---|
| 1 | Put the old `forge()` body back | RED |
| 2 | Keep the new `forge()` and add a second case with `ALTER TABLE` in capitals | RED |
| 3 | `lock table ... in share row exclusive mode` in one case | RED |
| 4 | Dispatch: the file name is wrong (empty text) | RED: the text must contain `forge(` at least 10 times |
| 5 | Leave out the switch back to `origin`, then write the row directly | RED, in the database suite itself: after `forge()`, call `directWriter(t)`, then an update that breaks no `CHECK` (`expires_at` plus one day) must fail with "writes go through the approval RPCs" |

**Harness rows.** Suite edit that must go RED: the scan runs on an empty string (row 4). Must-PASS: the words "alter table" in a comment.

**Anchor.** None stored.

## User-Brand Impact

- **If this lands broken, the user experiences:** an account deletion that fails. `anonymise_agent_engine_data` and
  `anonymise_organization_membership` run when a user deletes their account, and migration 217 redefines the first one in production.
- **If this leaks, the user's data is exposed via:** a weakened tenant-isolation test. If the new filter in `cross-tenant-read-denied` stopped
  asking for the other tenant's rows, a later security-rule mistake could ship unseen.
- **Brand-survival threshold:** single-user incident

What limits it: 217's function body is byte for byte what production runs today; the filter still names both tenants; the security rules
themselves are not touched. CPO signed off on 2027-01-01 (see `## Domain Review`); `user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: tenant-integration workflow conclusion on main
  cadence: every push to main that touches the isolation surface
  alert_target: red-on-main tracker issue, filed or closed when an agent runs check-red-on-main.sh --report (today #14539); no workflow runs it
  configured_in: .github/workflows/tenant-integration.yml

error_reporting:
  destination: GitHub Actions job log; production account deletion errors already go to Sentry web-platform from server/account-delete.ts
  fail_loud: tearDownTenantUser throws with function name and SQLSTATE; the migration runner stops the release on a failed file

failure_modes:
  - mode: an erasure call gets slow again
    detection: one teardown timing line per user in the tenant-integration log (total, slowest call)
    alert_route: red tenant-integration-required check, then the red-on-main tracker
  - mode: migration 217 cannot get its lock in production within 5 s
    detection: the migrate job of web-platform-release.yml fails with SQLSTATE 55P03 and nothing is applied
    alert_route: e-mail to the operator from the release-outcome job of web-platform-release.yml
  - mode: two suites at a time adds flakes after merge
    detection: scripts/followthroughs/two-suites-14252.sh over five merge-queue runs, and any red queue run
    alert_route: comment on 14252 from the daily follow-through sweeper

logs:
  where: GitHub Actions run logs and the suite-timings-scripts artifacts
  retention: 90 days for logs, 14 days for timing artifacts

discoverability_test:
  command: curl -s "https://api.github.com/repos/jikig-ai/soleur/actions/workflows/tenant-integration.yml/runs?branch=main&status=completed&per_page=1" | jq -r ".workflow_runs[0].conclusion"
  expected_output: "success"
```

**Follow-through enrolment (only after a PASS).** `scripts/followthroughs/two-suites-14252.sh`, directive on #14252 **and the label `follow-through`**,
without which the daily sweeper does not read the issue, `earliest` = merge time plus
one day, `secrets=GH_TOKEN`. It walks merge-queue runs after the merge until five have all light legs green, prints the longest job per run, any
red light leg, and the output of `regenerate-shard-manifest.py --drift-report --group light` with one `--timings-dir` per run (it downloads each
run's timing artifacts first; without the flag the report refuses to run). Exit 2: fewer than five green runs. Exit 1: two or more runs with a red light leg,
or a median longest job above 0.85 times the median before the change (1,530 s over five merge-queue runs: the same kind of run, and no number to fill in after the verdict). Exit 5: exactly one red, needs a look. Exit 0: otherwise; the sweeper then
closes #14252. Exits 2 and 5 both leave the issue open. Its text says that five runs check speed, not the flake rate. Remedy: a small
pull request that deletes the one env line, never a revert of this one.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-238: the trial is reopened because the leg topology changed (13 light and 2 heavy); it is the last attempt at this topology; its rules
and its result. Written before the freeze with "result: pending", completed after the verdict (only `knowledge-base/` changes). Add one note to
ADR-262: a leg may run nothing on a pull request, never elsewhere. No new ADR.

### C4 views

No change. Checked in `model.c4`, `views.c4` and `spec.c4`: actors (Founder, Contributor / PR Author), systems (`github`, `infra.supabase`),
and the access relations between them. This work adds no actor, system, store or edge; CI legs and the dev database are not modelled separately.

### Sequencing

None: the decision is true when the pull request merges.

## Domain Review

**Domains relevant:** engineering, product (sign-off only)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** 18 rulings and 3 amendments on 2027-01-01, recorded in `decision-challenges.md`. Main points taken over: restore main's own function body instead of
a new one; two indexes only; no change to security rules; real teardown in the byok suites; prove the mechanism instead of looping runs; measure
the longest job `test` waits for; no restart of the trial.

### Product (CPO)

**Status:** reviewed
**Assessment:** signed off on 2027-01-01 with four conditions, all taken over: the comment on PR 9051 names the whole body (2.2); the two extra reads
in 3.1; `verify/217` on production after the release (AC11); quiet hours defined, D1 and D2 put to the operator, and the wait for the trial stated
plainly. One condition is met another way: instead of reading production row counts, 217 limits its own lock wait and build time, and a slow
build on dev brings the count back (ruling A8).

### Plan review

Migration, architecture and simplicity reviewers, then a test-design reviewer and a fact check of the plan against the code, 2027-01-01. All findings
taken over except one: task 1.1 stays, because the brief asks for the
exact measuring step of anything not measured as the first task.

No user interface file is created or edited, so there is no Product/UX gate.

## Infrastructure and GDPR

- No server, secret, vendor or scheduled process is added: no IaC section.
- No new store, connection or crypto; the existing posture is restated in `## Encryption Posture`.
- GDPR: migration 217 touches an erasure function. No new data, purpose, recipient or retention. Result of the gate is in `## GDPR Gate`.

## Encryption Posture

No store or connection is added. Migration 217 adds two indexes inside the existing production database, so its ledger posture applies unchanged
(`scripts/encryption-posture-ledger.json`, store `supabase.prd`).

```yaml
at_rest:
  - store: supabase.prd (two new indexes in the existing database)
    mechanism: provider-managed:supabase-postgres-aes256
    symmetric_key_bits: 256
    pqc_status: symmetric-256-grover-safe
    evidence: Supabase security documentation, https://supabase.com/docs/guides/security, retrieved_on 2026-07-24 (ledger row supabase.prd)
    defends_against: physical-media compromise of the managed Postgres storage
    does_not_defend: a leaked service-role key, a row-security bypass, or any query over a legitimate connection; the provider holds the key
    disclosed_as: not-publicly-claimed
    live_verification: unavailable:named SOC 2 attestation formalization pending, tracked in #6911
in_transit: []  # no connection is added or changed
```

## Downtime & Cutover

**Operation.** Two plain `CREATE INDEX` statements on `public.organizations` and `public.workspaces`. Each holds a `SHARE` lock: reads go on, writes to
that table wait until the migrate transaction commits. `organizations` is built first, so its writers wait through both builds. Nothing restarts. A
write to either table that waits longer than the API's 8 s statement limit fails and must be retried; only creating or changing an organization or a
workspace is affected.

**Zero-downtime path considered.** `CREATE INDEX CONCURRENTLY` takes no write lock, but the runner applies each file inside one transaction, where
Postgres refuses it. Changing the runner for two small indexes is the larger risk. The path taken is a plain build that must stay well under 8 s, with
two limits in the file as the backstop: `lock_timeout = '5s'` and `statement_timeout = '15s'` (ruling A8).

**Worst case.** A build is cancelled after 15 s, the whole file rolls back, the release stops, and the old code and schema keep serving.

**Check per stage.** Dev: both builds together take 5 s or less on about 600,000 rows each, read from the first apply and written in the PR. Over that,
read the two production row counts and go back to the CTO agent before merge. That production tables are smaller than dev's is assumed, not read.
Production: `verify/217` after the release. **Rollback:** the down file drops both indexes; no data is changed.

## GDPR Gate

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

| Check | Result |
|---|---|
| GDPR-Art-6, GDPR-Art-5e | No finding: no new column or table. The header of 217 still carries a `LAWFUL_BASIS` line |
| GDPR-Art-17 | No finding: no new foreign key to users. The erasure function keeps the body production runs today (AC5) |
| GDPR-Art-17-caller | No finding: the function is called from `server/account-delete.ts` |
| GDPR-Chapter-V, GDPR-Art-9 | No finding: no vendor, no special-category column |

Suggestion, accepted: on dev only, main's body no longer deletes rows of `agent_engine_recovery_checkpoints`, a table that exists only there and is
empty. PR 9051 must bring that delete back in its own new migration; the comment of task 2.2 says so.

## Risks and how they are limited

| Risk | Limit |
|---|---|
| Writing 217 to the shared dev database surprises another session | Comment on PR 9051 first; the runner takes the dev mutex |
| PR 9051 merges with the slow body | Guard 1 turns its pull request red after the next sync with main |
| Two refs apply 217 at the same time (#8049 is open) | `CREATE OR REPLACE` and `IF NOT EXISTS`; one unrelated red is possible on the first apply and gets the one allowed re-run |
| Production index build blocks writers | `lock_timeout = '5s'` and `statement_timeout = '15s'` in the file, so writers wait a bounded time; a failure stops the release with nothing applied |
| The tenant job gets longer (median 873 s, cap 19 min) | Faster calls give time back. If the median rises by more than 30 s, create fewer users; the cap does not move |
| One revert would undo code for a migration already applied | Roll back with small forward changes only |
| Part A waits for the trial, up to two nights | 217 helps every branch from its first apply on dev; only the test-side fixes wait. The brief rules out a **second** trial, not this one |
| Erasure still reads two columns without an index (`workspace_engine_settings.updated_by`, `agent_engine_runs.created_by`) | Accepted: both tables are small on dev. Their row counts go in the PR; the index ruling stays at two |
| Tables in dev keep growing | Made harmless, not stopped. The purge is a separate issue for the operator |

## Non-Goals

- Bulk purge of leftover dev users, organizations and workspaces: its own issue, needs the operator's go (row D1). Filed in Phase 9 with the count, the
  exact filter and a dry run.
- Narrowing the tenant-integration test set: #12905 stays open.
- The generator's objective, the aggregator, and the dev mutex.

## Issue closure

| Issue | In the pull request | Why |
|---|---|---|
| #15031, #14956, #15088 | Closes | Cause fixed; all eight items land |
| #14845 | Ref, or Closes if the four users are removed | Its done-when also asks to remove the leftover users of four named runs. They exist (row D2); removing them waits for the operator's go |
| #14539 | Ref | Closed by `check-red-on-main.sh --report` once main is green; run it after the release |
| #14252, #11556, #14345, #12905 | Ref | Open work remains |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "The cause is measured" [issue #14845] | Research Insights, task 1.1 | mapped |
| 2 | "The cleanup finishes within the timeout, without hiding a real cleanup failure" [issue #14845] | Phase 2, 3.6 | mapped |
| 3 | "Leftover synthetic users from the runs above are looked up and removed from dev" [issue #14845] | Looked up: row D2. Removal is put to the operator in the PR (row D2) | waiting for operator |
| 4 | "the same replay in the approval-request suite, or take the table lock at the start" [issue #14956] | 3.2 (no lock at all, which serves the same outcome) | mapped |
| 5 | "One guard assertion and one mutation row per item" [issue #15088] | Phase 4, Guards 2 to 4 | mapped |
| 6 | "Flip `SOLEUR_TEST_JOBS: \"2\"`" [issue #14252] | 6.2, Phases 7 and 8 | mapped |
| 7 | "Strip comment-only `lock:test-all` false positives" [issue #14252] | — | descoped — justification: already on main with a guard (PR 14513) |
| 8 | "Post-rollout shard evaluation" [issue #14252] | follow-through script | mapped |
| 9 | "one comment on #11556 with before/after" [brief] | Phase 9 | mapped |
| 10 | "check #15101" [brief] | 5.4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 1, 2, 3 | asks 1 to 4 | asked |
| Guard 1 | — | inferred — justification: without it PR 9051 puts the slow body into production and back on dev |
| 3.4, 3.5 (teardown of 24 users) | "users leak" [brief] | asked |
| Guard 5 | — | inferred — justification: the deadlock pattern was copied once already (#13831, then #14956) |
| Phase 4 | ask 5 | asked |
| Phases 6 to 8 | ask 6 | asked |
| ADR-238 amendment | — | inferred — justification: ADR-238 says when the trial may reopen, so the reopening must be recorded there |

### Split Assessment

- Subsystems touched: 5 — apps/web-platform, plugins/soleur, scripts, .github, knowledge-base
- Planned files: about 24 | Estimated changed lines: about 900
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — database and test suites first, guards and trial second. Not followed: the operator asked for one pull request
  ("Epic #11556 (CI time), one PR"), and Part A must not wait for a second trial. It does wait for this one, at most two nights.

## Test Scenarios

1. Two tenant-integration jobs of different branches overlap: no `40P01` in the approval suite, no `57014` in a teardown.
2. Tenant A asks for the rows of A and B: gets one row, its own. Tenant A reads an anonymised grant by id: gets nothing.
3. A byok test fails in the middle: its users are still removed by `afterEach`.
4. Migration 217 on an empty database (the rls-fuzz stack) and on dev: same function body as 138, two valid indexes; applied twice: no error.
5. `merge_group` run of heavy leg 1: both suites start. `pull_request` run with no related file: notice line, green.

## Acceptance Criteria

### Before merge

- [ ] AC1 The cold and warm timing of task 1.1 is in the PR, or the note that both readings were warm.
- [x] AC2 After 217: `EXPLAIN` of the inner lookups on `organizations.owner_user_id` and `workspaces.organization_id` (taken from the membership
      function; `EXPLAIN` of a function call hides them) uses the new indexes; mean per call
      from `pg_stat_statements` deltas is at most 20 ms for each.
- [ ] AC3 Three executed tenant-integration jobs on this branch carry none of: teardown `57014`, `40P01` in approval-request or legal-acceptance,
      `57014` in cross-tenant-read-denied, hook timeout. The log line `legal-acceptance scenario replay 40P01` counts as a failure even in a green job. No `anonymise_*` call above 1 s in their timing lines; the `deleteUser`
      time is printed apart and judged only against the hook limit. Jobs that are void under 5.2 do not count either way.
- [ ] AC4 The user ids in one run's teardown lines plus the users created between its start and end, in a run with no overlapping tenant-integration
      job (62 of 181 had none): 0 still present one hour later. If 3.4 fell back, only the byok users remain, and their number and the follow-up
      issue are in the PR.
- [x] AC5 The function body in 217 is identical to the one in 138 (a case in the Guard 1 test compares them).
- [ ] AC6 Guards 1 to 5 are green on the tree, and every mutation row above exists and gives the stated result.
- [ ] AC7 `git diff origin/main` shows no raised `timeout`, cap or bound, no change to `main-health-monitor.yml`, and no change to
      `scripts/suite-durations*.tsv`; shard tables change only through the generator.
- [x] AC8 The comment on PR 9051 exists and is older than the first push with 217.
- [ ] AC9 The trial has a recorded verdict in `ab-measurements.md` under the rules above, or no trial ran after two red smokes. With anything but
      PASS, `git grep SOLEUR_TEST_JOBS .github/workflows/ci.yml` prints nothing.
- [ ] AC10 The PR body uses `Closes` only for the issues marked so in `## Issue closure`.
- [ ] AC14 Rows D1 and D2 are put to the operator in the PR body; nothing is deleted without an explicit go.

### After merge

- [ ] AC11 Release and postmerge pass; `verify/217`, run read-only on production after the release, returns `bad = 0` on every
      row; its output is in the PR.
- [ ] AC12 One comment on #11556 after five merge-queue runs, with the three numbers before and after.
- [ ] AC13 After a PASS only: the follow-through directive and the label `follow-through` are on #14252 and its script runs from main.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or has no threshold fails `deepen-plan` Phase 4.6.
- The pull request is a draft during the trial: its pull request runs are red by design. Only dispatched runs count.
- 217 cannot be edited after its first push. A fix is a new file with a number that no branch uses; 218 to 234 belong to PR 9051.
- `set local session_replication_role` must be switched back at once, or the rest of the scenario runs without the trigger it is testing.
- The W=1 arm is the frozen head minus one line. Guard 2 must accept the missing line, or every serial run is red.
- `legs_ok` counts are exact: a later re-split changes the matrix, the table header and the count together.
- The evaluator's gate 1 reads the longest job `test` waits for. Reading only the light legs would overstate the gain.
