---
date: 2026-12-24
category: test-failures
tags: [inngest, rehearsal, better-stack, json-dumps, test-fixtures, adr-286]
issue: 13777
pr: 14633
---

# Inngest Phase-A Control Deadlock & Python `json.dumps` Compact-JSON Fixture Drop

## Problem

1. During the first live Ubuntu 26.04 `inngest-provision-rehearsal.yml` run (`51547599490`, `#13777`), every real Phase-A check passed (`no bootstrap-done`, `provision-unit-armed`, 3 distinct `provision-attempt-start` attempts, NIC-absent `n=11`, zero `'Failed to start'`, zero `stage=unpointed_raw_refused`), yet `cap_a` timed out after 20 minutes waiting on `SOLEUR_SYSTEMD_JOURNALD_CONTROL` (`SYSLOG_IDENTIFIER=systemd`).
2. During PR `#14633` review-fix round 1 (`bd8069d751`), replacing hand-escaped `printf` strings in `r-ctrlforge.json` with Python `json.dumps({...})` silently caused `bs-stub.py` to drop forgery rows `(iv)` and `(vi)` while the negative test stayed green (`rc=2`).

## Root Cause

1. **Synthetic fixture masked unit lifecycle:** `inngest-server-probe.service` (sole emitter of `SOLEUR_SYSTEMD_JOURNALD_CONTROL`) and `vector.service` (journald shipper) are installed only by `inngest-bootstrap.sh` (`PROBESCRIPTEOF` / `VECTOREOF`) during **Phase B** after private NIC attach — never by `cloud-init-inngest.yml` during Phase A. PR `#10128` had added `systemd_path_check` to `phase-a` and manually injected `$CTRL_ROW` into every `phase-a` unit test fixture, hiding the live deadlock until the first post-`#10128` `dry_run=false` run.
2. **Default `json.dumps` whitespace broke compact-JSON SQL filter:** `inngest-provision-rehearsal-capture.sh` filters rows with `position(raw, '"host":"<HOST>"') > 0` (no space after `:`), which `bs-stub.py` enforces literally. Python's `json.dumps` defaults to `separators=(", ", ": ")`, emitting `'"host": "<HOST>"'` so `bs-stub.py` filtered out both rows before `count_systemd_path_control` ran. The fixture round-trip guard checked `host in raw` instead of `f'"host":"{host}"' in raw`.

## Solution

- Removed `systemd_path_check` from `phase-a` and made `inngest_failed_check` `violation-only` in `phase-a` (emitting an `info:` deferral note instead of a vacuous `PASS: zero 'Failed to start'`, per ADR-286 Decision §2 / CTO Item 1C).
- Bound `phase-b` `systemd_path_check` to `--since`-scoped `$HOST_ROWS` (deleting obsolete `CONTROL_SQL` / `fetch_control_rows`, closing a same-run-id re-run cross-attempt leak per CTO Item 2B) and kept `post-reboot` bound to `$POST_ROWS`.
- Passed `separators=(",", ":")` to `json.dumps` in `r-ctrlforge.json`, tightened the round-trip guard to assert `f'"host":"{host}"' in raw`, and mutation-verified row `(vi)` (`"SYSLOG_IDENTIFIER": "doppler\nsystemd"`) kills the line-oriented `jq`/`grep` regression (`rc=1`).
- Tracked two verified latent Phase-B live-rehearsal blockers (`rehearsal.tf` missing `INNGEST_TLS_KEY`/`INNGEST_TLS_CERT` + Phase-A `soleur-inngest-provision.service` backfill collision) in `#14638` prior to re-dispatching live `#13777` rehearsals.

## Prevention

- Never inject a Phase-B-only runtime artifact (`$CTRL_ROW` emitted by post-bootstrap units) into Phase-A unit fixtures; mirror actual unit installation boundaries.
- Whenever generating compact-JSON fixtures filtered by exact substring SQL predicates (`"key":"val"`), pass `separators=(",", ":")` to `json.dumps` and assert the exact SQL predicate substring in the fixture's round-trip guard.
