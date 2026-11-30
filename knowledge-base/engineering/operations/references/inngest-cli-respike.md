# Inngest CLI re-spike: harness and evidence

The measurements behind `apps/web-platform/infra/inngest-cli.provenance.md`. One section per bump.

## Harness

Files: `knowledge-base/engineering/operations/references/inngest-cli-respike/`. Test keys only, no Doppler, no production
endpoint, and a container network with no route out.
The committed copy uses Postgres trust auth; the recorded runs used a throwaway password in the same places.

1. `get.sh` downloads both tags' tarballs and checks them against the recorded shas.
2. `npm install --ignore-scripts --no-save inngest@4.26.0 pg@8.16.3 ioredis@5.8.0`, in a scratch copy of that directory.
   No manifest is committed: the repository's sweeps read one as a shipped client.
3. `up.sh` starts two Postgres 16, one Redis 7 and a Node 22 box named `rspk12787-box`.
4. Each row runs as `docker exec rspk12787-box node /work/<file>.mjs <args>`; results append to `out/results.jsonl`.
5. `h8.py <pg|sqlite> <version> <repo> <out>` runs the retention script on the store `rows3.mjs` just wrote.

`rows2.mjs` (the https row) needs `work/key.pem` and `work/cert.pem`, a throwaway self-signed pair for `app.spike.test`.
`workflow.yml.txt` is the matrix that ran the last rows on GitHub runners; put it on a throwaway branch to repeat it.

## 2026-11-30: v1.45.1 to v1.53.0 (#12787)

Binaries: `1.45.1-9059f14a7` and `1.53.0-d7720d230`. SDK `inngest` 4.26.0, checkpointing off, streaming on.
Rows marked **local** ran on 2026-11-29 on a workstation. Rows marked **CI** ran on 2026-11-30 on `ubuntu-24.04`:
run 46408932127 (14 jobs) and run 46415109671 (cancel rows). A CI job's green means the row ran; the verdicts below come
from reading the results.

### Checksums

`sha256sum -c` on both tags, from the CI log:

```text
inngest_1.45.1_linux_amd64.tar.gz: OK
inngest_1.45.1_linux_arm64.tar.gz: OK
inngest_1.53.0_linux_amd64.tar.gz: OK
inngest_1.53.0_linux_arm64.tar.gz: OK
```

| Tarball | sha256 |
|---|---|
| `inngest_1.53.0_linux_amd64.tar.gz` | `9d65fd6968d077ac7350da6260bd7e866b01fe11a5b5493f86d0a28aa79ab0f8` |
| `inngest_1.53.0_linux_arm64.tar.gz` | `71107537849881dc460d526f0850c6fdc63505f4df71006e9c063cbccf97f4b6` |

### Halt rows

`<v>` is run once as `v1.45.1` and once as `v1.53.0`.

