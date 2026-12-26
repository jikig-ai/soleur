---
title: "feat(infra): implement non-destructive web-1 quiesce workflow and replacement/recovery/observability gates (Ref #14081)"
type: feat
date: 2026-12-26
slug: feat-web1-quiesce-replacement-gates
branch: feat-one-shot-14081-web1-quiesce-replacement-gates
issue: 14081
refs: [14081, 14565, 14575, 14592, 14684, 14743]
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Implement Non-Destructive Web-1 Quiesce Workflow & Replacement/Recovery/Observability Gates (Ref #14081)

## Enhancement Summary

**Deepened on:** 2026-12-26
**Verification passes completed:** Live GitHub issue/PR & collision precheck (`#14081`, `#14743`, `#14408`, `#14414`, `#14565`, `#14575`, `#14592`, `#14684`); CTO technical rulings T1–T4 verified against `origin/main` file:line anchors and persisted in `decision-challenges.md`; exact `origin/main` existence verification for all 16 `Files to Edit` and absence check for all 4 `Files to Create`; exact anti-vacuity floor audit across all 5 extended batteries (`test-command-manifest.sh` `MIN_CASES=107`, `test-web-host-replace-gate.sh` `CASES_FLOOR=125`, `test-web-host-birth-gate.sh` floor `58`, `test-stock-preflight-gate.sh` `MIN_ASSERTIONS=389` + `SUITE_DONE=1`, `test-cf-lb-overlay-gate.sh` floor `566`); live verification of all repo-wide CI censuses (`BASELINE_DECLARED_PROBES = 130` at `preflight-discoverability-test.test.ts:3348`, `web-hosts-generic.test.sh` `292 <= 292` and `437 <= 437`, `test-plan-gate-preamble.sh` `EXPECTED_EXCLUSIONS`, `jump-flip-preflight.test.sh` `F7_WANT == 13`, `terraform-target-parity.test.ts` regex pins, `c4-count-parity.test.sh` 13/13); exact 40-char `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1` pin check; mechanical `lint-guard-contract.py`, `lint-infra-no-human-steps.py`, `technical-ruling-gate.sh --branch`, PAT-regex (Phase 4.8), `probe-verb-gate.sh` (Phase 4.7), and active AGENTS.md rule-ID checks.

## Overview

This plan implements the **non-destructive Vehicle #2 prerequisite** for Epic `#14081` (`Ref #14081` — **NEVER `Closes #14081`**), covering Phase 2.1–2.2 of the controlling master replacement plan (`2026-12-19-feat-web1-immutable-replacement-plan.md`), following the non-destructive prerequisite precedent established on `origin/main` by merged Vehicle #4 (PR `#14592`, `.github/workflows/web1-mgmt-failover.yml`) and merged Vehicle #5 (PR `#14684`, `.github/workflows/web1-hostkey-capture.yml`).

It delivers five cohesive, strictly non-destructive components with synthesized fixtures only and zero production dispatch:

1. **Multi-phase command manifest extension with strict kind isolation (`scripts/lib/command-manifest.py` + `tests/scripts/test-command-manifest.sh`):** Per CTO Ruling T1, add `"host_quiesce"` to `SANCTIONED_COMMAND_KINDS` exclusively for `Q4` on `.github/workflows/web1-host-quiesce.yml` (pinned via `--expected-kind host_quiesce`, isolated from `terraform_saved_plan_apply`, `readback_verify`, and `hostkey_verify`), and register closed semantic allowlists for `Q1`, `Q2`, `Q3`, `Q4`, `F`, `R` (`identity_phase == "pre_create"`, `new_server_id == null`, computed server ref built programmatically without literal double-quoted `"web-1"`), `IDENTITY_ATTEST`, `VERIFY`, `LB_REPOINT`, `RESTORE`, and `POST_RELEASE_VERIFY` while keeping `APEX_UPDATE`, `DEPLOY_FAILBACK`, `FINAL_RELEASE`, `UNPAUSE`, and `LISTENER_HANDOFF` fail-closed.
2. **Fail-closed quiescence, boundary, inventory, DSAR, and Phase 2.2 observability gate library (`tests/scripts/lib/web1-quiesce-gate.sh` + `tests/scripts/test-web1-quiesce-gate.sh`):** Grades Q1 continuous fail-closed freeze/pause (without requiring `agent_sessions_live == 0`), Q2 write-capable drain with weights unchanged, all five non-reusable evidence boundaries (`B1`–`B5`) and exact connection-class zero-count tables (including `SOLEUR_HOST_ROSTER` + `worktree_write_lease` + `host_identity` boot-source/`boot_id`/server-ID joins and post-restoration web-2 drain), Q4 off-host quiescence / sync / unmount / cryptclose / mountpoint-mapper-inactive / actual provider `status="off"` proof, exact pre/post inventory + persistent write-sink census (zero root-disk fallback) + pre-approved release-delta comparison, retained root-disk (`keep_disk=true`) + Art. 5(2) accountability, DSAR/erasure continuity interruption controls, Phase 2.2 signal-to-existing-reader + synthetic no-SSH positive-control coverage (`uncovered=HOLD` whenever detection or readback is missing), and live GitHub API freeze-window release/apply containment.
3. **Opt-in web-1 Q/F/R, absent-create recovery, stock/placement/attachment evidence, and LB-transition gates folded into the existing gate libraries & batteries (zero parallel recovery suite, zero generic collector):** Per CTO Ruling T3 and the controlling plan Cut List, leave generic `web_host_replace_gate` and `web_host_birth_gate` (and all existing allow-sets and `web-1` by-name refusals) **100% untouched**, and add dedicated opt-in functions into the four existing gate libraries (`tests/scripts/lib/web-host-replace-gate.sh`, `tests/scripts/lib/web-host-birth-gate.sh`, `tests/scripts/lib/stock-preflight-gate.sh`, `tests/scripts/lib/cf-lb-overlay-gate.sh`) tested inside their existing batteries (`test-web-host-replace-gate.sh`, `test-web-host-birth-gate.sh`, `test-stock-preflight-gate.sh`, `test-cf-lb-overlay-gate.sh`).
4. **Sanctioned manual-only Q4 quiescence workflow (`.github/workflows/web1-host-quiesce.yml` + `tests/scripts/test-web1-host-quiesce-workflow.sh`):** Per CTO Ruling T2, `workflow_dispatch` ONLY (zero `push`, `schedule`, `pull_request`, `pull_request_target`, or `workflow_run`), separating credential-free read-only `preview` from independently reviewer-gated read-only `verify` (`environment: web-platform-infra-apply`, `permissions: { contents: read, pull-requests: read, actions: read }`, zero `infra-credentials`/Doppler/Terraform/SSH/write credentials, `--expected-kind host_quiesce`, `refs/heads/main`, `run_attempt == 1`, verbatim `confirm_manifest_sha256`, continuous read-only GitHub API freeze containment, and `if: always()` temp-file shredding). Live guest-shutdown actuation remains HOLD until AC2 exact-tuple proof and separate production authorization.
5. **Complete repo-wide CI census registrations:** Exact registrations in `.github/workflows/infra-validation.yml`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, and `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` `130 → 131` during work phase), while keeping `web-hosts-generic.test.sh` (`292 <= 292`, `437 <= 437`), `test-plan-gate-preamble.sh` (`EXPECTED_EXCLUSIONS`), `terraform-target-parity.test.ts`, `r2-p4-fence.test.sh`, `test-infra-privileged-tier-census.sh`, and `jump-flip-preflight.test.sh` (`F7_WANT == 13`) green without edits.

