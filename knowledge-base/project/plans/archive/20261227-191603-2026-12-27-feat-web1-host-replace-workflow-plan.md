---
title: "feat: AP-024 web1-host-replace verification workflow and remaining command-manifest allowlists"
date: 2026-12-27
branch: feat-one-shot-14081-web1-host-replace-workflow
status: in-progress
refs: [14081]
---

# Plan: AP-024 `web1-host-replace.yml` Verification Workflow & Remaining Command-Manifest Allowlists (`Ref #14081`)

## Overview

Deliver **PR-2** of the CTO-ruled non-mutating Gate G4 chain (`Ruled by CTO agent, 2026-12-27`, Item 3 Option B) while keeping **ALL live cloud and production mutations on strict HOLD**:

1. Extend `scripts/lib/command-manifest.py` with closed semantic allowlists for `APEX_UPDATE`, `DEPLOY_FAILBACK`, `FINAL_RELEASE`, and `UNPAUSE` (keeping `LISTENER_HANDOFF` explicitly fail-closed until post-replacement PR `#14408` / Gate G7).
2. Add the sanctioned manual-only AP-024 `.github/workflows/web1-host-replace.yml` verification workflow (`preview` + reviewer-gated read-only `verify`; zero `secrets.*`, zero Terraform apply, zero SSH/TOFU, zero `apps/web-platform/infra/**` changes) wiring the landed Vehicle #2 replacement, absent-create recovery, recovery classification, and live freeze-containment gates.
3. Add a full structural, `cmp -s`-verified mutation, and real-step-execution behavioral test suite (`tests/scripts/test-web1-host-replace-workflow.sh`), extend `tests/scripts/test-command-manifest.sh`, register the suite in all test-manifest/CI files, and update `knowledge-base/engineering/operations/runbooks/web1-replacement-dispatch-evidence-package.md` (§3.4 & Gate G4 status).

## Guard Contract

### Guard 1 — AP-024 `web1-host-replace.yml` & Replacement Command-Manifest Allowlists

**Property.** Every replacement-lifecycle manifest (`APEX_UPDATE`, `DEPLOY_FAILBACK`, `FINAL_RELEASE`, `UNPAUSE`) is accepted if and only if its exact phase-specific workflow, command kind, targets, canonical service/record parameters, post-create identity attestation, and distinct prior-bundle SHA-256 references match the closed allowlist; `LISTENER_HANDOFF` remains fail-closed; and `.github/workflows/web1-host-replace.yml` executes solely via `workflow_dispatch` with AP-024 credential separation (zero `secrets.*`, zero Terraform, zero SSH/TOFU), independent `refs/heads/main` + `run_attempt == 1` + verbatim `confirm_manifest_sha256` re-grading, live G8-compliant freeze-containment verification, Vehicle #2 gate execution, and `if: always()` scratch shredding.

**Assembly.** `scripts/lib/command-manifest.py` enforces RFC 8785 (JCS) canonicalization, strict pre-parse validation, attestation/evidence/plan-hash cross-binding, and closed per-phase allowlists; `.github/workflows/web1-host-replace.yml` delegates offline and read-only live verification to `scripts/lib/command-manifest.py`, `tests/scripts/lib/web-host-replace-gate.sh`, `tests/scripts/lib/web-host-birth-gate.sh`, and `tests/scripts/lib/web1-quiesce-gate.sh`; `tests/scripts/test-command-manifest.sh` and `tests/scripts/test-web1-host-replace-workflow.sh` validate every invariant with `cmp -s`-verified mutants and real workflow-step execution.

**Threat model.** Defends against (a) accidental push/schedule/PR execution of replacement workflows, (b) AP-024 credential leakage or unauthorized Terraform/SSH actuation during HOLD, (c) manifest replay, phase/kind confusion, bundle-hash reuse, SSH failback onto `web-1`, private-IP apex injection, or `web-2` release exception bypass, (d) unverified `LISTENER_HANDOFF` premature execution before post-replacement Gate G7, and (e) stale/truncated GitHub API freeze-containment blind spots or unshredded runner scratch files.

**Mutation matrix:**

