---
title: "Stage-2.5a Dark Prerequisites: postgres.js DSN Parser Differential, Overwrite-Proof POSIX Outbox Rotation, and Sentry Spans Column Pins"
date: 2026-12-23
category: security-issues
module: opencode-dark-prereqs
issue: 14404
related_issues: [13980, 14416, 14417]
tags: [postgres, url-parser-differential, outbox, posix-link, sentry-spans, followthrough, od-12]
---

# Learning: Stage-2.5a Dark Prerequisites (`#14404`)

## Problem

During Stage-2.5a dark-prerequisite hardening (W10 `--mode=supabase-ebs`, `w17-outbox-v2` 512 MiB outbox rotation, live OD-12 backup verification, and W37 CWV field RUM generalization), four subtle failure modes surfaced during implementation and multi-seat review:

1. **WHATWG `new URL()` vs `postgres.js` `parseUrl()` parser differential:** Because `postgres:` / `postgresql:` is a non-special scheme in the WHATWG URL standard, `new URL(dsn).hostname` parses an opaque host string that permits commas (`,`) and leaves percent-escapes (`%69`, `%2F`) undecoded. Passing raw `dsn` to `postgres(dsn)` allowed `postgres.js` to run `decodeURIComponent(host)`, split on `,` (multihost failover to `127.0.0.1`), treat decoded `/` as a Unix domain socket, or fall back to unchecked `PGUSER`/`PGUSERNAME` env vars when the URL username was empty.
2. **POSIX `renameSync` overwrite & restart sequence reset in file outbox rotation:** Using `renameSync(active, rotated)` on POSIX silently replaces an existing destination file if sequence numbering resets to `1` across process restarts (losing undrained events).
3. **Sentry `dataset=spans` column projection & mutation-pin coupling:** `cwv-field-rum-9178.sh` filtered `release` and scrubbed `user.email`/`user.ip`/`user.id`, which are null unless explicitly projected via `&field=...` on the `/events/?dataset=spans` URL; appending those fields moved the closing quote off `field=measurements.ttfb"`, breaking a mutation needle in `scripts/sentry-events-dataset-pins.test.sh`.
4. **Live OD-12 verification caught stale legal-register backup claims:** Live read-only API probes on `2026-12-23T19:35:42Z` proved `soleur-web-platform` has `pitr_enabled=false` (7-day daily physical backups) and Hetzner servers have `backup_window=null` (`0` snapshots/backups), contradicting stale PITR/Hetzner backup text in DPA TOM 9 and Article 30 Resilience.

## Solution

1. **Eliminate the DSN parser differential at the chokepoint:** In `apps/web-platform/scripts/opencode-capacity-measure.ts`, enforce `STRICT_DNS_HOSTNAME_RE` + managed `.supabase.com`/`.supabase.co` suffix allowlist, require non-empty decoded username, reject `sslmode=disable` and override query params, and pass explicitly validated `{ host, port, username, password, database, ssl: "require" }` options directly to `postgres(...)` instead of raw `dsn`.
2. **Overwrite-proof POSIX rotation + restart recovery:** In `apps/web-platform/server/opencode-telemetry-outbox.ts`, scan existing segments at startup to seed `rotationSeq = maxExistingSeq`, reconcile crash-window `(dev, ino)` hardlinks, rotate with `linkSync` + `fsyncDirectory` + `unlinkSync` + `fsyncDirectory` (refusing `EEXIST`), use `lstatSync` to reject symlinks/non-files, and replace `new RegExp` segment matching with static prefix/suffix parsing.
3. **Project all consumed Sentry spans fields & run the full 303-case pin suite:** Append `&field=release&field=user.email&field=user.ip&field=user.id&sort=-timestamp` to the single `URL=` constructor in `cwv-field-rum-9178.sh` and update both the manifest row and the ANSI-C mutation needle in `scripts/sentry-events-dataset-pins.test.sh` (303/303 PASS).
4. **Update legal registers in lockstep with live API proof:** Update DPA Schedule 4 TOM 7 (25 WORM functions / 25 ledgers), TOM 4, TOM 9, and Article 30 Resilience in the same PR so internal registers match live Supabase and Hetzner state.

## Key Insight

- **Never validate a URL with WHATWG `new URL()` and then hand the raw URL string to a non-WHATWG driver (`postgres.js`, `libpq`).** Always construct the driver from explicitly validated structured connection fields (`host`, `port`, `username`, `password`, `database`, `ssl`) after enforcing a strict RFC DNS hostname regex.
- **On POSIX, `renameSync` is destructive overwrite, not create-exclusive.** Use `linkSync` + `fsyncDirectory` + `unlinkSync` + `fsyncDirectory` with startup sequence recovery and crash-window inode reconciliation for durable log/outbox rotation.
- **Whenever a shared Sentry URL constructor changes, run the entire `sentry-events-dataset-pins.test.sh` suite before pushing** — static mutation needles inside the test file can anchor on the exact tail of the `URL=` string.

