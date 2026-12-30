---
title: "feat(broker): the B-1 store check answers for an unlisted workspace without reading its members (migration 216)"
date: 2026-12-30
slug: feat-b1-list-check-before-members
branch: feat-one-shot-b1-list-check-before-members
issue: 11637
refs: [11637, 13946, 9471, 9825]
closes: []
pr: 15032
type: feature
lane: cross-domain
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(broker): the B-1 store check answers for an unlisted workspace without reading its members (migration 216)

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Overview

`public.check_credential_broker_b1_admission` decides whether a session may use the credential broker. Today (migration
203) it reads all members of the workspace, the personnel list and the notices before it answers, even when the workspace
is not on the internal test list. Migration 216 makes it look at the list first. For a workspace that is not on the list it
answers `workspace-not-listed` and reads nothing else. Every other answer stays the same.

Why now: the CLO made this a condition before the mirror `FLAG_CREDENTIAL_BROKER` first reads 1 in production, because from
then on the check can run for customers' workspaces. The broker is off everywhere, and no application code changes.

The pull request says `Ref #11637, Ref #13946`, never `Closes`.

## Enhancement Summary

**Deepened on:** 2026-12-30. **Agents:** CTO (rulings), CPO (sign-off), data-integrity-guardian, code-simplicity-reviewer. The
brief asked for a small fan-out, so the full agent panel of deepen-plan did not run.

1. No input was found for which 216 answers differently from 203 (by reading, not by a run).
2. The production read now compares the md5 of the whole live body; the verify files alone would miss a changed tail.
3. The live cases run again on the final bytes before the push; live case 3 runs the whole down, as `postgres`.
4. The down refuses unless 216's body is live. The rollback recipe no longer leaves the live suite red.
5. Not taken: cutting the table of wrong bodies from five to two rows. The CTO ruling (item 3) names the table as the
   replacement for a battery row, and it costs a few lines.

## Research Insights

### Premise validation

| Claim | Checked | Result |
|---|---|---|
| The live body is migration 203 | read 202, 203 and its down | Holds. 203 is the last file that defines the function; its down restores 202's body, so 216's down must carry 203's. |
| Two statements in a STABLE plpgsql function share one snapshot | PostgreSQL docs, [Function Volatility Categories](https://www.postgresql.org/docs/current/xfunc-volatility.html): "PostgreSQL will execute all commands of a STABLE function using the snapshot established for the calling query" | Holds. Also measured on a scratch Postgres 17.6 (a member committed between the two reads): STABLE saw 1 member, a VOLATILE copy saw 2. |
| The scan counters show the member read | measured on the same scratch database, 203's body, unlisted workspace with 3 members | Holds. One call adds 1 scan (3 rows) on `workspace_members`, 3 on `credential_broker_b1_personnel`, 3 on `credential_broker_b11_notices`. |
| All verify files run again on every deploy | `gh run view` of the releases of the last 5 migration merges, 203 and 214 included | **False.** `verify-migrations` was `skipped` in all 5. Known and open: #9471, #9825. |
| verify/203 passes today | read `run-verify.sh`; one read-only query on Postgres 17.6 | **False.** It returns one column where the script requires `check_name` and `bad`, and `has_function_privilege('PUBLIC', ...)` fails with `role "PUBLIC" does not exist`. |
| No open pull request adds a migration | `git ls-tree` over every remote branch | **False.** The draft PR #9051 (583 files, so a file listing cut at 100 misses it) carries 216 to 232 on its branch. |
| #11637 and #13946 are open | `gh issue view` | Holds. PR #14987 names both; it touches no file of this plan except ADR-325, near other lines. |

### Property list

1. For a workspace that is not on the list, the function reads no row of `workspace_members`,
   `credential_broker_b1_personnel` or `credential_broker_b11_notices`.
2. Every input gets the same answer as under 203.
3. One call decides on one state of the database, as under 203.
4. Someone can show, before the mirror first reads 1, that the function in production is this one.

### Cut list

- A differential run of 203's and 216's bodies over all conditions: property 2 is held by the byte-for-byte test, and the
  existing live cases cover each answer.
- A mutation-battery row: the test file's own table of wrong bodies does the same (CTO ruling, item 3).
- A fix of `verify-migrations`: #9471 needs its own pull request and a dark launch.
- An index, a new table, a new grant: none is needed; the list is read by its primary key.

### Patterns and learnings

- Pattern to copy: migration 214 with its down, `verify/214`, `214-body-edits.ts` and its shape test.
- `2026-09-24-editing-an-already-applied-migration-during-review-breaks-the-dev-ledger.md`: a file that CI has applied to
  DEV is frozen, comments included.
- `2026-07-11-verify-sentinel-content-test-must-pin-case-polarity.md`: a test of a verify file must pin `THEN 0 ELSE 1`.
- `2026-10-26-posture-sentinel-must-track-the-diff-that-changes-the-posture.md`: check the older verify files too. Done:
  only 202 and 203 name the function, and both stay true.
- Research fan-out was kept small, as the brief asked. No community or registry search ran: this is one database function.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform; no page or component changes)