| Row | Command, per binary | v1.45.1 | v1.53.0 | Verdict |
|---|---|---|---|---|
| H1 flags, units, key, pause, TLS, pool, listeners (local) | `rows1.mjs <v>` plus source at tag | as recorded in the sidecar table | same; adds `--duckdb`, `--duckdb-reads` | not worse |
| H1 route-once, GraphQL shapes, REST, boot needles (local) | `rows1.mjs <v>` | A=4 B=0; shapes present; `/v1/functions` 404; 0 error lines | identical | not worse |
| H1 epoch bound (local) | `epoch.mjs <v>` | RFC3339 epoch accepted, numeric `0` rejected | identical | not worse |
| H1 Postgres swap, FLUSHALL (local) | `rows2.mjs <v>` | 28 retained keys; stale sleeper completed, crons fired; 0 keys after flush | identical (cron counts 2 and 1 in an unaligned window) | not worse |
| H2 lifecycle (local) | `rows1.mjs <v>` (cancel by `cancelRun`) | fail: `onFailure` 1, settle 0; timeout and cancel: settle 1, `onFailure` 0 | identical | not worse |
| H3 upgrade on shared state (local and CI) | `trans.mjs v1.45.1 v1.53.0 <sig>`, `trans2.mjs v1.45.1 v1.53.0 <sig>` | control `v1.45.1 v1.45.1` | each sleeper and reminder once, 1 cron per minute, SIGTERM and SIGKILL | not worse |
| H4 http to https on retained rows (local) | `rows2.mjs <v>` | row moves to the https URL; events and crons once | identical | not worse |
| H5 wiped Redis (local and CI) | `rows2.mjs <v>`, `rows4.mjs <v>` | ticks 1, 1, 1 per minute; checksum unchanged; 1 PUT | ticks 1, 1, 1; checksum unchanged; 2 PUTs | not worse |
| H6 app late, app down over a restart (local and CI) | `rows2.mjs <v>`, `rows4.mjs <v>` | registers 3.2 s after start; pinged 5.0 s after it returns | 3.2 s; 5.0 s. The named row also reads `unreachable` while down, then clears | not worse |
| H7 signed streaming (local) | `rows1.mjs <v>` | 1 begin, 1 end, COMPLETED, 0 unsigned | identical | not worse |
| H8 retention, Postgres (CI) | `rows3.mjs <v> pg`, then `h8.py pg <v>` | fresh: 0 deleted; aged: 7 of 9 runs, in-flight runs kept | fresh: 0; aged: 8 of 10, in-flight kept | not worse |
| H8 retention, SQLite (CI) | `rows3.mjs <v> sqlite`, then `h8.py sqlite <v>` | fresh: 0; aged: 7 of 8 runs; **0 of 114 spans** | same, **0 of 114 spans** | not worse; see findings |
| H9 rollback (local and CI) | `trans.mjs v1.53.0 v1.45.1 <sig>`, `trans2.mjs v1.53.0 v1.45.1 <sig>` | control `v1.45.1 v1.45.1` passes | v1.45.1 on v1.53.0 state: nothing lost, sleepers and reminders once | not worse |

`h8.py` sets `enable_seqscan = off` on the test database, because the script refuses a sequential scan and a small table
always gets one. It ages rows by 10 days by editing the timestamps.

`trans2.mjs` on CI. Columns: sleeps before and after, reminder, step begin and end, sleep after the step; each is a count per item.

| From | To | Signal | Before | After | Reminder | Step begin, end | After step | Cron per minute |
|---|---|---|---|---|---|---|---|---|
| v1.45.1 | v1.45.1 | SIGTERM | 1 | 1 | 1 | 1, 1 | 1 | 1 |
| v1.45.1 | v1.45.1 | SIGKILL | 1 | 1 | 1 | **2, 2** | 1 | 1 |
| v1.45.1 | v1.53.0 | SIGTERM | 1 | 1 | 1 | 1, 1 | 1 | 1 |
| v1.45.1 | v1.53.0 | SIGKILL | 1 | 1 | 1 | **2, 2** | 1 | 1 |
| v1.53.0 | v1.45.1 | SIGTERM | 1 | 1 | 1 | 1, 1 | 1 | 1 |
| v1.53.0 | v1.45.1 | SIGKILL | 1 | 1 | 1 | **2, 2** | 1 | 1 |
| v1.53.0 | v1.53.0 | SIGTERM | 1 | 1 | 1 | 1, 1 | 1 | 1 |
| v1.53.0 | v1.53.0 | SIGKILL | 1 | 1 | 1 | **2, 2** | 1 | 1 |

### Record-only rows

