---
title: "Tasks: G1b — move the SSH trio to Tier B and add to trio census (#10582)"
branch: feat-g1b-ssh-trio-tier-b-10582
plan: knowledge-base/project/plans/2026-12-13-feat-g1b-ssh-trio-tier-b-plan.md
issue: 10582
lane: cross-domain
date: 2026-12-13
---

# Tasks: G1b — SSH Trio Tier-B Migration & Rotation (#10582)

Derived from finalized post-review plan [2026-12-13-feat-g1b-ssh-trio-tier-b-plan.md](../../../plans/2026-12-13-feat-g1b-ssh-trio-tier-b-plan.md).
Every production write (Doppler, Cloudflare `/rotate`, `gh secret set`, `gh workflow run`, Terraform apply) requires explicit per-command typed go-ahead (`hr-menu-option-ack-not-prod-write-auth`).

## Phase 1: PR-A — Narrow Carrier Containers, Guard 7, and Tooling (Inert at Merge)

- [x] **1.1** Create `apps/web-platform/infra/ssh-bridge-environment.tf` (`doppler_project.ssh_bridge` = `soleur-ssh-bridge`, `doppler_environment.ssh_bridge_prd` = `prd` [both `prevent_destroy = true`, description <= 255 UTF-8 bytes], `github_repository_environment.ssh_bridge` [0 reviewers, `custom_branch_policies = true`, `protected_branches = false`], `github_repository_environment_deployment_policy.ssh_bridge_main` with `environment = github_repository_environment.ssh_bridge.environment`, `branch_pattern = "main"`).
- [x] **1.2** Add the 4 Stage-1 `-target=` lines to `.github/workflows/apply-web-platform-infra.yml`.
- [x] **1.3** Extend `tests/scripts/test-infra-privileged-tier-census.sh` (`G7_PROJECTS`, `G7K_PROJECTS`, `G7_SSH_SEED`, `TIER_B_ENVIRONMENTS`, `G7_ENV_OK`, `ENV_SECRETS`).
- [x] **1.4** Parameterize `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh` with `--target deploy|ci-ssh` (`--rotate-secret` only on `ci-ssh`, single-holder `soleur-ssh-bridge/prd`, pre-POST SHA-256 digest recovery without `$other` branches) and add unit tests in `cf-access-deploy-token-mint.test.sh` and `cf-access-deploy-token-rotate.test.sh`.
- [x] **1.5** Create staged bootstrap script `apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh` (sourcing `plugins/soleur/scripts/lib/operator-script.sh` `# SOLEUR-GENERATED-OPERATOR-SCRIPT v2`, stages `seed | mint-ssh-key | promote-ssh-key | delete-tier-a | verify-old-rejected`) + unit suite `g1b-ssh-trio-bootstrap.test.sh` registered in `scripts/test-all.sh`.
- [ ] **1.6** Run local/CI verification (census, target parity, lint, unit tests), review (incl. `user-impact-reviewer`), merge PR-A, and verify push-apply creates the 4 bare resources on `main`.

## Stage O-SSH-1: Seed `soleur-ssh-bridge/prd` & Environment Secrets (Typed Go-Ahead Required)

- [ ] **2.1** Verify live GitHub API branch policy on `ssh-bridge` (`custom_branch_policies: true`, `branch: main` only).
- [ ] **2.2** Run `g1b-ssh-trio-bootstrap.sh --stage seed`: hash-equal copy live SSH trio from `soleur/prd_terraform` into `soleur-ssh-bridge/prd`, mint `ssh-bridge-read`, and `gh secret set DOPPLER_TOKEN_SSH_BRIDGE --env <env>` on `ssh-bridge`, `infra-privileged`, `web-platform-infra-apply`, and `workspaces-luks-cutover`.

## Phase 2: PR-B — Bridge & Caller Cutover + Tighten `TIER_B_NAMES` (`G1g`), `G1l` & `G1j-ssh`