## Implementation Phases

### Order that must not be broken: the SQL is reviewed before the first push

`.github/workflows/tenant-integration.yml` applies a pull request's migrations to the shared DEV database on the first push
that carries them. After that the file is skipped when it is edited, and `dev-ledger-parity` fails on a changed byte. So:

1. Write everything in phases 1 to 3 and commit locally. Do not push.
2. Run the live cases on a local stack (phase 3).
3. Have the up and the down reviewed (`soleur:engineering:review:data-integrity-guardian` and
   `soleur:engineering:review:security-sentinel`), and fix what they find. After the last edit of the SQL, delete the row
   of 216 from `_schema_migrations` of the **local** stack, apply again and run the live cases again: the runner skips a
   filename that it has recorded, so a plain second run would still test the old body.
4. Check that 216 is still the next free number on `origin/main`. If #9051 has merged, take the next free number.
5. Only then push, and comment on #9051 at once that 216 is taken, so its migrations need new numbers above the last one on
   `main`. From here on a fix of the SQL is a new migration.

### Phase 1 — The migration

`216_credential_broker_b1_admission_list_first.sql`. No top-level `BEGIN` or `COMMIT`. In this order:

- `SET LOCAL lock_timeout = '5s';`
- A precondition block: raise when the function (by `to_regprocedure`) or one of the four tables is missing.
- `CREATE OR REPLACE FUNCTION`: 203's text with exactly one insertion, between the check for a missing workspace id and
  203's comment `-- Steps 1-4 in one single-statement MVCC snapshot`:

```sql
  -- Step 0 (216): a workspace that is not on the list is answered from the list alone, before any member, personnel or
  -- notice row is read. STABLE makes this read and the statement below use one snapshot (that of the calling query), so
  -- the function must stay STABLE. The statement below checks the list again on purpose: it is a backstop that refuses if
  -- the function ever stops being STABLE. Do not remove it as dead code.
  IF NOT EXISTS (
    SELECT 1
      FROM public.credential_broker_b1_workspaces w
     WHERE w.workspace_id = p_workspace_id
  ) THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'workspace-not-listed');
  END IF;

```

- 203's `REVOKE` and `GRANT`, unchanged. `credential_broker_repos_valid` is not touched.

Why this shape (CTO ruling, item 1): plpgsql plans and runs a statement only when it reaches it, so no query plan can bring
the member read back. A join from the list in one statement would depend on the plan.

`216_credential_broker_b1_admission_list_first.down.sql`: one `BEGIN; ... COMMIT;`, the 5 s `lock_timeout`, a refusal
unless the live `prosrc` holds the text `Step 0 (216)` (a missing function refuses too), then **203's** body byte for byte (not 202's), the `REVOKE` and the `GRANT`. That refusal
stops a run after 203's down and a run over a later migration's body. The header has no backslash and says: by hand in
production, while on DEV the reconcile workflow runs it when the pull request closes unmerged; not while the mirror `FLAG_CREDENTIAL_BROKER` reads 1 in Doppler or on any running web host (a running
container keeps its old mirror until the next release); before the downs of 203 and 202; and after it the flip is blocked
until the early check is live again.

