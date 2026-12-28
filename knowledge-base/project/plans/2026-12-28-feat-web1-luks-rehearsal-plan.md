---
title: "feat(infra): add Gate G1 Layer 2 disposable Hetzner LUKS rehearsal root, AP-024 workflow, and pre-F parity gate (Ref #14081)"
type: feat
date: 2026-12-28
slug: feat-web1-luks-rehearsal
branch: feat-one-shot-14081-web1-luks-rehearsal
issue: 14081
refs: [14081, 14792, 14798, 14826]
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: false
---

# Add Gate G1 Layer 2 Disposable Hetzner LUKS Rehearsal Root, AP-024 Workflow, and Pre-F Parity Gate (Ref #14081)

## Overview

Per binding CTO Technical Rulings Items 1–2 (`2026-12-28`), this strictly non-mutating ("build it, do not fire it") PR advances Epic `#14081` (`Ref #14081` — **NEVER auto-close `#14081`**) while preserving the active production and cloud mutation HOLD (`$0.00` immediate spend, zero live dispatches, zero edits under `apps/web-platform/infra/**` or `.github/workflows/apply-web-platform-infra.yml`):

1. **Standalone disposable Hetzner LUKS rehearsal Terraform root (`infra/web1-luks-rehearsal/`):**
   - Separate R2 remote state key `web1-luks-rehearsal/terraform.tfstate` in `soleur-terraform-state` (registered in `scripts/r2-state-move.sh` `SHARED_NATIVE_KEYS` and `plugins/soleur/test/r2-state-move.test.sh`), plus `infra/web1-luks-rehearsal/.pr-plan-skip` so PR-time Tier-A `terraform plan` never runs while `terraform fmt -check`, `terraform validate`, `terraform test`, and `main.test.sh` remain enforced in `infra-validation.yml`.
   - Lockfile-pinned `registry.terraform.io/hetznercloud/hcloud` `1.63.0` (verbatim hashes copied from `apps/web-platform/infra/.terraform.lock.hcl`), `hashicorp/random` `3.9.0`, and `hashicorp/tls` `4.3.0`.
   - Hard-coded CFO `2026-12-27` NTE spend/duration guardrails (`cpx22`/`cpx32` only, `1 <= max_hours <= 72`, worst-case VAT-inclusive EUR ceiling `<= EUR 10.00`) enforced by Terraform `validation`, `check`, and `lifecycle.precondition` blocks and verified offline by `infra/web1-luks-rehearsal/tests/rehearsal-guardrails.tftest.hcl`.
   - Complete structural isolation: trailing-hyphen prefix `soleur-web1-luks-rehearsal-` on every resource, deny-all inbound `hcloud_firewall.rehearsal`, zero `hcloud_server_network` attachment to prod `10.0.1.0/24`, zero `doppler_config` under `soleur/prd`, zero SSH access (`tls_private_key.rehearsal` exists solely to prevent Hetzner emailing a root password), and a synthetic fresh `hcloud_volume.rehearsal_luks` (`format = null`, `delete_protection = false`) that never references or attaches `hcloud_volume.workspaces_luks`.
   - Two-phase off-box cloud-init rehearsal (`rehearsal_phase = "seed"` -> detach/re-attach -> `rehearsal_phase = "adopt"`): proves (1) no server-side automount (`findmnt` empty before unlock), (2) no format/overwrite (`blkid == crypto_LUKS`), (3) byte-identical LUKS2 UUID and LUKS2 header SHA-256 preservation across detach/re-attach, (4) `<300s` `/dev/disk/by-id/scsi-0HC_Volume_<id>` attach latency, and (5) primary-mapper unlock (`/dev/mapper/workspaces`) with synthetic sentinel SHA-256 readback, emitting secret-free structured events to Better Stack Logs (`SOLEUR_WEB1_LUKS_REHEARSAL`).