| Row | Command, per binary | v1.45.1 | v1.53.0 |
|---|---|---|---|
| R1 duplicate sleep wake-ups in H9 | `trans2.mjs v1.53.0 v1.45.1 <sig>` (cross-version) | none | none |
| R2 cron catch-up after 3 minutes down | `rows2.mjs <v>` | all 3 missed ticks run at boot | same |
| R3 batch with one invalid event | `rows1.mjs <v>` | 400; stops at the invalid event | 406 (empty name) or 400 (reserved); the valid rest are accepted, with a positional empty id |
| R4 cancel sent with its run (#5334) | `rows1.mjs <v>` | early cancel dropped | same |
| R5 `/v1` bearer auth | `rows1.mjs <v>` | raw and hashed 200; wrong and none 401 | same; `pkg/authn/signing_key_strategy.go` is identical |
| R6 native TLS flag | `rows1.mjs <v>` | none | none |
| R7 `inngest api` verbs | `rows1.mjs <v>` | no function pause | adds `pause-function(s)`, `resume-function(s)`, `create-cancellation` |
| R8 checkpointing arm | not run | not run | not run |
| ADR-251 `DELETE /v1/runs/<id>` (CI) | `rows3.mjs <v> pg` | 404, 61 tries in 60 s | same |
| ADR-251 cancelled payload (CI) | `rows3.mjs <v> pg` | `event`, `events`, `function_id`, `run_id`, numeric `ts`, no `error` | same |
| ADR-251 forged cancel, failure envelope (CI) | `rows3.mjs <v> pg` | 400; `id` equals the run id | same |

R3 has one caller in this repository, `cron-weekly-analytics.ts`, whose batch uses three literal valid names.

### Findings, present on both binaries

1. **A hard kill repeats the executing step.** The app finishes the first attempt and the server sends it again after the
   boot. `inngest-host-replace` destroys the host, so its window must have no step running.
2. **SQLite retention never deletes spans.** `spans.run_id` is text (a ULID) and `trace_runs.run_id` is a 16-byte blob, so
   the join matches nothing, and deleting the `trace_runs` anchor orphans the spans. The test fixture uses matching types.
   Postgres, which the dedicated host uses, is not affected.
3. **`DELETE /v1/runs/<id>` is 404** on a running run while `GET` on a completed run is 200. Cause not established.

### Surviving `1.45.1` lines

The sweep is `git grep -nE '(^|[^0-9.])v?1\.45\.1([^0-9]|$)'` over the paths in AC5 of the plan.

| Location | Class |
|---|---|
| `apps/web-platform/infra/inngest-cli.provenance.md` (previous pin, table header, rollback, dual-version rows) | rollback, history |
| this document and `inngest-cli-respike/` | history |
| `.github/workflows/rule-audit.yml` (release-span comment) | history |
| `apps/web-platform/infra/inngest-cli-staleness.test.sh` (release-span and phrasing comments) | history |
| `apps/web-platform/infra/cat-deploy-state.sh`, `apps/web-platform/infra/cat-deploy-state.test.sh` (version format examples) | fixture |
| `apps/web-platform/infra/inngest-bootstrap.sh`, `apps/web-platform/infra/inngest.test.sh` (pause verb absent on three versions) | history |
| `apps/web-platform/infra/inngest-enumerate-reminders.sh`, `apps/web-platform/infra/inngest-tls.tf` (measured on both versions) | history |
| `apps/web-platform/server/inngest/client.ts` (unverified on both) | history |
| `apps/web-platform/server/inngest/functions/agent-on-spawn-requested.ts`, `apps/web-platform/test/server/inngest/agent-on-spawn-lifecycle.test.ts` (measured on both) | history |
| `scripts/cutover-inngest.sh` (dual-version migration record) | history |
| `scripts/encryption-posture-ledger.json` (dated measurement) | history |
| `scripts/followthroughs/inngest-cli-apply-window-7463.sh` (retired; PR 2 deletes it) | history |
| `ADR-078`, `ADR-100`, `ADR-243`, `ADR-251`, `ADR-294` (dated findings and amendments) | history |
| `knowledge-base/engineering/operations/runbooks/inngest-server.md` (version format example; poll semantics on both) | fixture, history |
