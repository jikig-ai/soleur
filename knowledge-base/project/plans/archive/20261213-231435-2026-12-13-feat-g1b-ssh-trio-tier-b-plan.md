---
title: "G1b: move the SSH trio to Tier B, and add its names to the trio census (#9294)"
type: feat
date: 2026-12-13
slug: feat-g1b-ssh-trio-tier-b
branch: feat-g1b-ssh-trio-tier-b-10582
issue: 10582
closes: 10582
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# G1b: move the SSH trio to Tier B, and add its names to the trio census (#9294)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

Move the SSH bridge credential trio (`DEPLOY_SSH_PRIVATE_KEY` / `tls_private_key.ci_ssh`, `CI_SSH_ACCESS_TOKEN_ID`, and `CI_SSH_ACCESS_TOKEN_SECRET`, consumed by `.github/actions/cf-tunnel-ssh-bridge/action.yml`) out of Tier-A branch-reachable storage (`soleur/prd_terraform` and Tier-A-readable `soleur-terraform-state/web-platform/terraform.tfstate`) into a dedicated narrow Tier-B `main`-only carrier (`soleur-ssh-bridge/prd` + GitHub Environment `ssh-bridge`), evict both underlying Terraform-minted secrets from Tier-A-readable state per ADR-320, rotate all three credentials using zero-downtime overlap now that G1 (`#9294`) is closed and the freeze is lifted, and add their names to `TIER_B_NAMES` and `tests/scripts/trio-baseline.tsv`. Closing `#10582` satisfies ADR-241 D10 gate **G1b**, unblocking the remaining `#8609` gate chain (G2 `#9295`, G3 closure rotation, G4 probes, and ADR-241 D2/D10 acceptance).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — applies only if web-platform Next.js app code is touched; this plan touches infra/CI/shell/TypeScript test suites under `plugins/soleur/test/` only)

## Problem Statement

Today, all three credentials required to open a root SSH session through Cloudflare Access onto production hosts (`web-1`, `web-2`, and jump to `git-data`) are reachable from any branch workflow in the public `jikig-ai/soleur` repository:

1. **Tier-A Doppler exposure:** `DEPLOY_SSH_PRIVATE_KEY`, `CI_SSH_ACCESS_TOKEN_ID`, and `CI_SSH_ACCESS_TOKEN_SECRET` all reside in `soleur/prd_terraform` (verified live `2026-12-13` via `doppler secrets --only-names`), readable by branch-nameable repo secrets (`DOPPLER_TOKEN`, `DOPPLER_TOKEN_WEB_ARM`).
2. **Tier-A Terraform state exposure (ADR-320):** `tls_private_key.ci_ssh` (`apps/web-platform/infra/ci-ssh-key.tf:70-72`) and `cloudflare_zero_trust_access_service_token.ci_ssh` (`apps/web-platform/infra/tunnel.tf:289-298`, plus sensitive root outputs at `tunnel.tf:444-452`) persist the private key and client secret in `soleur-terraform-state/web-platform/terraform.tfstate`, which Tier-A `AWS_*` keys in `prd_terraform` can read. Rotating either secret while it stays in `web-platform/terraform.tfstate` does not repair exposure.
3. **Non-Tier-B bridge callers:** Four of the nine current workflow jobs calling `.github/actions/cf-tunnel-ssh-bridge/action.yml` (ten after splitting `workspaces-luks-cutover.yml::cutover`) do not declare a literal Tier-B `environment:` (`jump-dial-probe.yml::probe`, `workspaces-luks-verify.yml::verify`, `workspaces-luks-cutover.yml::preflight`, and `workspaces-luks-cutover.yml::cutover` which uses an expression `environment:` resolving to `''` on dry-runs).
4. **Incomplete census enforcement:** The SSH trio names are absent from `TIER_B_NAMES` (`tests/scripts/test-infra-privileged-tier-census.sh:218-222`), `G1l` (literal Tier-B environment gate), and `tests/scripts/trio-baseline.tsv` `@stems` (which also drives twice-daily `scripts/check-deploy-channel-absent-prd-terraform.sh`).

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs verified via `gh` (`2026-12-13`, `origin/main` at `c66735c511`):**
  - `#9294` (G1 webhook trio): `CLOSED` (`2026-12-13`, PR `#14095`, commit `1773d13d2b`). Non-overlapping rotation window is open; freeze lifted.
  - `#10582` (G1b SSH trio): `OPEN` (re-evaluation trigger fired when `#9294` closed). Collision precheck: `SOLEUR_COLLISION exit=0 prs=none foreign=none`.
  - `#8609` (epic / ADR-241 D2 & D10): `OPEN`, gated on `#10582` (G1b), `#9295` (G2), G3, and G4.
  - `#9295` (G2 — no branch-nameable Doppler token writes `soleur/prd`): `OPEN`. Re-verified live `2026-12-13` and ruled by CTO Item 6 (see Parallel G2 Status below).
  - `#12867` (web-1 retirement step 3 / bastion): `OPEN`. Live state: `local.jump_holder = "web-1"` (`apps/web-platform/infra/tunnel.tf:41`); `soleur-bastion` (`10.0.1.70`) exists and bakes `jump_authorized_key = local.ci_ssh_pubkey`, guarded by C2 `ci_key_rotation_gate`.
  - `#13102` and `#13805` (non-gating `trio-baseline.tsv` `tier-a` fuse `2027-01-31`): `OPEN`, untouched by G1b.
  - `#13969` (keyward): zero overlap with `ci_ssh` / `cf-tunnel-ssh-bridge`.
- **Live Doppler & GitHub metadata verified (`2026-12-13`, names/access/timestamps only — zero secret values read):**
  - `soleur/prd_terraform` holds `CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`, `DEPLOY_SSH_PRIVATE_KEY`.
  - All 6 existing Tier-B GitHub environments (`deploy-channel`, `infra-privileged`, `inngest-cutover`, `web-platform-infra-apply`, `workspaces-luks-cutover`, `key-rotate-approval`) have `custom_branch_policies: true`, `protected_branches: false`, and `branch_pattern: "main"` only.
  - `apply-web-platform-infra.yml` measured `474,352` bytes against `APPLY_WEB_PLATFORM_INFRA_CEILING_BYTES = 488_000` (`13,648` B headroom before retiring `ci_ssh_token_replace`, which frees another ~14 KB).
- **ADR corpus checked:** ADR-241 (D1–D11 + 2026-10-15 `#10376` G1b miss + 2026-12-13 `#14095` G1 closure), ADR-320 (Terraform-minted secrets must not land in Tier-A-readable state — names `tls_private_key.ci_ssh` as debt owned by `#10582`), ADR-327 (bastion `soleur-jump` + C2 `ci_key_rotation_gate` + 32,768 B `user_data` cap), ADR-154 (rejects `doppler_secret` with `ignore_changes` for Access tokens; requires 3-way bridge liveness gate and Stage 1 / Stage 2 split), ADR-220, ADR-237, ADR-317, ADR-114, ADR-166.

### Property List (Phase 0.6b)

1. **P1 (Branch isolation):** No workflow on a non-`main` branch (and no Tier-A Doppler token or repo-level GitHub secret) can read `DEPLOY_SSH_PRIVATE_KEY`, `CI_SSH_ACCESS_TOKEN_ID`, or `CI_SSH_ACCESS_TOKEN_SECRET`.
2. **P2 (State isolation — ADR-320):** Neither `DEPLOY_SSH_PRIVATE_KEY` nor `CI_SSH_ACCESS_TOKEN_SECRET` is stored as a resource attribute or output in Tier-A-readable `soleur-terraform-state/web-platform/terraform.tfstate`.
3. **P3 (Least privilege — ADR-241 D11):** Read-only/probe bridge callers (`jump-dial-probe`, `workspaces-luks-verify`, `workspaces-luks-cutover::preflight`, `workspaces-luks-cutover::cutover_dry_run`) receive only the SSH trio (`soleur-ssh-bridge/prd`) and never receive `HCLOUD_TOKEN` read/write, `TF_STATE_AWS_*`, or `GITHUB_INFRA_APP_*`.
4. **P4 (Zero-downtime rotation & invalidation):** All three SSH trio credentials are rotated after Tier-A eviction via staged overlap (new credential accepted before old is retired), verified live on `web-1`, `web-2`, and `soleur-bastion`, with prior credentials proven rejected/absent.
5. **P5 (Continuous guard enforcement):** `TIER_B_NAMES` (`G1g`), `G1l` (literal Tier-B environment gate), Guard 7 (empty carrier container), C2 (`ci_key_rotation_gate`), `deploy-policy-gate`, and `tests/scripts/trio-baseline.tsv` (`@stems`, automatically enrolling all 6 stems in twice-daily `check-deploy-channel-absent-prd-terraform.sh` and `sweep-followthroughs.sh`) fail closed against regressions without redding `main` mid-migration.

### Cut List (Phase 0.6b)

- **Privileged-bucket Terraform root for `ci_ssh` (`soleur-terraform-state-privileged`)** -> P2 -> **Cut** (Ruled by CTO agent, 2026-12-13, Item 3): out-of-Terraform minting + committed `local.ci_ssh_public_keys` and `local.ci_ssh_service_token_ids` satisfies ADR-320 Decision 2(a) with zero secrets in any Terraform state and avoids a new TF root + cross-root plumbing.
- **Sibling `ssh-trio-baseline.tsv` file / `@absent_stems` schema** -> P5 -> **Cut** (Ruled by CTO agent, 2026-12-13, Item 5): keeping ONE unified `tests/scripts/trio-baseline.tsv` and widening `@stems` in PR-D (after Tier-A deletion) satisfies `#10582` directly and reuses `check-deploy-channel-absent-prd-terraform.sh` and `sweep-followthroughs.sh` with zero duplicate harness.
- **Dual-key `%{ for ... }` template loop in `bastion-cloud-init.yml` or variable rename in `cloud-init.yml`** -> P4 -> **Cut** (Ruled by CTO agent, 2026-12-13, Item 4(b) + Plan Review Mechanical): `local.jump_holder = "web-1"` today and `bastion.test.sh` forbids `%{ for ... }` directives; keeping single-key `local.ci_ssh_pubkey` on bastion (set to `local.ci_ssh_public_keys[0]` during PR-C so bastion has zero `user_data` drift until PR-D shrinks to `[new_pub]`) and keeping `cloud-init.yml` byte-unchanged via `ci_ssh_public_key_openssh = join("\n  - ", local.ci_ssh_public_keys)` in `server.tf:552` preserves tight `user_data` headroom and avoids breaking 5 existing template suites.
- **Calling `./.github/actions/infra-credentials` inside `cf-tunnel-ssh-bridge`** -> P1/P3 -> **Cut** (Ruled by CTO agent, 2026-12-13, Item 1): violates `G8b` (composite actions forbidden from calling `infra-credentials`; max 1 loader step per job) and `G8i` (`git-data-cutover.yml::wipe` pre-loader step order). Direct hardened reads inside `cf-tunnel-ssh-bridge/action.yml` satisfy both invariants.
- **Retaining `apply-web-platform-infra.yml::ci_ssh_token_replace` and `sync-ci-ssh-access-token.sh`** -> P4 -> **Cut** (Ruled by CTO agent, 2026-12-13, Item 3): zero-overlap `-replace` is superseded by native Cloudflare `/rotate` via `cf-access-deploy-token-mint.sh --target ci-ssh`, reclaiming ~14 KB in `apply-web-platform-infra.yml`.

### Key Codebase Paths & Institutional Learnings

- **Action & workflows:** `.github/actions/cf-tunnel-ssh-bridge/action.yml`, `.github/workflows/{apply-deploy-pipeline-fix,apply-web-platform-infra,git-data-cutover,jump-dial-probe,workspaces-luks-cutover,workspaces-luks-verify,scheduled-terraform-drift}.yml`.
- **Terraform & scripts:** `apps/web-platform/infra/{ci-ssh-key.tf,tunnel.tf,deploy-channel-environment.tf,server.tf,cloud-init.yml,bastion.tf,bastion-cloud-init.yml}`, `apps/web-platform/infra/scripts/{cf-access-deploy-token-mint.sh,sync-ci-ssh-access-token.sh}`, `scripts/{check-cloudflare-token-drift.sh,check-deploy-channel-absent-prd-terraform.sh,sweep-followthroughs.sh,derive-app-domain-base.sh}`.
- **Guards & tests:** `tests/scripts/{test-infra-privileged-tier-census.sh,test-trio-baseline-census.sh,trio-baseline.tsv,test-deploy-access-token-forget.sh,test-jump-holder-gate.sh}`, `tests/scripts/lib/{destroy-guard-filter-web-platform.jq,deploy-policy-gate.sh,jump-holder-gate.sh}`, `apps/web-platform/infra/{web-host-provisioner-parity.test.sh,workspaces-luks-cutover-workflow.test.sh,workspaces-luks-header.test.sh,bastion.test.sh}`, `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl`, `plugins/soleur/test/{terraform-target-parity.test.ts,cloud-init-user-data-size.test.ts,workflow-file-size.test.ts}`.
- **Applicable learnings:**
  - `2026-09-30-isolating-a-secret-onto-a-host-is-bounded-by-every-channel-that-can-change-the-host.md` (enumerate every channel + keyless triggers).
  - `2026-12-06-key-custody-is-every-copy-not-the-disk.md` (evict state + Doppler + host copies).
  - `2026-12-01-a-narrower-credential-load-inherited-a-gate-that-needed-the-broad-one.md` (reverse-census check on narrow callers).
  - `2026-12-11-a-negative-probe-must-prove-the-key-it-sends-is-the-key-it-claims.md` (fingerprint-bind retained old key before negative probe + shred).
  - `2026-12-12-close-loader-residual-routes-and-guard-lexer-confinement.md` (`G8i` closed allowlist, `G8j` `unset TAR_OPTIONS`, `/proc/self/environ` refusal).
  - `2026-11-29-the-mutant-text-that-proved-my-fix-was-itself-a-credential-read-to-the-census.md` (de-shape test mutants so they do not trip `trio-baseline.tsv`).
  - `2026-12-12-jump-flip-preflight-kex-token-and-plan-discoverability-waiver.md` (preserve `cf-tunnel-ssh-bridge` `kex=` log grammar; do not add unnecessary `credentials_required` to `discoverability_test`).

## Open Code-Review Overlap

1 open code-review scope-out touches a file in this plan:

- `#2197` (*refactor(billing): SubscriptionStatus type + hoist single-instance throttle doc + Sentry breadcrumb UUID policy*) mentions `apps/web-platform/infra/server.tf`. **Disposition: Acknowledge** — unrelated billing/Sentry concern; G1b only updates `server.tf`'s `ci_ssh_public_keys` cloud-init input and `RUNNING-WEB-2 DELIVERY CENSUS` comment, leaving `#2197` open for its own cycle.

