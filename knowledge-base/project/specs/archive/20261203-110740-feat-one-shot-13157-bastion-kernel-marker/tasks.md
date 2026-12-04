# Tasks: bastion SOLEUR_HOST_KERNEL marker through its own Logs source (#13157, template PR A)

Plan: `knowledge-base/project/plans/2026-12-02-feat-bastion-host-kernel-marker-own-logs-source-plan.md`.
Lane: cross-domain (spec lacks `lane:`, defaulted fail-closed).
Ref #12867, Ref #9421, Ref #12008 (never Closes); Closes #13157.

Holds (each needs the owner's typed go naming the exact command): the mint write stage (O1); the
connection stage (O4, a separate go; not needed after the 2026-12-03 measurement, K1 amendment; Withdrawn 2026-12-03: the `connection` and `connection-resync` stages were removed (CTO ruling, review round 6; K1 second amendment; #13504)); the orphan delete of 607388 (O5, its own go); any dispatch or replace, `plan_only` included (O2). The merge waits on D5 and a `paused=false status=up`
read (O3). The PR stays a draft until then.

## Phase 1: Setup

- [x] 1.1 Write each Guard Contract mutation matrix (Guards 1-5) as failing rows before the guarded code.
- [x] 1.2 Create `knowledge-base/project/specs/feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh` from the operator-bootstrap v2 template.
  - [x] 1.2.1 `preflight` (read, names-only jq over `GET /api/v2/sources`, Doppler key name check).
  - [x] 1.2.2 `mint` (write: source create `soleur-bastion-logs-prd`, `platform=http`, `eu-central-1a`, retention 90; Doppler `prd_terraform` write on stdin; any 4xx/5xx stops before Doppler).
  - [x] 1.2.3 `verify` (read: re-list the vendor, check retention, key name present, print the pins, report `connection ok`).
  - [x] 1.2.3b `connection` (write, own go: new SQL API connection (additive), probe row `SOLEUR_BOOTSTRAP_PROBE v=1 source=bastion nonce=<hex>` read back by exact nonce plus a control-table read, then ONE Doppler secrets-upload call (stdout to /dev/null, names-only confirm) for the three `BETTERSTACK_QUERY_*` keys in `prd_terraform`, then `gh secret set` on stdin, re-read; the separate write stage `connection-resync` re-syncs repo secrets from Doppler (ruling W2); old connection left in place). Withdrawn 2026-12-03: the `connection` and `connection-resync` stages were removed (CTO ruling, review round 6; K1 second amendment; #13504).
  - [x] 1.2.3c Credential hygiene: every token reaches curl on stdin through a pipe (`bearer_cfg ... | curl -K -`), never argv; no secret reaches jq through `--arg`; refuse xtrace and a set `BASH_XTRACEFD` (no separate `curl -v` refusal); token charset `^[A-Za-z0-9]+$` (exit 78); `verify` prints the live connection count and `gh secret list` update times; argv-recording stub test row.
  - [x] 1.2.4 `bash -n`, shellcheck, `--list` with no credentials; `--stage mint` (no `--apply`) prints a plan with no token.
- [x] 1.3 Run `--stage preflight` only (read). Do not run `mint --apply` or `connection --apply`. DEFERRED to the owner-go step (the work phase may not read live credentials). Done 2026-12-03 after the mint: `SOLEUR_BKM_PREFLIGHT state=present sources_named=1 doppler_key=present`, pins match source 2868384.

## Phase 2: Core Implementation

- [x] 2.1 Emitter `apps/web-platform/infra/bastion-kernel-marker.sh` (collector logic, `role=bastion`, no `host=`, one anchored grammar regex refusal exit 65, `curl -K -` POST, only 2xx delivered, 402 and others exit 75, `BKM_TEST` seam with `BKM_LINE`, `--config - < <(printf ...)` form from `bastion-heartbeat.sh:69-70`, token charset refusal exit 78).
- [x] 2.2 Parity rows in `host-kernel-marker.test.sh` (each inline case runs both programs); `bastion-kernel-marker.test.sh` for transport, refusal and seam rows; tsv rows; `test-affected-paths.sh` mapping.
- [x] 2.3 Terraform: `variables.tf` sensitive no-default `bastion_betterstack_logs_token`; `bastion.tf` `bastion_user_data_plain`/`bastion_user_data` locals, `user_data = local.bastion_user_data`, size and header precondition, literal ingest URL local (shape-valid placeholder), derived host, three inputs; tftest stub in `tests/web-hosts-eu-pin.tftest.hcl`; run `terraform-target-parity.test.ts`. Precondition HCL exactly as in the plan (both `nonsensitive()` calls, incl. in `error_message`); confirm with `terraform validate` and a fixture plan.
- [x] 2.4 Template `bastion-cloud-init.yml`: script, 0600 env, service (`After=network-online.target bastion-egress.service` and `Wants=network-online.target`, both pinned in `UNITS`) and timer; egress env host; egress timer `5min` (no `AccuracySec`); runcmd `STAGE=kernel_marker_timer` enable after `heartbeat_timer`, first post after `heartbeat_first_beat` with warning stage `kernel_marker_first_post`.
- [x] 2.5 `bastion-egress.sh`: amended header rule 2, optional Logs row, `soleur_egress_logs` set (root only, may empty on SKIP), omit an empty element line, stamp still written.
- [x] 2.6 `bastion-heartbeat.sh` `MAX_AGE_S=900`; `uptime-alerts.tf` comment to 5-minute.
- [x] 2.7 `scripts/lib/betterstack-sources.sh` three `BS_BASTION_*` constants (id, table, s3 table); `betterstack-ingest-parity.test.sh` derives known sids from the lib, floor of three, plus the permanent placeholder sentinel row.
- [x] 2.8 `host-state.sh`: literal table pins, explicit `--table/--table-s3` on every read, `SECOND_SOURCES` list, `run_query_isolated`, one bastion read (no control query), decode arm, verdicts observed/stale/silent/invalid-marker/source-unreadable with `read_class`.
- [x] 2.9 `host-kernel-cadence-12008.sh`: `CADENCE_DAYS_BASTION=30`, role sets, `cadence_days` arm, header.

## Phase 3: Testing

- [x] 3.1 `bastion.test.sh`: write_files list, `UNITS`, interval order with 60 s slack, moved pins (grace stays 1200), pins on the two `bastion.tf` user_data lines, stored BUDGET and round trip, env modes, egress rows under a `getent` stub (Logs SKIP writes the stamp, Sentry failure dies), one mutation row driving the lint's optional-row rule.
- [x] 3.2 `bastion-runcmd-rehearsal.test.sh`: plaintext `render()`, stored bytes at the seed copy via Terraform `base64gzip()`, anchors (incl. `kernel_marker_timer` and the warning stage's non-fatal shape), units 4 to 5, Logs stub host, one boot with the first-POST assertion.
- [x] 3.3 `bastion-lint.py`: one-optional-row check (and set names if pinned).
- [x] 3.4 `host-state.test.sh`: bastion rows (observed, stale, silent, invalid-marker, source-unreadable per `read_class`), isolation, decoy `BS_TABLE`, forge rows, table parity, census arm flip with bake/enable/parity findings and mutation rows.
- [x] 3.5 `host-kernel-cadence-12008.test.sh`: count 5, M20/M21 rewritten, tie case, 31-day bastion `review-needed`.
- [x] 3.6 Run every touched suite, `lint-orphan-test-suites.sh`, the preflight discoverability G1 test (baseline 105), C4 tests, `lint-encryption-posture.py`, `lint-guard-contract.py`, `lint-infra-no-human-steps.py`, markdownlint. CI: the full battery and the encryption-posture repo sweep are gated by CI, not run locally. Done 2026-12-03 at b4c3760902: 20/21 touched suites, the five bun tests (G1 baseline 105, C4) and `lint-orphan`/`lint-guard-contract` pass. `vector-pii-scrub` needs the Vector binary (not installed locally; CI's Vector-config job runs it); `lint-encryption-posture.py` was killed locally (rc=137) and is CI-gated as above; `lint-infra-no-human-steps.py` reports 10 lines in four files this branch does not touch (pre-existing); markdownlint's only findings are in `session-state.md` under `knowledge-base/project/`, which `.markdownlintignore` excludes.

## Phase 4: Docs and records

- [x] 4.1 ADR-327 addendum (#13157), ADR-322 addendum (host list), ADR-198 one line.
- [x] 4.2 `model.c4`: bastion container text, :643 founder edge, :1078 heartbeat edge, new marker edge.
- [x] 4.3 `encryption-posture-ledger.json`: amended store row (token, 0600 file, gzip note, `reevaluate_when`) and new in_transit row.
- [x] 4.4 Runbooks (`bastion-host.md`, `host-kernel-patch-cadence.md` with the exit-3 window, `workspaces-luks-cutover-6604.md`, `betterstack-log-query.md` with the new-connection paragraph), cve-exposure `SKILL.md` and component map. Fix the `betterstack-log-query.md` re-mint snippet (its "Re-minting the query connection" section) to `-K -`. The new connection id is written back in 5.2, once it exists.
- [x] 4.5 `expenses.md` dated note (amount unchanged).
- [x] 4.6 File the dead-man heartbeat follow-up issue, milestoned with #12867 (T7); it filters on the `SOLEUR_HOST_KERNEL` prefix and never counts a probe row. Filed as #13401 (code-simplicity CONCUR; net flow 0).
- [x] 4.7 ~~After the connection stage, file the soak-gated deletion follow-up for connection 424104 and its predecessor (S3).~~ Not needed: no rotation happened (K1 amendment, 2026-12-03).
- [x] 4.8 Orphan 607388: deleted 2026-12-03 by the `connection-orphan-delete` stage on the owner's typed go (O5); `SOLEUR_BKM_ORPHAN_DELETED id=607388`, then `--stage verify`: connection_ids=424104,260227, `connection ok`; a re-plan has 0 operations. The stage was removed afterwards (CTO ruling on the K1 amendment, review round 3, 2026-12-03): a connection run that stops before the rotation now prints the exact owner-gated DELETE for the connection it created, and nothing records it. Withdrawn 2026-12-03: the `connection` and `connection-resync` stages were removed (CTO ruling, review round 6; K1 second amendment; #13504).

## Phase 5: Hold, fill, merge gates, owner-gated replace

- [x] 5.1 STOP at the mint hold: one plain sentence asking for the typed goes on the exact `--stage mint --apply --plan-digest <D>` and `--stage connection --apply --plan-digest <D>` commands (path re-resolved if archived). PR stays draft; the placeholder sentinel row is the one expected red. Done: mint ran on the owner's typed go (source 2868384); the connection stage was not needed. (The `--stage connection` go: withdrawn 2026-12-03: the `connection` and `connection-resync` stages were removed (CTO ruling, review round 6; K1 second amendment; #13504).)
- [x] 5.2 After the mint go: write stage, `--stage verify`, fill every pin (id, two tables, `bastion.tf` URL), rerun suites, put stored and raw sizes in the PR body. Connection: not needed (K1 amendment, 2026-12-03); `--stage verify` reports `connection ok` through the unchanged Doppler connection, and `betterstack-log-query.md`'s "(#13157) No new connection for the bastion source" paragraph records it and orphan 607388. Done: pins filled from `SOLEUR_BKM_PINS`.
- [x] 5.3 Merge gates: Doppler key present (names only), `connection ok`, #13113 closed and `arming_pending` gone, fresh `paused=false status=up` on the heartbeat monitor `soleur-bastion-prd`, CI green. Checked 2026-12-03: preflight `doppler_key=present`; verify `SOLEUR_BKM_CONNECTION ok` (connection_ids=424104,260227); #13113 CLOSED and #13417 (D5, bastion `arming_pending` dropped) merged and an ancestor of HEAD; `arm-heartbeats.sh --status soleur-bastion-prd` read `id=546513 paused=false status=up`. CI: the ready run's required checks are the gate.
- [ ] 5.4 After merge, re-check D5, the monitor, the key and the pins right before each dispatch, and confirm no `apply-web-platform-infra.yml` run is queued or in progress; `plan_only` then the real replace (the dispatch lines from bastion-host-replace.yml with `expected_bastion_server_id`, real run at the plan_only run's sha), each on its own typed go, each with an armed watch. The heartbeat monitor stays armed through the replace (one possible self-resolving email; Downtime & Cutover).
- [ ] 5.5 Done: host-state shows the bastion `fresh observed` with `age_hours=0` and an `uptime_s` no larger than the seconds since the replace reported READY (bastion-host.md, "Replacing the bastion" step 4); status `paused=false status=up`; headroom recorded on #12867.
