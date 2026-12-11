# Tasks — feat-12742-ledger-c4

Plan: `knowledge-base/project/plans/2026-12-02-feat-inngest-archive-stale-apps-op-plan.md` (Ref #12742; build only, never dispatch).

## Phase 0 — Fixture capture (local only)

- [ ] 0.1 Run the pinned `inngest v1.45.1` image locally with two unreachable `--sdk-url` values and one stub SDK.
- [ ] 0.2 Capture: `apps`/`functions` read, `deleteApp` response, `errors` envelope, `app(id:)` on an archived row, `createApp` with a failing ping.
- [ ] 0.3 Check placeholder ids equal `DeterministicAppUUID(url)`; commit synthesized fixtures (or note in the PR body that Docker was unavailable).

## Phase 1 — Tests first (RED)

- [ ] 1.1 `apps/web-platform/infra/inngest-archive-stale-apps.test.sh`: `curl` stub (byte-compares `.query` to literal strings, logs every call at call time, rejects `ByName`), `logger` stub.
- [ ] 1.2 Guard 1 rows 1-13 + harness rows a-d; Guard 3 rows 1-3; Guard 4 rows 1-7; source mutants via `sed` on a scratch copy; declared case + mutant floors.
- [ ] 1.3 Test scenarios 1-14 (dry-run, apply, partial, restore incl. `id_match`, `already_active`, `restore_ids_unexpected`, timeouts).
- [ ] 1.4 Reason-table parity: every `reason=` token appears in the runbook and the suite.
- [ ] 1.5 `cutover-inngest-workflow.test.sh`: `HOOK_IDS`, choices, combined arm, op-to-mode table guard (Guard 2 rows 1-8), transport-site census, `ENV_OPS == CRED_OPS ∪ WEBHOOK_WRITE_OPS`, `_G2_ENV_OPS`, `_G2_LABELS`, `CUTOVER_RESTORE_APP_IDS` env completeness.
- [ ] 1.6 Run both suites; confirm every new case fails.

## Phase 2 — Hook script (GREEN)

- [ ] 2.1 `apps/web-platform/infra/inngest-archive-stale-apps.sh`: EXIT/ERR traps installed before sourcing (carry `rc`, `line`, `DELETED_IDS`), `exec 2>/dev/null` after sourcing, `_gql` always returns 0, no default mode, `hook` field check, mode/ids validation, UUID ids, counts compared in jq only, variables built by `jq --arg`, read/classify/refusals.
- [ ] 2.2 dry-run, apply (re-read-derived archived set on failure), restore (R1/R2/R6; sends the `STALE_URLS` constant; `restore_failed` lists `restored=`/`missing=`), output contract, marker (also on `dependency_missing`), exit 0/1.
- [ ] 2.3 Suite green; `shellcheck` clean.

## Phase 3 — Registration

- [ ] 3.1 `hooks.json.tmpl` (hook + `*_b64` key), `infra-config-apply.sh` FILE_MAP, `infra-config-install.sh` DEST_SPEC, `push-infra-config.sh`.
- [ ] 3.2 `server.tf` triggers (both) + web-2 provisioner/chown/chmod/sha256 lines; `apply-deploy-pipeline-fix.yml` paths.
- [ ] 3.3 `ship-deploy-pipeline-fix-gate.test.ts` + ship `SKILL.md` (trim to keep >= 50 bytes free; no sibling bullet).
- [ ] 3.4 `vector.toml` (3 sites), provisioner-parity waiver, `test-affected-paths.sh`, suite tsvs.
- [ ] 3.5 `inngest-cli-staleness.test.sh` + `-mutation.test.sh` followers, `inngest-cli.provenance.md` rows.
- [ ] 3.6 `preflight-discoverability-test.test.ts` baseline 103 -> 104.
- [ ] 3.7 Run the registration parity suites (AC8).

## Phase 4 — Op wiring

- [ ] 4.1 `cutover-inngest.yml`: options, `restore_app_ids` input, environment ternary, env map, header.
- [ ] 4.2 `scripts/cutover-inngest.sh`: combined arm + `_archive_call` op-to-mode table, payload `{hook, mode, app_ids}`, HTTP `000` on a write op → "state unknown, run the dry-run", canonical HMAC copy (outside the `registry-probe)`…`rearm)` range), notices/errors per plan.
- [ ] 4.3 `02-s2a-hmac.sh` `HM_NCOPY` 19 -> 20; `05-s4-through-guard2-row12.sh` count +1.
- [ ] 4.4 `actionlint`, `shellcheck`, workflow test, `test-infra-privileged-tier-census.sh`.

## Phase 5 — Docs + architecture

- [ ] 5.1 Runbook section: resolve-origin Better Stack read command, dispatch lines, reason table, expected dry-run output verbatim, verification, rollback, lost-public-row re-sync, `deleteAppByName` prohibition, #13371.
- [ ] 5.2 ADR-100 addendum; `model.c4` edge; regenerate `model.likec4.json`; C4 tests.
- [ ] 5.3 `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`.

## Phase 6 — Housekeeping + ship notes

- [ ] 6.1 Confirm `inngest-verify-clean-10390.sh` absent; PR body notes #11381; #10390 audit comment at ship.
- [ ] 6.2 PR body first line: the merge auto-applies the idle hook delivery; `Ref #12742`; no dispatch (AC14).

## Amendment — 2026-12-02 CTO review rulings (Q1-Q5)

The op is forward-only (Q1): the restore items in 1.3, 1.5, 2.2 and 4.1 (restore mode, `id_match`, `already_active`,
`restore_ids_unexpected`, `restore_app_ids`, `CUTOVER_RESTORE_APP_IDS`) were removed, not completed. Rulings:
`decision-challenges.md` section "Review rulings"; plan section "Amendment — CTO review rulings".

- [x] R.1 Remove the restore path (hook, workflow, orchestrator, hooks.json, both suites, runbook, ADR addendum, C4 edge).
- [x] R.2 `_archive_call` points at the runbook reason table (Q2); census owners only for the archive hook (Q3).
- [x] R.3 Runbook step 1 marker check and the HTTP 000 read (Q4); plan P6 and the vector.toml learning bullet corrected.
- [ ] R.4 Follow-up issue to retire the hook after #13371 and a verified run (Q5; filed by the orchestrator).
