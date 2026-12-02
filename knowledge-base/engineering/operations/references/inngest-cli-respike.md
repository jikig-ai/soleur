# Inngest CLI re-spike: harness and evidence

The measurements behind `apps/web-platform/infra/inngest-cli.provenance.md`. One section per bump.

## Harness

Files: `knowledge-base/engineering/operations/references/inngest-cli-respike/`. Test keys only, no Doppler, no production
endpoint, and a container network with no route out.
The committed copy uses Postgres trust auth; the recorded runs used a throwaway password in the same places.

Copy the directory outside the repository first (`bash` each script; none is executable). `psql`, Docker and Python 3
are needed. Every version-specific value is listed under "For the next bump".

1. `get.sh` downloads both tags' tarballs and checks them against the recorded shas.
2. `npm init -y && npm install --ignore-scripts --no-save inngest@4.26.0 pg@8.16.3 ioredis@5.8.0`.
   No manifest is committed: the repository's sweeps read one as a shipped client. Transitive versions float.
3. `up.sh` starts two Postgres 16, one Redis 7 and a Node 22 box named `rspk12787-box`; `down.sh` removes them.
4. Each row runs as `docker exec rspk12787-box node /work/<file>.mjs <args>`; results append to `out/results.jsonl`.
   `rows2.mjs` sleeps for 11 minutes and `rows5.mjs` for 10, so run them in the background.
5. `sudo chown -R "$(id -u)" out`, then `h8.py <pg|sqlite> <version> <repo> <out>` runs the retention script on the store
   `rows3.mjs` just wrote.

The https row in `rows2.mjs` needs a throwaway pair for `app.spike.test`:
`openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=app.spike.test -addext subjectAltName=DNS:app.spike.test -addext basicConstraints=critical,CA:TRUE -keyout work/key.pem -out work/cert.pem`.
`workflow.yml.txt` runs every CI row: copy it to `.github/workflows/spike-inngest-respike.yml` on a branch named `spike-inngest-respike-12787`,
push, and delete the branch when the jobs end.

The source rows need both tags checked out: `git clone --depth 1 -b <tag> https://github.com/inngest/inngest src/<tag>`,
then `diff -r src/<old>/pkg/db/postgres/migrations src/<new>/pkg/db/postgres/migrations`, and `grep -rn` in each for the
needles in the `multiSearchAny` list that starts `'invalid status code: 524'` in `betterstack-logs-alerts.tf`.

**For the next bump**, change: the two version blocks and the `for v` loop in `get.sh`, the matrix in `workflow.yml.txt`,
the SDK pin (step 2 and the workflow), the branch name, the `<v>` arguments below, and the old-version sweep. Unchanged, every step succeeds against the old pair.

## 2026-11-30: v1.45.1 to v1.53.0 (#12787)

Binaries: `1.45.1-9059f14a7` and `1.53.0-d7720d230`. SDK `inngest` 4.26.0, checkpointing off, streaming on.
Rows marked **local** ran on 2026-11-29 on a workstation. Rows marked **CI** ran on 2026-11-30 on `ubuntu-24.04`:
run 46408932127 (14 jobs), run 46415109671 (cancel rows) and run 46424321553 (30 jobs, every CI row: constraints, long outages, production launch, retention after the SQLite fix). A CI job's green means the row ran; the verdicts below come
from reading the results. The harness changed after that run
without touching a recorded number: `app.mjs` uses `randomUUID`, `h8.py` checks the exact span count and
uses a fresh marker, and `down.sh` removes volumes. The local rows ran on an earlier `app.mjs`, without the concurrency and throttle functions.

### Checksums

`sha256sum -c` on both tags, from the CI log:

```text
inngest_1.45.1_linux_amd64.tar.gz: OK
inngest_1.45.1_linux_arm64.tar.gz: OK
inngest_1.53.0_linux_amd64.tar.gz: OK
inngest_1.53.0_linux_arm64.tar.gz: OK
```

The shas are the ones under `## Current pin` and `## Previous known-good pin` in the sidecar.

### Halt rows

`<v>` is run once as `v1.45.1` and once as `v1.53.0`.