### Phase 2 — The verify files

- `verify/216_credential_broker_b1_admission_list_first.sql`, two rows with `check_name` and `bad`:
  - the function is STABLE (`provolatile = 's'`);
  - `starts_with(prosrc, <fragment>)`. The fragment runs from the first character of the body (the `DECLARE` block) through
    the new check to `WITH ws AS (`. "Starts with" leaves no place in front of the check for another read.
  - Both resolve the function with `to_regprocedure`, so a missing function gives `bad = 1` and no error. Definer rights,
    `search_path` and grants stay with verify/202 and verify/203.
- `verify/203_...sql`: fix its two defects and keep every assertion. One named row per check, `'public'` in lower case, and
  the header line about a "single integer column" corrected. The strings `AS bad`, `provolatile = 's'` and
  `array_ndims(p_repos)` stay, because the shape test of 202 reads them. It stays true on 216's body, because `WITH ws AS` stays.

### Phase 3 — The tests

Write them first and see them fail (`cq-write-failing-tests-before`).

`test/supabase-migrations/216-body-edits.ts` and `216-credential-broker-b1-admission-list-first.test.ts`, offline, after
the 214 pair:

- 203's function plus the one listed edit gives 216's, byte for byte; an unlisted change is red.
- The scan of earlier migrations matches `CREATE` with and without `OR REPLACE` and finds 202 and 203 only, 203 last.
- Up: shape as in phase 1, only this function is defined, `STABLE` stands in its header.
- Down: 203's function byte for byte, the refusal comes first, one transaction, the `APPLY WITH` line.
- verify/216: exact shape with `THEN 0 ELSE 1`, and 216's body starts with the fragment while 203's does not.
- A table of wrong bodies, each of which must not start with the fragment: the check after the CTE; the check commented
  out; `EXISTS` for `NOT EXISTS`; a member read before the check; a member read in a `DECLARE` initialiser.

`test/supabase-migrations/verify-sql-string-literals.test.ts`: over all verify files, each names `check_name`, and none
passes `'PUBLIC'` in upper case to a `has_*_privilege` function. Remove only the comments, with `stripSqlComments` of
`test/helpers/sql-lex.ts`. The file's own `lex()` also blanks string literals, so `'PUBLIC'` could never be found in its
output. Two inline fixtures must be reported: one with `'PUBLIC'`, one with `check_name` only in a comment.

`test/rls-fuzz/credential-broker-b1-b11.integration.test.ts`, live database, four new cases. Each runs in one transaction
that is rolled back. The counter of a table is `coalesce(seq_scan,0) + coalesce(idx_scan,0)` in
`pg_stat_xact_user_tables`, read before and after the one call and cast to `::int` (postgres.js returns a bigint as a string):

1. Unlisted workspace **with a member**: the answer is `workspace-not-listed`; the difference is 0 for the member,
   personnel and notice tables and above 0 for `credential_broker_b1_workspaces`.
2. Control: a listed workspace with a member and a non-null notice version: above 0 for all four tables.
3. Second control, in `rolledBackRaw`: as `postgres`, seed, then run the whole down file (refusal, function, `REVOKE`,
   `GRANT`) with its one `BEGIN;` line and its one `COMMIT;` line removed. Assert that exactly one of each was removed and
   that none is left. Only then `set local role service_role` (that role does not own the function and could not replace
   it), read the counters, make the call of case 1, read again: above 0 for `workspace_members`. This shows that the
   measurement catches 203's body, and it runs the down.
4. verify/203 and verify/216 run on the live database: exactly the columns `check_name` and `bad`, at least one row, every
   `bad` 0.

`.github/workflows/rls-authz-fuzz.yml`: the floor of this file goes from 20 to 24, the comment above it names 216, and the
two verify files join `paths:`.

`scripts/dev-ledger-parity.test.sh`: add `216_credential_broker_b1_admission_list_first.down.sql` to `PIN_LATER`, after 215.