- [ ] **3.1** Update `.github/actions/cf-tunnel-ssh-bridge/action.yml`: require `doppler-token-ssh-bridge`, keep `doppler-token` optional with fail-closed TF-mode Step 4 check (`:306`), pull all 3 SSH secrets strictly from `soleur-ssh-bridge/prd` with `/proc/self/environ` refusal + isolated `HOME`/`DOPPLER_CONFIG_DIR` (set inside `run:`, never step `env:`), switch BOTH drift-check steps (`:416-451`, `:635-659`) to `soleur-ssh-bridge/prd`, update BOTH error remedies (`:466`, `:682`), and replace `APP_DOMAIN_BASE` (`:341`) with `scripts/derive-app-domain-base.sh`.
- [ ] **3.2** Cut over all 10 bridge call sites across the 6 workflows (`apply-deploy-pipeline-fix.yml`, `apply-web-platform-infra.yml`, `git-data-cutover.yml`, `jump-dial-probe.yml`, `workspaces-luks-verify.yml`, `workspaces-luks-cutover.yml`), splitting `workspaces-luks-cutover.yml::cutover` into `cutover_dry_run` (`ssh-bridge`, hardcoded `DRY_RUN=1/ROLLBACK=0/CLEAN_STRAY=0`) and `cutover_apply` (`workspaces-luks-cutover`), binding `preflight` to `ssh-bridge`, pinning Doppler CLI `3.75.3` + `unset TAR_OPTIONS` (`G8j`), and dropping dead `DOPPLER_TOKEN_CHECK` in `workspaces-luks-verify.yml`.
- [ ] **3.3** In `apply-web-platform-infra.yml::apply`: delete Tier-A sync (`:996-1022`) + orphaned `doppler_write_check` (`:983-995`), and cut `ssh_token_gate` + `:1091` discriminator + diagnostics (`:1102, 1220, 1373`) to `soleur-ssh-bridge/prd`.
- [ ] **3.4** In `scheduled-terraform-drift.yml::drift-check`: add dedicated `id: ssh_token_drift` step (`continue-on-error: true`, `soleur-ssh-bridge/prd`, `DOPPLER_TOKEN_MAP` unset) wired into email, issue-filer, enforce, and Sentry reporters, and update `:1235-1238` remedy text.
- [ ] **3.5** Tighten `tests/scripts/test-infra-privileged-tier-census.sh`: add SSH trio to `TIER_B_NAMES`, extend `G1g` to composite `runs.steps`, widen `G1l`, add `G1j-ssh`/`G8h-ssh` literal-env + binding guard, and verify `G8i`/`G8j`.
- [ ] **3.6** Update test suites (`bridge-run-bodies.test.sh`, `check-cloudflare-token-drift.test.sh` `W7_N 9->10`, `terraform-target-parity.test.ts:8904-8907,9097-9106`, `token-drift-workflow-causes.test.sh`, `terraform-drift-step-order.test.sh`, `workspaces-luks-*{cutover-workflow,header,verify-workflow}.test.sh`, `git-data-{cutover,wipe}-access.test.sh`).
- [ ] **3.7** Review, merge PR-B, and verify `jump-dial-probe.yml` + `workspaces-luks-verify.yml` succeed on `main` reading `soleur-ssh-bridge/prd`.

## Phase 3: PR-C — ADR-320 State Eviction, Stage A Dual-Key Overlap, Retire `ci_ssh_token_replace`, and C2 Evolution

- [ ] **4.1** Run `g1b-ssh-trio-bootstrap.sh --stage mint-ssh-key` to mint fresh ED25519 pair (`new_priv` in `0700 ~/.local/state/soleur-rotation-10582/`, `new_pub` ready for `ci-ssh-key.tf`).
- [ ] **4.2** Update `apps/web-platform/infra/tunnel.tf`: `removed { destroy = false }` on `cloudflare_zero_trust_access_service_token.ci_ssh`, delete `ci_ssh_access_service_token_client_{id,secret}` outputs, commit single-line `local.ci_ssh_service_token_ids` + UUID `[1..2]` precondition.
- [ ] **4.3** Update `apps/web-platform/infra/ci-ssh-key.tf` and `server.tf`: `removed { destroy = false }` on `tls_private_key.ci_ssh`, delete `doppler_secret.deploy_ssh_private_key` (`INTENDED_DESTROYS` + `[ack-destroy]`), commit `local.ci_ssh_public_keys = [old_pub, new_pub]`, set `local.ci_ssh_pubkey = local.ci_ssh_public_keys[0]` (zero bastion drift), repoint `output "ci_ssh_public_key_openssh"` to `local.ci_ssh_pubkey`, add managed marker-block `root_authorized_keys` + `root_authorized_keys_web2` sharing one `local` script (zero `\blocal\.` tokens in Stage-2 strings), and pass `ci_ssh_public_key_openssh = join("\n  - ", local.ci_ssh_public_keys)` in `server.tf:552` (keeping `cloud-init.yml` untouched).
- [ ] **4.4** Update `.github/workflows/apply-web-platform-infra.yml`: add `root_authorized_keys` + `root_authorized_keys_web2` to Stage 2, retire `ci_ssh_token_replace` job + `:164` option + `:104,107` descriptions, extend stale-output observer, and delete `sync-ci-ssh-access-token.sh` + `.test.sh`.
- [ ] **4.5** Update guards, tests & runbooks: `deploy-policy-gate.sh`, `destroy-guard-filter-web-platform.jq`, `test-deploy-access-token-forget.sh` (`F7`), `jump-holder-gate.sh` + `test-jump-holder-gate.sh` + `jump-holder-role.tftest.hcl`, `root-authorized-keys-reconciler.test.sh`, `web-host-provisioner-parity.test.sh`, `terraform-target-parity.test.ts` (`:221`, `:1455`, `:13481` `14->13`, Stage-2 pin keeping `TEST_FLOOR=569`), `stock-preflight-coverage.test.ts` (`:110`), `cloud-init-user-data-size.test.ts` (`:385` `-> 240`), `check-cloudflare-token-drift.test.sh` (`W9`), `cf-tunnel-liveness-gate-mutations.test.sh` (`:231`), `apply-web-platform-infra-job-rationale.md` (`:807`), `vector-redeliver.md`, `bastion-host.md`, `ci-ssh-token-replace.md` (RETIRED), `cloudflare-service-token-rotation.md`, and new `ci-ssh-key-rotation.md`.
- [ ] **4.6** Review, merge PR-C (with own-line `[ack-destroy]`), and verify push-apply Stage 2 ran (`ssh_apply_skip=false`) with both `root_authorized_keys` and `root_authorized_keys_web2` green.