| Mutant | Surface mutated | Expected failure class |
|---|---|---|
| Inject `push`/`schedule`/`pull_request`/`workflow_run` trigger or `defaults:`/`secrets.`/`terraform ` | `.github/workflows/web1-host-replace.yml` | Structural check fails closed (`workflow_dispatch only` / `AP-024` / `forbidden`) |
| Flip `allow_ssh_failback=true`, private IPv4 in `APEX_UPDATE`, `allow_web2_exception=true`, `allow_partial_unpause=true`, or reuse `evidence_bundle.bundle_sha256` | `scripts/lib/command-manifest.py` fixtures & script-copy mutants | `HOLD reason=semantic_allowlist` |
| Submit `LISTENER_HANDOFF` manifest or mutate `CANONICAL_WEB1_DEPLOY_SERVICE` / `CANONICAL_REPLACE_WORKFLOW` | `scripts/lib/command-manifest.py` | `HOLD reason=semantic_allowlist` (`no semantic allowlist registered for phase`) |
| Drop `event=${EVENT_ARM}`, downgrade `per_page=100` to `per_page=10`, add `// []` or `2>/dev/null`, or bypass `web1_replace_gate_phase_f`/`r`/`web1_birth_gate_recovery_absent_create`/`web1_recovery_classify` | `.github/workflows/web1-host-replace.yml` | Structural `cmp -s` mutation test + behavioral step test reject |

## Scope Boundaries

- **In scope:**
  - `scripts/lib/command-manifest.py`
  - `tests/scripts/test-command-manifest.sh`
  - `.github/workflows/web1-host-replace.yml`
  - `tests/scripts/test-web1-host-replace-workflow.sh`
  - `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `.github/workflows/infra-validation.yml`
  - `knowledge-base/engineering/operations/runbooks/web1-replacement-dispatch-evidence-package.md`
  - Archived plan/spec KB artifacts under `knowledge-base/project/{plans,specs}/archive/`
- **Strictly out of scope (HOLD):**
  - ZERO edits to `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, or `tests/scripts/lib/apply-refusals.sh`.
  - ZERO live cloud mutations, zero `workflow_dispatch`, zero Terraform apply/destroy/replace, zero legal/canonical-ledger edits.

## Acceptance Criteria

1. `scripts/lib/command-manifest.py` grades valid `APEX_UPDATE`, `DEPLOY_FAILBACK`, `FINAL_RELEASE`, and `UNPAUSE` manifests (with permutation-invariant RFC 8785 digests, strict attestation/evidence/distinct-bundle binding), rejects invalid mutations and non-reuse violations, and keeps `LISTENER_HANDOFF` fail-closed.
2. `.github/workflows/web1-host-replace.yml` is manual `workflow_dispatch`-only (`<=10` inputs), zero workflow-level `defaults:`/`concurrency:`, zero `secrets.*`, zero Terraform/SSH/TOFU, exposes `preview` and reviewer-gated read-only `verify`, wires `web1_replace_gate_phase_f`, `web1_replace_gate_phase_r`, `web1_birth_gate_recovery_absent_create`, `web1_recovery_classify`, and `web1_quiesce_verify_live_freeze_containment` (with G8 arm-named `per_page=100` queries and `total_count` checks), and shreds all scratch files in `if: always()`.
3. `tests/scripts/test-web1-host-replace-workflow.sh` passes structural, `cmp -s`-verified mutation, and real extracted step execution tests (positive + negative mutants) with canonical `assert_fixture_dir`, ADR-193 self-test, `MIN_CASES` floor, and zero literal double-quoted `web-1`.
4. All repo guards (`shellcheck`, `lint-guard-contract.py`, `lint-infra-no-human-steps.py`, `lint-trap-tempfile-ownership.py`, `lint-orphan-test-suites.sh`, `fixture-dir-operand-assert.test.sh`, `r2-p4-fence.test.sh`, `workflow-run-deploy-invariants.test.sh`, `web-hosts-generic.test.sh`, `scripts-shard-manifest.test.sh`, `preflight-discoverability-test.test.ts`, `terraform-target-parity.test.ts`) pass with zero regressions.
5. `web1-replacement-dispatch-evidence-package.md` documents §3.4 (`web1-host-replace.yml`) and updates Gate G4 status while preserving strict live-actuation HOLD and `Ref #14081`.