## Hypotheses (Network-Outage Checklist — Phase 1.4)

`#10582` matches the `SSH` trigger (`hr-ssh-diagnosis-verify-firewall`), so all four layers are explicitly checked in L3 -> L7 order. Because G1b is a planned credential-tier migration rather than a live outage, each layer records a concrete live-health verification artifact rather than proposing service-layer repairs:

1. **L3 — Firewall allow-list:** Opt-out justified by healthy live CI bridge egress — `.github/workflows/workspaces-luks-verify.yml` run `49153647345` (`2026-12-13T19:30:38Z`, `conclusion: success`, head `74021b7e80`) and `.github/workflows/jump-dial-probe.yml` run `48910818094` (`2026-12-12T01:08:51Z`, `conclusion: success`, head `ee465b718d`) both established SSH over Cloudflare Tunnel without L3 firewall drops.
2. **L3 — DNS / routing (`ssh.<APP_DOMAIN_BASE>`):** Opt-out justified by the same two green CI bridge runs (`49153647345` and `48910818094`), confirming Cloudflare Tunnel DNS and origin routing to `local.jump_holder = "web-1"` are healthy.
3. **L7 — TLS / Cloudflare Access proxy layer:** Opt-out justified by run `49153647345`'s passing `cf-tunnel-ssh-bridge` final step (`Gate — CF Access must still admit the ci_ssh credential`), confirming Cloudflare Access currently admits `CI_SSH_ACCESS_TOKEN_*`.
4. **L7 — Application layer (`sshd` on `web-1` / `web-2` / `soleur-bastion`):** Opt-out justified by runs `49153647345` and `48910818094`, confirming `sshd` accepts `DEPLOY_SSH_PRIVATE_KEY` today; any future rotation failure during G1b execution MUST diagnose L3 firewall/DNS and CF Access admission before touching `sshd`.

## Proposed Solution & CTO Binding Rulings

All five architectural forks for G1b (`#10582`) and the parallel G2 (`#9295`) check were routed to `soleur:engineering:cto` (`hr-technical-fork-is-not-an-operator-question`):

1. **Narrow D11 carrier & direct hardened bridge load** (*Ruled by CTO agent, 2026-12-13, Item 1*):
   - Create narrow Doppler project `soleur-ssh-bridge` (`prd` environment, empty Terraform container with `prevent_destroy = true`, Guard 7 enforced) + `main`-only, zero-reviewer GitHub Environment `ssh-bridge` carrying `DOPPLER_TOKEN_SSH_BRIDGE` (also seeded into `infra-privileged`, `web-platform-infra-apply`, and `workspaces-luks-cutover` — the four environments whose jobs invoke `cf-tunnel-ssh-bridge` or `check-cloudflare-token-drift.sh`).
   - `.github/actions/cf-tunnel-ssh-bridge/action.yml` reads the SSH trio directly from `soleur-ssh-bridge/prd` via a required `doppler-token-ssh-bridge` input (`secrets.DOPPLER_TOKEN_SSH_BRIDGE`, zero `prd_terraform` fallback), hardened with `/proc/self/environ` steering-var refusal, isolated `mktemp -d` `HOME`/`DOPPLER_CONFIG_DIR`, CR/LF validation, `ssh-keygen -y` verification, and `scripts/derive-app-domain-base.sh` (replacing the stray `APP_DOMAIN_BASE` `prd_terraform` read at `action.yml:341`). Keep `doppler-token` optional and used only in Terraform mode for `scripts/lib/doppler-read.sh tf console`.
   - Replace unpinned `DopplerHQ/cli-action` in `jump-dial-probe.yml`, `workspaces-luks-verify.yml`, and `workspaces-luks-cutover.yml` with pinned Doppler CLI `3.75.3` + `unset TAR_OPTIONS` immediately before `tar` (`G8j`).
   - *Dissent noted:* Direct reads in `cf-tunnel-ssh-bridge/action.yml` create a second hardened Doppler-loading surface alongside `infra-credentials/action.yml`; mitigated by pinning steering-env refusal and `soleur-ssh-bridge/prd` in `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh`.
2. **Literal Tier-B split for `workspaces-luks-cutover.yml`** (*Ruled by CTO agent, 2026-12-13, Item 2*):
   - Bind `preflight` to literal `environment: ssh-bridge`.
   - Split `cutover` into two mutually-exclusive jobs: `cutover_dry_run` (`if: inputs.dry_run && !inputs.clean_stray && !inputs.rollback`, literal `environment: ssh-bridge`, hardcoded `DRY_RUN=1`, `ROLLBACK=0`, `CLEAN_STRAY=0` + runtime input assertion) and `cutover_apply` (`if: !inputs.dry_run || inputs.clean_stray || inputs.rollback`, literal `environment: workspaces-luks-cutover` with 1 required reviewer).
   - *Dissent noted:* Duplicates ~150 lines of bridge/run boilerplate across the two jobs; shared logic stays in `workspaces-cutover.sh` and structural tests pin both jobs across all 8 boolean input triples.
3. **Out-of-Terraform ADR-320 state eviction for BOTH secrets** (*Ruled by CTO agent, 2026-12-13, Item 3*):
   - **`cloudflare_zero_trust_access_service_token.ci_ssh`:** `removed { lifecycle { destroy = false } }` in `tunnel.tf` (retaining `-target=` in `apply-web-platform-infra.yml` per `G4b`), delete outputs `ci_ssh_access_service_token_client_{id,secret}`, commit single-line `local.ci_ssh_service_token_ids = ["<live-uuid>"]` + UUID precondition, extend `deploy-policy-gate.sh` and `destroy-guard-filter-web-platform.jq`, parameterize `cf-access-deploy-token-mint.sh` with `--target deploy|ci-ssh` (default `deploy`; `--target ci-ssh` targets `soleur-ssh-bridge/prd` via native Cloudflare `/rotate`), and retire `apply-web-platform-infra.yml::ci_ssh_token_replace`, its `apply_target` option, its post-apply Tier-A sync step, and `sync-ci-ssh-access-token.sh`.
   - **`tls_private_key.ci_ssh`:** mint ED25519 out-of-Terraform stored only in `soleur-ssh-bridge/prd`, add `removed { from = tls_private_key.ci_ssh; lifecycle { destroy = false } }` in `ci-ssh-key.tf` (with `-target=tls_private_key.ci_ssh` per `G4b`), destroy `doppler_secret.deploy_ssh_private_key` in PR-C (`INTENDED_DESTROYS` + `-target=doppler_secret.deploy_ssh_private_key` + `[ack-destroy]`), and commit `local.ci_ssh_public_keys` (1–2 ED25519 public keys with strict regex/count/distinctness preconditions).
   - *Dissent noted:* Shifts future SSH key minting to a tested helper/runbook (`ssh-keygen -t ed25519` into `mktemp -d`, `umask 077`, stdin pipe to `doppler secrets set`, sha256 readback, `shred -u`).
4. **Host key delivery (`web-1` + `web-2` twin, single-key bastion, C2 evolution)** (*Ruled by CTO agent, 2026-12-13, Item 4; refined by Plan Review*):
   - Reconcile `/root/.ssh/authorized_keys` on both `web-1` (`terraform_data.root_authorized_keys`) and `web-2` (new `terraform_data.root_authorized_keys_web2` twin) over the SSH bridge (`private_key = var.ci_ssh_private_key`, `agent = var.ci_ssh_private_key == null`) via a shared `local` fail-closed managed marker block (`# BEGIN SOLEUR-CI-SSH-KEYS` ... `# END SOLEUR-CI-SSH-KEYS`) that refuses symlinks, deduplicates legacy bare occurrences of `local.ci_ssh_public_keys` during Stage A (`[old_pub, new_pub]`), verifies non-CI line preservation by `cksum`, and cleanly deletes `old_pub` at Stage C (`[new_pub]`). Keep `cloud-init.yml` byte-unchanged and pass `ci_ssh_public_key_openssh = join("\n  - ", local.ci_ssh_public_keys)` in `server.tf:552` for birth parity (zero `%{ for }` parser changes or suite breaks).
   - Keep single-key `jump_authorized_key = local.ci_ssh_pubkey` on `soleur-bastion`, defined as `local.ci_ssh_public_keys[0]` (stays `old_pub` during PR-C and O-SSH-2 so `hcloud_server.bastion` has **zero** `user_data` drift, flipping to `new_pub` when PR-D shrinks `local.ci_ssh_public_keys = ["<new_pub>"]`). Rebake bastion at Stage O-SSH-3 via the 2-run `apply-web-platform-infra.yml -f apply_target=bastion-host-replace` flow (`plan_only=true` -> `plan_only=false` with `REPLACE-bastion@<sha>`, reviewer-gated on `web-platform-infra-apply`, while `local.jump_holder = "web-1"`, C2 `clear`).
   - Evolve C2 (`tests/scripts/lib/jump-holder-gate.sh` + `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl`) in PR-C to guard both `root_authorized_keys` and `root_authorized_keys_web2` (retaining `tls_private_key.ci_ssh` and `doppler_secret.deploy_ssh_private_key` in `keysel` as defense-in-depth).
   - *Dissent noted:* CI now modifies `/root/.ssh/authorized_keys` on `web-1`/`web-2`; mitigated by committed `locals` (no `TF_VAR_` override), ED25519/count `[1..2]` preconditions, and non-CI `cksum` preservation assertion.
5. **4-PR + 3-staged-bootstrap sequence & unified `trio-baseline.tsv`** (*Ruled by CTO agent, 2026-12-13, Item 5*):
   - Tighten `TIER_B_NAMES` (`G1g`), `G1l`, and `DOPPLER_TOKEN_SSH_BRIDGE` binding guard in **PR-B** (immediately upon consumer cutover).
   - Keep ONE unified `tests/scripts/trio-baseline.tsv` and widen `@stems` to all 6 stems in **PR-D** (immediately after Tier-A deletion in Stage O-SSH-2, so twice-daily `check-deploy-channel-absent-prd-terraform.sh` never reds mid-migration), via an additive-only `Widen-stems:` clause in `test-trio-baseline-census.sh` T6 + narrow verified `tier-b` classification for `.github/actions/cf-tunnel-ssh-bridge/action.yml`.

### Parallel G2 (`#9295`) Check — CTO Item 6 Ruling

Re-verified live `2026-12-13` across all 11 Doppler projects, `/v3/me` for `prd_terraform` tokens, all-project workplace-token prefix scan, and all paginated GitHub repo/environment secrets (`Ruled by CTO agent, 2026-12-13, Item 6`):

- **`#9295` can close in parallel with G1b planning/work**, NOT before two small prerequisites finish: (1) filing ONE standalone P2 `type/security` issue for `workspaces-luks-marker-write` (`DOPPLER_TOKEN_WORKSPACES_LUKS_MARKER`, `apps/web-platform/infra/workspaces-luks-fresh-boot.tf:138-160`), and (2) refreshing the 2-minute Doppler dashboard Workplace > Tokens read (last checked `2026-10-15`) to confirm no unlisted personal/CLI/service-account/SCIM token was added.
- `#8609` remains gated on `#10582` (G1b), `#9295` (G2), G3 closure rotation, and G4 probes.

## Technical Approach & Implementation Phases

### Phase 1 — PR-A: Narrow Carrier Containers, Guard 7, and Mint/Rotate Tooling (Inert at Merge)

- **Deliverables:**
  1. Create `apps/web-platform/infra/ssh-bridge-environment.tf` declaring `doppler_project.ssh_bridge` (`soleur-ssh-bridge`, description <= 255 bytes, `prevent_destroy = true`), `doppler_environment.ssh_bridge_prd` (`prd`, `project = doppler_project.ssh_bridge.name`, `prevent_destroy = true`), `github_repository_environment.ssh_bridge` (`ssh-bridge`, `custom_branch_policies = true`, `protected_branches = false`, zero reviewers), and `github_repository_environment_deployment_policy.ssh_bridge_main` (`environment = github_repository_environment.ssh_bridge.environment`, `branch_pattern = "main"` — MUST reference the resource attribute, never a literal string, per `terraform-target-parity.test.ts:4561-4565, 4743-4756`). Zero `doppler_secret`, `doppler_service_token`, `data "doppler_*"`, or `github_actions_*_secret` blocks.
  2. Add the 4 container `-target=` lines to Stage 1 of `.github/workflows/apply-web-platform-infra.yml`.
  3. Extend `tests/scripts/test-infra-privileged-tier-census.sh`: add `"soleur-ssh-bridge"` to `G7_PROJECTS` and `G7K_PROJECTS`, add `G7_SSH_SEED` (mirroring `G7_DC_SEED` for `ssh[-_]bridge|DOPPLER_TOKEN_SSH_BRIDGE`), add `"ssh-bridge"` to `TIER_B_ENVIRONMENTS` and `G7_ENV_OK`, add `"DOPPLER_TOKEN_SSH_BRIDGE"` to `ENV_SECRETS`.
  4. Parameterize `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh` with `--target deploy|ci-ssh` (default `deploy`; `--target ci-ssh` accepts `--rotate-secret` only — refuses unused first-mint path — reads `CF_API_TOKEN_ACCESS_ROTATE` from `soleur-infra-privileged/prd`, writes `CI_SSH_ACCESS_TOKEN_ID` / `CI_SSH_ACCESS_TOKEN_SECRET` ONLY to single-holder `soleur-ssh-bridge/prd`, captures pre-POST SHA-256 of `CURRENT_SECRET` in memory/local state without printing it so single-holder `rotate_recovery()` detects whether `soleur-ssh-bridge/prd` changed on timeout/readback-fail without nonexistent `$other` compare/restore branches, and preserves `scripts/lib/bearer-curl.sh` + pre-POST same-value Doppler write probe), plus unit tests in `cf-access-deploy-token-mint.test.sh` / `cf-access-deploy-token-rotate.test.sh`.
  5. Add a staged `soleur:operator-bootstrap` script (`apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh`, sourcing `plugins/soleur/scripts/lib/operator-script.sh` `# SOLEUR-GENERATED-OPERATOR-SCRIPT v2`) with stages `--stage seed | mint-ssh-key | promote-ssh-key | delete-tier-a | verify-old-rejected` (no duplicate `--stage rotate` wrapper over `cf-access-deploy-token-mint.sh`; `--stage seed` is idempotent on partial `gh secret set` failure without minting duplicate tokens; `--stage mint-ssh-key` stores `new_priv` in `0700 ~/.local/state/soleur-rotation-10582/` — never `/tmp` `tmpfs` — and verifies `ssh-keygen -y` matches `local.ci_ssh_public_keys[1]`; `--stage promote-ssh-key` requires retained `old_priv`, checks PR-C Stage 2 `ssh_apply_skip=false`, probes `new_priv` auth on both `web-1` and `web-2` before writing Doppler, and shreds `new_priv` right after Doppler SHA-256 readback; `--stage verify-old-rejected` binds retained `old_priv` by SHA-256 fingerprint before negative probe + `shred -u`).