## Stage O-SSH-2: Rotate Trio & Delete Tier-A Copies (Typed Go-Ahead Required)

- [ ] **5.1** Retain `old_priv` (`0600`) + SHA-256 fingerprint in `~/.local/state/soleur-rotation-10582/` and verify `new_priv` authenticates on BOTH `web-1` and `web-2` before promoting.
- [ ] **5.2** Stage IP-pinned `CF_API_TOKEN_ACCESS_ROTATE`, run detached `setsid nohup cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret --expires-at <overlap> --apply`, and immediately revoke `CF_API_TOKEN_ACCESS_ROTATE` in Cloudflare + Doppler.
- [ ] **5.3** Run `g1b-ssh-trio-bootstrap.sh --stage promote-ssh-key` (write `new_priv` to `soleur-ssh-bridge/prd`, verify SHA-256 readback, shred local `new_priv`).
- [ ] **5.4** Run overlap canaries proving BOTH `web-1` and `web-2` auth: `apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun` (`target_login_ok target=jump` + `target=web-2`), `jump-dial-probe.yml`, and `workspaces-luks-verify.yml`.
- [ ] **5.5** Run `g1b-ssh-trio-bootstrap.sh --stage delete-tier-a` and verify `0` SSH trio stems remain in `soleur/prd_terraform`.

## Phase 4: PR-D — Stage C Key Shrink, `trio-baseline.tsv` `@stems` Widening & ADR/C4 Closure

- [ ] **6.1** Shrink `local.ci_ssh_public_keys = ["<new_pub>"]` in `ci-ssh-key.tf` (flips `local.ci_ssh_pubkey` to `new_pub`), remove both converged `removed {}` blocks, remove the 3 retired `-target=` lines and `INTENDED_DESTROYS` entry, and reset `cloud-init-user-data-size.test.ts:385`.
- [ ] **6.2** Widen `tests/scripts/trio-baseline.tsv` `@stems` to all 6 stems, add additive-only `Widen-stems:` T6 + T4 onboarding + narrow `cf-tunnel-ssh-bridge` `tier-b` arm in `test-trio-baseline-census.sh`, regenerate baseline rows, and verify `check-deploy-channel-absent-prd-terraform.test.sh` + `deploy-channel-absent-check.test.sh`.
- [ ] **6.3** Update `ADR-241` (G1b entry + `Widen-stems:` marker; D2 stays `proposed`, D10 stays `adopting`), `ADR-320` (eviction record), `model.c4` + `scripts/regenerate-c4-model.sh` (`c4-count-parity.test.sh` + `c4-{code-syntax,render}.test.ts`), and `infra-credential-tiers-8209.md`; route brief CLO Art. 33 reachability-only check.
- [ ] **6.4** Review, merge PR-D, and verify push-apply Stage 2 removes `old_pub` from both `web-1` and `web-2`.

## Stage O-SSH-3: Bastion Rebake, Negative Probe, Shred & Close `#10582` (Typed Go-Ahead Required)

- [ ] **7.1** Run 2-step `apply-web-platform-infra.yml -f apply_target=bastion-host-replace` (`plan_only=true` -> `plan_only=false` with `REPLACE-bastion@<sha>`, approved on `web-platform-infra-apply`, C2 `clear`) to rebake `soleur-bastion` onto `[new_pub]`.
- [ ] **7.2** Run `g1b-ssh-trio-bootstrap.sh --stage verify-old-rejected` proving fingerprint-verified retained `old_priv` returns `Permission denied (publickey)` on `web-1` and `web-2`, then `shred -u` retained `old_priv`; verify CF Access post-expiry rejection / vendor attestation after overlap expires.
- [ ] **7.3** Verify `jump-dial-probe.yml --ref main -f arm=via-web-2`, `workspaces-luks-verify.yml --ref main`, and `scheduled-terraform-drift.yml::deploy-channel-absent-check` pass green on `main`, then close `#10582`.
