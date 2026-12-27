# Tasks: Bump `cloudflared` pin to `2026.12.0` and refresh provenance sidecar (`#14782`)

Plan: `knowledge-base/project/plans/2026-12-27-chore-bump-cloudflared-pin-2026-12-2-plan.md`
Decisions: `knowledge-base/project/specs/feat-one-shot-14782-cloudflared-pin-2026-12-2/decision-challenges.md`

## Phase 1: Verification & Follow-Up Tracking

- [x] 1.1 Re-verify real `2026.12.0` release asset checksums live via `curl -sSfL <url> | sha256sum` before editing any file (AC2):
  - `cloudflared-linux-amd64` → confirm `55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef`
  - `cloudflared-linux-amd64.deb` → confirm `463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d`
- [x] 1.2 File the dedicated tracked follow-up issue per CTO ruling T4 (`gh issue create --label domain/engineering --label priority/p2-medium --label type/chore --milestone "Post-MVP / Later"`) for conditional `api.cftunnel.com:443` bastion egress (`bastion-egress.sh` / `lib/bastion-lint.py` / `bastion.test.sh` / `bastion-runcmd-rehearsal.test.sh`) + `cloudflared 2026.12.2+` upgrade before `2027-01-17` (AC8). Record the created issue number for Step 2.5 (`#14823`).

## Phase 2: Core Implementation (Exact §Bump Procedure Order)

- [x] 2.1 Rotate `## Previous known-good pin` FIRST in `apps/web-platform/infra/cloudflared.provenance.md` to `2026.10.4` (`ae5e8add7884b0531d66bbca4570d1de491ff6da51e4ebe7eb160cdf241d9e42`, superseded `2026-12-27`), keeping `(2026.10.4)` as the FIRST parenthesized `X.Y.Z` in that section.
- [x] 2.2 Update all 13 concrete `.github/workflows/` pin pairs across 11 workflows to `2026.12.0` + binary sha256 `55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef` (keep double quotes; canonical env pair in `apply-web-platform-infra.yml` assigned exactly once):
  - [x] 2.2.1 Env pairs (6): `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/apply-deploy-pipeline-fix.yml`, `.github/workflows/git-data-cutover.yml`, `.github/workflows/jump-dial-probe.yml`, `.github/workflows/workspaces-luks-cutover.yml`, `.github/workflows/workspaces-luks-verify.yml`
  - [x] 2.2.2 Call-site literal pairs (7): `.github/workflows/apply-web-platform-infra.yml`, `.github/workflows/build-inngest-bootstrap-image.yml`, `.github/workflows/build-inngest-config-bundle.yml`, `.github/workflows/iron-proxy-image-mirror.yml` (2 sites), `.github/workflows/registry-zot-inventory.yml`, `.github/workflows/reusable-release.yml`
- [x] 2.3 Update both composite actions (`.github/actions/cf-tunnel-ssh-bridge/action.yml` and `.github/actions/cf-tunnel-registry-bridge/action.yml`): `e.g. 2026.12.0` input description claims AND inline `# 2026.12.0 (Go 1.27.4)` comments (keep `unset GODEBUG ...` and `cloudflared access tcp` flags untouched).
- [x] 2.4 Update both `apps/web-platform/infra/` `.deb` install pairs to `2026.12.0` + `.deb` sha256 `463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d`:
  - [x] 2.4.1 `apps/web-platform/infra/cloud-init.yml` (`CLOUDFLARED_VERSION` + `CLOUDFLARED_SHA256`, no trailing comments/spaces)
  - [x] 2.4.2 `apps/web-platform/infra/bastion-cloud-init.yml` (`/usr/local/sbin/bastion-connector.sh install 2026.12.0 <deb-sha256> > $D 2>&1 || _emit ...`, single spaces, single line)
- [x] 2.5 Re-stamp `apps/web-platform/infra/cloudflared.provenance.md` (header table `Pinned version` = `**2026.12.0**`, `Upstream release date` = `2026-12-03T15:00:24Z`, `Capture date (UTC)` = `**2026-12-27**` with exact single spaces around `|`; intro `13 sites in 11 workflows: 6 env-form pairs + 7 call-site literals`; Go `1.27.4` preserving positive `Go >= 1.24` / `X25519MLKEM768` / `TUNNEL_POST_QUANTUM=true`; `## Current pin` tag, both hashes, both URLs; `## Holdback: 2026.12.2+ (TUN-11732)` AFTER `## Previous known-good pin` linking the Task 1.2 issue; `## Version-scoped claim register` rows).
- [x] 2.6 Update active config-describing prose followers per CTO ruling T3:
  - [x] 2.6.1 `.github/workflows/scheduled-inngest-health.yml` remediation prose (`CLOUDFLARED_VERSION="2026.12.0"`)
  - [x] 2.6.2 `scripts/encryption-posture-ledger.json` `enforced_at` strings on `web-2 cloudflared connector` and `bastion cloudflared connector` (`pinned cloudflared 2026.12.0 .deb`; leave `pqc_evidence` untouched)

## Phase 3: Verification & Ship Readiness

- [x] 3.1 Run core cloudflared pin, parity, and PQC gates (AC1, AC3, AC5):
  - `bash apps/web-platform/infra/cloudflared-pin-staleness.test.sh` (expect exit 0, `>= 19` passed)
  - `bash scripts/cloudflared-compliance-probe.sh` (expect `PINS_OK sites=50 version=2026.12.0 floor=2026.10.2 sha256=55a73f40dfac…`)
  - `bun test plugins/soleur/test/terraform-target-parity.test.ts`
  - `bash plugins/soleur/test/cloudflare-pqc-guard.test.sh`
  - `bun test plugins/soleur/test/workflow-file-size.test.ts`
- [x] 3.2 Run affected encryption-posture, census, token-drift, and bridge suites (AC5):
  - `python3 scripts/lint-encryption-posture.py`
  - `bash scripts/lint-encryption-posture.test.sh`
  - `bash plugins/soleur/test/pqc-provider-probe.test.sh`
  - `bash scripts/tunnel-connector-census.test.sh`
  - `bash scripts/check-cloudflare-token-drift.test.sh`
  - `bash .github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh`
- [x] 3.3 Run cloud-init budget, bastion, and host-coherence suites (AC6):
  - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` (~28s measured)
  - `bash apps/web-platform/infra/bastion.test.sh` (~2m24s measured, 477 assertions)
  - `bash tests/scripts/test-bastion-host-replace-workflow.sh`
  - `bash tests/scripts/test-host-image-coherence-preflight.sh`
- [x] 3.4 Run self-grep-safe residual checks (AC4):
  - `git grep -n "2026\.10\.4" -- .github/` (expect 0 hits)
  - `git grep -n "ae5e8add7884b0531d66bbca4570d1de491ff6da51e4ebe7eb160cdf241d9e42" -- .github/ apps/ scripts/` (expect ONLY `apps/web-platform/infra/cloudflared.provenance.md`)
  - `git grep -n "3d73cd9f085de5a947fce8a72d0acc34a6a18cb23f369549b1cd0efc51121e98" -- .github/ apps/ scripts/` (expect ONLY `apps/factory-runner/host/bootstrap.sh`)
- [ ] 3.5 Verify CI's required `test` check and `infra-validation.yml` (`deploy-script-tests (4/4)`) on the pushed head, and include `Closes #14782` plus the CTO T2/T4 host-replace, `#10835` bastion `user_data` drift, and `TUN-11732` follow-up notes in the PR body (AC7).
