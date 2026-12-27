---
title: "feat(infra): CI key custody move — mint the CI SSH key and ci_ssh Access token in a privileged root, gate every bridge caller (#13786)"
date: 2026-12-13
slug: feat-ci-key-custody-move
branch: feat-12867-ci-ssh-key-target
issue: 13786
closes: none
refs: [12867, 13786]
type: feature
lane: single-domain
domain: engineering
priority: p2-medium
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

## Overview

Move custody of the CI SSH key and the Cloudflare Access `ci_ssh` service token out of the branch-readable `soleur/prd_terraform` store and the Tier-A-readable main-root state, into a new privileged Terraform root (`apps/web-platform/infra/ci-ssh-key-root/`). Its state lives in the privileged bucket, and its secrets land in a narrow Doppler project (`soleur-ci-ssh`, config `prd`) readable through the main-only environment secret `DOPPLER_TOKEN_CI_SSH` and through the workplace-wide Tier-B `DOPPLER_TOKEN_TF` (handed to every `doppler-token-tf: true` job), never through the repo-level `DOPPLER_TOKEN`. Then every caller of the CF Tunnel SSH bridge gets a protected environment, and the key is rotated under ADR-327 and the R10 drain/replace order. Ref #12867 (web-1 retirement step 3), Ref #13786.

The work ships as four merges (CTO ruling A1, 2026-12-13):

| Merge | What | Changes production on merge? | Draftable now? |
|---|---|---|---|
| **M1** (this branch) | The new root (key, narrow project, token, its own Access policy on the SSH application) and its dispatch-only, reviewer-gated apply workflow, plus guard and registry wiring | Yes: a release and a main-root push apply run; the new root applies only on a dispatch | Yes, built in this session |
| **M2** | Web-1 and web-2 accept the new public key beside the old one (through `apply-deploy-pipeline-fix.yml`, never a web-2 rebuild); cloud-init carries both keys; committed `ci-ssh-key.pub` with the postcondition and anchored refusal; the `new-credential` probe proves every hop | Yes (key roll) | Skeleton only: needs the minted public key from M1's first apply |
| **M3** | Hard cutover: every caller reads the three secrets through the bridge's second input; writers (a)–(c) retired; `environment:` on the three callers; drift checks re-pointed; `remint` and `restore` jobs; R11 re-pointed | Yes | Partly: the bridge, writer, environment and drift edits can be drafted |
| **M4** | Bastion rebuild with only the new key; cleanup: delete the three keys from `prd_terraform`, retire writer (d), destroy the old Access token and main-root key, drop the old key from `authorized_keys` | Yes | No: gated on the per-environment evidence (CTO D1) |

Sequencing (CTO ruling Q1, 2026-12-13): planning and M1's draft start now, off main, not stacked on J-b2 #14048. Nothing in the rotation set merges before #14048 merges. Every key-set act (M1's first apply, the M2 and M3 merges, the bastion rebuild, M4) runs only while the committed jump holder is web-1, i.e. after the J-c standby drain #14049 merges, and all of it finishes before the re-flip J-d. The re-flip J-d is its own follow-up plan, gated on M4.

## Research Reconciliation — Spec vs. Codebase