**Strict Non-Goals & Touch Exclusions:** This PR MUST NOT edit `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/web-platform-release.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, `docs/legal/**`, `scripts/encryption-posture-ledger.json`, or runtime `plugins/soleur/` (only the 1-line `BASELINE_DECLARED_PROBES` baseline metadata bump in `plugins/soleur/test/preflight-discoverability-test.test.ts` during implementation). It MUST NOT create a parallel `tests/scripts/test-web1-replacement-recovery.sh` or any generic collector or persistent evidence store. Merging this PR triggers ZERO `apply-web-platform-infra.yml` push applies and ZERO `web-platform-release.yml` deploys. All live cloud/production mutations remain on HOLD; all test fixtures are 100% synthesized (`200000001`+ server IDs, `300000001`+ volume IDs, `400000001`+ placement group IDs, `500000001`+ retained root-disk IDs, `10.0.1.12` private IP, RFC 5737 public IPs, `@example.com` emails, zero double-quoted `"web-1"` in added non-markdown files).

## Research Insights

### Premise Validation

- **Live GitHub issue & PR checks (2026-12-26):**
  - `#14081` is `OPEN` (`infra(security): TLS for web-host peer deploy fan-out (:9000 deploy-peer / deploy-status) and narrow webhook.service to 127.0.0.1:9000`). This prerequisite cites `Ref #14081` only (never `Closes #14081`).
  - Draft PR `#14743` is `OPEN` (`WIP: feat-one-shot-14081-web1-quiesce-replacement-gates`) for this branch.
  - Collision precheck (`collision-precheck.sh 14081`) surfaced `#14743` (this branch), `#14408` (later listener/records draft, semantic-rebase HOLD), and `#14414` (master replacement plan draft). Zero file overlap exists with `#14408` or any `apps/web-platform/infra/**` branch.
  - Prerequisite vehicles already merged on `origin/main`: Vehicle #1 `#14419` (PR `#14575`, `ADR-353`), Vehicle #3 `web1-freeze-admission-prerequisite` (PR `#14565`), Vehicle #4 `web1-mgmt-failover.yml` (PR `#14592`), and Vehicle #5 `web1-hostkey-capture.yml` (PR `#14684`).
- **Existing gate & manifest infrastructure verified on `origin/main` (2026-12-26):**
  - `scripts/lib/command-manifest.py` already enumerates all 21 `CANONICAL_PHASES` (`MGMT_SSH`..`LISTENER_HANDOFF`), defines `SANCTIONED_COMMAND_KINDS = frozenset({"terraform_saved_plan_apply", "readback_verify", "hostkey_verify"})`, implements RFC 8785 (JCS) canonicalization, strict pre-parse validation, `soleur.identity_attestation.v1` validation, `--expected-kind`, `--attestation-file`, `--evidence-file`, `--graded-plan-sha256`, and `--applied-plan-sha256`, and currently fails closed on `Q1`..`R`..`POST_RELEASE_VERIFY` in `check_semantic_allowlist`.
  - `tests/scripts/lib/web-host-replace-gate.sh` (552 lines) exports `web_host_replace_gate` with `_WEB_HOST_REPLACE_LUKS_PINNED_KEY="web-1"`, `_WEB_HOST_REPLACE_LUKS_ARMS_KEY="web-1"`, `def allow($k)`, and `def allow_arms` — all statically pinned by `plugins/soleur/test/terraform-target-parity.test.ts:4417-4486`.
  - `tests/scripts/lib/web-host-birth-gate.sh` (363 lines) exports `web_host_birth_gate` with `_WEB_HOST_BIRTH_LUKS_PINNED_KEY="web-1"` and `def allow($k)`, sourcing `plan-gate-preamble.sh`.
  - `tests/scripts/lib/stock-preflight-gate.sh` (645 lines) exports `_stock_fetch`, `stock_preflight`, `stock_preflight_gate`, `stock_abort_closing`, and `stock_recovery_report`.
  - `tests/scripts/lib/cf-lb-overlay-gate.sh` (904 lines) exports `cf_lb_gate_lb_enabled`, `cf_lb_gate_arm_allowed`, `cf_lb_gate_record`, `cf_lb_gate_overlay`, `cf_lb_gate_teardown`, `cf_lb_gate_ga`, `cf_lb_gate_ga_monitor_update`, `cf_lb_gate_ga_monitor_https`, and `cf_lb_gate_ga_pool_update`, sourcing `plan-gate-preamble.sh`.
- **Live repo-wide CI census baselines verified on `origin/main` (2026-12-26):**
  - `plugins/soleur/test/preflight-discoverability-test.test.ts:3348` pins `BASELINE_DECLARED_PROBES = 130`. Adding this plan's genuine `credentials_required:` Better Stack Logs probe requires bumping `130 → 131` during work phase.
  - `tests/scripts/test-plan-gate-preamble.sh:324-339` pins `EXPECTED_EXCLUSIONS` to exact `stock-preflight-gate.sh` and `web-host-replace-gate.sh` (`#7044`), while requiring every other `tests/scripts/lib/*gate*.sh` containing `local plan_json` to invoke `plan_gate_assert_readable`.
  - `apps/web-platform/infra/web-hosts-generic.test.sh:328-338` enforces `IP_CEIL=292` (currently `292 <= 292`) for `10\.0\.1\.10([^0-9]|$)` and `KEY_CEIL=437` (currently `437 <= 437`) for literal double-quoted `"web-1"` across all git-tracked non-markdown files (0 headroom!).
  - `scripts/jump-flip-preflight.test.sh:1069` pins `F7_WANT` at 13 workflows; `web1-host-quiesce.yml` runs zero `cf-tunnel-ssh-bridge`, zero `terraform`, and per-run concurrency, leaving F7 untouched at 13.
  - Existing battery anti-vacuity floors verified on `origin/main`: `tests/scripts/test-command-manifest.sh` (`MIN_CASES=107`), `tests/scripts/test-web-host-replace-gate.sh` (`CASES_FLOOR=125` with exact `cases == passes + fails` conservation), `tests/scripts/test-web-host-birth-gate.sh` (floor `58`), `tests/scripts/test-stock-preflight-gate.sh` (`MIN_ASSERTIONS=389` with `SUITE_DONE=1` EXIT-trap completion sentinel), and `tests/scripts/test-cf-lb-overlay-gate.sh` (floor `566`). Every extended battery raises its floor proportionally alongside its new cases.
  - `plugins/soleur/test/c4-count-parity.test.sh` passes 13/13 on `origin/main` with zero C4 impact.
  - `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1` verified as exact 40-char SHA in active use across `.github/workflows/web1-mgmt-failover.yml` and `.github/workflows/web1-hostkey-capture.yml`.
- **Institutional learnings applied:**
  - `2026-12-25-web1-hostkey-subshell-trap-hcl-heredoc-and-live-readback.md`: zero `trap ... RETURN` in sourced shell libraries (use Python `tempfile.TemporaryDirectory()` or subshell function `fn() ( ... trap ... EXIT )` with direct non-subshell `set -euo pipefail + set -T` caller-trap regression test); model GitHub Actions freeze-window exclusion as `status != "completed"` OR `max(created_at, updated_at) >= freeze_start_dt` (non-skipped) with `per_page=100`; use `assert_fixture_dir "$dest"`, `10.0.1.12`, single-quoted `'web-1'`, and synthesized IDs `200000001`+.
  - `2026-12-23-web1-mgmt-failover-plan-gate-and-manifest-kind-pins.md`: strict `--expected-kind` pinning on every workflow grade call; `bash -c 'case "$-" in *x*) exit 78 ;; esac; set -euo pipefail; ...'`; recursive leaf traversal (`.. | select(. == true)`) for Terraform 1.10 nested empty `after_unknown` skeletons; ADR-193 non-tautological `CASES` conservation outside `pass()`/`fail()`.

### Property List

- **P1 — Multi-phase command manifest & kind isolation:** `scripts/lib/command-manifest.py` isolates `Q4` on `.github/workflows/web1-host-quiesce.yml` under dedicated `command.kind == "host_quiesce"` (`--expected-kind host_quiesce`), enforces closed semantic allowlists for `Q1`/`Q2`/`Q3`/`Q4`/`F`/`R`/`IDENTITY_ATTEST`/`VERIFY`/`LB_REPOINT`/`RESTORE`/`POST_RELEASE_VERIFY` with distinct F-vs-R RFC 8785 digests, pre-create `new_server_id == null` + computed server ref on `R`, non-reusable boundary SHA-256 pins, and zero direct guest/vendor argv.
- **P2 — Fail-closed Q1–Q4 quiescence, B1–B5 non-reusable boundaries, inventory/write-sink, retained-root-disk, and DSAR continuity gates:** `tests/scripts/lib/web1-quiesce-gate.sh` enforces Q1 continuous fail-closed freeze without requiring `agent_sessions_live == 0`, Q2 drain with weights unchanged, exact B1–B5 connection-class zero-count tables and single-mutation bundle non-reuse, Q4 off-host writer-stop/sync/unmount/cryptclose/mapper-inactive/actual-`status="off"` controls (refusing ACPI-only or B2 reuse for F), exact pre/post and release-delta inventory + persistent write-sink mapper backing (zero root-disk fallback), `keep_disk=true` retained-root-disk/Art. 5(2) accountability, DSAR/erasure continuity interruption controls, and live GitHub API freeze-window containment.
- **P3 — Phase 2.2 observability signal-coverage gate (`uncovered=HOLD`):** `web1_quiesce_verify_observability_coverage` grades every required replacement signal against existing-reader extension (zero generic collector, zero new persistent store, zero alert-SQL change), no-SSH path, and synthetic positive-control detection + readback, emitting `uncovered=HOLD` whenever any signal is missing or incomplete.
- **P4 — Opt-in web-1 F/R, recovery classification, absent-create, stock/placement/attachment, and LB-transition gates in existing libraries with zero generic regressions:** Generic `web_host_replace_gate` and `web_host_birth_gate` continue refusing `web-1` outright; opt-in functions in `web-host-replace-gate.sh`, `web-host-birth-gate.sh`, `stock-preflight-gate.sh`, and `cf-lb-overlay-gate.sh` grade F singleton detach, R 4-member replacement + create-time placement + `automount=false`, canonical 21-phase recovery classification + entire-dispatch termination, absent-create recovery, exact stock/placement/volume freshness, and Q3/LB_REPOINT/RESTORE transitions — all tested inside the existing batteries with synthesized fixtures only.
- **P5 — AP-024 read-only manual Q4 workflow & repo-wide invariant compliance:** `.github/workflows/web1-host-quiesce.yml` triggers exclusively on `workflow_dispatch`, separates credential-free `preview` from reviewer-gated read-only `verify` (`environment: web-platform-infra-apply`, zero write/Terraform/SSH/Doppler credentials, `--expected-kind host_quiesce`, `refs/heads/main`, `run_attempt == 1`, verbatim `confirm_manifest_sha256`, `if: always()` scratch shredding), and satisfies all 16+ repo-wide CI censuses with zero edits under `apps/web-platform/infra/**`.

### Cut List

- **Creating a parallel `tests/scripts/test-web1-replacement-recovery.sh` suite or generic collector → P3/P4:** cut per controlling plan Cut List; recovery, Q/F/R, placement, stock, and LB cases fold into existing `test-web-host-replace-gate.sh`, `test-web-host-birth-gate.sh`, `test-stock-preflight-gate.sh`, and `test-cf-lb-overlay-gate.sh` batteries plus dedicated `test-web1-quiesce-gate.sh` / `test-web1-host-quiesce-workflow.sh`.
- **Relaxing generic `web_host_replace_gate` or `web_host_birth_gate` `web-1` by-name refusals → P4:** cut per CTO Ruling T3; live `apply-web-platform-infra.yml` invokes both functions directly, so they remain 100% untouched while opt-in `web1_*` functions carry the new replacement/recovery contracts.
- **Adding live Tier-B SSH/Hetzner shutdown actuation or Terraform steps to `.github/workflows/web1-host-quiesce.yml` → P5:** cut per CTO Ruling T2 and the 2026-12-22 governance HOLD on live cloud/production mutations; `web1-host-quiesce.yml` ships AP-024 read-only `preview` + reviewer-gated read-only `verify` only.
- **Editing `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/web-platform-release.yml`, `destroy-guard-filter-web-platform.jq`, `apply-refusals.sh`, `docs/legal/**`, or `scripts/encryption-posture-ledger.json` → P5:** cut by hard non-destructive Vehicle #2 scope boundary (zero push-apply triggers on merge).
- **Retrofitting `web-host-replace-gate.sh` or `stock-preflight-gate.sh` onto `plan-gate-preamble.sh` → P4:** cut per CTO Ruling T3; `#7044` tracks `EXPECTED_EXCLUSIONS` in `tests/scripts/test-plan-gate-preamble.sh` separately, so adding `plan_gate_assert_readable` to those two files is out of scope here.
- **Creating a persistent dedupe store or new persistent evidence store → P1/P2/P3:** cut per controlling plan Cut List; replay refusal uses recomputed RFC 8785 `command_manifest_sha256`, `run_attempt == 1`, and immutable run evidence.

### Research Reconciliation — Spec vs. Codebase

| Controlling Plan / Brief expectation | Codebase reality (verified on `origin/main`, 2026-12-26) | Plan response |
|---|---|---|
| `BASELINE_DECLARED_PROBES` bump | Currently `130` at `plugins/soleur/test/preflight-discoverability-test.test.ts:3348` | Bump `130 → 131` during work phase with PLACEMENT/TRUTH/NO-SUBSTITUTE provenance comment (not edited during planning) |
| `tests/scripts/test-plan-gate-preamble.sh` drift check on `*gate*.sh` | `EXPECTED_EXCLUSIONS` strictly requires `stock-preflight-gate.sh` and `web-host-replace-gate.sh` to be the exact two files with `local plan_json` and without `plan_gate_assert_readable` (`#7044`) | Keep inline fail-closed checks in new functions of `web-host-replace-gate.sh` and `stock-preflight-gate.sh`; call `plan_gate_assert_readable` + `plan_gate_assert_classifiable` in new functions of `web-host-birth-gate.sh` and `cf-lb-overlay-gate.sh`; omit `local plan_json` in `web1-quiesce-gate.sh` (JSON evidence grader) |
| `apps/web-platform/infra/web-hosts-generic.test.sh` literal ratchets | `IP_CEIL=292` (`292 <= 292`) on `10\.0\.1\.10([^0-9]|$)` and `KEY_CEIL=437` (`437 <= 437`) on raw byte sequence `"web-1"` across all tracked non-markdown files (0 headroom!) | Per CTO Ruling T4, use single-quoted `'web-1'`, programmatic address construction (`f'hcloud_server.web["{CANONICAL_WEB1_KEY}"]'` / `jq --arg w1 'web-1'`), `10.0.1.12` private IP, RFC 5737 public IPs, and synthetic IDs (`200000001`+) so zero added lines contain `10.0.1.10` or `"web-1"` |
| `tests/scripts/lib/web-host-replace-gate.sh` & `web-host-birth-gate.sh` parity pins | `plugins/soleur/test/terraform-target-parity.test.ts:4417-4486` regex-extracts `def allow($k)`, `def allow_arms`, `_WEB_HOST_REPLACE_LUKS_PINNED_KEY`, `_WEB_HOST_REPLACE_LUKS_ARMS_KEY`, and `_WEB_HOST_BIRTH_LUKS_PINNED_KEY` | Keep all existing functions, constants, and `allow` defs byte-identical; append opt-in `web1_*` functions cleanly below |
| Sourced library temp-file ownership & ADR-129 traps | Vehicle #5 learning proved `trap ... RETURN` leaks globally under `set -euo pipefail` + `set -T`, while untrapped `mktemp` trips `lint-trap-tempfile-ownership.py --check-highwater` | Zero `trap ... RETURN` in `web1-quiesce-gate.sh` or edited libs; use Python `tempfile.TemporaryDirectory()` or isolated subshell function `fn() ( ... trap 'rm -rf -- "$scratch"' EXIT ... )` plus direct non-subshell `set -euo pipefail + set -T` caller-trap regression test |
| `scripts/lib/command-manifest.py` multi-kind isolation | Currently admits `terraform_saved_plan_apply`, `readback_verify`, `hostkey_verify`; `check_semantic_allowlist` fails closed on `Q1`..`R`..`POST_RELEASE_VERIFY` | Per CTO Ruling T1, add `"host_quiesce"` exclusively for `Q4` on `web1-host-quiesce.yml` + closed allowlists for `Q1`/`Q2`/`Q3`/`Q4`/`F`/`R`/`IDENTITY_ATTEST`/`VERIFY`/`LB_REPOINT`/`RESTORE`/`POST_RELEASE_VERIFY`; pin `--expected-kind host_quiesce` in `web1-host-quiesce.yml` |

## Hypotheses

Triggered by `hr-ssh-diagnosis-verify-firewall` (plan governs firewall-attachment preservation during replacement, Q4 off-host verification without interactive SSH, and Phase 2.2 no-SSH observability). No live network outage is being diagnosed in this non-destructive prerequisite; the L3→L7 hierarchy below constrains future replacement/quiescence verification so lower-layer failures never masquerade as host-quiescence or readiness faults:

1. **L3 — Firewall allow-list & attachment preservation:** `web1_replace_gate_phase_r` and `web1_birth_gate_recovery_absent_create` require `hcloud_firewall_attachment.web` update preserving web-2's server ID (`expected_web2_server_id`) alongside new web-1 so neither host boots naked on its public interface; `web1-host-quiesce.yml` makes zero SSH dials and performs zero `ADMIN_IPS`/firewall mutations. [verified static contract: `tests/scripts/lib/web-host-replace-gate.sh`, `tests/scripts/lib/web-host-birth-gate.sh`]
2. **L3 — Private-network NIC & DNS/routing:** `web1_replace_gate_phase_r` requires web-1 private NIC recreation preserving `before.ip == after.ip` and excludes `cloudflare_record.app` from R; `cf_lb_gate_web1_replacement_transition` proves active-LB precedence and retained healthy web-2 fallback without disabling the LB and refuses stale-apex fallback targeting a destroyed IP. [verified static contract: `tests/scripts/lib/cf-lb-overlay-gate.sh`]
3. **L7 — TLS / proxy layer:** GitHub API freeze-containment queries inside `web1-host-quiesce.yml` use HTTPS (`gh api`) with read-only `GITHUB_TOKEN`; LB origin transitions preserve existing HTTPS/:443 Origin-CA monitor and private-network `:9443` peer TLS configuration untouched. [verified static contract: `tests/scripts/lib/cf-lb-overlay-gate.sh`]
4. **L7 — Application freeze, quiescence & observability layer:** Evaluated strictly through fail-closed JSON evidence gates (`web1-quiesce-gate.sh`) and existing no-SSH readers (`SOLEUR_WEBHOOK_TLS_HEALTH` floor + Phase 2.2 signal-coverage matrix); zero interactive SSH, `docker exec`, or `journalctl` shortcuts permitted. [verified static contract]

## Downtime & Cutover

- **Offline-inducing risk addressed:** During future immutable web-1 replacement (`Q1 → Q2 → B1 → Q3 → B2 → Q4 → F → R → IDENTITY_ATTEST → HOSTKEY_CAPTURE → VERIFY → B3 → LB_REPOINT → APEX_UPDATE → B4 → RESTORE → DEPLOY_FAILBACK → FINAL_RELEASE → B5 → UNPAUSE`), detaching the sole-copy LUKS volume before clean quiescence/actual-off, flipping LB weights before B1 drain proof, re-using evidence across B1–B5, or misclassifying an uncertain partial failure as `absent` would cause sole-copy data corruption or a total single-user outage.
- **Zero-downtime-first path (default and only path designed here):**
  1. **Non-destructive prerequisite (THIS PR):** Land all Q/F/R/recovery/observability gates, existing-battery extensions, and read-only AP-024 `web1-host-quiesce.yml` verification while web-1 continues serving normally — zero host touch, zero Terraform apply, zero downtime.
  2. **Future authorized execution (HOLD — outside this PR):** Only after AC2 exact-tuple proof, tested personal-data restore, CFO ledger reconciliation, and verbatim per-command approval, Q1–Q3 drain write-capable work with weights unchanged and shift LB to freshly proven healthy read-only web-2 (with pre-Q healthy retained web-2 fallback) before Q4 quiescence, F detach, and R replace; every gate fails closed to `VERDICT=HOLD` keeping web-2 serving whenever any invariant fails.
- **Residual downtime in THIS PR:** **Zero.** Strictly non-destructive code, gates, synthesized tests, and a manual-only read-only verification workflow.

## Technical Approach

### 1. Multi-Phase Command Manifest Extension (`scripts/lib/command-manifest.py` + `tests/scripts/test-command-manifest.sh`)

Per **CTO Ruling T1** and **CTO Ruling T4** (zero literal double-quoted `"web-1"` in code/tests):

- **Sanctioned kind isolation:**
  - Update `SANCTIONED_COMMAND_KINDS = frozenset({"terraform_saved_plan_apply", "readback_verify", "hostkey_verify", "host_quiesce"})`.
  - Add canonical constants (using single-quoted `'web-1'` so `web-hosts-generic.test.sh` `N_KEY` stays `437 <= 437`):
    - `CANONICAL_WEB1_KEY = 'web-1'`
    - `CANONICAL_QUIESCE_WORKFLOW = ".github/workflows/web1-host-quiesce.yml"`
    - `CANONICAL_REPLACE_WORKFLOW = ".github/workflows/web1-host-replace.yml"`
    - `CANONICAL_CF_LB_WORKFLOW = ".github/workflows/cf-lb-overlay.yml"`
    - `CANONICAL_WEB1_SERVER_ADDR = f'hcloud_server.web["{CANONICAL_WEB1_KEY}"]'`
    - `CANONICAL_WEB1_NIC_ADDR = f'hcloud_server_network.web["{CANONICAL_WEB1_KEY}"]'`
    - `CANONICAL_WEB1_SERVER_ID_REF = f'{CANONICAL_WEB1_SERVER_ADDR}.id'`
    - `CANONICAL_LUKS_ATTACH_ADDR = "hcloud_volume_attachment.workspaces_luks"`
    - `CANONICAL_WEB_FW_ADDR = "hcloud_firewall_attachment.web"`
    - `CANONICAL_LB_POOL_ADDR = "cloudflare_load_balancer_pool.web_1[0]"`
    - `CANONICAL_R_TARGETS = [CANONICAL_WEB1_SERVER_ADDR, CANONICAL_WEB1_NIC_ADDR, CANONICAL_LUKS_ATTACH_ADDR, CANONICAL_WEB_FW_ADDR]`
- **Closed semantic allowlists in `check_semantic_allowlist(manifest)`:**
  - **`Q4` (sanctioned guest quiescence verification):**
    - `cmd["workflow"] == CANONICAL_QUIESCE_WORKFLOW`, `cmd["kind"] == "host_quiesce"`, `targets == []`, `saved_plan_sha256 is None`, `secret_refs == []`.
    - `ident["identity_phase"] == "existing"`, `ident["new_server_id"] is None`, `manifest["prior_attestation_sha256"] is None`.
    - Exact closed `inputs` keys: `{"stage", "b2_bundle_sha256", "expected_host", "require_actual_off", "allow_direct_argv"}`.
    - Exact values: `stage in {"pre_quiesce_verify", "q4_offhost_verify"}`, `b2_bundle_sha256` 64-hex (distinct from `evidence_bundle.bundle_sha256`), `expected_host == CANONICAL_WEB1_KEY`, `require_actual_off is True`, `allow_direct_argv is False`.
  - **`Q1`, `Q2`, `IDENTITY_ATTEST`, `VERIFY`, `POST_RELEASE_VERIFY` (`kind == "readback_verify"`):**
    - `cmd["kind"] == "readback_verify"`, `targets == []`, `saved_plan_sha256 is None`, `secret_refs == []`, `cmd["workflow"] in {CANONICAL_QUIESCE_WORKFLOW, CANONICAL_REPLACE_WORKFLOW}`.
    - `Q1`/`Q2`: `identity_phase == "existing"`, `prior_attestation_sha256 is None`, exact closed `inputs` `{"stage", "expected_host"}` (`stage == "q1_freeze_readback"` / `"q2_drain_readback"`, `expected_host == CANONICAL_WEB1_KEY`).
    - `IDENTITY_ATTEST`: `identity_phase == "post_create"`, `new_server_id` non-null distinct from `old_server_id`, `prior_attestation_sha256` 64-hex, non-null `rendered_template_sha256`/`app_image_digest`/`hetzner_image_id`, exact closed `inputs` `{"stage", "expected_host"}` (`stage == "identity_attest_readback"`).
    - `VERIFY` / `POST_RELEASE_VERIFY`: `identity_phase == "post_create"`, `prior_attestation_sha256` 64-hex, exact closed `inputs` `{"stage", "expected_host", "boundary_name"}` (`VERIFY`: `stage == "post_r_verify"`, `boundary_name == "B3"`; `POST_RELEASE_VERIFY`: `stage == "post_release_verify"`, `boundary_name == "B5"`).
  - **`Q3`, `LB_REPOINT`, `RESTORE` (`kind == "terraform_saved_plan_apply"` on `cf-lb-overlay.yml`):**
    - `cmd["workflow"] == CANONICAL_CF_LB_WORKFLOW`, `cmd["kind"] == "terraform_saved_plan_apply"`, `targets == [CANONICAL_LB_POOL_ADDR]`.
    - `Q3`: `identity_phase == "existing"`, closed `inputs` `{"transition", "b1_bundle_sha256", "web1_weight", "web2_weight"}` (`transition == "Q3"`, `b1_bundle_sha256` 64-hex, `web1_weight == 0`, `web2_weight == 1`).
    - `LB_REPOINT`: `identity_phase == "post_create"`, `prior_attestation_sha256` 64-hex, closed `inputs` `{"transition", "b3_bundle_sha256", "new_web1_ipv4", "web1_weight", "web2_weight"}` (`transition == "LB_REPOINT"`, `b3_bundle_sha256` 64-hex, `new_web1_ipv4` public/RFC5737 IPv4, `web1_weight == 0`, `web2_weight == 1`).
    - `RESTORE`: `identity_phase == "post_create"`, `prior_attestation_sha256` 64-hex, closed `inputs` `{"transition", "b4_bundle_sha256", "web1_weight", "web2_weight"}` (`transition == "RESTORE"`, `b4_bundle_sha256` 64-hex, `web1_weight == 1`, `web2_weight == 0`).
  - **`F` (singleton LUKS attachment detach only):**
    - `cmd["workflow"] == CANONICAL_REPLACE_WORKFLOW`, `cmd["kind"] == "terraform_saved_plan_apply"`, `targets == [CANONICAL_LUKS_ATTACH_ADDR]`, `identity_phase == "existing"`, `new_server_id is None`.
    - Exact closed `inputs`: `{"q4_exit_bundle_sha256", "expected_volume_id", "detach_mode", "allow_server_mutation"}` (`q4_exit_bundle_sha256` 64-hex, `expected_volume_id` numeric string, `detach_mode == "removed_destroy_true"`, `allow_server_mutation is False`).
  - **`R` (web-1 pre-create replacement):**
    - `cmd["workflow"] == CANONICAL_REPLACE_WORKFLOW`, `cmd["kind"] == "terraform_saved_plan_apply"`, `targets == CANONICAL_R_TARGETS`, `identity_phase == "pre_create"`, `old_server_id` numeric string, `new_server_id is None`, `computed_server_ref == CANONICAL_WEB1_SERVER_ID_REF`, non-null `rendered_template_sha256` / `app_image_digest` / `hetzner_image_id`.
    - Exact closed `inputs`: `{"f_unassigned_bundle_sha256", "expected_volume_id", "expected_placement_group_id", "shutdown_before_deletion", "automount", "prevent_destroy"}` (`f_unassigned_bundle_sha256` 64-hex, numeric IDs, `shutdown_before_deletion is False`, `automount is False`, `prevent_destroy is True`).
  - **`APEX_UPDATE`, `DEPLOY_FAILBACK`, `FINAL_RELEASE`, `UNPAUSE`, `LISTENER_HANDOFF`:** Remain explicitly fail-closed (`no semantic allowlist registered for phase`) until their dedicated workflows land.
- **Additional `grade` cross-binding checks for `Q4`:**
  - When `manifest["phase"] == "Q4"` and `--evidence-file` is passed, verify `ev["b2"]["bundle_sha256"] == manifest["command"]["inputs"]["b2_bundle_sha256"]` and `ev["q4"]["expected_host"] == CANONICAL_WEB1_KEY`.
- **Tests (`tests/scripts/test-command-manifest.sh`):** Add positive, negative, cross-kind isolation (`host_quiesce` vs `terraform_saved_plan_apply` / `readback_verify` / `hostkey_verify`), F-vs-R distinct digest, pre-create `new_server_id=null` + computed ref, boundary SHA-256 mismatch, and fail-closed unregistered phase tests; raise `MIN_CASES` from `107` proportionally.

### 2. Quiescence, Boundary, Inventory, DSAR & Phase 2.2 Observability Gate Library (`tests/scripts/lib/web1-quiesce-gate.sh` + `tests/scripts/test-web1-quiesce-gate.sh`)

Sourced bash library — never executed directly, zero `local plan_json` (passes `test-plan-gate-preamble.sh`), zero `trap ... RETURN` (uses Python `tempfile.TemporaryDirectory()` or subshell function `fn() ( ... trap ... EXIT )` per ADR-129 and `lint-trap-tempfile-ownership.py --check-highwater`), refuses `set -x` (rc 78), zero network/SSH calls, zero raw key/secret output, zero double-quoted `"web-1"` or `10.0.1.10` or real production IDs.

- **Functions (all fail-closed, rc 0 PASS / rc 1 HOLD / rc 78 xtrace):**
  1. `web1_quiesce_verify_q1_freeze <q1_json>` — requires closed schema with strict JSON booleans/ints: `flag_status == "authoritative"`, `new_sessions_paused === true`, `exempt_configured === false`, `fallback_used === false`, `stale === false`, `invalid_count_mapped_zero === false`, `untracked_starts === 0`, `entry_routes_registered === true`, `entry_routes_finally_release === true`, `reporter_level >= 40` (`WARN+` clearing Vector `app_container_warn_filter`), valid ISO-UTC `verified_at`. Explicitly permits `agent_sessions_live >= 0` (Q1 establishes continuous freeze without requiring agent zero; Q2 drains existing sessions).
  2. `web1_quiesce_verify_q2_drain <q2_json>` — requires `weights_unchanged === true`, `old_web1_weight === 1`, `web2_weight === 0` (rejects weight-0-only drain claims and elapsed-time-only claims), `agent_sessions_live === 0`, `write_leases_live === 0`, `lease_census_includes_web_host_keys === true`, `lease_census_includes_fallback_host_ids === true`, `lease_census_joined_host_identity === true`, `dirty_worktrees === 0`, `git_index_locks === 0`, `tmp_packs === 0`, `gc_pids === 0`, `redis_temp_writes === 0`, `backup_pending === 0`, `overlay_pending === 0`, `replication_backlog === 0`, valid ISO-UTC `verified_at`.
  3. `web1_quiesce_verify_boundary <boundary_name> <boundary_json> [prior_bundle_ids_json]` — grades `B1`, `B2`, `B3`, `B4`, `B5`:
     - Enforces exact sole authorized mutation per boundary (`B1 -> Q3`, `B2 -> Q4`, `B3 -> LB_REPOINT`, `B4 -> RESTORE`, `B5 -> UNPAUSE`); rejects any mismatch (e.g., `B2` presented for `F`, `B3` presented for `APEX_UPDATE`).
     - Enforces unique `bundle_id` and 64-hex `bundle_sha256` NOT present in `prior_bundle_ids_json` (non-reusable bundle contract) and non-expired ISO-UTC `collected_at < valid_until` (<= 24h TTL).
     - Enforces exact connection-class zero-count table: at `B1`, `B4`, and `B5`, requires `unclassified_or_unreadable === 0`, `agent_sessions === 0`, `write_leases === 0`, `active_writers === 0`, `unflushed_work === 0`, `raw_relay_exec_deploy_peer_post === 0`; at `B1`, requires `old_web1_all_connections === 0` and `web2_write_capable === 0` (proven read-only web-2 may be `>= 0`) and `web2_eligibility_proven === true`; at `B3` and `B4`, requires `stale_old_owned_rows === 0` and `post_r_roster_boot_join_verified === true`; at `B4`, requires `new_web1_write_capable === 0` and `new_web1_readonly_eligible === true`; at `B5`, requires `web2_open_customer_http_ws === 0` (post-restoration web-2 drain), `new_web1_write_capable === 0`, `release_created_unflushed === 0`, `post_release_readbacks_ok === true`.
     - At `B2`, requires `q3_weight_readback_ok === true` (`old_web1_weight === 0`, `web2_weight === 1`), `holder_census_authoritative === true`, `live_pq_connectors >= 2`.
  4. `web1_quiesce_verify_q4_offhost <q4_json> <b2_json>` — validates B2 prerequisite first, requires `q4.b2_bundle_sha256 == b2.bundle_sha256`, `q4.bundle_id != b2.bundle_id` and `q4.bundle_sha256 != b2.bundle_sha256` (distinct Q4-exit/F-entry package), strict timestamp order `b2.verified_at <= q4.started_at <= q4.actual_off_at`, `offhost_positive_controls_passed === true`, `active_writers === 0`, `containers_stopped === true`, `sync_completed === true`, `unmount_completed === true`, `cryptclose_completed === true`, `mapper_path == "/dev/mapper/workspaces"`, `mountpoint_active === false`, `mapper_active === false`, `provider_status == "off"`, `acpi_only === false`, `bounded_poll_only === false`, `volume_delete_protection === true`, `direct_argv_used === false`.
  5. `web1_quiesce_verify_inventory_and_sinks <baseline_json> <post_json> [release_delta_json]` — enforces exact pre/post inventory equality before writers/containers start:
     - Requires `sentinel_verified_before_writers === true`, `writers_started === false`, `containers_started === false` (or for B5 with `release_delta_json`, pre-approved `permitted_writers` only and `sentinel_reverified_at_b5 === true`).
     - Compares every entry by exact `rel_path`, `type` (`file`|`dir`|`symlink`|`other`), `size`, `sha256` (for `file`), `link_target` (for `symlink`); rejects any missing, extra, changed-type, changed-size, changed-hash, or changed-symlink entry (refuses "not below baseline" weakening).
     - Enforces persistent write-sink census (`worktrees`, `git_index`, `conversation_transcripts`, `dsar_staging_temp`, `semantic_indexes`, `container_writable_layers`, `checkpoints_logs`, `tmp`, `host_swap`): every persistent sink must have `backing == "mapper"` (`mapper_path == "/dev/mapper/workspaces"`) or `explicit_approved_posture == true` with `root_disk_fallback_detected === false` and `fallback_refusal_control_passed === true`.
     - When `release_delta_json` is provided (B5), requires `pre_approved === true` and computes `expected = apply(baseline, release_delta)` and verifies exact equality `post == expected` (unexpected drift fails closed).
  6. `web1_quiesce_verify_retained_root_disk_and_dsar <root_disk_json> <dsar_json>` — enforces `keep_disk === true`, non-blank `id`, `state`, `image`, `attachment`, `purpose`, `disposition`, positive integer `size_gb`, `residue_assessed === true`, `art5_2_decommission_recorded === true`, `d38_clears_residue_claimed === false`, `secure_erasure_claimed === false`; and for DSAR/erasure continuity enforces `export_staging_mapper_backed === true`, `root_disk_export_residue === 0`, `duplicate_exports_on_interrupt === 0`, `erasure_reconciler_handoff_ok === true`, `pending_retry_idempotent === true`, `stale_confirmation_refused === true`, `fallback_deadline_tracker_active === true`.
  7. `web1_quiesce_verify_observability_coverage <signals_json>` — **Phase 2.2 observability coverage gate:** enforces all 13 required replacement signals (`freeze_admission`, `sessions_connections_leases_unflushed`, `strict_boot_identity_attestation`, `mapper_cipher_escrow_header`, `exact_inventory_write_sinks_release_delta`, `provisioner_hostkey_parity`, `q4_quiescence_actual_off`, `mgmt_failover_partial_routes`, `qfr_recovery_command_terminators`, `final_release_b5_partial_unpause`, `retained_root_disk_residue`, `lb_dns_precedence_fallback`, `dsar_erasure_continuity`). Every signal must declare non-empty `existing_reader`, `uses_ssh === false`, `generic_collector === false`, `new_persistent_store === false`, `alert_sql_changed === false`, `synthetic_control_detection_fired === true`, and `synthetic_control_readback_verified === true`. Any missing signal or false/missing field fails closed with `VERDICT=HOLD status=uncovered=HOLD signal=<id> reason=<reason>`.
  8. `web1_quiesce_verify_live_freeze_containment <combined_runs_json> <freeze_start_utc>` — mirrors Vehicle #5's hardened freeze-window check: rejects any `web-platform-release.yml` or `apply-web-platform-infra.yml` run with `status != "completed"` OR (`max(created_at, updated_at) >= freeze_start_utc` and `conclusion != "skipped"`).
  9. `web1_quiesce_grade_q4_bundle <evidence_json> <b2_json> [combined_runs_json]` — declared as an isolated subshell function `web1_quiesce_grade_q4_bundle() ( ... trap 'rm -rf -- "$scratch"' EXIT ... )` (ADR-129 + `lint-trap-tempfile-ownership.py` compliant), enforcing strict monotonic timestamps across Q1→Q2→B1→Q3→B2→Q4 and invoking every verifier in order. Emits `VERDICT=ELIGIBLE_FOR_F_GATE` (exit 0) ONLY on full pass; otherwise `VERDICT=HOLD stage=<stage> reason=<reason>` (exit 1).

### 3. Opt-In Web-1 Replacement, Birth-Recovery, Stock-Evidence & LB-Transition Gates in Existing Libraries

Per **CTO Ruling T3** and **CTO Ruling T4**:

- **`tests/scripts/lib/web-host-replace-gate.sh` + `tests/scripts/test-web-host-replace-gate.sh`:**
  - Generic `web_host_replace_gate`, `_WEB_HOST_REPLACE_LUKS_PINNED_KEY`, `_WEB_HOST_REPLACE_LUKS_ARMS_KEY`, `_WEB_HOST_REPLACE_ALLOW`, and `_WEB_HOST_REPLACE_ARMS_ALLOW` stay **100% unchanged** (generic `web-1` replace stays refused outright).
  - Add 3 opt-in functions (using inline fail-closed JSON/actions validation consistent with `test-plan-gate-preamble.sh` `EXPECTED_EXCLUSIONS` `#7044`, and `jq --arg w1 'web-1'` with zero literal double-quoted `"web-1"`):
    1. `web1_replace_gate_phase_f <plan_json> <q4_exit_json> <expected_volume_id>` — verifies Q4-exit actual-off/mapper-inactive/volume-protected evidence (refusing B2-only evidence!), requires exact 1 positive change `hcloud_volume_attachment.workspaces_luks` with `actions == ["delete"]` and `before.volume_id == expected_volume_id` (refusing `["forget"]`, `["delete","create"]`, wrong volume ID, or any server/NIC/volume/passphrase/DNS/LB/tunnel/web-2 change).
    2. `web1_replace_gate_phase_r <plan_json> <f_unassigned_json> <expected_old_server_id> <expected_web2_server_id> <expected_volume_id> <expected_pg_id>` — verifies F unassigned readback (`volume_unassigned === true`, `old_server_off === true`, `volume_delete_protection === true`, `readback_verified === true`; refuses detach-succeeded/readback-failed); grades exact 4-member R allow-set:
       - web-1 `hcloud_server.web[$w1]`: `actions == ["delete","create"]`, `before.id == expected_old_server_id`, `after.shutdown_before_deletion != true`, `after.keep_disk == true`, create-time `after.placement_group_id == expected_pg_id` (refusing placement-group resource actions and refusing plans that omit create-time `placement_group_id` or rely on `ignore_changes`), zero `create_before_destroy`.
       - web-1 `hcloud_server_network.web[$w1]`: `actions == ["delete","create"]`, `before.ip == after.ip` (non-empty).
       - `hcloud_volume_attachment.workspaces_luks`: create-only `actions == ["create"]` (refusing `["delete","create"]` / additional detach), `after.volume_id == expected_volume_id`, `after.automount == false`, `after_unknown.server_id == true`, configuration expression references `hcloud_server.web[$w1]` (computed ref, never literal hardcoded server ID), `prevent_destroy` preserved.
       - `hcloud_firewall_attachment.web`: `actions == ["update"]`, preserves `expected_web2_server_id`.
       - Prohibits any positive action on `hcloud_volume.workspaces_luks`, passphrases/escrow, `hcloud_placement_group.web_spread`, web-2 server/NIC/volume/attachment, `cloudflare_record.app`, LB, tunnel, Better Stack, or `terraform_data` provisioners.
       - Handles Terraform 1.10 nested empty `after_unknown` skeletons cleanly via `.. | select(. == true)` leaf checks (PR `#14592` learning).
    3. `web1_recovery_classify <recovery_input_json>` — canonical 21-phase enum (`MGMT_SSH`..`LISTENER_HANDOFF`) + `(phase, command_index, last_success_marker, fresh_live_state)` state machine classifying all 12 recovery/failure rows from the controlling plan (`absent`, `tainted`, `f_detach_readback_failed`, `r_partial_failure`, `create_succeeded_verify_failed`, `attach_unknown_state`, `partial_mgmt_failover`, `deploy_failback_failed`, `final_release_failed`, `b5_failed`, `partial_or_uncertain_unpause`, `duplicate_or_crash_or_timeout_or_lost_runner_or_stale_approval`, and unknown/contradictory → `HOLD_UNKNOWN`). Emits `dispatch_terminated=true` on any failed command and enforces read-only `always()` classification boundary.
- **`tests/scripts/lib/web-host-birth-gate.sh` + `tests/scripts/test-web-host-birth-gate.sh`:**
  - Generic `web_host_birth_gate`, `_WEB_HOST_BIRTH_LUKS_PINNED_KEY`, and `_WEB_HOST_BIRTH_ALLOW` stay **100% unchanged** (generic `web-1` birth stays refused outright).
  - Add opt-in `web1_birth_gate_recovery_absent_create <plan_json> <recovery_evidence_json> <expected_volume_id> <expected_pg_id>`: calls `plan_gate_assert_readable` + `plan_gate_assert_classifiable`, requires complete fresh live server/volume inventory correlated to apply epoch (refusing `.configuration`-only, hostname-only, stock-only, or pinned-ID-list-only claims), `volume_unassigned === true`, `volume_delete_protection === true`, `mounts_active === 0`, `active_writers === 0`, coherent post-prerequisite image/config tuple (`image_tag != "latest"`, `luks_profile == "primary"`, `coherent_recovery_pair === true`), `qf_equivalent_proven === true`, fresh attempt-1 approval linked to prior run (`run_attempt === 1`, non-empty `prior_run_id`), and grades the create-only recovery plan (`hcloud_server.web[$w1]` `["create"]` with create-time `placement_group_id == expected_pg_id`, NIC `["create"]`, `hcloud_volume_attachment.workspaces_luks` `["create"]` onto `expected_volume_id` with `automount == false`, `hcloud_firewall_attachment.web` `["update"]`, zero destroys/forgets, zero web-2/volume/key/DNS/LB/tunnel mutations).
- **`tests/scripts/lib/stock-preflight-gate.sh` + `tests/scripts/test-stock-preflight-gate.sh`:**
  - All existing functions remain **100% unchanged** (and file remains in `test-plan-gate-preamble.sh` `EXPECTED_EXCLUSIONS`).
  - Add opt-in `stock_preflight_web1_evidence_gate <plan_json> <evidence_json> <expected_volume_id> <expected_pg_id> <expected_web2_server_id>` reusing `stock_preflight` / `_stock_fetch` seam to verify: (a) live point-in-time stock `ORDERABLE` for planned web-1 `server_type` + `location` (with non-stale freshness timestamp; explicitly annotates `indicator_not_reservation=true`), (b) placement group `expected_pg_id` live membership & spread capacity (`web2_present === true`, `capacity_available >= 1`, `unexpected_members === 0`), (c) sole-copy volume `expected_volume_id` attachment state (`unassigned` for R/absent-create, `attached_old_web1` for F) + `delete_protection === true`, and (d) structured recovery classification output (`class=stock|placement|attachment|stale|plan|unreachable|malformed`) without authorizing any bypass.
- **`tests/scripts/lib/cf-lb-overlay-gate.sh` + `tests/scripts/test-cf-lb-overlay-gate.sh`:**
  - All existing functions remain **100% unchanged**.
  - Add opt-in `cf_lb_gate_web1_replacement_transition <plan_json> <transition_phase> <evidence_json>` calling `plan_gate_assert_readable` + `plan_gate_assert_classifiable` for `Q3`, `LB_REPOINT`, and `RESTORE`:
    - `Q3`: requires fresh B1 proof (`boundary == "B1"`, `sole_target == "Q3"`), pre-Q healthy retained web-2 fallback (`fallback_target == "web-2"`, `fallback_healthy === true`), web-2 complete serve-gate eligibility (`web2_eligible === true`), and exact pool-only update flipping weights to `{old_web1: 0, web2: 1}` with both `enabled: true`, LB enabled, zero origin removals, zero `cloudflare_record.app` changes.
    - `LB_REPOINT`: requires fresh B3 proof (`boundary == "B3"`, `sole_target == "LB_REPOINT"` — refuses `APEX_UPDATE`), attested `new_web1_ipv4` distinct from `old_web1_ipv4` and `web2_ipv4`, healthy retained web-2 fallback (`fallback_healthy === true`), active-LB precedence proven without LB disable (`active_lb_precedence_proven === true`, `lb_disabled === false`), and exact pool-only update repointing web-1 origin to `new_web1_ipv4` while keeping `web1_weight == 0, web2_weight == 1` (refuses stale-apex fallback targeting destroyed old IP and refuses any `cloudflare_record.app` edit in this plan).
    - `RESTORE`: requires fresh B4 proof (`boundary == "B4"`, `sole_target == "RESTORE"`), post-R lease-generation/roster join (`post_r_roster_boot_join_verified === true`), new-web-1 read-only eligibility (`new_web1_readonly_eligible === true`), post-apex active-LB/fallback/direct censuses green (`post_apex_censuses_ok === true`), and exact pool-only update restoring weights to `{new_web1: 1, web2: 0}` with both `enabled: true`, LB enabled, zero out-of-scope changes.

### 4. Sanctioned Manual-Only Q4 Quiescence Workflow (`.github/workflows/web1-host-quiesce.yml` + `tests/scripts/test-web1-host-quiesce-workflow.sh`)

Per **CTO Ruling T2** (exact AP-024 structural twin of `.github/workflows/web1-hostkey-capture.yml`):

- **Trigger:** `on: workflow_dispatch:` ONLY (zero `push`, `schedule`, `pull_request`, `pull_request_target`, `workflow_run`).
- **Top-level:** `permissions: { contents: read }`. Zero workflow-level `defaults:`, zero Terraform env vars, zero `secrets.*`, zero `infra-credentials`, zero SSH/TOFU, zero `cf-tunnel-ssh-bridge`.
- **Inputs:** `mode` (`preview`|`verify`, default `preview`), `manifest_json` (required), `confirm_manifest_sha256` (optional for `preview`, required exact 64-hex for `verify`), `b2_evidence_json` (required), `quiesce_evidence_json` (required), `reason` (required).
- **Job 1 — `preview` (AP-024 read-only; zero `environment:`, zero `secrets.*`):**
  - `runs-on: ubuntu-24.04`, `timeout-minutes: 15`, `permissions: { contents: read }`, `concurrency: { group: web1-host-quiesce-preview-${{ github.run_id }}, cancel-in-progress: false }`.
  - Checkout `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1` (`persist-credentials: false`).
  - Xtrace refusal (`case "$-" in *x*) exit 78 ;; esac`), `set -euo pipefail`, `umask 077`, fail-closed default `verdict=HOLD`, `mktemp -d "${RUNNER_TEMP}/web1-quiesce-preview.XXXXXX"` with `EXIT` shred+remove trap, `python3 -I scripts/lib/command-manifest.py digest` + `grade --phase Q4 --expected-kind host_quiesce --commit-sha "$COMMIT_SHA" --workflow-sha256 "$wf_sha" --evidence-file "$work/evidence.json"`, sources `tests/scripts/lib/web1-quiesce-gate.sh` and runs `web1_quiesce_grade_q4_bundle "$work/evidence.json" "$work/b2.json"`, emits `VERDICT=PASS|HOLD`.
- **Job 2 — `verify` (AP-024 independently reviewer-gated read-only verification):**
  - `needs: [preview]`, `if: github.event_name == 'workflow_dispatch' && inputs.mode == 'verify' && needs.preview.outputs.verdict == 'PASS'`.
  - `runs-on: ubuntu-24.04`, `timeout-minutes: 15`, `environment: web-platform-infra-apply`, `concurrency: { group: web1-host-quiesce-verify-${{ github.run_id }}, cancel-in-progress: false }`, `permissions: { contents: read, pull-requests: read, actions: read }`.
  - Enforces `GITHUB_REF == refs/heads/main`, `github.run_attempt == '1'`, `needs.preview.outputs.verdict == 'PASS'`, `needs.preview.outputs.preview_run_id == github.run_id`, exact 64-hex `confirm_manifest_sha256 == needs.preview.outputs.manifest_sha256`, independently re-grades manifest with `--expected-kind host_quiesce`.
  - Queries read-only GitHub API (`GH_TOKEN: ${{ github.token }}`, `per_page=100` across `web-platform-release.yml` event arms `push`, `workflow_run`, `workflow_dispatch` and `apply-web-platform-infra.yml`) and invokes `web1_quiesce_verify_live_freeze_containment` + `web1_quiesce_grade_q4_bundle` with live runs merged.
  - `if: always()` step shreds/deletes `${WORK_DIR}` under `${RUNNER_TEMP}` and emits `VERDICT=VERIFIED|HOLD mode=verify phase=Q4 run_id=... command_manifest_sha256=...`.
- **Live guest-shutdown actuation HOLD:** No `actuate` job, SSH dial, or Hetzner API mutation exists in this workflow; live Q4 actuation remains HOLD until AC2 exact-tuple proof and separate production authorization.

### 5. Complete Repo-Wide CI Census Audit Table (Verified 2026-12-26)

| Census / Gate | Action Required | Verified Reason |
|---|---|---|
| `.github/workflows/infra-validation.yml` | **EDIT** — add 4 paths under `pull_request.paths` | Covers `.github/workflows/web1-host-quiesce.yml`, `tests/scripts/lib/web1-quiesce-gate.sh`, `tests/scripts/test-web1-quiesce-gate.sh`, `tests/scripts/test-web1-host-quiesce-workflow.sh` (existing web-host replace/birth/stock/LB gate suites already covered) |
| `scripts/test-all.sh` | **EDIT** — add 2 `run_suite` lines under `if want_scripts; then` | Required by `scripts/lint-orphan-test-suites.sh` for `tests/scripts/web1-quiesce-gate` and `tests/scripts/web1-host-quiesce-workflow` |
| `scripts/lib/test-affected-paths.sh` | **EDIT** — add `AFFECTED_TESTS_SCRIPTS_WEB1_QUIESCE_GATE_PATHS` & `AFFECTED_TESTS_SCRIPTS_WEB1_HOST_QUIESCE_WORKFLOW_PATHS` | Preserves registration-only affected-path selection |
| `scripts/suite-durations.tsv` & `scripts/suite-shard-legs.tsv` | **EDIT** — add `tests/scripts/web1-quiesce-gate` & `tests/scripts/web1-host-quiesce-workflow` (`1723\tfloor`, leg `8`) | Required by `plugins/soleur/test/scripts-shard-totality.test.sh` |
| `plugins/soleur/test/preflight-discoverability-test.test.ts` | **EDIT (work phase only)** — bump `BASELINE_DECLARED_PROBES` `130 → 131` | Plan declares one genuine `credentials_required:` Better Stack Logs probe (`SOLEUR_WEBHOOK_TLS_HEALTH`) |
| `tests/scripts/test-plan-gate-preamble.sh` | **NO EDIT** — run & verify green | `EXPECTED_EXCLUSIONS` (`stock-preflight-gate.sh`, `web-host-replace-gate.sh`) preserved verbatim; `web-host-birth-gate.sh` and `cf-lb-overlay-gate.sh` new functions call `plan_gate_assert_readable` + `plan_gate_assert_classifiable`; `web1-quiesce-gate.sh` declares zero `local plan_json` |
| `apps/web-platform/infra/web-hosts-generic.test.sh` | **NO EDIT** — run & verify green | Zero `10.0.1.10` (`292 <= 292`) and zero double-quoted `"web-1"` (`437 <= 437`) in all added/edited non-markdown lines (CTO Ruling T4) |
| `plugins/soleur/test/terraform-target-parity.test.ts` | **NO EDIT** — run & verify green | Generic allow-sets and pinned keys in `web-host-replace-gate.sh` / `web-host-birth-gate.sh` untouched; `web1-host-quiesce.yml` runs zero Terraform |
| `plugins/soleur/test/r2-p4-fence.test.sh` | **NO EDIT** — run & verify green | `web1-host-quiesce.yml` runs zero `terraform init` |
| `tests/scripts/test-infra-privileged-tier-census.sh` | **NO EDIT** — run & verify green | `verify` declares `environment: web-platform-infra-apply` (in `TIER_B_ENVIRONMENTS`) with zero `infra-credentials` / Tier-B secret reads |
| `scripts/jump-flip-preflight.test.sh` | **NO EDIT** — run & verify green | `web1-host-quiesce.yml` uses zero `cf-tunnel-ssh-bridge`, zero Terraform, and per-run concurrency (`F7_WANT` stays 13) |
| `tests/scripts/test-no-tofu-ssh.sh` | **NO EDIT** — run & verify green | Zero TOFU spellings or SSH dials |
| `scripts/lint-trap-tempfile-ownership.py` / `scripts/lint-trap-tempfile-ownership.test.sh` | **NO EDIT** — run & verify green | Zero `trap ... RETURN`; Python `TemporaryDirectory()` or subshell `() ( ... trap ... EXIT )` only |
| `lint-infra-no-human-steps.py`, `lint-guard-contract.py`, `lint-actions-event-policy.py`, `check-workflow-duplicate-keys.py`, `lint-orphan-test-suites.sh`, `scripts-shard-totality.test.sh`, `workflow-file-size.test.ts`, `lint-shell-trace-credential-refusal.test.sh`, `c4-count-parity.test.sh`, `technical-ruling-gate.sh` | **NO EDIT** — run & verify green | All structural/policy invariants satisfied by construction |

## Files to Edit

1. `scripts/lib/command-manifest.py` — add `"host_quiesce"` to `SANCTIONED_COMMAND_KINDS`, add closed semantic allowlists for `Q1`, `Q2`, `Q3`, `Q4`, `F`, `R`, `IDENTITY_ATTEST`, `VERIFY`, `LB_REPOINT`, `RESTORE`, and `POST_RELEASE_VERIFY` (using programmatic `'web-1'` string assembly per CTO Ruling T4), and add Q4 evidence-to-B2 cross-binding in `grade`.
2. `tests/scripts/test-command-manifest.sh` — add positive, negative, cross-kind isolation (`host_quiesce` vs `terraform_saved_plan_apply`/`readback_verify`/`hostkey_verify`), F-vs-R digest separation, pre-create `new_server_id=null` + computed ref, boundary SHA-256 mismatch, and fail-closed unregistered phase cases; raise `MIN_CASES` proportionally above `107`.
3. `tests/scripts/lib/web-host-replace-gate.sh` — preserve `web_host_replace_gate` and all existing constants/`allow` defs untouched; append opt-in `web1_replace_gate_phase_f`, `web1_replace_gate_phase_r`, and `web1_recovery_classify`.
4. `tests/scripts/test-web-host-replace-gate.sh` — fold synthesized Phase F, Phase R (create-time placement, `automount=false`, `keep_disk=true`, Terraform 1.10 empty `after_unknown` skeleton, web-2/DNS/LB/tunnel/provisioner exclusion), and canonical 21-phase recovery classification + entire-dispatch termination + library-copy mutation tests into this existing battery (preserving all existing web-1 refusal tests and raising `CASES_FLOOR` proportionally above `125` while preserving `cases == passes + fails`).
5. `tests/scripts/lib/web-host-birth-gate.sh` — preserve `web_host_birth_gate` and all existing constants/`allow` defs untouched; append opt-in `web1_birth_gate_recovery_absent_create` (calling `plan_gate_assert_readable` + `plan_gate_assert_classifiable`).
6. `tests/scripts/test-web-host-birth-gate.sh` — fold synthesized web-1 absent-create recovery positive/negative controls (complete fresh live inventory vs `.configuration`/hostname/stock/pinned-ID-list-only, unknown assignment/mount/writer refusal, coherent post-prerequisite image/config tuple, Q/F-equivalent proof, attempt-1 prior-run linkage) into this existing battery (preserving all existing generic web-1 birth refusal tests and raising the assertion floor proportionally above `58`).
7. `tests/scripts/lib/stock-preflight-gate.sh` — preserve all existing functions untouched; append opt-in `stock_preflight_web1_evidence_gate` reusing `_stock_fetch` / `stock_preflight`.
8. `tests/scripts/test-stock-preflight-gate.sh` — fold synthesized web-1 exact stock + placement-group membership/capacity + sole-copy volume attachment/protection + freshness + recovery classification tests into this existing battery (raising `MIN_ASSERTIONS` proportionally above `389` while keeping `SUITE_DONE=1` intact).
9. `tests/scripts/lib/cf-lb-overlay-gate.sh` — preserve all existing functions untouched; append opt-in `cf_lb_gate_web1_replacement_transition` (calling `plan_gate_assert_readable` + `plan_gate_assert_classifiable`) for `Q3`, `LB_REPOINT`, and `RESTORE`.
10. `tests/scripts/test-cf-lb-overlay-gate.sh` — fold synthesized Q3 atomic weight flip, B3 LB origin repoint (non-reuse for `APEX_UPDATE`, retained healthy web-2 fallback, active-LB precedence without LB disable, loss-of-precedence/stale-apex abort), and B4 weight restoration tests into this existing battery (raising the `checks` floor proportionally above `566`).
11. `.github/workflows/infra-validation.yml` — add the 4 Vehicle #2 quiesce paths (`.github/workflows/web1-host-quiesce.yml`, `tests/scripts/lib/web1-quiesce-gate.sh`, `tests/scripts/test-web1-quiesce-gate.sh`, `tests/scripts/test-web1-host-quiesce-workflow.sh`) to `pull_request.paths`.
12. `scripts/test-all.sh` — add two `run_suite` registrations under `if want_scripts; then` for `tests/scripts/web1-quiesce-gate` and `tests/scripts/web1-host-quiesce-workflow`.
13. `scripts/lib/test-affected-paths.sh` — add `AFFECTED_TESTS_SCRIPTS_WEB1_QUIESCE_GATE_PATHS` and `AFFECTED_TESTS_SCRIPTS_WEB1_HOST_QUIESCE_WORKFLOW_PATHS` arrays (registration-only).
14. `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` — add duration floor (`1723\tfloor`) and shard-leg (`8`) rows for `tests/scripts/web1-quiesce-gate` and `tests/scripts/web1-host-quiesce-workflow`.
15. `plugins/soleur/test/preflight-discoverability-test.test.ts` — **(work phase only, NOT edited during planning)** bump `BASELINE_DECLARED_PROBES` from `130` to `131` with PLACEMENT/TRUTH/NO-SUBSTITUTE provenance comment for this plan's genuine `credentials_required` Better Stack Logs probe.

## Files to Create

1. `tests/scripts/lib/web1-quiesce-gate.sh` — fail-closed sourced gate library enforcing Q1 freeze, Q2 drain, B1–B5 non-reusable boundaries & connection-class zero counts, Q4 off-host controls & actual-off proof, exact pre/post & release-delta inventory + persistent write-sink census, retained root-disk & DSAR continuity, Phase 2.2 observability signal coverage (`uncovered=HOLD`), and live GitHub API freeze-window containment (zero `local plan_json`, zero `trap ... RETURN`).
2. `tests/scripts/test-web1-quiesce-gate.sh` — deterministic TDD battery with ADR-193 self-test, non-tautological `CASES` conservation, `MIN_CASES` floor, direct non-subshell `set -euo pipefail + set -T` caller-trap preservation test, full Q1–Q4/B1–B5/inventory/write-sink/root-disk/DSAR/Phase-2.2-observability/live-freeze positive & negative controls, and `cmp -s`-verified library-copy mutation controls.
3. `.github/workflows/web1-host-quiesce.yml` — sanctioned manual-only (`workflow_dispatch`) Q4 quiescence & freeze-containment verification workflow with AP-024 read-only `preview` separated from independently reviewer-gated read-only `verify` (`environment: web-platform-infra-apply`, `--expected-kind host_quiesce`, zero write/Terraform/SSH/Doppler credentials).
4. `tests/scripts/test-web1-host-quiesce-workflow.sh` — structural + PyYAML + `cmp -s` mutation test suite verifying `workflow_dispatch`-only trigger, AP-024 credential/step separation, zero write/Terraform/SSH/TOFU/Doppler operations, `--expected-kind host_quiesce`, `refs/heads/main` + `run_attempt == 1` + verbatim `confirm_manifest_sha256`, `per_page=100` freeze containment, `if: always()` temp shredding, and byte-ceiling compliance.

**Explicitly untouched (verified zero diff before merge):** `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/web-platform-release.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, `docs/legal/**`, `scripts/encryption-posture-ledger.json`, runtime `plugins/soleur/` (only `plugins/soleur/test/preflight-discoverability-test.test.ts` baseline metadata bump during work phase), and zero parallel `tests/scripts/test-web1-replacement-recovery.sh` or generic collector.

## Open Code-Review Overlap

Live query (`gh issue list --label code-review --state open --limit 200`, 2026-12-26) against every file in `## Files to Edit` returned 3 open issues:

- **#7942 (`scripts/test-all.sh`, `.github/workflows/infra-validation.yml` — two mutation batteries in `plugins/soleur/test/` named `*.mutation.sh` run in no gate):** **Acknowledged.** Unrelated pre-existing plugin test naming issue; our new suites follow canonical `tests/scripts/test-*.sh` naming and are explicitly registered across `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, and `infra-validation.yml`.
- **#14542 (`scripts/lib/test-affected-paths.sh` — heartbeat `.tf` files not declared for heartbeat-reprovision-parity):** **Acknowledged.** Unrelated heartbeat-guard concern; our edit to `test-affected-paths.sh` is strictly registration-only for the two new Vehicle #2 quiesce suites.
- **#14550 (`scripts/lib/test-affected-paths.sh` — F23 heartbeat guard):** **Acknowledged.** Unrelated heartbeat-guard concern; zero overlap with Vehicle #2's new `AFFECTED_TESTS_SCRIPTS_WEB1_*QUIESCE*_PATHS` arrays.

## User-Brand Impact

- **If this lands broken, the user experiences:** A fail-open quiescence, F/R saved-plan, absent-create recovery, stock/placement, LB-transition, or observability-coverage gate during future immutable web-1 replacement could allow detaching the sole-copy LUKS workspace volume while writers are active, booting onto an unmounted `/mnt/data` root-disk fallback, flipping LB weights onto an ineligible or drained host, reusing stale evidence across B1–B5, or misclassifying an uncertain partial failure as `absent` — risking single-user workspace data loss or a total platform outage.
- **If this leaks, the user's workflow and credentials are exposed via:** An AP-024 credential boundary collapse granting write/apply/SSH/Doppler credentials to `web1-host-quiesce.yml`, a `host_quiesce` manifest bypassing `--expected-kind` isolation to reach a mutating Terraform apply workflow, or scratch verification files leaking into public GitHub Actions logs/artifacts.
- **Brand-survival threshold:** `single-user incident`
- **Sign-off & review gates:** `requires_cpo_signoff: true` is set in frontmatter; `soleur:engineering:review:user-impact-reviewer` MUST run during review phase. No public security, PQ, loopback, or universal-encryption claim is made or authorized by this prerequisite.

## GDPR / Compliance Gate (Advisory)

Triggered by `brand_survival_threshold: single-user incident`. Advisory assessment (not legal advice; CLO sign-off remains mandatory before any future production dispatch):

- **Regulated-data surfaces touched:** None. Zero database schemas, migrations, auth flows, API routes, legal documents (`docs/legal/**`), or canonical encryption ledger rows (`scripts/encryption-posture-ledger.json`) are modified.
- **DSAR/erasure & retained-root-disk gate modeling:** `web1_quiesce_verify_retained_root_disk_and_dsar` encodes the controlling plan's Art. 5(2) decommission record, `keep_disk=true` residue accountability (refusing D38 "next replace clears residue" and secure-erasure claims), mapper-backed DSAR export staging, and cross-host erasure reconciler continuity checks as fail-closed deterministic gates without altering any legal text.
- **Synthesized fixtures only (`cq-test-fixtures-synthesized-only`):** Zero real server/volume/placement IDs, zero `10.0.1.10`, zero real emails; `.github/workflows/web1-host-quiesce.yml` runs with `umask 077`, uploads zero workflow artifacts, and shreds scratch files in `if: always()`.

## Infrastructure (IaC)

### Terraform changes

- **None in this PR.** Zero files under `apps/web-platform/infra/**` are edited.

### Apply path

- **No apply path in this PR or in `.github/workflows/web1-host-quiesce.yml`.** `web1-host-quiesce.yml` is strictly a manual `workflow_dispatch` read-only quiescence & freeze-containment verification workflow with zero Terraform commands and zero write/apply/SSH/Doppler credentials.

### Host fan-out

- Not applicable: zero HCL edits and zero host-creating workflows in this PR.

### Distinctness / drift safeguards

- `web1-host-quiesce.yml` uses per-run concurrency groups (`web1-host-quiesce-preview-${{ github.run_id }}`, `web1-host-quiesce-verify-${{ github.run_id }}`), zero `terraform`, and zero `cf-tunnel-ssh-bridge`, preventing any interference with `terraform-apply-web-platform-host`, `web-1-swap`, or F7.

### Vendor-tier reality check

- Uses only existing GitHub Actions runner capabilities, read-only `GITHUB_TOKEN` (`contents: read, pull-requests: read, actions: read`), and the existing `web-platform-infra-apply` GitHub environment. Zero new vendor resources, secrets, endpoints, or billing tiers are introduced.

## Observability

```yaml
liveness_signal:
  what: "SOLEUR_WEBHOOK_TLS_HEALTH rows in L3 Better Stack Logs for web-1 and web-2 private-network terminators plus deterministic VERDICT=PASS|VERIFIED|ELIGIBLE_FOR_F_GATE|HOLD stdout and step-summary lines from web1-host-quiesce.yml and tests/scripts/lib/web1-quiesce-gate.sh"
  cadence: "Existing periodic emitter for SOLEUR_WEBHOOK_TLS_HEALTH (trailing 30m read); on-demand per workflow_dispatch for web1-host-quiesce.yml"
  alert_target: "Existing webhook TLS monitors and GitHub Actions ::error:: workflow failure annotations; zero alert-SQL changes"
  configured_in: "apps/web-platform/infra/soleur-webhook-tls.sh, tests/scripts/lib/web1-quiesce-gate.sh, and .github/workflows/web1-host-quiesce.yml"
error_reporting:
  destination: "L6 GitHub Actions workflow logs and ::error:: annotations; L3 Better Stack Logs for existing host-local TLS floor rows"
  fail_loud: "Every Q1–Q4 quiescence, B1–B5 non-reuse, inventory/write-sink, retained-root-disk, DSAR, F/R saved-plan, recovery-classification, stock/placement, LB-transition, or Phase 2.2 observability-coverage failure emits explicit VERDICT=HOLD (or status=uncovered=HOLD) with stage and reason and exits non-zero"
failure_modes:
  - mode: "Q4 or Q/F/R/LB/recovery manifest fails RFC 8785 pre-parse, kind isolation (--expected-kind host_quiesce), pre-create null/computed-ref rules, or evidence/B2 hash binding"
    detection: "L6 workflow log ::error:: from scripts/lib/command-manifest.py grade in both preview and independent verify jobs"
    alert_route: "Terminates workflow immediately with VERDICT=HOLD before any API readback or F-gate eligibility verdict"
  - mode: "Q1 freeze fails open, Q2 drain relies on weight 0 or misses lease/worktree/pending artifacts, or B1–B5 bundle is reused across mutations or violates connection-class zero counts"
    detection: "L6 workflow log VERDICT=HOLD stage=<q1_freeze|q2_drain|boundary> reason=<token> from web1-quiesce-gate.sh; L3 Better Stack Logs quiet-window WARN+ rows"
    alert_route: "Blocks Q3/Q4/F progression and keeps existing serving weights intact"
  - mode: "Q4 off-host controls fail (ACPI-only, mountpoint/mapper active, actual provider status != off), exact pre/post or release-delta inventory drifts, root-disk fallback occurs, or DSAR/retained-root-disk record is missing"
    detection: "L6 workflow log VERDICT=HOLD stage=<q4_offhost|inventory_sinks|root_disk_dsar> reason=<token> from web1-quiesce-gate.sh"
    alert_route: "Refuses F-gate eligibility; sole-copy LUKS volume remains untouched"
  - mode: "Any required replacement observability signal lacks an existing-reader extension or synthetic no-SSH positive control (detection + readback), or an overlapping release/apply run fires during freeze"
    detection: "L6 workflow log VERDICT=HOLD status=uncovered=HOLD signal=<id> from web1_quiesce_verify_observability_coverage and live freeze containment check; L3 Better Stack SOLEUR_WEBHOOK_TLS_HEALTH confirms terminator health floor"
    alert_route: "Holds progression and keeps freeze active until coverage and containment are green"
  - mode: "Phase F detach, Phase R replace, absent-create recovery, stock/placement/volume freshness, or Q3/LB_REPOINT/RESTORE saved-plan gate detects out-of-scope or unsafe mutation"
    detection: "L6 workflow log ABORT / HOLD from web1_replace_gate_phase_f, web1_replace_gate_phase_r, web1_recovery_classify, web1_birth_gate_recovery_absent_create, stock_preflight_web1_evidence_gate, and cf_lb_gate_web1_replacement_transition"
    alert_route: "Terminates entire dispatch immediately with zero destructive action and routes to fresh attempt-1 classification"
logs:
  where: "L6 GitHub Actions run logs and job step summaries (zero artifact uploads, zero secret/raw-key dumps); L3 Better Stack Logs for SOLEUR_WEBHOOK_TLS_HEALTH"
  retention: "Existing GitHub Actions and Better Stack retention only; zero new log sink or persistent evidence store"
discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5"
  expected_output: "SOLEUR_WEBHOOK_TLS_HEALTH"
  credentials_required: "Doppler soleur/prd_terraform BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} — Better Stack Logs exposes no unauthenticated read surface, and no public endpoint proves live web-1/web-2 host-local private-network TLS floor rows without SSH; a source grep proves only that the emitter exists"
```

## Task Design

```yaml
tasks:
  - task: "web1-host-quiesce"
    trigger: "Manual workflow_dispatch only on .github/workflows/web1-host-quiesce.yml with mode (preview|verify); zero push, schedule, pull_request, pull_request_target, or workflow_run triggers"
    services: "Reads committed repo gates/scripts, GitHub Actions run context, and (in verify only) read-only GitHub REST API via GITHUB_TOKEN (contents: read, pull-requests: read, actions: read) under reviewer-gated environment web-platform-infra-apply; zero write/apply/dispatch/SSH/Doppler credentials in either job"
    next: "Nothing automatic; preview emits command_manifest_sha256 for verbatim approval, and verify emits deterministic VERDICT=VERIFIED|HOLD without mutating git, hosts, volumes, LB, DNS, or Terraform state"
    human_reentry: "Inspect preview summary command_manifest_sha256 and valid_until, then approve web-platform-infra-apply environment gate with exact confirm_manifest_sha256; on any HOLD verdict resolve the named stage failure and dispatch a fresh attempt-1 manifest"
    dedupe: "Recomputed RFC 8785 command_manifest_sha256 + confirm_manifest_sha256 verbatim match + --expected-kind host_quiesce + github.run_attempt == '1' refusal + B2 and evidence_bundle.bundle_sha256 cryptographic pins"
    source_dedupe: "not a ticket source"
```

## Architecture Decision (ADR/C4)

### ADR

No new ADR or ADR amendment is required for this non-destructive prerequisite: it operationalizes **ADR-148** (distinct gated dispatch), **ADR-129** (sourced library trap discipline), **ADR-193** (non-tautological test conservation), **ADR-241** (Tier-B main-only environments), **ADR-263** (fresh-boot LUKS), **ADR-346** (replacement controls), and the controlling master plan's binding CTO rulings (plus CTO Rulings T1–T4 recorded in `decision-challenges.md`).

### C4 views

**No C4 impact — verified by running `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS on 2026-12-26):**

- Zero new external human actors, external systems/vendors, containers, persistent data stores, Resend emitters, Inngest cron monitors, or plugin agents are added.
- Live topology remains completely unchanged; `web1-host-quiesce.yml` is a manual-only read-only verification workflow inside the already-modeled `github` system.

## Encryption Posture

No new persistent store, network connection, recipient, legal disclosure, or canonical encryption ledger row (`scripts/encryption-posture-ledger.json`) is introduced by this prerequisite. Existing public LUKS disclosures in `docs/legal/privacy-policy.md` and `scripts/encryption-posture-ledger.json` remain completely untouched. The entries below are structurally scoped strictly to the new non-destructive verification gates authored here (`disclosed_as: "not-publicly-claimed"`).

```yaml
at_rest:
  - store: "ephemeral runner-local Q4 quiescence manifest, B2 boundary, and evidence JSON scratch files during web1-host-quiesce.yml execution (no new persistent store; existing hcloud_volume.workspaces_luks public posture unchanged)"
    mechanism: "ephemeral-runner-umask077-shred"
    evidence: "web1-host-quiesce.yml sets umask 077, keeps work files local under RUNNER_TEMP with zero artifact upload, and shreds/removes all scratch files in EXIT trap (preview) and if: always() (verify)"
    defends_against: "accidental publication of quiescence verification scratch payloads in public GitHub Actions logs or workflow artifacts"
    does_not_defend: "compromised GitHub-hosted runner kernel/memory during active step execution, or manual disclosure of workflow inputs outside GitHub Actions"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable for ephemeral runner scratch: verified statically by tests/scripts/test-web1-host-quiesce-workflow.sh"
in_transit:
  - connection: "new verification-gate claim for read-only GitHub REST API freeze-containment queries inside web1-host-quiesce.yml (no live SSH dial, Hetzner API call, or HCL edit in this PR)"
    tls: "HTTPS TLS 1.2+ via GitHub CLI gh api using read-only GITHUB_TOKEN"
    cert_verification: "on"
    does_not_defend: "compromised GitHub API endpoint, forged offline evidence JSON outside live GitHub API readback, or unverified future live actuation transport"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — Multi-phase `soleur.command_manifest.v1` quiesce & Q/F/R/LB semantic allowlist + strict kind isolation

**Property.** `scripts/lib/command-manifest.py` admits `Q4` manifests exclusively under `command.kind == "host_quiesce"` (`--expected-kind host_quiesce`, `.github/workflows/web1-host-quiesce.yml`, empty `targets`/`secret_refs`, `saved_plan_sha256 == null`, valid `b2_bundle_sha256` distinct from `evidence_bundle.bundle_sha256`), enforces closed semantic allowlists for `Q1`/`Q2`/`Q3`/`Q4`/`F`/`R`/`IDENTITY_ATTEST`/`VERIFY`/`LB_REPOINT`/`RESTORE`/`POST_RELEASE_VERIFY` with distinct F-vs-R RFC 8785 digests and pre-create `new_server_id == null` + computed server ref on `R`, and keeps `APEX_UPDATE`/`DEPLOY_FAILBACK`/`FINAL_RELEASE`/`UNPAUSE`/`LISTENER_HANDOFF` fail-closed.

**Assembly.** `.github/workflows/web1-host-quiesce.yml` (`preview` and `verify`), `.github/workflows/web1-hostkey-capture.yml`, and `.github/workflows/web1-mgmt-failover.yml` all route through `python3 -I scripts/lib/command-manifest.py grade` with explicit `--expected-kind`, making `validate_manifest`, `check_semantic_allowlist`, and `grade` the single chokepoint across all phases and command kinds.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Submit a valid `Q4` (`kind: "host_quiesce"`) manifest with `--expected-kind terraform_saved_plan_apply`, `--expected-kind readback_verify`, or `--expected-kind hostkey_verify` (or with `--graded-plan-sha256`) | RED — cross-kind isolation rejects immediately (`command_kind_mismatch`) |
| Set `allow_direct_argv: true`, `require_actual_off: false`, reuse `b2_bundle_sha256 == evidence_bundle.bundle_sha256`, or add a second unauthorized target beside `hcloud_volume_attachment.workspaces_luks` in `F` (or a fifth target in `R`) | RED — closed semantic allowlist rejects even with valid recomputed `command_manifest_sha256` |
| Supply a non-null `new_server_id` in `R` (`pre_create`), omit `computed_server_ref`, set `automount: true` or `shutdown_before_deletion: true`, or submit an unregistered phase (`APEX_UPDATE`, `UNPAUSE`) | RED — schema / semantic allowlist fails closed |
| Harness / dispatch vacuity: neuter `test-command-manifest.sh` assertion accounting or drop below raised `MIN_CASES` | RED — ADR-193 self-test, non-tautological `CASES` conservation, and `MIN_CASES` floor fail |
| Must-PASS non-canonical input: valid `Q4`, `F`, and `R` manifests with permuted JSON key order and synthesized sequential IDs (`200000001`, `300000001`, `400000001`) | PASS (rc 0) with identical RFC 8785 digest across key-order permutations and distinct digests between `F` and `R` |

### Guard 2 — Quiescence Q1–Q4 chronology, B1–B5 non-reuse, exact inventory/write-sinks, DSAR, and Phase 2.2 observability coverage

**Property.** `tests/scripts/lib/web1-quiesce-gate.sh` returns PASS (exit 0) if and only if Q1 freeze is continuous and fail-closed (without requiring agent zero), Q2 drains write-capable work with weights unchanged, each B1–B5 boundary carries a unique non-reusable bundle matching its sole authorized mutation and exact connection-class zero counts, Q4 proves off-host writer-stop/sync/unmount/cryptclose/mapper-inactive and actual provider `status="off"` strictly after B2, pre/post (and B5 release-delta) inventories match exact path/type/size/hash/symlink with mapper-backed persistent write sinks and zero root-disk fallback, retained root disk (`keep_disk=true`) and DSAR continuity are verified, every required Phase 2.2 replacement observability signal passes existing-reader + synthetic no-SSH positive-control detection and readback (else `uncovered=HOLD`), and zero overlapping release/apply runs exist during the freeze window.

**Assembly.** Every verification path in `.github/workflows/web1-host-quiesce.yml` and `tests/scripts/test-web1-quiesce-gate.sh` flows through `web1_quiesce_grade_q4_bundle` (an isolated subshell function with zero global `RETURN`/`EXIT` trap leakage) and its stage verifiers in `tests/scripts/lib/web1-quiesce-gate.sh`.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Reorder timestamps so Q4 starts before B2 (`q4.started_at < b2.verified_at`), or Q2 drops `old_web1_weight` to `0` before B1, or reuse B2's `bundle_id`/`bundle_sha256` for Q4-exit/F-entry (or B3 for `APEX_UPDATE`) | RED — monotonic chronology & boundary non-reuse reject (`HOLD`) |
| Set `acpi_only: true`, `provider_status: "stopping"`, `mapper_active: true`, `exempt_configured: true`, `root_disk_fallback_detected: true`, or leave a second unclassified connection class / 1 open web-2 customer WS at B5 | RED — Q4 off-host / connection-class / write-sink verifier rejects (`HOLD`) |
| Alter one file's SHA-256 or symlink target in `post_json` (while keeping file count >= baseline), omit 1 of the 13 required observability signals, set `synthetic_control_readback_verified: false` on a second signal, or inject 1 `waiting` or boundary-spanning `web-platform-release.yml` run | RED — exact inventory / `uncovered=HOLD` / live freeze containment rejects |
| Harness / library-copy vacuity: neuter any stage check in a `cmp -s`-verified scratch copy of `web1-quiesce-gate.sh`, invoke `web1_quiesce_grade_q4_bundle` directly (non-subshell) under `set -euo pipefail + set -T` to assert zero caller-trap mutation, or drop below `MIN_CASES` | RED — mutation control / ADR-129 caller-trap test / ADR-193 floor fail |
| Must-PASS non-canonical input: Q1 with `agent_sessions_live: 3` (drained to `0` in Q2), B1 with nonzero proven read-only web-2 connections (`web2_readonly_connections: 5`), and B5 with a valid pre-approved `release_delta_json` adding 1 expected file | PASS (rc 0) — proves non-over-rejecting Q1/B1/B5 semantics |

### Guard 3 — Opt-in web-1 F/R saved-plan, 21-phase recovery, absent-create, stock/placement/attachment, and LB-transition gates (preserving generic web-1 refusals)

**Property.** Generic `web_host_replace_gate` and `web_host_birth_gate` unconditionally continue refusing `web-1` outright; opt-in `web1_replace_gate_phase_f`, `web1_replace_gate_phase_r`, `web1_recovery_classify`, `web1_birth_gate_recovery_absent_create`, `stock_preflight_web1_evidence_gate`, and `cf_lb_gate_web1_replacement_transition` admit a plan or recovery transition if and only if its exact phase address/action/attribute allowlist, physical IDs, create-time placement group, `automount=false`, `keep_disk=true`, fresh live stock/placement/volume state, healthy retained web-2 fallback, and canonical 21-phase recovery state hold.

**Assembly.** All six opt-in functions reside inside their canonical existing libraries (`tests/scripts/lib/web-host-replace-gate.sh`, `tests/scripts/lib/web-host-birth-gate.sh`, `tests/scripts/lib/stock-preflight-gate.sh`, `tests/scripts/lib/cf-lb-overlay-gate.sh`) and are exercised by their existing test batteries (`test-web-host-replace-gate.sh`, `test-web-host-birth-gate.sh`, `test-stock-preflight-gate.sh`, `test-cf-lb-overlay-gate.sh`), with zero parallel recovery suite.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Call generic `web_host_replace_gate` or `web_host_birth_gate` with `web-1`, OR present a `["forget"]`-only F plan, OR add a second resource change (`cloudflare_record.app` or web-2 server) alongside a compliant first resource in F, R, absent-create, or Q3/LB_REPOINT/RESTORE | RED — generic by-name refusal and opt-in exact allowlists reject |
| Omit create-time `placement_group_id` on R (or add an action on `hcloud_placement_group.web_spread`), set `automount: true`, `shutdown_before_deletion: true`, `actions: ["delete","create"]` on `hcloud_volume_attachment.workspaces_luks`, or pass detach-succeeded/readback-failed evidence to R | RED — Phase R / F-unassigned gate rejects |
| Feed `.configuration`-only or unknown-mount-state evidence into `web1_recovery_classify` / `web1_birth_gate_recovery_absent_create`, pass stale/unavailable stock or full placement group to `stock_preflight_web1_evidence_gate`, or pass B3 for `APEX_UPDATE` / loss-of-active-LB-precedence to `cf_lb_gate_web1_replacement_transition` | RED — recovery classifier (`HOLD_UNKNOWN`), absent-create, stock/placement, and LB-transition gates reject |
| Harness / library-copy vacuity: `cmp -s`-verified mutation neutering the F/R/absent-create/stock/LB gate arm in a scratch copy of each library, plus ADR-193 conservation | RED — proves every opt-in arm is load-bearing |
| Must-PASS non-canonical input: Phase R saved plan containing Terraform 1.10 nested empty `after_unknown` skeletons + no-op web-2/volume/placement resources + synthesized IDs (`200000001`/`200000002`/`300000001`/`400000001`), and `Q3`/`LB_REPOINT`/`RESTORE` plans with no-op monitor/notification entries | PASS (rc 0) — proves Terraform 1.10 real-plan compatibility and no-op tolerance |

### Guard 4 — AP-024 read-only manual Q4 workflow & repo-wide census compliance

**Property.** `.github/workflows/web1-host-quiesce.yml` triggers exclusively on `workflow_dispatch`, grants zero `environment:` and zero `secrets.*` to `preview`, gates `verify` under `environment: web-platform-infra-apply` with strictly read-only permissions (`contents: read, pull-requests: read, actions: read`), zero write/Terraform/SSH/TOFU/Doppler credentials, `--expected-kind host_quiesce`, `refs/heads/main`, `run_attempt == 1`, verbatim `confirm_manifest_sha256`, `per_page=100` freeze-containment API queries, and `if: always()` scratch shredding, while passing all repo-wide workflow, trap, ratchet, preamble, parity, and shard censuses.

**Assembly.** Verified by `tests/scripts/test-web1-host-quiesce-workflow.sh` (PyYAML structural checks + `cmp -s` workflow mutation battery) AND every live repo-wide census (`web-hosts-generic.test.sh`, `test-plan-gate-preamble.sh`, `test-no-tofu-ssh.sh`, `test-infra-privileged-tier-census.sh`, `terraform-target-parity.test.ts`, `r2-p4-fence.test.sh`, `jump-flip-preflight.test.sh`, `workflow-file-size.test.ts`, `check-workflow-duplicate-keys.py`, `lint-actions-event-policy.py`, `lint-shell-trace-credential-refusal.test.sh`, `lint-trap-tempfile-ownership.test.sh`, `lint-orphan-test-suites.sh`, `scripts-shard-totality.test.sh`).

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Add `push:`, `schedule:`, `pull_request:`, or `workflow_run:` trigger, or add workflow-level `defaults:`, or share `terraform-apply-web-platform-host` / `web-1-swap` concurrency group | RED — manual-only trigger, hygiene, and F7 isolation checks fail |
| Add `environment:`, `secrets.*`, `contents: write`, `infra-credentials`, `terraform`, `ssh-keyscan`, or `cf-tunnel-ssh-bridge` to `preview` or `verify`, or add a second step calling `per_page=10` | RED — AP-024 credential/non-dial isolation and `components.test.ts` pagination checks fail |
| Remove `--expected-kind host_quiesce`, `refs/heads/main`, `run_attempt == 1`, `confirm_manifest_sha256`, or `if: always()` shred cleanup from `verify` | RED — independent verification / replay-refusal / cleanup checks fail |
| Harness / dispatch vacuity: `cmp -s` unchanged mutant copy or dropped assertions below `MIN_CASES` in `test-web1-host-quiesce-workflow.sh` | RED — ADR-193 self-test and floor fail |
| Must-PASS non-canonical input: add a benign read-only diagnostic echo step in `preview` | PASS (rc 0) — proves structural invariants rather than brittle line-count equality |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Implement non-destructive Vehicle #2 prerequisite for Epic #14081 (Ref #14081, NEVER Closes #14081): `web1-host-quiesce.yml` + web-1 replacement/Q/F/R/recovery/observability gates and existing-battery tests (Phase 2.1–2.2 of the controlling plan...)" | Technical Approach §§1–4, Files to Edit/Create, AC1–AC7 | mapped |
| 2 | "with synthesized fixtures only, zero production dispatch, and ZERO edits that trigger `apply-web-platform-infra.yml` push applies on merge (zero edits to `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/web-platform-release.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, `docs/legal/**`, or `scripts/encryption-posture-ledger.json`)." | Overview exclusions, GDPR Gate, CTO Ruling T4, AC8, AC10 | mapped |
| 3 | "Follow the exact non-destructive prerequisite precedent established by merged Vehicle #4 (PR #14592, `web1-mgmt-failover.yml`) and merged Vehicle #5 (PR #14684, `web1-hostkey-capture.yml`) already on origin/main." | Technical Approach §§1, 2, 4, Research Insights, CTO Rulings T1–T4 | mapped |
| 4 | "NO parallel `tests/scripts/test-web1-replacement-recovery.sh` and NO generic collector... fold recovery/Q/F/R/placement/inventory/fallback/observability cases into the existing web-host replace/birth/stock/LB batteries + dedicated `web1-quiesce-gate.sh` + `test-web1-quiesce-gate.sh` + `test-web1-host-quiesce-workflow.sh`" | Cut List, Technical Approach §§2–4, Files to Edit/Create, AC2–AC6, AC10 | mapped |
| 5 | "Generic `web_host_replace_gate` and `web_host_birth_gate` MUST keep refusing `web-1` outright! Add dedicated opt-in web-1 Q/F/R/recovery functions in those existing gate libraries... so existing web-1 refusals remain 100% intact and untouched!" | Technical Approach §3, CTO Ruling T3, Guard 3, AC4, AC5 | mapped |
| 6 | "Zero `trap ... RETURN` in sourced shell libs (use Python `tempfile.TemporaryDirectory()` or subshell function `fn() ( ... trap ... EXIT )`). All repo-wide CI censuses explicitly enumerated..." | Technical Approach §§2, 5, Guard 2, Guard 4, AC8, AC9 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/lib/command-manifest.py` + `tests/scripts/test-command-manifest.sh` (`host_quiesce` + Q/F/R/LB/verify allowlists) | Ask 1 & 3 ("Follow the exact non-destructive prerequisite precedent established by merged Vehicle #4... and merged Vehicle #5...") + CTO Ruling T1 | asked |
| `tests/scripts/lib/web1-quiesce-gate.sh` + `tests/scripts/test-web1-quiesce-gate.sh` (Q1–Q4, B1–B5, inventory/sinks, root-disk/DSAR, Phase 2.2 observability, live freeze containment) | Ask 1 & 4 ("dedicated `web1-quiesce-gate.sh` + `test-web1-quiesce-gate.sh`", "Phase 2.1–2.2 of the controlling plan") | asked |
| Opt-in functions in `web-host-replace-gate.sh`, `web-host-birth-gate.sh`, `stock-preflight-gate.sh`, `cf-lb-overlay-gate.sh` + existing-battery tests | Ask 4 & 5 ("fold recovery/Q/F/R/placement/inventory/fallback/observability cases into the existing web-host replace/birth/stock/LB batteries", "Add dedicated opt-in web-1 Q/F/R/recovery functions in those existing gate libraries") | asked |
| `.github/workflows/web1-host-quiesce.yml` + `tests/scripts/test-web1-host-quiesce-workflow.sh` | Ask 1 & 4 ("`web1-host-quiesce.yml`", "`test-web1-host-quiesce-workflow.sh`") + CTO Ruling T2 | asked |
| CI census registrations (`infra-validation.yml`, `test-all.sh`, `test-affected-paths.sh`, `suite-durations.tsv`, `suite-shard-legs.tsv`, `preflight-discoverability-test.test.ts` `130 → 131`) | Ask 6 ("All repo-wide CI censuses explicitly enumerated...") | asked |

### Split Assessment

- Subsystems touched: 4 — `scripts`, `tests`, `.github`, `plugins/soleur` (1-line baseline metadata only during work phase).
- Planned files: 19 (15 edited — 10 existing gate/manifest/battery files + 5 CI census/baseline files — and 4 created).
- Recommendation: **single PR** — already split out of Epic `#14081`'s 6-vehicle master plan as the non-destructive Vehicle #2 prerequisite (Phase 2.1–2.2), cleanly excluding all live HCL/workflow apply edits (`apps/web-platform/infra/**`, `apply-web-platform-infra.yml`, `web-platform-release.yml`) and keeping live actuation HOLD.

## Acceptance Criteria

- [ ] **AC1 — Multi-phase command manifest & strict kind isolation (`deterministic`):** `scripts/lib/command-manifest.py` adds `"host_quiesce"` to `SANCTIONED_COMMAND_KINDS` exclusively for `Q4` on `.github/workflows/web1-host-quiesce.yml` (`--expected-kind host_quiesce`), registers closed semantic allowlists for `Q1`/`Q2`/`Q3`/`Q4`/`F`/`R`/`IDENTITY_ATTEST`/`VERIFY`/`LB_REPOINT`/`RESTORE`/`POST_RELEASE_VERIFY`, enforces distinct F-vs-R RFC 8785 digests, pre-create `new_server_id == null` + computed server ref on `R`, and Q4 B2/evidence binding, keeps `APEX_UPDATE`/`DEPLOY_FAILBACK`/`FINAL_RELEASE`/`UNPAUSE`/`LISTENER_HANDOFF` fail-closed, and passes `bash tests/scripts/test-command-manifest.sh` with raised `MIN_CASES`.
- [ ] **AC2 — Q1–Q4 quiescence, B1–B5 non-reuse, inventory/write-sink, retained-root-disk & DSAR gates (`deterministic`):** `tests/scripts/lib/web1-quiesce-gate.sh` enforces Q1 continuous fail-closed freeze without requiring `agent_sessions_live == 0`, Q2 drain with weights unchanged, B1–B5 single-mutation non-reusable boundaries & exact connection-class zero counts (including post-restoration web-2 drain and post-R roster/boot-ID join), Q4 off-host controls & actual provider `status="off"` (refusing ACPI-only or B2 reuse for F), exact pre/post & B5 release-delta inventory + persistent write-sink mapper backing (zero root-disk fallback), `keep_disk=true` retained-root-disk/Art. 5(2) accountability, DSAR continuity interruption controls, and live GitHub API freeze-window containment (with zero `trap ... RETURN` and zero `local plan_json`).
- [ ] **AC3 — Phase 2.2 observability signal-coverage gate (`deterministic`):** `web1_quiesce_verify_observability_coverage` requires all 13 replacement observability signals to declare existing-reader extensions (zero generic collector, zero new persistent store, zero alert-SQL change), no-SSH paths, and synthetic positive-control detection + readback, emitting `VERDICT=HOLD` with `uncovered=HOLD` whenever any signal is missing or incomplete; `bash tests/scripts/test-web1-quiesce-gate.sh` passes including `cmp -s` library-copy mutations and direct non-subshell `set -euo pipefail + set -T` caller-trap preservation test.
- [ ] **AC4 — Opt-in Phase F, Phase R, and 21-phase recovery classifier in existing replace gate (`deterministic`):** Generic `web_host_replace_gate` and all existing constants/`allow` defs in `tests/scripts/lib/web-host-replace-gate.sh` remain untouched and continue refusing `web-1` outright; opt-in `web1_replace_gate_phase_f`, `web1_replace_gate_phase_r` (create-time placement, `automount=false`, `keep_disk=true`, Terraform 1.10 empty `after_unknown` skeleton, web-2/DNS/LB/tunnel/provisioner exclusion), and `web1_recovery_classify` (all 21 canonical phases, 12 failure/recovery rows, entire-dispatch termination, unknown→HOLD) pass inside `bash tests/scripts/test-web-host-replace-gate.sh`.
- [ ] **AC5 — Opt-in absent-create recovery, stock/placement/attachment evidence & LB-transition gates in existing batteries (`deterministic`):** Generic `web_host_birth_gate` continues refusing `web-1` outright; opt-in `web1_birth_gate_recovery_absent_create` (in `web-host-birth-gate.sh` calling `plan_gate_assert_readable` + `plan_gate_assert_classifiable`), `stock_preflight_web1_evidence_gate` (in `stock-preflight-gate.sh`), and `cf_lb_gate_web1_replacement_transition` (`Q3`, `LB_REPOINT`, `RESTORE` in `cf-lb-overlay-gate.sh` calling `plan_gate_assert_readable` + `plan_gate_assert_classifiable`) pass inside `test-web-host-birth-gate.sh`, `test-stock-preflight-gate.sh`, and `test-cf-lb-overlay-gate.sh`.
- [ ] **AC6 — Sanctioned manual-only Q4 workflow & AP-024 separation (`deterministic`):** `.github/workflows/web1-host-quiesce.yml` triggers ONLY on `workflow_dispatch`, keeps `preview` free of `environment:` and `secrets.*`, gates `verify` under `environment: web-platform-infra-apply` with strictly read-only permissions (`contents: read, pull-requests: read, actions: read`), zero Terraform/SSH/TOFU/Doppler/write credentials, `--expected-kind host_quiesce`, `refs/heads/main`, `run_attempt == 1`, verbatim `confirm_manifest_sha256`, `per_page=100` live freeze containment, and `if: always()` scratch shredding; `bash tests/scripts/test-web1-host-quiesce-workflow.sh` passes including `cmp -s` workflow mutation controls.
- [ ] **AC7 — Synthesized fixtures & zero ratchet bump (`deterministic`):** Zero real production server/volume/placement IDs (synthesized sequential IDs `200000001`+/`300000001`+/`400000001`+/`500000001`+ only), zero `10.0.1.10`, zero double-quoted `"web-1"` in added/edited non-markdown files, zero real emails; `bash apps/web-platform/infra/web-hosts-generic.test.sh` passes at `292 <= 292` and `437 <= 437` with zero edits to that file, and `scripts/lint-trap-tempfile-ownership.py --check-highwater` passes with 0 highwater growth.
- [ ] **AC8 — All repo-wide CI & workflow invariants green (`deterministic`):** Every invariant passes green on HEAD:
  - `bash tests/scripts/test-command-manifest.sh`
  - `bash tests/scripts/test-web1-quiesce-gate.sh`
  - `bash tests/scripts/test-web1-host-quiesce-workflow.sh`
  - `bash tests/scripts/test-web-host-replace-gate.sh`
  - `bash tests/scripts/test-web-host-birth-gate.sh`
  - `bash tests/scripts/test-stock-preflight-gate.sh`
  - `bash tests/scripts/test-cf-lb-overlay-gate.sh`
  - `bash apps/web-platform/infra/web-hosts-generic.test.sh`
  - `bash tests/scripts/test-plan-gate-preamble.sh`
  - `bash tests/scripts/test-no-tofu-ssh.sh`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `bash scripts/jump-flip-preflight.test.sh`
  - `bun test plugins/soleur/test/terraform-target-parity.test.ts`
  - `bash plugins/soleur/test/r2-p4-fence.test.sh`
  - `bun test plugins/soleur/test/workflow-file-size.test.ts`
  - `python3 -I .github/scripts/check-workflow-duplicate-keys.py`
  - `python3 -I scripts/lint-actions-event-policy.py`
  - `bash scripts/lint-shell-trace-credential-refusal.test.sh`
  - `bash scripts/lint-trap-tempfile-ownership.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` (with `BASELINE_DECLARED_PROBES` bumped `130 → 131` during work phase)
  - `python3 scripts/lint-guard-contract.py`
  - `python3 scripts/lint-infra-no-human-steps.py --changed`
  - `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch`
- [ ] **AC9 — Registration & shard-totality cleanliness (`deterministic`):** Both new suites (`tests/scripts/test-web1-quiesce-gate.sh` and `tests/scripts/test-web1-host-quiesce-workflow.sh`) are registered in `.github/workflows/infra-validation.yml`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`, passing `lint-orphan-test-suites.sh` and `scripts-shard-totality.test.sh`.
- [ ] **AC10 — Strict non-destructive boundary (`deterministic`):** `git diff origin/main...HEAD --name-only` contains ZERO files under `apps/web-platform/infra/`, ZERO edits to `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/web-platform-release.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, `docs/legal/`, `scripts/encryption-posture-ledger.json`, or runtime `plugins/soleur/` (only `plugins/soleur/test/preflight-discoverability-test.test.ts`), ZERO `tests/scripts/test-web1-replacement-recovery.sh`, and PR body cites `Ref #14081` (NEVER `Closes #14081`).

## Test Scenarios (TDD Plan)

Implement strictly test-first (RED → GREEN → REFACTOR) per `cq-write-failing-tests-before`:

1. **Phase 1 — Multi-Phase Command Manifest Extension (`tests/scripts/test-command-manifest.sh` → `scripts/lib/command-manifest.py`):**
   - RED: add tests for `Q4` (`kind: "host_quiesce"`), `Q1`/`Q2`/`IDENTITY_ATTEST`/`VERIFY`/`POST_RELEASE_VERIFY` (`kind: "readback_verify"`), `Q3`/`LB_REPOINT`/`RESTORE`/`F`/`R` (`kind: "terraform_saved_plan_apply"`), cross-kind rejection (`host_quiesce` vs `terraform_saved_plan_apply`/`readback_verify`/`hostkey_verify`), distinct F-vs-R RFC 8785 digests, pre-create `new_server_id=null` + computed server ref on `R`, B2-vs-evidence non-reuse on `Q4`, `allow_direct_argv: true` reject, and unregistered phase (`APEX_UPDATE`, `UNPAUSE`) fail-closed reject.
   - GREEN: implement `"host_quiesce"` and closed phase allowlists in `scripts/lib/command-manifest.py`; raise `MIN_CASES`.
2. **Phase 2 — Quiescence, Boundary, Inventory, DSAR & Phase 2.2 Observability Gate (`tests/scripts/test-web1-quiesce-gate.sh` → `tests/scripts/lib/web1-quiesce-gate.sh`):**
   - RED: create `tests/scripts/test-web1-quiesce-gate.sh` with ADR-193 self-test, non-tautological `CASES` conservation, direct non-subshell `set -euo pipefail + set -T` caller-trap preservation test, Q1 (allowing `agent_sessions_live > 0`), Q2 (rejecting weight-0-only drain), B1–B5 non-reuse & connection-class zero counts (including post-restoration web-2 drain & post-R roster/boot-ID join), Q4 off-host controls (rejecting ACPI-only & B2 reuse), exact pre/post + B5 release-delta inventory & persistent write-sink census (rejecting root-disk fallback & "not below baseline"), retained root-disk (`keep_disk=true`) & DSAR continuity interruption controls, Phase 2.2 observability 13-signal coverage (`uncovered=HOLD` on missing detection/readback/signal), live GitHub API freeze containment (`waiting`/`pending`/boundary-spanning runs), and `cmp -s`-verified library-copy mutations.
   - GREEN: implement `tests/scripts/lib/web1-quiesce-gate.sh`.
3. **Phase 3 — Opt-In Replacement, Birth-Recovery, Stock-Evidence & LB-Transition Gates in Existing Batteries:**
   - RED → GREEN in `tests/scripts/test-web-host-replace-gate.sh` → `tests/scripts/lib/web-host-replace-gate.sh` (`web1_replace_gate_phase_f`, `web1_replace_gate_phase_r` incl. Terraform 1.10 empty `after_unknown` skeleton, `web1_recovery_classify` across all 21 phases & 12 failure classes, plus preserving generic `web-1` refusal).
   - RED → GREEN in `tests/scripts/test-web-host-birth-gate.sh` → `tests/scripts/lib/web-host-birth-gate.sh` (`web1_birth_gate_recovery_absent_create` + preserving generic `web-1` birth refusal).
   - RED → GREEN in `tests/scripts/test-stock-preflight-gate.sh` → `tests/scripts/lib/stock-preflight-gate.sh` (`stock_preflight_web1_evidence_gate` reusing `_stock_fetch` seam).
   - RED → GREEN in `tests/scripts/test-cf-lb-overlay-gate.sh` → `tests/scripts/lib/cf-lb-overlay-gate.sh` (`cf_lb_gate_web1_replacement_transition` for `Q3`, `LB_REPOINT`, `RESTORE`, B3 non-reuse, stale-apex & loss-of-precedence aborts).
4. **Phase 4 — Manual-Only AP-024 Q4 Workflow (`tests/scripts/test-web1-host-quiesce-workflow.sh` → `.github/workflows/web1-host-quiesce.yml`):**
   - RED: create `tests/scripts/test-web1-host-quiesce-workflow.sh` verifying `workflow_dispatch`-only trigger, AP-024 read-only `preview` vs reviewer-gated read-only `verify`, zero Terraform/SSH/TOFU/Doppler/write credentials, `--expected-kind host_quiesce`, `refs/heads/main`, `run_attempt == 1`, verbatim `confirm_manifest_sha256`, `per_page=100` freeze containment, `if: always()` shred cleanup, byte ceiling, and `cmp -s` workflow mutations.
   - GREEN: create `.github/workflows/web1-host-quiesce.yml`.
5. **Phase 5 — Repo-Wide Registrations & Full Invariant Sweep:**
   - Register the 2 new suites in `.github/workflows/infra-validation.yml`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.
   - Bump `BASELINE_DECLARED_PROBES` `130 → 131` in `plugins/soleur/test/preflight-discoverability-test.test.ts` with exact PLACEMENT/TRUTH/NO-SUBSTITUTE provenance comment.
   - Run all 25 AC8 suites and verify AC10 zero-touch boundary.

## Domain Review

**Domains relevant:** engineering, operations, legal, product. (No UI surface — Product/UX Gate tier is `NONE`.)

### Engineering

**Status:** reviewed — binding CTO technical rulings T1–T4 obtained and recorded in `knowledge-base/project/specs/feat-one-shot-14081-web1-quiesce-replacement-gates/decision-challenges.md` (`host_quiesce` kind isolation, AP-024 read-only `preview` + reviewer-gated read-only `verify` in `web1-host-quiesce.yml`, opt-in `web1_*` functions preserving generic refusals and `#7044` `EXPECTED_EXCLUSIONS`, zero-bump literal/ratchet discipline).
**Assessment:** Every gate follows repo-canonical fail-closed patterns (ADR-129, ADR-148, ADR-193, ADR-241, AP-024, PR `#14592` & PR `#14684` learnings).

### Operations

**Status:** reviewed (non-destructive prerequisite scope).
**Assessment:** Zero live dispatch, zero Terraform apply, zero HCL edits, zero push-release trigger, and zero file collision with `#14408`.

### Legal

**Status:** reviewed (advisory GDPR gate complete; zero legal/ledger edits).
**Assessment:** Zero regulated-data surfaces, zero legal-doc or canonical-ledger changes, new-claim-only `disclosed_as: "not-publicly-claimed"`, synthesized fixtures only, and fail-closed DSAR/retained-root-disk accountability gates. Full CLO compliance re-review remains mandatory before any future production dispatch per the controlling master plan.

### Product

**Status:** `brand_survival_threshold: single-user incident` confirmed (`requires_cpo_signoff: true`); `soleur:engineering:review:user-impact-reviewer` required at review time. No UI surface (`Product/UX Gate: NONE`).

## Sharp Edges

- **CTO Ruling T4 — `web-hosts-generic.test.sh` raw byte scan (`N_IP <= 292`, `N_KEY <= 437`):** `count_lit '"web-1"'` scans raw bytes, NOT ASTs — even a single-quoted Python string containing embedded double quotes `'hcloud_server.web["web-1"].id'` increments `N_KEY` to `438` and fails CI! Always construct such strings programmatically from `CANONICAL_WEB1_KEY = 'web-1'` (Python) or `jq --arg w1 'web-1'` (Bash), and use `10.0.1.12` / RFC 5737 / `200000001`+ in all fixtures.
- **CTO Ruling T3 — `test-plan-gate-preamble.sh` `EXPECTED_EXCLUSIONS`:** Do NOT add `plan_gate_assert_readable` to `web-host-replace-gate.sh` or `stock-preflight-gate.sh` (`#7044` tracks their exclusion via exact-set equality); DO call `plan_gate_assert_readable` + `plan_gate_assert_classifiable` in new functions of `web-host-birth-gate.sh` and `cf-lb-overlay-gate.sh`; NEVER declare `local plan_json` in `web1-quiesce-gate.sh`.
- **PR `#14684` learning — zero `trap ... RETURN` in sourced libraries:** Use Python `tempfile.TemporaryDirectory()` or subshell function `fn() ( ... trap 'rm -rf -- "$scratch"' EXIT ... )` and include a direct non-subshell `set -euo pipefail + set -T` caller-trap preservation test.
- **PR `#14684` learning — GitHub API pagination & freeze-boundary spanning runs:** Always pass `per_page=100` (never `per_page=10`), query all 3 `web-platform-release.yml` trigger arms (`push`, `workflow_run`, `workflow_dispatch`) plus `apply-web-platform-infra.yml`, and reject any run with `status != "completed"` OR (`max(created_at, updated_at) >= freeze_start_utc` and `conclusion != "skipped"`).
- **PR `#14592` learning — Terraform 1.10 nested empty `after_unknown` skeletons:** Always inspect `after_unknown` via leaf traversal (`.. | select(. == true)`) and include a must-PASS Terraform 1.10 empty nested skeleton fixture in `test-web-host-replace-gate.sh`.
- **PR `#14592` learning — `bash -c` flag ordering & ADR-193 conservation:** Place `case "$-" in *x*) exit 78 ;; esac; set -euo pipefail;` inside the `-c` payload (never `bash -euo pipefail -c`), and increment `CASES` at call sites / non-terminal assertion wrappers rather than inside `pass()`/`fail()`.
- **`fixture-relative-assert.test.sh`:** Every temp-dir fixture helper must call `assert_fixture_dir "$dest"` on the target path itself.
- **`BASELINE_DECLARED_PROBES`:** Live `origin/main` is `130`; bump `130 → 131` in `plugins/soleur/test/preflight-discoverability-test.test.ts` during implementation only (NOT during planning).