| Row | Command, per binary | v1.45.1 | v1.53.0 | Verdict |
|---|---|---|---|---|
| H1 flags, units, key, pause, TLS, pool, listeners (local) | `rows1.mjs <v>`; `inngest start --help` at both; at both tags `grep -rn 'time.Minute' pkg/devserver/devserver.go`, `diff -r pkg/db/postgres/migrations`, and `grep -rn` for each alert literal | MINUTES; migrations identical; literals present; prefixed key and `open-conns 1` rejected; no TLS flag | same; help adds `--duckdb`, `--duckdb-reads` | not worse |
| H1 route-once, GraphQL shapes, REST, boot needles (local) | `rows1.mjs <v>` | A=4 B=0; shapes present; `/v1/functions` 404; 0 error lines | identical | not worse |
| H1 epoch bound (CI) | `epoch.mjs <v>` | 18 forms: RFC3339 epoch accepted; numeric `0` `time should be RFC3339Nano formatted string` | identical | not worse |
| H1 launch shape, listeners (CI) | `rows5.mjs <v>` | keys by environment, host `0.0.0.0`: new binds 50052, 50053, 8288, 8289; 34 functions | identical | not worse |
| H1 Postgres swap, FLUSHALL (local) | `rows2.mjs <v>` | 28 retained keys; stale sleeper completed, crons fired; 0 keys after flush | identical (cron counts 2 and 1 in an unaligned window; `idemKeys` 8 and 6) | not worse |
| H2 lifecycle (local) | `rows1.mjs <v>`; `rows5.mjs <v>` times a cancel (CI) | fail: `onFailure` 1, settle 0; timeout and cancel: settle 1, `onFailure` 0. The cancel settled before its GraphQL reply, about 18 s before the finish timeout | identical | not worse |
| H3 upgrade on shared state (local and CI) | `trans2.mjs v1.45.1 v1.53.0 <sig>`, `trans3.mjs v1.45.1,v1.53.0 <sig>` (the local rows used a since-removed `trans.mjs`) | control `v1.45.1 v1.45.1` | each sleeper and reminder once, 1 cron per minute (`trans2`; see below for `trans3`), SIGTERM and SIGKILL | not worse |
| H4 http to https on retained rows (local) | `rows2.mjs <v>` | row moves to the https URL; events and crons once | identical | not worse |
| H5 wiped Redis (local and CI) | `rows2.mjs <v>`, `rows4.mjs <v>` | ticks 1, 1, 1 per minute; checksum unchanged; 1 PUT; 20 crons all tick in each of 3 minutes (`rows5.mjs`) | same ticks; checksum unchanged; 2 PUTs; same 20 crons | not worse |
| H6 app late, app down over a restart (local and CI) | `rows2.mjs <v>`, `rows4.mjs <v>` | registers 3.2 s after start; pinged 5.0 s after it returns | 3.2 s; 5.0 s (poll 5 s here, 60 s in production). The named row also reads `unreachable` while down, then clears | not worse |
| H7 signed streaming (local) | `rows1.mjs <v>` | 1 begin, 1 end, COMPLETED, 0 unsigned. Headers leave at 0 ms with streaming on, at 8 s with it off (`rows5.mjs`, CI) | identical | not worse |
| H8 retention, Postgres (CI) | `rows3.mjs <v> pg`, then `h8.py pg <v> <repo> <out>` | fresh: 0 deleted; aged: 11 of 12 runs, 160 of 175 spans; the in-flight run keeps its 15 spans | fresh: 0; aged: 10 of 11 runs, 145 of 160 spans; in-flight keeps 15 | not worse |
| H8 retention, SQLite (CI) | `rows3.mjs <v> sqlite`, then `h8.py sqlite <v> <repo> <out>` | before the fix: 7 of 8 runs, **0 of 114 spans**; after: 8 of 9 runs, 114 of 129 spans | before: **0 of 114**; after: 7 of 8 runs, 99 of 114 spans; in-flight keeps 15 on both | not worse; fixed here |
| H10 queue constraints (CI) | `rows5.mjs <v>`, `trans3.mjs` | 20 runs behind one account slot: 13.6 s, overlap 1, 650 EVALSHA | 13.7 s, overlap 1, 650 EVALSHA | not worse |
| H11 resources (CI) | `rows5.mjs <v>` | harness load: peak RSS 130 MiB, 2 Postgres backends, Redis 3 MiB | 136 MiB, 2, 3 MiB | not worse |
| H9 rollback (local and CI) | `trans2.mjs v1.53.0 v1.45.1 <sig>`, `trans3.mjs v1.53.0,v1.45.1 <sig>`, `trans3.mjs v1.45.1,v1.53.0,v1.45.1 <sig>` | control `v1.45.1 v1.45.1` passes | v1.45.1 on v1.53.0 state: nothing lost, sleepers and reminders once | not worse |