| Claim (ruling or research input) | Reality (measured 2026-12-13) | Plan response |
|---|---|---|
| `DOPPLER_TOKEN_WRITE` is branch-readable (second-pass ruling) | Environment-only: an `infra-privileged` and `web-platform-infra-apply` secret, absent from repo-level secrets (live `gh api`) | Premise corrected (CTO F7). The move still stands: the three secrets sit in `prd_terraform`, which the repo-level `DOPPLER_TOKEN` reads, and `tls_private_key.ci_ssh` sits in Tier-A-readable state (ADR-320, #10582) |
| A new root removed from `OTHER_ROOTS` is auto-added by the drift row (A3) | `R4-roots-drift` is an equality check and goes red (`tests/scripts/test-jump-holder-gate.sh` `roots_tree` vs `OTHER_ROOTS`) | Add `KEY_ROOTS`; drift row asserts tree == `OTHER_ROOTS ∪ KEY_ROOTS`, disjoint; new declaration row (CTO F4) |
| Gate called "with its own resource addresses" (A3) | `tests/scripts/lib/jump-holder-gate.sh` hard-codes `tls_private_key.ci_ssh`, `doppler_secret.deploy_ssh_private_key`, `terraform_data.root_authorized_keys` | The new root reuses the first two names verbatim; the library is not parameterised (CTO F4). Addresses are root-relative, so the two roots never collide in one plan |
| Library at `scripts/lib/jump-holder-gate.sh` | It is `tests/scripts/lib/jump-holder-gate.sh` (sources `scripts/lib/jump-holder.sh`) | Cite the real path |
| `ci-ssh-key.pub` exists for comparison (A2) | Absent; `file()` on a missing path fails | No check in M1; M2 commits the file and adds an unconditional postcondition in the same PR (CTO E7) |
| Pattern root writes secrets with a read token it mints | `git-data-root-key/access.tf` mints no read token (forgotten via `removed`, `destroy = false`); Tier-B read tokens are operator-seeded environment secrets | Same: the new root creates the project, environment and secrets, never a read token. `DOPPLER_TOKEN_CI_SSH` is hold 2, `Operator-reserved:` |
| Pattern workflow environment is `infra-privileged` (second pass) | The pattern applies in `web-platform-infra-apply` (1 required reviewer); `infra-privileged` has 0 reviewers | `web-platform-infra-apply`, dispatch-only, confirm input (CTO F1) |
| AGENTS rule `hr-every-new-terraform-root-must-include-an` names `soleur-terraform-state` | Tier-B precedent uses the privileged bucket via the loader (`.github/actions/infra-credentials/action.yml` `PRIV_BUCKET`) | Amend the rule body in M1; id unchanged (CTO F5) |
| Bridge bare `want=` / `targets=` assignments need fixing (research plan) | Fixed by #14031 (`action.yml` near :228 and :300) | Dropped |
| Pattern backend credentials fall back to Tier-A `AWS_*` | `apply-git-data-root-key.yml` near :98-100 | Not copied; privileged-bucket pair only, workflow refuses any other bucket (CTO F5) |
| The gate's live holder read needs `CF_API_TOKEN`, `TUNNEL_ID`, `TUNNEL_ACCOUNT_ID` | Unset ones are read from `prd_terraform` and from `terraform output` of the main root (`jump_holder_verdict`) | The new workflow supplies all three from `prd_terraform` (`CF_API_TOKEN`, `CF_TUNNEL_ID`, and the tunnel account id read the way `scripts/jump-flip-preflight.sh` reads it), so it never initialises the main root |

## Research Insights

### Premise Validation

Checked 2026-12-13: #13786 and #12867 are open. #14048 (J-b2, open, CONFLICTING with main), #14049 (J-c, draft), #13944 is open (#14070 has since merged: eee740304f is an ancestor of the M1 merge base). J-b1 #13763 and the #13764 sweep #14031 are merged. Collision pre-check: no open PR names #13786 (`SOLEUR_COLLISION exit=0`). For #12867 the hits are #14048, #14049 and #13944, which are expected siblings, not duplicates. The step-3 peer session confirmed it does not own this PR. The second-pass ruling's premise that `DOPPLER_TOKEN_WRITE` is branch-readable is stale (see the Reconciliation table above). Every file this plan edits exists on main 454c622548. The local `origin/main` has since moved to eee740304f, so line numbers are re-measured at rebase.

### Property List

- P1. No job can open the CF Tunnel SSH bridge unless it runs in a protected, main-only GitHub environment. (M3 adds the environments; complete at M4, because a run started before M3, or a re-run of an old job, uses the old SHA's bridge and the old `prd_terraform` copies until M4 deletes them)
- P2. The three bridge secrets (`CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`, `DEPLOY_SSH_PRIVATE_KEY`) are readable through `DOPPLER_TOKEN_CI_SSH` and through the workplace-wide `DOPPLER_TOKEN_TF` (delivered to every `doppler-token-tf: true` job, including the push apply), never through the repo-level `DOPPLER_TOKEN`. (M1 creates the store, M3 switches the readers, M4 deletes the old copies)
- P3. The CI private key and the Access token secret never land in Tier-A-readable state or in a branch-readable store. (M1 mints there; M4 removes the main-root copy, which is what lets ADR-320 move to accepted)
- P4. The daily `workspaces-luks-verify.yml` cron keeps running unattended (no required reviewer). (M3)
- P5. A failure to read a secret from the new location names the location and stops before any key is written. (M3)
- P6. Minting or changing the CI key in any Terraform root passes the jump-holder rotation gate; no root is silently exempt. (M1)
- P7. Merging M1 changes no resource in the new root, but it does start two production runs: `web-platform-release.yml` (a release and deploy of the web hosts, on any `apps/web-platform/**` change) and the `apply-web-platform-infra.yml` push apply of the main root (the sibling suite and `suite-shard-legs.tsv` match `apps/web-platform/infra/**`). The main root's only `.tf` change is `prevent_destroy` on `cloudflare_zero_trust_access_application.ssh` plus two comments in `tunnel.tf` (CTO V1), which plans no resource change, so that apply changes only drift already pending in its target set (CTO S2). The new root's first apply happens only on a dispatch that a reviewer approves. (M1)

### Cut List

- A new GitHub environment for the bridge callers → P1 → the existing Terraform-managed `infra-privileged`, `web-platform-infra-apply` and `workspaces-luks-cutover` environments (main-only; live 2026-12-13).
- Reusing `soleur-infra-privileged` for the three secrets (research plan) → P2 → cut by the second-pass ruling: a narrow project scoped to these three secrets, so the read token reaches nothing else.
- A Tier-B Cloudflare token for the new root → P3 → it adds no protection while `cf_api_token` stays in Tier A; reuse it and record the residual (CTO F3).
- Parameterising the gate library → P6 → identical resource names cover it with one code path (CTO F4).
- A Terraform `output` for the public key and token id → M2 handoff → a workflow step that reads state through `jq` covers it; the census forbids outputs (CTO F2).
- Copying all 27 git-data mutation rows → test coverage → only the properties this root newly carries (CTO F6).

### Relevant files (main 454c622548)

- Pattern root: `apps/web-platform/infra/git-data-root-key/{main.tf,key.tf,access.tf,variables.tf,.terraform.lock.hcl}`. Partial S3 backend key `web-platform/git-data-root-key/terraform.tfstate`, no bucket literal, `use_lockfile = false`. Providers: doppler `~> 1.21` (1.21.2), tls `~> 4.0` (4.3.0). `prevent_destroy` on key holders. Variables come from `doppler run -p soleur -c prd_terraform --name-transformer tf-var`; `doppler_token_tf` comes through the loader's `doppler-token-tf` input.
- Pattern workflow: `.github/workflows/apply-git-data-root-key.yml`. Dispatch plus confirm input; `web-platform-infra-apply`; concurrency `git-data-state`; init `-lockfile=readonly`; saved plan; allowlist refusal (no `if:` and no `continue-on-error`); apply of the saved plan; print from state; shred; ops email on failure. Terraform 1.10.5.
- Pattern test: `apps/web-platform/infra/git-data-root-key.test.sh`. Auto-registered by the `run-registered-suites.sh` glob (`find … -name '*.test.sh'`) and sharded in `suite-shard-legs.tsv`.
- Current mint: `apps/web-platform/infra/ci-ssh-key.tf` (`tls_private_key.ci_ssh` ED25519, `local.ci_ssh_pubkey`, `doppler_secret.deploy_ssh_private_key` → `soleur/prd_terraform`, `terraform_data.root_authorized_keys` → web-1 only, `output "ci_ssh_public_key_openssh"`). `apps/web-platform/infra/tunnel.tf` (`cloudflare_zero_trust_access_service_token.ci_ssh` `github-actions-ci-ssh`, `create_before_destroy`; policy `ci_ssh_service_token` includes the single token id; outputs `ci_ssh_access_service_token_client_id/_client_secret`).
- Rotation-gate library: `tests/scripts/lib/jump-holder-gate.sh` (`ci_key_rotation_gate <saved-plan>`, `ci_key_rotation_bound <saved-plan>`, `jump_holder_verdict`). Sweep: `tests/scripts/test-jump-holder-gate.sh` (`OTHER_ROOTS` frozenset, sweep exemption, `R4-roots-drift`, A3 name pin).
- Consumers of the public key: `bastion.tf` (`jump_authorized_key = local.ci_ssh_pubkey`), `bastion-cloud-init.yml` (`soleur-jump` authorized_keys), `server.tf` → `cloud-init.yml` (web hosts), and the pins in `bastion.test.sh` and `plugins/soleur/test/terraform-target-parity.test.ts`.
- Writers of the three secrets: (a) `apply-web-platform-infra.yml` push job, CF Access CI-SSH token sync step; (b) the `ci_ssh_token_replace` job's sync; (c) `apps/web-platform/infra/scripts/sync-ci-ssh-access-token.sh`; (d) `doppler_secret.deploy_ssh_private_key`.
- Bridge callers (re-measured by the CTO, 2026-12-13): `apply-web-platform-infra.yml` `apply` (bridge ~:1112), `vector_redeliver` (~:6524); `apply-deploy-pipeline-fix.yml` `apply`; `git-data-cutover.yml` `cutover` (~:542), `wipe` (~:1268); `workspaces-luks-cutover.yml` `preflight`, `cutover` (~:382); `jump-dial-probe.yml` `probe` (~:102); `workspaces-luks-verify.yml` `verify`: 9 jobs in 6 workflows (census re-run 2026-12-13). M3 and M4 derive the set from every job whose steps use `./.github/actions/cf-tunnel-ssh-bridge`, parsed as YAML, with an unclassified bucket and a floor of 9, never from this list.
- Environments (live 2026-12-13):
  - `infra-privileged`: main-only, 0 reviewers. Secrets: `DOPPLER_TOKEN_INFRA_APP`, `DOPPLER_TOKEN_INFRA_PRIVILEGED`, `DOPPLER_TOKEN_R2_ACCOUNT_TOKENS`, `DOPPLER_TOKEN_WRITE`.
  - `web-platform-infra-apply`: main-only, 1 reviewer. Secrets: `DOPPLER_TOKEN_GIT_DATA_FLAG`, `DOPPLER_TOKEN_GIT_DATA_ROOT`, `DOPPLER_TOKEN_INFRA_PRIVILEGED`, `DOPPLER_TOKEN_WRITE`.
  - `workspaces-luks-cutover`: main-only, 1 reviewer. Secret: `DOPPLER_TOKEN_INFRA_PRIVILEGED`.
- `prd_terraform` holds `CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`, `DEPLOY_SSH_PRIVATE_KEY`, `CF_API_TOKEN`, `CF_TUNNEL_ID`, `CF_ACCOUNT_ID`, `CF_ZONE_ID` (names only, read 2026-12-13). The project `soleur-ci-ssh` does not exist.
- Environment secrets are not Terraform-managed: the TF GitHub App gets 403 on them (`workspaces-luks-fresh-boot.tf`, `inngest-arm-write-token.tf` comments). Hence `DOPPLER_TOKEN_CI_SSH` is operator-seeded.

### Institutional learnings applied

- `2026-03-21-terraform-state-r2-migration.md`: R2 backend needs the `skip_*` flags and `use_lockfile = false`, and gives no state lock. The workflow's own concurrency group (`ci-ssh-key-state`) is the only serialisation.
- `best-practices/2026-06-18-live-credential-rotation-and-argv-to-env-redeploy.md`: no `ignore_changes = [value]` on `doppler_secret`; the census pins its absence.
- `security-issues/2026-09-25-doppler-token-rotation-with-a-secret-consumer-and-revoke-first-removes-the-blanket-ack.md`: `name` is ForceNew on Doppler resources; keep names fixed and the resources under `prevent_destroy`.
- `2026-03-21-cloudflare-tunnel-server-provisioning.md`: create-time-only attributes. `cloudflare_zero_trust_access_service_token` keeps `create_before_destroy` as in `tunnel.tf`.
- `2026-07-17-workflow-env-gate-references-unprovisioned-environment-auto-approves.md`: `web-platform-infra-apply` is Terraform-managed, and the suite pins the exact environment name.
- `2026-11-25-i-fixed-the-gate-instead-of-the-workflow-and-shipped-an-empty-token.md`: every job naming an environment secret declares that environment (census G1b).
- `2026-09-19-a-sibling-merge-took-the-apply-workflow-over-githubs-byte-limit-and-nothing-in-repo-said-so.md`: `apply-web-platform-infra.yml` is near GitHub's size limit; the M1 edit there is one path-exclusion line, and the byte size is measured before and after.
- `security-issues/2026-09-24-a-second-apply-workflow-could-perform-the-rotation-without-its-gate.md`: after M1, two roots can mint `tls_private_key.ci_ssh`. The `KEY_ROOTS` declaration row makes any third root a guarded site.
- `2026-12-04-a-precondition-that-lives-in-a-comment-does-not-gate-a-dispatch.md`: the allowlist, the bucket refusal and the gate lines are code steps, not comments.
- `workflow-patterns/2026-07-19-real-cutover-routes-to-workflow-dispatch-and-failclosed-gate-must-self-report.md`: dispatching queues the step behind the environment reviewer, and the workflow prints its gate evidence before it aborts.
- `2026-05-20-l3-network-fix-vs-l7-credential-fix-on-ssh-provisioner-chain.md` and `security-issues/2026-07-28-vscode-folderopen-task-rce-and-fleet-wide-key-rotation.md` (M2/M4): verify reach and credential separately, and inventory every holder of the old key before M4.
- `2026-09-14-read-a-never-completed-rotation-script-before-firing-it.md` (M4): rehearse the delete steps end to end with stubs.
- No learning covers `git-data-root-key` or the jump-holder gate directly. The first apply's plan output is graded by the allowlist step, not trusted from precedent.

### Architecture records

- ADR-241 (credential tiers; D7 privileged root pattern; G1b names `DEPLOY_SSH_PRIVATE_KEY` and `CI_SSH_ACCESS_TOKEN_*` as Tier A, tracked under #9294).
- ADR-320 (Terraform-minted secrets must not land in Tier-A-readable state; `tls_private_key.ci_ssh` is the known instance, owned by #10582; accepted when it leaves).
- ADR-327 (bastion; the "CI dial change" amendment of 2026-12-10; "The CI key reaches the jump account"; gate rule for `tls_private_key.ci_ssh`).
- ADR-220 (git-data key custody precedent).

### Community overlap

No community skill or agent covers this (functional-discovery, 2026-12-10, carried forward; the feature is repo-specific infrastructure).

## Stack Skills

- soleur:typescript-node (repo signature match: `tsconfig.json`; applies only to the one-line `plugins/soleur/test/terraform-target-parity.test.ts` list edit)
- soleur:nextjs-react (detector: `stack=nextjs`, `app_dirs=apps/web-platform`; no app source is touched, so no guidance applies)

## Hypotheses

The network-outage checklist fired on the token "SSH". This plan diagnoses no outage, and M1 opens no SSH connection. Each layer is answered for the merge that does open one:

- **L3 firewall allow-list:** not applicable. CI reaches the hosts through the CF Tunnel (`ssh.<app_domain_base>` behind Cloudflare Access), not through a Hetzner firewall rule, so no CI egress IP is allow-listed. M2's `terraform_data` provisioner to web-2 reuses the main root's existing tunnel path to web-1. M2's plan re-verifies the path with the read-only `jump-dial-probe.yml` dispatch before the key roll.
- **L3 DNS/routing:** M2 verifies that `ssh.<app_domain_base>` resolves to Cloudflare, through the existing `scripts/check-cloudflare-token-drift.sh` probe of `ssh.${APP_DOMAIN_BASE}`.
- **L7 TLS/proxy:** the Access application in front of `ssh.` is unchanged until M2 adds the second token id to its policy. M3's first push apply is the end-to-end proof.
- **L7 service (sshd/authorized_keys):** M2 adds the new key without removing the old one, so a failed roll leaves the old key working.

## Implementation Phases

### Phase M1 — new root and gated apply workflow (this branch)

**M1.1 Guard contract first (tests before code, `cq-write-failing-tests-before`).** Write `apps/web-platform/infra/ci-ssh-key-root.test.sh`, copying the harness skeleton of `apps/web-platform/infra/git-data-root-key.test.sh` (its declared/mutants floor, its `ASSERT_FLOOR_BASE`-style literal floor and helpers) so `scripts/guard-vacuity-floor.test.sh` accepts the promotion. Then extend `tests/scripts/test-jump-holder-gate.sh` (`KEY_ROOTS`, drift row, declaration row, name pin, and the matching `MIN_CASES` bump, which is an exact-count check). Run both and record that they go red against the empty tree.

**M1.2 The root** (`apps/web-platform/infra/ci-ssh-key-root/`), eight addresses:

- `main.tf`: `terraform { required_version = ">= 1.7" }`; partial `backend "s3"` with key `web-platform/ci-ssh-key-root/terraform.tfstate`, the `skip_*` flags, `use_lockfile = false`, no bucket literal, and the endpoint as a literal line inside the block copied from `git-data-root-key/main.tf`: `endpoints = { s3 = "https://<soleur-account-id>.r2.cloudflarestorage.com" }`, the Soleur host, since the privileged bucket is `cloudflare_r2_bucket.terraform_state_privileged_soleur` after #13199 P3 (#14068; S1 amended 2026-12-14). Comments inside the backend block are `#` lines only, and the endpoint never comes in through `-backend-config`; `ci-ssh-key-root.test.sh` `ROOT.endpoint` pins the host equal to `git-data-root-key`'s. Providers: `doppler ~> 1.21`, `tls ~> 4.0`, `cloudflare ~> 4.0`, each locked to the main root's exact version (1.21.2, 4.3.0, 4.52.7). `provider "doppler" { doppler_token = var.doppler_token_tf }` and `provider "cloudflare" { api_token = var.cf_api_token }`. No github or hcloud provider.
- `key.tf`:
  - `tls_private_key.ci_ssh` (ED25519, `prevent_destroy`). No postcondition in M1: the comparison against the committed `ci-ssh-key.pub` lands unconditional in M2, together with the file (CTO E7).
  - `doppler_secret.deploy_ssh_private_key` writes `DEPLOY_SSH_PRIVATE_KEY` into `doppler_project.ci_ssh` / config `prd` (masked, `prevent_destroy`, no `ignore_changes`).
- `access.tf`:
  - **Doppler project:** `doppler_project.ci_ssh` (`soleur-ci-ssh`) and `doppler_environment.ci_ssh_prd` (slug `prd`), both with `prevent_destroy`.
  - **Access token:** `cloudflare_zero_trust_access_service_token.ci_ssh` takes a NEW name, distinct from the main root's `github-actions-ci-ssh`. It uses `create_before_destroy` and `prevent_destroy` on the account the main root uses, with `duration = "8760h"` set at creation and no `min_days_for_renewal` (CTO R1). Whether a `duration` change forces replacement in 4.52.7 is `unverified` (`terraform providers schema -json` carries no ForceNew field; CTO V3, 2026-12-13): M3 settles it before `remint`, from the v4.52.7 schema source or a recorded plan; until then `prevent_destroy` makes a replacing change fail closed at plan. M3 removes `prevent_destroy` from the token in the same diff that adds `remint`. The account-wide `cloudflare_notification_policy.service_token_expiry` (`tunnel.tf`) alerts 7 days before any service token expires.
  - **Access policy (CTO E1):** `cloudflare_zero_trust_access_policy.ci_ssh_service_token` on the existing `cloudflare_zero_trust_access_application.ssh` (which stays in the main root). The application id is a committed literal, and a precondition compares it with the live application read by `data.cloudflare_zero_trust_access_application.ssh` at plan time (CTO V1; the main root's application carries `prevent_destroy`); before M1 is marked ready the agent confirms its value with a read-only Cloudflare read and records the command. `decision = "non_identity"`, `precedence = 2` (the main root's policy holds 1, `tunnel.tf`; a clash is not seen at plan time: it fails the first APPLY's policy create, after the token and Doppler objects exist; before the first dispatch the AC14 read lists the app's policies and shows precedence 2 free), `include { service_token = [cloudflare_zero_trust_access_service_token.ci_ssh.id] }`. From the first apply both tokens are admitted, each by its own policy, so M2 carries no token-id list and `remint` (M3) updates this policy in the same apply as the new token.
  - **Token secrets:** `doppler_secret.ci_ssh_access_token_id` takes `value = cloudflare_zero_trust_access_service_token.ci_ssh.client_id` (the bridge sends this as the Access client id; `.id` is the UUID the policy includes, and wiring `.id` here would break every caller at M3). `doppler_secret.ci_ssh_access_token_secret` takes `.client_secret`.
  - **Excluded:** no `output`, no `doppler_service_token`, no `github_*`.
- `variables.tf`: sensitive `doppler_token_tf` (from the loader's `doppler-token-tf` opt-in) and `cf_api_token` (from `prd_terraform` `CF_API_TOKEN`), `cf_account_id` (from `prd_terraform` `CF_ACCOUNT_ID`, not sensitive), and `cf_zone_id` (from `prd_terraform` `CF_ZONE_ID`, not sensitive, no default, with the same 32-hex and old-zone-deny validations as `apps/web-platform/infra/variables.tf`; the ssh application and the existing policy are zone-scoped, so the new policy is too: decision Z1). No defaults (`hr-tf-variable-no-operator-mint-default`).
- `.terraform.lock.hcl`: generated with `terraform providers lock` for linux_amd64, matching the parent lock's versions.

**M1.3 The workflow** `.github/workflows/apply-ci-ssh-key-root.yml`:

- **Trigger and job setup:** `workflow_dispatch` with input `confirm` that must equal `APPLY-CI-SSH-KEY-ROOT`, checked in the first step. The single job `apply` runs in `environment: web-platform-infra-apply` under `concurrency: { group: ci-ssh-key-state, cancel-in-progress: false }`. Workflow-level `env: CI_SSH_KEY_DIR: apps/web-platform/infra/ci-ssh-key-root`. Actions are SHA-pinned, and Terraform is pinned to 1.10.5. Every step that runs `terraform` (init, plan, gate, apply, publish) carries its own `working-directory: ${{ env.CI_SSH_KEY_DIR }}`; there is no `defaults.run.working-directory` and no `terraform -chdir` (the parity redaction sweep's `tfSteps()` reads only the step's own key) and no `JUMP_GATE_CHDIR`.
- **Credentials:**
  - **Loader:** step `id: creds`, `uses: ./.github/actions/infra-credentials` with `doppler-token-infra-privileged`, `doppler-token-legacy`, `git-data-root-state-migrated: ${{ vars.GIT_DATA_ROOT_STATE_MIGRATED }}` and `doppler-token-tf: true`. `DOPPLER_TOKEN_TF` lives in the Tier-B `soleur-infra-privileged` project, never in `prd_terraform`.
  - **Backend pair:** the loader aliases its Tier-B `TF_STATE_*` pair (scoped to the legacy bucket) onto `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`, which the S3 backend reads by default. A step copied from the pattern's "Extract R2 backend credentials" overwrites both in `$GITHUB_ENV` from `GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID` / `_SECRET_ACCESS_KEY` only (heredoc form, no fallback, never through `-backend-config`, which would store them in `.terraform/` and the saved plan). The census gains a G1i-rk analogue row pinning this precedence for the new workflow.
  - **Environment refusal:** before init, the step sources `tests/scripts/lib/apply-refusals.sh` and refuses `TF_CLI_ARGS*`, `TF_DATA_DIR`, `TF_WORKSPACE`, `TF_CLI_CONFIG_FILE` and `TERRAFORM_CONFIG` (the loader exports any Doppler `TF_*` key under its own name).
  - **Bucket refusal:** a step refuses unless `steps.creds.outputs.git-data-root-state-bucket` equals `soleur-terraform-state-privileged`; after init, a second check reads `.backend.config.bucket` from `.terraform/terraform.tfstate` and refuses unless it is the same bucket.
  - **Init:** `-backend-config="bucket=${{ steps.creds.outputs.git-data-root-state-bucket }}" -lockfile=readonly -input=false`.
- **Variables:** exactly `TF_VAR_cf_api_token`, `TF_VAR_cf_account_id` and `TF_VAR_cf_zone_id` are read from `prd_terraform` by explicit `doppler secrets get … --plain` calls (with the repo-level read token the pattern uses), each value `::add-mask::`ed before it is written to `$GITHUB_ENV`. There is no `doppler run` and no bulk `--name-transformer tf-var`, so the old `DEPLOY_SSH_PRIVATE_KEY` and the rest of `prd_terraform` never enter Terraform's environment.
- **Plan and refusal:** `terraform plan -input=false -out "$RUNNER_TEMP/tfplan"`. An allowlist refusal step (no `if:`, no `continue-on-error`) reads `terraform show -json` and judges each `resource_changes[]` element separately:
  - **Accepted:** a `no-op`, or a `create` of one of the eight declared addresses. A re-run after a partial apply (some no-ops plus the remaining creates) passes, as the pattern's additive check does.
  - **Refused:** any update, delete, replace, forget, an element whose address is not declared (this covers any `data.*` or `read` element), a `no-op` with `change.importing` set, and a `previous_address` outside the declared set.
  - **Outputs:** the step writes `changes=<n>` to `$GITHUB_OUTPUT`.
- **Rotation gate:** the gate step exports `TUNNEL_ID` (from `prd_terraform` `CF_TUNNEL_ID`) and `TUNNEL_ACCOUNT_ID`, read exactly as `scripts/jump-flip-preflight.sh` reads them, each masked; the library reads `CF_API_TOKEN` itself and fails closed (`live-unreadable`) on any failed read. Then, on separate lines (the sweep's `BLOCK_A` fullmatch rejects a `source …;` prefix):
  - `source "${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh"`
  - `ci_key_rotation_gate "$RUNNER_TEMP/tfplan" || exit 1`

  The library's own cause and remedy lines are the only verdict text; the workflow adds no per-verdict notice.
- **Apply:** the apply step sources the library again on its own line and ends with exactly three code lines: `bash "${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh" connector-guard-plan "$RUNNER_TEMP/tfplan" || exit 1`, then `ci_key_rotation_bound "$RUNNER_TEMP/tfplan" || exit 1`, then `terraform apply -input=false "$RUNNER_TEMP/tfplan"`. The connector-guard line passes trivially here (no bastion or connector in this root); it is present because the sweep's F8 plan guard `PGUARD_EXACT` requires it before every site's bound. `bastion-host-replace-gate.sh` is invoked with `bash`, never sourced.
- **Handoff to M2:** a publish step (`set -euo pipefail`) pipes `terraform show -json` straight into `jq` and prints exactly two lines to the log and `$GITHUB_STEP_SUMMARY`:
  - `SOLEUR_CI_SSH_KEY_ROOT_PUBKEY=<openssh public key>`
  - `SOLEUR_CI_SSH_KEY_ROOT_APPLY result=<applied|noop> fingerprint=<public_key_fingerprint_sha256>`, where `result` derives from the allowlist's `changes` output.
- **Cleanup and alerting:**
  - **Shred:** an `if: always()` shred step removes `$RUNNER_TEMP/tfplan` (it embeds `TF_VAR_doppler_token_tf`) and `$RUNNER_TEMP/jump-gate-bind/`. `always()` is allowed on this step only.
  - **Email:** an ops-email job with `if: always() && needs.apply.result != 'success'`, exactly as the pattern (so a failure, a cancel and a rejected approval all mail). Its body says "not successful (failed, cancelled or rejected); a partial apply is possible; read the refusal verdict, then re-dispatch".
- **No legacy account id** appears in the workflow or the suite (so the shrink census stays clean). `bucket-post` carries the committed Soleur-account `want_endpoint` literal (pinned equal to `main.tf` by `WF.endpoint-pin`), and the suite reads `main.tf` at run time (using an all-zero synthetic host for mutants).
- **Recovery after a partial apply:** a cancel or timeout mid-apply can leave objects created but not in state (R2 has no lock), possibly several at once (project, environment, secrets, token and the policy admitting it). The runbook section for this workflow (in `infra-credential-tiers-8209.md`) splits on whether any run has succeeded. Before the first success, recovery is one reset under one typed go: delete the project, every token with this root's name and this root's policy, then re-dispatch (refresh drops the gone objects; no import). After a success, an `already exists` means lost state: stop, delete nothing, escalate. It also covers a precedence clash, the Doppler plan limit, taint and in-place drift. Imports stay refused.

**M1.4 Registries** (CTO F6), derived at work time from `git grep -ln git-data-root-key` so none is missed:

- `apply-web-platform-infra.yml`: add the push-path exclusion `!apps/web-platform/infra/ci-ssh-key-root/**`.
- `infra-validation.yml`: add the PR paths entry and an `init -backend=false -lockfile=readonly` plus `validate` step with `TF_DATA_DIR: ${{ runner.temp }}/…`, as the git-data step there does.
- Workflow lists: `scripts/lint-orphan-consumed-workflows.txt` and its byte mirror in `scripts/lib/test-relevance-paths.sh`.
- Census (`tests/scripts/test-infra-privileged-tier-census.sh`): a `DTF_OPTIN_EXPECTED` entry for `apply-ci-ssh-key-root.yml::apply`, `G8I_ALLOWED_PRE_RUNS`, the G1i-rk analogue row, `CENSUS_ROWS` bumped to match, and `apps/web-platform/infra/ci-ssh-key-root` in the Python `GUARD4_ROOTS` list only. The shell `materialize_base_dir` loop is left alone on purpose: main has no such root, and mirroring it there would set `BASEDIR=""` and turn Guard 4 row 3 red until M1 merges.
- Negated-path pins: `apps/web-platform/test/infra/ghcr-blocked-alert.test.sh` and `apps/web-platform/test/infra/web-nic-guard-unpinned-url-alert.test.sh` each gain `-e '      - "!apps/web-platform/infra/ci-ssh-key-root/**"'`.
- Vacuity ledger: `scripts/guard-vacuity-floor.test.sh` adds `apps/web-platform/infra/ci-ssh-key-root\.test\.sh` to `PROMOTED_FILES`.
- Pipe guard: `.claude/hooks/grep-q-pipe-guard.test.sh` adds `PJ_TRIPLES` rows for each tool the new suite stubs, mirroring the git-data rows.
- Parity (two list edits in `plugins/soleur/test/terraform-target-parity.test.ts`): append `apply-ci-ssh-key-root.yml` to `filesSeen`, and add the root to the clean-roots loop. Both pass only with the per-step `working-directory` above.
- Shard and durations: a row in `apps/web-platform/infra/suite-shard-legs.tsv` and a matching `…ci-ssh-key-root.test.sh<TAB><ms><TAB>estimate` row in `apps/web-platform/infra/suite-durations.tsv` (the registration test requires the same label set in both).
- Ownership: a `.github/CODEOWNERS` line for the new workflow.

**M1.5 Docs and architecture (touched last, because they overlap #14048):**

- AGENTS rule body: amend `hr-every-new-terraform-root-must-include-an` in `AGENTS.rules.md`; the id is unchanged. The text names buckets, never an endpoint host, and says the host is governed by `r2-legacy-endpoint-shrink.test.ts` (until #13199 P4 a new legacy-host root needs a CTO ruling cited there).
- Endpoint ratchet: no change to the shrink test (S1 amended 2026-12-14: the root is born on the Soleur host). Superseded text, kept for the record: add `apps/web-platform/infra/ci-ssh-key-root/main.tf` in sorted position (before `git-data-root-key/main.tf`) to both `P1_BASELINE.roots` and `LIVE.roots`, each with a `//` citation line directly above it; raise `CAPS.roots` 10 → 11 with the trailing comment `// roots 10 -> 11: ci-ssh-key-root, CTO ruling 2026-12-13 (…)` keeping the keyward history; add "eleven since 2026-12-13" to the PROPERTY paragraph. The citation points at the ADR-327 addendum, where the ruling is recorded durably: "same privileged bucket as git-data-root-key; moves with that root's #13199 cutover".
- ADR-327 addendum (2026-12-13): the custody move, the M1–M4 order, J-d gated on M4 (CTO E5), and the F3 residual (Tier-A `cf_api_token` can still create Access service tokens; tracked on #9294).
- ADR-320: a progress line; status unchanged.
- C4: `model.c4` and `views.c4` gain the narrow Doppler project and the apply workflow's edges. Validate with the C4 tests named in AC10.
- Runbook `infra-credential-tiers-8209.md`: the `GIT_DATA_ROOT_STATE_*` pair now guards two roots (rotating it touches both), and the orphan-recovery section.

**M1.6 Verify:** run `bash apps/web-platform/infra/ci-ssh-key-root.test.sh`, `bash tests/scripts/test-jump-holder-gate.sh`, `bash tests/scripts/test-infra-privileged-tier-census.sh`, `bash .github/scripts/test/test-infra-suite-registration.sh`, `terraform -chdir=apps/web-platform/infra/ci-ssh-key-root init -backend=false -lockfile=readonly && terraform -chdir=apps/web-platform/infra/ci-ssh-key-root validate` with Terraform 1.10.5 (the pinned version, not whatever is installed), `terraform fmt -check -recursive`, `actionlint` on the new workflow, the byte size of `apply-web-platform-infra.yml`, and `scripts/test-all.sh` for the touched areas. Then rebase onto main after #14048 merges; on conflict in `MIN_CASES`, `CENSUS_ROWS`, the AGENTS byte budget, ADR-327 or `model.c4`, re-add both PRs' additions rather than taking one side, and re-run.

### Phase M2 — accept the new key beside the old, and prove it (own PR, after M1's first apply)

1. **Inputs from M1's first apply:** commit `apps/web-platform/infra/ci-ssh-key.pub` from the newest successful dispatch's `SOLEUR_CI_SSH_KEY_ROOT_PUBKEY=` line (cite the run URL). The step script is echoed into the log, so a bare grep can return the source text: fetch `gh api repos/{owner}/{repo}/actions/jobs/<apply job id>/logs`, strip CR and BOM, extract with `sed -n -E 's/^[0-9T:.-]+Z SOLEUR_CI_SSH_KEY_ROOT_PUBKEY=(ssh-ed25519 [A-Za-z0-9+\/]+=*)$/\1/p'` (exactly one line), and write it with `printf '%s\n'`. Before M2 merges the agent checks, independently, that `ssh-keygen -l -E sha256 -f apps/web-platform/infra/ci-ssh-key.pub | awk '{print $2}'` equals the `fingerprint=` field of the anchored `^…Z SOLEUR_CI_SSH_KEY_ROOT_APPLY result=(applied|noop) fingerprint=` line. M2 does not split (CTO R3).
2. **New-root checks land with the file (CTO E7):**
   - `tls_private_key.ci_ssh` gains an unconditional `lifecycle.postcondition`: `trimspace(file("${path.module}/../ci-ssh-key.pub")) == trimspace(self.public_key_openssh)`, with no `fileexists` and no reliance on evaluation order (CTO E8).
   - The allowlist gains the anchored re-mint refusal: with the file present, the default job admits only an all-no-op plan. A create of `tls_private_key.ci_ssh`, `doppler_project.ci_ssh` or `doppler_environment.ci_ssh_prd` is `verdict=ci_ssh_key_root_remint_refused` (state lost or key deleted; rotation is a reviewed PR plus the breach-triage path; mirrors `apply-git-data-root-key.yml` `remint_refused`). A create or update of `doppler_secret.deploy_ssh_private_key` with the key `no-op` is `verdict=ci_ssh_key_root_secret_missing` (until M3: the restore job lands in M3 and nothing reads the secret yet). A create of the token, its policy or its two secrets is `verdict=ci_ssh_key_root_use_remint_arm` (until M3: the remint job lands in M3 and nothing reads the token yet).
   - The suite gains a row: if `ci-ssh-key.pub` exists, the workflow's refusal must contain the anchored branch. The Guard 3 rows for the anchored refusal and the Guard 4 postcondition matrix move here from M1.
   - After merge, one no-change dispatch of the root (typed go) runs the postcondition and proves committed == state.
3. **Key roll (CTO E2), through `apply-deploy-pipeline-fix.yml`:**
   - `terraform_data.root_authorized_keys` becomes `for_each` over web-1 and web-2 with a `moved {}` block for the existing instance; the gate matches the address with any index, so both stay in the key set.
   - The connection takes the explicit-key form (`private_key = var.ci_ssh_private_key`, `agent = var.ci_ssh_private_key == null`) through the bridge's Terraform-mode forward. No operator-local apply remains; the operator-local recipe in `ci-ssh-key.tf`'s header becomes a pointer to this path.
   - The script takes two committed lists, keys to accept and keys to retire. It appends a missing accepted key and deletes retired lines with an exact-line `grep -vxF` into a temp file moved into place atomically. A precondition refuses overlapping lists, or a retire list containing the committed `ci-ssh-key.pub`. `triggers_replace` is the sha256 of both lists. In M2 the accept list is old + new and the retire list is empty.
   - Both instances join `apply-deploy-pipeline-fix.yml`'s `-target` list, and `apps/web-platform/infra/ci-ssh-key.pub` and `ci-ssh-key.tf` join its push paths, so M2's merge triggers the roll (named in M2's merge go).
   - Cloud-init renders both keys for fresh web hosts. The bastion is untouched.
4. **Window guard (CTO E5):** a suite row (custody suite, also run by `bastion.test.sh`): when the committed jump holder is `bastion`, the accept list must hold exactly one key, the retire list must be empty, and `jump_authorized_key`'s source must equal that key. A J-d PR is therefore red from M2 until M4 lands.
5. **Pre-cutover proof (CTO R2, E4):**
   - The bridge gains an optional `ci-ssh-doppler-token` input that no existing caller passes; when set, it reads the three secrets from `soleur-ci-ssh`/`prd`.
   - `jump-dial-probe.yml` gains `arm=new-credential` and an `environment` choice of `infra-privileged`, `web-platform-infra-apply` and `workspaces-luks-cutover`. The arm proves every hop: the Access gate with the new token, a root login running `true` on web-1, a root login on web-2 via `ProxyJump jump`, and git-data's banner and pinned host key through the jump. One marker line per target; PASS needs all three.
   - A green run in each of the three environments, after M2's roll has applied, is a precondition for M3's merge. One typed go may name all three dispatches; the `web-platform-infra-apply` and `workspaces-luks-cutover` runs each also need their environment reviewer.
6. **Read token (hold 2):** an `operator-bootstrap` script, run by the operator with their own Doppler login, mints a read-only Doppler service token on `soleur-ci-ssh` config `prd` (expiry matching the existing environment Doppler tokens, read from their metadata first) and pipes it straight into `gh secret set DOPPLER_TOKEN_CI_SSH --env <env>` for each of the three environments, never printing it.
7. **Rollback:** revert the merge. Extra keys already in `authorized_keys` stay until M4; before M3 nobody holds a matching private half.

### Phase M3 — hard cutover (own PR, after the three green probes)

1. **Bridge switch:** every bridge caller passes `ci-ssh-doppler-token`, and the bridge's `prd_terraform` reads of the three secrets are removed. There is no fallback, and a failed read names the project and config (P5). The bridge's own input is the read path; the loader gains a narrow `soleur-ci-ssh` arm (and census `G7_PROJECTS` lists it) only if a non-bridge step needs the secrets, which the M3 plan measures.
2. **Drift checks re-pointed (CPO C3):** the bridge's `check-cloudflare-token-drift.sh --only CI_SSH_ACCESS_TOKEN` gate (both sites) and the CI_SSH scan in `scheduled-terraform-drift.yml` read `soleur-ci-ssh`/`prd`; the script gains a per-key project (it reads every key with one `-p "$PROJECT"` today) and a `CRED_FOR` entry. The drift remedy text names `apply-ci-ssh-key-root.yml -f confirm=REMINT-CI-SSH-ACCESS-TOKEN`.
3. **Job routing:** `apply-ci-ssh-key-root.yml` gains job-level `if:` on `inputs.confirm` so each confirm value runs exactly one job and never fails another. Guard 1's environment pin becomes per job; census `DTF_OPTIN_EXPECTED` and `G8I_ALLOWED_PRE_RUNS` gain the new jobs; AC2's `prevent_destroy` clause excludes the token.
4. **Re-mint path (CTO R1, E1):** job `remint`, `confirm=REMINT-CI-SSH-ACCESS-TOKEN`, `environment: infra-privileged`, concurrency `ci-ssh-key-state` (a default-job run waiting for approval queues it; the runbook says to cancel that run first).
   - **Plan:** `-replace` of the token plus `-target` on the token, its policy and its two secrets.
   - **Admits only:** the token as `["create"]`, `["create","delete"]` or `["delete","create"]`; the policy as `["update"]`; the two secrets as `["update"]` or `["create"]`; no-ops. With `create_before_destroy`, one apply creates the new token, points the policy at it, updates the secrets, then destroys the old token.
   - **Refuses:** every key-set address, the project, the environment, a lone delete, forget and undeclared addresses. It still calls the gate and bound.
   - `prevent_destroy` is removed from the token in the same diff.
5. **Restore path (CTO E6):** job `restore`, `confirm=RESTORE-CI-SSH-KEY-SECRET`, `environment: web-platform-infra-apply`. Admits only `["create"]` or `["update"]` on `doppler_secret.deploy_ssh_private_key` with `tls_private_key.ci_ssh` exactly `no-op`; the value stays `tls_private_key.ci_ssh.private_key_openssh`. The gate still runs, so a restore after J-d needs a drain (documented). The M2 verdict texts are updated to name the two new dispatches.
6. **Writers retired:** (a) the push-apply sync step, (b) the `ci_ssh_token_replace` sync, and (c) `sync-ci-ssh-access-token.sh`. Writer (d) stays until M4, so M3 changes no key-set address (CTO R4); a Guard 2 row asserts M3's main-root plan has no key-set change.
7. **Environments (second-pass (v)):** `workspaces-luks-cutover.yml` `preflight` declares `infra-privileged`, and the cutover expression resolves to `workspaces-luks-cutover` or `infra-privileged`, never `''`. `workspaces-luks-verify.yml` declares `infra-privileged`. `jump-dial-probe.yml` keeps M2's environment input, defaulting to `infra-privileged`, never `''`. The pins in `workspaces-luks-cutover-workflow.test.sh` are rewritten.
8. **R11 and boot inputs:** R11 is re-pointed to the hash of `ci-ssh-key.pub` (A4). `jump_authorized_key` and the web cloud-init carry only the new key; the ADR-327 re-read applies (A7). The bastion is NOT rebuilt here (CTO R4). The `via-web-2` rehearsal arm is not dispatched between M3 and the bastion rebuild (it logs in to the bastion with the CI key and is an expected red there, CTO E4).
9. **Post-merge (CPO C6):** right after merge, the agent dispatches `workspaces-luks-verify.yml` and `jump-dial-probe.yml` on main (typed go). Keep the merge away from the 04:41 UTC cron window, and watch the first scheduled run.
10. **Rollback:** revert the merge. The old key and old token are still live, and no gate fires.

### Phase M4 — cleanup and bastion rebuild (own PR)

1. **Evidence (CTO D1):** all on main after M3: one green `jump-dial-probe.yml arm=new-credential` run in each of `infra-privileged`, `web-platform-infra-apply` and `workspaces-luks-cutover` on the post-M3 bridge (M2's pre-cutover runs do not count); one green main push apply that went through the Terraform-mode bridge (M3's own merge apply qualifies); one green scheduled `workspaces-luks-verify.yml` run started after M3's merge. Before the deletion acts the agent reads the secret names of all three environments and confirms `DOPPLER_TOKEN_CI_SSH` in each. No destructive mode (`git-data-cutover.yml` cutover or wipe, the real arm of `workspaces-luks-cutover.yml`, any mutating reviewer-gated mode) is ever dispatched to produce evidence, and the natural first runs of `vector_redeliver` and `apply-deploy-pipeline-fix.yml` are not required. This is what "after each caller's first green run" means for this rotation: covered per environment and per bridge mode.
2. **Bastion rebuild:** rebuild the bastion with only the new key, before J-d (typed go).
3. **Retire the old key:** the `root_authorized_keys` accept list becomes the new key only and the retire list the old key; M4's merge triggers `apply-deploy-pipeline-fix.yml`, which removes the old line on web-1 and web-2 through the new key.
4. **Delete:**
   - the three keys from `prd_terraform`;
   - writer (d) through `removed { destroy = false }`, then the main root's `tls_private_key.ci_ssh`, its old Access token and its old `ci_ssh_service_token` policy;
   - the push-apply `-target` lines for those addresses (`apply-web-platform-infra.yml`, near GitHub's size limit: measure before and after) and their parity-test pins;
   - Guard 2 row 5's floor drops from ≥ 2 declaring roots to ≥ 1.

   Before deleting the `prd_terraform` copies, `scheduled-terraform-drift.yml` must give a `clean` verdict against the new project (CPO C7); bastion `user_data` drift from M3's `jump_authorized_key` change is expected until the rebuild and is excluded from that scope by name.
5. **Records:** ADR-320 moves to accepted, and ADR-241 G1b is closed for these three names. J-d's plan carries `Gate: pr-merged <M4>`.
6. **Rollback:** none once the old credentials are gone. That is why the evidence and the in-flight gates come first.

## Files to Create

- `apps/web-platform/infra/ci-ssh-key-root/main.tf`
- `apps/web-platform/infra/ci-ssh-key-root/key.tf`
- `apps/web-platform/infra/ci-ssh-key-root/access.tf`
- `apps/web-platform/infra/ci-ssh-key-root/variables.tf`
- `apps/web-platform/infra/ci-ssh-key-root/.terraform.lock.hcl`
- `apps/web-platform/infra/ci-ssh-key-root.test.sh` (fixture plan JSON inline and hand-written, as the git-data suite does)
- `.github/workflows/apply-ci-ssh-key-root.yml`

## Files to Edit

- `tests/scripts/test-jump-holder-gate.sh` (`KEY_ROOTS`, drift row, declaration row, name pin, `MIN_CASES`; overlaps #14048, edited last)
- `.github/workflows/apply-web-platform-infra.yml` (one push-path exclusion line)
- `.github/workflows/infra-validation.yml` (paths entry, validate step with `TF_DATA_DIR`)
- `scripts/lint-orphan-consumed-workflows.txt`
- `scripts/lib/test-relevance-paths.sh` (byte mirror of the orphan list)
- `tests/scripts/test-infra-privileged-tier-census.sh` (`DTF_OPTIN_EXPECTED`, `G8I_ALLOWED_PRE_RUNS`, G1i-rk analogue, `CENSUS_ROWS`, Python `GUARD4_ROOTS`; overlaps #14048's G7f count, edited last)
- `apps/web-platform/test/infra/ghcr-blocked-alert.test.sh` (negated-path allowlist)
- `apps/web-platform/test/infra/web-nic-guard-unpinned-url-alert.test.sh` (negated-path allowlist)
- `scripts/guard-vacuity-floor.test.sh` (`PROMOTED_FILES`)
- `.claude/hooks/grep-q-pipe-guard.test.sh` (`PJ_TRIPLES`)
- `plugins/soleur/test/terraform-target-parity.test.ts` (`filesSeen`, clean-roots loop)
- `apps/web-platform/infra/suite-shard-legs.tsv` (shard row)
- `apps/web-platform/infra/suite-durations.tsv` (durations row)
- `.github/CODEOWNERS` (new workflow line)
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (the pair now guards two roots; orphan recovery)
- `AGENTS.rules.md` (body of `hr-every-new-terraform-root-must-include-an`)
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` (addendum; overlaps #14048, edited last)
- `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md` (progress line)
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4` (overlap #14048, edited last)

## Open Code-Review Overlap

Four open code-review issues touch planned files (queried 2026-12-13, 105 open). All are acknowledged, none folded in:

- #8735 (infra-validation notify-main-failure misses cancelled jobs): acknowledge. M1 adds one paths entry and one validate step; the notify job is a separate concern.
- #7942 (two `*.mutation.sh` batteries run in no gate): acknowledge. M1 adds no `*.mutation.sh`; its mutation rows live in the registered `ci-ssh-key-root.test.sh`.
- #13854 (pin every graded apply line for host-creating jobs in other workflows): acknowledge. M1 only registers the new root in the parity test; the new workflow creates no host.
- #3321 (CODEOWNERS for the learnings subtree): acknowledge. M1 adds one workflow line, unrelated to that subtree.

## Infrastructure (IaC)

### Terraform changes

- **New root:** `apps/web-platform/infra/ci-ssh-key-root/`.
- **Providers:** `doppler/doppler ~> 1.21` (locked 1.21.2), `hashicorp/tls ~> 4.0` (locked 4.3.0), `cloudflare/cloudflare ~> 4.0` (locked 4.52.7, the main root's exact lock).
- **Sensitive variables:**
  - `TF_VAR_doppler_token_tf`: loader `doppler-token-tf`, opt-in.
  - `TF_VAR_cf_api_token`: `prd_terraform` `CF_API_TOKEN`, by an explicit masked `doppler secrets get` read (no `doppler run`).
  - `TF_VAR_cf_account_id`: `prd_terraform` `CF_ACCOUNT_ID`, same form, not sensitive.
  - `TF_VAR_cf_zone_id`: `prd_terraform` `CF_ZONE_ID`, same form, not sensitive (decision Z1).
- **Resources (eight):** `tls_private_key.ci_ssh`, `doppler_project.ci_ssh`, `doppler_environment.ci_ssh_prd`, `doppler_secret.deploy_ssh_private_key`, `doppler_secret.ci_ssh_access_token_id`, `doppler_secret.ci_ssh_access_token_secret`, `cloudflare_zero_trust_access_service_token.ci_ssh`, `cloudflare_zero_trust_access_policy.ci_ssh_service_token`.
- **Backend:** the R2 privileged bucket `soleur-terraform-state-privileged` (passed at init from the loader's output, checked before and after init), key `web-platform/ci-ssh-key-root/terraform.tfstate`, Soleur-account endpoint equal to `git-data-root-key`'s (CTO S1 amended 2026-12-14).

### Apply path

(a) A first apply with no state and no running host: create-only, through `apply-ci-ssh-key-root.yml` dispatched by the agent after the owner's typed go (hold 1). The environment reviewer approves the dispatch in GitHub. There is no downtime: nothing reads the new project until M3. Blast radius: one new Doppler project, one new Access service token and one new Access policy on the existing SSH application. From this apply the new token is admitted to the SSH application, but its secret lives only in the privileged state and the narrow project, which no caller reads until M3.

Before #14048 merges, `jump_holder` is still `web-1` on main, so a dispatch would pass the gate; the Operator Holds are the control in that span. After #14048 the gate refuses (`bastion-committed`) until #14049 lands and is applied.

### Host fan-out

M1 has no `terraform_data` SSH provisioner. M2 converts `terraform_data.root_authorized_keys` to `for_each` over web-1 and web-2 in `apply-deploy-pipeline-fix.yml` (CTO E2), classified there per `plan-host-fanout.md` (web-1 and web-2 are CI targets; the bastion only through a replace; git-data through the jump with its own key).

### Distinctness / drift safeguards

- **Isolation:** prd only; there is no dev CI key. The new root writes only to `soleur-ci-ssh`, never to `soleur/prd_terraform`, and the suite pins every `doppler_secret.project` to `doppler_project.ci_ssh.name`.
- **No silent drift:** no `ignore_changes` on any secret or key. `prevent_destroy` on every key holder.
- **State:** the state holds the private key and the token secret, so it lives only in the privileged bucket, which Tier-A backend keys cannot read (ADR-241 D7, ADR-320).

### Vendor-tier reality check

Doppler project creation is permitted for the `DOPPLER_TOKEN_TF` workplace token: the same token created `soleur-git-data-root`. The account holds at least three Access service tokens today (`ci_ssh`, `registry_push`, and the deploy token id list in `local.deploy_service_token_ids`); M1 adds one token and one policy. No per-account limit is asserted here (`unverified`: no docs read; Context7 quota exhausted).

## Observability

```yaml
liveness_signal:
  what: SOLEUR_CI_SSH_KEY_ROOT_APPLY result=<applied|noop> fingerprint=<public_key_fingerprint_sha256> printed by apply-ci-ssh-key-root.yml on every successful dispatch
  cadence: per dispatch (dispatch-only): the first create in the web-1 window, then M2's no-change proof dispatch. A key rotation is a reviewed PR that lifts `prevent_destroy` and the allowlist together (precedent: `git-data-root-key/main.tf`); a token re-mint is M3's `remint` job
  alert_target: ops email job on any non-success (mirrors apply-git-data-root-key.yml), plus the GitHub run status on the dispatch the agent watches with Monitor
  configured_in: .github/workflows/apply-ci-ssh-key-root.yml
error_reporting:
  destination: GitHub Actions run log with ::error:: annotations naming the refusal (environment, bucket, allowlist, rotation gate verdict and the library's remedy line, bound), and the ops email job
  fail_loud: true — every refusal step has no if:/continue-on-error and exits non-zero before apply
failure_modes:
  - mode: wrong state bucket (Tier-A) would land the private key in readable state
    detection: the bucket refusal compares the loader's bucket output and, after init, .backend.config.bucket in .terraform/terraform.tfstate to soleur-terraform-state-privileged; the environment refusal blocks TF_CLI_ARGS*/TF_DATA_DIR/TF_WORKSPACE overrides
    alert_route: run failure -> ops email
  - mode: plan updates/replaces/deletes a key holder (silent rotation)
    detection: allowlist refusal step (per element, create-only on declared addresses) aborts; prevent_destroy also fails the plan
    alert_route: run failure -> ops email
  - mode: dispatch while the bastion holds the jump (rotation mid-flip)
    detection: ci_key_rotation_gate verdict != clear -> ::error:: ABORT with verdict, cause and remedy lines
    alert_route: run failure -> ops email
  - mode: plan bytes changed between gate and apply
    detection: ci_key_rotation_bound unbound/changed ABORT
    alert_route: run failure -> ops email
  - mode: orphan object from a cancelled or timed-out apply (created, not in state)
    detection: the next Doppler project create fails "already exists"; a duplicate Access token (names possibly not unique) grants nothing because no policy includes it, and the runbook finds it by comparing against the ids in state
    alert_route: run failure or cancel -> ops email
logs:
  where: GitHub Actions run logs for apply-ci-ssh-key-root.yml (public key and fingerprint only; secrets masked and never printed)
  retention: GitHub Actions default log retention (90 days)
discoverability_test:
  command: grep -o 'SOLEUR_CI_SSH_KEY_ROOT_APPLY' .github/workflows/apply-ci-ssh-key-root.yml
  expected_output: "SOLEUR_CI_SSH_KEY_ROOT_APPLY"
```

## Task Design

```yaml
tasks:
  - task: apply-ci-ssh-key-root (apply the ci-ssh privileged root)
    trigger: workflow_dispatch only, confirm input APPLY-CI-SSH-KEY-ROOT, plus the web-platform-infra-apply environment reviewer approval
    services: reads soleur/prd_terraform (CF_API_TOKEN, CF_ACCOUNT_ID, CF_ZONE_ID, CF_TUNNEL_ID and the tunnel account id), the loader's DOPPLER_TOKEN_TF and privileged state pair, the Cloudflare tunnel config (gate live read); writes the R2 privileged bucket state object, Doppler project soleur-ci-ssh/prd, one Cloudflare Access service token and one Access policy
    next: nothing automatically; the run's SOLEUR_CI_SSH_KEY_ROOT_PUBKEY line is committed in M2's PR
    human_reentry: the environment reviewer rejects the deployment, or the run is cancelled before the apply step; a refused run is re-dispatched after the cause is fixed, under a new typed go
    dedupe: the allowlist refusal step accepts only creates of absent declared addresses, so a dispatch over existing state is an all-no-op plan (result=noop) and cannot mint a second key; plus prevent_destroy on every key holder
    source_dedupe: not a ticket source
```

## Encryption Posture

```yaml
at_rest:
  - store: R2 bucket soleur-terraform-state-privileged, object web-platform/ci-ssh-key-root/terraform.tfstate (holds the CI private key and Access token secret)
    mechanism: Cloudflare R2 server-side encryption (AES-256, all objects; https://developers.cloudflare.com/r2/reference/data-security/)
    evidence: ADR-241 D7 precedent bucket already holding web-platform/git-data-root-key/terraform.tfstate; bucket declared in apps/web-platform/infra/infra-privileged-environment.tf
    defends_against: physical media disclosure at Cloudflare
    does_not_defend: any holder of the privileged state credential pair (loader output in Tier-B environments) reads the plaintext state; Cloudflare account administrators
    disclosed_as: ADR-241 D7 / ADR-320 privileged-state custody
    live_verification: the workflow's bucket refusal step prints the bucket name it initialised against
  - store: Doppler project soleur-ci-ssh config prd (DEPLOY_SSH_PRIVATE_KEY, CI_SSH_ACCESS_TOKEN_ID, CI_SSH_ACCESS_TOKEN_SECRET)
    mechanism: Doppler at-rest encryption (AES-256-GCM; https://docs.doppler.com/docs/security-fact-sheet) with project-scoped access
    evidence: same mechanism as soleur-git-data-root, already in use
    defends_against: reads through the repo-level DOPPLER_TOKEN and any token not scoped to this project
    does_not_defend: holders of DOPPLER_TOKEN_TF (workplace-wide, Tier B); every job that declares infra-privileged, web-platform-infra-apply or workspaces-luks-cutover once DOPPLER_TOKEN_CI_SSH is seeded there (about 52 job declarations across 17+ workflows, measured 2026-12-13 — narrow means main-only and project-scoped, not bridge-callers-only); Doppler administrators
    disclosed_as: ADR-327 addendum 2026-12-13 (custody move)
    live_verification: doppler secrets --only-names --json -p soleur-ci-ssh -c prd | jq -r 'keys[]' | grep -vxE 'DOPPLER_(CONFIG|ENVIRONMENT|PROJECT)' | sort (names only, Doppler's three built-ins removed; the owner's CLI login) after hold 1
in_transit:
  - connection: Terraform -> R2 S3 endpoint
    tls: TLS 1.2+ (https endpoint)
    cert_verification: on
    does_not_defend: a compromised runner reading memory
    disclosed_as: ADR-241
  - connection: Terraform -> Doppler API and Cloudflare API
    tls: TLS 1.2+
    cert_verification: on
    does_not_defend: a compromised runner reading memory or env
    disclosed_as: ADR-241
```

## Architecture Decision (ADR/C4)

### ADR

- Amend ADR-327 with a 2026-12-13 addendum "CI key custody move". It covers the new privileged root, the narrow project, the M1–M4 order inside the web-1 window, J-d as a follow-up, and the F3 residual: Tier-A `cf_api_token` can still create Access service tokens until #9294 moves it.
- ADR-320: add a progress line. Status stays `proposed` until M4.
- ADR-241: no amendment in M1. D7 already covers a second privileged root, and G1b closes at M4.
- Not a new ADR. The decision extends ADR-241 D7 and ADR-320 2b; it is not a new boundary.

### C4 views

Read all three of `model.c4`, `views.c4` and `spec.c4` at work time. Expected change, Container view:

- a `github -> doppler` edge for the apply workflow writing `soleur-ci-ssh`;
- `github -> cloudflare` (Access service token mint);
- the R2 privileged-state edge, if the model carries per-root state edges.

No new external actor; the actors (GitHub Actions, Doppler, Cloudflare, R2) are already modelled, to be confirmed by reading the three files. M3 later re-points the bridge's read edge. Validate with the three C4 tests, including `c4-count-parity`.

### Sequencing

The ADR-327 addendum describes the target state now, with "adopting" notes for M2–M4.

## Guard Contract

### Guard 1 — ci-ssh-key-root census (`apps/web-platform/infra/ci-ssh-key-root.test.sh`)

**Property.** The ci-ssh privileged root can only mint into privileged state and the narrow project, cannot silently rotate or delete a key holder, and its apply runs only from a reviewer-gated dispatch behind the rotation gate.

**Assembly.** Every file Terraform loads in `apps/web-platform/infra/ci-ssh-key-root/` (`*.tf`, `*.tf.json`, `terraform.tfvars`, `*.auto.tfvars(.json)`, `*_override.tf(.json)`; globbed, not listed), lexed with comments and strings handled, and the single workflow `.github/workflows/apply-ci-ssh-key-root.yml` (every step of every job, parsed with `python3 -I` + `yaml.safe_load`, the `on`/`True` key handled). The suite derives the address set from the files and compares it to the declared set of eight by identity, not by count. Properties the sweep (`test-jump-holder-gate.sh`: gate and bound adjacency, the connector-guard line, `BLOCK_A` shape), the census (G1i-rk analogue: no Tier-A backend fallback) and `r2-state-move.test.sh` (`git-data-root-key`'s Soleur-account endpoint host, chained here by `ROOT.endpoint` and `WF.endpoint-pin`) already pin are not repeated here.

**Mutation matrix.**

| # | Edit (must go RED) | Targets |
|---|---|---|
| 1 | Add `output "x" { value = tls_private_key.ci_ssh.public_key_openssh }` in a NEW file `extra.tf` | census over all files, not just main.tf (second member) |
| 2 | Remove `prevent_destroy` from `doppler_secret.ci_ssh_access_token_secret` while the first key holder keeps it | per-member protection (second member after a compliant first) |
| 3 | Add `bucket = "soleur-terraform-state"` to the backend block | partial backend, no bucket literal |
| 4 | Set `project = "soleur"` on one `doppler_secret` | narrow-project pin |
| 5 | Rename `tls_private_key.ci_ssh` to `tls_private_key.ci_ssh_v2` | same-name pin (gate coverage) |
| 6 | Add a `push:` trigger to the workflow | dispatch-only |
| 7 | Change `environment:` to `infra-privileged` | reviewer environment pin |
| 8 | Add `if: always()` to the allowlist step | refusal path unconditional |
| 9 | Make the publish step's `jq` print `.values` whole | publish prints exactly the two marker lines |
| 10 | Point the suite's `ROOT_DIR` at an empty directory | own dispatch: suite must fail on 0 files checked, not pass |
| 11 | Wire `doppler_secret.ci_ssh_access_token_id` to `.id` instead of `.client_id` | Access client id vs policy UUID |
| 12 | Replace the three explicit `doppler secrets get` reads (`CF_API_TOKEN`, `CF_ACCOUNT_ID`, `CF_ZONE_ID`) with `doppler run -p soleur -c prd_terraform --name-transformer tf-var` | no bulk prd_terraform injection |
| 13 | Add an `output` in an `extra.tf.json` | closed world beyond `*.tf` |
| 14 | Add a `ci.auto.tfvars` file | auto-loaded inputs |
| 15 | Remove `working-directory:` from the apply step and set `defaults.run.working-directory` instead | per-step root resolution (parity redaction sweep) |
| 16 | Replace the policy's `include` reference with a literal token UUID | the policy follows the root's own token through a remint |
| 17 | Remove the `apply-refusals.sh` environment refusal or the post-init bucket check | backend cannot be redirected by a `TF_*` override |

**Harness rows.** Copied from the git-data suite: each check increments a call-site counter independently of its verdict, and the suite ends with the conservation identity and the literal floor, emitted with `printf` and `exit 1`, never through `pass()` or `fail()` (ADR-193); the checked address set equals the declared list. Must go RED: `fail()` redefined as a no-op. Must-PASS: a root whose resources are declared in a different file order, with an extra comment block and different whitespace, passes; and `if: always()` on the shred step passes (row 8 forbids it only on the allowlist).

**Anchor.** The declared address set and the environment name are literals in the suite. A diff weakening both the root and the suite is visible in one PR review, and `tests/scripts/test-jump-holder-gate.sh`'s independent name pin (Guard 2) must move too.

### Guard 2 — key-root coverage of the rotation gate (`tests/scripts/test-jump-holder-gate.sh`)

**Property.** Every Terraform root that declares `tls_private_key.ci_ssh` or `doppler_secret.deploy_ssh_private_key` is a guarded rotation site, never exempt.

**Assembly.** The tree walk of every `*.tf` with a `backend "` block (the existing `roots_tree`), the `OTHER_ROOTS` and `KEY_ROOTS` frozensets, the sweep's exemption predicate, and a new declaration scan over every `*.tf` and `*.tf.json` in the repo for the two resource types and names. `MIN_CASES` is bumped to the new exact count.

**Mutation matrix.**

| # | Edit (must go RED) | Targets |
|---|---|---|
| 1 | Add `apps/web-platform/infra/ci-ssh-key-root` to `OTHER_ROOTS` too | disjointness |
| 2 | Remove it from `KEY_ROOTS` | tree == OTHER ∪ KEY |
| 3 | Declare `tls_private_key.ci_ssh` in a fixture second root that is in `OTHER_ROOTS` (also as `.tf.json`) | declaration row, second member after a compliant first |
| 4 | Delete the gate line from `apply-ci-ssh-key-root.yml` | sweep treats the KEY root's apply as a site |
| 5 | Make the declaration scan return an empty set | own dispatch: floor of ≥ 2 declaring roots (main + ci-ssh-key-root; M4 lowers it to ≥ 1) |

**Harness rows.** Edit the drift row's comparison to `issubset`: row 2 must still go red through the separate equality assertion. Must-PASS: a new unrelated root with a backend block, added to `OTHER_ROOTS`, passes.

**Anchor.** `KEY_ROOTS` is a literal in the test, cross-checked against the declaration scan of real `.tf` files, so editing the list without editing the tree fails.

### Guard 3 — allowlist refusal step (in the workflow)

**Property.** A dispatch can only create absent declared addresses (or no-op); no update, replace, delete, forget, import or move reaches apply.

**Assembly.** The saved plan's `terraform show -json` `resource_changes[]`, every element: `.address`, `.change.actions`, `.change.importing`, `.previous_address`. The address check runs on every element, so any `data.*` or `read` element is refused as undeclared.

**Mutation matrix.** Exercised in the suite with hand-written fixture plan JSON fed to the extracted refusal script.

| # | Fixture plan (must ABORT) |
|---|---|
| 1 | One create, then an `["update"]` on `doppler_secret.deploy_ssh_private_key` (second member) |
| 2 | `["delete","create"]` on `tls_private_key.ci_ssh` |
| 3 | A `forget` action |
| 4 | A create of an undeclared address |
| 5 | Empty input / unparseable JSON (own dispatch: an unreadable plan is not an empty plan) |
| 6 | `["no-op"]` with `change.importing` set (an import adopting a live object) |
| 7 | `["no-op"]` with a `previous_address` outside the declared set (`moved`) |

**Harness rows.** Must-PASS: the full create set of eight in a shuffled order; an all-no-op plan; and a partial-apply re-run (no-op ×5 plus create ×3).

**Anchor.** The declared address list lives in one place in the refusal script, and Guard 1's address identity check pins it against the `.tf` declarations.

**M2 guard (not in this PR).** The committed public-key postcondition and the anchored refusal move to M2 with `ci-ssh-key.pub` (CTO E7). M2's plan carries its matrix: remove the postcondition; compare against `public_key_pem`; drop `${path.module}/`; remove the anchored branch while the file exists; and a create of the key, the project or the token in the default job with the file present (each must go RED or ABORT).

## Class R Checks

Re-run by the agent immediately before asking for each go and again immediately before acting (CTO E3, E5). They are not `Gate:` lines because no gate kind reads the live jump holder.

- **Before M1's merge:** `scripts/jump-flip-preflight.sh --act later-act` prints GO (its `jc_green` item reads that J-c #14049 is open, green and sets web-1); the latest main push apply is green; the main root has zero pending drift in the push-apply target set (newest `scheduled-terraform-drift.yml` result or a fresh plan-only run), checked after any sibling's apply has finished, not just after its merge; no release run is in flight. Pending drift blocks the merge and is reported on its owning PR or issue.
- **Before M2, M3 and M4 merges and every act that changes what hosts accept** (the first apply, the M2 and M4 rolls, the bastion rebuild): `jump_holder_verdict` from `tests/scripts/lib/jump-holder-gate.sh` returns `clear`, and `jump_holder_committed` at main's tip equals `web-1`; plus the push-apply and drift checks above.
- **Before M3's merge:** a names-only read shows `DOPPLER_TOKEN_CI_SSH` in all three environments, and the three `new-credential` probes are green.

## Operator Holds

No standing delegation is recorded on #12867 (CTO ruling 2026-12-13: No delegable act), so no `Delegation:` or `Envelope:` line is present and every hold below goes through the prose path.

- Hold: Nothing in the rotation set merges before the J-b2 flip
  Gate: pr-merged 14048
- Hold: Key-set acts run only in the web-1 window
  Gate: pr-merged 14048
  Gate: pr-merged 14049
- Hold: Operator-authorizes: gh pr merge 14049 --squash, to open the rotation window (the advance approval of 2026-12-08 covers only stop triggers)
- Hold: Operator-authorizes: the merge of each rotation-set PR (M1 root, M2 accept, M3 cutover, M4 cleanup), each by its own typed go naming the exact command
- Hold: Operator-authorizes: first apply of the new ci-ssh privileged root (gh workflow run apply-ci-ssh-key-root.yml --ref main -f confirm=APPLY-CI-SSH-KEY-ROOT)  [after M1 merges]
- Hold: Operator-reserved: Minting the narrow project's read token and storing it in infra-privileged, web-platform-infra-apply and workspaces-luks-cutover  [after M1's first apply; M2 plan]
- Hold: Operator-authorizes: rolling the new CI public key onto web-1 and web-2 (M2 accept), and each new-credential probe dispatch in the three environments  [M2 plan]
- Hold: Operator-authorizes: the bastion rebuild with only the new key, after every caller's first green run and before J-d  [M4 plan]
- Hold: After each caller's first green run, cleanup runs before J-d  [M4 plan]
  Gate: no-inflight-run apply-web-platform-infra.yml
  Gate: no-inflight-run apply-deploy-pipeline-fix.yml
  Gate: no-inflight-run git-data-cutover.yml
  Gate: no-inflight-run workspaces-luks-cutover.yml
  Gate: no-inflight-run jump-dial-probe.yml
  Gate: no-inflight-run workspaces-luks-verify.yml
  Gate: no-inflight-run scheduled-terraform-drift.yml
- Hold: Operator-authorizes: deleting the three keys from prd_terraform, destroying the old ci_ssh Access token, removing the old key from authorized_keys  [M4 plan]

Detail under the holds (adds detail, changes no owner hold; CTO E9):

- Every dispatch needs a typed go naming the exact command: each `apply-ci-ssh-key-root.yml` run (default, and from M3 `remint` and `restore`), each probe, the bastion rebuild and any orphan deletion. One typed go may name the three probe dispatches together.
- The web-host half of rolling the new key runs in the `apply-deploy-pipeline-fix.yml` run that M2's merge triggers (CTO E2), so M2's merge go names both the merge and that run; the bastion half is the M4 rebuild.
- Hold 1's exit is the first-apply run's conclusion, the byte comparison of the `SOLEUR_CI_SSH_KEY_ROOT_PUBKEY=` marker against the file committed in M2, and a names-only read of `soleur-ci-ssh`/`prd` (`doppler secrets --only-names --json -p soleur-ci-ssh -c prd | jq -r 'keys[]' | grep -vxE 'DOPPLER_(CONFIG|ENVIRONMENT|PROJECT)' | sort` prints exactly `CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`, `DEPLOY_SSH_PRIVATE_KEY`); no second dispatch.
- Hold 2's token is read-only on `soleur-ci-ssh` config `prd`, minted and stored by the M2 `operator-bootstrap` script without being printed.
- "After each caller's first green run" is met by the per-environment, per-bridge-mode evidence in Phase M4 step 1 (CTO D1); no destructive mode is dispatched to produce it.
- Doppler project count: 11 measured 2026-12-13 (names-only read; `soleur-ci-ssh` absent), so the 10-project limit recorded on 2026-12-08 no longer describes the workplace and the current limit is unverified. If the first apply's project create fails with a plan-limit error, freeing a slot is an owner step (runbook R2-O0) raised as its own typed go before the first-apply reset and re-dispatch.
- The holds' `[M2 plan]` and `[M4 plan]` tags say where each hold is restated; holds 1 and 2 are discharged after M1 merges and before M2's PR is ready.

## User-Brand Impact

**If this lands broken, the user experiences:** CI can no longer reach the web hosts. The infrastructure applies and incident fixes that write to the hosts stop (app releases that ship as images are not on this path); git-data maintenance stops; and the daily `workspaces-luks-verify` goes dark, so a failed or read-only customer workspaces volume would go undetected. Precedent: on 2026-07-29 a dead `CI_SSH_ACCESS_TOKEN` failed every remote write path without an error and production stayed down for three days (recorded in `scheduled-terraform-drift.yml`). In M1 alone nothing reads the new project until M3, so a broken root surfaces as a failed dispatch; the merge's release and main-root push apply are the routine ones, guarded by the zero-pending-drift check before the merge go.

**If this leaks, the user's data / workflow is exposed via:** the CI SSH private key logs in as root on web-1 and web-2, which mount the LUKS-encrypted customer workspaces volume, and it reaches git-data through the jump. A leak of the new key or the new Access token secret gives root on the hosts holding every customer's workspace. The leak paths are the privileged state, the narrow project, the run log, any holder of the workplace-wide `DOPPLER_TOKEN_TF` (Tier B), and, from M3, every job declaring one of the three environments that hold `DOPPLER_TOKEN_CI_SSH` (about 52 declarations, not only the bridge callers). Two more are pre-existing and scoped out here: every Tier-B job receives the `GIT_DATA_ROOT_STATE_*` pair through the loader's generic export, so it can read the privileged state; and the Tier-A `CF_API_TOKEN`, readable by the repo-level `DOPPLER_TOKEN`, can mint a service token and add it to either `non_identity` policy (the F3 residual, ADR-327 addendum, #9294).

**Brand-survival threshold:** single-user incident

`soleur:engineering:review:user-impact-reviewer` runs at review time (`requires_cpo_signoff: true`).

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled the design (second pass 2026-12-10 on #13786), the sequencing, holds and amendments A1–A7 (2026-12-13), the M1 forks F1–F7, and the review forks R1–R7, S1–S2, D1, E1–E9 and the review dissents V1–V3 (2026-12-13; listed in `knowledge-base/project/specs/feat-12867-ci-ssh-key-target/decision-challenges.md`). All are carried into this plan verbatim in substance: the M1–M4 split, the dispatch-only reviewer-gated apply, the new root's own Access policy (E1), the M2 key roll through `apply-deploy-pipeline-fix.yml` (E2), the M2 postcondition and anchored refusal (E7), reuse of Tier-A `cf_api_token` with the residual recorded, identical key-set names plus `KEY_ROOTS`, the privileged bucket only, and the AGENTS rule amendment.

No Product/UX surface (no UI file in either Files list). Legal, Marketing, Sales, Finance, Operations and Support: no implications. The change moves credentials inside existing vendors (Doppler, Cloudflare, R2) with no new vendor, cost or personal-data processing.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "plan and build the CI SSH key target PR" [brief] | Phase M1 (this branch) plus Phases M2–M4 (later PRs, CTO A1 split) | mapped |
| 2 | "must also close the gap tracked in #13786 (three cf-tunnel-ssh-bridge callers run with no protected environment)" [brief] | Phase M3 step 5 (environments), P1; closure at M4 | mapped |
| 3 | "The bridge gets a second input carrying only CI_SSH_ACCESS_TOKEN_ID, CI_SSH_ACCESS_TOKEN_SECRET and DEPLOY_SSH_PRIVATE_KEY. doppler-token keeps the non-secret reads." [brief (i)] | Phase M2 step 5 (optional input), Phase M3 step 1 (every caller) | mapped |
| 4 | "A new privileged Terraform root … keeps its state in the privileged bucket, mints the CI key and the ci_ssh Access token, and writes them with doppler_secret into its own narrow Doppler project." [brief (ii)] | Phase M1.2, M1.3 | mapped |
| 5 | "Readers use an operator-minted read token held as an environment secret." [brief (ii)] | Operator Holds hold 2; Phase M3 step 1 | mapped |
| 6 | "Retire writers (a) the push-apply sync, (b) the ci_ssh_token_replace sync and (c) sync-ci-ssh-access-token.sh. Never widen DOPPLER_TOKEN_WRITE." [brief (ii)] | Phase M3 step 4 (writers a–c), M4 step 3 (writer d); no M1 edit touches `DOPPLER_TOKEN_WRITE` | mapped |
| 7 | "This is a key rotation under ADR-327 … and R10 drain/replace order; the bastion bakes the key for soleur-jump." [brief (iii)] | Phases M2–M4 order (bastion rebuild in M4); Operator Holds web-1 window | mapped |
| 8 | "Hard cutover with no dual read. The PR merges only after the new root has applied and the read token is in place." [brief (iv)] | Phase M3 (no fallback); holds 1–2 discharged before M3 | mapped |
| 9 | "Every job in workspaces-luks-cutover.yml declares a non-empty environment … Rewrite the pins in workspaces-luks-cutover-workflow.test.sh to match." [brief (v)] | Phase M3 step 5 | mapped |
| 10 | "Operator Holds for the target PR's plan, all Operator-authorizes" (holds 1–4) [brief] | `## Operator Holds` (hold 2 ruled `Operator-reserved:` by the CTO: credential minting is on the closed operator-hands list) | mapped |
| 11 | "Stop before ready or merge." [brief] | Ship to draft only | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `ci-ssh-key-root/*.tf`, `.terraform.lock.hcl` | asks 4 | asked |
| `apply-ci-ssh-key-root.yml` | — | inferred — justification: the root's environment admits only main, so its first apply needs a workflow (CTO A1/F1); the owner's hold 1 names this apply |
| `ci-ssh-key-root.test.sh` | — | inferred — justification: enforcement contract; without it the root's census rests on review alone (CTO F6) |
| `test-jump-holder-gate.sh` edits | asks 7 | asked (rotation under ADR-327 must pass the rotation gate; CTO A3/F4) |
| Registry edits (validation, orphan list, census, parity, shard, CODEOWNERS, push-path exclusion) | — | inferred — justification: drift pins; without them CI fails or the parent push apply fires on the new root |
| `AGENTS.rules.md` rule body | — | inferred — justification: the rule as written sends a new privileged root to the Tier-A bucket (CTO F5) |
| ADR-327 addendum, ADR-320 line, C4 edits | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` |

### Split Assessment

- Subsystems touched: 7 — `apps/web-platform`, `.github`, `tests`, `scripts`, `plugins/soleur`, `knowledge-base`, `AGENTS.rules.md`
- Planned files: 29 | Estimated changed lines: ~1500 (the test suite ~900–1100 on the git-data skeleton, the workflow ~300, the root ~170, registries ~60)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — already split into M1–M4 at the rotation seams (CTO A1). M1 stays one PR: the registry edits outside `apps/web-platform` are one-line consequences of adding a root and a workflow, and splitting them off would leave CI red on either half.

## Acceptance Criteria

M1 (this branch):

- [ ] AC1: `apps/web-platform/infra/ci-ssh-key-root/` exists with `main.tf`, `key.tf`, `access.tf`, `variables.tf` and `.terraform.lock.hcl`. With Terraform 1.10.5, `terraform -chdir=apps/web-platform/infra/ci-ssh-key-root init -backend=false -lockfile=readonly && terraform -chdir=apps/web-platform/infra/ci-ssh-key-root validate` exits 0.
- [ ] AC2: The root declares exactly the eight addresses in `## Infrastructure (IaC)`, contains no `output`, `nonsensitive(`, `local_file`, `local-exec`, `provisioner` or `terraform_remote_state`, and carries `prevent_destroy` on every key holder and on the token (Guard 1 rows 1–2 red when mutated). The policy includes the root's own token by reference (row 16).
- [ ] AC3: Every `doppler_secret` `project` attribute (lexed by the suite, comments and strings handled) equals `doppler_project.ci_ssh.name`, with config `prd`, and no attribute value outside comments contains `prd_terraform` (Guard 1 row 4).
- [ ] AC4: `.github/workflows/apply-ci-ssh-key-root.yml` meets each of the following, each pinned by a red row in `ci-ssh-key-root.test.sh` or by the named existing suite:
  - `workflow_dispatch`-only, with the `APPLY-CI-SSH-KEY-ROOT` confirm (row 6);
  - `environment: web-platform-infra-apply`, concurrency `ci-ssh-key-state` (row 7);
  - backend credentials only from `GIT_DATA_ROOT_STATE_*` (census G1i-rk analogue), the `apply-refusals.sh` environment refusal and both bucket checks (row 17);
  - the allowlist step has no `if:` and no `continue-on-error` (row 8) and judges each element separately (Guard 3);
  - `ci_key_rotation_gate` before apply, then the connector-guard line and `ci_key_rotation_bound` as the two lines immediately before `terraform apply` (the jump-holder sweep);
  - every terraform step carries its own `working-directory` (row 15; parity sweep);
  - the publish step prints exactly `SOLEUR_CI_SSH_KEY_ROOT_PUBKEY=` and the `SOLEUR_CI_SSH_KEY_ROOT_APPLY` line (row 9);
  - exactly `CF_API_TOKEN`, `CF_ACCOUNT_ID` and `CF_ZONE_ID` are read from `prd_terraform` by explicit masked `doppler secrets get … --plain` reads, plus the gate's tunnel ids (row 12);
  - `doppler_secret.ci_ssh_access_token_id` takes `.client_id` (row 11).
- [ ] AC5: `bash apps/web-platform/infra/ci-ssh-key-root.test.sh` exits 0 and reports every mutation row RED-then-restored; its checked address set is identical to the declared list; `bash scripts/guard-vacuity-floor.test.sh` accepts it as promoted.
- [ ] AC6: `bash tests/scripts/test-jump-holder-gate.sh` exits 0 with `MIN_CASES` bumped and the following in place, and Guard 2's rows go red when mutated:
  - `KEY_ROOTS = frozenset(["apps/web-platform/infra/ci-ssh-key-root"])`;
  - the drift row asserts tree == `OTHER_ROOTS ∪ KEY_ROOTS`, disjoint;
  - the declaration row is in place;
  - the name pin covers both roots.
- [ ] AC7: These pass with the new workflow and root registered: `bash tests/scripts/test-infra-privileged-tier-census.sh`, `bun test plugins/soleur/test/terraform-target-parity.test.ts`, `bash .github/scripts/test/test-infra-suite-registration.sh`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `bash apps/web-platform/test/infra/ghcr-blocked-alert.test.sh`, `bash apps/web-platform/test/infra/web-nic-guard-unpinned-url-alert.test.sh`, and `infra-validation.yml`'s new validate step (run locally with its `TF_DATA_DIR`).
- [ ] AC8: The `apply-web-platform-infra.yml` `push.paths` list contains `!apps/web-platform/infra/ci-ssh-key-root/**`, and the file's byte size stays under GitHub's limit (measured before and after in the PR body).
- [ ] AC9: `AGENTS.rules.md` rule `hr-every-new-terraform-root-must-include-an` keeps its id, names `soleur-terraform-state-privileged` for a root that mints a Tier-B secret, names no endpoint host, and points at `r2-legacy-endpoint-shrink.test.ts`. `python3 scripts/lint-rule-bodies.py` and `python3 scripts/lint-agents-rule-budget.py AGENTS.md AGENTS.rules.md` pass; the amended body stays ≤ 600 bytes (259 today), with both byte counts in the PR body.
- [ ] AC10: The ADR-327 addendum dated 2026-12-13 names the custody move, the M1–M4 order, J-d gated on M4, the endpoint ruling and the F3 residual. ADR-320 carries a progress line. The C4 tests pass: `cd apps/web-platform && ./node_modules/.bin/vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts` and `bash plugins/soleur/test/c4-count-parity.test.sh`.
- [ ] AC11: No file in the diff edits `DOPPLER_TOKEN_WRITE`'s scope (`git diff -U0 origin/main...HEAD -- . ':!knowledge-base' | grep -E '^\+' | grep -c 'DOPPLER_TOKEN_WRITE'` prints 0).
- [ ] AC12: `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` passes unchanged from main; `ci-ssh-key-root/main.tf` is absent from its matches (S1 amended 2026-12-14).
- [ ] AC13: The PR body's first line answers "Does merging this alone change production?" with yes, naming `web-platform-release.yml` and the `apply-web-platform-infra.yml` push apply; the merge go names both runs.
- [ ] AC14: The application id literal in `access.tf` was confirmed by a read-only Cloudflare read before the PR is marked ready, with the command in the PR body; the same read lists the app's policies and shows only precedence 1 taken.
- [ ] AC15: The branch is rebased on main after #14048 merges, and AC1–AC14 re-pass (if #14048 is still open at ship time, the PR stays draft and states the rebase as pending).
- [ ] AC16: The PR body says "Ref #12867" and "Ref #13786", never "Closes", and lists the Operator Holds and the Class R Checks. Each go request (and the PR body before the merge go) carries every Class R result as measured at go time: the `jump-flip-preflight.sh --act later-act` GO line, the drift run URL with its zero-to-change count for the push-apply target set, the URL and conclusion of the latest main push apply, and the empty in-flight-release query. The PR stays draft.

### Post-merge (operator), M1

- [ ] After hold 1's typed go, the dispatched run is watched with Monitor until it finishes (`hr-dispatch-async-must-arm-watch`). Its log carries `SOLEUR_CI_SSH_KEY_ROOT_APPLY result=applied`; `doppler secrets --only-names --json -p soleur-ci-ssh -c prd | jq -r 'keys[]' | grep -vxE 'DOPPLER_(CONFIG|ENVIRONMENT|PROJECT)' | sort` prints exactly `CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`, `DEPLOY_SSH_PRIVATE_KEY`; before the go, a names-only `doppler projects --json` read showed `soleur-ci-ssh` absent and the count recorded (11 on 2026-12-13); the ops-email job is `skipped`.

M2–M4 (later PRs; each carries its own ACs in its own plan update):

- [ ] M2: `ci-ssh-key.pub` is committed from the newest successful dispatch and equals its marker; the postcondition is unconditional and the anchored refusal is in place (its suite row green); the no-change dispatch is green. Web-1 and web-2 `authorized_keys` hold both keys through the `apply-deploy-pipeline-fix.yml` run M2's merge triggered. The window-guard row is in place. The `jump-dial-probe.yml` `arm=new-credential` run is green in each of the three environments, with all three target markers.
- [ ] M3: The bridge reads the three secrets only from `soleur-ci-ssh`/`prd` through `ci-ssh-doppler-token`, with no `prd_terraform` read of them left (an exact count recorded in the M3 plan). Writers (a)–(c) are gone; (d) stays until M4. Every bridge-caller job declares a non-empty environment. The `workspaces-luks-cutover-workflow.test.sh` pins are rewritten. R11 is re-pointed. Both drift checks read the new project. `remint` and `restore` admit only their arms, and each confirm value runs exactly one job. M3's main-root plan has no key-set change.
- [ ] M4: The Phase M4 step 1 evidence is green. The bastion is rebuilt with only the new key. The old key is absent from web-1 and web-2 `authorized_keys` through the retire list. The three keys are absent from `prd_terraform` (`doppler secrets --only-names`). The main root's old token, policy and `tls_private_key.ci_ssh` are destroyed and their push-apply targets removed. ADR-320 is accepted.

## Test Scenarios

1. Fresh tree: `ci-ssh-key-root.test.sh` written first goes red on "0 files checked" (Guard 1 row 10), then green once the root exists.
2. Each Guard 1 mutation (rows 1–17) applied to a scratch copy drives the suite red, and restoring it returns green.
3. Guard 2: adding the new root to both lists, removing it from `KEY_ROOTS`, or declaring the key in a fixture `OTHER_ROOTS` root (`.tf` and `.tf.json`) each turns `test-jump-holder-gate.sh` red.
4. Guard 3: the seven fixture plans abort the extracted refusal script; the shuffled create set, the all-no-op plan and the partial re-run pass.
5. `terraform validate` of the new root passes with `-backend=false` on 1.10.5, and `terraform fmt -check` passes.
6. `actionlint .github/workflows/apply-ci-ssh-key-root.yml` passes. The census, parity, registration and shrink suites pass with the registrations.
7. Negative: the workflow has no `push:` key, no `doppler run`, no `defaults.run.working-directory`, and no literal account id or R2 host.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- **Order of M1 actions on production.** Merging M1 changes no resource in the new root, but it starts two production runs: `web-platform-release.yml` (a release and deploy of the web hosts, on any `apps/web-platform/**` change) and the `apply-web-platform-infra.yml` push apply of the main root (the sibling suite and the shard and durations rows match `apps/web-platform/infra/**`). The main root's only `.tf` change is `prevent_destroy` on `cloudflare_zero_trust_access_application.ssh` plus two comments in `tunnel.tf` (CTO V1), which plans no resource change, so that apply changes only drift already pending in its target set (CTO S2). The checks before the merge go are in `## Class R Checks`. The first apply happens only after #14049 merges and is applied, on the owner's typed go, through the dispatch-only workflow.
- **Two live `tls_private_key.ci_ssh` between M1 and M4.** They live in different roots, so the gate grades each root's plan separately (CTO F4). Never `terraform state mv` between them: the new key is minted fresh, which is the rotation.
- **The Access token name must differ** from `github-actions-ci-ssh`, so the two tokens are told apart in the dashboard API and in M4's destroy.
- **Overlap with #14048.** `tests/scripts/test-jump-holder-gate.sh`, the census G7f count, ADR-327 and `model.c4` are edited last and re-measured after #14048 merges. #14048's R11 freeze is re-pointed in M3, not M1, because M1 does not touch the main root's `tls_private_key.ci_ssh` block.
- **The bridge's 13 `prd_terraform` reads** are M3's problem. M1 must not touch `action.yml`.
- **Two Access policies on one application between M1 and M4.** Cloudflare admits a request if any non-identity policy matches, so the main root's policy (old token, precedence 1) and the new root's (new token, precedence 2) coexist; M4 destroys the old one.
- **Shared counters with #14048.** `MIN_CASES`, `CENSUS_ROWS`, the AGENTS byte budget, ADR-327 and `model.c4` will conflict on rebase; re-add both PRs' additions instead of resolving by side.