### Phase 4 — Records

- **ADR-325**: one dated italic marker under "Before the mirror first reads 1 in production" of the amendment of 2026-12-29:
  migration 216 does this from the moment it is applied in production; the evidence goes on #13946; verify/216 runs again
  right before the flip script. No new amendment (CTO ruling, item 4).
- **LIA**: one dated marker on the bullet "Data and persons" of section 11: from migration 216 on, the check reads only the
  list entry of an unlisted workspace and no member ids; this also applies to the marker of 2026-12-29 in section 2. It must
  **not** say that condition (1) is met. The CLO agent confirms or replaces the wording.
- **CLO attestation of this pull request.** Re-evaluation trigger 1 of
  `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr14924.md` names "the admission function in the database", so
  it fires here. The CLO agent signs `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15032.md`
  with `head_read:` set to the commit that was read, and each audit whose trigger fires gets a pointer in `later_review`. The signed bodies stay as they are.
- **`apps/web-platform/docs/migration-rollback.md`**: a short section for 216, outside the approval-request table. The
  production rollback is a forward migration that restores 203's body. The same pull request deletes verify/216, its entry
  in `paths:`, the 216 shape test and `216-body-edits.ts`, takes live cases 1 and 3 out, reduces case 4 to verify/203 and
  lowers the floor to 22. After a down that was run by hand all of them stay, because the test database still applies 216.
  For the rule on the mirror and the flip the section points to the header of the down.

**Records that become out of date and are corrected elsewhere:**

| Record | What it says | Corrected by |
|---|---|---|
| `knowledge-base/legal/article-30-register.md`, PA-43 (b), (c), (g) | as built (migration 203), the check reads all members | The part (b) pull request, after #14988 has merged (that one edits the file, so this one must not) |
| `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, section 15 items 10 and 14, section 16 item 3, section 17 item 8 | the same, where they describe the read | The part (b) pull request; the CLO names the exact items in the attestation of this one |
| `counsel-review-11637-pr14924.md`, section 3 | "Migration 203 reads the ids of all members" | Nothing: a signed statement of that date; the pointer is enough |
| `knowledge-base/engineering/architecture/diagrams/model.c4`, edge `api -> supabase` | names the function and when it is called | Nothing: it does not say what is read, so it stays true |

### Phase 5 — After the release

Done by the agent, read-only, no person needed:

1. In the release that carries the merge commit, job `migrate` is green.
2. Read production under Doppler `prd`, with this one command (a `SET TRANSACTION READ ONLY` outside a transaction has no
   effect, so `--single-transaction` must stay):

   ```bash
   psql "$DATABASE_URL_POOLER" --no-psqlrc -v ON_ERROR_STOP=1 -tA --single-transaction \
     -c 'SET TRANSACTION READ ONLY' \
     -f apps/web-platform/supabase/verify/216_credential_broker_b1_admission_list_first.sql \
     -f apps/web-platform/supabase/verify/203_credential_broker_b1_admission_stable_cte.sql \
     -c "SELECT filename, content_sha FROM public._schema_migrations WHERE filename LIKE '216_credential_broker%'" \
     -c "SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.check_credential_broker_b1_admission(uuid,uuid,text[],text)')"
   ```

   Every verify row must end in `|0`. `content_sha` must equal `git hash-object` of the file on `main`: it shows which file
   was applied. The `md5` must equal the md5 of the text between `AS $$` and `$$;` in that file: only this shows that the
   whole live body is 216's, because verify/216 pins the start and verify/203 two fragments. `verify-migrations` will be
   skipped, so its colour proves nothing.
3. Put the output on PR #15032 and #13946, and add to the flag-on list on #13946: "run the read of phase 5, step 2, of
   this plan (verify/216, verify/203 and the md5 of the body) against production right before the flip script; if it fails or
   did not run, do not flip", with the command in the comment. The list already has a box for this migration (tick it with
   the evidence) and a box for the public texts (leave it open for part (b)).
4. Comment on #9471 that verify/203 could never pass before this pull request.

### Part (b), a separate later draft pull request: the public legal texts

**Precondition:** step 2 of phase 5 shows migration 216 live in production. The new public text is untrue before that.

**Order for users (CPO sign-off):** 216 live, then the public text live, then the flip. The flip waits until the corrected
text is live on the public site in all three documents; a merged pull request is not enough.

**Files:** `docs/legal/privacy-policy.md` (4.19), `docs/legal/gdpr-policy.md` (3.21),
`docs/legal/data-protection-disclosure.md` (2.3(am)), their three mirrors under `plugins/soleur/docs/pages/legal/`,
`apps/web-platform/lib/legal/legal-doc-shas.ts`, the records of the table above, and the line on condition (1) in the LIA.

**Wording:** already ruled in
`knowledge-base/project/specs/archive/20261229-185537-feat-broker-flag-on-prep-11637/clo-rulings-2026-12-29.md`, section
"2. UI-1 and LEGAL-5". The CLO agent confirms it there. #13946 already tracks this work, so no new issue is needed.

## Files to Create

- `apps/web-platform/supabase/migrations/216_credential_broker_b1_admission_list_first.sql`
- `apps/web-platform/supabase/migrations/216_credential_broker_b1_admission_list_first.down.sql`
- `apps/web-platform/supabase/verify/216_credential_broker_b1_admission_list_first.sql`
- `apps/web-platform/test/supabase-migrations/216-body-edits.ts`
- `apps/web-platform/test/supabase-migrations/216-credential-broker-b1-admission-list-first.test.ts`
- `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15032.md` (written by the CLO agent)

## Files to Edit

- `apps/web-platform/supabase/verify/203_credential_broker_b1_admission_stable_cte.sql`
- `apps/web-platform/test/supabase-migrations/verify-sql-string-literals.test.ts`
- `apps/web-platform/test/rls-fuzz/credential-broker-b1-b11.integration.test.ts`
- `apps/web-platform/scripts/dev-ledger-parity.test.sh`
- `apps/web-platform/docs/migration-rollback.md`
- `.github/workflows/rls-authz-fuzz.yml`
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`
- `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`
- `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr14924.md` (`later_review` only, and any other audit the CLO names)