## Session Errors

1. **`technical-ruling-gate.sh --branch` failed (`bad-ruling-shape`) on initial placeholder technical rows in `decision-challenges.md`** — Recovery: Spawned CTO agent for binding rulings and formatted each cell verbatim as `Ruled by CTO agent, YYYY-MM-DD: <decision> - <rationale>` (`TRG_RC=0`). — **Prevention:** Spawn CTO/CLO for technical rulings during plan/deepen-plan and verify `technical-ruling-gate.sh --branch` immediately before writing implementation code.
2. **`openrouter-dpa-transition-14416.test.sh` `sed` mutant anchors missed indented `exit 2`/`exit 5` and matched `"Milestone 2"` inside Milestone 1 text** — Recovery: Tightened `sed` patterns to match indented lines and the exact `'transition review Milestone 2'` string (`17/17` PASS). — **Prevention:** Verify every mutation test fails on the mutated copy and check `diff` of the mutated script when authoring new mutation suites.
3. **Importing exported helpers from `opencode-capacity-measure.ts` in Vitest invoked `main()`** — Recovery: Guarded CLI execution with `isMainModule` (`fileURLToPath(import.meta.url)`). — **Prevention:** Always guard CLI entrypoints with an explicit main-module check before exporting pure helpers for unit tests.
4. **Live `soleur-dev` seed hit `agent_engine_runs_execution_chk` and `opencode_usage_events_cost_provenance_check` (stranding 1 synthetic reservation)** — Recovery: Switched synthetic run to `execution_kind='routine'` and cost provenance to `'reported'`, then explicitly settled the stranded synthetic reservation (`OPEN_RES_COUNT: 0`). — **Prevention:** Read exact `CHECK` constraints from committed migrations before authoring live-dev benchmark seed queries, and ensure `finally` settles/releases any undispatched reservation.
5. **Cold TLS/SCRAM handshakes inflated initial `soleur-dev` `p99` (`361.391 ms`)** — Recovery: Added 3-connection pool warm-up (`SELECT 1`) and baseline RTT measurement (`p99=344.913 ms`, recorded honestly as `WARN`). — **Prevention:** Always warm connection pools and report baseline `SELECT 1` RTT separately in remote database latency benchmarks.
6. **Synthetic test date `2027-01-15` in `openrouter-cwv-field-rum-14417.test.sh` lay in the future relative to wall-clock `2026-12-23`** — Recovery: Changed synthetic fixture timestamps to past date `2026-12-20` (`31/31` PASS). — **Prevention:** Use past synthetic timestamps when testing historical-window probes so date-order guards behave deterministically.
7. **`test-argv-bearer-sweep.sh` stalled on loopback port-9 curl while a wrapper comment (`--config -`) in `openrouter-cwv-field-rum-14417.sh` caused a real sweep hit** — Recovery: Cancelled stalled run, reworded the comment to remove `--config -`, and verified zero curl-bearer tokens remain. — **Prevention:** Keep `--config -` and curl auth flag examples out of comments in thin wrappers that do not invoke `curl`.
8. **Three pre-CI ratchet misses (`100644` mode on new `.test.sh`, stray `"$1"` in `assert_fixture_dir`, Semgrep `detect-non-literal-regexp`) caught in review round 1** — Recovery: `chmod +x` on both new `.test.sh` files, copied canonical `assert_fixture_dir` verbatim, and replaced `new RegExp` with static prefix/suffix matching. — **Prevention:** Run `followthrough-exec-bit.test.sh`, `fixture-dir-operand-assert.test.sh`, and `review-scan-gate.sh` immediately after creating new shell test suites or TS file-matching code.
9. **WHATWG `new URL()` vs `postgres.js` `parseUrl()` DSN parser differential caught in fix-round 1 security verification** — Recovery: Added `STRICT_DNS_HOSTNAME_RE`, required non-empty username, rejected `sslmode=disable`, and passed explicit validated fields to `postgres({ host, port, username, password, database, ssl })` with 5 regression tests. — **Prevention:** Never pass a raw Postgres DSN string to a driver after validating it with WHATWG `new URL()`; always pass structured validated connection options.
10. **Appending `&field=...&sort=-timestamp` to `cwv-field-rum-9178.sh` broke 1/303 mutation needle (`field=measurements.ttfb"`) in `sentry-events-dataset-pins.test.sh`** — Recovery: Updated the ANSI-C mutation needle to `&field=user.id&sort=-timestamp"` and re-ran the full suite (`303/303` PASS). — **Prevention:** Re-run the full `scripts/sentry-events-dataset-pins.test.sh` suite after any edit to a pinned Sentry `/events/` URL constructor.

## Tags
category: security-issues
module: opencode-dark-prereqs