2. **Fail-closed plan-shape guard (`scripts/web1-luks-rehearsal-plan-shape.sh`):**
   - Enforces `seed` (additive-only rehearsal-scoped creates, zero imports, zero production addresses) and `adopt` (rehearsal-scoped server/attachment swap only, strictly forbidding any replace/delete/update of `hcloud_volume.rehearsal_luks` or any non-rehearsal address).
3. **Manual-only AP-024 rehearsal workflow (`.github/workflows/web1-luks-rehearsal.yml`):**
   - Strictly `on: workflow_dispatch` only (`permissions: contents: read`; never commits evidence directly; uploads redacted JSON artifact).
   - Three AP-024 separated jobs:
     - `preview` (`mode=preview`): zero `environment:`, zero `secrets.*`, validates inputs/budget cap and runs offline Terraform fmt/init(`-backend=false`)/validate/test, emitting `VERDICT=PASS|HOLD`.
     - `rehearse` (`mode=rehearse`): reviewer-gated `environment: web-platform-infra-apply`, concurrency group `web1-luks-rehearsal-state`, enforces `refs/heads/main`, `run_attempt == 1`, `confirm == "REHEARSE-WEB1-LUKS"`, static zero-prod-address check, plan-shape guards on both saved JSON plans, off-box Better Stack ClickHouse readback of `seed` + `adopt` markers, and artifact upload.
     - `teardown` (`needs: rehearse`, `if: always() && inputs.mode == 'rehearse'`) and `teardown_only` (`if: inputs.mode == 'teardown_only'`): destroy rehearsal state and perform read-only Hetzner API readback proving `0` surviving `soleur-web1-luks-rehearsal-` resources.
4. **Pre-F read-only volume metadata parity verifier (`tests/scripts/lib/web1-luks-rehearsal-gate.sh`):**
   - Offline fail-closed grader verifying pre-F read-only volume metadata parity between `rehearsal_luks` and live `hcloud_volume.workspaces_luks` (`location.name == "hel1"`, `format == null`, `linux_device` `/dev/disk/by-id/scsi-0HC_Volume_*` shape, `status == "available"`, `automount == false`, and asymmetric `protection.delete`: `false` on rehearsal vs `true` on prod).
5. **CI & runbook wiring:**
   - Offline unit/mutation suites `tests/scripts/test-web1-luks-rehearsal-plan-shape.sh` and `tests/scripts/test-web1-luks-rehearsal-workflow.sh` plus `infra/web1-luks-rehearsal/main.test.sh` registered in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `.github/workflows/infra-validation.yml`, `plugins/soleur/test/r2-p4-fence.test.sh`, and `knowledge-base/engineering/operations/runbooks/web1-replacement-dispatch-evidence-package.md` (§3.5).

## User-Brand Impact

- **Brand-survival threshold:** `single-user incident`
- **Worst the target user experiences if this fails (silently or loudly):** If a disposable Hetzner rehearsal were misconfigured to attach to the production private network, inherit production Doppler secrets, import/reference the live sole-copy LUKS volume, or leak an orphaned paying host past the 72h / `EUR 10.00` NTE cap, it could expose production credentials, mutate user workspaces, or incur unauthorized cloud spend. Structural isolation (no prod network, no prod Doppler config, static zero-prod-address gate, fail-closed plan-shape guard refusing imports and non-rehearsal addresses, Terraform NTE preconditions, and `if: always()` teardown + Hetzner readback) closes every vector; zero live cloud or production surface is mutated by merging this PR.

## Observability