Not edited: 202, 203 and its down (frozen), `b1-store.ts`, `b1-seam.ts`, and every file of PR #14988.

## Open Code-Review Overlap

None. No open issue with the label `code-review` names one of these files (checked 2026-12-30).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing while the broker is off. Later, with the mirror at 1 and a failed
  flag read: a customer who starts or resumes a session and gets no GitHub access in it (the check errors or refuses), or a
  session of an enrolled Jikigai workspace that gets a token which is not limited to its repository (the check wrongly says "not listed").
- **If this leaks, the user's data is exposed via:** the member ids of a customer's workspace, read by a check that does not
  need them. They do not leave the database, but the public text of part (b) will tell customers that the check looks up, by
  workspace identifier, whether the workspace is on the list (the CLO keeps the final wording).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one customer who loses GitHub access, or whose members are read against a public
  promise, is enough to break trust; the same tier as PR #14924, which made the check reachable for customers.

`soleur:engineering:review:user-impact-reviewer` runs at review time.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO agent, 2026-12-30, five rulings in
`knowledge-base/project/specs/feat-one-shot-b1-list-check-before-members/decision-challenges.md`: the design, verify/203, proof
and production pin, records, number.

### Legal

**Status:** reviewed (carried forward)
**Assessment:** the CLO ruling of 2026-12-29 (LEGAL-1) set the condition that this migration is written for. Still owed before the
merge: the attestation and the LIA wording of phase 4.

### Product

**Status:** reviewed, plan-time sign-off for the threshold
**Assessment:** CPO agent, 2026-12-30: approved with changes; all five are in this plan. The sign-off does not lift P-2, which
keeps its own conditions. Dissent: until #9471 is fixed only a manual step shows that 216 is still the live function at the
flip; a stricter reader would make the flip script run verify/216 itself.

### Product/UX Gate

No user interface: no file under `components/` or `app/`.

## Architecture Decision (ADR/C4)

