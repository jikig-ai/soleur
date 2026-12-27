---
title: A restore must let the erasure function see every row it reaches, and a down takes its hottest locks last
date: 2026-12-09
category: database-issues
module: apps/web-platform/supabase (approval_request, migration-rollback runbook)
tags: [gdpr, erasure, rollback, restore, lock-timeout, migrations, guard, review]
issues: ["#11637", "#13798", "#13817"]
---

# Learning: a restore must let the erasure function see every row it reaches

## Problem

PR #13798 (credential-broker housekeeping, task 8.1 of #11637) added a full-revert runbook for
migrations 180/189/198/199 with a snapshot-and-restore procedure. Two fix rounds in a row
introduced the same defect class into the restore:

1. **Fix round 1 (P1).** The restore nulled the user ids of erased users on insert, then called
   `anonymise_approval_request(u)`. That function finds rows ONLY by `requested_by_user_id`,
   `decided_by` and `revoked_by`, so after the nulling it found nothing: the erased user's action
   text came back attributed to no one and out of every later erasure's reach.
2. **Fix round 2 (P2), inside the fix for (1).** The corrected restore inserted approval rows,
   called anonymise, then inserted inbox rows. The function also settles the inbox rows of the
   requests it expires and deletes a memberless personal workspace's inbox rows, so rows inserted
   after the call came back un-settled and un-deleted.

Separately, the 180 down (rewritten to two transactions per CTO ruling H14) still took
`DROP TABLE approval_request` (which locks `public.users` and `public.workspaces` through the FK
triggers) BEFORE the `inbox_item` CHECK swap. With any open `inbox_item` reader, tx1 then waited
its full 5 s `lock_timeout` while holding the `users` lock: a `SELECT` on `users` stalled 4645 ms
on postgres:17, against 329 ms with the order reversed (CTO ruling H14a).

## Solution

- Restore order: insert approval rows with ORIGINAL ids, then inbox rows, then call the erasure
  function for each user missing from `public.users`, all in one transaction. Re-apply 199 with
  180/189/198 so the restore runs the current (distinct-count) function.
- Down order: every statement that needs a lock on a less-hot table first; the statement that
  locks `users`/`workspaces` last, immediately before COMMIT. The tx1 guard refuses by NAME in
  `pg_proc` (not one `to_regprocedure` signature) and refuses on an inbox source the restored
  CHECK could never validate, so tx2's VALIDATE cannot fail after tx1 has committed.
- QA re-proved both on a local clone: under an open reader tx1 failed at 5.36 s with
  `canceling statement due to lock timeout`, rolled back intact; the re-run and an idempotent
  third run returned rc=0.

## Key Insight

**An erasure function is a reader of the rows a restore writes.** Before ordering a restore or
replay, list everything the erasure function selects BY (its key columns) and everything it
TOUCHES (dependent tables). The call goes after every row in both sets exists, and nothing it
keys on may be transformed first. The same reading applies to a down: list every lock each
statement takes, and order them so the hottest table's lock is acquired last.

A syntactic guard (Guard 1, the adapter-cast check) needed the same discipline in prose. "Any
cast inside a toApprovalRpcClient argument" was overstated twice: first by parenthesised,
`.call`, destructured and unicode-escaped forms, then by casting the adapter itself
(`const n = toApprovalRpcClient as any`). State the enforced set as enumerated forms, list the
known limits beside them, and pin each limit with a passing test.

## Session Errors

1. **Host semgrep-core segfaulted (-11) on every input; the scan gate refused.** Recovery: a
   session shim running `semgrep/semgrep:1.181.0` in docker. **Prevention:** tracked in #13794.
2. **`SEMGREP_SEND_METRICS=off` made `--config=auto` fail.** Recovery: dropped the variable.
   **Prevention:** `--config=auto` needs metrics enabled; use explicit configs to avoid them.
3. **`gh issue create` blocked four times by the issue-body hook** (body written in the same
   command, scratchpad path unreadable to the hook, relative path, no user-visible consequence).
   Recovery: body file in the run dir, absolute path, `Mandated-By:` line. **Prevention:** write
   the body in its own step under `.soleur/runs/<run>/` and pass the absolute path.
4. **`git stash list` attempted in a worktree; the hook blocked it.** **Prevention:** already
   hook-enforced (`hr-never-git-stash-in-worktrees`); never include any `git stash` form.
5. **`npx markdownlint` reported 23 errors that the repo's config does not raise.**
   **Prevention:** lint with `bash scripts/markdown-lint.sh <files>` (the pinned config).
6. **Fix round 1 nulled ids before re-running erasure (P1).** **Prevention:** the Key Insight
   above; routed to the data-migration-expert agent.
7. **The fix for (6) called erasure before inserting the inbox rows (P2).** **Prevention:** as
   (6); a fix to an ordering defect gets a re-read of the whole sequence, not the edited step.
8. **180 down requested an `inbox_item` lock while holding the `users` lock.** **Prevention:**
   routed to the data-integrity-guardian agent (hottest lock last).
9. **Guard 1's header overstated what it enforces, twice.** **Prevention:** enumerate forms and
   pin the known limits as passing tests.
10. **Two fix agents ran the mutation battery in one worktree; one's sandbox dir was deleted
    mid-run, aborting the other's controls three times.** **Prevention:** brief at most one agent
    per worktree to run `approval-guard1-mutation.test.sh`; the lead runs it after both finish.
11. **vitest timeouts in `decide-boundary.test.ts` at load average ~41.** One-off; it passes
    58/58 alone. **Prevention:** re-run a timed-out file alone before attributing it to the diff.
12. **QA ran downs on the local clone as `postgres`: `permission denied for schema public`.**
    **Prevention:** run hand downs on a local clone as the object owner
    (`docker exec -i supabase_db_web-platform psql -X -U supabase_admin -d <clone> < file`).
13. **The QA verify tally misread `name|bad` rows as all nonzero.** **Prevention:** split on `|`
    and test the bad column; verify files emit one `check_name|bad_count` row per check.

## Tags

category: database-issues
module: apps/web-platform/supabase
