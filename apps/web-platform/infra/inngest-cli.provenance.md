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

1. Set the three `inngest.tf` locals back to the values above, and rotate THIS section to
   the pin being rolled back from. A naive revert that leaves previous == current reds
   the gate, deliberately.
2. Merge. It is host-inert (`OPERATOR_APPLIED_EXCLUSIONS`), and it mints a tag and a pin PR.
3. **Wait for the pin PR to merge and for zot to serve its digest**, then run the replace
   in its own owner-authorized window. Before that, `user_data` carries the old sha while
   the pinned image bakes the new version, and the host boots dark.

**The old binary boots on the new binary's state.** Measured for v1.53.0 → v1.45.1: the
Postgres migrations are identical at both tags, and a graceful stop or a hard kill followed
by the old binary completed every sleeper and reminder exactly once (H9 in the reference
document). A step that is executing when the server is hard-killed runs again after the
boot, on every version pair including v1.45.1 to itself, so use a quiet window. The
Postgres backup does not restore Redis: sleeping runs and pending reminders live there.

**Emergency arm, when the pin PR is held** (degraded zot mirror): in the same revert, repin
all four `soleur-inngest-bootstrap` refs in `cloud-init.yml` and `cloud-init-inngest.yml` to
an image that already bakes the old version, after confirming zot serves its digest
(v1.1.74 bakes v1.45.1; run 46298906508 put it in zot on 2026-11-29). AC6 reds (advisory),
the Vector pins must agree, and the revert still mints a new tag and pin PR.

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

Every claim below was re-measured on both binaries at bump time; commands and results are in
`knowledge-base/engineering/operations/references/inngest-cli-respike.md`. These are
**measurements**, not inferences. The v1.19.4 → v1.45.1 table is in git history and in
`knowledge-base/project/specs/archive/20261013-051752-feat-one-shot-7463-inngest-cli-pin-bump/phase0-respike-evidence.md`.