- **liveness_signal:** Offline Terraform guardrail tests (`infra/web1-luks-rehearsal/tests/rehearsal-guardrails.tftest.hcl`), offline plan-shape/parity/workflow suites (`tests/scripts/test-web1-luks-rehearsal-plan-shape.sh`, `tests/scripts/test-web1-luks-rehearsal-workflow.sh`), and (only when explicitly authorized for future live dispatch) structured off-box Better Stack Logs `SOLEUR_WEB1_LUKS_REHEARSAL` (`phase=seed|adopt`) events + workflow JSON evidence artifact + zero-orphan Hetzner readback.
- **credentials_required:** None for PR CI or `mode=preview` (offline loopback/mock providers only). Future authorized `mode=rehearse` / `mode=teardown_only` uses reviewer-gated `environment: web-platform-infra-apply` via `./.github/actions/infra-credentials` (`TF_STATE_AWS_*`, `HCLOUD_TOKEN`, `BETTERSTACK_LOGS_TOKEN`, `BETTERSTACK_QUERY_*`).
- **discoverability_test:**
  - `command`: `bash tests/scripts/test-web1-luks-rehearsal-plan-shape.sh && bash tests/scripts/test-web1-luks-rehearsal-workflow.sh && bash infra/web1-luks-rehearsal/main.test.sh`
  - `expected`: All three offline suites exit `0` with `PASS` and zero failed assertions (no SSH, no cloud credentials).
- **failure_modes:**
  - *Plan-shape bypass or prod-address leakage in rehearsal root* → covered by CI static/mutation test layer (`tests/scripts/test-web1-luks-rehearsal-plan-shape.sh`, `infra/web1-luks-rehearsal/main.test.sh`, `tests/scripts/test-infra-privileged-tier-census.sh`).
  - *Spend/duration ceiling (`EUR 10.00` NTE / `72h`) exceeded* → covered by Terraform `check` / `validation` / `lifecycle.precondition` + CI `terraform test` (`infra/web1-luks-rehearsal/tests/rehearsal-guardrails.tftest.hcl`) and workflow `preview` + `rehearse` input validation.
  - *Provider lockfile drift away from prod `hcloud` `1.63.0`* → covered by CI `infra/web1-luks-rehearsal/main.test.sh` lockfile parity assertion against `apps/web-platform/infra/.terraform.lock.hcl` and `-lockfile=readonly` init.
  - *Rehearsal teardown failure or orphaned Hetzner resource* → covered by GHA `teardown` (`if: always()`) + read-only Hetzner API readback + `teardown_only` recovery mode + workflow failure notification (`gh run view` — no SSH).
  - *Pre-F production vs rehearsal volume metadata skew* → covered by `tests/scripts/lib/web1-luks-rehearsal-gate.sh` fail-closed parity grader (refuses mismatched `location`, `format`, `linux_device` shape, `automount`, or `protection.delete`).
- **escalation_path:** Offline CI failures fail the PR check immediately before merge. Any future authorized live rehearsal failure automatically triggers the `teardown` job (`if: always()`), prints the exact failing invariant without SSH, and falls back to `mode=teardown_only` recovery if any rehearsal object survives.

## Class R Checks

- Checked: `web-platform-release.yml` (`--event workflow_run`, `main`): GitHub Actions API, latest run `52260335661` (`success`, `19a5a7861e`), ok, 2026-12-28T12:10Z
- Checked: `workspaces-luks-verify.yml` (`main`): GitHub Actions API, latest daily run `52101511430` (`success`), ok, 2026-12-28T12:10Z
- Checked: Cloudflare Tunnel connectors: `plugins/soleur/scripts/cloudflare-readonly.sh tunnel-connections`, `connector_count=2` (4 active connections each), ok, 2026-12-28T12:12Z
- Checked: Better Stack webhook TLS health (`30m`): `scripts/betterstack-query.sh`, `12` `SOLEUR_WEBHOOK_TLS_HEALTH` rows across 2 hosts (`6` known G3-discharged `SOLEUR_WEBHOOK_TLS_REFUSED` latch rows on `web-1`, tracked in `#14797`/PR `#14805`), ok, 2026-12-28T12:14Z
- Checked: Hetzner `hel1` stock & fleet baseline: read-only Hetzner `/v1/server_types` & inventory (`HCLOUD_TOKEN_READONLY`), `cx33`/`cx43` unavailable across EU (`0/3`), `cpx22` (`EUR 16.49/mo net`) and `cpx32` (`EUR 29.99/mo net`) available in `hel1`; 6 running servers, 5 volumes (`120 GB`, `workspaces_luks` `delete_protection=true`), 0 snapshots, 1 placement group (`soleur-web-spread`, 1 member), ok, 2026-12-28T12:14Z