`h8.py` sets `enable_seqscan = off` on the test database, because the script refuses a sequential scan and a small table
always gets one. It ages Postgres rows and SQLite runs by 10 days; SQLite finishes and events are set to 2026-01-01.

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

`trans3.mjs` on CI, 75 s down at each cut, a limit-1 step running at the cut. Every sleeper, reminder and queued step
completed in all 12 runs, and no two steps overlapped on the account-wide limit. The steps are 8 s long and end during the outage.
In `trans2` a 6 s step outlived the restart and did not overlap its re-run: the re-send came about 32 s after the first
start. A longer step under a concurrency limit was not measured. Post-boot catch-up ticks can put two
cron runs in one minute (5 of the 12 runs, both versions).

| Path | Signal | Sleepers, reminders | Queued steps | Begin count of the running step | Max overlap |
|---|---|---|---|---|---|
| v1.45.1 → v1.45.1 | SIGTERM / SIGKILL | 6 of 6, 1 of 1 | 5 of 5 | 1 / **2** | 1 |
| v1.45.1 → v1.53.0 | SIGTERM / SIGKILL | 6 of 6, 1 of 1 | 5 of 5 | 1 / **2** | 1 |
| v1.53.0 → v1.45.1 | SIGTERM / SIGKILL | 6 of 6, 1 of 1 | 5 of 5 | 1 / **2** | 1 |
| v1.53.0 → v1.53.0 | SIGTERM / SIGKILL | 6 of 6, 1 of 1 | 5 of 5 | 1 / **2** | 1 |
| v1.45.1 → v1.45.1 → v1.45.1 | SIGTERM / SIGKILL | 12 of 12, 2 of 2 | 10 of 10 | 1 / **2** at each cut | 1 |
| v1.45.1 → v1.53.0 → v1.45.1 | SIGTERM / SIGKILL | 12 of 12, 2 of 2 | 10 of 10 | 1 / **2** at each cut | 1 |

### Record-only rows

| Row | Command, per binary | v1.45.1 | v1.53.0 |
|---|---|---|---|
| R1 duplicate sleep wake-ups in H9 | `trans2.mjs v1.53.0 v1.45.1 <sig>` (cross-version) | none | none |
| R2 cron catch-up after 3 minutes down | `rows2.mjs <v>` | all 3 missed ticks run at boot | same; the log has `cron health check failed, re-syncing` (seen on both versions) |
| R3 batch with one invalid event | `rows1.mjs <v>` | 400; stops at the invalid event | 406 (empty name) or 400 (reserved); the valid rest are accepted, with a positional empty id |
| R4 cancel sent with its run | `rows1.mjs <v>` | early cancel dropped | same |
| R5 `/v1` bearer auth | `rows1.mjs <v>` | raw and hashed 200; wrong and none 401 | same; `pkg/authn/signing_key_strategy.go` is identical |
| R6 native TLS flag | `rows1.mjs <v>` | none | none |
| R7 `inngest api` verbs | `inngest api --help` | no function pause | 21 more, among them `pause-function(s)`, `resume-function(s)`, `create-cancellation`, `create-replay` |
| R9 throttle with a failing first attempt (CI) | `rows5.mjs <v>`, limit 3 per minute, 6 events | retries within 5 minutes of the attempt's lease take no slot (source): the last attempt runs at 91 s | a first-step retry takes a slot: the last at 180 s. The function has no steps, so "first step" is read from source. Nothing dropped in steady state; accepted (CTO, 2026-11-30) |
| R10 `/v2` access (CI) | `rows5.mjs <v>` | `/v2/envs`, `/api/v2/account` 401 without a key; `/v2/operations` 200 | same |
| R8 checkpointing arm | not run | not run | not run |
| ADR-251 `DELETE /v1/runs/<id>` (CI) | `rows3.mjs <v> pg` | 404, 61 tries in 60 s; its finish timeout fired at 17 s | same |
| ADR-251 cancelled payload (CI) | `rows3.mjs <v> pg` | `_inngest`, `event` (numeric `event.ts`), `events`, `function_id`, `run_id`, no `error` (from a finish timeout) | same |
| ADR-251 forged cancel, failure envelope (CI) | `rows3.mjs <v> pg` | 400; `id` equals the run id | same |

