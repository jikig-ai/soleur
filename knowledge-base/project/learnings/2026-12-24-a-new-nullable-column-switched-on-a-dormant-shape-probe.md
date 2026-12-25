---
title: A new nullable column switched on a dormant shape probe and stopped every new chat
date: 2026-12-24
category: logic-errors
tags: [migration, rpc, shape-probe, test-mocks, engine-binding, observability]
module: apps/web-platform/server
problem_type: logic_error
severity: critical
synced_to: [data-integrity-guardian]
---

# Learning: A new nullable column switched on a dormant shape probe and stopped every new chat

PR #14654 fixes the outage that started with release 0.478.0: every new hosted chat failed on its first message.

## Problem

`bind_agent_engine_run` returns the `agent_engine_runs` row. Two callers accepted two shapes:

```ts
"binding" in result ? result.binding : result
```

The first shape, `{ binding: { engineId } }`, is what our own reader (`normalizeRun`) builds. The database function never
returned it, so the branch was dormant. Migration 210 (#14403) then added a nullable `binding` column to the table. From
that release the key was always there and its value was `null` for a Claude run, so the engine check refused everything.

CI stayed green. Three test files faked the first shape, and a fourth returned a row without the new column.

## Solution

Both callers pass the row itself, and the check reads `engine_id`. The mocks return the real row with `binding: null`.
With the old line back, 12 tests in four files fail.

## Key Insight

- **`"key" in row` asks a question about the table's columns, not about the value.** `ADD COLUMN` changes the answer for
  every row at once, also when the column is nullable and nothing writes it. An additive migration is only additive for
  readers that do not probe for keys.
- **Before adding a column, search the code for its name as a key** (`"binding" in`, `.binding ??`) in every consumer of
  the table and of each function that returns its row.
- **A mock for a database function copies the row the function returns, all columns included.** A mock of a shape the
  database never returns tests the branch that production never takes.
- A migration's review has to read callers it does not change. #14403 did not touch either of these two files.

## Session Errors

1. **The mocks faked a reply the database never returns.** Recovery: the real row in six test files.
   **Prevention:** the bullet added to `data-integrity-guardian`; a test that ties the mocks to the real function is a
   follow-up.
2. **The failure report added in review sent a raw workspace id.** For a solo workspace that is the owner's user id, and
   the scrubbers go by key name. Recovery: `workspaceIdHash: hashUserId(workspaceId)`. **Prevention:** hash a workspace id
   in every new report; two review seats caught it.
3. **The first refusal test accepted any error.** It also passed when the harness itself failed. Recovery: it now checks
   for `engine_dispatch_required`. **Prevention:** a refusal test names the refusal's code, never just "an error".
4. **The type check hit its limit twice (280 s and 590 s) on a loaded machine.** Recovery: rerun with 1800 s, rc 0.
   **Prevention:** a type check cut off by its limit is not a pass; look at the load before choosing the limit.
5. **Filing an issue was refused twice by the size rule.** Recovery: fixed in the PR. **Prevention:** a fix under 100 lines
   and four files goes straight into a PR.

## Tags

category: logic-errors
module: apps/web-platform/server