## Scope Boundaries

- **In scope:**
  - `infra/web1-luks-rehearsal/{main.tf,variables.tf,rehearsal.tf,outputs.tf,cloud-init-seed.sh.tftpl,cloud-init-adopt.sh.tftpl,.terraform.lock.hcl,.pr-plan-skip,.gitignore,main.test.sh,tests/rehearsal-guardrails.tftest.hcl}`
  - `scripts/web1-luks-rehearsal-plan-shape.sh`
  - `tests/scripts/lib/web1-luks-rehearsal-gate.sh`
  - `.github/workflows/web1-luks-rehearsal.yml`
  - `tests/scripts/test-web1-luks-rehearsal-plan-shape.sh`
  - `tests/scripts/test-web1-luks-rehearsal-workflow.sh`
  - `scripts/r2-state-move.sh`, `plugins/soleur/test/r2-state-move.test.sh`, `plugins/soleur/test/r2-p4-fence.test.sh`
  - `.github/workflows/infra-validation.yml`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`
  - `knowledge-base/engineering/operations/runbooks/web1-replacement-dispatch-evidence-package.md` (§3.5 + Gate G1 Layer 2 harness landed status, live execution remains HOLD)
  - Plan/spec artifacts archived under `knowledge-base/project/{plans,specs}/archive/` at ship
- **Strictly out of scope (HOLD):**
  - ZERO edits to `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, `scripts/lib/command-manifest.py`, or legal/canonical-ledger files.
  - ZERO live cloud mutations, zero `workflow_dispatch`, zero Terraform applies against Hetzner/R2, `$0.00` immediate spend.
  - Gate G2 Art. 32 personal-data restore runbook + evidence verifier (separate sequential follow-up PR per CTO Ruling Item 3).

## Test Scenarios

1. **TS1 (Terraform offline guardrails):** `terraform -chdir=infra/web1-luks-rehearsal test` passes with mocked providers (`cpx22`/`cpx32` defaults within `EUR 10.00` NTE / `72h`, rejects invalid server types, rejects `max_hours=0` and `max_hours=73`, rejects invalid `rehearsal_phase`, rejects invalid `rehearsal_run_id`, and rejects cost ceiling breach).
2. **TS2 (Plan-shape guard & mutations):** `tests/scripts/test-web1-luks-rehearsal-plan-shape.sh` proves `seed` admits rehearsal-only creates and refuses imports, non-rehearsal addresses, and deletes/updates; `adopt` admits rehearsal server/attachment swap and refuses any volume replace/delete/update, missing server/attachment swap, imports, or unparseable JSON; pre-F volume metadata parity gate admits matching `hel1`/`format=null`/`automount=false`/asymmetric `protection.delete` bundles and refuses every field mismatch.
3. **TS3 (Workflow AP-024 structural & mutation matrix):** `tests/scripts/test-web1-luks-rehearsal-workflow.sh` verifies `workflow_dispatch`-only, `permissions: contents: read`, zero `secrets.*` and zero `environment:` on `preview`, `refs/heads/main` + `run_attempt == 1` + `confirm == "REHEARSE-WEB1-LUKS"` + `concurrency` + step timeout sum `< job timeout` + `if: always()` teardown + read-only Hetzner orphan readback, with `cmp -s`-verified mutation tests and real extracted validation/static-check step execution.
4. **TS4 (Repo-wide infra/census guards):** `infra/web1-luks-rehearsal/main.test.sh`, `plugins/soleur/test/r2-state-move.test.sh`, `plugins/soleur/test/r2-p4-fence.test.sh`, `tests/scripts/test-infra-privileged-tier-census.sh`, `scripts/lint-infra-no-human-steps.py`, `scripts/lint-guard-contract.py`, `scripts/lint-orphan-test-suites.sh`, `plugins/soleur/test/scripts-shard-manifest.test.sh`, `plugins/soleur/test/pr-fanout-ledger.test.sh`, `plugins/soleur/test/preflight-discoverability-test.test.ts` all pass green.