- **Success criteria:** All census, parity, lint, and unit suites green; push-apply creates the 4 bare resources on `main`; zero live workflow behavior changed.

### Stage O-SSH-1 (Staged Bootstrap — Between PR-A and PR-B)

Executed by the agent via `apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh --stage seed` after explicit per-command typed go-ahead:
1. Verify live GitHub API branch policy on `ssh-bridge` (`custom_branch_policies: true`, `branch: main` only).
2. Hash-equal copy live `DEPLOY_SSH_PRIVATE_KEY`, `CI_SSH_ACCESS_TOKEN_ID`, and `CI_SSH_ACCESS_TOKEN_SECRET` from `soleur/prd_terraform` into `soleur-ssh-bridge/prd` (verified by SHA-256 equality without printing values or digests).
3. Mint read-only Doppler service token `ssh-bridge-read` on `soleur-ssh-bridge/prd` and store it via `gh secret set DOPPLER_TOKEN_SSH_BRIDGE --env <env>` on the 4 environments: `ssh-bridge`, `infra-privileged`, `web-platform-infra-apply`, and `workspaces-luks-cutover`.

### Phase 2 — PR-B: Bridge & Caller Cutover + Tighten `TIER_B_NAMES` (`G1g`) & `G1l`

- **Deliverables:**
  1. Update `.github/actions/cf-tunnel-ssh-bridge/action.yml`:
     - Add required `doppler-token-ssh-bridge` input; keep `doppler-token` optional (Terraform mode `tf console` only — add a fail-closed check in Step 4 `:306` refusing empty `DOPPLER_TOKEN` when `SERVER_IP_INPUT` is empty).
     - Pull `CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`, and `DEPLOY_SSH_PRIVATE_KEY` strictly from `-p soleur-ssh-bridge -c prd` (zero `prd_terraform` fallback), hardened with `/proc/self/environ` steering-var refusal, isolated `mktemp -d` `HOME`/`DOPPLER_CONFIG_DIR` (`EXIT` cleanup), `DOPPLER_ENABLE_VERSION_CHECK=false` (set inside the `run:` script body after `/proc/self/environ` refusal, NEVER in step `env:`, per `G8i:3742-3743`), CR/LF validation, and `ssh-keygen -y` validation.
     - Preserve `G8i` invariants (zero `uses:` steps, `shell: bash`, step `env:` `DOPPLER_*` restricted to `DOPPLER_TOKEN`, `DOPPLER_PROJECT`, `DOPPLER_CONFIG`) and exact `holder=... kex=... jump_up_stderr=` log grammar (`jump-flip-preflight.sh` / `jump-dial.sh` parity).
     - Switch **BOTH** `scripts/check-cloudflare-token-drift.sh --only CI_SSH_ACCESS_TOKEN` steps (`Jump up-check` `:416-451` AND `Gate` `:635-659`) to `DOPPLER_TOKEN: ${{ inputs.doppler-token-ssh-bridge }}`, `DOPPLER_PROJECT: soleur-ssh-bridge`, `DOPPLER_CONFIG: prd`, and update BOTH `::error::ci_ssh_access_denied` remedies (`:466`, `:682`) from `ci-ssh-token-replace` to `cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret` / `cloudflare-service-token-rotation.md`.
     - Replace Step 5's `doppler secrets get APP_DOMAIN_BASE` (`action.yml:341`) with `scripts/derive-app-domain-base.sh`.
  2. Cut over all **10** bridge call sites across the 6 workflows to pass `doppler-token-ssh-bridge: ${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}`:
     - `apply-deploy-pipeline-fix.yml::apply` (`infra-privileged`), `apply-web-platform-infra.yml::apply` (`infra-privileged`), `apply-web-platform-infra.yml::vector_redeliver` (`web-platform-infra-apply`), `git-data-cutover.yml::cutover` & `wipe` (`web-platform-infra-apply`; update `G8I_ALLOWED_PRE_DOPPLER_ENV` at `:3448` + `git-data-cutover-access.test.sh` if adding `DOPPLER_TOKEN_SSH_BRIDGE_PRESENT` to `cutover`'s precheck).
     - `jump-dial-probe.yml::probe` -> add literal `environment: ssh-bridge` + pinned Doppler CLI `3.75.3` with `unset TAR_OPTIONS` (`G8j`).
     - `workspaces-luks-verify.yml::verify` -> add literal `environment: ssh-bridge` + pinned Doppler CLI `3.75.3` with `unset TAR_OPTIONS` (`G8j`); drop dead `DOPPLER_TOKEN_CHECK` (`:175-186`) relying on bridge fail-closed input check.
     - `workspaces-luks-cutover.yml` -> bind `preflight` to literal `environment: ssh-bridge`; split `cutover` into `cutover_dry_run` (`environment: ssh-bridge`, hardcoded `DRY_RUN=1`/`ROLLBACK=0`/`CLEAN_STRAY=0` + runtime input assertion) and `cutover_apply` (`environment: workspaces-luks-cutover`); pin Doppler CLI `3.75.3` with `unset TAR_OPTIONS` (`G8j`).
  3. Update `apply-web-platform-infra.yml::apply`:
     - Delete BOTH the post-apply `Sync CF Access CI-SSH service token to Doppler` step (`:996-1022`) AND the now-orphaned `Verify DOPPLER_TOKEN_WRITE present` step (`id: doppler_write_check`, `:983-995`), narrowing `terraform-target-parity.test.ts:8904-8907` and `:9097-9106` (`:9101` and `:9102`) in PR-B.
     - Switch `Check CI-SSH token presence` (`id: ssh_token_gate`, `:1070-1105`) AND its reachability discriminator (`:1091`) to `-p soleur-ssh-bridge -c prd` via `secrets.DOPPLER_TOKEN_SSH_BRIDGE`, updating diagnostic/summary lines (`:1102, 1220, 1373`) while preserving `ssh_apply_skip`/`ssh_skip_cause` parity (`terraform-target-parity.test.ts:783-843`).
  4. Update `scheduled-terraform-drift.yml::drift-check` (`infra-privileged`):
     - Add a dedicated `id: ssh_token_drift` step (`if: matrix.directory == 'apps/web-platform/infra'`, `continue-on-error: true`, `DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}`, `DOPPLER_PROJECT: soleur-ssh-bridge`, `DOPPLER_CONFIG: prd`, ensuring `DOPPLER_TOKEN_MAP` is unset to avoid `exit 2` mode ambiguity) wired into the existing email, issue-filer, `Enforce token-drift result` (`always()`), and Sentry check-in reporters (preserving `token-drift-workflow-causes.test.sh:200-204`'s single invocation inside `id: token_drift` and `terraform-drift-step-order.test.sh`). Update `:1235-1238` remedy text from `ci-ssh-token-replace` to `cf-access-deploy-token-mint.sh --target ci-ssh`.
  5. **Tighten census immediately in PR-B (`tests/scripts/test-infra-privileged-tier-census.sh`):**
     - Add `SSH_BRIDGE_TRIO_NAMES` (`CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`, `DEPLOY_SSH_PRIVATE_KEY`) to `TIER_B_NAMES` (`G1g`) AND **extend `G1g` to also walk `runs.steps` of every composite action under `.github/actions/**/action.y*ml` (excluding `LOADER_REL`)**.
     - Widen `G1l` to cover all 6 trio secrets AND add a `G1j-ssh` / `G8h-ssh` invariant (cross-checked against raw regex `uses:\s*\./\.github/actions/cf-tunnel-ssh-bridge`) requiring every bridge caller AND every `secrets.DOPPLER_TOKEN_SSH_BRIDGE` site to declare a **literal** Tier-B `environment:` (`"${{" not in str(j.env_raw)`, no `''` arm) and restrict `secrets.DOPPLER_TOKEN_SSH_BRIDGE` exclusively to `cf-tunnel-ssh-bridge` `with:` inputs, `apply-web-platform-infra.yml::apply` `ssh_token_gate`, and `scheduled-terraform-drift.yml::drift-check` `ssh_token_drift`.
     - Verify `G8i` (`git-data-cutover.yml::wipe` pre-loader audit) and `G8j` (`unset TAR_OPTIONS`) pass cleanly with zero stale allowlist entries.
  6. Update `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` (including `:711` remedy string + steering-env refusal + empty TF-mode `doppler-token` refusal), `scripts/check-cloudflare-token-drift.test.sh:2064` (`W7_N` `9 -> 10`), `apps/web-platform/infra/{workspaces-luks-cutover-workflow,workspaces-luks-header,workspaces-luks-verify-workflow,git-data-cutover-access}.test.sh`, `plugins/soleur/test/{terraform-target-parity.test.ts,token-drift-workflow-causes.test.sh,terraform-drift-step-order.test.sh}`.
- **Post-merge verification (before PR-C):** Do NOT dispatch `ci_ssh_token_replace` between PR-B and PR-C (it still targets `prd_terraform` until PR-C retires it). Run `jump-dial-probe.yml` and `workspaces-luks-verify.yml` on `main` and confirm both succeed reading strictly from `soleur-ssh-bridge/prd`.

### Phase 3 — PR-C: ADR-320 State Eviction, Stage A Dual-Key Overlap, Retire `ci_ssh_token_replace`, and C2 Evolution

*(Prerequisite: fresh ED25519 keypair `new_pub` / `new_priv` minted via `g1b-ssh-trio-bootstrap.sh --stage mint-ssh-key` into `0700 ~/.local/state/soleur-rotation-10582/` so `new_pub` is known for `local.ci_ssh_public_keys = [old_pub, new_pub]` without putting `new_priv` in git, Terraform, or `/tmp` `tmpfs`. If `new_priv` is ever lost before O-SSH-2, mint a fresh pair and ship PR-C2 updating `local.ci_ssh_public_keys = [old_pub, new_pub_2]` before running O-SSH-2.)*

- **Deliverables:**
  1. **`apps/web-platform/infra/tunnel.tf`:**
     - Replace `resource "cloudflare_zero_trust_access_service_token" "ci_ssh"` with `removed { from = cloudflare_zero_trust_access_service_token.ci_ssh; lifecycle { destroy = false } }` (keeping `-target=cloudflare_zero_trust_access_service_token.ci_ssh` in `apply-web-platform-infra.yml` per `G4b`).
     - Delete outputs `ci_ssh_access_service_token_client_id` and `ci_ssh_access_service_token_client_secret` (`tunnel.tf:444-452`).
     - Add single-line `local.ci_ssh_service_token_ids = ["<live-uuid>"]` and wire `cloudflare_zero_trust_access_policy.ci_ssh_service_token` to `local.ci_ssh_service_token_ids` with non-empty / `[1..2]` / distinct / non-nil UUID `lifecycle { precondition }`.
  2. **`apps/web-platform/infra/ci-ssh-key.tf`:**
     - Replace `resource "tls_private_key" "ci_ssh"` with `removed { from = tls_private_key.ci_ssh; lifecycle { destroy = false } }` (keeping `-target=tls_private_key.ci_ssh` per `G4b`).
     - Delete `resource "doppler_secret" "deploy_ssh_private_key"` (claim `"doppler_secret.deploy_ssh_private_key"` in `INTENDED_DESTROYS["apps/web-platform/infra"]` in `test-infra-privileged-tier-census.sh:1594`, keep `-target=doppler_secret.deploy_ssh_private_key` per `G4c`, include own-line `[ack-destroy]` in PR-C merge commit).
     - Add `local.ci_ssh_public_keys = ["<old_pub>", "<new_pub>"]` (Stage A dual-key overlap) and `local.ci_ssh_pubkey = local.ci_ssh_public_keys[0]` (stays `old_pub` during PR-C and O-SSH-2 so `hcloud_server.bastion` has zero `user_data` drift until PR-D shrinks to `["<new_pub>"]`). Repoint `output "ci_ssh_public_key_openssh"` (`ci-ssh-key.tf:129-132`) from `tls_private_key.ci_ssh.public_key_openssh` to `local.ci_ssh_pubkey`.
     - Rewrite `terraform_data.root_authorized_keys` (`web-1`) and add `terraform_data.root_authorized_keys_web2` (`web-2`, `local.web_2_ssh_host_key`, `%RAND%` `script_path`, `timeout = "5m"`) sharing ONE `local` reconciler script (zero `\blocal\.` tokens inside inline strings/heredocs per `bridgeApplyViolations` at `terraform-target-parity.test.ts:13307-13356`), using `private_key = var.ci_ssh_private_key` + `agent = var.ci_ssh_private_key == null` and the fail-closed managed marker-block reconciler (`# BEGIN SOLEUR-CI-SSH-KEYS` ... `# END SOLEUR-CI-SSH-KEYS`, refuses symlinks, deduplicates legacy bare occurrences of keys in `local.ci_ssh_public_keys`, verifies non-CI line `cksum` preservation, `chmod 600`, atomic `mv`).
  3. **`apps/web-platform/infra/server.tf` (keep `cloud-init.yml` untouched):** Set `ci_ssh_public_key_openssh = join("\n  - ", local.ci_ssh_public_keys)` in `server.tf:552` (renders 1 or 2 valid YAML list items into `cloud-init.yml:43-44` with zero template edits, zero `%{ for }` parser changes, and zero breakage across the 5 existing `cloud-init.yml` test suites). Bump `SECRET_LENGTHS.ci_ssh_public_key_openssh` to `240` in `plugins/soleur/test/cloud-init-user-data-size.test.ts:385` during Stage A, and update `server.tf`'s `RUNNING-WEB-2 DELIVERY CENSUS` comment.
  4. **`.github/workflows/apply-web-platform-infra.yml`:**
     - Add `-target=terraform_data.root_authorized_keys` and `-target=terraform_data.root_authorized_keys_web2` to the **post-bridge SSH Stage 2** `-target=` list (per ADR-154 Guard 1).
     - Retire the `ci_ssh_token_replace` job (`:5840-6175`), its `apply_target` choice (`:164`), AND its `apply_target.description` mentions (`:104, 107`, per `terraform-target-parity.test.ts:8535-8536`), reclaiming ~14 KB.
     - Extend the post-apply stale-output observer (`Report deploy-token outputs left in state`) to also report any lingering `ci_ssh_access_service_token_client_(id|secret)` outputs in R2 state.
     - Delete `apps/web-platform/infra/scripts/sync-ci-ssh-access-token.sh` and `sync-ci-ssh-access-token.test.sh` (and remove from `scripts/test-all.sh` / registry lists).
  5. **Policy, Destroy-Guard, C2, TS Test Pins, and Runbook Updates:**
     - Extend `tests/scripts/lib/deploy-policy-gate.sh` (parse `ci_ssh_service_token_ids`, enforce `1 <= length <= 2`, distinctness, non-nil UUIDs, pass `--argjson ci_ssh_ids`), `tests/scripts/lib/destroy-guard-filter-web-platform.jq` (set `access_policy_refs` for `ci_ssh_service_token` to `"local.ci_ssh_service_token_ids"`, allow `.deploy` and `.ci_ssh` forgets while blocking `.registry_push`, enforce exact `$ci_ssh_ids` equality and mirror `L798` plan-presence check for `ci_ssh_service_token`), and `tests/scripts/test-deploy-access-token-forget.sh` (`F7`).
     - Evolve C2 in `tests/scripts/lib/jump-holder-gate.sh` (`keysel` adds `terraform_data.root_authorized_keys_web2` alongside `root_authorized_keys`, retaining `tls_private_key.ci_ssh` and `doppler_secret.deploy_ssh_private_key` as defense-in-depth), `tests/scripts/test-jump-holder-gate.sh`, and `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl` (`c2_ci_ssh_key_address_pin`).
     - Update TypeScript & bash test pins: `plugins/soleur/test/terraform-target-parity.test.ts` (remove `"root_authorized_keys"` from `EXCLUSION_ALLOWLIST` `:221` AND `"terraform_data.root_authorized_keys"` from `OPERATOR_APPLIED_EXCLUSIONS` `:1455`; lower `graded.length >= 14 -> 13` at `:13481`; retire `ci_ssh_token_replace` suite at `:8831-8925` and add >=1 new `test(` pinning `root_authorized_keys{,_web2}` in Stage 2 so `TEST_FLOOR = 569` at `:189` holds), `plugins/soleur/test/stock-preflight-coverage.test.ts:110` (remove `"ci-ssh-token-replace"` from `EXCLUSION_ALLOWLIST`), `scripts/check-cloudflare-token-drift.test.sh:2082-2094` (`W9`), `scripts/cf-tunnel-liveness-gate-mutations.test.sh:231`, `apps/web-platform/infra/web-host-provisioner-parity.test.sh` (`EXT_RESIDENCE` + reconciler fixture suite).
     - Update runbooks: delete `## ci_ssh_token_replace` from `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md:807` (`workflow-file-size.test.ts:197` parity), update stale `ci-ssh-token-replace` remedies in `vector-redeliver.md` (`:67, 69, 151`) and `bastion-host.md` (`:577, 642`), convert `ci-ssh-token-replace.md` into a RETIRED tombstone pointing to `cloudflare-service-token-rotation.md` §`ci_ssh`, update `cloudflare-service-token-rotation.md` (single-holder `--target ci-ssh`, `ci_ssh` UUID for `/refresh`, absence-check routing), and create canonical `knowledge-base/engineering/operations/runbooks/ci-ssh-key-rotation.md`.
- **Post-merge gate & partial-failure recovery (before Stage O-SSH-2):** Verify PR-C's `apply-web-platform-infra.yml` run summary reports `SSH stage: ran` (`ssh_apply_skip=false`) AND both `terraform_data.root_authorized_keys` (`web-1`) and `terraform_data.root_authorized_keys_web2` (`web-2`) succeeded. If Stage 2 failed on one host or skipped, repair and re-run `apply-web-platform-infra.yml -f apply_target=manual-rerun` until both hosts converge before starting O-SSH-2. Reverting PR-C's `removed { destroy = false }` is unsafe; forward-fix only.

### Stage O-SSH-2 (Staged Bootstrap — Rotation & Tier-A Deletion Between PR-C and PR-D)

Executed after PR-C push-apply Stage 2 has verified `ssh_apply_skip=false` and both `web-1` and `web-2` carry `[old_pub, new_pub]` (explicit per-command typed go-ahead on every prod write):
1. **Retain old keys & verify `new_priv` pre-promotion:** Capture retained `old_priv` (`0600`) and its SHA-256 fingerprint while known-good in `0700 ~/.local/state/soleur-rotation-10582` (never printed in full), AND run a pre-promotion SSH auth check proving `new_priv` authenticates on **both** `web-1` and `web-2` before writing Doppler (refuse promotion if either rejects `new_priv`).
2. **Rotate CF Access token (detached `setsid nohup`):** Follow `cloudflare-service-token-rotation.md` steps 1–5: derive IPv4 + IPv6 `/64` egress via `api.cloudflare.com/cdn-cgi/trace`, interactively stage temporary `CF_API_TOKEN_ACCESS_ROTATE` via `read -rs` into `soleur-infra-privileged/prd` (no concurrent Tier-B dispatches), run `setsid nohup apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret --expires-at <overlap-expiry> --apply` (writes new secret to `soleur-ssh-bridge/prd`, verifies SHA-256 readback), and revoke `CF_API_TOKEN_ACCESS_ROTATE` in Cloudflare and Doppler before dispatching canaries.
3. **Promote new SSH private key:** Run `g1b-ssh-trio-bootstrap.sh --stage promote-ssh-key` (stdin pipe `new_priv` into `soleur-ssh-bridge/prd:DEPLOY_SSH_PRIVATE_KEY` + SHA-256 readback, then immediately `shred -u` local `new_priv`). *Rollback if Step 4 fails:* restore `soleur-ssh-bridge/prd:DEPLOY_SSH_PRIVATE_KEY` from retained `0600` `old_priv` (`old_pub` stays active on `web-1`, `web-2`, and `soleur-bastion` throughout Stage A).
4. **Live overlap canary (BOTH `web-1` AND `web-2` authenticated):** Dispatch `apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun` (Terraform-mode bridge positively logs `target_login_ok target=jump` AND `target_login_ok target=web-2` at `action.yml:580-594`), plus `jump-dial-probe.yml` and `workspaces-luks-verify.yml` on `main`. Confirm all three pass green with rotated Access secret and `new_priv`.
5. **Delete remaining Tier-A copies:** Run `g1b-ssh-trio-bootstrap.sh --stage delete-tier-a` to delete `CI_SSH_ACCESS_TOKEN_ID` and `CI_SSH_ACCESS_TOKEN_SECRET` from `soleur/prd_terraform` (`DEPLOY_SSH_PRIVATE_KEY` was already destroyed by PR-C), and verify zero SSH trio names remain via `doppler secrets --only-names --json -p soleur -c prd_terraform`.

### Phase 4 — PR-D: Stage C Key Shrink, `trio-baseline.tsv` `@stems` Widening, and ADR/C4 Closure

- **Deliverables:**
  1. Shrink `local.ci_ssh_public_keys = ["<new_pub>"]` in `apps/web-platform/infra/ci-ssh-key.tf` (which also flips `local.ci_ssh_pubkey = local.ci_ssh_public_keys[0]` to `new_pub` for `bastion.tf`; push-apply reconciles `/root/.ssh/authorized_keys` on both `web-1` and `web-2` using `new_priv`, deleting `old_pub` completely). Reset `SECRET_LENGTHS.ci_ssh_public_key_openssh` in `cloud-init-user-data-size.test.ts:385` back to 1-key length.
  2. Remove the two converged `removed {}` blocks (`cloudflare_zero_trust_access_service_token.ci_ssh`, `tls_private_key.ci_ssh`), remove the 3 retired `-target=` lines from `apply-web-platform-infra.yml`, and remove `"doppler_secret.deploy_ssh_private_key"` from `INTENDED_DESTROYS` in `test-infra-privileged-tier-census.sh`.
  3. **Widen `tests/scripts/trio-baseline.tsv` & `test-trio-baseline-census.sh`:**
     - Add reviewed additive-only `@stems` widening support in `test-trio-baseline-census.sh` T6 (permits strict-superset widening ONLY when ADR-241's diff contains `Widen-stems: <STEMS> ... Ruled by CTO agent`; keeps drop/rename mutants `m50`/`m51` RED) AND couple `T4` (`:1177-1202`) so initial-onboarding rows whose stem is in `added_stems` pass without a throwaway `@allow` precursor PR.
     - Add a narrow verified `tier-b` classification in `file_class()` for `.github/actions/cf-tunnel-ssh-bridge/action.yml` reusing `env_literal` + `ENVS` (contingent on every `doppler` read pinning `-p soleur-ssh-bridge -c prd` and every workflow caller declaring a literal Tier-B environment).
     - Widen `@stems` in `tests/scripts/trio-baseline.tsv` to all 6 stems (`WEBHOOK_DEPLOY_SECRET,CF_ACCESS_CLIENT_ID,CF_ACCESS_CLIENT_SECRET,CI_SSH_ACCESS_TOKEN_ID,CI_SSH_ACCESS_TOKEN_SECRET,DEPLOY_SSH_PRIVATE_KEY`) and regenerate baseline rows (automatically enrolling all 6 stems in twice-daily `check-deploy-channel-absent-prd-terraform.sh` and `sweep-followthroughs.sh`!). Verify `check-deploy-channel-absent-prd-terraform.test.sh` and `plugins/soleur/test/deploy-channel-absent-check.test.sh` pass with 6 stems.
  4. **ADR & C4 updates (Phase 2.10):**
     - Amend `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md` with the dated G1b (`#10582`) rotation/closure entry (including `Widen-stems:` marker; keeping D2 `proposed` and D10 `adopting` until G2/G3/G4 close `#8609`).
     - Update `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md` to record `tls_private_key.ci_ssh` and `cloudflare_zero_trust_access_service_token.ci_ssh` eviction from Tier-A-readable state (preserving ADR-320 status accuracy pending Decision 4's automated gate).
     - Update `knowledge-base/engineering/architecture/diagrams/model.c4` (`github -> tunnel`, `github -> doppler`, `github -> cloudflare`, `github -> gitDataStore`, `platform.infra.bastion`; brace-folding trio stems so generated `model.likec4.json` stays clean) and regenerate via `scripts/regenerate-c4-model.sh`.
     - Update `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (`## What the two tiers are` + consumer inventory including `jump-dial-probe.yml::probe`, `workspaces-luks-cutover.yml` split, `workspaces-luks-verify.yml`, and `ci_ssh_token_replace` RETIRED).

### Stage O-SSH-3 (Bastion Rebake, Negative Probe, Shred & Close `#10582`)

Executed promptly after PR-D merges and push-apply completes (note: there is a bounded `hcloud_server.bastion` `user_data` drift window between PR-D merge and Step 1 below; explicit per-command typed go-ahead on every prod write):
1. **Two-run bastion replace (ADR-327 `#12942`, while `local.jump_holder = "web-1"`, C2 `clear`):** Because `bastion-host-replace.yml` is `on: workflow_call` only, invoke via `apply-web-platform-infra.yml`:
   - Run 1 (plan): `gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=bastion-host-replace -f plan_only=true -f confirm=REPLACE-bastion -f expected_bastion_server_id=<live-id>` (approved on `web-platform-infra-apply`).
   - Run 2 (apply): `gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=bastion-host-replace -f plan_only=false -f confirm=REPLACE-bastion@<exact-sha> -f expected_bastion_server_id=<live-id>` (approved on `web-platform-infra-apply`), rebaking `soleur-bastion` with `[new_pub]` only and clearing `user_data` drift.
2. **Negative probe & shred:** Run `g1b-ssh-trio-bootstrap.sh --stage verify-old-rejected` (verifying retained `old_priv` SHA-256 fingerprint first) proving `old_priv` is **rejected** (`Permission denied (publickey)`) on both `web-1` and `web-2`, and immediately `shred -u` retained `old_priv` under `~/.local/state/soleur-rotation-10582`. Independently verify CF Access post-expiry rejection / vendor attestation once the `/rotate` overlap window expires, and shred any remaining temporary state.
3. **Final live probes & closure:** Verify `jump-dial-probe.yml --ref main -f arm=via-web-2`, `workspaces-luks-verify.yml --ref main`, and `scheduled-terraform-drift.yml::deploy-channel-absent-check` all pass green on `main`, then close `#10582`.

## User-Brand Impact

- **If this lands broken, the user experiences:** Production infrastructure applies (`apply-web-platform-infra.yml`), deploy-pipeline fixes (`apply-deploy-pipeline-fix.yml`), workspace LUKS / git-data recovery workflows (`workspaces-luks-cutover.yml`, `workspaces-luks-verify.yml`, `git-data-cutover.yml`), and break-glass SSH recovery (`jump-dial-probe.yml`, `scheduled-terraform-drift.yml`) lose reachability to `web-1`, `web-2`, and `git-data` — delaying incident recovery and infrastructure fixes for connected customer repositories. *(Note: standard app deploys use the G1 webhook channel `#9294` and stay independent during G1b's window.)*
- **If this leaks, the user's data and workflow are exposed via:** A branch workflow on the public `jikig-ai/soleur` repository reading `DEPLOY_SSH_PRIVATE_KEY` + `CI_SSH_ACCESS_TOKEN_{ID,SECRET}` from `soleur/prd_terraform` or Tier-A-readable `web-platform/terraform.tfstate` can authenticate through Cloudflare Access and open a root SSH session on `web-1`/`web-2`, reaching the live `soleur-ai` runtime GitHub App key (3 installations, 2 external customer repositories) and tenant workspace data.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single root compromise on `web-1` exposes external customers' connected GitHub repositories and workspace data before Design Partner #1 converts, which is existential to Segment B's core trust promise (*"You approve every change before it ships"*).
- **Required sign-offs & review gates:**
  - **CPO plan-time sign-off:** `APPROVED WITH CONDITIONS` (C1–C4 — see `## Domain Review`; all 4 conditions encoded into Phases 1–4 and O-SSH-1..O-SSH-3).
  - **Review-time conditional agent:** `soleur:engineering:review:user-impact-reviewer` MUST be invoked on each PR in the G1b series (handled by `soleur:review` conditional-agent block for `requires_cpo_signoff: true`).

## Infrastructure (IaC)

### Terraform changes

- **Existing root extended:** `apps/web-platform/infra/` (R2 remote backend `soleur-terraform-state`, key `web-platform/terraform.tfstate` — no new Terraform root created).
- **Providers & pins (zero lockfile changes):** `dopplerhq/doppler` `1.21.2`, `integrations/github` `6.12.1`, `cloudflare/cloudflare` `4.52.7`, `hashicorp/tls` `4.3.0`, `hetznercloud/hcloud` `1.63.0`, Terraform `>= 1.7` (CI `1.10.5`).
- **New file (PR-A):** `apps/web-platform/infra/ssh-bridge-environment.tf` — 4 container resources (`doppler_project.ssh_bridge`, `doppler_environment.ssh_bridge_prd` [both `prevent_destroy = true`], `github_repository_environment.ssh_bridge` [0 reviewers, `custom_branch_policies = true`, `protected_branches = false`], `github_repository_environment_deployment_policy.ssh_bridge_main` [`branch_pattern = "main"`]).
- **Modified files (PR-C / PR-D):** `apps/web-platform/infra/{tunnel.tf,ci-ssh-key.tf,server.tf}` (`cloud-init.yml` untouched) — `removed { lifecycle { destroy = false } }` on `cloudflare_zero_trust_access_service_token.ci_ssh` and `tls_private_key.ci_ssh`; intended destroy of `doppler_secret.deploy_ssh_private_key`; committed `local.ci_ssh_service_token_ids` and `local.ci_ssh_public_keys`; managed marker-block `terraform_data.root_authorized_keys` + `terraform_data.root_authorized_keys_web2`.
- **Sensitive variables:** ZERO new `TF_VAR_*` secrets added to Tier A (`variable "ci_ssh_private_key"` already exists at `variables.tf:688-693`, injected only in post-bridge Stage 2).

### Apply path

- **Web hosts (`web-1`, `web-2`):** Cloud-init + idempotent SSH reconciler (`terraform_data.root_authorized_keys` & `root_authorized_keys_web2`) over the CI SSH bridge during PR-C (`[old_pub, new_pub]`) and PR-D (`[new_pub]`). **No server `-replace`** on `web-1` (protected by `prevent_destroy = true` LUKS volume and `web-host-birth-gate.sh`) or `web-2`. Expected downtime: **0 seconds**.
- **Bastion (`soleur-bastion`):** Immutable 2-run `apply-web-platform-infra.yml -f apply_target=bastion-host-replace` (`plan_only=true` -> `plan_only=false`, reviewer-gated on `web-platform-infra-apply`) dispatched at Stage O-SSH-3 after PR-D merges (while `local.jump_holder = "web-1"`, C2 `clear`). Expected downtime on live `ssh.` traffic: **0 seconds** (nothing dials bastion yet).
- **CI `-target=` rules:** PR-A adds the 4 container targets to Stage 1; PR-C retains `-target=cloudflare_zero_trust_access_service_token.ci_ssh`, `-target=tls_private_key.ci_ssh` (`G4b`), and `-target=doppler_secret.deploy_ssh_private_key` (`G4c` + `INTENDED_DESTROYS` + `[ack-destroy]`), and adds `root_authorized_keys` + `root_authorized_keys_web2` to **Stage 2** (strictly after `./.github/actions/cf-tunnel-ssh-bridge` per ADR-154 Guard 1); PR-D removes the 3 retired targets and `INTENDED_DESTROYS` entry after state convergence.

### Host fan-out

| Fleet Host | Classification | Delivery Path & Rationale |
|---|---|---|
| `web-1` (`10.0.1.10`) | Primary (hot + birth) | Birth: `cloud-init.yml` (`join("\n  - ", local.ci_ssh_public_keys)`). Running host: `terraform_data.root_authorized_keys` over bridge (`host_key = local.web_1_ssh_host_key`, `%RAND%` `script_path`, `timeout = "5m"`). |
| `web-2` (`10.0.1.11`) | `twin` | Birth: `cloud-init.yml`. Running host: new `terraform_data.root_authorized_keys_web2` (`host_key = local.web_2_ssh_host_key`, `%RAND%` `script_path`, `timeout = "5m"`, public key only — zero `prd` secret material). Registered in `EXT_RESIDENCE` (`web-host-provisioner-parity.test.sh`) and `server.tf` `RUNNING-WEB-2 DELIVERY CENSUS`. |
| `soleur-bastion` (`10.0.1.70`) | `role-only` (immutable replace) | No SSH provisioner; bakes single-key `jump_authorized_key = local.ci_ssh_pubkey` via `bastion-cloud-init.yml` on 2-run `apply-web-platform-infra.yml -f apply_target=bastion-host-replace` at Stage O-SSH-3 (ADR-327). |
| `inngest` (`10.0.1.40`), `git-data` (`10.0.1.20`), `zot-registry` (`10.0.1.30`), `grok-dogfood` (`10.0.1.60`) | `role-only` (non-receiving) | Verified none reference `ci_ssh_pubkey` / `tls_private_key.ci_ssh`; they use `hcloud_ssh_key.default` (and `git-data` uses its own `tls_private_key.git_*` keys). |

### Distinctness / drift safeguards

- `local.ci_ssh_service_token_ids` and `local.ci_ssh_public_keys` are committed `locals` (never `variable`), preventing `TF_VAR_*` shadowing from `prd_terraform`.
- Strict `lifecycle { precondition }` blocks enforce UUID syntax / `[1..2]` count / non-nil on `ci_ssh_service_token_ids` and ED25519 syntax / `[1..2]` count / distinctness on `ci_ssh_public_keys`.
- `hcloud_server.web` has `ignore_changes = [user_data, ssh_keys, ...]` (zero spurious web replacement drift); `hcloud_server.bastion` has no `ignore_changes = [user_data]`, so `local.ci_ssh_pubkey = local.ci_ssh_public_keys[0]` stays `old_pub` across PR-C and O-SSH-2 (zero drift), flipping to `new_pub` in PR-D and cleared promptly by Stage O-SSH-3's 2-run `apply_target=bastion-host-replace`.
- R2 state (`soleur-terraform-state`) has no object versioning and deleted root outputs can linger across `-target=` applies; the post-apply observer in `apply-web-platform-infra.yml` warns on lingering `ci_ssh_access_service_token_client_*` outputs, and Stage O-SSH-2 rotation cryptographically deadens any prior state value.
- Cloud-init byte caps verified in CI via `plugins/soleur/test/cloud-init-user-data-size.test.ts` (`WEB_GZIP_BUDGET = 25_700`, `BASTION_GZIP_BUDGET = 31_800` / 32,768 B Hetzner cap).

### Vendor-tier reality check

- **Doppler Free/Developer tier:** 4-env/project cap makes separate project `soleur-ssh-bridge` (`prd` env) mandatory; unlimited projects supported (12th project in workplace, no upgrade needed); `description` <= 255 UTF-8 bytes (`lint-doppler-description-length.py`).
- **Cloudflare Zero Trust Free tier:** Supports up to 50 seats and multiple service tokens; native `POST /access/service_tokens/{id}/rotate` supports `--expires-at` overlap (`1h..30d`, proven in `#9294` `#14095`).
- **GitHub Environments (public repo):** Custom `main`-only deployment branch policies included at Free tier.

## Architecture Decision (ADR/C4)

### ADR

- **Amend `ADR-241`** (`knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`) in PR-D: record G1b (`#10582`) completion — narrow carrier `soleur-ssh-bridge/prd` + `ssh-bridge` env, out-of-Terraform eviction of both SSH credentials, rotation/invalidation evidence, and `Widen-stems: WEBHOOK_DEPLOY_SECRET,CF_ACCESS_CLIENT_ID,CF_ACCESS_CLIENT_SECRET,CI_SSH_ACCESS_TOKEN_ID,CI_SSH_ACCESS_TOKEN_SECRET,DEPLOY_SSH_PRIVATE_KEY — Ruled by CTO agent, 2026-12-13`. Keep D2 `proposed` and D10 `adopting` until G2 (`#9295`), G3, and G4 close `#8609`.
- **Update `ADR-320`** (`knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md`) in PR-D: record that `tls_private_key.ci_ssh` and `cloudflare_zero_trust_access_service_token.ci_ssh` have exited Tier-A-readable state, flipping ADR-320 status per its own graduation criteria.

### C4 views

All three C4 model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were read completely and `plugins/soleur/test/c4-count-parity.test.sh` passed `13/13` on baseline:

- **Already modeled (no new elements or `views.c4`/`spec.c4` edits needed):** Actors `founder`, `contributor`; external systems `github`, `cloudflare`, `doppler`; platform containers `platform.infra.tunnel`, `platform.infra.hetzner`, `platform.infra.bastion`, `platform.infra.gitDataStore`, `zotRegistry`.
- **In-scope `model.c4` edge updates (PR-D) + `scripts/regenerate-c4-model.sh`:**
  1. `github -> tunnel`: update SSH bridge description to reflect Tier-B `soleur-ssh-bridge/prd` delivery, `root_authorized_keys` + `root_authorized_keys_web2` marker-block reconcilers (adjusting the whole-root SSH provisioner count comment if changed), and retirement of `ci-ssh-token-replace` in favor of native `/rotate`.
  2. `github -> doppler`: add dedicated narrow D11 edge for `soleur-ssh-bridge/prd` (`ssh-bridge`, `infra-privileged`, `web-platform-infra-apply`, `workspaces-luks-cutover`) with brace-folded secret names so generated `model.likec4.json` never holds literal trio stems (matching Edge 4's `#9294` pattern).
  3. `github -> cloudflare`: note `tls_private_key.ci_ssh` and `cloudflare_zero_trust_access_service_token.ci_ssh` left `soleur-terraform-state/web-platform/terraform.tfstate` (ADR-320).
  4. `github -> gitDataStore` & `platform.infra.bastion`: verify prose accurately reflects committed `local.ci_ssh_public_keys` and Tier-B SSH bridge delivery.
  5. Re-run `plugins/soleur/test/c4-count-parity.test.sh` and `apps/web-platform/test/c4-{code-syntax,render}.test.ts`.

### Sequencing

ADR-241 / ADR-320 updates and C4 `model.c4` regeneration land in **PR-D** (once the Tier-B carrier, consumer cutover, state eviction, rotation, and Tier-A deletion are all live), so recorded architecture never claims a future state prematurely nor lags completion.

## Encryption Posture

```yaml
at_rest:
  - store: doppler.soleur-ssh-bridge/prd
    mechanism: provider-managed:Doppler-SOC2-Type-II-AES-256-GCM
    evidence: "Doppler Security & Trust Portal (https://trust.doppler.com/, SOC 2 Type II, AES-256-GCM at rest with AWS KMS envelope keys), retrieved_on: 2026-12-13; isolated project container declared in apps/web-platform/infra/ssh-bridge-environment.tf"
    defends_against: "Unauthorized physical disk access at Doppler storage layer and branch-workflow reads via Doppler project-level isolation (ADR-241 D3/D11)"
    does_not_defend: "Compromise of a main-only Tier-B GitHub Environment token (DOPPLER_TOKEN_SSH_BRIDGE) or workplace personal token (DOPPLER_TOKEN_TF)"
    disclosed_as: not-publicly-claimed
    live_verification: available
  - store: r2.soleur-terraform-state/web-platform/terraform.tfstate
    mechanism: provider-managed:Cloudflare-R2-AES-256-GCM-SSE
    evidence: "Cloudflare R2 Data Security docs (https://developers.cloudflare.com/r2/reference/data-security/, AES-256-GCM automatic server-side encryption), retrieved_on: 2026-12-13; tracked in scripts/encryption-posture-ledger.json"
    defends_against: "Physical storage media theft at Cloudflare R2; G1b additionally removes CI SSH private key and CF Access service token secret from this Tier-A-readable state object (ADR-320)"
    does_not_defend: "Tier-A readers holding read-only R2 keys for other non-evicted attributes in web-platform/terraform.tfstate (e.g. host keys tracked separately)"
    disclosed_as: not-publicly-claimed
    live_verification: available
in_transit:
  - connection: "github-actions (cf-tunnel-ssh-bridge) -> doppler api (soleur-ssh-bridge/prd)"
    enforced_at: ".github/actions/cf-tunnel-ssh-bridge/action.yml (hardened doppler CLI 3.75.3 pull steps with /proc/self/environ steering-var refusal)"
    tls: "HTTPS TLS 1.2+ (Doppler CLI pinned HTTPS client; HTTP/proxy/CA-override env vars refused fail-closed)"
    cert_verification: on
    does_not_defend: "Compromise of the GitHub Actions runner process itself or a leaked DOPPLER_TOKEN_SSH_BRIDGE environment secret"
    disclosed_as: not-publicly-claimed
  - connection: "github-actions (cf-tunnel-ssh-bridge) -> cloudflare-access (ssh.<APP_DOMAIN_BASE>) -> web-1/web-2/bastion sshd"
    enforced_at: ".github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh and write-known-hosts.sh (ADR-237 strict pinned host keys, StrictHostKeyChecking=yes)"
    tls: "HTTPS TLS 1.2+ (cloudflared access ssh with CF-Access-Client-Id/Secret headers) wrapping SSHv2 ED25519"
    cert_verification: on
    does_not_defend: "Compromise of a main-branch commit or a leaked Tier-B SSH private key + Access service token pair"
    disclosed_as: not-publicly-claimed
```

## Observability

```yaml
liveness_signal:
  what: "Twice-daily Cloudflare Access CI_SSH_ACCESS_TOKEN drift check, twice-daily deploy-channel/SSH trio absence check in soleur/prd_terraform, daily workspaces-luks-verify SSH bridge run, and on-demand jump-dial-probe"
  cadence: "twice-daily (scheduled-terraform-drift.yml) + daily 04:41 UTC (workspaces-luks-verify.yml)"
  alert_target: "Sentry cron monitors + GitHub Actions failure notification + operator email alert"
  configured_in: ".github/workflows/scheduled-terraform-drift.yml, .github/workflows/workspaces-luks-verify.yml, .github/actions/cf-tunnel-ssh-bridge/action.yml"

error_reporting:
  destination: "GitHub Actions step summaries + Sentry cron check-in (scheduled-terraform-drift, workspaces-luks-verify)"
  fail_loud: "cf-tunnel-ssh-bridge exits non-zero with 3-way classified verdict (ci_ssh_access_denied | ci_ssh_liveness_unverifiable | ci_ssh_liveness_unavailable) or doppler_cli_env_refused; check-deploy-channel-absent-prd-terraform.sh exits 1 with verdict=present"

failure_modes:
  - mode: "SSH trio secret re-introduced into Tier-A soleur/prd_terraform"
    detection: "Layer 1 (CI PR census G1g/G1l/trio-baseline) + Layer 2 (twice-daily scheduled-terraform-drift.yml::deploy-channel-absent-check scanning all 6 @stems in soleur/prd_terraform)"
    alert_route: "PR required check failure + Sentry/email drift alert on scheduled-terraform-drift.yml"
  - mode: "Rotated CI_SSH_ACCESS_TOKEN_SECRET rejected by Cloudflare Access or stale in soleur-ssh-bridge/prd"
    detection: "Layer 2 (cf-tunnel-ssh-bridge final liveness gate calling check-cloudflare-token-drift.sh --only CI_SSH_ACCESS_TOKEN + twice-daily scheduled-terraform-drift.yml)"
    alert_route: "Workflow step failure (ci_ssh_access_denied) + Sentry/email drift alert"
  - mode: "Rotated DEPLOY_SSH_PRIVATE_KEY rejected by web-1, web-2, or soleur-bastion sshd"
    detection: "Layer 2 (daily workspaces-luks-verify.yml + jump-dial-probe.yml kex= probe + apply-web-platform-infra.yml Stage 2 bridge)"
    alert_route: "Workflow failure + Sentry cron check-in miss on workspaces-luks-verify"
  - mode: "Non-Tier-B workflow or expression environment binds SSH trio or DOPPLER_TOKEN_SSH_BRIDGE"
    detection: "Layer 1 (CI required check test-infra-privileged-tier-census.sh G1g, G1l, G7, G8h-ssh, G8i, G8j + test-trio-baseline-census.sh)"
    alert_route: "PR required check failure blocking merge"
  - mode: "Unauthorized edit or forget of ci_ssh Cloudflare Access policy or bastion jump-holder key rotation while bastion holds jump"
    detection: "Layer 1 (apply-web-platform-infra.yml plan gates: deploy-policy-gate.sh + destroy-guard-filter-web-platform.jq + C2 jump-holder-gate.sh)"
    alert_route: "Apply job hard-halt before terraform apply executes"

logs:
  where: "GitHub Actions workflow run logs (structured verdict lines: verdict=, holder=, kex=, source=); Sentry cron check-ins"
  retention: "GitHub Actions 90 days; Sentry 30 days"

discoverability_test:
  command: "bash -c 'bash scripts/check-deploy-channel-absent-prd-terraform.sh --vocabulary >/dev/null && grep -q deploy-channel-absent-check .github/workflows/scheduled-terraform-drift.yml && grep -q CI_SSH_ACCESS_TOKEN .github/actions/cf-tunnel-ssh-bridge/action.yml && echo ok'"
  expected_output: "ok"
```

## Guard Contract

### Guard 1 — Narrow SSH Carrier & Binding Isolation (`G7` + `G8h-ssh` in `test-infra-privileged-tier-census.sh`)

**Property.** `soleur-ssh-bridge` carries zero Terraform-managed secrets/tokens, `ssh-bridge` enforces a `main`-only deployment branch policy, and `secrets.DOPPLER_TOKEN_SSH_BRIDGE` is bound only at the declared bridge/drift call sites inside literal Tier-B environments.

**Assembly.** Structural chokepoints across all `apps/web-platform/infra/*.tf`, `.tf.json`, and `.github/workflows/*.yml`: `G7_PROJECTS` (`test-infra-privileged-tier-census.sh:2125`), `G7K_PROJECTS` (`:2380`), `G7_SSH_SEED` (mirroring `G7_DC_SEED` at `:2201`), `TIER_B_ENVIRONMENTS` (`:223`), `ENV_SECRETS` (`:201`), and the `G8h-ssh` workflow AST walker over every `secrets.DOPPLER_TOKEN_SSH_BRIDGE` reference.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a `doppler_secret` or `doppler_service_token` block targeting `soleur-ssh-bridge` in any `.tf` file under `apps/web-platform/infra/` | RED |
| 2 | Drop `soleur-ssh-bridge` from `G7_PROJECTS` or zero out the `G8h-ssh` dispatch count (0 checked) | RED |
| 3 | Add a SECOND `secrets.DOPPLER_TOKEN_SSH_BRIDGE` reference in an unapproved workflow job after a compliant first job | RED |
| 4 | Remove `github_repository_environment_deployment_policy.ssh_bridge_main` or set `protected_branches = true` without `branch_pattern = "main"` | RED |
| 5 | Harness/must-PASS: add a compliant comment mentioning `ssh-bridge` in `ssh-bridge-environment.tf` (must PASS); comment out the `G7_SSH_SEED` assert in the test suite (suite mutation must RED) | PASS / RED |

### Guard 2 — SSH Trio Tier-B Enforcement (`TIER_B_NAMES` `G1g` + `G1l` + `G1j-ssh` + `G8i`/`G8j`)

**Property.** No workflow or composite step reads `DEPLOY_SSH_PRIVATE_KEY`, `CI_SSH_ACCESS_TOKEN_ID`, or `CI_SSH_ACCESS_TOKEN_SECRET` from `soleur/prd_terraform`, every workflow job naming them or invoking `./.github/actions/cf-tunnel-ssh-bridge` declares a literal Tier-B `environment:` (no `${{ }}` expression or `''` arm), and every bridge workflow preserves `G8i` pre-loader confinement and `G8j` `unset TAR_OPTIONS`.

**Assembly.** Structural chokepoints over `.github/workflows/*.yml` and `.github/actions/**/action.y*ml`: `TIER_B_NAMES` (`test-infra-privileged-tier-census.sh:218`), `G1g` (`:915-931`, extended to walk `runs.steps` of every composite action excluding `LOADER_REL`), `G1l` (`:1026-1065`), `G1j-ssh` / `G8h-ssh` (raw regex `uses:\s*\./\.github/actions/cf-tunnel-ssh-bridge` + `secrets.DOPPLER_TOKEN_SSH_BRIDGE` walker), `G8i` (`:3382-3745`), and `G8j` (`:3755-3796`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change `.github/actions/cf-tunnel-ssh-bridge/action.yml` to pass `-c prd_terraform` on `doppler secrets get DEPLOY_SSH_PRIVATE_KEY` | RED |
| 2 | Replace literal `environment: ssh-bridge` on `workspaces-luks-cutover.yml::cutover_dry_run` with a `${{ ... }}` expression or omit `environment:` | RED |
| 3 | Add a SECOND non-Tier-B job in `jump-dial-probe.yml` referencing `CI_SSH_ACCESS_TOKEN_ID` after the compliant `probe` job | RED |
| 4 | Drop `unset TAR_OPTIONS` from the line immediately preceding `tar` in `workspaces-luks-verify.yml` (`G8j`) or add a `uses:` step inside `cf-tunnel-ssh-bridge/action.yml` (`G8i`) | RED |
| 5 | Dispatch/Anchor: remove one of the 3 SSH names from `TIER_B_NAMES` (breaks floor/set-identity pin); must-PASS: add a compliant second `ssh-bridge` job with literal env and `unset TAR_OPTIONS` | RED / PASS |

### Guard 3 — Out-of-Terraform `ci_ssh` Access Policy & Destroy Guard (`deploy-policy-gate.sh` + `destroy-guard-filter-web-platform.jq`)

**Property.** `cloudflare_zero_trust_access_policy.ci_ssh_service_token` binds strictly to `1..2` non-nil UUIDs committed in `local.ci_ssh_service_token_ids`, and only `.deploy` and `.ci_ssh` Access service tokens may be forgotten while `.registry_push` forgets remain hard-blocked.

**Assembly.** Chokepoints executed before every `apply-web-platform-infra.yml` apply: `tests/scripts/lib/deploy-policy-gate.sh`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, and `tests/scripts/test-deploy-access-token-forget.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Plan a `forget` on `cloudflare_zero_trust_access_service_token.registry_push` | RED |
| 2 | Set `local.ci_ssh_service_token_ids` to `[]`, a nil UUID `00000000-0000-0000-0000-000000000000`, or 3 UUIDs | RED |
| 3 | Add a SECOND policy change targeting `ci_ssh_service_token` whose planned `service_token` list differs from committed `local.ci_ssh_service_token_ids` (without `[ack-deploy-policy]`) | RED |
| 4 | Dispatch/must-PASS: pass empty `--argjson ci_ssh_ids '[]'` (dispatch failure -> RED); plan a 2-UUID overlap `[live_uuid, second_uuid]` matching `local.ci_ssh_service_token_ids` (must PASS) | RED / PASS |

### Guard 4 — Bastion Jump-Holder Key-Rotation Gate (`C2` in `jump-holder-gate.sh`)

**Property.** No Terraform plan in `apps/web-platform/infra` may create, replace, delete, or forget `terraform_data.root_authorized_keys`, `terraform_data.root_authorized_keys_web2`, `tls_private_key.ci_ssh`, or `doppler_secret.deploy_ssh_private_key` unless `jump_holder_verdict` returns `clear` (committed and live `ssh.` jump holder is a web host, not `soleur-bastion`).

**Assembly.** Structural chokepoints: `keysel` in `tests/scripts/lib/jump-holder-gate.sh:68-73,266-276`, `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl:293-314`, and `tests/scripts/test-jump-holder-gate.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Plan a replace of `terraform_data.root_authorized_keys_web2` alone while `local.jump_holder = "bastion"` | RED |
| 2 | Re-introduce `tls_private_key.ci_ssh` or `doppler_secret.deploy_ssh_private_key` update while live `ssh.` points to bastion | RED |
| 3 | Add a SECOND `root_authorized_keys` change after a compliant no-op resource with `jump_holder = "bastion"` | RED |
| 4 | Dispatch/must-PASS: remove `root_authorized_keys_web2` from `keysel` (`test-jump-holder-gate.sh` fails RED); plan a replace of both `root_authorized_keys` + `root_authorized_keys_web2` when `local.jump_holder = "web-1"` and live `ssh.` points to `web-1` (must PASS) | RED / PASS |

### Guard 5 — Unified 6-Stem Trio Baseline & Continuous Absence Check (`trio-baseline.tsv` + `test-trio-baseline-census.sh` + `check-deploy-channel-absent-prd-terraform.sh`)

**Property.** After PR-D, every repository reference to all 6 Tier-B trio stems (webhook trio + SSH trio) is classified in `tests/scripts/trio-baseline.tsv`, `@stems` may never shrink or rename relative to merge-base, and twice-daily `check-deploy-channel-absent-prd-terraform.sh` fails RED if any of the 6 stems reappears in `soleur/prd_terraform`.

**Assembly.** Structural chokepoints: `tests/scripts/trio-baseline.tsv` `@stems`, `tests/scripts/test-trio-baseline-census.sh` (`STEMS`, `T6` merge-base check, `file_class()`), `scripts/check-deploy-channel-absent-prd-terraform.sh` (`load_stems`), and `scripts/sweep-followthroughs.sh` (`load_trio_set`). Anchor: merge-base `trio-baseline.tsv` + ADR-241 `Widen-stems:` line reviewed independently from the baseline edit.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop or rename any stem in `@stems` relative to merge-base (existing `m50`/`m51` contract) | RED |
| 2 | Widen `@stems` without the matching `Widen-stems:` ADR-241 diff line | RED |
| 3 | Add a SECOND unbaselined `doppler secrets get CI_SSH_ACCESS_TOKEN_ID` call in a script after a compliant `cf-tunnel-ssh-bridge/action.yml` | RED |
| 4 | Change `.github/actions/cf-tunnel-ssh-bridge/action.yml` to omit `-p soleur-ssh-bridge -c prd` (reverts narrow `tier-b` classification back to `tier-a` -> unbaselined RED) | RED |
| 5 | Runtime absence dispatch: feed `check-deploy-channel-absent-prd-terraform.sh` a fixture `prd_terraform` key list containing `DEPLOY_SSH_PRIVATE_KEY` -> exits 1 (`verdict=present`); empty intersection -> exits 0 (`verdict=absent`) | RED / PASS |

## Files to Create

- **PR-A:** `apps/web-platform/infra/ssh-bridge-environment.tf` (narrow D11 Doppler project/env + `main`-only GitHub Environment)
- **PR-A:** `apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh` (staged `soleur:operator-bootstrap` v2 script sourcing `operator-script.sh` for O-SSH-1/O-SSH-2/O-SSH-3)
- **PR-A:** `apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.test.sh` (unit tests for bootstrap stages, idempotency, fingerprint binding, no-value-leak)
- **PR-C:** `apps/web-platform/infra/tests/root-authorized-keys-reconciler.test.sh` (unit/fixture suite for marker-block reconciler + symlink refusal + non-CI `cksum` preservation)
- **PR-C:** `knowledge-base/engineering/operations/runbooks/ci-ssh-key-rotation.md` (canonical routine rotation runbook for `DEPLOY_SSH_PRIVATE_KEY`)

## Files to Edit

- **PR-A:** `.github/workflows/apply-web-platform-infra.yml` (4 Stage-1 `-target=` lines), `tests/scripts/test-infra-privileged-tier-census.sh` (`G7_PROJECTS`, `G7K_PROJECTS`, `G7_SSH_SEED`, `TIER_B_ENVIRONMENTS`, `G7_ENV_OK`, `ENV_SECRETS`), `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh` (`--target deploy|ci-ssh`, `--rotate-secret`-only on `ci-ssh`, single-holder pre-POST digest recovery), `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.test.sh`, `apps/web-platform/infra/scripts/cf-access-deploy-token-rotate.test.sh`, `scripts/test-all.sh` (register new test scripts).
- **PR-B:** `.github/actions/cf-tunnel-ssh-bridge/action.yml` (both drift-check steps, both error remedies, Step 4 TF-mode empty-token refusal, `G8i` step-env confinement), `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh`, `.github/workflows/apply-deploy-pipeline-fix.yml`, `.github/workflows/apply-web-platform-infra.yml` (bridge inputs, remove Tier-A sync + `doppler_write_check`, cut `ssh_token_gate` + `:1091` discriminator to `soleur-ssh-bridge/prd`), `.github/workflows/git-data-cutover.yml`, `.github/workflows/jump-dial-probe.yml`, `.github/workflows/workspaces-luks-verify.yml`, `.github/workflows/workspaces-luks-cutover.yml` (split `cutover_dry_run`/`cutover_apply` + `preflight` env), `.github/workflows/scheduled-terraform-drift.yml` (`id: ssh_token_drift` + reporter wiring + `:1235-1238` remedy), `tests/scripts/test-infra-privileged-tier-census.sh` (`TIER_B_NAMES`, composite `G1g`, `G1l`, `G1j-ssh`/`G8h-ssh`, `G8i`/`G8j`), `plugins/soleur/test/terraform-target-parity.test.ts` (`:8904-8907`, `:9097-9106`), `plugins/soleur/test/token-drift-workflow-causes.test.sh`, `plugins/soleur/test/terraform-drift-step-order.test.sh`, `scripts/check-cloudflare-token-drift.test.sh` (`W7_N` `9 -> 10`), `apps/web-platform/infra/{workspaces-luks-cutover-workflow,workspaces-luks-header,workspaces-luks-verify-workflow,git-data-cutover-access,git-data-wipe-access}.test.sh`.
- **PR-C:** `apps/web-platform/infra/tunnel.tf`, `apps/web-platform/infra/ci-ssh-key.tf` (incl. `output "ci_ssh_public_key_openssh"` -> `local.ci_ssh_pubkey`), `apps/web-platform/infra/server.tf` (`join("\n  - ", local.ci_ssh_public_keys)`; `cloud-init.yml` untouched), `.github/workflows/apply-web-platform-infra.yml` (retire `ci_ssh_token_replace` + `:104,107` descriptions, add Stage-2 `root_authorized_keys`/`_web2` targets, extend stale-output observer), delete `apps/web-platform/infra/scripts/sync-ci-ssh-access-token.sh` + `.test.sh`, `tests/scripts/lib/destroy-guard-filter-web-platform.jq`, `tests/scripts/lib/deploy-policy-gate.sh`, `tests/scripts/test-deploy-access-token-forget.sh`, `tests/scripts/lib/jump-holder-gate.sh`, `tests/scripts/test-jump-holder-gate.sh`, `apps/web-platform/infra/tests/jump-holder-role.tftest.hcl`, `tests/scripts/test-infra-privileged-tier-census.sh` (`INTENDED_DESTROYS`), `apps/web-platform/infra/web-host-provisioner-parity.test.sh`, `plugins/soleur/test/terraform-target-parity.test.ts` (`:221`, `:1455`, `:13481`, `:8831-8925` + Stage-2 test keeping `TEST_FLOOR=569`), `plugins/soleur/test/stock-preflight-coverage.test.ts` (`:110`), `plugins/soleur/test/cloud-init-user-data-size.test.ts` (`:385`), `scripts/check-cloudflare-token-drift.test.sh` (`W9`), `scripts/cf-tunnel-liveness-gate-mutations.test.sh` (`:231`), `knowledge-base/engineering/operations/runbooks/{ci-ssh-token-replace.md,cloudflare-service-token-rotation.md,apply-web-platform-infra-job-rationale.md,vector-redeliver.md,bastion-host.md}`, `scripts/test-all.sh`.
- **PR-D:** `apps/web-platform/infra/ci-ssh-key.tf` (shrink `local.ci_ssh_public_keys` to `[new_pub]`, drop `removed {}`), `apps/web-platform/infra/tunnel.tf` (drop `removed {}`), `.github/workflows/apply-web-platform-infra.yml` (drop 3 retired `-target=` lines), `tests/scripts/test-infra-privileged-tier-census.sh` (drop `INTENDED_DESTROYS` entry), `plugins/soleur/test/cloud-init-user-data-size.test.ts` (reset `:385`), `tests/scripts/trio-baseline.tsv` (widen `@stems` to 6 + regenerate rows), `tests/scripts/test-trio-baseline-census.sh` (`Widen-stems:` T6 + T4 onboarding + narrow `cf-tunnel-ssh-bridge` `tier-b` arm), `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`, `knowledge-base/engineering/architecture/decisions/ADR-320-terraform-minted-secrets-must-not-land-in-tier-a-readable-state.md`, `knowledge-base/engineering/architecture/diagrams/model.c4` + generated `model.likec4.json`, `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`.

## Domain Review

**Domains relevant:** Engineering (CTO + Terraform Architect), Product (CPO — `single-user incident` sign-off), Legal/Compliance (`gdpr-gate` Phase 2.7(b) + CLO Art. 33 reachability-only handoff).

### Engineering (CTO & Terraform Architect)

**Status:** reviewed
**Assessment:** CTO issued binding rulings on all 5 G1b technical forks (Items 1–5) and G2 `#9295` closure readiness (Item 6), all verified against worktree HEAD `c66735c511` and live Doppler/GitHub metadata (`2026-12-13`). Terraform Architect audited `.tf` providers, host fan-out, cloud-init byte budgets, and surfaced 8 concrete IaC traps (`destroy-guard-filter-web-platform.jq` F7, C2 `jump-holder-gate.sh`, `G4c` `INTENDED_DESTROYS`, `bastion-cloud-init.yml` directive bans, legacy bare-key pruning, 5-part `G7` registration, stale outputs after `-target=`, and `apply-deploy-pipeline-fix.yml` graph consistency) — all resolved in Phases 1–4.

### Product (CPO)

**Status:** reviewed — **`APPROVED WITH CONDITIONS`** (C1–C4)
**Assessment:** Defends Segment B's core trust promise and live external customer repos (exempt from off-ICP freeze). Conditions satisfied by this plan: (C1) new-credential-first overlap with verified live reachability before revocation while keeping `#9294` webhook channel untouched; (C2) rotation + invalidation proof mandatory before closing `#10582`; (C3) honest interim-exposure window and closure boundary (`#8609` stays open until G2/G3/G4 close); (C4) `requires_cpo_signoff: true`, tightened `## User-Brand Impact`, `user-impact-reviewer` noted for review time, `soleur:gdpr-gate` run below, and CLO Art. 33 addendum flagged. Non-blocking roadmap note: flag `#10582`, `#8609`, and `#9295` for promotion from `Post-MVP / Later` to `Phase 4: Validate + Scale` at the `2026-12-14` CPO review.

### Product/UX Gate

**Tier:** none (zero UI files in `## Files to Create` or `## Files to Edit`; pure infra/CI/security/docs).

### Legal / Compliance (`soleur:gdpr-gate` Phase 2.7(b) & CLO Handoff)

**Status:** reviewed (advisory `gdpr-gate` executed; CLO Art. 33 reachability-only addendum flagged)
**Assessment:**
- **`soleur:gdpr-gate` (triggered by Phase 2.7(b) `single-user incident`):** Zero regulated-data paths matched the canonical regex (`supabase/migrations/`, `lib/auth/`, `server/*auth*`, `app/api/`, `*.sql`); zero `GDPR-Art-9` (`Critical`), `GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, or `GDPR-Chapter-V` findings (no new non-EEA processor introduced — Doppler, Cloudflare, GitHub, and Hetzner are already recorded in `compliance-posture.md` Vendor DPAs). Advisory reminder: **Art. 32** (security of processing) is directly strengthened by moving root SSH credentials out of public-repo branch reach; **Art. 33** prior-exposure determination belongs to `soleur:legal:clo`.
- **CLO handoff (non-blocking for PR-A/PR-B):** Prior `#8209` / `#8609` assessments live at `knowledge-base/legal/audits/2026-09-8209-prior-exposure-assessment.md`, `2026-09-30-8609-runtime-app-key-exposure-assessment.md`, and `2026-10-12-8209-k1-nonmain-run-census-addendum.md`. Route a brief `soleur:legal:clo` check during PR-D / closure to confirm whether G1b's prior branch-reachability is already covered by the `2026-10-12` K1 non-`main` run census or warrants a short addendum before `#8609` closes.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #10582] (a) Move the SSH trio to the Tier-B environment and rotate it, with its own plan and PRs." | Phases 1–4 (PR-A, PR-B, PR-C, PR-D) + Stages O-SSH-1, O-SSH-2, O-SSH-3 | mapped |
| 2 | "[issue #10582] (b) Add its names to the trio census (`TIER_B_NAMES` and the baseline rows in `tests/scripts/trio-baseline.tsv`)." | Phase 2 (PR-B: `TIER_B_NAMES` + `G1l`) and Phase 4 (PR-D: `tests/scripts/trio-baseline.tsv` `@stems` + rows) | mapped |
| 3 | "[brief] Move the SSH trio (`DEPLOY_SSH_PRIVATE_KEY` / `tls_private_key.ci_ssh`, also in Tier-A-readable state, plus `CI_SSH_ACCESS_TOKEN_ID` and `CI_SSH_ACCESS_TOKEN_SECRET`, read by `.github/actions/cf-tunnel-ssh-bridge/action.yml`) out of Tier A into Tier B, rotate them, and add their names to `TIER_B_NAMES` and `tests/scripts/trio-baseline.tsv`." | Phases 1–4 + ADR-320 state eviction (PR-C) + Stages O-SSH-1..3 | mapped |
| 4 | "[brief] G1b now runs in its own non-overlapping window per the 2026-10-12 CTO ruling." | Verified `#9294` closed (`#14095`); webhook channel untouched throughout G1b Phases 1–4 and O-SSH-1..3 | mapped |
| 5 | "[brief] optionally check whether #9295 can be closed in parallel — before any implementation or production writes." | CTO Item 6 live re-verification & closure ruling recorded in `## Proposed Solution` (parallel closure viable after P2 marker-token issue + 2-minute dashboard read + typed go) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/infra/ssh-bridge-environment.tf` (PR-A) | "Move the SSH trio ... out of Tier A into Tier B" (asks 1, 3) | asked |
| `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh` `--target ci-ssh` + tests (PR-A) | "rotate them" (asks 1, 3) | asked |
| `apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh` + `.test.sh` (PR-A) | "rotate them" (asks 1, 3) | inferred — justification: `hr-multi-step-post-merge-bootstrap-script` requires a staged runnable script for multi-step credential seed/rotation rather than a prose checklist |
| `.github/actions/cf-tunnel-ssh-bridge/action.yml` + 6 calling workflows + `scheduled-terraform-drift.yml` (PR-B) | "read by `.github/actions/cf-tunnel-ssh-bridge/action.yml` out of Tier A into Tier B" (asks 1, 3) | asked |
| `workspaces-luks-cutover.yml` `cutover_dry_run` / `cutover_apply` split + `G8j` pinned Doppler CLI (PR-B) | "Move the SSH trio to the Tier-B environment" (asks 1, 3) | inferred — justification: `G1l` rejects expression environments and `G8j` requires `unset TAR_OPTIONS` before CI Doppler CLI tar extraction (CTO Items 1–2) |
| `apps/web-platform/infra/{tunnel.tf,ci-ssh-key.tf,server.tf,cloud-init.yml}` state eviction + dual-key overlap + `root_authorized_keys_web2` (PR-C) | "`DEPLOY_SSH_PRIVATE_KEY` / `tls_private_key.ci_ssh`, also in Tier-A-readable state ... rotate them" (asks 1, 3) | asked |
| Retire `ci_ssh_token_replace` + `sync-ci-ssh-access-token.sh` + update `deploy-policy-gate.sh`, `destroy-guard-filter-web-platform.jq`, `jump-holder-gate.sh`, parity tests (PR-C) | "also in Tier-A-readable state ... rotate them" (asks 1, 3) | inferred — justification: existing guards (`F7`, `C2`, `G4c`, `terraform-target-parity`) and Tier-A sync step actively block or undo state eviction unless updated in lockstep |
| `tests/scripts/test-infra-privileged-tier-census.sh` (`G7`, `TIER_B_NAMES`, `G1l`, `G8h-ssh`) + `tests/scripts/trio-baseline.tsv` + `test-trio-baseline-census.sh` (PR-A/B/D) | "add their names to `TIER_B_NAMES` and `tests/scripts/trio-baseline.tsv`" (asks 2, 3) | asked |
| ADR-241, ADR-320, `model.c4`, runbooks updates (PR-C/PR-D) | "Move the SSH trio ... also in Tier-A-readable state" (asks 1, 3) | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (plan Phase 2.10) mandates updating affected ADRs and C4 diagrams in the same work arc |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `.github`, `tests`, `knowledge-base` (plus `plugins/soleur/test` and `scripts`)
- Planned files: ~34 | Estimated changed lines: ~1,400
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: **split — 4 sequential PRs (PR-A bare carrier + tooling -> O-SSH-1 seed -> PR-B bridge/caller cutover + `TIER_B_NAMES`/`G1l` -> PR-C ADR-320 state eviction + Stage A dual-key + C2 evolution -> O-SSH-2 rotate + Tier-A delete -> PR-D Stage C key shrink + `trio-baseline.tsv` `@stems` widening + ADR/C4 closure -> O-SSH-3 bastion replace + negative probe + close `#10582`)**. Splitting is also functionally required so GitHub Environment branch protection exists before workflows reference it (PR-A before PR-B), callers stop reading `prd_terraform` before state/Tier-A deletion (PR-B before PR-C), and Tier-A deletion completes before widening `@stems` armed by twice-daily `check-deploy-channel-absent-prd-terraform.sh` (O-SSH-2 before PR-D).

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (PR-A — Narrow carrier):** `apps/web-platform/infra/ssh-bridge-environment.tf` creates `doppler_project.ssh_bridge` (`soleur-ssh-bridge`), `doppler_environment.ssh_bridge_prd` (`prd`, both `prevent_destroy = true`), `github_repository_environment.ssh_bridge` (`ssh-bridge`, 0 reviewers, `custom_branch_policies = true`, `protected_branches = false`), and `github_repository_environment_deployment_policy.ssh_bridge_main` (`branch_pattern = "main"`), with zero `doppler_secret`/`doppler_service_token`/`data`/`github_actions_*_secret` blocks and passing Guard 7 (`G7_PROJECTS`, `G7K_PROJECTS`, `G7_SSH_SEED`, `G7_ENV_OK`, `ENV_SECRETS`, `TIER_B_ENVIRONMENTS`).
- [ ] **AC2 (PR-B — Consumer cutover):** `.github/actions/cf-tunnel-ssh-bridge/action.yml` reads `CI_SSH_ACCESS_TOKEN_ID`, `CI_SSH_ACCESS_TOKEN_SECRET`, and `DEPLOY_SSH_PRIVATE_KEY` exclusively from `soleur-ssh-bridge/prd` via `inputs.doppler-token-ssh-bridge` (zero `prd_terraform` fallback), enforces `/proc/self/environ` steering-var refusal and isolated `HOME`/`DOPPLER_CONFIG_DIR`, uses `scripts/derive-app-domain-base.sh` for `APP_DOMAIN_BASE`, and preserves `G8i` and `kex=` log grammar.
- [ ] **AC3 (PR-B — Literal Tier-B environments on all callers):** All 10 bridge call sites across the 6 workflows bind literal Tier-B environments (`ssh-bridge`, `infra-privileged`, `web-platform-infra-apply`, or `workspaces-luks-cutover`), `workspaces-luks-cutover.yml::cutover` is split into `cutover_dry_run` (`ssh-bridge`, hardcoded `DRY_RUN=1`/`ROLLBACK=0`/`CLEAN_STRAY=0`) and `cutover_apply` (`workspaces-luks-cutover`), non-loader bridge workflows install pinned Doppler CLI `3.75.3` with `unset TAR_OPTIONS` (`G8j`), and `scheduled-terraform-drift.yml::drift-check` runs dedicated `id: ssh_token_drift` against `soleur-ssh-bridge/prd` wired into all drift reporters.
- [ ] **AC4 (PR-B — `TIER_B_NAMES`, composite `G1g`, `G1l` & `G1j-ssh`):** `DEPLOY_SSH_PRIVATE_KEY`, `CI_SSH_ACCESS_TOKEN_ID`, and `CI_SSH_ACCESS_TOKEN_SECRET` are added to `TIER_B_NAMES` (`G1g`, extended to walk composite `runs.steps`) and enforced by `G1l` + `G1j-ssh`/`G8h-ssh` in `tests/scripts/test-infra-privileged-tier-census.sh`, and `apply-web-platform-infra.yml`'s post-apply Tier-A sync + orphaned `doppler_write_check` steps are removed.
- [ ] **AC5 (PR-C — ADR-320 state eviction):** `cloudflare_zero_trust_access_service_token.ci_ssh` and `tls_private_key.ci_ssh` are evicted via `removed { lifecycle { destroy = false } }` (with `-target=` retained per `G4b`), `doppler_secret.deploy_ssh_private_key` is destroyed (`INTENDED_DESTROYS` + `[ack-destroy]` per `G4c`), `ci_ssh_access_service_token_client_{id,secret}` outputs and `ci_ssh_token_replace` / `sync-ci-ssh-access-token.sh` are retired, and `local.ci_ssh_service_token_ids` + `local.ci_ssh_public_keys` are committed as validated `locals` guarded by `deploy-policy-gate.sh`, `destroy-guard-filter-web-platform.jq`, and C2 `jump-holder-gate.sh`.
- [ ] **AC6 (PR-C & PR-D — Dual-key host reconciliation):** `terraform_data.root_authorized_keys` (`web-1`) and `terraform_data.root_authorized_keys_web2` (`web-2`) reconcile `/root/.ssh/authorized_keys` via `# BEGIN SOLEUR-CI-SSH-KEYS` ... `# END SOLEUR-CI-SSH-KEYS` over the bridge (`[old_pub, new_pub]` in PR-C -> `[new_pub]` in PR-D), preserving non-CI lines (`cksum` check) and stripping legacy unmanaged `old_pub` lines.
- [ ] **AC7 (Stages O-SSH-2 & O-SSH-3 — Rotation, absence & invalidation proof):** After verifying PR-C Stage 2 `ssh_apply_skip=false` and `new_priv` auth on both `web-1` and `web-2`, `CI_SSH_ACCESS_TOKEN_SECRET` is rotated via detached `cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret` with overlap window, `DEPLOY_SSH_PRIVATE_KEY` is rotated to `new_priv` in `soleur-ssh-bridge/prd` (verified on both `web-1` and `web-2` via `apply-web-platform-infra.yml -f apply_target=manual-rerun`), all 3 names are verified absent from `soleur/prd_terraform`, `soleur-bastion` is rebaked via 2-run `apply-web-platform-infra.yml -f apply_target=bastion-host-replace` onto `[new_pub]`, live `jump-dial-probe.yml` (including `via-web-2`) and `workspaces-luks-verify.yml` pass, and fingerprint-verified retained `old_priv` is proven rejected (`Permission denied (publickey)`) on `web-1` and `web-2` before shredding.
- [ ] **AC8 (PR-D — Unified 6-stem `trio-baseline.tsv` + ADR/C4 closure):** `tests/scripts/trio-baseline.tsv` `@stems` carries all 6 stems (with additive-only `Widen-stems:` ADR-241 check in `test-trio-baseline-census.sh` T6 and narrow `tier-b` arm for `cf-tunnel-ssh-bridge/action.yml`), twice-daily `check-deploy-channel-absent-prd-terraform.sh` passes `verdict=absent` across all 6 stems, and ADR-241, ADR-320, `model.c4` (+ `model.likec4.json`), and runbooks are updated.

### Non-Functional Requirements

- [ ] **NFR-Security (Credential custody):** Zero SSH trio secrets or secret digests printed in logs, commits, PR bodies, or Terraform plans; all mutations executed only after explicit per-command typed go-ahead.
- [ ] **NFR-Availability (Zero downtime):** Zero interruption to `web-1`/`web-2` serving or G1 webhook deploys (`#9294` channel untouched); overlap windows protect SSH bridge availability throughout rotation.
- [ ] **NFR-Budgets:** `apply-web-platform-infra.yml` stays well under `APPLY_WEB_PLATFORM_INFRA_CEILING_BYTES = 488_000`; `cloud-init.yml` stays under `WEB_GZIP_BUDGET = 25_700`; `bastion-cloud-init.yml` stays under `BASTION_GZIP_BUDGET = 31_800` (Hetzner 32,768 B cap); `doppler_project.ssh_bridge.description` <= 255 UTF-8 bytes.
- [ ] **NFR Register assessment:** Assessed against `knowledge-base/engineering/architecture/nfr-register.md` (`Cloudflare Tunnel`, `Compute`, `Doppler -> Agent Runtime` / CI infra paths): improves Security/Least-Privilege NFRs from Partial toward Implemented without regressing Availability or Latency.

### Quality Gates

- [ ] Deterministic unit/census suites pass locally and in CI on every PR (`test-infra-privileged-tier-census.sh`, `test-trio-baseline-census.sh`, `test-deploy-access-token-forget.sh`, `test-jump-holder-gate.sh`, `bridge-run-bodies.test.sh`, `workspaces-luks-cutover-workflow.test.sh`, `web-host-provisioner-parity.test.sh`, `root-authorized-keys-reconciler.test.sh`, `cf-access-deploy-token-mint.test.sh`, `cf-access-deploy-token-rotate.test.sh`, `terraform-target-parity.test.ts`, `cloud-init-user-data-size.test.ts`, `workflow-file-size.test.ts`, `c4-count-parity.test.sh`, `c4-code-syntax.test.ts`, `c4-render.test.ts`).
- [ ] `soleur:review` (including `soleur:engineering:review:user-impact-reviewer` for `single-user incident`) passes with all findings resolved before merge on each PR.
- [ ] Post-merge verification on `main` passes (push-apply + canary workflows) before advancing to the next PR in the chain.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **[unit] Guard 7 narrow carrier:** Given a synthetic `.tf` file adding a `doppler_secret` targeting `soleur-ssh-bridge`, when `test-infra-privileged-tier-census.sh` runs, then `G7c` fails RED; given `ssh-bridge-environment.tf` with empty project/env and `main`-only policy, then `G7` passes GREEN.
- **[unit] `cf-tunnel-ssh-bridge` hardened load:** Given `DOPPLER_API_HOST=https://evil.example` in `/proc/self/environ` (synthetic fixture), when the bridge pull snippet executes in `bridge-run-bodies.test.sh`, then it fails closed with `verdict=doppler_cli_env_refused` before invoking `doppler`.
- **[unit] `workspaces-luks-cutover.yml` 8-combination truth table:** Given all 8 boolean combinations of `(dry_run, clean_stray, rollback)`, when evaluated against `cutover_dry_run` and `cutover_apply` `if:` guards in `workspaces-luks-cutover-workflow.test.sh`, then exactly one job activates per combination, `(true, false, false)` routes solely to `cutover_dry_run` (`environment: ssh-bridge`, `DRY_RUN=1`), and all 7 mutating/cleanup/rollback combinations route solely to `cutover_apply` (`environment: workspaces-luks-cutover`).
- **[unit] Reconciler marker-block + legacy dedup:** Given a fixture `authorized_keys` containing an admin key + an unmanaged legacy `old_pub`, when the reconciler runs with `[old_pub, new_pub]` (Stage A), then `old_pub` moves inside `# BEGIN/END SOLEUR-CI-SSH-KEYS` with zero duplicate bare line and admin key `cksum` unchanged; when run next with `[new_pub]` (Stage C), then `old_pub` is absent and admin key + `new_pub` remain `0600`.
- **[unit] `cf-access-deploy-token-mint.sh --target ci-ssh`:** Given mocked Cloudflare `/rotate` + mocked Doppler CLI, when invoked with `--target ci-ssh --rotate-secret --expires-at ... --apply`, then it writes `CI_SSH_ACCESS_TOKEN_ID` and `CI_SSH_ACCESS_TOKEN_SECRET` exclusively to `soleur-ssh-bridge/prd` (never `soleur-infra-privileged/prd` or `soleur-deploy-channel/prd`) and verifies SHA-256 readback.
- **[unit] `trio-baseline.tsv` 6-stem widening & absence check:** Given a synthetic merge-base with 3 `@stems` and a PR diff widening to 6 `@stems` with `Widen-stems:` in ADR-241, when `test-trio-baseline-census.sh` runs, then T6 passes GREEN; without `Widen-stems:` or with any dropped stem, T6 fails RED. Given a mock `prd_terraform` key set containing `DEPLOY_SSH_PRIVATE_KEY`, `check-deploy-channel-absent-prd-terraform.sh` exits 1 (`verdict=present`).

### Regression Tests

- **[unit] `deploy-policy-gate` & `F7`:** Given a synthetic plan forgetting `cloudflare_zero_trust_access_service_token.registry_push`, when `destroy-guard-filter-web-platform.jq` evaluates it, then it halts non-ackably; given a forget on `.ci_ssh` or `.deploy`, it passes.
- **[unit] C2 `jump-holder-gate`:** Given a synthetic plan replacing only `terraform_data.root_authorized_keys_web2` while `local.jump_holder = "bastion"`, when `ci_key_rotation_gate` runs, then it refuses; when `local.jump_holder = "web-1"` and live `ssh.` points to `web-1`, it returns `clear`.
- **[unit] `G8i` / `G8j` loader confinement:** Given a synthetic edit removing `unset TAR_OPTIONS` from `jump-dial-probe.yml` or adding a `uses:` step inside `cf-tunnel-ssh-bridge/action.yml`, `test-infra-privileged-tier-census.sh` fails RED.

### Edge Cases

- **[unit] Reconciler symlink refusal:** Given a fixture where `/root/.ssh/authorized_keys` is a symlink, the reconciler exits non-zero without writing or replacing the target.
- **[unit] Reconciler empty/invalid key rejection:** Given a malformed or empty key input, the reconciler exits non-zero before touching `/root/.ssh/authorized_keys`, preserving existing keys.
- **[unit] Zero-overlap drift check:** Given `CI_SSH_ACCESS_TOKEN_*` absent from `soleur/prd_terraform` and present in `soleur-ssh-bridge/prd`, `check-cloudflare-token-drift.sh --only CI_SSH_ACCESS_TOKEN` with `DOPPLER_PROJECT=soleur-ssh-bridge DOPPLER_CONFIG=prd` succeeds without reading `prd_terraform`.

### Integration Verification (for post-merge / `soleur:qa`)

- **[integration] Stage O-SSH-1 & PR-B live verify:** Dispatch `jump-dial-probe.yml` and `workspaces-luks-verify.yml` on `main`; expect `conclusion: success` and `kex=` / `ci_ssh` admission pass with `soleur-ssh-bridge/prd`.
- **[integration] Stage O-SSH-2 & O-SSH-3 live verify:** After PR-C + rotation + PR-D + 2-run `apply-web-platform-infra.yml -f apply_target=bastion-host-replace`:
  - `doppler secrets --only-names --json -p soleur -c prd_terraform | jq '[keys[] | select(test("^(CI_SSH_ACCESS_TOKEN_|DEPLOY_SSH_PRIVATE_KEY)"))] | length'` expects `0`.
  - `gh workflow run jump-dial-probe.yml --ref main -f arm=via-web-2` and `gh workflow run workspaces-luks-verify.yml --ref main` expect `conclusion: success`.
  - Negative probe (inside `g1b-ssh-trio-bootstrap.sh --stage verify-old-rejected`, verifying retained key SHA-256 fingerprint first) expects `Permission denied (publickey)` on both `web-1` and `web-2`, followed by `shred -u`.

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| Store SSH trio in broad `soleur-infra-privileged/prd` | Violates ADR-241 D11 least privilege by handing `HCLOUD_TOKEN` read/write and `TF_STATE_AWS_*` to read-only probe/verify/preflight jobs and `workspaces-luks-cutover` (Ruled by CTO agent, 2026-12-13, Item 1). |
| Move `tls_private_key.ci_ssh` and `service_token.ci_ssh` into `soleur-terraform-state-privileged` root | Still stores secrets in Terraform state and plan files, requires a new TF root + cross-root plumbing, loses native Cloudflare `/rotate` overlap, and cannot cleanly model dual-key SSH overlap (Ruled by CTO agent, 2026-12-13, Item 3). |
| Force literal `environment: workspaces-luks-cutover` (1 reviewer) on dry-runs | Regresses `#6649` dry-run autonomy and exposes `DOPPLER_TOKEN_INFRA_PRIVILEGED` to rehearsals (Ruled by CTO agent, 2026-12-13, Item 2). |
| `-replace` `web-1` and `web-2` to rotate `ci_ssh` | Impossible on `web-1` (`prevent_destroy = true` LUKS volume, `web-host-birth-gate.sh`) and unnecessary downtime on `web-2` (Ruled by CTO agent, 2026-12-13, Item 4). |
| Widen `trio-baseline.tsv` `@stems` in PR-0 before Tier-A deletion | Immediately breaks twice-daily `scheduled-terraform-drift.yml::deploy-channel-absent-check` while SSH stems still exist in `prd_terraform` (Ruled by CTO agent, 2026-12-13, Item 5). |

## Dependencies & Risks

- **Precondition met:** `#9294` (G1 webhook trio) closed `2026-12-13` (`#14095`); rotation window is clear and non-overlapping.
- **Sequencing risk:** Merging PR-B before Stage O-SSH-1 seeds `DOPPLER_TOKEN_SSH_BRIDGE` breaks every bridge workflow; merging PR-C before PR-B destroys `DEPLOY_SSH_PRIVATE_KEY` in `prd_terraform` while callers still read it; merging PR-D before Stage O-SSH-2 deletes Tier-A copies reds `deploy-channel-absent-check`. Mitigated by strict PR-A -> O-SSH-1 -> PR-B -> PR-C -> O-SSH-2 -> PR-D -> O-SSH-3 order with post-merge verification between every step.
- **Coupling with `#12867` (bastion jump cutover):** `local.jump_holder` must remain `"web-1"` until Stage O-SSH-3 finishes (`apply-web-platform-infra.yml -f apply_target=bastion-host-replace`). Do not merge `#12867` J-b2 (`local.jump_holder = "bastion"`) mid-G1b.
- **Forward-fix PR-C:** `removed { lifecycle { destroy = false } }` cannot be naively reverted via `git revert` (re-declaring the resource mints an unseeded key/token). Any issue after PR-C merges is repaired forward.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6; keep it populated and maintain `requires_cpo_signoff: true`.
- Never run `git revert` on PR-C (`removed { destroy = false }`); forward-fix only.
- Never print secrets, token values, or raw secret digests in logs or issue comments; verify Doppler copies by equality check inside `g1b-ssh-trio-bootstrap.sh`.
- When adding test fixtures mentioning SSH trio stems, de-shape `doppler run` / `doppler secrets get` mutants so they do not create spurious `tier-a` rows in `trio-baseline.tsv` (`2026-11-29` learning).
- Every production write (`doppler`, Cloudflare `/rotate`, `gh secret set`, `gh workflow run`, `terraform apply`) requires explicit per-command typed go-ahead naming the exact command (`hr-menu-option-ack-not-prod-write-auth`).

## References

- Tracking issue: `#10582` (G1b); parent epic: `#8609` (ADR-241 D2/D10); completed sibling: `#9294` (`#14095`); parallel gate: `#9295` (G2); bastion sibling: `#12867`.
- ADRs: `ADR-241`, `ADR-320`, `ADR-327`, `ADR-154`, `ADR-220`, `ADR-237`, `ADR-317`.
- Runbooks: `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`, `cloudflare-service-token-rotation.md`, `ci-ssh-token-replace.md`.
- Archived G1 prior art: `knowledge-base/project/plans/archive/20261117-181828-2026-11-16-9294-deploy-channel-creds-tier-move.md`.
