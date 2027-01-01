# Tenant-integration measurements (#14845)

All on the shared dev project. Every write was inside a transaction that was rolled back. One leftover test user per call.

## Task 1.1: cold and warm time of the two erasure calls, before 217 (2027-01-01T14:58Z, no tenant-integration run active)

| Call | First call | Same call again | Buffers, first call |
|---|---|---|---|
| `anonymise_agent_engine_data` | 6,676 ms | 567 ms | hit 606,640, read 16 |
| `anonymise_organization_membership` | 1,911 ms | 322 ms | hit 44,614, read 975 |

The API limit is 8 s. The plan assumed the first call is slow because the cache is cold. For the first function that is wrong:
almost every page was already in memory (16 pages read), and it still took 6.7 s. Why the first call is about ten times slower
than the second was not found. It does not matter for the fix, which removes the work: the call no longer visits the table.

## Task 1.2: `pg_stat_statements` baseline (2027-01-01T14:55Z)

| Call | Calls | Total ms | Mean ms | Max ms |
|---|---|---|---|---|
| `anonymise_organization_membership` (queryid 5888133957980409461) | 290,093 | 42,398,410 | 146.2 | 7,950 |
| `anonymise_agent_engine_data` (queryid -333341097030746531) | 240,966 | 121,821,054 | 505.6 | 7,997 |

## Rehearsal of 217 in one rolled-back transaction (2027-01-01, about 15:05Z)

| Step | Result |
|---|---|
| Build `organizations_owner_user_id_idx` | 392 ms |
| Build `workspaces_organization_id_idx` | 579 ms (both: 1.0 s, limit in the plan 5 s) |
| `verify/217`, three rows | `bad = 0` on each |
| Lookup plans | Index Scan on each new index |
| `anonymise_agent_engine_data`, first call | 3.8 ms, 301 buffers |
| `anonymise_organization_membership`, first call | 7.9 ms, 440 buffers |

## After 217 (applied to dev by run 53156797606, 2027-01-01, step 15:16:12Z to 15:18:38Z)

`verify/217` on dev at 15:33Z: `bad = 0` on all three rows. Both lookups use the new indexes (`EXPLAIN` on the inner lookups).
`pg_stat_statements` from the baseline to 15:39Z:

| Call | New calls | Mean before | Mean of the new calls | One call, rolled back, 15:39Z |
|---|---|---|---|---|
| `anonymise_agent_engine_data` | 285 | 505.6 ms | 0.7 ms | 12.5 ms |
| `anonymise_organization_membership` | 288 | 146.2 ms | 1.9 ms | 19.1 ms |

## Executed tenant-integration jobs on this branch (AC3)

Times are measured in the test process, so they include the network.

| # | Run | Result | 57014 / 40P01 / replay / hook timeout | Slowest erasure call | Whole teardown, median / max | Clean under AC3 |
|---|---|---|---|---|---|---|
| 1 | 53156797606 | green | none | 1,147 ms, `anonymise_template_authorizations` (next: p95 354 ms) | 3.5 s / 4.4 s, 67 teardowns | No: one call above 1 s |

Job 1: the slow call is an indexed update of one user's rows, in the `workspace-members` suite. No cause was found; the plan's bar is not changed for it.