R3 has one caller in this repository, `cron-weekly-analytics.ts`, whose batch uses three literal valid names.

### Findings, present on both binaries

1. **A hard kill repeats the executing step.** The app finishes the first attempt and the server sends it again after the
   boot. `inngest-host-replace` destroys the host, so its window must have no step running.
2. **SQLite retention never deleted spans; fixed here.** `spans.run_id` is text (a ULID) and `trace_runs.run_id` is a 16-byte
   blob, so the join matched nothing. `inngest-trace-retention.sh` now defines `ulid_text`, and the main test fixture uses the
   real types. The fix reaches spans that still have an anchor; spans orphaned before it stay (#11856). Postgres was not affected.
3. **`DELETE /v1/runs/<id>` is 404** on a running run while `GET` on a completed run is 200. Cause not established.
4. **Retention never deletes `traces` rows whose run id is zero**, at least one per ingested event and per cron tick, on both
   stores: they have no `trace_runs` row. Event rows carry `{}`; cron rows carry schedule metadata (cron expression, times,
   event and function ids). Tracked in #11856.

### Surviving `1.45.1` lines

The sweep is `git grep -nE '(^|[^0-9.])v?1\.45\.1([^0-9]|$)'` over
`apps/web-platform/{infra,lib,server,test}`, `scripts`, `.github` and `knowledge-base/engineering`.

| Location | Class |
|---|---|
| `apps/web-platform/infra/inngest-cli.provenance.md` (previous pin, table header, rollback, dual-version rows) | rollback, history |
| this document and `inngest-cli-respike/` | history |
| `.github/workflows/rule-audit.yml` (release-span comment) | history |
| `apps/web-platform/infra/inngest-cli-staleness.test.sh` (release-span and phrasing comments) | history |
| `apps/web-platform/infra/cat-deploy-state.sh`, `apps/web-platform/infra/cat-deploy-state.test.sh` (version format examples) | fixture |
| `apps/web-platform/infra/inngest-bootstrap.sh`, `apps/web-platform/infra/inngest.test.sh` (pause verb absent on three versions) | history |
| `apps/web-platform/infra/inngest-enumerate-reminders.{sh,test.sh}`, `apps/web-platform/infra/inngest-trace-retention.test.sh`, `apps/web-platform/infra/inngest-tls.tf` (measured on both versions) | history |
| `apps/web-platform/server/inngest/client.ts` (unverified on both) | history |
| `apps/web-platform/server/inngest/functions/agent-on-spawn-requested.ts`, `apps/web-platform/test/server/inngest/agent-on-spawn-lifecycle.test.ts` (measured on both) | history |
| `scripts/cutover-inngest.sh` (dual-version migration record) | history |
| `scripts/encryption-posture-ledger.json` (dated measurement) | history |
| `scripts/followthroughs/inngest-cli-version-12787.test.sh` (probe rows and pin mutants) | fixture |
| `ADR-078`, `ADR-100`, `ADR-243`, `ADR-251`, `ADR-294` (dated findings and amendments) | history |
| `knowledge-base/engineering/operations/runbooks/inngest-server.md` (version format example; poll semantics on both) | fixture, history |
| `knowledge-base/engineering/operations/runbooks/cloud-scheduled-tasks.md` (cron health check on both) | history |
