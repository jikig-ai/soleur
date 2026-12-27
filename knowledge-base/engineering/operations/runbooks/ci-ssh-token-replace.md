---
category: infrastructure
tags: [cloudflare, service-token, ssh, retired]
date: 2026-12-14
status: retired
---

# Runbook — `ci-ssh-token-replace` (RETIRED)

> **RETIRED (#10582 G1b PR-C, ADR-241 D10, ADR-320).** The `apply_target=ci-ssh-token-replace` workflow job and
> `apps/web-platform/infra/scripts/sync-ci-ssh-access-token.sh` were retired when
> `cloudflare_zero_trust_access_service_token.ci_ssh` was evicted from Tier-A-readable Terraform state
> (`removed { destroy = false }`) and moved exclusively into Tier-B `soleur-ssh-bridge/prd`.

## Replacement Procedure

- **Rotate or recover the `ci_ssh` Cloudflare Access service token (`CI_SSH_ACCESS_TOKEN_ID` / `CI_SSH_ACCESS_TOKEN_SECRET`):**
  Follow [cloudflare-service-token-rotation.md §`ci_ssh` Service Token (`--target ci-ssh`)](cloudflare-service-token-rotation.md#ci_ssh-service-token---target-ci-ssh-10582)
  using `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret`.
- **Rotate the CI SSH ED25519 keypair (`DEPLOY_SSH_PRIVATE_KEY`):**
  Follow [ci-ssh-key-rotation.md](ci-ssh-key-rotation.md).
- **Do NOT re-declare `cloudflare_zero_trust_access_service_token.ci_ssh` in Terraform or run `-replace` on it:**
  Doing so mints a brand-new token outside Doppler and breaks the SSH bridge. `check-cloudflare-token-drift.test.sh` (W9)
  and `test-deploy-access-token-forget.sh` pin this retirement.
