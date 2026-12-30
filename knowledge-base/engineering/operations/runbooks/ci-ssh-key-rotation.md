---
category: infrastructure
tags: [ssh, key-rotation, tier-b, bastion, terraform, runbook]
date: 2026-12-14
---

# Runbook — CI SSH Key Rotation (`DEPLOY_SSH_PRIVATE_KEY`)

Canonical 3-stage zero-downtime rotation procedure for the CI SSH ED25519 keypair (#10582 G1b, ADR-241 D10, ADR-320, ADR-327).

The private half lives **only** in Tier-B Doppler (`soleur-ssh-bridge/prd:DEPLOY_SSH_PRIVATE_KEY`, never in Terraform state or Tier-A `soleur/prd_terraform`). The public halves live in `local.ci_ssh_public_keys` (`apps/web-platform/infra/ci-ssh-key.tf`) and are reconciled onto `web-1` and `web-2` by `terraform_data.root_authorized_keys` and `terraform_data.root_authorized_keys_web2` inside Stage 2 of `apply-web-platform-infra.yml`, while `soleur-bastion` bakes `local.ci_ssh_pubkey` (`local.ci_ssh_public_keys[0]`) at birth and rolls via `bastion-host-replace`.

## Preconditions & ADR-327 C2 Gate Order

Because `ci_key_rotation_gate` (`tests/scripts/lib/jump-holder-gate.sh`, C2) refuses any plan that changes `terraform_data.root_authorized_keys` or `terraform_data.root_authorized_keys_web2` while `local.jump_holder == "bastion"`, the required order is:

1. **Drain jump holder off `bastion`:** If `local.jump_holder == "bastion"`, merge the open standby drain PR (`local.jump_holder = "web-1"`) on the owner's typed go and wait until the holds of that return have ended ([bastion-host.md](bastion-host.md), "Returning the jump to web-1", which also has the checks before it), so `jump_holder_verdict` prints `clear`.
2. **Mint fresh ED25519 keypair locally (ADR-264 `tty-ack`):**

   ```bash
   bash apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh --stage mint-ssh-key
   # Review plan digest, then run --apply in your own terminal:
   bash apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh --stage mint-ssh-key --apply --plan-digest <digest>
   ```

   This writes `0600 ~/.local/state/soleur-rotation-10582/new_priv` (outside `/tmp`) and prints only the non-secret `new_pub` line.

## Stage A — Dual-Key Overlap PR

1. Update `local.ci_ssh_public_keys` in `apps/web-platform/infra/ci-ssh-key.tf` to `[old_pub, new_pub]` (index `0` stays `old_pub`, so `local.ci_ssh_pubkey` and `hcloud_server.bastion` have zero `user_data` drift).
2. Bump `SECRET_LENGTHS.ci_ssh_public_key_openssh` to `240` in `plugins/soleur/test/cloud-init-user-data-size.test.ts`.
3. Merge the PR and verify the post-merge `apply-web-platform-infra.yml` run reports:
   - `ssh_apply_skip=false`
   - `terraform_data.root_authorized_keys` (`web-1`) succeeded
   - `terraform_data.root_authorized_keys_web2` (`web-2`) succeeded
   The managed `# BEGIN SOLEUR-CI-SSH-KEYS` ... `# END SOLEUR-CI-SSH-KEYS` reconciler absorbs any legacy bare `old_pub`, verifies non-CI line `cksum` preservation, and writes `0600` atomically.

## Stage B — Promote `new_priv` & Live Overlap Canary

1. Run `--stage promote-ssh-key` (dry-run preview first, then `--apply` in your terminal; pass `G1B_SSH_CONFIG=<path>` if `~/.ssh/config` does not define `Host web-1` / `Host web-2`):

   ```bash
   G1B_SSH_CONFIG=<ssh-config-path> bash apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh --stage promote-ssh-key
   G1B_SSH_CONFIG=<ssh-config-path> bash apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh --stage promote-ssh-key --apply --plan-digest <digest>
   ```

   This retains `0600` `old_priv` + SHA-256 fingerprint, probes `new_priv` against **both** `web-1` and `web-2`, writes `new_priv` to `soleur-ssh-bridge/prd:DEPLOY_SSH_PRIVATE_KEY` with SHA-256 readback, and shreds local `new_priv`.
2. **Rollback if live canaries fail:** restore `soleur-ssh-bridge/prd:DEPLOY_SSH_PRIVATE_KEY` via stdin redirect from retained `old_priv` (never `$(cat ...)` — argv leaks and strips the trailing PEM newline; `old_pub` stays authorized on `web-1`, `web-2`, and `soleur-bastion` throughout Stage A):

   ```bash
   ( set +x; doppler secrets set DEPLOY_SSH_PRIVATE_KEY --silent --no-interactive -p soleur-ssh-bridge -c prd < ~/.local/state/soleur-rotation-10582/old_priv >/dev/null 2>&1 )
   ```

3. Dispatch live overlap canaries on `main` (explicit operator go-ahead per prod write) and verify all three pass:
   - `gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun -f reason='CI SSH key rotation Stage B overlap canary (#10582)'` (`target_login_ok` on both `web-1` and `web-2`)
   - `gh workflow run jump-dial-probe.yml --ref main`
   - `gh workflow run workspaces-luks-verify.yml --ref main`

## Stage C — Key Shrink PR, Bastion Rebake & Negative Probe

1. Shrink `local.ci_ssh_public_keys` in `apps/web-platform/infra/ci-ssh-key.tf` to `[new_pub]` (flips `local.ci_ssh_pubkey` to `new_pub`), reset `SECRET_LENGTHS.ci_ssh_public_key_openssh` to `120`, and update `R11_CISSH_SHA256` in `apps/web-platform/infra/bastion.test.sh` to the new comment-stripped slice hash (so the future flip-back to `local.jump_holder = "bastion"` passes R11).
2. Merge the PR and verify Stage 2 reconciles `/root/.ssh/authorized_keys` on both `web-1` and `web-2` (removing `old_pub`).
3. Rebake `soleur-bastion` via two-run `bastion-host-replace` (`plan_only=true` -> `plan_only=false` with `REPLACE-bastion@<exact-sha>`, approved on `web-platform-infra-apply`, C2 `clear`; see [bastion-host.md](bastion-host.md)).
4. Run `--stage verify-old-rejected` (dry-run preview first, then `--apply` in your terminal; pass `G1B_SSH_CONFIG=<path>` if needed) to prove fingerprint-verified retained `old_priv` receives `Permission denied (publickey)` on both `web-1` and `web-2`, then automatically `shred -u` retained `old_priv`:

   ```bash
   G1B_SSH_CONFIG=<ssh-config-path> bash apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh --stage verify-old-rejected
   G1B_SSH_CONFIG=<ssh-config-path> bash apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh --stage verify-old-rejected --apply --plan-digest <digest>
   ```

5. Verify `jump-dial-probe.yml --ref main -f arm=via-web-2` and `workspaces-luks-verify.yml --ref main` pass green.
6. Flip `local.jump_holder` back to `"bastion"` if it was drained in Precondition 1: a new standby PR must exist first, and the merge is the owner's typed go ([bastion-host.md](bastion-host.md), "Returning the jump to web-1") (after confirming `R11_CISSH_SHA256` in `apps/web-platform/infra/bastion.test.sh` matches the `[new_pub]` slice).
