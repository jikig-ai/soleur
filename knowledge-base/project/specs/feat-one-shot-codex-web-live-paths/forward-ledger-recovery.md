# Forward ledger recovery for #14440

This is an offline candidate for draft #9051. It is outside the numbered
migration stream. The owner's scope approval covers isolated tests. No shared
read, writer window, rehearsal, commit or tenant run is approved.

## Provenance and dependency order

The [October capture](recovery-capture-2026-10-27.md) records ten Git blobs.
The renderer pins each complete source name, destination and blob and checks
the originals in `ec74297ba7a13b7e26e944be8e1c9d5e27a356ee` against HEAD.
The receipt records these triples plus each original application timestamp.
The capture's old destination numbers are obsolete. Its one-use permission
is exhausted. A matching source file cannot prove effective grants or data.

Main owns 217 through #15127. The 2027-01-02 approval covers only that
migration and the revised 198 rollback, unchanged from main. Recovery
requires the exact 217 forward entry before moving any historical name.
The renderer checks both complete Git migration directories, including
rollback files, before building the forward inventory. Recheck main before
each operation. Any migration change requires renewed source admission.
Keep the two-place shift below to avoid reusing the protected 219 auth-mode
filename for a different body.

| Legacy | Destination | Required effect in the historical installation |
|---|---|---|
| 143 | 219 | Run schema from 138, attempts, checkpoints, RLS and UUID event cascade |
| 144 | 220 | Generation columns and replacement engine and checkpoint signatures |
| 145 | 221 | Accepted time, workspace mode backfill, rebind index and generation checks |
| 146 | 222 | Terminal lifecycle event handling |
| 147 | 223 | Supersedes 146 with state synchronization |
| 148 | 224 | Supersedes 147 with run-first event and transition locking |
| 149 | 225 | Acknowledgment RLS, member index, three purge triggers and RPCs |
| 150 | 226 | Owner-scoped RPCs after historical cleanup |
| 151 | 227 | Event attempt index supporting deletion |
| 152 | 228 | Erasure and checkpoint locking in workspace and run order |

Do not replay these bodies, including 150's DELETE. Never use rollback
reconciliation. The 143 down would remove the key used by 210, 144 has no
down and 145 is protected. Preserve the unrelated 051 down marker if present.
Unknown or independently owned rows, including any old 164, stop the transaction
for classification. A hashless historical main entry before 138 remains
unproven and requires independent review. The synthetic ledger models main's
filenames and hashes. Its database installs only the relevant dependency
subset, with stubbed auth and cron. This does not establish full hosted parity.

## Writer exclusion and receipt validity

[ADR-360](../../../engineering/architecture/decisions/ADR-360-bounded-holder-evidence-worker.md)
remains a no-go. The offline test reproduces two independent failures of
session-based clearance. A prepared writer retains a granted lock without a
backend PID. A connected writer can commit and start another transaction
after a second connection is denied by `NOLOGIN`. A login denial, an empty
session list or an empty prepared-transaction list cannot establish a stop.

All four recovery modes require `max_prepared_transactions=0`. There is no
approved cleanup path for any other value. The receipt binds server start
time, database identity, owner and access controls, session and effective
roles, role capabilities, connection limits and expiry. Independently verify
the authenticated principal and connection path. A pooler can reuse a
database identity and privileged sessions can change session authorization.
A restart or changed binding invalidates the
receipt. Before a write, stop and repeat independent qualification if that
happens. After a possible write, retain exclusion and investigate the actual
state under separate approval. Never mint a replacement preimage to retry.
Matching metadata cannot prove credential revocation or exclude live writers.

The [October writer proposal](writer-window-preparation-2026-10-27.md) is
historical. At main `af00a58d76`, five workflow files reference the scheduled
dev token. Tenant integration, scheduled integration suites and reconciliation
can write. Reconciliation also runs when a same-repository PR closes unmerged.
Keep the PR open. Scheduled migration drift reads the ledger and function
definitions. The realtime probe subscribes with the anonymous key. Account
for both jobs' credential access even though their probes are readers. Repeat
the inventory at every ref and include direct clients, pooled sessions,
service credentials, persistent workers and administrative access. Approval
to pause workflows would cover only one part of that inventory.

The ordinary `run-migrations.sh` can insert ledger rows without taking the
suite mutex. Direct reconciliation and standalone repair SQL such as
`revert-dev-routine-runs-drift.sql` can delete rows. The down scripts for
102, 122 and 135 also delete ledger rows. Replaying 174 or rolling back
178 can restore API access to the ledger. Include rollback callers and
credentials when checking for writers. An acquisition exit of zero from
`scripts/dev-suite-mutex.sh` includes the case where a suite proceeds
without the lock.