### ADR

No new decision. ADR-325 already says that a migration makes the check answer without reading the members. Phase 4 adds the
dated marker in this pull request.

### C4 views

No change. The three files were searched for the function and the store. The caller (`api`), the database (`supabase`) and
the edge between them are modelled, and the edge names the function and the cases in which it is called. No person, system,
store or access right is added, and the edge does not say which rows are read. `model.c4` belongs to #14988 for now.

### Sequencing

The marker takes effect when 216 is applied in production.

## Observability

```yaml
liveness_signal:
  what: "none of its own: the function is not called while the broker is off; once it is called, a failed call is the store-error path that b1-store.ts already has"
  cadence: "per call"
  alert_target: "Sentry alert egress-chain-flag-unreadable (email), only for a session that is refused at mirror 1"
  configured_in: "apps/web-platform/infra/sentry/issue-alerts.tf"
error_reporting:
  destination: "Sentry web-platform, through server/observability.ts, as before"
  fail_loud: "a database error in the function refuses the session at mirror 1 and sends the error event flag-unreadable"
failure_modes:
  - mode: "216 is not the live function in production (not applied, or replaced later)"
    detection: "verify/216 returns bad=1; run by the agent after the release and again right before the flip script"
    alert_route: "no automatic alert while verify-migrations is skipped (#9471); the flag-on list on #13946 forbids the flip"
  - mode: "a later migration makes the function VOLATILE or reads before the check"
    detection: "the live cases of credential-broker-b1-b11.integration.test.ts in rls-authz-fuzz.yml, on the pull request"
    alert_route: "red check on that pull request"
  - mode: "the migration fails to apply"
    detection: "job migrate of web-platform-release.yml is red and the release stops"
    alert_route: "release-outcome, as for every release"
logs:
  where: "GitHub Actions logs of the release and of rls-authz-fuzz; Postgres logs in Supabase"
  retention: "as configured there"
discoverability_test:
  command: "bash apps/web-platform/scripts/run-verify.sh"
  expected_output: "ok 216_credential_broker_b1_admission_list_first.sql/"
  credentials_required: "Doppler prd DATABASE_URL_POOLER, SELECT only - the live function body exists only in the production catalog, and no public endpoint shows it"
```

Nothing here closes an issue after a waiting time, so no follow-through is enrolled.

## Encryption Posture

No new store and no new connection. The migration replaces a function over existing tables.

```yaml
at_rest:
  - store: supabase.prd
    mechanism: "provider-managed:supabase-postgres-aes256"
    symmetric_key_bits: 256
    pqc_status: symmetric-256-grover-safe
    evidence: "scripts/encryption-posture-ledger.json, store supabase.prd (attestation https://supabase.com/docs/guides/security, retrieved 2026-07-24)"
    defends_against: "physical-media compromise of the managed Postgres storage"
    does_not_defend: "a leaked service-role key or any query over a legitimate connection"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable: tracked by #6911, as in the ledger"
in_transit: []   # no connection is added or changed; the web container's existing HTTPS call to Supabase stays as the ledger records it
```

## GDPR gate

`soleur:gdpr-gate` on this plan, 2026-12-30. **This is not legal review. Findings are heuristic.** No finding: no column, no
table, no foreign key to `users`, no vendor, no special category. The change removes a read of personal data (data
minimisation, Art. 5(1)(c)). The CLO attestation of phase 4 is the legal check.

## Guard Contract

### Guard 1 — The unlisted answer reads the list and nothing else

**Property.** For a workspace that is not on the list, one call of the function scans none of the three tables with personal
data, and answers `workspace-not-listed`.

**Assembly.** Every statement that the function runs before it returns. The chokepoint is the function body itself: the app
has one call (`readB1Admission`), and everything in front of the first `RETURN` for an unlisted workspace is the text from
the first character of `prosrc` to the end of the new check. Two instruments cover it: the counters in Postgres see any scan
by any statement, whatever its text; `starts_with` in verify/216 pins the whole text in front of the member read.

