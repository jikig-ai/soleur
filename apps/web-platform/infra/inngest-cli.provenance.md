# inngest CLI — pin provenance

Analysis of record for the `inngest_cli_version` / `inngest_cli_sha256` /
`inngest_cli_sha256_arm64` pins in `inngest.tf`. Read by
`inngest-cli-staleness.test.sh` (CI gate, per-PR) and by the
`Detect inngest CLI pin drift` poll step in `.github/workflows/rule-audit.yml`
(detection, 1st + 15th). Mirrors the shape
of `zot-image.provenance.md` so the sidecars share one parseable format.

**inngest-server is the entire background-job substrate.** A wrong pin here does not
degrade the scheduler — the bootstrap sha256-verify refuses the tarball and the host
never runs it. Treat every row below as load-bearing.

| Field | Value |
|---|---|
| Pinned version | **v1.53.0** |
| Upstream release date | 2026-11-12T23:02:00Z |
| Capture date (UTC) | **2026-11-29** |
| Superseded | v1.45.1 (2026-09-17) — 8 stable releases behind at time of bump (#12787) |

## Current pin

| Arch | sha256 (`inngest_<ver>_linux_<arch>.tar.gz`) |
|---|---|
| amd64 | `9d65fd6968d077ac7350da6260bd7e866b01fe11a5b5493f86d0a28aa79ab0f8` |
| arm64 | `71107537849881dc460d526f0850c6fdc63505f4df71006e9c063cbccf97f4b6` |

Both rows come from ONE release-shipped checksums manifest (a plain sha256sum file —
release-shipped, not GPG-signed):

`https://github.com/inngest/inngest/releases/download/v1.53.0/checksums.txt`

Each row was re-verified by downloading the tarball and re-hashing it against the
embedded value — command + output recorded in
`knowledge-base/engineering/operations/references/inngest-cli-respike.md`.

## Previous known-good pin

**This is the rollback target.** The bump deliberately erases these checksums from
`inngest.tf`, so without this section they survive only in git history — a
git-archaeology exercise under incident pressure on a host with no shell and no SSH.
Asserted by staleness check 8; rotate it on every bump.

| Arch | sha256 | Superseded |
|---|---|---|
| amd64 | `52c07d837088a6712acd15b8edd4191f961b69884541f468a3c1b9bb4348a4e5` (v1.45.1) | 2026-11-29 |
| arm64 | `58db59dbe39afd7472c7c59bd7cc9f82f5da5810dabdac40b2bde3a8338aa7b5` (v1.45.1) | 2026-11-29 |

Recovery procedure (the running host changes only through `inngest-host-replace`):

1. `git revert` the bump commit's pin copies and claims, then rotate THIS section to the pin
   being rolled back from. The copies are: the three `inngest.tf` locals, `## Current pin`, the
   `Pinned version` row and checksums URL above, `inngest-userdata-budget.sh`,
   `inngest-provision-rehearsal/rehearsal.tf`, `inngest-provision-rehearsal.test.sh`, and every
   `inngest vX.Y.Z` claim check 7 reads. Keep the bump's
   `2026-11-29` capture date (both binaries were measured then); check 6
   reds (advisory) past 60 days. A partial change fails the staleness and rehearsal suites; a revert that leaves
   previous == current reds the gate, deliberately. In the SAME commit, rotate the hop-1 sentence of
   `scripts/encryption-posture-ledger.json` row "dedicated inngest host -> web-platform app sdk_url poll" back to
   `verified for Inngest v1.45.1 linux amd64 only`, citing its measurement (#12742 comment 7317031018, read by the CLO
   agent in comment 7317174349), and swap the parenthetical after it so it names v1.53.0 as the build that was
   verified and when it served. Without it every replace and birth refuses with `scope-out-of-ledger` (#13535). This
   holds only for a build already measured: a pin with no hop-1 record needs the re-take first.
2. Merge. It is host-inert (`OPERATOR_APPLIED_EXCLUSIONS`), and it mints a tag and a pin PR.
3. **Wait for the pin PR to merge and for zot to serve its digest.** Before that, `user_data`
   carries the old sha while the pinned image bakes the new version, and the host boots dark.
   If the mirror is degraded the pin PR is not auto-merged: dispatch the image build with
   `mirror_only=true` and `ref=<the vinngest-v* tag>`, then merge the pin PR by hand.
4. Read `cutover_flag` on the newest dedicated `SOLEUR_INNGEST_SERVER_PROBE` row (`flushed`, `armed`
   and `flipping` emit no `noop-*` row, so an old `noop-done` proves nothing). `done`: run the replace
   below. `flushed` self-heals on the new host (expected, not verified on a
   live replace): decide with the owner (runbook step 6) and do not dispatch `op=resume`. Any other
   value (`aborted`, which a failed verify after `op=resume` writes, `armed`, `flipping`,
   `rolled-back`, unset) has no dispatch: stop and escalate to the CTO ("`done` is not the only
   stranding value"). Run `inngest-host-replace` only in
   its own owner-authorized window.
5. **The scheduler does not start on its own.** The new host inherits
   `INNGEST_CUTOVER_FLIP=done` and refuses to start. Recover with
   `gh workflow run cutover-inngest.yml -f op=resume` after `bootstrap-done` and the
   `noop-done` row of the new host (runbook step 3; without it, do not resume). It holds in `Waiting` until a human approves it. Do not retry the replace. See § Inherited
   `done` in `knowledge-base/engineering/operations/runbooks/inngest-server.md`. Dark time lasts
   until that approval, and the replace job's green does not mean the host is serving.

**The old binary boots on the new binary's state.** Measured for v1.53.0 → v1.45.1, and for
v1.45.1 → v1.53.0 → v1.45.1 with 75 s down at each cut: the Postgres migrations are identical at
both tags, and after a graceful stop or a hard kill every sleeper, reminder and limit-1 queued
step completed, with 8 s steps and no overlap on the account-wide limit (H3, H9 in the reference document). A 6 s
step that outlived a short restart did not overlap its re-run either: the re-send came about 32 s
after the first start. A longer step under a concurrency limit was not measured on either version.
A step that is executing at a hard kill runs again after the boot, on every version pair including
v1.45.1 to itself, and a step longer than the unit's 180 s stop budget ends that way too, so use a
quiet window. The harness kept Redis alive; production Redis fsyncs every second, so a host destroy
can lose about the last second of queue writes. The Postgres backup does not restore Redis:
sleeping runs and pending reminders live there.

**Emergency arm, only when step 3's backfill and hand merge cannot work:** in the same revert,
repin all four `soleur-inngest-bootstrap` refs in `cloud-init.yml` and `cloud-init-inngest.yml` to
an image that already bakes the old version: v1.1.74,
`sha256:872dc77ac4e6cbe1f3c57bea1e1465b43b51a516f1d9f664aa7f09171f392a79` (bakes v1.45.1; run
46298906508 put it in zot on 2026-11-29). First confirm zot still holds that digest: zot keeps the
five most recently pushed `v*` tags, so five later images evict it; if it is gone and the backfill
(`mirror_only=true`, `ref=vinngest-v1.1.74`) is unavailable too, this arm is closed. Then diff the files that image bakes against the revert (the image
carries its own older copies) and check the Vector pins agree. AC6 reds (advisory), and the revert
still mints a new tag and pin PR.

## Drift threshold (the poll's trip point — recorded here so the two cannot diverge)

The `rule-audit.yml` poll (`Detect inngest CLI pin drift`, PR-B of #7463) files the
`inngest-pin-drift` issue when the pinned version is **`>= 5` stable releases behind
`releases/latest` OR the pinned release's upstream date is `>= 45` days old**.
inngest ships ~weekly, so an any-delta rule would mint a permanently-open ticket
within days of every bump. The poll's implementation asserts parity with these
thresholds (`rule-audit-inngest-pin-workflow-guard.test.sh`) — they are the record
of record. The offline
`MAX_AGE_DAYS=60` in `inngest-cli-staleness.test.sh` (and `inngest-cli-pin-probe.sh`)
is the backstop for the poll's OWN failure — the two mechanisms are different
failures, not redundancy.

## Re-verification table (v1.45.1 → v1.53.0)

Every claim below was measured on both binaries, or read from the source at both tags where the row
says so; commands and results are in
`knowledge-base/engineering/operations/references/inngest-cli-respike.md`. The v1.19.4 → v1.45.1 table is in git history and in
`knowledge-base/project/specs/archive/20261013-051752-feat-one-shot-7463-inngest-cli-pin-bump/phase0-respike-evidence.md`.

| Claim | Verdict |
|---|---|
| Every flag the repo passes exists | **HOLDS** — `start --help` adds only `--duckdb` and `--duckdb-reads` (neither is passed; no variable of that name is set in the repository) |
| `--postgres-conn-max-idle-time` unit | **MINUTES — holds** (`* time.Minute` in `pkg/devserver/devserver.go` at both tags) |
| `--postgres-conn-max-lifetime` unit (not passed; recorded) | **MINUTES** |
| `--postgres-max-open-conns` validation | **HOLDS** — `1` is rejected (`must be greater than 1`); `5`/`2` pass |
| `signkey-prod-` strip required | **HOLDS** — prefixed key rejected `must be hex string` |
| Native TLS flag | **ABSENT** on both |
| `inngest pause` drain verb | **ABSENT** on both. v1.53.0 adds `inngest api pause-function(s)` and `resume-function(s)`; not evaluated as a drain (#9219). A pause is held in memory (source) |
| Route-once fan-out (multi `--sdk-url`, same app id) | **HOLDS** — 4/4 on the app whose URL the stored row holds, 0 on the sibling |
| `runs(filter: RunsFilterV2!)` + `startedAt`/`queuedAt` | **HOLDS** |
| `scheduled_tick` absent; `eventName` null on crons; `cronSchedule` populated | **HOLDS** |
| Epoch `Time!` bound | **CORRECTED** — an RFC3339 epoch string is ACCEPTED by both binaries; a numeric `0` is rejected ("time should be RFC3339Nano formatted string"), literal or variable. The earlier "rejected" row did not reproduce |
| `GET /v1/functions` → 404 | **HOLDS** |
| `/v1` auth | **HOLDS** — raw and hashed bearer 200, wrong or missing 401 (`GET /v1/runs/<id>`); `/v2/envs` and `/api/v2/account` need it too. `/v2/operations` (a static catalog), `/v0/gql`, `/mcp`, `/metrics`, `/debug` and `POST /dev/traces` sit outside that middleware at both tags (source); nftables scopes the port to the web hosts, including the app containers on them. `/mcp` lists 47 generated tools against 21; the added ones call `/v2` without a key and get 401 (source) |
| New `inngest api` verbs | 21 on v1.53.0, including `create-replay` and `create-cancellation`; the `/v2` handler they call is behind the signing-key middleware (source). A replay repeats external writes; a cancellation persists in Redis without expiry (source) and v1.45.1 does not check it |
| Queue constraints (`concurrency` fn and account keys) across outage, upgrade and rollback | **HOLDS** — no overlap at limit 1 with steps of 8 s and less, nothing lost or stuck; 20 short runs behind one slot drain in 13.6 s and 13.7 s |
| Throttle and retries | **CHANGED** — from v1.53.0 a retry of a throttled run's first step takes a throttle slot (#5026); on v1.45.1 only a retry more than 5 minutes after the attempt's lease does (source). Measured with a function that has no steps: 180 s against 91 s to finish six failing starts at 3 per minute. Later-step retries, including `claude-eval`, take none on either version (source). Nothing is dropped in steady state; throttled runs were not in the outage rows |
| Launch shape | **HOLDS** — keys by environment, `--host 0.0.0.0`, 20 crons re-armed after a wiped Redis; peak RSS 130 and 136 MiB and 2 Postgres backends under harness load |
| Backend drivers, pools, file writes (source) | **HOLDS** — pgx 5.9.2 and rueidis 1.0.68 at both tags, pool setup identical, and the only new file writes are in the DuckDB code, off by default. Not measured: the Supavisor pooler and the systemd sandbox |
| Span attributes | v1.53.0 stores each custom concurrency key's value in spans (source, #4915): `founderId` and `installationId` reach the trace store, under the same 7-day retention, subject to #11856 |
| `DELETE /v1/runs/<id>` | **DOES NOT REPRODUCE on either binary** — 404 on 61 tries in 60 s: about 17 s on a running run, then after its finish timeout; the `cancelRun` GraphQL mutation works. Cause not established; nothing in `apps/` or `scripts/` calls it |
| `eventsV2` envelope (`inngest/scheduled.timer` + nested `runs`) | **HOLDS** |
| `inngest/function.cancelled` + ULID run ids | **HOLDS** — finish timeout and cancel settle exactly once; failure reaches `onFailure` only |
| FLUSHALL mandate (Postgres swap, retained Redis) | **HOLDS** — a stale continuation completed and crons fired against the empty Postgres |
| Alert needles in `betterstack-logs-alerts.tf` | **HOLDS** — the error texts are still in the source |
| Connect listeners | **UNCHANGED** — `*:50052`, `*:50053`, `*:8289` plus the API port |
| `--poll-interval` semantics | **NARROWED** — both re-ping only rows with a stored error. Both write the `unreachable` placeholder at boot. v1.53.0 adds a ping from an in-memory mark (2 PUTs at boot against 1) and keeps the columns of an active named row that upsert hits (#5003). A healthy steady state sends 0 PUTs on both, and a lost schedule of a stored function is re-synced by the server's one-minute cron health check (source at both tags; logged on both). A function missing from the store returns only by an app registration (boot `PUT`, deploy) |
| Batch with one invalid event | **CHANGED** — v1.53.0 accepts the rest (406/400, positional empty id); v1.45.1 stops at the first invalid one |
| Upgrade, rollback and restart on shared state | **HOLDS** — all four version pairs and v1.45.1 → v1.53.0 → v1.45.1, graceful and hard kill, short and 75 s outages; see the rollback section for the hard-kill repeat |
| `inngest-trace-retention` SQL | **HOLDS** on both stores, after a fix: on SQLite the spans join matched nothing (text against blob run ids), on both binaries. `traces` rows with a zero run id are never deleted (see the reference document) |
| Goose migrations on `start` | **NONE** — the Postgres migration directories are identical |
| `apps` read excludes archived rows; `deleteApp(id)` sets `archived_at` on that id and returns the id (`inngest-archive-stale-apps.sh`) | **HOLDS** — the hook's two GraphQL literals (`apps` read, `deleteApp`) replayed on 2026-12-02 against v1.45.1 and v1.53.0 (`inngest start`, SQLite, two unreachable `--sdk-url` values, local only): identical responses. The evidence is the fixture provenance header of `inngest-archive-stale-apps.test.sh`, not the reference document |

## Version-scoped claim register

The staleness gate's check 7 enforces that `inngest vX.Y.Z` claims in these files name
the pinned version. **The claim phrasing contract is `inngest vX.Y.Z` (or
`inngest (vX.Y.Z)`)** — alternate phrasings (`inngest-server v…`, `pinned v…`, a bare
`vX.Y.Z`) are invisible to the regex; write the canonical form when re-stamping. The
REQUIRED claim locations (each must carry >=1 claim) are `inngest-inventory.sh`,
`inngest-doublefire-probe.sh`, `inngest-host.tf`, `betterstack-logs-alerts.tf`, and `inngest-archive-stale-apps.sh`.

| Claim | Location | Status |
|---|---|---|
| Schema pinned for the GQL probes (functions/runs/eventsV2 shapes) | `inngest-inventory.sh`, `inngest-enumerate-reminders.sh`, `inngest-doublefire-probe.sh`, `inngest-wiped-volume-verify.sh`, `ci-deploy.sh`, `inngest-archive-stale-apps.sh` | Re-verified vs v1.53.0 — the probes: see the reference document; the archive hook: its two GraphQL literals (the `apps` read and `deleteApp`; four at capture time, the restore pair was removed by CTO ruling Q1) were replayed against `inngest/inngest:v1.53.0` on 2026-12-02 and every response matched the v1.45.1 capture (the `apps`/`deleteApp` row of the re-verification table) |
| Step-524 error-text needles | `betterstack-logs-alerts.tf` | Re-verified vs v1.53.0 source |
| Idle-time flag is MINUTES | `inngest-bootstrap.sh` | Re-verified vs v1.53.0 `pkg/devserver` source |
| `inngest start` host topology | `inngest-host.tf` | Re-stamped |
| Companion test-file comments (flag units, GQL shapes, 404 route) | `inngest.test.sh`, `inngest-inventory.test.sh`, `inngest-enumerate-reminders.test.sh`, `inngest-doublefire-probe.test.sh`, `inngest-wiped-volume-verify.test.sh`, `inngest-archive-stale-apps.test.sh` | Re-stamped — in the follower list |

Outside check 7's regex, re-stamped by hand and covered only by the old-version sweep
in the reference document: `inngest-trace-retention.{sh,sql,sqlite.sql}`, `inngest-tls.tf`,
`apps/web-platform/lib/inngest/list-runs.ts` (outside the follower set),
`apps/web-platform/server/inngest/functions/agent-on-spawn-requested.ts`,
`apps/web-platform/test/server/inngest/agent-on-spawn-lifecycle.test.ts`,
`apps/web-platform/server/inngest/client.ts` (checkpointing, still unverified).

Known-uncovered claim locations: `scripts/cutover-inngest.sh` (outside `infra/`; its
version claims are dual-version migration records, and it needs BOTH the current pin
and the on-host version anyway — re-stamp it manually at bump time) and
`tests/scripts/test-inngest-host-dark-gate.sh` (fixture row, deliberately static).

## Known coupling

- `inngest-userdata-budget.sh` embeds the amd64 sha as a SIZE FIXTURE — not part of
  this gate's assembly, but the bump updates it anyway so the old-sha grep sweep
  returns zero.
- `inngest_cli_sha256_arm64` is NOT in `.github/scripts/mint-inngest-bootstrap-tag.sh`'s watched
  `PINS` set — an arm64-only drift mints no `vinngest-v*` tag. Harmless today (amd64
  host); recorded so nobody assumes arm64 bumps propagate by image alone.
- `inngest-provision-rehearsal/rehearsal.tf` and `inngest-provision-rehearsal.test.sh`
  hold their own copies of both arch shas (no version); bump both with the pin.
- `inngest-trace-retention.{sh,sql,sqlite.sql}` pin the schema by a literal version that
  `inngest-trace-retention.sh --guard <dir>` requires in both SQL files; the three move together,
  and only after the retention SQL has run against a store the new binary wrote.
- `tests/scripts/test-inngest-host-dark-gate.sh` carries `cli_version=v1.19.4` as a
  fixture row — it exercises the parser, not the pin; the fixture is version-agnostic
  and deliberately not re-stamped.

## Refresh recipe (capture date aged out, pin unchanged)

Use when the age gate reddens but upstream has **not** moved: re-confirm the pinned
tarballs still resolve upstream (`curl -fsSI` the two `inngest_<ver>_linux_<arch>.tar.gz`
URLs), then re-stamp `Capture date (UTC)`.

**Do not re-stamp the date to clear a red gate without doing the work.** The date is
an attestation that the analysis above is current; typing today's date makes the
backstop permanently green while the analysis rots. If upstream HAS moved, use the
bump procedure below instead — it is a materially heavier procedure, not the same one.

## Bump procedure

The recipe above re-stamps a date. **This one re-does the analysis**, and it is what
the staleness gate's failure message points at. Do all of it, in order:

1. **Rotate `## Previous known-good pin`** to the pin you are about to replace — both
   arches, with today's date. Do this FIRST; it is the step that is easiest to forget
   and the one that matters during an incident.
2. **Resolve the target:** `gh api repos/inngest/inngest/releases/latest` → tag.
   Compute the delta with a tag-ordered walk over stable (`^v\d+\.\d+\.\d+$`,
   non-prerelease) tags — never restate a remembered count.
3. **Fetch the ONE `checksums.txt`** at the target tag; extract the `linux_amd64` and
   `linux_arm64` rows; download both tarballs and `sha256sum -c` each against its row.
   Update `## Current pin` and the three locals in `inngest.tf` together, plus the
   stub row in `inngest-userdata-budget.sh` and both shas in
   `inngest-provision-rehearsal/rehearsal.tf` and `inngest-provision-rehearsal.test.sh`.
4. **Re-verify the flag surface:** `inngest start --help` diff between tags (no flag
   the repo passes may vanish); units against `cmd/start/cmd.go` + `pkg/devserver`
   source at the NEW tag, never docs (the `--postgres-conn-max-idle-time` MINUTES
   precedent, #6258).
5. **Re-run the re-spike** per the harness in
   `knowledge-base/engineering/operations/references/inngest-cli-respike.md`: route-once, `RunsFilterV2` shape, `/v1/functions` 404, epoch `Time!`
   bound, `eventsV2` envelope, the Postgres-swap/FLUSHALL experiment, the queue-constraint and long-outage rows, and the
   migration census (`pkg/db/postgres/migrations` diff between tags — every
   destructive/cleanup migration gets a named line here and in the follow-through
   tracker, because that is the irreversible half of the apply window).
6. **Re-stamp `Capture date (UTC)` + the `Pinned version` header row**, then from
   repo root run `bash apps/web-platform/infra/inngest-cli-staleness.test.sh` — it
   must exit 0 — and `bash apps/web-platform/infra/inngest-cli-staleness-mutation.test.sh`
   — all rows must behave as expected.
7. **Merge is pipeline-active:** `mint-inngest-bootstrap-tag.yml` auto-fires on the
   `inngest*` pin change → next `vinngest-v*` tag + bootstrap image + ADR-232
   auto-authored cloud-init pin PR. The LIVE flip is **`inngest-host-replace` only**, followed by
   `cutover-inngest.yml -f op=resume` and its approval (Recovery procedure, step 5)
   (`deploy inngest` posts to the web host, where the inngest arm is quiesced and
   refuses — the dedicated host has no in-place deploy path; replace is destroy+
   recreate, minutes of scheduler-dark, and the settle delay in inngest-bootstrap.sh
   does NOT run on that path): merge the auto-PR, enumerate+sign off the FULL pending
   `user_data` delta in the drift run (the replace applies every accumulated diff,
   not just the pin), take a pre-flip Postgres backup, verify the shared-Postgres
   concurrency precondition, then dispatch `inngest-host-replace` in its own window —
   upstream runs goose migrations on `start` and the delta can contain destructive
   cleanup migrations. **Between the merge and the pin PR
   the sha and the baked image disagree:** `user_data` carries the new sha while the pinned
   image still bakes the old version, so a replace in that window fails the sha256 check
   and the host stays dark. Dispatch no replace until the pin PR has merged and zot serves
   its digest. The merge also pushes this PR's script edits to the web hosts through
   `apply-deploy-pipeline-fix.yml`. Note the gate's own tier: `deploy-script-tests` is an advisory
   signal, not a merge-blocking ruleset context — enforcement of last resort is the
   poll's rc→issue path plus the bootstrap's fail-closed sha256 verify.

Agent entry point:

```
/soleur:one-shot "refresh the inngest CLI pin provenance sidecar per apps/web-platform/infra/inngest-cli.provenance.md section 'Bump procedure'"
```