All four modes enforce the ledger checks from
[migration 178's verifier](../../../../apps/web-platform/supabase/verify/178_api_data_grants_narrowing.sql).
Any effective table or column privilege for `anon`, `authenticated` or
`service_role` stops recovery, including inherited and public grants.
Check other roles, paths available via `SET ROLE`, privileged functions
and external writers independently. A clean API privilege check alone
cannot establish exclusion.

Rehearsal and apply acquire `EXCLUSIVE NOWAIT` on the ledger and eight
affected tables. Recovery refuses to proceed if a locking reader already
holds a row share lock on any of them. A later locking reader or writer
can queue and proceed when recovery ends. In the isolated test a third
connection observed a queued writer and immediately acquired the ordinary
read lock on all nine tables. After commit the writer changed the 051
timestamp and verification rejected the receipt.
Prevent new connections and drain existing transactions,
queued requests and reusable sessions before rehearsal. Keep those controls
through verification. A successful transaction cannot establish exclusion.

## Ordering and authorization

1. Re-fetch main and the PR, verify draft, exact heads, current migration
   inventory, workflow and direct-writer census. Independently validate the
   target against distinct dev and production project references, CA, cluster
   identity, database and role. Require an isolated credential boundary,
   verified TLS and a reviewed, read-only catalog capture. Never reuse the
   October command. Verify historical effective schema against independent
   replays, including policies, column grants, role inheritance, RPC owner,
   definitions and ACLs, constraints, indexes, triggers and projection data.
   Contain the legacy two-argument acknowledgment grant under separate
   authority. The receipt inspection below requires that containment already.
2. ADR-360 bars a writer window. Before any write, establish independent
   holder and stop evidence. Prevent new starts and drain tenant integration,
   scheduled integration suites, the reconciliation workflow and direct
   clients under approved controls with restoration defined. Reconfirm target
   and full evidence under exclusion. The suite mutex alone fails open in
   other clients. This transaction refuses contention and locks the ledger and
   affected tables. Require direct writer exclusion through post-checks.
3. Independently approve and retain the complete private inspection receipt in
   immutable storage before rehearsal. Verify its digest, exact ten tuples,
   cluster, source/base, preimage and predicted full postimage. Rehearsal
   takes locks and performs the update then rolls back. Check unchanged
   preimage afterward. Request distinct approval for commit on identical
   reviewed inputs, including exact rendered SQL hashes. Never pipe output
   from inspection directly into rehearsal or commit.
4. After commit, run the read-only `verify` operation under the same exclusion
   before any subsequent migration. It requires the destination inventory,
   reconstructs the source tuples in memory and checks both full digests,
   the catalog, grants, target and source against the escrowed receipt.
   Compare the returned JSON with the original. On uncertainty, keep writers
   stopped and measure before any retry. Repeated execution refuses. Never
   reverse the mapping, delete rows or invent hashes. Investigate discrepancies
   under a fresh decision. Restore approved controls and account for each
   writer before releasing the window.
5. The base parity guard runs before the runner and would otherwise reject all
   ten historical names. After recovery it must see ten matches. The ordinary
   runner scans pending files in order, even below the highest filename.
   In a separately authorized window run it starting with 218 to separate the
   UUID and text keys, skip 219–228 and apply 229–234 normally. Keep dispatch,
   resend and authenticated use held. Do not rely on a high-water verification
   until 218 lands. Require both 218 verification rows zero, existing event
   links and projection replay intact, all other migration verifiers, no
   protected-grant regression, green exact-head tenant integration and green
   main drift evidence. Preserve separate approval for merge.

## Command preparation

These commands render SQL only. Run from a clean, reviewed PR checkout.
Store output outside the checkout in a fresh private directory. Refuse a
changed source, base, template or command. The digest is a binding, never
authorization. `RECEIPT_SHA256` is the independently verified digest field
from the immutable preimage. Missing evidence blocks all later renders.

```bash
umask 077
set -euo pipefail
set -C
out=$(mktemp -d)
tool=apps/web-platform/scripts/spike/codex_ledger.py
python3 -I "$tool" inspect > "$out/inspect.sql"
python3 -I "$tool" rehearse --receipt "${RECEIPT_SHA256:?}" > "$out/rehearse.sql"
python3 -I "$tool" apply --receipt "${RECEIPT_SHA256:?}" > "$out/apply.sql"
python3 -I "$tool" verify --receipt "${RECEIPT_SHA256:?}" > "$out/verify.sql"
sha256sum "$out"/*.sql
```

The proposed client invocations below are separate approval units. Each
requires the reviewed SQL file and an isolated runner with an independently
bound, private libpq service definition, certificate verification, immutable
input paths and private output. Never use caller-supplied ambient connection
settings. Require bounded connection time and private error capture. The
client must exit successfully through the final transaction command. A row
printed before COMMIT is not evidence of commit. A missing privilege such
as reading the cluster identifier stops the run. Do not grant additional
privileges to make inspection succeed.

```bash
psql -XAtqw -v ON_ERROR_STOP=1 -d 'service=soleur_verified_dev sslmode=verify-full connect_timeout=5' -f "$out/inspect.sql"
psql -XAtqw -v ON_ERROR_STOP=1 -d 'service=soleur_verified_dev sslmode=verify-full connect_timeout=5' -f "$out/rehearse.sql"
psql -XAtqw -v ON_ERROR_STOP=1 -d 'service=soleur_verified_dev sslmode=verify-full connect_timeout=5' -f "$out/apply.sql"
psql -XAtqw -v ON_ERROR_STOP=1 -d 'service=soleur_verified_dev sslmode=verify-full connect_timeout=5' -f "$out/verify.sql"
```

The service name is a proposed binding. The runner, actual target, immutable
receipt destination and exact approved command bytes remain unqualified.
These examples cannot authorize or establish a live connection. No holder
collection command is included. Only the disposable fixtures may run now.

```bash
python3 -B apps/web-platform/scripts/spike/codex_ledger_test.py
bash apps/web-platform/scripts/spike/agent-engine-attempt-scope.sh
bash apps/web-platform/scripts/dev-ledger-parity.test.sh
```
