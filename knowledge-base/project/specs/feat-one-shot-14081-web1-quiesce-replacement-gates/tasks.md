# Tasks: Non-Destructive Web-1 Quiesce Workflow & Replacement/Recovery/Observability Gates (Ref #14081)

Plan: `knowledge-base/project/plans/2026-12-26-feat-web1-quiesce-replacement-gates-plan.md`
Decisions: `knowledge-base/project/specs/feat-one-shot-14081-web1-quiesce-replacement-gates/decision-challenges.md`

## Phase 1: Multi-Phase Command Manifest Extension (`host_quiesce` & Q/F/R/LB/Verify Allowlists)

- [ ] 1.1 Write failing RED tests in `tests/scripts/test-command-manifest.sh` for `Q4` (`command.kind == "host_quiesce"`, `.github/workflows/web1-host-quiesce.yml`, B2-vs-evidence non-reuse), `Q1`/`Q2`/`IDENTITY_ATTEST`/`VERIFY`/`POST_RELEASE_VERIFY` (`readback_verify`), `Q3`/`LB_REPOINT`/`RESTORE`/`F`/`R` (`terraform_saved_plan_apply`, distinct F-vs-R digests, pre-create `new_server_id == null` + computed server ref on `R`), cross-kind isolation (`host_quiesce` rejected on `terraform_saved_plan_apply`/`readback_verify`/`hostkey_verify`), and unregistered phase (`APEX_UPDATE`/`UNPAUSE`) fail-closed rejection (using zero double-quoted `"web-1"`, zero `10.0.1.10`, synthesized IDs `200000001`+).
- [ ] 1.2 Implement `"host_quiesce"` in `SANCTIONED_COMMAND_KINDS`, closed semantic allowlists for `Q1`/`Q2`/`Q3`/`Q4`/`F`/`R`/`IDENTITY_ATTEST`/`VERIFY`/`LB_REPOINT`/`RESTORE`/`POST_RELEASE_VERIFY`, programmatic `'web-1'` address construction (CTO Ruling T4), and `Q4` B2/evidence cross-binding in `scripts/lib/command-manifest.py`.
- [ ] 1.3 Raise `MIN_CASES` floor proportionally above `107` in `tests/scripts/test-command-manifest.sh` and verify `bash tests/scripts/test-command-manifest.sh` passes GREEN.

## Phase 2: Quiescence, Boundary, Inventory, DSAR & Phase 2.2 Observability Gate Library

- [ ] 2.1 Write failing RED test suite `tests/scripts/test-web1-quiesce-gate.sh` covering:
  - [ ] 2.1.1 ADR-193 self-test, non-tautological `CASES` conservation, `MIN_CASES` floor, `assert_fixture_dir` hygiene, and direct non-subshell `set -euo pipefail + set -T` caller-trap preservation test.
  - [ ] 2.1.2 `web1_quiesce_verify_q1_freeze` (allowing `agent_sessions_live > 0`, rejecting fail-open/exempt/fallback/stale/untracked/low-log-level) and `web1_quiesce_verify_q2_drain` (weights unchanged `old=1, web2=0`, lease census join, zero dirty/lock/pending/backlog).
  - [ ] 2.1.3 `web1_quiesce_verify_boundary` across `B1`–`B5` (sole authorized target binding, non-reusable `bundle_id`/`bundle_sha256`, exact connection-class zero-count table, post-restoration web-2 drain at `B5`, post-R roster/boot-ID join at `B3`/`B4`).
  - [ ] 2.1.4 `web1_quiesce_verify_q4_offhost` (off-host positive controls, writer-stop/sync/unmount/cryptclose/mapper-inactive, actual provider `status="off"`, rejecting ACPI-only, bounded-poll-only, and B2 reuse for F).
  - [ ] 2.1.5 `web1_quiesce_verify_inventory_and_sinks` (exact path/type/size/hash/symlink equality, rejecting "not below baseline", sentinel-before-writers, persistent write-sink mapper backing with zero root-disk fallback, pre-approved B5 release-delta manifest).
  - [ ] 2.1.6 `web1_quiesce_verify_retained_root_disk_and_dsar` (`keep_disk=true` + Art. 5(2) accountability, rejecting D38/secure-erasure claims, DSAR export staging & cross-host erasure reconciler interruption controls).
  - [ ] 2.1.7 `web1_quiesce_verify_observability_coverage` (all 13 Phase 2.2 replacement signals requiring existing-reader extension + no-SSH + synthetic positive-control detection and readback, emitting `uncovered=HOLD` on any gap).
  - [ ] 2.1.8 `web1_quiesce_verify_live_freeze_containment` (rejecting all `status != "completed"` and freeze-boundary-spanning runs) and `web1_quiesce_grade_q4_bundle` monotonic chronology + `cmp -s`-verified library-copy mutation controls.
- [ ] 2.2 Implement `tests/scripts/lib/web1-quiesce-gate.sh` (zero `local plan_json`, zero `trap ... RETURN`, Python `TemporaryDirectory()` / subshell `() ( ... trap ... EXIT )`, xtrace rc 78, zero double-quoted `"web-1"` or `10.0.1.10`).
- [ ] 2.3 Verify `bash tests/scripts/test-web1-quiesce-gate.sh` and `scripts/lint-trap-tempfile-ownership.py --check-highwater` pass GREEN.

## Phase 3: Opt-In Web-1 Replacement, Birth-Recovery, Stock-Evidence & LB-Transition Gates (Existing Batteries)

