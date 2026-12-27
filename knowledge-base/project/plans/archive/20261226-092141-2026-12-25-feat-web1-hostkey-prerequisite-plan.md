---
title: "feat(infra): implement non-destructive web-1 host-key automation and containment prerequisite (Ref #14081)"
type: feat
date: 2026-12-25
slug: feat-web1-hostkey-prerequisite
branch: feat-one-shot-14081-web1-hostkey-prerequisite
issue: 14081
refs: [14081, 14592, 14397, 14398, 13854]
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Implement Non-Destructive Web-1 Host-Key Automation & Containment Prerequisite (Ref #14081)

## Enhancement Summary

**Deepened on:** 2026-12-25
**Verification passes completed:** Premise validation against live GitHub issues/PRs (`#14081`, `#14684`, `#14592`, `#14397`, `#14398`, `#14408`, `#14414`) and `origin/main` HCL/workflow/test invariants; live HCL census verification confirming exact `28` web-1 and `10` web-2 SSH-connected `terraform_data` resources (`ci-ssh-key.tf`, `server.tf`, `workspaces-luks.tf`); live audit of all 16+ repo-wide CI censuses (`infra-validation.yml`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `plugins/soleur/test/preflight-discoverability-test.test.ts` at `BASELINE_DECLARED_PROBES = 128`, `plugins/soleur/test/terraform-target-parity.test.ts`, `plugins/soleur/test/r2-p4-fence.test.sh`, `tests/scripts/test-infra-privileged-tier-census.sh`, `tests/scripts/test-no-tofu-ssh.sh`, `scripts/jump-flip-preflight.test.sh`, `tests/scripts/test-plan-gate-preamble.sh`, `scripts/lint-orphan-test-suites.sh`, `plugins/soleur/test/scripts-shard-totality.test.sh`, `plugins/soleur/test/workflow-file-size.test.ts`, `.github/scripts/check-workflow-duplicate-keys.py`, `scripts/lint-actions-event-policy.py`, `scripts/lint-shell-trace-credential-refusal.test.sh`, `scripts/lint-trap-tempfile-ownership.test.sh`, `plugins/soleur/test/c4-count-parity.test.sh`); mechanical Guard Contract, IaC-lint, PAT-regex, and technical-ruling gate checks.

## Overview

This plan implements **Vehicle #5 (Non-Destructive Web-1 Host-Key Automation & Containment Prerequisite)** for Epic `#14081` (`Ref #14081` — **NEVER `Closes #14081`**) from the controlling master replacement plan (`2026-12-19-feat-web1-immutable-replacement-plan.md`), following Vehicle #4 (`PR #14592`, merged `4fba183cd36639db7d4c0948fab7de264977e089`) as structural precedent.

It delivers four cohesive non-destructive components that operationalize CTO conflict ruling Item 10, CTO follow-up Items 6 & 8, and Architecture Advisory AP-024 without touching any live Terraform HCL, host-key pin file, push-apply workflow, or release workflow:

1. **Multi-phase manifest extension with strict kind isolation (`scripts/lib/command-manifest.py` + `tests/scripts/test-command-manifest.sh`):** Extend `SANCTIONED_COMMAND_KINDS` with `"hostkey_verify"` (isolated via `--expected-kind`, preserving PR `#14592`'s learning that mutating workflows pin `--expected-kind terraform_saved_plan_apply`), add closed semantic allowlists for `HOSTKEY_PREP` (Pre-Q automation/containment readiness) and `HOSTKEY_CAPTURE` (Post-R chronology & parity), and add `--attestation-file` and `--evidence-file` cryptographic binding checks to `grade`.
2. **Fail-closed host-key chronology, containment, and 28/10 parity gate library (`tests/scripts/lib/web1-hostkey-gate.sh` + `tests/scripts/test-web1-hostkey-gate.sh`):** Encodes and enforces the exact post-R chronology (`non-dial/no-writer proof -> soleur.identity_attestation.v1 binding -> off-host ECDSA-P256 fingerprint emission -> read-only ADMIN_IPS vantage comparison -> reviewed pin PR with apps/web-platform/infra/web-1-ssh-host-key.pub allowlist + continuous release exclusion during freeze + concluded merge -> fresh post-merge freeze revalidation -> authenticated pinned 28 web-1 / 10 web-2 parity grading with strict web-2 anti-substitution -> serve eligibility`), reusing `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` shape validation and `scripts/capture-web-1-host-key.sh` invariants.
3. **Sanctioned manual-only workflow (`.github/workflows/web1-hostkey-capture.yml` + `tests/scripts/test-web1-hostkey-workflow.sh`):** `workflow_dispatch` ONLY (zero `push`, `schedule`, `pull_request`, `pull_request_target`, or `workflow_run`), separating credential-free read-only `preview` from independently credentialed read-only `verify` under `environment: web-platform-infra-apply` (AP-024; zero write/apply/dispatch/host-key-write credentials, zero Terraform, zero SSH dials/TOFU, `refs/heads/main` + `run_attempt == 1` + verbatim `confirm_manifest_sha256` + `if: always()` temp-file shredding).
4. **Complete repo-wide CI census registrations:** Exact registrations in `.github/workflows/infra-validation.yml`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, and `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` `128 → 129`), while keeping zero-Terraform / zero-bridge censuses green without unnecessary allowlist entries.

**Strict Non-Goals & Touch Exclusions:** This PR MUST NOT touch `apps/web-platform/**` (including `apps/web-platform/infra/web-1-ssh-host-key.pub` and `tunnel.tf`), `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/web-platform-release.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, runtime `plugins/soleur/` (only `plugins/soleur/test/preflight-discoverability-test.test.ts` baseline metadata), `docs/legal/**`, or `scripts/encryption-posture-ledger.json`. Merging this PR triggers ZERO `apply-web-platform-infra.yml` push applies and ZERO `web-platform-release.yml` deploys. All live cloud/production mutations remain on HOLD; all test keys are synthesized ephemeral fixtures generated at test time via `ssh-keygen`, with RFC 5737 test IPv4s and `@example.com` emails.

## Research Insights

### Premise Validation

- **Issues and PRs verified live (2026-12-25):**
  - `#14081` is `OPEN` (`infra(security): TLS for web-host peer deploy fan-out (:9000 deploy-peer / deploy-status) and narrow webhook.service to 127.0.0.1:9000`). This prerequisite uses `Ref #14081` only (never `Closes #14081`).
  - Draft PR `#14684` is `OPEN` (`WIP: feat-one-shot-14081-web1-hostkey-prerequisite`) for this exact branch.
  - Collision precheck (`collision-precheck.sh 14081`) surfaced PRs `#14684` (this branch), `#14408` (later listener/records draft, semantic-rebase HOLD), `#14414` (master replacement plan draft), and `#14397` (open jump-holder flip touching `tunnel.tf` and jump-holder tests). Because this PR touches ZERO files under `apps/web-platform/**`, zero file collision exists with `#14397`, `#14398`, or `#14408`.
  - Prior prerequisite vehicles already merged on `origin/main`: Vehicle #1 `#14419` (PR `#14575`, `ADR-353`), Vehicle #3 `web1-freeze-admission-prerequisite` (PR `#14565`), and Vehicle #4 `web1-mgmt-failover-prerequisite` (PR `#14592`).
- **Live SSH provisioner census verified across `apps/web-platform/infra/*.tf` (2026-12-25):**
  - Exact count of SSH-connected `terraform_data` resources (`connection { type = "ssh" }`, comment-stripped): **28 `web-1`** (`ci-ssh-key.tf`: `root_authorized_keys`; `server.tf`: 24 resources from `web_1_host_key_probe` through `webhook_tls_verify_web2_from_web1`; `workspaces-luks.tf`: `luks_monitor_token_install`, `luks_monitor_install`, `workspaces_boot_unlock_install`), **10 `web-2`** (`ci-ssh-key.tf`: `root_authorized_keys_web2`; `server.tf`: 9 `*_web2` resources from `web_bash_synthetic_install_web2` through `webhook_tls_install_web2`), **0 `other`**.
  - Matches CTO conflict ruling Item 10 and CTO follow-up Item 6 ("all 28 web-1 and 10 web-2 items") verbatim.
- **Existing host-key & manifest primitives verified on `origin/main`:**
  - `scripts/lib/command-manifest.py` already defines `"HOSTKEY_PREP"` and `"HOSTKEY_CAPTURE"` in `CANONICAL_PHASES`, already implements RFC 8785 (JCS) canonicalization, strict pre-parse validation, `soleur.identity_attestation.v1` schema validation (`validate_attestation`), and `--expected-kind` enforcement, and currently fails closed on `HOSTKEY_PREP` / `HOSTKEY_CAPTURE` in `check_semantic_allowlist` (`no semantic allowlist registered for phase`).
  - `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` enforces the exact ECDSA-P256 regex `^ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBB[A-Za-z0-9+/]{86}=$` (140-char body), single key line, no markers/wildcards/trailing comments, mode `0444`, and fingerprint-only stdout (`write-known-hosts: pinned ... SHA256:...`).
  - `scripts/capture-web-1-host-key.sh` enforces CI refusal (`CI` or `GITHUB_ACTIONS` set), rejects private/loopback IPv4 (`10.*`, `127.*`, `192.168.*`, `172.16-31.*`), requires exactly one `ecdsa-sha2-nistp256` key, validates via `write-known-hosts.sh`, and cross-checks against existing `known_hosts`.
  - `apps/web-platform/infra/web-1-host-key-local.test.sh` H1 requires the `# fingerprint: SHA256:...` comment header in `web-1-ssh-host-key.pub` to match `ssh-keygen -lf` of its key line.
- **Live repo-wide CI census baselines verified (2026-12-25):**
  - `plugins/soleur/test/preflight-discoverability-test.test.ts` pins `BASELINE_DECLARED_PROBES = 128` (line 3335). Adding this plan's genuine `credentials_required:` Better Stack Logs probe requires bumping `128 → 129`.
  - `scripts/jump-flip-preflight.test.sh` pins `F7_WANT` at 13 workflows (line 1069); `.github/workflows/web1-hostkey-capture.yml` uses NO `cf-tunnel-ssh-bridge`, NO `terraform plan|apply`, and neither `terraform-apply-web-platform-host` nor `web-1-swap`, so F7 remains 13 untouched.
  - `plugins/soleur/test/terraform-target-parity.test.ts` (`MAIN_ROOT_TF_WORKFLOWS`), `plugins/soleur/test/r2-p4-fence.test.sh` (`CZ_CLASSES`), and `tests/scripts/test-infra-privileged-tier-census.sh` (`DTF_OPTIN_EXPECTED`) require NO edits because `web1-hostkey-capture.yml` runs zero `terraform` commands and calls zero `infra-credentials` / Tier-B Doppler tokens (`verify` uses `environment: web-platform-infra-apply` with read-only `GITHUB_TOKEN` permissions only).
  - `tests/scripts/test-plan-gate-preamble.sh` scans `tests/scripts/lib/*gate*.sh` for `local plan_json`; `tests/scripts/lib/web1-hostkey-gate.sh` grades host-key/chronology/parity evidence (never a Terraform saved plan) and declares no `local plan_json`, so it stays clean without adding a dead preamble call.
  - `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, and `.github/workflows/infra-validation.yml` require explicit registrations for `tests/scripts/test-web1-hostkey-gate.sh` and `tests/scripts/test-web1-hostkey-workflow.sh` (enforced by `scripts/lint-orphan-test-suites.sh` and `plugins/soleur/test/scripts-shard-totality.test.sh`).
- **ADR corpus checked:** ADR-237 (SSH host keys are pinned, no TOFU), ADR-148 (distinct gated dispatch), ADR-241 (Tier-B main-only environments), ADR-327 (bastion jump holder), ADR-353 (worktree containment), plus PR `#14592` learning `2026-12-23-web1-mgmt-failover-plan-gate-and-manifest-kind-pins.md`. Zero contradiction with any accepted ADR.

### Property List

- **P1 — Strict multi-phase manifest & attestation binding:** `scripts/lib/command-manifest.py` admits `HOSTKEY_PREP` and `HOSTKEY_CAPTURE` exclusively under `command.kind == "hostkey_verify"` (strictly isolated from `terraform_saved_plan_apply` via `--expected-kind`), binds `HOSTKEY_CAPTURE` cryptographically to `soleur.identity_attestation.v1` (`read_only: true`, `authorizes_mutation: false`, matching `new_server_id`, `primary_ip.address`, `config_merge_sha`, `rendered_template_sha256`, `app_image_digest`, `new_hetzner_image_id`) and to `evidence_bundle.bundle_sha256`, and refuses `allow_tofu: true`, private/loopback `ADMIN_IPS` IPs, non-allowlisted pin paths, wrong provisioner counts, and direct guest/vendor argv.
- **P2 — Fail-closed post-R chronology & zero-TOFU pin verification:** `tests/scripts/lib/web1-hostkey-gate.sh` enforces strict monotonic stage order (`non-dial/no-writer -> identity attestation -> off-host ECDSA-P256 fingerprint emission -> read-only ADMIN_IPS direct vantage comparison -> reviewed pin PR limited solely to apps/web-platform/infra/web-1-ssh-host-key.pub with continuous release exclusion during freeze + concluded merge -> fresh post-merge freeze revalidation -> authenticated pinned parity -> serve eligibility`), delegates pin shape validation to `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh`, and enforces `scripts/capture-web-1-host-key.sh` invariants (single ECDSA-P256 key, public/RFC5737 IPv4 only, no CI keyscan, no TOFU).
- **P3 — Complete 28/10 authenticated pinned parity & anti-substitution:** Parity grading derives the authoritative 28 web-1 and 10 web-2 SSH provisioner addresses live from `apps/web-platform/infra/*.tf`, requires every single item to pass via pinned host-key authentication after the concluded pin merge (zero TOFU, zero ad-hoc SSH parity delivery), and rejects any substitution of web-2 host keys, `boot_id`, server ID, inventory hash, or serve row for web-1.
- **P4 — AP-024 read-only manual workflow & repo invariant compliance:** `.github/workflows/web1-hostkey-capture.yml` triggers exclusively on `workflow_dispatch`, separates credential-free `preview` from independently reviewer-gated read-only `verify` (`environment: web-platform-infra-apply`, `permissions: { contents: read, pull-requests: read, actions: read }`, zero write/apply/dispatch/host-key-write credentials, zero Terraform, zero SSH dials), enforces `refs/heads/main`, `run_attempt == 1`, verbatim `confirm_manifest_sha256`, and `if: always()` temp-file shredding, and passes every repo-wide workflow/test/census invariant with zero edits under `apps/web-platform/**`.

### Cut List

- **Editing `apps/web-platform/infra/web-1-ssh-host-key.pub` or `tunnel.tf` in this PR → P2/P4:** cut; live host-key capture occurs strictly post-R on a newly created web-1 after separate approval, and zero files under `apps/web-platform/**` may be touched in this non-destructive prerequisite.
- **Running `ssh-keyscan` or SSH dials inside `.github/workflows/web1-hostkey-capture.yml` → P2/P4:** cut; CI `ssh-keyscan` is TOFU (refused by `scripts/capture-web-1-host-key.sh` and `tests/scripts/test-no-tofu-ssh.sh`), and pre-Q automation is strictly non-dial.
- **Re-implementing pin regex validation from scratch instead of invoking `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` → P2:** cut; invoking the canonical writer ensures zero shape drift between the gate and every CI SSH consumer.
- **Adding `infra-credentials` / Doppler / Terraform steps to `web1-hostkey-capture.yml` → P4:** cut; host-key chronology and pin-PR containment verification need only read-only GitHub API (`GITHUB_TOKEN` with `contents: read, pull-requests: read, actions: read`) under reviewer-gated `environment: web-platform-infra-apply`, avoiding unnecessary Tier-B secret reach and keeping `DTF_OPTIN_EXPECTED`, `MAIN_ROOT_TF_WORKFLOWS`, `r2-p4-fence`, and `jump-flip-preflight` F7 cleanly untouched.
- **Editing `web-platform-release.yml` or `apply-web-platform-infra.yml` in this PR → P4:** cut; both workflows belong to Vehicle #2 (replacement prerequisite) and are explicitly excluded here so merging triggers zero infra applies or web releases.

### Research Reconciliation — Spec vs. Codebase

| Brief / Master Plan expectation | Codebase reality (verified on `origin/main`, 2026-12-25) | Plan response |
|---|---|---|
| "all 28 web-1 and 10 web-2 items" | `server.tf` alone has 24 web-1 + 9 web-2 SSH `terraform_data` resources; the remaining 4 web-1 + 1 web-2 live in `ci-ssh-key.tf` (`root_authorized_keys`, `root_authorized_keys_web2`) and `workspaces-luks.tf` (`luks_monitor_token_install`, `luks_monitor_install`, `workspaces_boot_unlock_install`), totaling **exact 28 web-1 and 10 web-2** | `web1_hostkey_derive_provisioner_census` sweeps all `apps/web-platform/infra/*.tf` (comment-stripped, brace-balanced), asserting exact `28` web-1, `10` web-2, `0` other |
| `BASELINE_DECLARED_PROBES` in `preflight-discoverability-test.test.ts` | Currently `128` on `origin/main` (bumped to 127 by `#14613` and 128 by Vehicle #4 PR `#14592`) | Plan specifies exact bump `128 → 129` with PLACEMENT/TRUTH/NO-SUBSTITUTE provenance comment in `## Files to Edit` |
| `scripts/lib/command-manifest.py` `--expected-kind` isolation | `SANCTIONED_COMMAND_KINDS` currently holds `{"terraform_saved_plan_apply", "readback_verify"}`; `web1-mgmt-failover.yml` pins `--expected-kind terraform_saved_plan_apply` at all 3 grade calls | Add `"hostkey_verify"` to `SANCTIONED_COMMAND_KINDS`, pin `--expected-kind hostkey_verify` in `web1-hostkey-capture.yml`, and test cross-kind rejection in `test-command-manifest.sh` |
| Repo-wide CI censuses for a new workflow | `web1-mgmt-failover.yml` required edits to `terraform-target-parity.test.ts`, `r2-p4-fence.test.sh`, `test-infra-privileged-tier-census.sh`, and `jump-flip-preflight.test.sh` ONLY because it ran `terraform init/plan/apply` + `infra-credentials` + `terraform-apply-web-platform-host` concurrency | Because `web1-hostkey-capture.yml` runs zero Terraform, zero `infra-credentials`, zero `cf-tunnel-ssh-bridge`, and its own per-run concurrency groups, those 4 censuses stay untouched and pass green; exact edits are limited to `infra-validation.yml`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, and `preflight-discoverability-test.test.ts` |
| `tests/scripts/test-plan-gate-preamble.sh` scan of `tests/scripts/lib/*gate*.sh` | Scans only files declaring `local plan_json` | `tests/scripts/lib/web1-hostkey-gate.sh` grades host-key/chronology/parity evidence (no `local plan_json`), so `test-plan-gate-preamble.sh` passes cleanly with zero false positive |

## Hypotheses

Triggered by `hr-ssh-diagnosis-verify-firewall` (plan governs SSH host-key verification, `ADMIN_IPS` direct vantage comparison, and authenticated pinned parity). No live network outage is being diagnosed in this non-destructive prerequisite; the L3→L7 hierarchy below constrains future post-R host-key verification so a lower-layer failure is never misdiagnosed as a host-key mismatch or bypassed with TOFU:

1. **L3 — Firewall allow-list:** Outside-Cloudflare `ADMIN_IPS` vantage comparison (`scripts/capture-web-1-host-key.sh` invariant) requires the capture vantage egress IP to be present in Hetzner firewall `var.admin_ips` so direct public `:22` responds on new web-1's `primary_ip.address` without traversing Cloudflare Tunnel (which is the threat position ADR-237 defends against). Private/loopback IPv4s (`10.*`, `127.*`, `192.168.*`, `172.16-31.*`) are refused before any comparison. [verified static contract: `scripts/capture-web-1-host-key.sh`, `apps/web-platform/infra/web-1-ssh-host-key.pub`]
2. **L3 — DNS / routing:** New web-1's public IPv4 is bound strictly from `soleur.identity_attestation.v1` (`primary_ip.address`) rather than mutable DNS or operator memory, preventing comparison against old web-1 or web-2. [verified static contract: `scripts/lib/command-manifest.py` `validate_attestation`]
3. **L7 — TLS / proxy layer:** Not applicable to direct `:22` SSH host-key comparison; GitHub API containment queries inside `web1-hostkey-capture.yml` use HTTPS (`gh api`) with read-only `GITHUB_TOKEN`, and post-pin CI SSH parity routes through the pinned Cloudflare Tunnel SSH bridge (`write-known-hosts.sh` mode `0444`). [verified static contract: `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh`]
4. **L7 — SSH host-key & parity layer:** Evaluated ONLY after L3 public-IPv4 attestation match, non-dial/no-writer proof, off-host ECDSA-P256 fingerprint emission, direct `ADMIN_IPS` comparison, concluded pin-PR merge (`apps/web-platform/infra/web-1-ssh-host-key.pub` only) with continuous freeze release exclusion, and fresh post-merge freeze revalidation. Zero TOFU (`test-no-tofu-ssh.sh`), zero ad-hoc SSH parity delivery, zero web-2→web-1 evidence substitution. [verified static contract]

## Downtime & Cutover

- **Offline-inducing risk addressed:** During future immutable web-1 replacement (`Q → F → R`), booting new web-1 with an unverified or stale SSH host-key pin either breaks all 28 web-1 Terraform SSH provisioners (stalling restoration) or tempts a TOFU bypass or uncontained pin-PR merge that accidentally triggers `web-platform-release.yml` or `apply-web-platform-infra.yml` mid-freeze.
- **Zero-downtime-first path (default and only path designed here):**
  1. **Pre-Q (`HOSTKEY_PREP`):** Land, review, and verify all non-dial automation, gate logic, and containment machinery while web-1 continues serving normally — zero host touch, zero downtime.
  2. **Post-R (`HOSTKEY_CAPTURE`, while new web-1 is drained and web-2 serves read-only traffic):** Prove non-dial/no-writer state → bind `soleur.identity_attestation.v1` → verify off-host ECDSA-P256 fingerprint emission → verify read-only `ADMIN_IPS` vantage comparison → merge single-file pin PR (`apps/web-platform/infra/web-1-ssh-host-key.pub` only) with continuous release exclusion during freeze + concluded merge + same-turn watch → verify fresh post-merge freeze revalidation → grade all 28 web-1 and 10 web-2 authenticated pinned parity items (zero web-2 substitution) → only then permit new web-1 to advance to B3 / serve eligibility.
  3. Any chronology, fingerprint, containment, freeze-revalidation, or parity failure immediately emits `VERDICT=HOLD` (exit 1) and keeps new web-1 drained while healthy web-2 continues serving.
- **Residual downtime in THIS PR:** **Zero.** This PR is strictly non-destructive code, gates, tests, and a manual-only read-only verification workflow. No production mutation or live dispatch occurs.

## Technical Approach

### 1. Multi-Phase Command Manifest Extension (`scripts/lib/command-manifest.py`)

Extend `scripts/lib/command-manifest.py` cleanly while preserving 100% backward compatibility for `MGMT_SSH`, `MGMT_DEPLOY`, `MGMT_FALLBACK`, and all existing RFC 8785 / attestation / plan-hash checks:

- **Sanctioned kind isolation:**
  - Update `SANCTIONED_COMMAND_KINDS = frozenset({"terraform_saved_plan_apply", "readback_verify", "hostkey_verify"})`.
  - Add constants:
    - `CANONICAL_HOSTKEY_WORKFLOW = ".github/workflows/web1-hostkey-capture.yml"`
    - `CANONICAL_HOSTKEY_PIN_PATH = "apps/web-platform/infra/web-1-ssh-host-key.pub"`
    - `SHA256_SSH_FP_RE = re.compile(r"\ASHA256:[A-Za-z0-9+/]{43}\Z")`
    - `CANONICAL_WEB1_PROVISIONER_COUNT = 28`
    - `CANONICAL_WEB2_PROVISIONER_COUNT = 10`
  - Existing `web1-mgmt-failover.yml` pins `--expected-kind terraform_saved_plan_apply`, and plan-hash binding in `grade` already requires `command.kind == "terraform_saved_plan_apply"`, so a `hostkey_verify` manifest can NEVER reach any Terraform apply workflow.
- **Closed semantic allowlists in `check_semantic_allowlist(manifest)`:**
  - **Shared `HOSTKEY_PREP` / `HOSTKEY_CAPTURE` invariants:**
    - `cmd["workflow"] == CANONICAL_HOSTKEY_WORKFLOW`
    - `cmd["kind"] == "hostkey_verify"`
    - `cmd["targets"] == []`
    - `cmd["saved_plan_sha256"] is None`
    - `cmd["secret_refs"] == []` (zero write/apply/dispatch/host-key-write secret references)
  - **`HOSTKEY_PREP` (Pre-Q automation & containment readiness):**
    - `ident["identity_phase"] == "existing"`, `ident["old_server_id"]` numeric string, `ident["new_server_id"] is None`, `manifest["prior_attestation_sha256"] is None`.
    - Exact closed `inputs` keys: `{"stage", "pin_path", "allow_tofu", "expected_web1_provisioners", "expected_web2_provisioners"}`.
    - Exact values: `stage == "prep_containment_check"`, `pin_path == CANONICAL_HOSTKEY_PIN_PATH`, `allow_tofu is False`, `expected_web1_provisioners == 28`, `expected_web2_provisioners == 10`.
  - **`HOSTKEY_CAPTURE` (Post-R chronology & authenticated pinned parity):**
    - `ident["identity_phase"] == "post_create"`, `ident["new_server_id"]` numeric string (distinct from `old_server_id`), `manifest["prior_attestation_sha256"]` non-null 64-hex (linking read-only `soleur.identity_attestation.v1`), `ident["rendered_template_sha256"]` non-null 64-hex, `ident["app_image_digest"]` non-null `sha256:...`, `ident["hetzner_image_id"]` non-null numeric string.
    - Exact closed `inputs` keys: `{"stage", "pin_path", "pin_pr_number", "expected_fingerprint_sha256", "admin_ips_vantage_ipv4", "allow_tofu", "expected_web1_provisioners", "expected_web2_provisioners"}`.
    - Exact values: `stage in {"post_r_pin_verify", "post_r_parity_verify"}`, `pin_path == CANONICAL_HOSTKEY_PIN_PATH`, `pin_pr_number` safe int `>= 1`, `expected_fingerprint_sha256` matches `SHA256_SSH_FP_RE`, `admin_ips_vantage_ipv4` passes `_require_public_or_test_ipv4` (rejecting private/loopback IPv4), `allow_tofu is False`, `expected_web1_provisioners == 28`, `expected_web2_provisioners == 10`.
- **New `grade` CLI binding flags:**
  - `--attestation-file <json>`: strict-parses and validates via `validate_attestation`, computes `att_sha = sha256(jcs_canonicalize(att))`, requires `att_sha == manifest["prior_attestation_sha256"]`, AND enforces field-by-field identity tuple binding (`att["new_server_id"] == ident["new_server_id"]`, `att["primary_ip"]["address"] == inputs["admin_ips_vantage_ipv4"]`, `att["config_merge_sha"] == ident["config_sha"]`, `att["rendered_template_sha256"] == ident["rendered_template_sha256"]`, `att["app_image_digest"] == ident["app_image_digest"]`, `att["new_hetzner_image_id"] == ident["hetzner_image_id"]`).
  - `--evidence-file <json>`: strict-parses and computes `ev_sha = sha256(jcs_canonicalize(ev))`, requires `ev_sha == manifest["evidence_bundle"]["bundle_sha256"]`.

### 2. Host-Key Chronology, Containment & Parity Gate Library (`tests/scripts/lib/web1-hostkey-gate.sh`)

Sourced bash library — never executed directly, never installs an `EXIT` trap (ADR-129), refuses `set -x` (rc 78), never makes network/SSH calls, never prints raw key bodies (SHA256 fingerprint only), and carries NO `local plan_json` variable:

- **Canonical constants:**
  - `WHKG_PIN_REL_PATH="apps/web-platform/infra/web-1-ssh-host-key.pub"`
  - `WHKG_EXPECTED_WEB1_PROVISIONERS=28`
  - `WHKG_EXPECTED_WEB2_PROVISIONERS=10`
  - `WHKG_ECDSA_RE='^ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBB[A-Za-z0-9+/]{86}=$'` (exact twin of `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` and `apps/web-platform/infra/server.tf` `local.web_1_ssh_host_key`).
- **Functions (all fail-closed, rc 0 PASS / rc 1 HOLD / rc 78 xtrace):**
  1. `web1_hostkey_derive_provisioner_census [infra_dir]` — comment-stripped, string-aware, brace-balanced HCL sweep over `${infra_dir:-apps/web-platform/infra}/*.tf` (mirroring `web-host-provisioner-parity.test.sh`), outputting canonical JSON `{"web1":[...],"web2":[...],"web1_count":28,"web2_count":10,"other_count":0}` and failing closed unless `web1_count == 28`, `web2_count == 10`, and `other_count == 0`.
  2. `web1_hostkey_verify_nondial_nowriter <nondial_json>` — requires closed schema with strictly JSON booleans/integers: `non_dial_boot === true`, `ssh_dials_attempted === 0`, `active_writers === 0`, `containers_started === 0`, `tofu_detected === false`, `adhoc_ssh_parity_detected === false`, `freeze_active === true`, `exempt_configured === false`, valid ISO-UTC `verified_at`.
  3. `web1_hostkey_verify_offhost_and_admin_ips <attestation_json> <offhost_json> <admin_ips_json> <candidate_pin_file> [web2_identity_json]` — validates:
     - `attestation_json` via `python3 -I scripts/lib/command-manifest.py validate-attestation` (`read_only === true`, `authorizes_mutation === false`, `host_name` in `{"web-1", "soleur-web-1"}`).
     - `offhost_json`: `emitted_off_host === true`, `via_cloudflare_tunnel === false`, `server_id == att.new_server_id`, `boot_id == att.boot_id`, `apply_epoch == att.apply_epoch`, `host_key_algo == "ecdsa-sha2-nistp256"`, `key_line` matches `WHKG_ECDSA_RE`, `fingerprint_sha256` equals live `ssh-keygen -lf` of `key_line`.
     - `admin_ips_json`: `vantage == "admin_ips_direct"`, `ran_in_ci === false`, `via_cloudflare_tunnel === false`, `target_ipv4 == att.primary_ip.address` AND passes strict public-or-RFC5737 IPv4 validator (refusing RFC 1918/loopback per `scripts/capture-web-1-host-key.sh`), `scanned_key_count === 1`, `key_type == "ecdsa-sha2-nistp256"`, `key_line == offhost.key_line`, `fingerprint_sha256 == offhost.fingerprint_sha256`, `known_hosts_conflict === false`.
     - `candidate_pin_file`: validated through the REAL `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` into a scratch temp file cleaned up on every return path (`# lint-trap-ownership: ok — sourced library cleans up temp dir before every return without installing an EXIT trap`), plus H1 `# fingerprint: SHA256:...` header equality against `ssh-keygen -lf` and `offhost.fingerprint_sha256`, plus key-line equality against `offhost.key_line`.
     - Anti-substitution: refuses if `candidate_pin_file`'s key matches committed `apps/web-platform/infra/web-2-ssh-host-key.pub` or if any field in `web2_identity_json` (`host_key_fp`, `boot_id`, `server_id`) collides with web-1's attested values.
  4. `web1_hostkey_verify_pin_pr_containment <pin_pr_json> <release_runs_json> <expected_fp> <candidate_pin_file>` — verifies:
     - `changed_files` is strictly `["apps/web-platform/infra/web-1-ssh-host-key.pub"]` (exact length 1; any additional/different/renamed file → `HOLD reason=pin_pr_path_violation`).
     - `state == "MERGED"`, `merged === true`, `merge_commit_sha` 40-hex, `checks_concluded_success === true`, `pending_or_failed_checks === 0`, `same_turn_watch_terminal === true`, `pr_body_fingerprint_sha256 == expected_fp`, `pin_file_sha256 == sha256sum(candidate_pin_file)`, and `candidate_pin_file` re-verified through `write-known-hosts.sh` + `expected_fp`.
     - Continuous release exclusion during freeze (`release_runs_json`): `freeze_exclusion_active === true`, `web_platform_release_push_runs === 0`, `web_platform_release_workflow_run_runs === 0`, `unapproved_infra_apply_runs === 0`, and zero unauthorized overlapping runs in `runs[]`.
  5. `web1_hostkey_verify_fresh_freeze_revalidation <freeze_json> <pin_merge_timestamp>` — requires ISO-UTC `revalidated_at > pin_merge_timestamp` (strictly post-merge), `freeze_status == "authoritative"`, `new_sessions_paused === true`, `exempt_configured === false`, `active_writers === 0`, `agent_sessions_live === 0`, `untracked_starts === 0`, `fallback_used === false`, `freshness_ok === true`.
  6. `web1_hostkey_grade_parity <parity_json> <attestation_json> <web2_identity_json> <expected_fp> <pin_merge_sha> <pin_merge_timestamp> [infra_dir]` — derives exact 28 web-1 / 10 web-2 resource sets live from `${infra_dir:-apps/web-platform/infra}`, verifies exact set equality (zero missing, zero extra, zero duplicate), every item `status == "pass"`, `auth_mode == "pinned_host_key"`, `tofu_used === false`, `adhoc_ssh === false`, `pin_merge_sha` match, `verified_at > pin_merge_timestamp`; every web-1 item bound to `attestation.new_server_id`, `attestation.boot_id`, `expected_fp`; strict anti-substitution refusing any web-1 item or top-level web-1 field equal to `web2_identity_json`'s `host_key_fp`, `boot_id`, `server_id`, `inventory_sha256`, or `serve_row_id`.
  7. `web1_hostkey_grade_chronology <bundle_json> <attestation_json> <candidate_pin_file> <web2_identity_json> [infra_dir]` — enforces strict monotonic timestamps (`nondial.verified_at <= attestation_at <= offhost.emitted_at <= admin_ips.compared_at <= pin_pr.merged_at < freeze_revalidation.revalidated_at <= parity.verified_at`) and invokes all 5 stage verifiers in order. Emits `VERDICT=ELIGIBLE_FOR_SERVE_GATE phase=HOSTKEY_CAPTURE server_id=... boot_id=... fingerprint=... web1_parity=28/28 web2_parity=10/10` (exit 0) ONLY on full pass; otherwise `VERDICT=HOLD stage=<stage> reason=<reason>` (exit 1).

### 3. Sanctioned Manual-Only Workflow (`.github/workflows/web1-hostkey-capture.yml`)

- **Trigger:** `on: workflow_dispatch:` ONLY (zero `push`, `schedule`, `pull_request`, `pull_request_target`, `workflow_run`).
- **Top-level:** `permissions: { contents: read }`. Zero workflow-level `defaults:`. Zero Terraform env vars.
- **Inputs:**
  - `phase` (choice: `HOSTKEY_PREP`, `HOSTKEY_CAPTURE`)
  - `mode` (choice: `preview`, `verify`, default `preview`)
  - `manifest_json` (string, required — `soleur.command_manifest.v1`)
  - `confirm_manifest_sha256` (string, optional for `preview`, required exact 64-hex for `verify`)
  - `attestation_json` (string, optional for `HOSTKEY_PREP`, required `soleur.identity_attestation.v1` for `HOSTKEY_CAPTURE`)
  - `evidence_json` (string, required — chronology/containment/parity evidence bundle bound to `evidence_bundle.bundle_sha256`)
  - `web2_identity_json` (string, optional for `HOSTKEY_PREP`, required anti-substitution reference for `HOSTKEY_CAPTURE`)
  - `reason` (string, required)
- **Job 1 — `preview` (AP-024 read-only; zero secrets, zero `environment:`):**
  - `runs-on: ubuntu-24.04`, `timeout-minutes: 15`, `permissions: { contents: read }`, `concurrency: { group: web1-hostkey-capture-preview-${{ github.run_id }}, cancel-in-progress: false }`.
  - Zero `environment:`, zero `secrets.*`, zero write/apply/dispatch/host-key-write credentials.
  - Emits fail-closed defaults first (`verdict=HOLD`, `manifest_sha256=`, `valid_until=`, `preview_run_id=${{ github.run_id }}`), runs `python3 -I scripts/lib/command-manifest.py digest` + `grade --expected-kind hostkey_verify --phase "$PHASE" --commit-sha "$GITHUB_SHA" --workflow-sha256 "$wf_sha" --evidence-file "$work/evidence.json"` (plus `--attestation-file "$work/attestation.json"` for `HOSTKEY_CAPTURE`).
  - For `HOSTKEY_PREP`: verifies live 28/10 provisioner census (`web1_hostkey_derive_provisioner_census`) and validates committed `apps/web-platform/infra/web-1-ssh-host-key.pub` shape via `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` (non-dial, read-only).
  - For `HOSTKEY_CAPTURE`: runs offline `web1_hostkey_grade_chronology` against supplied `evidence_json`, `attestation_json`, `web2_identity_json`, and committed pin file.
  - Overwrites `verdict=PASS`, `manifest_sha256`, `valid_until` only on pass; prints machine-parseable `VERDICT=PASS|HOLD` line and summary.
- **Job 2 — `verify` (AP-024 independently credentialed verification job, strictly read-only):**
  - `needs: [preview]`, `if: github.event_name == 'workflow_dispatch' && inputs.mode == 'verify' && needs.preview.outputs.verdict == 'PASS'`.
  - `concurrency: { group: web1-hostkey-capture-verify-${{ github.run_id }}, cancel-in-progress: false }` (independent per-run group; zero R2 lock contention).
  - `environment: web-platform-infra-apply` (enforces `main`-only deployment-branch policy + required reviewer approval).
  - `permissions: { contents: read, pull-requests: read, actions: read }` (strictly read-only; zero `contents: write`, zero `pull-requests: write`, zero `actions: write`, zero `DOPPLER_TOKEN*`, zero `infra-credentials`, zero `terraform`, zero SSH keys, zero `ssh-keyscan`).
  - Steps (all xtrace-refusing `case "$-" in *x*) exit 78 ;; esac`, `set -euo pipefail`, `umask 077`, zero artifact upload, zero raw key-body echo):
    1. Checkout (`actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1`, `persist-credentials: false`).
    2. Independent approval & manifest verification: enforces `GITHUB_REF == refs/heads/main`, `github.run_attempt == '1'`, `needs.preview.outputs.verdict == 'PASS'`, `needs.preview.outputs.preview_run_id == github.run_id`, exact 64-hex `confirm_manifest_sha256 == needs.preview.outputs.manifest_sha256`, and independently re-runs `python3 -I scripts/lib/command-manifest.py grade --expected-kind hostkey_verify ...`.
    3. Live read-only GitHub API containment & chronology verification (`GH_TOKEN: ${{ github.token }}`):
       - Queries `gh api` (read-only) for `web-platform-release.yml` and `apply-web-platform-infra.yml` runs to verify continuous release exclusion during the freeze window.
       - For `HOSTKEY_PREP`: verifies live 28/10 census (`web1_hostkey_derive_provisioner_census`), validates committed pin file shape via `write-known-hosts.sh`, and verifies zero unauthorized release/apply runs.
       - For `HOSTKEY_CAPTURE`: queries live Pin PR (`pin_pr_number` from manifest) via read-only `gh api` (changed files strictly `["apps/web-platform/infra/web-1-ssh-host-key.pub"]`, `merged == true`, `merge_commit_sha`, concluded check-runs `success`), merges live readback into fail-closed `web1_hostkey_grade_chronology` against committed `apps/web-platform/infra/web-1-ssh-host-key.pub`, and enforces 28 web-1 / 10 web-2 authenticated pinned parity + zero web-2 substitution.
    4. `if: always()` step: shreds/deletes `${WORK_DIR}` under `${RUNNER_TEMP}` and emits `VERDICT=VERIFIED|HOLD mode=verify phase=... run_id=... command_manifest_sha256=...` to stdout and `$GITHUB_STEP_SUMMARY`.

### 4. Repo-Wide CI Census Audit Summary (Verified 2026-12-25)

| Census / Gate | Action Required | Verified Reason |
|---|---|---|
| `.github/workflows/infra-validation.yml` | **EDIT** — add 4 paths under `pull_request.paths` | Ensures PRs editing `web1-hostkey-capture.yml`, `web1-hostkey-gate.sh`, or its 2 test suites trigger `infra-validation.yml` (mirrors Vehicle #4 lines 148–151) |
| `scripts/test-all.sh` | **EDIT** — add 2 `run_suite` lines under `if want_scripts; then` | Required by `scripts/lint-orphan-test-suites.sh` (`tests/scripts/test-*.sh` are never auto-globbed) |
| `scripts/lib/test-affected-paths.sh` | **EDIT** — add `AFFECTED_WEB1_HOSTKEY_GATE_PATHS` & `AFFECTED_WEB1_HOSTKEY_WORKFLOW_PATHS` | Preserves registration-only affected-path selection |
| `scripts/suite-durations.tsv` & `scripts/suite-shard-legs.tsv` | **EDIT** — add `tests/scripts/web1-hostkey-gate` & `tests/scripts/web1-hostkey-workflow` (`1723\tfloor`, leg `8`) | Required by `plugins/soleur/test/scripts-shard-totality.test.sh` (exact shard assignment for every registered script suite) |
| `plugins/soleur/test/preflight-discoverability-test.test.ts` | **EDIT** — bump `BASELINE_DECLARED_PROBES` `128 → 129` | Plan declares one genuine `credentials_required:` Better Stack Logs probe (`SOLEUR_WEBHOOK_TLS_HEALTH`) |
| `plugins/soleur/test/terraform-target-parity.test.ts` | **NO EDIT** — run & verify green | `web1-hostkey-capture.yml` runs zero `terraform plan|apply` on `apps/web-platform/infra` |
| `plugins/soleur/test/r2-p4-fence.test.sh` | **NO EDIT** — run & verify green | `web1-hostkey-capture.yml` runs zero `terraform init` |
| `tests/scripts/test-infra-privileged-tier-census.sh` | **NO EDIT** — run & verify green | `verify` declares `environment: web-platform-infra-apply` (in `TIER_B_ENVIRONMENTS`) with zero `infra-credentials` / `doppler-token-tf` / Tier-B secret reads |
| `scripts/jump-flip-preflight.test.sh` | **NO EDIT** — run & verify green | `web1-hostkey-capture.yml` uses zero `cf-tunnel-ssh-bridge`, zero Terraform, and neither `terraform-apply-web-platform-host` nor `web-1-swap` (F7 stays 13) |
| `tests/scripts/test-no-tofu-ssh.sh` | **NO EDIT** — run & verify green | Zero TOFU spellings, zero raw SSH dials, zero `ssh-keyscan` writes; test fixtures construct banned strings by concatenation |
| `tests/scripts/test-plan-gate-preamble.sh` | **NO EDIT** — run & verify green | `web1-hostkey-gate.sh` declares no `local plan_json` |
| `check-workflow-duplicate-keys.py`, `lint-actions-event-policy.py`, `workflow-file-size.test.ts`, `lint-shell-trace-credential-refusal.test.sh`, `lint-trap-tempfile-ownership.test.sh`, `lint-guard-contract.py`, `lint-infra-no-human-steps.py`, `lint-orphan-test-suites.sh`, `scripts-shard-totality.test.sh` | **NO EDIT** — run & verify green | All structural/policy invariants satisfied by construction |

## Files to Edit

1. `scripts/lib/command-manifest.py` — add `"hostkey_verify"` to `SANCTIONED_COMMAND_KINDS`, add closed semantic allowlists for `HOSTKEY_PREP` and `HOSTKEY_CAPTURE`, and add `--attestation-file` and `--evidence-file` cryptographic binding flags to `grade`.
2. `tests/scripts/test-command-manifest.sh` — add positive, negative, cross-kind isolation (`hostkey_verify` vs `terraform_saved_plan_apply`), attestation-binding, and evidence-hash tests for `HOSTKEY_PREP` and `HOSTKEY_CAPTURE`; raise `MIN_CASES` floor proportionally.
3. `.github/workflows/infra-validation.yml` — add the 4 Vehicle #5 paths (`.github/workflows/web1-hostkey-capture.yml`, `tests/scripts/lib/web1-hostkey-gate.sh`, `tests/scripts/test-web1-hostkey-gate.sh`, `tests/scripts/test-web1-hostkey-workflow.sh`) to `pull_request.paths`.
4. `scripts/test-all.sh` — add two single-line `run_suite` registrations under `if want_scripts; then` for `tests/scripts/test-web1-hostkey-gate.sh` and `tests/scripts/test-web1-hostkey-workflow.sh`.
5. `scripts/lib/test-affected-paths.sh` — add `AFFECTED_WEB1_HOSTKEY_GATE_PATHS` and `AFFECTED_WEB1_HOSTKEY_WORKFLOW_PATHS` blocks, keeping the diff registration-only.
6. `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` — add duration floor (`1723\tfloor`) and shard-leg (`8`) rows for `tests/scripts/web1-hostkey-gate` and `tests/scripts/web1-hostkey-workflow`.
7. `plugins/soleur/test/preflight-discoverability-test.test.ts` — bump `BASELINE_DECLARED_PROBES` from `128` to `129` with PLACEMENT/TRUTH/NO-SUBSTITUTE provenance comment for this plan's genuine `credentials_required` Better Stack Logs probe.

## Files to Create

1. `tests/scripts/lib/web1-hostkey-gate.sh` — fail-closed sourced gate library enforcing live 28/10 provisioner census derivation, non-dial/no-writer proof, `soleur.identity_attestation.v1` + off-host ECDSA-P256 fingerprint + read-only `ADMIN_IPS` comparison (reusing `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` and `scripts/capture-web-1-host-key.sh` invariants), pin-PR path/merge/continuous-release-exclusion containment, fresh post-merge freeze revalidation, authenticated pinned 28/10 parity grading, and web-2 anti-substitution.
2. `tests/scripts/test-web1-hostkey-gate.sh` — deterministic TDD battery with ADR-193 self-test, non-tautological `CASES` conservation, `MIN_CASES` floor, ephemeral keys generated at runtime via `ssh-keygen`, RFC 5737 test IPv4s, full chronology + anti-substitution tests, and `cmp -s`-verified library-copy mutation controls.
3. `.github/workflows/web1-hostkey-capture.yml` — sanctioned manual-only (`workflow_dispatch`) host-key preparation & post-R chronology verification workflow with AP-024 read-only `preview` separated from independently reviewer-gated read-only `verify` (`environment: web-platform-infra-apply`, zero write/apply/dispatch/host-key-write credentials).
4. `tests/scripts/test-web1-hostkey-workflow.sh` — structural + PyYAML + `cmp -s` mutation test suite verifying `workflow_dispatch`-only trigger, AP-024 credential/step separation, zero write/Terraform/SSH/TOFU operations, `--expected-kind hostkey_verify`, `refs/heads/main` + `run_attempt == 1` + verbatim `confirm_manifest_sha256`, `if: always()` temp shredding, and byte-ceiling compliance.

**Explicitly untouched (verified zero diff before merge):** `apps/web-platform/**` (including `apps/web-platform/infra/web-1-ssh-host-key.pub` and `tunnel.tf`), `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/web-platform-release.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, runtime `plugins/soleur/` (only `plugins/soleur/test/preflight-discoverability-test.test.ts`), `docs/legal/**`, and `scripts/encryption-posture-ledger.json`.

## Open Code-Review Overlap

Live query (`gh issue list --label code-review --state open --limit 200`) against every file in `## Files to Edit` returned 5 open issues:

- **#13854 (`plugins/soleur/test/terraform-target-parity.test.ts` — pin every graded apply line and workflow-level keys for host-creating jobs in other workflows):** **Acknowledged.** `.github/workflows/web1-hostkey-capture.yml` carries zero `terraform apply` lines, zero workflow-level `defaults:`, and zero workflow-level `env:` secrets, honoring `#13854`'s hygiene invariants without modifying `terraform-target-parity.test.ts`.
- **#7942 (`scripts/test-all.sh`, `.github/workflows/infra-validation.yml` — two mutation batteries in `plugins/soleur/test/` named `*.mutation.sh` run in no gate):** **Acknowledged.** Unrelated pre-existing plugin test naming concern; our new suites follow the canonical `tests/scripts/test-*.sh` convention and are explicitly registered in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, and `infra-validation.yml`.
- **#8735 (`.github/workflows/infra-validation.yml` — `notify-main-failure` misses cancelled jobs):** **Acknowledged.** Unrelated notification-job concern; this PR only appends 4 path entries to `pull_request.paths`.
- **#14542 / #14550 (`scripts/lib/test-affected-paths.sh` — heartbeat `.tf` files / F23 heartbeat guard):** **Acknowledged.** Unrelated heartbeat-guard concerns; this PR only adds registration-only `AFFECTED_WEB1_HOSTKEY_*_PATHS` arrays.
- **#14397 / #14398 (open jump-holder flip & standby drain PRs touching `tunnel.tf`):** **Acknowledged.** Zero file overlap because `apps/web-platform/**` is completely untouched.

## User-Brand Impact

- **If this lands broken, the user experiences:** A fail-open host-key gate or chronology bypass during future immutable web-1 replacement could accept a TOFU or MITM-captured SSH host key, allow web-2's key/boot ID/parity rows to substitute for web-1, or allow a pin-PR merge to trigger an uncontained `web-platform-release.yml` deploy mid-freeze — risking single-user workspace data loss, broken deployments, or compromised host-key trust on the production web control plane.
- **If this leaks, the user's workflow and credentials are exposed via:** An AP-024 credential boundary collapse granting write/apply/host-key-write credentials to a read-only verification job, raw key bodies or temporary verification files leaking into public GitHub Actions logs/artifacts, or a `hostkey_verify` manifest bypassing `--expected-kind` isolation to reach a mutating Terraform apply workflow.
- **Brand-survival threshold:** `single-user incident`
- **Sign-off & review gates:** `requires_cpo_signoff: true` is set in frontmatter; `soleur:engineering:review:user-impact-reviewer` MUST run during review phase. No public security, PQ, loopback, or universal-encryption claim is made or authorized by this prerequisite.

## GDPR / Compliance Gate (Advisory)

Triggered by `brand_survival_threshold: single-user incident` (plan Phase 2.7 trigger (b)). Advisory assessment (not legal advice; CLO sign-off remains required before any future production dispatch):

- **Regulated-data surfaces touched:** None. Zero database schemas, migrations, auth flows, API routes, legal documents (`docs/legal/**`), or canonical encryption ledger rows (`scripts/encryption-posture-ledger.json`) are modified.
- **Public-repository evidence minimization & synthesized fixtures:** All test keys are ephemeral ECDSA-P256 / ED25519 / RSA keys generated at runtime via `ssh-keygen`, using RFC 5737 test IPv4s (`192.0.2.x`, `198.51.100.x`, `203.0.113.x`) and `@example.com` emails (`cq-test-fixtures-synthesized-only`). `.github/workflows/web1-hostkey-capture.yml` runs with `umask 077`, uploads zero workflow artifacts, prints only SHA256 fingerprints (never raw key bodies), and shreds temp files in `if: always()`.
- **Critical findings:** None introduced by this non-destructive prerequisite. Existing production-dispatch CLO holds from the controlling master plan remain in force.

## Infrastructure (IaC)

### Terraform changes

- **None in this PR.** Zero files under `apps/web-platform/infra/**` are edited (`web-1-ssh-host-key.pub` and `tunnel.tf` remain byte-identical to `origin/main`).

### Apply path

- **No apply path in this PR or in `.github/workflows/web1-hostkey-capture.yml`.** `web1-hostkey-capture.yml` is strictly a manual `workflow_dispatch` read-only chronology, containment, and parity verification workflow with zero Terraform commands and zero write permissions.

### Host fan-out

- Not applicable: this PR introduces zero `terraform_data` SSH provisioners and zero HCL edits; `web1_hostkey_derive_provisioner_census` read-only inspects the existing 28 web-1 and 10 web-2 resources.

### Distinctness / drift safeguards

- `web1-hostkey-capture.yml` runs zero `terraform` commands and uses its own per-run concurrency groups (`web1-hostkey-capture-preview-${{ github.run_id }}`, `web1-hostkey-capture-verify-${{ github.run_id }}`), preventing any interference with `terraform-apply-web-platform-host` or `web-1-swap`.

### Vendor-tier reality check

- Uses only existing GitHub Actions runner capabilities, read-only `GITHUB_TOKEN` (`contents: read, pull-requests: read, actions: read`), and the existing `web-platform-infra-apply` GitHub environment. Zero new vendor resources, secrets, endpoints, or billing tiers are introduced.

## Observability

```yaml
liveness_signal:
  what: "SOLEUR_WEBHOOK_TLS_HEALTH rows in L3 Better Stack Logs for web-1 and web-2 private-network terminators plus deterministic VERDICT=PASS|VERIFIED|HOLD stdout and step-summary lines from web1-hostkey-capture.yml and tests/scripts/lib/web1-hostkey-gate.sh"
  cadence: "Existing periodic emitter for SOLEUR_WEBHOOK_TLS_HEALTH (trailing 30m read); on-demand per workflow_dispatch for web1-hostkey-capture.yml"
  alert_target: "Existing webhook TLS monitors and GitHub Actions ::error:: workflow failure annotations; zero alert-SQL changes"
  configured_in: "apps/web-platform/infra/soleur-webhook-tls.sh, tests/scripts/lib/web1-hostkey-gate.sh, and .github/workflows/web1-hostkey-capture.yml"
error_reporting:
  destination: "L6 GitHub Actions workflow logs and ::error:: annotations; L3 Better Stack Logs for existing host-local TLS floor rows"
  fail_loud: "Every chronology violation, fingerprint mismatch, TOFU/CI-keyscan indicator, non-allowlisted pin-PR file, uncontained release run during freeze, stale pre-merge freeze revalidation, missing provisioner item, or web-2 substitution emits explicit VERDICT=HOLD stage=<stage> reason=<reason> and exits non-zero"
failure_modes:
  - mode: "HOSTKEY_PREP or HOSTKEY_CAPTURE manifest fails RFC 8785 pre-parse, kind isolation (--expected-kind hostkey_verify), attestation hash binding, or evidence hash binding"
    detection: "L6 workflow log ::error:: from scripts/lib/command-manifest.py grade in both preview and independent verify jobs"
    alert_route: "Terminates workflow immediately with VERDICT=HOLD before any API readback or serve-eligibility verdict"
  - mode: "Off-host fingerprint differs from ADMIN_IPS direct vantage, pin file fails write-known-hosts.sh shape check, or CI keyscan/private IPv4 is attempted"
    detection: "L6 workflow log VERDICT=HOLD stage=offhost_admin_ips reason=<token> from web1_hostkey_verify_offhost_and_admin_ips"
    alert_route: "Blocks pin verification and keeps new web-1 drained; zero TOFU fallback"
  - mode: "Pin PR touches files outside apps/web-platform/infra/web-1-ssh-host-key.pub, lacks concluded merge, or overlaps an uncontained release/apply run during freeze"
    detection: "L6 workflow log VERDICT=HOLD stage=pin_pr_containment reason=<token> from web1_hostkey_verify_pin_pr_containment + read-only gh api run check"
    alert_route: "Holds post-R progression and blocks freeze revalidation and parity grading"
  - mode: "Freeze revalidation is stale (pre-merge) or fail-open, or any of the 28 web-1 / 10 web-2 parity items is missing, unauthenticated, or substituted from web-2"
    detection: "L6 workflow log VERDICT=HOLD stage=<freeze_revalidation|parity> reason=<token> from web1_hostkey_verify_fresh_freeze_revalidation / web1_hostkey_grade_parity; L3 Better Stack SOLEUR_WEBHOOK_TLS_HEALTH confirms terminator health floor"
    alert_route: "Refuses serve eligibility; new web-1 stays drained while web-2 continues serving"
logs:
  where: "L6 GitHub Actions run logs and job step summaries (fingerprint-only output, zero raw key bodies, zero artifact uploads); L3 Better Stack Logs for SOLEUR_WEBHOOK_TLS_HEALTH"
  retention: "Existing GitHub Actions and Better Stack retention only; zero new log sink or persistent evidence store"
discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5"
  expected_output: "SOLEUR_WEBHOOK_TLS_HEALTH"
  credentials_required: "Doppler soleur/prd_terraform BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} — Better Stack Logs exposes no unauthenticated read surface, and no public endpoint proves live web-1/web-2 host-local private-network TLS floor rows without SSH; a source grep proves only that the emitter exists"
```

## Task Design

```yaml
tasks:
  - task: "web1-hostkey-capture"
    trigger: "Manual workflow_dispatch only on .github/workflows/web1-hostkey-capture.yml with phase (HOSTKEY_PREP|HOSTKEY_CAPTURE) and mode (preview|verify); zero push, schedule, pull_request, pull_request_target, or workflow_run triggers"
    services: "Reads committed repo gates/scripts, GitHub Actions run context, and (in verify only) read-only GitHub REST API via GITHUB_TOKEN (contents: read, pull-requests: read, actions: read) under reviewer-gated environment web-platform-infra-apply; zero write/apply/dispatch/host-key-write credentials in either job"
    next: "Nothing automatic; preview emits command_manifest_sha256 for verbatim approval, and verify emits deterministic VERDICT=VERIFIED|HOLD without mutating git, opening/merging PRs, dialing SSH, or advancing to B3/serve"
    human_reentry: "Inspect preview summary's command_manifest_sha256 and valid_until, then approve web-platform-infra-apply environment gate with exact confirm_manifest_sha256; on any HOLD verdict resolve the named stage failure and dispatch a fresh attempt-1 manifest"
    dedupe: "Recomputed RFC 8785 command_manifest_sha256 + confirm_manifest_sha256 verbatim match + --expected-kind hostkey_verify + github.run_attempt == '1' refusal + prior_attestation_sha256 and evidence_bundle.bundle_sha256 cryptographic pins"
    source_dedupe: "not a ticket source"
```

## Architecture Decision (ADR/C4)

### ADR

No new ADR or ADR amendment is required for this non-destructive prerequisite: it operationalizes **ADR-237** (SSH host keys are pinned, no TOFU), **ADR-148** (distinct gated dispatch), **ADR-241** (Tier-B main-only environments), **ADR-327** (bastion jump holder), and the master replacement plan's binding CTO rulings (CTO conflict ruling Item 10, CTO follow-up Items 6 & 8, AP-024 credential/step separation).

### C4 views

**No C4 impact — verified by running `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS on 2026-12-25):**

- Zero new external human actors, external systems/vendors, containers, persistent data stores, Resend emitters, Inngest cron monitors, or plugin agents are added.
- Live topology remains completely unchanged; `web1-hostkey-capture.yml` is a manual-only read-only verification workflow inside the already-modeled `github` system.

## Encryption Posture

No new persistent store, network connection, recipient, legal disclosure, or canonical encryption ledger row (`scripts/encryption-posture-ledger.json`) is introduced by this prerequisite. Existing public LUKS disclosures in `docs/legal/privacy-policy.md` and `scripts/encryption-posture-ledger.json` remain completely untouched. The entries below are structurally scoped strictly to the new non-destructive verification gates authored here (`disclosed_as: "not-publicly-claimed"`).

```yaml
at_rest:
  - store: "ephemeral runner-local host-key manifest, attestation, and evidence JSON scratch files during web1-hostkey-capture.yml execution (no new persistent store; existing hcloud_volume.workspaces_luks public posture unchanged)"
    mechanism: "ephemeral-runner-umask077-shred"
    evidence: "web1-hostkey-capture.yml sets umask 077, keeps work files local under RUNNER_TEMP with zero artifact upload, prints only SHA256 fingerprints (never raw key bodies), and shreds/removes all scratch files in if: always()"
    defends_against: "accidental publication of raw host-key pin payloads or verification scratch files in public GitHub Actions logs or workflow artifacts"
    does_not_defend: "compromised GitHub-hosted runner kernel/memory during active step execution, or manual disclosure of inputs outside the workflow"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable for ephemeral runner scratch: verified statically by tests/scripts/test-web1-hostkey-workflow.sh"
in_transit:
  - connection: "new verification-gate claim for future post-R authenticated pinned SSH parity verification and read-only GitHub API containment queries (no live SSH dial or HCL edit in this PR)"
    tls: "HTTPS TLS 1.2+ for read-only GitHub API (gh api); SSH-2.0 with committed ECDSA-P256 host-key pin validated by .github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh (no TOFU)"
    cert_verification: "on"
    does_not_defend: "compromised new web-1 root/host key prior to off-host emission, compromised ADMIN_IPS capture vantage, or forged offline evidence JSON outside live GitHub API readback"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — Multi-phase `soleur.command_manifest.v1` host-key allowlist & strict kind isolation

**Property.** `scripts/lib/command-manifest.py` admits `HOSTKEY_PREP` and `HOSTKEY_CAPTURE` manifests if and only if raw bytes pass strict RFC 8785 pre-parse validation, `command.kind == "hostkey_verify"` matches `--expected-kind hostkey_verify`, `command.workflow == ".github/workflows/web1-hostkey-capture.yml"`, `targets == []`, `saved_plan_sha256 is None`, `secret_refs == []`, `allow_tofu is False`, `pin_path == "apps/web-platform/infra/web-1-ssh-host-key.pub"`, `expected_web1_provisioners == 28`, `expected_web2_provisioners == 10`, and (for `HOSTKEY_CAPTURE`) `prior_attestation_sha256` and every identity-tuple field cryptographically match `soleur.identity_attestation.v1` (`read_only: true`, `authorizes_mutation: false`) while `evidence_bundle.bundle_sha256` matches `sha256(jcs(evidence))`. A `hostkey_verify` manifest is always rejected by `--expected-kind terraform_saved_plan_apply` and by plan-hash binding.

**Assembly.** Both `.github/workflows/web1-hostkey-capture.yml` (`preview` and `verify` jobs) and `.github/workflows/web1-mgmt-failover.yml` invoke `python3 -I scripts/lib/command-manifest.py grade` with explicit `--expected-kind`, making `check_semantic_allowlist` and `grade` the single chokepoint across all manifest phases and kinds.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Pass a valid `HOSTKEY_CAPTURE` (`kind: "hostkey_verify"`) manifest with `--expected-kind terraform_saved_plan_apply` or with `--graded-plan-sha256` | RED — cross-kind isolation rejects immediately (`command_kind_mismatch`) |
| Set `allow_tofu: true`, change `pin_path` to another file, set `expected_web1_provisioners: 27` or `expected_web2_provisioners: 9`, or pass a private IPv4 (`10.0.1.10`) as `admin_ips_vantage_ipv4` | RED — semantic allowlist rejects even with valid recomputed `command_manifest_sha256` |
| Omit `prior_attestation_sha256` in `HOSTKEY_CAPTURE`, or supply an `--attestation-file` whose `new_server_id`, `primary_ip.address`, `app_image_digest`, or JCS SHA-256 differs from the manifest | RED — attestation cryptographic binding rejects |
| Supply an `--evidence-file` whose JCS SHA-256 differs from `evidence_bundle.bundle_sha256`, or inject a non-empty `secret_refs` or `targets` list | RED — evidence/credential containment rejects |
| Harness / dispatch vacuity: neuter `test-command-manifest.sh` assertion accounting or drop below `MIN_CASES` | RED — ADR-193 self-test, non-tautological `CASES` conservation, and `MIN_CASES` floor fail |
| Must-PASS non-canonical input: valid `HOSTKEY_PREP` and `HOSTKEY_CAPTURE` manifests with permuted JSON key order and RFC 5737 `198.51.100.42` vantage IP | PASS (rc 0) with identical RFC 8785 `command_manifest_sha256` across key-order permutations |

### Guard 2 — Post-R host-key chronology, off-host / `ADMIN_IPS` comparison, and pin-PR containment

**Property.** `tests/scripts/lib/web1-hostkey-gate.sh` (`web1_hostkey_verify_nondial_nowriter`, `web1_hostkey_verify_offhost_and_admin_ips`, `web1_hostkey_verify_pin_pr_containment`, `web1_hostkey_verify_fresh_freeze_revalidation`) returns PASS (exit 0) if and only if non-dial/no-writer state is proven, off-host ECDSA-P256 fingerprint equals `ssh-keygen -lf` and equals the direct `ADMIN_IPS` vantage scan on `attestation.primary_ip.address` (non-CI, non-tunnel, public/RFC5737 IPv4), the candidate pin file passes `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` and H1 header fingerprint parity, the pin PR modifies exclusively `apps/web-platform/infra/web-1-ssh-host-key.pub` with concluded merge + zero uncontained release/apply runs during freeze, and freeze revalidation is strictly post-merge and authoritative.

**Assembly.** Every chronology stage flows through `web1_hostkey_grade_chronology` in `tests/scripts/lib/web1-hostkey-gate.sh`, which delegates attestation schema validation to `scripts/lib/command-manifest.py validate-attestation` and pin-file shape validation to `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` (zero duplicated regex drift).

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Flip `ssh_dials_attempted` to `1`, `active_writers` to `1`, `tofu_detected` to `true`, or `exempt_configured` to `true` | RED — `nondial_nowriter` refuses (`HOLD`) |
| Mismatch `admin_ips` key/fingerprint vs `offhost`, set `ran_in_ci: true`, set `via_cloudflare_tunnel: true`, pass RFC 1918 IP `10.0.1.10`, or supply an ED25519 / RSA / multi-key / mismatched-header pin file | RED — `offhost_admin_ips` / `write-known-hosts.sh` refuses (`HOLD`) |
| Add a second file alongside `apps/web-platform/infra/web-1-ssh-host-key.pub` in `changed_files`, set `checks_concluded_success: false`, or inject 1 `web_platform_release_push_runs` during freeze | RED — `pin_pr_containment` refuses (`HOLD`) |
| Set `freeze_revalidation.revalidated_at <= pin_pr.merged_at` (stale pre-merge cache), set `fallback_used: true`, or invert any two chronology timestamps | RED — monotonic chronology / fresh freeze revalidation refuses (`HOLD`) |
| Library-copy mutant neutering each guard arm in a scratch copy of `web1-hostkey-gate.sh` (verified via `cmp -s`) + ADR-193 self-test & floor | RED — proves every arm and the test harness are load-bearing |
| Must-PASS non-canonical input: fresh ephemeral ECDSA-P256 keypair with CRLF-terminated pin file + comments + valid RFC 5737 `203.0.113.42` IP | PASS (rc 0) — proves non-hardcoded key/IP acceptance matching `write-known-hosts.sh` CRLF tolerance |

### Guard 3 — Complete 28/10 authenticated pinned parity & web-2 anti-substitution

**Property.** `web1_hostkey_derive_provisioner_census` and `web1_hostkey_grade_parity` return PASS (exit 0) if and only if the live HCL sweep yields all 28 web-1 and 10 web-2 SSH `terraform_data` resources (`0` other), every one of the 28 web-1 and 10 web-2 items has a post-merge `status == "pass"` row authenticated exclusively via `auth_mode == "pinned_host_key"` (`tofu_used === false`, `adhoc_ssh === false`), and zero web-1 items or top-level web-1 evidence substitute web-2's host-key fingerprint, `boot_id`, server ID, inventory SHA-256, or serve row ID.

**Assembly.** `web1_hostkey_grade_parity` derives the authoritative 28/10 resource sets dynamically from `apps/web-platform/infra/*.tf` via `web1_hostkey_derive_provisioner_census` (never a stale hardcoded count-only check) and cross-checks every web-1 item against both `soleur.identity_attestation.v1` and `web2_identity_json`.

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Omit 1 of the 28 web-1 items (e.g., `terraform_data.workspaces_boot_unlock_install`) or 1 of the 10 web-2 items (e.g., `terraform_data.root_authorized_keys_web2`) | RED — exact set equality against live HCL census fails |
| Mark any single item `tofu_used: true`, `adhoc_ssh: true`, `auth_mode: "keyscan"`, `status: "skip"`, or timestamp `verified_at <= pin_merge_timestamp` | RED — authenticated pinned post-merge parity gate rejects |
| Substitute web-2's `host_key_fp`, `boot_id`, `server_id`, `inventory_sha256`, or `serve_row_id` into any web-1 parity item or candidate pin file | RED — `web2_substitution_detected` rejects immediately |
| Duplicate one web-1 item to inflate count back to 28 while dropping another item | RED — duplicate/set-equality check catches missing resource |
| Library-copy mutant neutering the anti-substitution or census-set check (verified via `cmp -s`) | RED — proves both guards are load-bearing |
| Must-PASS non-canonical input: synthetic sandbox `infra_dir` with reordered HCL declarations producing exact 28 web-1 / 10 web-2 sets and distinct web-1/web-2 identities | PASS (rc 0) — proves live derivation rather than hardcoded order |

### Guard 4 — AP-024 read-only manual workflow & zero-TOFU / repo-invariant compliance

**Property.** `.github/workflows/web1-hostkey-capture.yml` triggers exclusively on `workflow_dispatch`, grants zero `environment:` and zero `secrets.*` to `preview`, gates `verify` under `environment: web-platform-infra-apply` with strictly read-only permissions (`contents: read, pull-requests: read, actions: read`), zero write/apply/dispatch/host-key-write credentials, zero Terraform commands, zero SSH dials/TOFU, explicit `--expected-kind hostkey_verify`, `refs/heads/main` + `run_attempt == 1` + verbatim `confirm_manifest_sha256`, `if: always()` temp-file shredding, and passes every repo-wide workflow and census test.

**Assembly.** Verified by `tests/scripts/test-web1-hostkey-workflow.sh` (PyYAML structural assertions + `cmp -s` mutation battery) AND by all live repo-wide sweeps (`test-no-tofu-ssh.sh`, `test-infra-privileged-tier-census.sh`, `terraform-target-parity.test.ts`, `r2-p4-fence.test.sh`, `jump-flip-preflight.test.sh`, `workflow-file-size.test.ts`, `check-workflow-duplicate-keys.py`, `lint-actions-event-policy.py`, `lint-shell-trace-credential-refusal.test.sh`, `lint-trap-tempfile-ownership.test.sh`, `lint-orphan-test-suites.sh`, `scripts-shard-totality.test.sh`).

**Mutation matrix:**

| Mutation | Expected |
|---|---|
| Add `push:`, `schedule:`, `pull_request:`, or `workflow_run:` trigger to `web1-hostkey-capture.yml` | RED — manual-only trigger check fails |
| Add `environment:`, `secrets.*`, `contents: write`, `pull-requests: write`, `terraform`, or `ssh-keyscan` to `preview` or `verify` | RED — AP-024 credential & non-dial isolation checks fail |
| Remove `--expected-kind hostkey_verify`, `refs/heads/main`, `run_attempt == 1`, `confirm_manifest_sha256`, or `if: always()` shred cleanup in `verify` | RED — independent verification / containment / cleanup checks fail |
| Add workflow-level `defaults:` or share `terraform-apply-web-platform-host` / `web-1-swap` concurrency group | RED — workflow hygiene & F7 isolation checks fail |
| Harness / dispatch vacuity: `cmp -s` unchanged mutant copy or dropped assertions below `MIN_CASES` | RED — ADR-193 self-test & floor fail |
| Must-PASS non-canonical input: add a benign read-only diagnostic echo step in `preview` | PASS (rc 0) — proves structural invariants, not brittle line-count equality |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Implement and ship Vehicle #5 (Non-destructive Web-1 Host-Key Automation & Containment Prerequisite) for Epic #14081... Non-destructive prerequisite ONLY: ZERO edits under `apps/web-platform/**`, `.github/workflows/apply-web-platform-infra.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, or runtime `plugins/soleur/` (test files under `plugins/soleur/test/**` only where required by repo-wide censuses/baselines)." | Overview, Files to Edit/Create exclusions, AC10 | mapped |
| 2 | "Live cloud/production mutations remain on HOLD: no live `workflow_dispatch`, no real host key capture/pin edit (`apps/web-platform/infra/web-1-ssh-host-key.pub` untouched), no Terraform apply, no `tunnel.tf` edit (PR #14397/#14398 open). Synthesized fixtures ONLY (ephemeral keys generated at test time via `ssh-keygen`, RFC 5737 test IPv4s, `@example.com` emails)." | Overview, GDPR Gate, Test Scenarios, AC10 | mapped |
| 3 | "Must satisfy CTO conflict ruling Item 10 + CTO follow-up Items 6 & 8 + AP-024 + Guard Contract + Observability + Encryption Posture (new-claim-only `disclosed_as: \"not-publicly-claimed\"`, no legal/ledger edits): Pre-Q lands and reviews ONLY non-dial automation, off-host fingerprint emission/verification, read-only `ADMIN_IPS` vantage comparison, pin-PR/trigger-containment machinery... fresh freeze revalidation, and authenticated pinned parity grading (all 28 web-1 and 10 web-2 items; web-2 keys/boot IDs/server IDs/inventory/serve rows NEVER substitute for web-1)." | Technical Approach §§1–3, Guards 1–4, Observability, Encryption Posture, AC1–AC7 | mapped |
| 4 | "Post-R chronology encoded and enforced fail-closed by gates & manifest schema: non-dial/no-writer proof -> `soleur.identity_attestation.v1` binding (actual new server ID, boot_id, apply epoch, Primary IP) -> off-host fingerprint emission -> read-only `ADMIN_IPS` comparison -> reviewed pin PR with trigger containment + concluded merge -> fresh freeze revalidation -> authenticated pinned parity (28 web-1 / 10 web-2) -> serve eligibility. Zero TOFU (must comply with `tests/scripts/test-no-tofu-ssh.sh`), zero ad-hoc SSH parity delivery." | Technical Approach §§1–2, Guards 2–3, AC2–AC5 | mapped |
| 5 | "Reuse existing repo primitives: extend `scripts/lib/command-manifest.py` for `HOSTKEY_PREP` and `HOSTKEY_CAPTURE` phases (with strict `--expected-kind` isolation matching PR #14592's learning), reuse `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` shape semantics, reuse `scripts/capture-web-1-host-key.sh` invariants, create `tests/scripts/lib/web1-hostkey-gate.sh`, `tests/scripts/test-web1-hostkey-gate.sh`, manual-only `.github/workflows/web1-hostkey-capture.yml` (workflow_dispatch ONLY, AP-024 read-only `preview` separated from independently credentialed verification job), and `tests/scripts/test-web1-hostkey-workflow.sh`." | Technical Approach §§1–3, Files to Edit/Create, AC1–AC7 | mapped |
| 6 | "Audit EVERY repo-wide CI census that scans workflows, tests, and plans so the plan specifies exact registrations/updates: `infra-validation.yml`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `plugins/soleur/test/preflight-discoverability-test.test.ts` (current `BASELINE_DECLARED_PROBES`!), `plugins/soleur/test/terraform-target-parity.test.ts`, `plugins/soleur/test/r2-p4-fence.test.sh`, `tests/scripts/test-infra-privileged-tier-census.sh`, `tests/scripts/test-no-tofu-ssh.sh`, `scripts/lint-infra-no-human-steps.py`, `scripts/lint-guard-contract.py`, `check-workflow-duplicate-keys.py`, `lint-actions-event-policy.py`, `lint-shell-trace-credential-refusal.test.sh`, `lint-trap-tempfile-ownership.test.sh`." | Technical Approach §4, Research Insights, Files to Edit, AC8, AC9 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/lib/command-manifest.py` + `tests/scripts/test-command-manifest.sh` (`HOSTKEY_PREP`, `HOSTKEY_CAPTURE`, `--expected-kind hostkey_verify`, attestation/evidence binding) | Ask 5 ("extend `scripts/lib/command-manifest.py` for `HOSTKEY_PREP` and `HOSTKEY_CAPTURE` phases (with strict `--expected-kind` isolation matching PR #14592's learning)") | asked |
| `tests/scripts/lib/web1-hostkey-gate.sh` + `tests/scripts/test-web1-hostkey-gate.sh` | Ask 5 ("create `tests/scripts/lib/web1-hostkey-gate.sh`, `tests/scripts/test-web1-hostkey-gate.sh`") | asked |
| `.github/workflows/web1-hostkey-capture.yml` + `tests/scripts/test-web1-hostkey-workflow.sh` | Ask 5 ("manual-only `.github/workflows/web1-hostkey-capture.yml`... and `tests/scripts/test-web1-hostkey-workflow.sh`") | asked |
| `.github/workflows/infra-validation.yml`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` registrations | Ask 6 ("Audit EVERY repo-wide CI census... so the plan specifies exact registrations/updates") | asked |
| `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` `128 → 129`) | Ask 6 ("`plugins/soleur/test/preflight-discoverability-test.test.ts` (current `BASELINE_DECLARED_PROBES`!)") | asked |

### Split Assessment

- Subsystems touched: 4 — `scripts`, `tests`, `.github`, `plugins/soleur`
- Planned files: 11 (7 edited — including `suite-durations.tsv` + `suite-shard-legs.tsv` — and 4 created) | Estimated changed lines: ~1,650 (mostly deterministic tests and fail-closed verification gates)
- Recommendation: **single PR** — already split out of Epic `#14081`'s 6-vehicle master plan as standalone Vehicle #5; the `plugins/soleur` touch is a 1-line `BASELINE_DECLARED_PROBES` metadata bump (`128 → 129`) required by CI G1, and splitting manifest/gate/workflow would land an unwired half-gate with no workflow consumer.

## Acceptance Criteria

- [ ] **AC1 — Multi-phase manifest & kind isolation (`deterministic`):** `scripts/lib/command-manifest.py` admits `HOSTKEY_PREP` and `HOSTKEY_CAPTURE` exclusively under `command.kind == "hostkey_verify"` (`--expected-kind hostkey_verify`), cryptographically binds `--attestation-file` (`soleur.identity_attestation.v1` SHA-256 + identity tuple) and `--evidence-file` (`evidence_bundle.bundle_sha256`), rejects `allow_tofu: true`, private IPv4s, wrong pin path, wrong `28`/`10` counts, non-empty `targets`/`secret_refs`, and cross-kind submission into `terraform_saved_plan_apply`; `bash tests/scripts/test-command-manifest.sh` passes with raised `MIN_CASES`.
- [ ] **AC2 — Live 28/10 provisioner census & non-dial/no-writer proof (`deterministic`):** `web1_hostkey_derive_provisioner_census` derives exact `28` web-1, `10` web-2, `0` other SSH `terraform_data` resources from `apps/web-platform/infra/*.tf` (comment-stripped, brace-balanced), and `web1_hostkey_verify_nondial_nowriter` fails closed on any non-zero SSH dial, active writer, started container, TOFU flag, ad-hoc SSH parity flag, inactive freeze, or `exempt_configured: true`.
- [ ] **AC3 — Off-host fingerprint, `ADMIN_IPS` vantage comparison & canonical pin validation (`deterministic`):** `web1_hostkey_verify_offhost_and_admin_ips` validates `soleur.identity_attestation.v1`, verifies off-host ECDSA-P256 fingerprint equals `ssh-keygen -lf` and equals direct `ADMIN_IPS` scan on `attestation.primary_ip.address` (refusing CI, tunnel, RFC 1918/loopback, multi-key, non-ECDSA-P256, and `known_hosts_conflict`), delegates candidate pin-file validation to `.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh` + H1 `# fingerprint:` header parity, and refuses web-2 key substitution.
- [ ] **AC4 — Pin-PR containment, continuous release exclusion & fresh post-merge freeze revalidation (`deterministic`):** `web1_hostkey_verify_pin_pr_containment` enforces single-file allowlist `["apps/web-platform/infra/web-1-ssh-host-key.pub"]`, concluded merge (`state == "MERGED"`, 40-hex `merge_commit_sha`, `checks_concluded_success === true`, `pending_or_failed_checks === 0`, `same_turn_watch_terminal === true`), pin-file SHA-256 + fingerprint match, and zero uncontained `web-platform-release.yml` / `apply-web-platform-infra.yml` runs during freeze; `web1_hostkey_verify_fresh_freeze_revalidation` enforces strictly post-merge (`revalidated_at > pin_merge_timestamp`) authoritative freeze state with zero writers/sessions/fallbacks.
- [ ] **AC5 — Authenticated pinned 28/10 parity & web-2 anti-substitution (`deterministic`):** `web1_hostkey_grade_parity` and `web1_hostkey_grade_chronology` enforce monotonic chronology timestamps across all 7 stages, exact 28 web-1 / 10 web-2 set equality against live HCL census, pinned host-key auth (`tofu_used === false`, `adhoc_ssh === false`, post-merge timestamps), and immediate rejection (`web2_substitution_detected`) if web-2's host-key fingerprint, `boot_id`, server ID, inventory hash, or serve row substitutes for web-1; `bash tests/scripts/test-web1-hostkey-gate.sh` passes including `cmp -s`-verified library-copy mutation controls.
- [ ] **AC6 — Sanctioned manual-only workflow & AP-024 separation (`deterministic`):** `.github/workflows/web1-hostkey-capture.yml` triggers ONLY on `workflow_dispatch`, keeps `preview` free of `environment:` and `secrets.*`, gates `verify` on `environment: web-platform-infra-apply` + strictly read-only permissions (`contents: read, pull-requests: read, actions: read`) + zero write/apply/dispatch/host-key-write credentials + zero Terraform + zero SSH/TOFU + `refs/heads/main` + `run_attempt == 1` + verbatim `confirm_manifest_sha256` + `--expected-kind hostkey_verify` + `if: always()` temp-file shredding; `bash tests/scripts/test-web1-hostkey-workflow.sh` passes including `cmp -s` workflow mutation controls.
- [ ] **AC7 — Synthesized fixtures only & zero-TOFU compliance (`deterministic`):** Every test key is generated ephemerally at runtime via `ssh-keygen`, every test IPv4 uses RFC 5737 ranges, zero real host keys or production secrets appear in tests/fixtures, and `bash tests/scripts/test-no-tofu-ssh.sh` passes with zero allowlist additions.
- [ ] **AC8 — All repo-wide CI & workflow invariants green (`deterministic`):** Every invariant passes green on HEAD:
  - `bash tests/scripts/test-command-manifest.sh`
  - `bash tests/scripts/test-web1-hostkey-gate.sh`
  - `bash tests/scripts/test-web1-hostkey-workflow.sh`
  - `bash tests/scripts/test-no-tofu-ssh.sh`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `bash tests/scripts/test-plan-gate-preamble.sh`
  - `bash tests/scripts/test-git-data-root-token-census.sh`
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
  - `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` (with `BASELINE_DECLARED_PROBES` bumped `128 → 129`)
  - `python3 scripts/lint-guard-contract.py`
  - `python3 scripts/lint-infra-no-human-steps.py --changed`
- [ ] **AC9 — Registration & shard-totality cleanliness (`deterministic`):** Both new suites (`tests/scripts/test-web1-hostkey-gate.sh` and `tests/scripts/test-web1-hostkey-workflow.sh`) are registered in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, and `.github/workflows/infra-validation.yml`, passing `lint-orphan-test-suites.sh` and `scripts-shard-totality.test.sh`.
- [ ] **AC10 — Strict non-destructive boundary (`deterministic`):** `git diff origin/main...HEAD --name-only` contains ZERO files under `apps/web-platform/`, ZERO edits to `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/web-platform-release.yml`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/apply-refusals.sh`, runtime `plugins/soleur/` (only `plugins/soleur/test/preflight-discoverability-test.test.ts`), `docs/legal/`, or `scripts/encryption-posture-ledger.json`; PR body cites `Ref #14081` (NEVER `Closes #14081`).

## Test Scenarios (TDD Plan)

Implement strictly test-first (RED → GREEN → REFACTOR) per `cq-write-failing-tests-before`:

1. **Phase 1 — Multi-Phase Manifest Extension (`tests/scripts/test-command-manifest.sh` → `scripts/lib/command-manifest.py`):**
   - RED: add tests for `HOSTKEY_PREP` and `HOSTKEY_CAPTURE` valid manifests (permuted key orders → identical RFC 8785 digest), `--expected-kind hostkey_verify`, cross-kind rejection (`hostkey_verify` passed to `--expected-kind terraform_saved_plan_apply` and plan-hash binding), `--attestation-file` match & field-by-field mismatch (server ID, Primary IP, image digest, JCS hash), `--evidence-file` match & mismatch, `allow_tofu: true` reject, non-allowlisted `pin_path` reject, wrong `28`/`10` count reject, private IPv4 reject, non-empty `secret_refs`/`targets` reject, and missing `prior_attestation_sha256` on `HOSTKEY_CAPTURE`.
   - GREEN: implement `"hostkey_verify"` and `HOSTKEY_PREP`/`HOSTKEY_CAPTURE` allowlists + `--attestation-file`/`--evidence-file` in `scripts/lib/command-manifest.py`; bump `MIN_CASES` in `tests/scripts/test-command-manifest.sh`.
2. **Phase 2 — Host-Key Chronology, Containment & 28/10 Parity Gate (`tests/scripts/test-web1-hostkey-gate.sh` → `tests/scripts/lib/web1-hostkey-gate.sh`):**
   - RED: create `tests/scripts/test-web1-hostkey-gate.sh` with ADR-193 self-test, non-tautological `CASES` conservation, ephemeral `ssh-keygen` keys, RFC 5737 test IPv4s, live 28/10 HCL census test, all 7 stage positive & negative controls (non-dial/no-writer, attestation + off-host + `ADMIN_IPS` + `write-known-hosts.sh` + H1 header + CRLF must-PASS, pin-PR single-file allowlist + concluded merge + continuous release exclusion during freeze, strictly post-merge freeze revalidation, 28 web-1 / 10 web-2 authenticated pinned parity, all 5 web-2→web-1 anti-substitution axes, monotonic timestamp inversions), and `cmp -s`-verified library-copy mutation controls.
   - GREEN: implement `tests/scripts/lib/web1-hostkey-gate.sh`.
3. **Phase 3 — Manual-Only AP-024 Workflow (`tests/scripts/test-web1-hostkey-workflow.sh` → `.github/workflows/web1-hostkey-capture.yml`):**
   - RED: create `tests/scripts/test-web1-hostkey-workflow.sh` verifying `workflow_dispatch`-only trigger, AP-024 read-only `preview` vs independently reviewer-gated read-only `verify`, zero write/apply/dispatch/host-key-write credentials, zero Terraform, zero SSH/TOFU, `--expected-kind hostkey_verify`, `refs/heads/main`, `run_attempt == 1`, verbatim `confirm_manifest_sha256`, `if: always()` shred cleanup, byte-ceiling compliance, and `cmp -s` workflow mutation checks.
   - GREEN: create `.github/workflows/web1-hostkey-capture.yml`.
4. **Phase 4 — Repo-Wide Registrations & Full Invariant Sweep:**
   - Register the 2 new suites in `.github/workflows/infra-validation.yml`, `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.
   - Bump `BASELINE_DECLARED_PROBES` `128 → 129` in `plugins/soleur/test/preflight-discoverability-test.test.ts` with exact PLACEMENT/TRUTH/NO-SUBSTITUTE provenance comment.
   - Run all 20 AC8 suites and verify AC10 zero-touch boundary.

## Domain Review

**Domains relevant:** engineering, operations, legal, product. (No UI surface — Product/UX Gate tier is `NONE`.)

### Engineering

**Status:** reviewed (technical rulings recorded in `decision-challenges.md` — `hostkey_verify` strict kind isolation, read-only `verify` under `environment: web-platform-infra-apply` with zero Terraform/Doppler/SSH/write credentials, live HCL 28/10 census derivation across all `*.tf`, direct delegation to `write-known-hosts.sh`).
**Assessment:** Every gate follows repo-canonical fail-closed patterns (ADR-237, AP-024, ADR-193, PR `#14592` learnings).

### Operations

**Status:** reviewed (non-destructive prerequisite scope).
**Assessment:** Zero live dispatch, zero Terraform apply, zero pin-file edit, zero push-release trigger, and zero collision with `#14397`/`#14398`/`#14408`.

### Legal

**Status:** reviewed (advisory GDPR gate complete; zero legal/ledger edits).
**Assessment:** Zero regulated-data surfaces, zero legal-doc or canonical-ledger changes, new-claim-only `disclosed_as: "not-publicly-claimed"`, synthesized ephemeral fixtures only, and fingerprint-only logging. Full CLO pre-dispatch re-review remains mandatory before any future live production dispatch per the master plan.

### Product

**Status:** `brand_survival_threshold: single-user incident` confirmed (`requires_cpo_signoff: true`); `soleur:engineering:review:user-impact-reviewer` required at review time. No UI surface (`Product/UX Gate: NONE`).

## Sharp Edges

- **PR #14592 learning — strict `--expected-kind` isolation:** Always pin `--expected-kind hostkey_verify` in every `web1-hostkey-capture.yml` grade call so `hostkey_verify` manifests stay isolated from `terraform_saved_plan_apply` workflows.
- **PR #14592 learning — `bash -c` flag ordering:** Never pass `bash -euo pipefail -c '...'` (`lint-bot-synthetic-completeness.sh` rejects non-flag words before `-c`); always place `case "$-" in *x*) exit 78 ;; esac; set -euo pipefail;` inside the `-c` payload.
- **PR #14592 learning — ADR-193 non-tautological `CASES` conservation:** Increment `CASES` at call sites / non-terminal assertion wrappers, never inside `pass()`/`fail()`, so neutering `fail()` trips `PASS + FAIL != CASES`.
- **`tests/scripts/test-no-tofu-ssh.sh` strict scanner:** Any test fixture constructing banned SSH option or keyscan tokens MUST assemble them by string concatenation so `test-no-tofu-ssh.sh` stays at 0 unexpected hits with zero allowlist additions.
- **`scripts/lint-trap-tempfile-ownership.test.sh`:** Never install `trap ... EXIT` inside sourced library `tests/scripts/lib/web1-hostkey-gate.sh`; clean up scratch dirs on every return path and annotate `mktemp` with `# lint-trap-ownership: ok — <reason>`.
- **`BASELINE_DECLARED_PROBES`:** Live `origin/main` is `128` (not `126` from Vehicle #4); bump `128 → 129` in `plugins/soleur/test/preflight-discoverability-test.test.ts` during implementation.