**Threat model.** Accidental drift: a later migration that rewrites the body, moves the check or drops STABLE. Accepted
residual, by name: until #9471 is fixed, nothing in production runs verify/216 by itself (CTO ruling, item 3, with dissent).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Restore 203's body (216's down) and make the unlisted call | RED: scans on `workspace_members` |
| 2 | Move the check behind the CTE statement (order, not absence) | RED: counters and fragment |
| 3 | Add a second read, of the members, in front of a correct check | RED: counters and fragment |
| 4 | Read the members in a `DECLARE` initialiser | RED: fragment, because it starts at the first character |
| 5 | Drop `STABLE` from the header | RED: `provolatile` row and byte-for-byte test |
| 6 | Write `EXISTS` for `NOT EXISTS` | RED: every listed-workspace case answers wrongly |
| 7 | Suite: seed the unlisted workspace without a member, or read the counters from another connection | RED: the case first asserts that the member row exists, and control 2 must be above 0 |
| 8 | Suite: skip the file | RED: floor of 24 executed cases in the workflow |
| 9 | Must PASS: a listed workspace scans all four tables and is admitted | GREEN |

### Guard 2 — A verify file can run

**Property.** Every file in `supabase/verify/` names `check_name` outside comments and never passes `'PUBLIC'` to a
`has_*_privilege` function; the two files of this function also run on a live database.

**Assembly.** The directory walk that `verify-sql-string-literals.test.ts` already does (every `*.sql`, not a list), and for
the two files of this function a real run on the live test database.

**Threat model.** Accidental drift: a new file that copies verify/203's old form. Accepted residual, by name: a static check
sees only these two mistakes; running all files in CI is proposed on #9471.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `check_name` from one file | RED |
| 2 | Write `'PUBLIC'` in a second file after a correct first one | RED (and an inline fixture proves that the search sees literals) |
| 3 | Point the walk at an empty directory | RED: the existing "non-empty population" case |
| 4 | Put `check_name` only in a comment | RED: comments are removed first |
| 5 | Must PASS: lower-case `'public'`, as in verify/128 | GREEN |

## Scope Check

The brief is the freeform description in the pipeline prompt.

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Migration 216 makes public.check_credential_broker_b1_admission answer `workspace-not-listed` WITHOUT reading that workspace's members, the personnel list or the notices." | Phase 1, Guard 1 | mapped |
| 2 | "Same answer as today for every other condition." | Phase 1 (one insertion), byte-for-byte test | mapped |
| 3 | "New up + down + verify file + tests." | Phases 1 to 3 | mapped |
| 4 | "make STABLE a pinned property (verify file and test)" | Phases 2 and 3 | mapped |
| 5 | "either the text stays or verify/203 is amended" | Phase 2 | mapped |
| 6 | "the SQL must be reviewed before the first push that carries it. State this in the plan." | "Order that must not be broken" | mapped |
| 7 | "plan only a short section listing its files and its precondition (migration 216 live in production)" | Part (b) | mapped |
| 8 | "list in the plan which records become out of date and which PR corrects them" | Phase 4 table | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Migration, down, verify/216, shape test, live cases | asks 1 to 4 | asked |
| `dev-ledger-parity.test.sh` | "Check scripts/dev-ledger-parity.test.sh (it names 203)" | asked |
| Repair of verify/203 | ask 5 | asked |
| Two assertions over all verify files | — | inferred — justification: without them the defect that kept verify/203 from ever running can come back unseen (CTO ruling, item 2) |
| `rls-authz-fuzz.yml` floor and paths | — | inferred — justification: the floor is what makes a skipped live case red, and a change to only a verify file would not start the job |
| ADR-325 marker, LIA markers | "whether ADR-325 needs an appended amendment" | asked |
| CLO attestation and `later_review` pointers | "this migration PR needs its own CLO attestation" | asked |
| Rollback section | — | inferred — justification: the down must not run while the mirror reads 1, and that document is where a person looks before running one |
| Comments on #9471 and #9051 | — | inferred — justification: #9471 would otherwise turn on a job with a file that could never pass, and #9051 would merge a second set of files with the numbers 216 and up |
| Read of production after the release | — | inferred — justification: the CLO condition is about production, and the job that should show it is skipped |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `.github`, `knowledge-base`
- Planned files: 15 | Estimated changed lines: 750 (about 300 of them are the two copies of the function body)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Test Scenarios

