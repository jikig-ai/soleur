---
title: "infra: three cf-tunnel-ssh-bridge callers run without a protected environment (probe, luks-verify, luks-cutover dry-run)"
date: 2026-12-10
slug: feat-bridge-callers-protected-environment
branch: feat-13786-bridge-callers-env
issue: 13786
---

## Overview

Every workflow that opens the CF Tunnel SSH bridge should run inside a protected GitHub environment, and the bridge's three secrets (the CF Access `ci_ssh` service-token pair and the CI SSH private key) should be readable only through the environment-scoped Tier-B Doppler token rather than the repo-level one. Today three callers reach the prod hosts as root from any branch that can edit the workflow. This plan follows the binding CTO ruling of 2026-12-10 recorded on #13786. Ref #12867.

**Status (2026-12-10): research checkpoint only, not an implementation plan.** The second CTO ruling (#13786, issuecomment-7582756802) folds this issue into the CI SSH key target PR of step 3: the credentials must be re-minted in a new privileged Terraform root, which is a CI key rotation under ADR-327 and the R10 drain/replace order. That PR is planned after J-b (#13763). The research below is its input; its plan carries the phases, the acceptance criteria and the Operator Holds.

## Research Insights

### Premise Validation

Checked 2026-12-10: #13786, #13764, #12867 and #13859 are open; J-b1 is open draft PR #13763 (branch `feat-12867-jump-b-flip`). Every file the issue names exists on origin/main. Collision pre-check: no open PR names #13786; the foreign `test-all.sh` processes belong to the J-b1 worktree (expected peer work, not a duplicate). One premise of the issue was stale in the J-a ruling and is corrected here: `workspaces-luks-cutover.yml` is not already protected — its `preflight` job and its dry-run arm open the bridge with no environment. One premise of the first CTO ruling did not hold: "nothing new is minted" — no Tier-B Doppler write token exists (see Writers below), so the write side needed a second ruling.

### Property List

- P1. No job can open the CF Tunnel SSH bridge unless it runs in a protected, main-only GitHub environment.
- P2. The three bridge secrets (`CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`, `DEPLOY_SSH_PRIVATE_KEY`) are readable only through an environment-scoped Doppler token, not the repo-level `DOPPLER_TOKEN`.
- P3. The writers of those secrets keep the readers' copy current (a rotation or a push-apply sync lands where the bridge reads).
- P4. The daily `workspaces-luks-verify.yml` cron keeps running unattended (no required reviewer).
- P5. A failure to read a secret from the new location names the location and stops before any key is written.

### Cut List

- A new GitHub environment for the bridge callers → P1 → the existing Terraform-managed `infra-privileged` environment already is main-only with no reviewers (`apps/web-platform/infra/infra-privileged-environment.tf:34`; live API 2026-12-10: `custom_branch_policies`, policy `main`, 0 reviewers).
- A new Doppler project for the bridge → P2 → the existing Tier-B project `soleur-infra-privileged`, read through `DOPPLER_TOKEN_INFRA_PRIVILEGED` (already an `infra-privileged` environment secret), covers it (ADR-241).

### Callers of `.github/actions/cf-tunnel-ssh-bridge` (origin/main)

| Workflow / job | Triggers | `environment:` today | Other prd_terraform reads |
|---|---|---|---|
| `apply-web-platform-infra.yml` `apply` (bridge :1099) | push main, dispatch | `infra-privileged` (:245) | many, plus `DOPPLER_TOKEN_WRITE` sync (:988) |
| `apply-web-platform-infra.yml` `vector_redeliver` (:6697) | dispatch | `web-platform-infra-apply` (:6602) | yes |
| `apply-deploy-pipeline-fix.yml` `apply` (:331) | push main, dispatch | `infra-privileged` (:246) | yes |
| `git-data-cutover.yml` `cutover` (:527), `wipe` (:1251) | dispatch | `web-platform-infra-apply` (:140, :909) | yes |
| `workspaces-luks-cutover.yml` `preflight` (:179) | dispatch | none (pinned by test :252-255) | none besides the bridge |
| `workspaces-luks-cutover.yml` `cutover` (:381) | dispatch | expression (:293), empty on a plain dry-run | `HCLOUD_TOKEN_READONLY` (:448) |
| `jump-dial-probe.yml` `probe` (:85) | dispatch, job `if: main` (:47) | none | `DOPPLER_TOKEN_PRD` (:60) |
| `workspaces-luks-verify.yml` `verify` (:212) | cron `41 4 * * *` (:110), dispatch | none | presence check (:177) |

### The bridge

Every Doppler read in `action.yml` sets `DOPPLER_PROJECT=soleur`, `DOPPLER_CONFIG=prd_terraform`: the Access token pair (:163-192), `DEPLOY_SSH_PRIVATE_KEY` (:194-246, keyfile plus Terraform-mode `TF_VAR_ci_ssh_private_key`), a `doppler-read.sh tf console` for web IPs (:286, Terraform mode), `APP_DOMAIN_BASE` (:321), and the CF Access gate (:625). The bare `want=` (:217) and `targets=` (:284) assignments run under the step's `set -euo pipefail` with no named failure. `teardown.sh` shreds the keyfile and the generated config's siblings but not the push-apply saved plan or plan JSON. `write-ssh-config.sh --print-web-targets` is the one literal site for the web targets (:53-55).

### Writers of the three secrets

All hard-coded to `soleur/prd_terraform`:

- (a) `apply-web-platform-infra.yml` push job, step "Sync CF Access CI-SSH service token to Doppler" (:983-1010), every push, `DOPPLER_TOKEN_WRITE`.
- (b) the `ci_ssh_token_replace` job (:6015; sync :6265-6290), `DOPPLER_TOKEN_WRITE`.
- (c) operator-local `apps/web-platform/infra/scripts/sync-ci-ssh-access-token.sh` (:76, :79).
- (d) `doppler_secret.deploy_ssh_private_key` (`apps/web-platform/infra/ci-ssh-key.tf:83-90`), written on the operator-local full apply.

The only Doppler write token is `DOPPLER_TOKEN_WRITE`, read/write on `soleur/prd_terraform` (`doppler-write-token.tf:40-44`); ADR-241 D6 records its move to Tier B as decided, not implemented. No Tier-B write token exists.

### Tests that pin the current shape

- `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` pins `-c prd_terraform` (:542, :835); with `write-ssh-config.test.sh` and `teardown.test.sh` registered at `scripts/test-all.sh:6709-6711`.
- `apps/web-platform/infra/workspaces-luks-cutover-workflow.test.sh` asserts `preflight` declares no environment (:252-255) and that the cutover expression is the only environment in the file (:387-390). Glob-registered through `run-registered-suites.sh`.
- `tests/scripts/test-infra-privileged-tier-census.sh` (test-all.sh:7087) classifies jobs by Tier-B name references.
- `.github/actions/infra-credentials/infra-credentials.test.sh` (test-all.sh:6706), the loader.

### Overlap with in-flight work

J-b1 (`origin/main...origin/feat-12867-jump-b-flip`) changes `teardown.sh`, `write-ssh-config.sh` and their tests, `jump-dial-probe.yml`, `jump-dial-probe.sh`, `model.c4`, `bastion-host.md`, `scripts/test-all.sh`. This plan's implementation starts only after J-b1 merges. The connector PR (branch `feat-12867-connector-registry-pr`, not yet opened) touches the census; whichever merges second rebases.

### Architecture records

ADR-241 (credential tiers, main-only environment secrets; D2 environment boundary, D3 carrier project, D6 write-token move). ADR-327 (bastion). C4 `model.c4` has Tier-B `github -> doppler` edges (:914-939) and `github -> tunnel` (:893); none names the bridge secrets. J-a decision row: `knowledge-base/project/specs/archive/20261209-175649-feat-one-shot-12867-jump-a/decision-challenges.md:36`.

### Institutional learnings

- `2026-07-17-workflow-env-gate-references-unprovisioned-environment-auto-approves.md`: an `environment:` that Terraform does not provision is auto-created unprotected. `infra-privileged` is Terraform-managed, so the reference is safe; a test must keep it that way.
- `2026-11-25-i-fixed-the-gate-instead-of-the-workflow-and-shipped-an-empty-token.md`: every job naming an environment secret must declare that `environment:` (census G1b).
- `2026-12-01-a-narrower-credential-load-inherited-a-gate-that-needed-the-broad-one.md`: after narrowing a load, run a reverse census of callers that can no longer see a key a gate needs.
- `security-issues/2026-10-01-the-credential-move-was-sound-and-the-guard-and-the-scope-were-inherited.md`: re-derive token scope and guard reach when a credential moves.
- `security-issues/2026-09-30-isolating-a-secret-onto-a-host-is-bounded-by-every-channel-that-can-change-the-host.md`: custody is bounded by every channel that can change the reading process.
- `integration-issues/2026-10-19-doppler-branch-config-does-not-inherit-new-keys-and-my-fix-trusted-prose-on-both-sides.md`: verify a key's presence with `doppler secrets --only-names`, never prose.
- `2026-10-24-credential-tier-cutover-invalidates-recipes-asymmetrically.md`: narrowing a tier leaves reads green and breaks writes; sweep by secret name.
- `2026-05-20-doppler-write-token-bootstrap-cycle-and-access-enum.md`: `${{ secrets.X }}` is fixed at job start; Doppler `access` is `read` or `read/write`.
- `bug-fixes/2026-09-14-read-a-never-completed-rotation-script-before-firing-it.md`: rehearse the irreversible delete step end to end with stubs.
- `2026-07-18-cutover-bridge-dryrun-guard-and-workflow-step-vs-in-script-ssh.md`: trace each workflow's SSH path before copying a bridge guard.

### Community overlap

No community skill or agent covers this (functional-discovery, 2026-12-10).