- [ ] 3.1 Extend `tests/scripts/test-web-host-replace-gate.sh` (RED) and `tests/scripts/lib/web-host-replace-gate.sh` (GREEN):
  - [ ] 3.1.1 Leave generic `web_host_replace_gate` and all existing constants/`allow` defs untouched (zero `plan_gate_assert_readable` additions, preserving `#7044` `EXPECTED_EXCLUSIONS` and `terraform-target-parity.test.ts`).
  - [ ] 3.1.2 Implement and test `web1_replace_gate_phase_f`, `web1_replace_gate_phase_r` (including Terraform 1.10 nested empty `after_unknown` skeleton must-PASS fixture), and `web1_recovery_classify` (all 21 canonical phases, 12 failure/recovery classes, entire-dispatch termination, unknown→HOLD) + `cmp -s` library-copy mutation controls; raise `CASES_FLOOR` proportionally above `125` while preserving `cases == passes + fails`.
- [ ] 3.2 Extend `tests/scripts/test-web-host-birth-gate.sh` (RED) and `tests/scripts/lib/web-host-birth-gate.sh` (GREEN):
  - [ ] 3.2.1 Leave generic `web_host_birth_gate` and existing constants/`allow` defs untouched (generic `web-1` birth stays refused outright).
  - [ ] 3.2.2 Implement and test `web1_birth_gate_recovery_absent_create` (calling `plan_gate_assert_readable` + `plan_gate_assert_classifiable`) with complete fresh live inventory, unassigned protected volume, coherent post-prerequisite tuple, Q/F-equivalent proof, attempt-1 prior-run linkage, and `cmp -s` mutation controls; raise assertion floor proportionally above `58`.
- [ ] 3.3 Extend `tests/scripts/test-stock-preflight-gate.sh` (RED) and `tests/scripts/lib/stock-preflight-gate.sh` (GREEN):
  - [ ] 3.3.1 Leave all existing functions untouched (preserving `#7044` `EXPECTED_EXCLUSIONS`).
  - [ ] 3.3.2 Implement and test `stock_preflight_web1_evidence_gate` reusing `_stock_fetch`/`stock_preflight` seam for exact stock freshness, placement-group membership/capacity, sole-copy volume attachment/protection, and recovery class reporting; raise `MIN_ASSERTIONS` proportionally above `389` while keeping `SUITE_DONE=1`.
- [ ] 3.4 Extend `tests/scripts/test-cf-lb-overlay-gate.sh` (RED) and `tests/scripts/lib/cf-lb-overlay-gate.sh` (GREEN):
  - [ ] 3.4.1 Leave all existing functions untouched.
  - [ ] 3.4.2 Implement and test `cf_lb_gate_web1_replacement_transition` (calling `plan_gate_assert_readable` + `plan_gate_assert_classifiable`) for `Q3`, `LB_REPOINT`, and `RESTORE` (B1/B3/B4 non-reuse, retained healthy web-2 fallback, active-LB precedence without LB disable, stale-apex and loss-of-precedence aborts); raise `checks` floor proportionally above `566`.

## Phase 4: Sanctioned Manual-Only Q4 Quiescence Workflow (`.github/workflows/web1-host-quiesce.yml`)

- [ ] 4.1 Write failing RED test suite `tests/scripts/test-web1-host-quiesce-workflow.sh` (PyYAML structural assertions, `workflow_dispatch`-only trigger, AP-024 read-only `preview` vs reviewer-gated read-only `verify`, zero Terraform/SSH/TOFU/Doppler/write credentials, `--expected-kind host_quiesce`, `refs/heads/main`, `run_attempt == 1`, verbatim `confirm_manifest_sha256`, `per_page=100` freeze containment, `if: always()` scratch shredding, byte ceiling, ADR-193 conservation, and `cmp -s` workflow mutation controls).
- [ ] 4.2 Author `.github/workflows/web1-host-quiesce.yml` mirroring Vehicle #5's AP-024 architecture with pinned `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1`.
- [ ] 4.3 Verify `bash tests/scripts/test-web1-host-quiesce-workflow.sh` passes GREEN.

## Phase 5: Repo-Wide CI Registrations, Baseline Update & Verification

- [ ] 5.1 Register `.github/workflows/web1-host-quiesce.yml`, `tests/scripts/lib/web1-quiesce-gate.sh`, `tests/scripts/test-web1-quiesce-gate.sh`, and `tests/scripts/test-web1-host-quiesce-workflow.sh` in `.github/workflows/infra-validation.yml` (`pull_request.paths`), `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv` (`1723\tfloor`), and `scripts/suite-shard-legs.tsv` (leg `8`).
- [ ] 5.2 Bump `BASELINE_DECLARED_PROBES` from `130` to `131` in `plugins/soleur/test/preflight-discoverability-test.test.ts` with exact PLACEMENT/TRUTH/NO-SUBSTITUTE provenance comment for this plan's Better Stack Logs probe.
- [ ] 5.3 Run all 25 AC8 affected verification suites (including `web-hosts-generic.test.sh`, `test-plan-gate-preamble.sh`, `test-no-tofu-ssh.sh`, `test-infra-privileged-tier-census.sh`, `jump-flip-preflight.test.sh`, `terraform-target-parity.test.ts`, `r2-p4-fence.test.sh`, `workflow-file-size.test.ts`, `check-workflow-duplicate-keys.py`, `lint-actions-event-policy.py`, `lint-shell-trace-credential-refusal.test.sh`, `lint-trap-tempfile-ownership.test.sh`, `lint-orphan-test-suites.sh`, `scripts-shard-totality.test.sh`, `preflight-discoverability-test.test.ts`, `lint-guard-contract.py`, `lint-infra-no-human-steps.py --changed`, `technical-ruling-gate.sh --branch`), confirm AC10 zero-touch diff boundary, and confirm CI's required `test` check on the pushed head passes GREEN.
