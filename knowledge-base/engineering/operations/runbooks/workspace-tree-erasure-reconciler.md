# Runbook: workspace-tree erasure reconciler (#13364)

Account deletion erases the deleted user's workspace tree, its move-aside siblings and the agent
session transcripts on the host that handles the request. Every other web host learns of the
deletion from the ledger of migrations 195 and 196, and its reconciler reaps the same artefacts
there. Design and rulings: ADR-338. Legal record: Art. 30 register PA-39.

Every step below runs from an agent shell. None needs SSH.

## Quick reference

| Concern | Procedure |
|---|---|
| Is every host's reconciler ticking? | [Status probe](#status-probe) |
| Stop all reaping now | [Emergency stop](#emergency-stop) |
| An `art17-workspace-tree-erasure-incomplete` email | [Sentry kinds](#sentry-kinds) |
| Rolling the migrations back | [Rollback](#rollback) |

## Status probe

```bash
doppler run -p soleur -c prd_terraform -- bash apps/web-platform/scripts/workspace-tree-erasure-status.sh --since 15m
# Then prove both hosts run the merged build:
doppler run -p soleur -c prd_terraform -- bash apps/web-platform/scripts/workspace-tree-erasure-status.sh --since 15m --build <sha>
```

The verdict comes from each expected host's latest tick line. By default the expected hosts are
`web-1 web-2`; `WORKSPACE_TREE_ERASURE_HOSTS` overrides that list.

| Verdict | Exit | Meaning | Next action |
|---|---|---|---|
| `RECONCILER_OK open= failed= oldest_open_age_s=` | 0 | every host is `root=ok paused=0` with no `reasons=` | none |
| `RECONCILER_STALE missing=` | 1 | a host wrote no line in the window (or none on `--build`) | check that host's deploy in `web-platform-release.yml`; a host that cannot reach Better Stack also shows here |
| `RECONCILER_PAUSED hosts=` | 3 | the emergency stop is on | [Emergency stop](#emergency-stop); while paused, DPD 10.3(k) is not true, so record the time spent paused |
| `RECONCILER_ROOT_UNVERIFIED hosts= reasons=` | 4 | the host cannot prove its workspace root is the real volume | read `reasons=`: `workspaces_root_empty_unmapped` means the root has no workspace dir and its mountinfo source is neither `/dev/mapper/workspaces` nor a `/dev/dm-N` whose dm name is `workspaces`. Nothing finalizes fleet-wide until this clears |
| `RECONCILER_DEGRADED hosts= reasons=` | 5 | a tick hit a per-row or whole-tick failure | the matching `tick-failed` Sentry event carries the RPC name and SQLSTATE |

Exit 2 is a usage error. Exit 6 means the query failed, which is not a verdict.

## Emergency stop

The pause flag is `workspace-tree-erasure-reconciler-paused`. The reconciler reads it without a user
identity, so it resolves to the environment value, which is the same path as `new-sessions-paused`.
It must exist in Flagsmith before it can be flipped. Creating it is a one-time typed-`yes` operator
step (ADR-249):

```bash
bash plugins/soleur/skills/flag-create/scripts/create.sh workspace-tree-erasure-reconciler-paused --flagsmith-only
```

To stop and to resume:

```bash
bash plugins/soleur/skills/flag-set-role/scripts/flip.sh workspace-tree-erasure-reconciler-paused prd on
bash plugins/soleur/skills/flag-set-role/scripts/flip.sh workspace-tree-erasure-reconciler-paused prd off
```

Verify with the status probe. Both hosts read `RECONCILER_PAUSED` within one 5-minute tick, plus up
to 30 s of flag cache. `soleur:flag-list` shows the Flagsmith and Doppler state.

## Sentry kinds

Every event uses `op=workspace-tree-erasure` and carries a `kind` tag. Filter on both. Events carry
at most an 8-hex peppered prefix of the workspace id, never the id itself.

| kind | Meaning |
|---|---|
| `escalation-20d`, `escalation-28d` | an owner-gone request is still open after 20 or 28 days (the Art. 12(3) clock) |
| `tick-failed` | a whole-tick or per-row failure; the `reason` tag is one of `rpc_error`, `service_unavailable`, `reap_failed`, `mark_done_failed`, `proof_error`, and `extra.cause` holds the RPC name and SQLSTATE |
| `root-unverified` | see `RECONCILER_ROOT_UNVERIFIED` above (hourly per reason) |
| `roster-empty`, `roster-mismatch` | `SOLEUR_HOST_ROSTER` is invalid, or a done row from the last 24 h names a host outside it; finalize finalizes nothing |
| `identity-unverified` | the host could not prove which roster key it is |
| `ledger-write-failed`, `membership-read-failed` | account deletion refused before deleting anything; the user is told to retry |
| `request-stale-owner` | a request row's owner still exists after 24 h (an aborted deletion) |
| `table-absent` | the migrations are not applied on this database |
| `pepper-unset` | the HMAC pepper is missing, so id prefixes cannot be correlated |

A deletion whose workspace still has other members is an expected outcome (CLO ruling,
2026-12-02). It writes one Better Stack info line with `kind=retained-members-remain` and no Sentry
event.

## Rollback

Revert the code first and confirm the old build is serving. Do not run either down migration while
the new code serves: with the tables gone, every account deletion fails closed. `196_*.down.sql`
refuses while any retained row exists. `195_*.down.sql` refuses while any request is open, while
the monthly counter holds rows (that counter is the only Art. 12(3) timeliness evidence), and while
196 is applied. Leaving the schema in place is the default, because it is inert under the old code.