| Claim | Verdict |
|---|---|
| Every flag the repo passes exists | **HOLDS** — `start --help` adds only `--duckdb` and `--duckdb-reads` (neither is passed; no variable of that name is set) |
| `--postgres-conn-max-idle-time` unit | **MINUTES — holds** (`* time.Minute` in `pkg/devserver/devserver.go` at both tags) |
| `--postgres-conn-max-lifetime` unit (not passed; recorded) | **MINUTES** |
| `--postgres-max-open-conns` validation | **HOLDS** — `1` is rejected (`must be greater than 1`); `5`/`2` pass |
| `signkey-prod-` strip required | **HOLDS** — prefixed key rejected `must be hex string` |
| Native TLS flag | **ABSENT** on both |
| `inngest pause` drain verb | **ABSENT** on both. v1.53.0 adds `inngest api pause-function(s)` and `resume-function(s)`; not evaluated as a drain (#9219) |
| Route-once fan-out (multi `--sdk-url`, same app id) | **HOLDS** — 4/4 on the app whose URL the stored row holds, 0 on the sibling |
| `runs(filter: RunsFilterV2!)` + `startedAt`/`queuedAt` | **HOLDS** |
| `scheduled_tick` absent; `eventName` null on crons; `cronSchedule` populated | **HOLDS** |
| Epoch `Time!` bound | **CORRECTED** — an RFC3339 epoch string is ACCEPTED by both binaries; a numeric `0` is rejected ("time should be RFC3339Nano formatted string"). The earlier "rejected" row did not reproduce |
| `GET /v1/functions` → 404 | **HOLDS** |
| `/v1` auth | **HOLDS** — raw and hashed bearer 200, wrong or missing 401 (`GET /v1/runs/<id>`) |
| `DELETE /v1/runs/<id>` | **DOES NOT REPRODUCE on either binary** — 404 for 61 tries over 60 s on a running run; the `cancelRun` GraphQL mutation works. Cause not established; nothing in `apps/` or `scripts/` calls it |
| `eventsV2` envelope (`inngest/scheduled.timer` + nested `runs`) | **HOLDS** |
| `inngest/function.cancelled` + ULID run ids | **HOLDS** — finish timeout and cancel settle exactly once; failure reaches `onFailure` only |
| FLUSHALL mandate (Postgres swap, retained Redis) | **HOLDS** — a stale continuation completed and crons fired against the empty Postgres |
| Alert needles in `betterstack-logs-alerts.tf` | **HOLDS** — the error texts are still in the source |
| Connect listeners | **UNCHANGED** — `*:50052`, `*:50053`, `*:8289` plus the API port |
| `--poll-interval` semantics | **NARROWED** — both re-ping only rows with a stored error. v1.53.0 also pings each `--sdk-url` once at boot by an in-memory mark, and no longer rewrites a named row's error to force it (#5003). A healthy steady state sends 0 PUTs on both |
| Batch with one invalid event | **CHANGED** — v1.53.0 accepts the rest (406/400, positional empty id); v1.45.1 stops at the first invalid one |
| Upgrade, rollback and restart on shared state | **HOLDS** — all four version pairs, graceful and hard kill |
| `inngest-trace-retention` SQL | **HOLDS** on Postgres. On SQLite `spans` are never deleted, on both binaries (pre-existing: text vs blob run ids) |
| Goose migrations on `start` | **NONE** — the Postgres migration directories are identical |

## Version-scoped claim register

The staleness gate's check 7 enforces that `inngest vX.Y.Z` claims in these files name
the pinned version. **The claim phrasing contract is `inngest vX.Y.Z` (or
`inngest (vX.Y.Z)`)** — alternate phrasings (`inngest-server v…`, `pinned v…`, a bare
`vX.Y.Z`) are invisible to the regex; write the canonical form when re-stamping. The
REQUIRED claim locations (each must carry >=1 claim) are `inngest-inventory.sh`,
`inngest-doublefire-probe.sh`, `inngest-host.tf`, and `betterstack-logs-alerts.tf`.

| Claim | Location | Status |
|---|---|---|
| Schema pinned for the GQL probes (functions/runs/eventsV2 shapes) | `inngest-inventory.sh`, `inngest-enumerate-reminders.sh`, `inngest-doublefire-probe.sh`, `inngest-wiped-volume-verify.sh`, `ci-deploy.sh` | Re-verified vs v1.53.0 — see the reference document |
| Step-524 error-text needles | `betterstack-logs-alerts.tf` | Re-verified vs v1.53.0 source |
| Idle-time flag is MINUTES | `inngest-bootstrap.sh` | Re-verified vs v1.53.0 `pkg/devserver` source |
| `inngest start` host topology | `inngest-host.tf` | Re-stamped |
| Companion test-file comments (flag units, GQL shapes, 404 route) | `inngest.test.sh`, `inngest-inventory.test.sh`, `inngest-enumerate-reminders.test.sh`, `inngest-doublefire-probe.test.sh`, `inngest-wiped-volume-verify.test.sh` | Re-stamped — in the follower list |

Outside check 7's regex, re-stamped by hand and covered only by the old-version sweep
in the reference document: `inngest-trace-retention.{sh,sql,sqlite.sql}`, `inngest-tls.tf`,
`apps/web-platform/lib/inngest/list-runs.ts`,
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
- `inngest_cli_sha256_arm64` is NOT in `mint-inngest-bootstrap-tag.yml`'s watched
  `PINS` set — an arm64-only drift mints no `vinngest-v*` tag. Harmless today (amd64
  host); recorded so nobody assumes arm64 bumps propagate by image alone.
- `inngest-provision-rehearsal/rehearsal.tf` and `inngest-provision-rehearsal.test.sh`
  hold their own copies of the version and the amd64 sha; bump both with the pin.
- `inngest-trace-retention.{sh,sql,sqlite.sql}` pin the schema by a literal version that
  `inngest-trace-retention.sh --guard` requires in both SQL files; the three move together,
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
   stub row in `inngest-userdata-budget.sh`.
4. **Re-verify the flag surface:** `inngest start --help` diff between tags (no flag
   the repo passes may vanish); units against `cmd/start/cmd.go` + `pkg/devserver`
   source at the NEW tag, never docs (the `--postgres-conn-max-idle-time` MINUTES
   precedent, #6258).
5. **Re-run the re-spike** per the harness in
   `knowledge-base/engineering/operations/references/inngest-cli-respike.md`: route-once, `RunsFilterV2` shape, `/v1/functions` 404, epoch `Time!`
   bound, `eventsV2` envelope, the Postgres-swap/FLUSHALL experiment, and the
   migration census (`pkg/db/postgres/migrations` diff between tags — every
   destructive/cleanup migration gets a named line here and in the follow-through
   tracker, because that is the irreversible half of the apply window).
6. **Re-stamp `Capture date (UTC)` + the `Pinned version` header row**, then from
   repo root run `bash apps/web-platform/infra/inngest-cli-staleness.test.sh` — it
   must exit 0 — and `bash apps/web-platform/infra/inngest-cli-staleness-mutation.test.sh`
   — all rows must behave as expected.
7. **Merge is pipeline-active:** `mint-inngest-bootstrap-tag.yml` auto-fires on the
   `inngest*` pin change → next `vinngest-v*` tag + bootstrap image + ADR-232
   auto-authored cloud-init pin PR. The LIVE flip is **`inngest-host-replace` only**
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