See phase 3: four live cases, the shape test, and the two assertions over all verify files. The existing live cases for the
five refusals, the null workspace id and the admission stay green without an edit.

## Risks and Mitigations

- **A defect is found after the first push.** The file is frozen on DEV. Mitigation: the review comes before the push; after
  it, a new migration.
- **The automatic discard on DEV is refused.** If this pull request closes unmerged after another row was applied to DEV,
  `dev-ledger-reconcile.yml` answers `later-row` and 216 stays live on DEV. Mitigation: dispatch it, first as a dry run, then
  with `execute=true` and `allow_later_rows=true`.
- **A locked member table.** An unlisted call no longer waits for a lock on the member, personnel or notice table. This is
  the only difference from 203 that the review found, and it is in timing, not in the answer.
- **#9051 merges first.** Mitigation: the number is checked right before the first push and again before the merge.
- **A listed workspace pays one more primary-key lookup per session start.** Accepted: the list has a handful of rows.
- **The list changes during a call.** Both reads use one snapshot; the call answers for the state at its start, as today.
- **Precedent check:** the header (`SECURITY DEFINER`, `search_path = public, pg_temp`, check of `auth.uid()`), the
  `REVOKE`/`GRANT` pair and the down follow 203 and 214 without a difference.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or lacks the threshold fails `deepen-plan` Phase 4.6.
- `prosrc` starts with the line break after `$$`. The fragment in verify/216 must start with the same line break.
- `idx_scan` can be NULL for a table without an index; use `coalesce`.
- Case 2 needs a non-null notice version. With NULL the notice lookup is skipped by design and the control is red.
- A comment in 216 is as frozen as its code. Do not write a pull request state into it that can change.

## Acceptance Criteria

### Before merge

- [ ] AC1. Before the first push that carries them, the up and the down were reviewed and the live cases passed on a local
  stack on the exact bytes pushed. The pull request names both results and the `git hash-object` of the two files.
- [ ] AC2. 203's function plus the one edit of `216-body-edits.ts` equals 216's function byte for byte; the down holds
  203's function byte for byte.
- [ ] AC3. The live cases show 0 scans of `workspace_members`, `credential_broker_b1_personnel` and
  `credential_broker_b11_notices` for an unlisted workspace that has a member, and both controls above 0.
- [ ] AC4. verify/216 and verify/203 return only `bad = 0` on the live test database, with the columns `check_name` and `bad`.
- [ ] AC5. The existing admission cases pass without an edit.
- [ ] AC6. `rls-authz-fuzz` is green with the floor at 24, and `dev-ledger-parity.test.sh` is green with 216's down in the pin.
- [ ] AC7. `git diff --name-only origin/main...HEAD` holds nothing under `apps/web-platform/server/`, and none of
  `article-30-register.md`, `compliance-posture.md`, `breach-register.md`, `model.c4`, `ADR-309-*`.
- [ ] AC8. The CLO attestation has `head_read: <sha>`; `git diff --name-only <sha>..HEAD` lists only that file and the audits
  that got a pointer (later merges of main follow the exception written in it); and it confirms the marker in the LIA and
  that no text says condition (1) is met. `git grep -n 'migration 216'` finds the dated markers in ADR-325 and the LIA.
- [ ] AC9. The pull request text has `Ref #11637` and `Ref #13946` and no closing keyword.
- [ ] AC10. 216 is the only file with that number on `origin/main` plus this branch, checked right before the merge.

### After merge (done by the agent)

- [ ] AC11. The release with the merge commit has `migrate` green, and the output of the command in phase 5, step 2, is on PR
  #15032 and #13946: every verify row 0, `content_sha` and `md5(prosrc)` equal to the values from the file on `main`.
- [ ] AC12. The flag-on list on #13946 has the line of phase 5, step 3, with the command.
