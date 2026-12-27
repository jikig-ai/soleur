# Tasks: paused Better Stack heartbeat for the factory runner (F23, #14504 part 1)

Plan: `knowledge-base/project/plans/2026-12-22-feat-factory-runner-stg-heartbeat-plan.md`
Lane: cross-domain (spec lacks `lane:`; TR2 fail-closed default). PR body: `Ref #14504`, never `Closes`.
Binding: no `terraform plan`/`apply` against real state, no Doppler reads, no host creation; the #14503
holds stand.

## Phase 1 — Guards first (RED)

- [x] 1.1 In `apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh`, before the case floor, add
  `heartbeat: tf name equals the scripts' literal`: brace-bounded, comment-stripped
  `factory_runner_stg` block of `apps/web-platform/infra/factory-runner-heartbeat.tf`; quoted literal
  `name` equals `create-betterstack-source.sh` `NAME=`; body carries `paused = true` and
  `ignore_changes = [paused]`; empty or non-literal extraction is RED.
- [x] 1.2 Add `heartbeat: never on the per-merge arm list`: comment-stripped `arm-heartbeats.sh` has no
  `factory_runner_stg` / `soleur-factory-runner-stg` line; missing or empty file is RED.
- [x] 1.3 Raise `RS_MIN_CASES` 262 → 264 (baseline measured `262 passed`; two rows → 264; re-measure
  and record before/after). Reuse `seo-redirect-monitors.test.sh` ~80-117 `strip_comments`/`hcl_block`
  (plan Phase 1 deepen sketch); suite is `set -uo pipefail`, `check` `eval`s its 2nd arg.
- [x] 1.4 Run `bash apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh`: name row RED (file
  absent), arm-list row GREEN.
- [x] 1.5 Drive Guard 1 mutations 2-4 once against the existing fixtures (~417, ~423, ~443, ~525-533);
  deepen measured all three RED (17 rows / ~417+~423 / ~443); re-confirm and record.

## Phase 2 — Resource (GREEN)

- [x] 2.1 Create `apps/web-platform/infra/factory-runner-heartbeat.tf` (header comment incl. the
  decommission `-target` order; resource block exactly as the plan's Phase 2 step 4).
- [x] 2.2 Add `-target=betteruptime_heartbeat.factory_runner_stg \` after
  `-target=doppler_secret.git_data_host_heartbeat_url_prd \` in the bridge-less plan step of
  `.github/workflows/apply-web-platform-infra.yml`.

## Phase 3 — Manifest row

- [x] 3.1 Append the `factory_runner_stg` row to `MANIFEST` in `plugins/soleur/lib/heartbeat-manifest.ts`:
  `external-probe`, `paused: true`, `feeder: { kind: "none", url_secret: null, tracking_issue: 14504 }`,
  no `arming_pending`, CTO R1 `exempt_reason` (never "Not dedicated-host-boot").

## Phase 4 — Registry, ratchet, runbook

- [x] 4.1 `scripts/lib/test-affected-paths.sh`: register `factory-runner-heartbeat.tf` and
  `arm-heartbeats.sh` in `AFFECTED_APPS_FACTORY_ORCHESTRATOR_INFRA_SCRIPTS_RUNNER_SCRIPTS_TEST_SH_PATHS`.
- [x] 4.2 Register `factory-runner-heartbeat.tf` in `AFFECTED_PLUGINS_SOLEUR_PATHS` too (measured: an edit
  to only that file selects `plugins/soleur` = 0 and `runner-scripts.test.sh` = 0 today). Then
  `bash scripts/test-all.sh --print-selection --paths=<the .tf>` and `--paths=<arm-heartbeats.sh>` must
  print `1` for the expected suites (pre-pass ~765 s locally; no short timeout).
- [x] 4.3 `plugins/soleur/test/preflight-discoverability-test.test.ts`: re-measure G1 against the merge
  base, bump `BASELINE_DECLARED_PROBES` by 1 with the PLACEMENT / TRUTH / NO SUBSTITUTE comment.
- [x] 4.4 Runbook `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`
  §3.4: one sentence after the `--arm-one` block naming the A3 flip PR and its three evidence reads.

## Phase 5 — Verification (credential-free, no state)

- [x] 5.1 Terraform 1.10.5 (`~/.local/share/mise/installs/terraform/1.10.5/terraform`), private
  `TF_DATA_DIR` + `TF_PLUGIN_CACHE_DIR`: `init -backend=false -input=false`, `validate`, `fmt -check` on
  the new file.
- [x] 5.2 `bash scripts/test-all.sh --print-selection`: both parity suites and `runner-scripts.test.sh`
  selected.
- [ ] 5.3 (ship: run by ship Phase 4 under sibling contention; verdict recorded in the PR #14530 Test plan) `bash scripts/test-all.sh --affected` once; record wall time. Heavy member:
  `terraform-target-parity.test.ts`, last measured 155 s (2026-12-22, local, under load; B10/M15d hit
  the 5000 ms per-test timeout on the unchanged tree; re-run alone on an idle machine before calling
  it a regression).
- [x] 5.4 (ship 2026-12-22: encryption posture PASS, c4 parity PASS, shellcheck 0.9.0 finding set identical to origin/main; the ratchet lane passed at the ready step: 17 members, red=0, as reported in #14550) `python3 scripts/lint-encryption-posture.py`, `bash plugins/soleur/test/c4-count-parity.test.sh`,
  `bash scripts/pre-push-ratchet-lane.sh`,
  `mise x shellcheck@0.9.0 -- shellcheck apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh`.
- [x] 5.5 Drive Guard 1 and Guard 2 mutation rows once each; record results in
  `knowledge-base/project/specs/feat-one-shot-14504-factory-runner-heartbeat/mutation-results.md`.
- [x] 5.6 `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/arm-heartbeats.sh apps/factory-runner/`
  and confirm neither parity suite is in `git diff --name-only origin/main...HEAD`.
- [ ] 5.7 CI's required `test` check on the pushed head.

## Phase 6 — Ship

- [x] 6.1 PR body: merge effects in the first lines (one paused heartbeat; routine release run),
  `Ref #14504`, `## Changelog`, nothing applied/armed/provisioned by this PR.
- [x] 6.2 Add the unticked A3 flip checklist item to #14504's issue body (plan Phase 5 step 13).
