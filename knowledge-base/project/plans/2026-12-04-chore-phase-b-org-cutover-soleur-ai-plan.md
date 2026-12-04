---
title: "infra(cutover): prepare Cutover PR for 3 Terraform roots, CI workflows, 5 OCI/Zot pipelines, and marketplace manifest"
type: chore
date: 2026-12-04
slug: phase-b-org-cutover-soleur-ai
branch: feat-13472-org-cutover-soleur-ai
issue: 13472
closes: 13472
lane: cross-domain
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# infra(cutover): prepare Cutover PR for 3 Terraform roots, CI workflows, 5 OCI/Zot pipelines, and marketplace manifest

## Overview

Prepare and CI-verify the pre-staged Phase B **Cutover PR** (Issue `#13472`, Epic `#13478`) that transitions Soleur's three Terraform `provider "github"` roots, GitHub Actions `soleur-infra` installation IDs and repository guards, all five OCI/GHCR/Zot image pipelines (with non-starving producer-side dual-org Zot mirroring per ADR-340 Option C), the `soleur-marketplace` manifest and validation/canary/policy guards, Day-0 public installation and Eleventy core data surfaces, `@soleur/opencode` OIDC package metadata, and recorded architecture (`ADR-340` + `ADR-285` addenda and C4 `model.c4`) from `jikig-ai` to lowercase `soleur-ai`.

The PR remains in **Draft** status while on `jikig-ai/soleur` (passing all non-org-coupled CI checks prior to freeze), and merges immediately during the `#13473` Wave 1 cutover window right after `soleur` and `soleur-marketplace` transfer atomically to `soleur-ai`.

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues verified live:** `#13472` (`OPEN`, 0 PRs), `#13478` (`OPEN`). Phase A prerequisites `#13469` (`CLOSED`; lowercase `soleur-ai` `org_id=358352477`, 6/6 Art. 32 invariants, GitHub Team 2 seats, 6 Apps pre-installed), `#13470` (`CLOSED`; PR `#13482` `f723f3ff4a`, `v3.417.3`, all 4 harnesses passed live 301 checks), and `#13471` (`CLOSED`; PR `#13468` `3981b26b7e`, dual-accept Cosign/OCI/Inngest bridge live on `web-1`/`web-2`/`inngest`) are all merged on `origin/main` (`85af3093c6`, `v3.418.0`).
- **Pre-transfer snapshots verified on disk:** `/var/tmp/soleur-org-migration-snapshots-2026-12-04/` contains `before-jikig-ai-soleur`, `before-jikig-ai-soleur-marketplace`, and `org-soleur-ai-final`.
- **Verified `soleur-ai` GitHub App `installation_id` inventory (recorded on `#13469`):** `soleur-infra` (`app_id=5118911`) → `188937241` (replaces `166065653`); `soleur-ai` (`app_id=3261325`) → `188936549` (replaces `122213433`); `soleur-board` (`app_id=5118916`) → `188937277` (replaces `166065918`, stays deferred to `#13474`); `doppler` → `188936527`; `claude` → `188936505`; `linear` → `188936406`; `soleur-ai-cla-bot` → `188595537`.
- **All 61 file paths cited in `#13472` exist on `origin/main`** (zero missing files).
- **Stale premise caught (ADR):** `#13472` asks to create a new ADR via `soleur:architecture create`, but `ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md` already landed on `origin/main` in PR `#13492` (`aa26044cc2`) and explicitly delegates Phase B cutover items ("Dual-org Zot mirroring, 3-root Terraform flips, and C4 diagram text updates") to `#13472`. Plan therefore amends `ADR-340` (and records the deliberate `WM_OPENPR_JOB_PIN` re-pin in `ADR-285`) and updates C4 `.c4` files rather than minting a duplicate ADR.
- **Collision pre-check (`collision-precheck.sh 13472`):** `prs=none`; `foreign=1898637,1898638` (`test-all.sh` in `.worktrees/feat-one-shot-13327-iron-proxy-mirror-guard-p3s`, unrelated PR `#13327` touching `scripts/iron-proxy-image-mirror.sh` — rebase-aware).

### Property List & Cut List (Phase 0.6b)

**Property List:**
1. All 3 Terraform `provider "github"` roots (`infra/github`, `apps/web-platform/infra`, `apps/web-platform/infra/git-data-root-key`) target `owner = "soleur-ai"` and updated legacy installation ID fallbacks (`188936549`), producing `0 destroy` (preserving `github_repository_file.marketplace_manifest`) with zero unplanned live host replacements and zero wake-ups of `registry-host-replace-dispatch.yml`.
2. All 7 live GitHub Actions workflows, composite actions, and scripts mint `soleur-infra` tokens from installation `188937241` and guard repository-scoped jobs on `soleur-ai/soleur` (or `${GITHUB_REPOSITORY}`), without mutating Phase C Kanban (`board-status-sync.yml` / `#13474`) or permanently-`jikig-ai` repos (`operator-digest`, `mu1-fixture`).
3. All 5 OCI / GHCR / Zot pipelines (`soleur-web-platform`, `soleur-inngest-bootstrap`, `soleur-inngest-config`, `cosign`, `iron-proxy`) publish, mirror, verify, and validate under `ghcr.io/soleur-ai/*` and `soleur-ai/*`, while `build-inngest-bootstrap-image.yml` and `build-inngest-config-bundle.yml` non-starvingly dual-mirror to both live-consumed `jikig-ai/*` (first) and `soleur-ai/*` on Zot per ADR-340 Option C, and `vinngest-digest-freshness.sh` enforces a cutover tag floor so pre-transfer tags do not trigger weekly Slack false-alerts.
4. `soleur-marketplace` manifest (`infra/github/soleur-marketplace-manifest.json`), `scripts/marketplace-manifest-validate.sh`, `scheduled-marketplace-drift.yml`, `test-pretooluse-hooks.yml`, `scripts/{verify-published-manifest,plugin-delivery-canary,plugin-legacy-resolver-probe,audit-ruleset-bypass,rotate-sentry-actions-ro-token}.sh`, `scripts/actions-event-policy-canonical.json`, and all paired tests flip to `soleur-ai` while keeping `"name": "soleur-marketplace"`, keyless `plugins[0]` (ADR-182), `jean.deruelle@jikigai.com`, and Sentry org `jikigai-eu` intact.
5. Day-0 primary conversion, manifest, npm OIDC metadata, and Eleventy core data files (`plugins/soleur/docs/_data/{site.json,github.js,githubStats.js}`, `README.md`, `plugins/soleur/README.md`, `getting-started.njk`, `changelog.njk`, `plugin-version.sh`, 4 harness `plugin.json` manifests, `.devin/config.json`, `.cursor-plugin/marketplace.json`, `.github/ISSUE_TEMPLATE/bug_report.yml`, `CONTRIBUTING.md`, `LICENSE`, `plugins/soleur/LICENSE`, `packages/opencode-plugin/{package.json,README.md}`) point canonically to `soleur-ai/soleur`, keep Draft PR Eleventy CI green pre-transfer via call-time `GITHUB_REPOSITORY` resolution, and preserve `Jikigai` legal-entity/licensor strings and `linkedinCompany` verbatim.
6. Recorded architecture (`ADR-340` Phase B addendum, `ADR-285` `WM_OPENPR_JOB_PIN` note, `model.c4` + regenerated `model.likec4.json`) accurately reflects `soleur-ai` ownership with green `c4-count-parity.test.sh` (13/13).
7. The pre-staged Draft PR passes all non-org-coupled CI checks on `jikig-ai/soleur` prior to the `#13473` transfer window (offline `terraform validate`, `guards-ruleset`, `deploy-script-tests`, `test-all.sh`, `test-bun`, `critical-css-gate`, and `workflow-file-size.test.ts`).

**Cut List:**
- New ADR via `soleur:architecture create` → Property 6 → **Already covered on `origin/main` by `ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md`**. Cut duplicate ADR creation; amend `ADR-340` (+ `ADR-285` per `test-weakness-miner.sh:321`) + update `model.c4` instead.
- Cosmetic/non-functional inferred files (cut after Plan Review): `apps/web-platform/infra/variables.tf` (description-only edit would needlessly arm `registry-host-replace-dispatch.yml`, which fails toward `deliver=true` on watermark miss → `#13477`), `.github/workflows/git-data-birth-disclosure.yml` (static heredoc → `#13476`), `scripts/update-ci-required-ruleset.sh` (retired one-shot `#3542` script → `#13476`), `scripts/encryption-posture-ledger.json` `L395` (static 301-safe ADR-198 URL, zero posture change → `#13475`/`#13476`), `tests/scripts/test-registry-restore-from-ghcr.sh` (script unchanged), synthetic `166065653` fixture edits in `tests/scripts/test-infra-privileged-tier-census.sh` & `scripts/verify-marketplace-ruleset.test.sh` (run unmodified), and pure-comment edits in `.github/workflows/reusable-release.yml` & `scripts/apply-actions-event-policy.sh` (`#13476`).

### Applicable Institutional Learnings & External Research Decision

- `2026-12-03-cosign-v3-camelcase-workflow-repo-stderr-and-dual-org-bridge.md` (Cosign v3.1.1 CamelCase stderr; sibling exact-argv stub sweeps; zero-dependency leaf rule; anti-vacuity floor conventions).
- `2026-12-03-github-pull-request-target-default-block-is-lifted-repo-wide-by-any-policy.md` (`actions-event-policy-canonical.json` must flip to `soleur-ai/soleur`, and `#13473` must verify/re-apply `actions/policies` before undrafting `#13472`).
- `2026-10-06-which-files-feed-user-data-with-no-ignore-changes-decides-whether-a-mechanical-edit-is-a-host-replace.md` (ForceNew `user_data` trap on `registry`/`inngest`/`git_data`; ADR-169 auto-replace on `zot-registry.tf` / `variables.tf`).
- `2026-12-01-a-no-reference-guard-must-be-a-closed-allowlist-not-a-root-list.md` (`iron-proxy-image-pin.test.ts` closed allowlist Guards 1/2/2b/2c/3).
- `2026-09-19-a-sibling-merge-took-the-apply-workflow-over-githubs-byte-limit-and-nothing-in-repo-said-so.md` (run `bun test plugins/soleur/test/workflow-file-size.test.ts` — `apply-web-platform-infra.yml` sits at ~481 KB / 490 KB cap).
- `2026-12-01-draft-ci-hid-three-ratchets-and-a-generated-header-cost-three-merge-conflicts.md` & `2026-12-03-a-new-host-artifact-is-enumerated-by-repo-census-guards-its-own-suites-never-run.md` (run repo-global ratchets/censuses explicitly before ready).
- **External Research Decision (Phase 1.6):** Strong local context exists (`ADR-340`, Phase A `#13469`–`#13471` live receipts, archived brainstorm/spec, full codebase audit). Proceeding without external web research.

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue `#13472` Claim | Codebase Reality Verified on `origin/main` | Plan Response |
|---|---|---|
| Create a new Architecture ADR via `soleur:architecture create` | `ADR-340` already merged in PR `#13492` (`aa26044cc2`) documenting all 3 invariants and delegating dual-org Zot mirroring, 3-root TF flips, and C4 updates to `#13472`; `test-weakness-miner.sh:321` also mandates recording `WM_OPENPR_JOB_PIN` re-pins in `ADR-285` | Cut duplicate ADR creation; amend `ADR-340` + `ADR-285` and update all 16 `model.c4` references + regenerate `model.likec4.json` |
| Flip `apps/web-platform/infra/{zot-registry.tf,variables.tf,web-probe.tf,server.tf}` | `zot-registry.tf` (`zot_mirror_repo`) AND `variables.tf` trigger `.github/workflows/registry-host-replace-dispatch.yml` (which fails toward un-gated live Zot replace on watermark miss); `web-probe.tf` + `variables.tf:image_name` + `cloud-init*.yml:ZIREF` + `ci-deploy.sh:ALLOWED_IMAGES` + T7 form a 5-way hard interlock whose early flip triggers `web-1` 404 Better Stack paging; `server.tf:360` is temporary `#12937` v0.415.0 shim (`#13134`) | **CTO Rulings 1–2 + Plan Review:** Keep `zot-registry.tf`, `variables.tf`, `web-probe.tf`, `cloud-init*.yml`, and `server.tf` untouched in `#13472` (defer to `#13477`/`#13134`), dual-mirror Zot live-first (`jikig-ai` then `soleur-ai`) in `build-inngest-bootstrap-image.yml` and `build-inngest-config-bundle.yml`, and split GHCR-read (`soleur-ai`) vs cloud-init-write (`jikig-ai`) in `bump-inngest-bootstrap-pin.sh` |
| Flip `plugins/soleur/docs/_data/{github.js,githubStats.js}` directly to `soleur-ai/soleur` | `ci.yml` (`critical-css-gate`) and `test-bun` (`validate-blog-links.sh`) run Eleventy on Draft PRs with `CI=true` and `SOLEUR_DOCS_OFFLINE` unset; both files also currently evaluate URLs at module load rather than per fetch | **CPO Condition 1 + Plan Review:** Resolve `repo = process.env.GITHUB_REPOSITORY === "jikig-ai/soleur" ? "jikig-ai/soleur" : "soleur-ai/soleur"` **at call time** inside `fetchGithub()` / `fetchGithubStats()` and test in existing `github-stats-data.test.ts` + `plugin-version-fallback.test.ts` |
| Flip `.github/scripts/vinngest-digest-freshness.sh` `IMAGE` directly to `soleur-ai` | Script loops over ALL historical merged `vinngest-v*` tags (`v1.1.0`..`v1.1.76`, only on private `ghcr.io/jikig-ai/*`, unreadable by `soleur-ai/soleur`'s `GITHUB_TOKEN`); unpinned 404s set `result=findings`, firing weekly Slack alerts forever (`scheduled-vinngest-digest-freshness.yml:146`) | **Plan Review Mechanical Fix:** Add `VDF_MIN_TAG` cutover floor (defaulting to the first post-transfer tag `v1.1.77` cut in `#13473` Step 7) skipping unpinned pre-cutover tags `< $VDF_MIN_TAG` while still failing loud if any pinned tag is `< $VDF_MIN_TAG` or unresolvable |
| Replace `166065653` in 6 named workflow/action/script files | 7 live files carry `166065653` (missed `scheduled-terraform-drift.yml:1519` + `cf-access-deploy-token-mint.sh` `GH_REPO_FULL`), all 3 Terraform `main.tf` roots carry legacy `soleur-ai` App ID `122213433` → `188936549`, `test-weakness-miner.sh` hashes `open-pr` in `WM_OPENPR_JOB_PIN`, and `board-status-sync.yml` carries `166065918`/`122213433` for `jikig-ai` Kanban | Flip all 7 `166065653` → `188937241` sites, all 3 TF `122213433` → `188936549` fallbacks, recompute `WM_OPENPR_JOB_PIN` + update `ADR-285`, and keep `board-status-sync.yml` deferred to `#13474` |
| Leave `@soleur/opencode` npm metadata in `#13476` | `#13472` edits `plugins/soleur/**`, firing `version-bump-and-release.yml` → `npm-publish.yml` on merge; `npm@11.21.1` OIDC Trusted Publishing rejects `package.json:repository.url` mismatch (`jikig-ai` vs `soleur-ai`) | **CTO Ruling 4 / SpecFlow C4:** Fold `packages/opencode-plugin/{package.json,README.md}` + `.github/workflows/npm-publish.yml:81` into `#13472`, label `semver:patch`, and update npm Trusted Publisher in `#13473` before merge |
| Flip `.github/FUNDING.yml` to `soleur-ai` | GitHub Sponsors accounts are org-scoped payout entities (`Jikigai SARL`) and do not 301-redirect | **Operator Confirmed (2026-12-04):** `soleur-ai` is already enrolled in GitHub Sponsors — flip `.github/FUNDING.yml` to `github: [soleur-ai]` in `#13472` |
| Flip `scripts/plugin-legacy-resolver-probe.sh` `TARGET_REPO` to `soleur-ai/soleur` | Pre-transfer machines hold `jikig-ai/soleur` in `known_marketplaces.json`; flipping blindly hides pre-transfer legacy installs | **SpecFlow H4 + Plan Review:** Keep scalar `.target_repo: "soleur-ai/soleur"` + add `.target_repos: ["soleur-ai/soleur", "jikig-ai/soleur"]` by default (single `[$target]` on `--repo`), with `exit 2` fail-closed empty-target guard |
| Newly merged PR `#13446` (`pull_request_target` Actions event policies) not listed in `#13472` | `scripts/actions-event-policy-canonical.json:2` pins `"repository": "jikig-ai/soleur"`, gated by `guards-ruleset` and `scheduled-terraform-drift.yml`; `gh-org-transfer-snapshot.sh` does not capture `actions/policies` | **SpecFlow C2:** Flip `actions-event-policy-canonical.json` + `.test.sh` + `scheduled-terraform-drift.yml` titles in `#13472`, and require `apply-actions-event-policy.sh --check` / `--apply` in `#13473` before undrafting `#13472` |
| Missed paired tests and scripts | `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh` (`L302,614`), `cursor-plugin.test.ts`, `plugin-version.test.sh`, `version-banner-hook.test.sh`, `github-stats-data.test.ts`, `plugin-version-fallback.test.ts`, `iron-proxy-image.provenance.md` + `iron-proxy-image-pin.test.ts`, `terraform-drift-step-order.test.sh`, 5 `watch-*.test.sh` + `watch-lint-ratchet-reeval-10515.sh`, `inngest-provision-rehearsal-{capture,probe}.sh` | Included in `## Files to Edit` and verified via local + Draft PR test suites |

## Problem Statement

Phase A (`#13469`, `#13470`, `#13471`) hardened lowercase `soleur-ai`, verified all four CLI/Cloud harnesses against live 301 redirects, and deployed the dual-accept Cosign/OCI/Inngest bridge to `web-1`, `web-2`, and `soleur-inngest`. However, all three Terraform GitHub provider roots, every `soleur-infra` token-minting workflow, all five OCI/GHCR/Zot image publishers, `soleur-marketplace` manifest and drift/canary guards, `pull_request_target` Actions event policy configs, `@soleur/opencode` OIDC package metadata, Day-0 public installation/Eleventy core data, and C4 diagrams still target `jikig-ai` and legacy installation IDs (`166065653` / `122213433`). Without a single pre-staged, CI-verified Cutover PR ready to merge immediately after Wave 1 transfers `soleur` and `soleur-marketplace` in `#13473`, post-transfer Terraform applies, container builds, marketplace updates, npm publishes, and drift/watch checks would fail immediately.

## Proposed Solution

Author a single atomic pre-staged Draft PR (`#13472`) across 7 cohesive phases, governed by four binding CTO technical rulings (per `hr-technical-fork-is-not-an-operator-question`), three CPO plan-time sign-off conditions, and Plan Review mechanical refinements:

### Binding CTO Technical Rulings (2026-12-04)

- **Ruling 1 (`zot-registry.tf` + `variables.tf`):** *Ruled by CTO agent, 2026-12-04 (extended by Plan Review):* Keep `apps/web-platform/infra/zot-registry.tf` (`zot_mirror_repo = "jikig-ai/soleur"`) and `apps/web-platform/infra/variables.tf` **untouched** in `#13472` and defer both to `#13477` — both files trigger `.github/workflows/registry-host-replace-dispatch.yml` (which fails toward un-gated live Zot replace on watermark miss), while `cloud-init-registry.yml:234-235` already follows HTTPS 301 redirects with full cryptographic verification. *Dissent:* None.
- **Ruling 2 (5-way `web-probe.tf` / `variables.tf` / `cloud-init*.yml` / `ci-deploy.sh` / `bump-inngest-bootstrap-pin.sh` interlock):** *Ruled by CTO agent, 2026-12-04:* Execute a producer-first split cutover in `#13472` and defer the atomic 5-way consumer/probe/pin flip to `#13477` — keep `variables.tf:70`, `web-probe.tf:31`, `cloud-init.yml:747,751`, `cloud-init-inngest.yml:1331,1381`, and `ci-deploy.sh:4817-4820` (`ALLOWED_IMAGES`, already accepting `soleur-ai` via `ALLOWED_IMAGE_ORGS`) untouched in `#13472`; flip CI producers (`web-platform-release.yml`, `build-inngest-bootstrap-image.yml`, `build-inngest-config-bundle.yml`) to `ghcr.io/soleur-ai/*`; non-starvingly dual-mirror Zot live-first (`jikig-ai/*` then `soleur-ai/*`) in `build-inngest-bootstrap-image.yml` and `build-inngest-config-bundle.yml`; and in `.github/scripts/bump-inngest-bootstrap-pin.sh` flip GHCR-read `IMAGE` (`L139`) to `ghcr.io/soleur-ai/soleur-inngest-bootstrap` while keeping cloud-init pin rewrite namespace on `jikig-ai/soleur-inngest-bootstrap` (`#13477` retirement marker). *Dissent:* `web-1` consumer probe monitors the frozen `jikig-ai/soleur-web-platform` Zot repo during soak (same Zot instance/volume/auth plane; closes in `#13477`), while `apply-web-platform-infra.yml:4648,5093` `IMAGE_REPO` safely flips to `ghcr.io/soleur-ai/soleur-web-platform`.
- **Ruling 3 (`scripts/registry-pull-path-health.sh`):** *Ruled by CTO agent, 2026-12-04:* Flip `REQUIRED_PINS` and `CONDITIONAL_PINS` (`L238-251`) directly to `soleur-ai/*` in `#13472` (paired with `#13473` Step 7 publishing a post-transfer `web-platform` + `vinngest-v1.1.77` release immediately after merge) — post-transfer `secrets.GITHUB_TOKEN` on `soleur-ai/soleur` cannot read private `ghcr.io/jikig-ai/*` packages. *Dissent:* Bounded soak-window note — an emergency `registry-luks-recut` prior to `#13477` refills `soleur-ai/*` first and needs one `build-inngest-bootstrap-image.yml -f mirror_only=true` + `crane copy` for `jikig-ai/soleur-web-platform:latest` + `jikig-ai/cosign:v3.1.1` (recorded in `ADR-340` Phase B Addendum).
- **Ruling 4 (`packages/opencode-plugin/*` & `.github/FUNDING.yml`):** *Ruled by CTO agent, 2026-12-04 + Operator Confirmed:* Fold `packages/opencode-plugin/{package.json,README.md}` into `#13472` now (mandatory for `npm@11.21.1` OIDC Trusted Publishing provenance verification when `#13472` triggers `version-bump-and-release.yml` → `npm-publish.yml`). Operator confirmed `soleur-ai` is enrolled in GitHub Sponsors, so `.github/FUNDING.yml` flips to `github: [soleur-ai]` in `#13472`. *Dissent:* Only `package.json:34` is a hard provenance blocker; bundling `README.md:41` prevents shipping a stale link inside the same npm tarball.

## Technical Approach

### Architecture

```mermaid
flowchart LR
  subgraph PhaseA["Phase A (Live on origin/main)"]
    A1["soleur-ai hardened + Apps installed (#13469)"]
    A2["plugin-version.sh -L v3.417.3 (#13470)"]
    A3["Dual-accept ci-deploy.sh + cloud-init-inngest.yml (#13471)"]
  end

  subgraph PhaseBPR["#13472 Pre-Staged Cutover PR (Draft until #13473)"]
    B1["3 TF Roots: owner=soleur-ai, 0 destroy, 0 replace"]
    B2["Workflows: soleur-infra=188937241 + repo guards"]
    B3["5 OCI/Zot Pipelines + Live-First Dual-Org Zot Mirror"]
    B4["Marketplace Manifest + Guards + Actions Policy"]
    B5["Day-0 Docs/Manifests + Call-Time Eleventy + npm OIDC"]
    B6["ADR-340/ADR-285 Addenda + C4 model.c4"]
  end

  subgraph PhaseC["Phase C Deferrals (Tracked)"]
    C1["#13474: board-status-sync, kb-template, operator-digest"]
    C2["#13475: CLA unification, docs/legal, compliance-posture"]
    C3["#13476: Secondary pages/blogs, dns.tf, betterstack URLs"]
    C4["#13477: 5-way probe/pin flip, zot_mirror_repo, variables.tf, soak retirement"]
  end

  PhaseA --> PhaseBPR
  PhaseBPR -->|"Merge during #13473 cutover window"| PhaseC
```

### Implementation Phases

#### Phase 1: Three Terraform `provider "github"` Roots (Zero Destroy, Zero Host Replace)
- **Root 1 (`infra/github/`):**
  - `infra/github/main.tf`: flip `owner = "soleur-ai"` and legacy `app_auth.installation_id` fallback `"122213433"` → `"188936549"`.
  - `infra/github/variables.tf`: flip `gh_owner` default to `"soleur-ai"` and update descriptions (`actions_integration_id`, `github_infra_app_installation_id`).
  - `infra/github/repository-marketplace.tf`: update `github_repository.soleur_marketplace.description` and comments (`jikig-ai/soleur` → `soleur-ai/soleur`).
  - `infra/github/ruleset-marketplace-pr-required.tf`: update `github_repository_file.marketplace_manifest.commit_message` (`L201`, `from soleur-ai/soleur`) and `bypass_actors` comment (`installation 166065653` → `188937241`; keep `actor_id = 5118911` unchanged).
  - `infra/github/README.md`: update org/installation ID operational documentation (`166065653` → `188937241`, `122213433` → `188936549`).
- **Root 2 (`apps/web-platform/infra/`):**
  - `apps/web-platform/infra/main.tf`: flip `owner = "soleur-ai"` and legacy `app_auth.installation_id` fallback `"122213433"` → `"188936549"`.
  - Explicitly untouched in Root 2: `variables.tf` (defer `L858` description + `L70` `image_name` to `#13477` so `registry-host-replace-dispatch.yml` does NOT wake on merge), `zot-registry.tf` (CTO Ruling 1), `web-probe.tf` (CTO Ruling 2), `cloud-init*.yml` (ADR-340 Option C), `server.tf` (`#12937`/`#13134`), `dns.tf` (`#13476`), `betterstack-logs-alerts.tf` (`#13476`).
- **Root 3 (`apps/web-platform/infra/git-data-root-key/`):**
  - `apps/web-platform/infra/git-data-root-key/main.tf`: flip `owner = "soleur-ai"` and legacy fallback `"122213433"` → `"188936549"`.
  - `apps/web-platform/infra/git-data-root-key/variables.tf`: update `github_infra_app_installation_id` description.
- **Verification:** Offline `terraform init -backend=false && terraform validate` across all 3 roots; confirm `infra/github` plan reports `0 destroy`.

#### Phase 2: GitHub App Installation IDs (`166065653` → `188937241`) & Repository Workflow Guards
- **Installation ID updates (7 live files):**
  - `.github/workflows/apply-github-infra.yml` (`L189-190` Doppler assertion, `L208` `installation-id`, `L295` comment, `L470` `MP_REPO`, `L516` `RAW_URL`, `L591` summary).
  - `.github/workflows/build-inngest-bootstrap-image.yml` (`L1187` `installation-id`).
  - `.github/workflows/mint-inngest-bootstrap-tag.yml` (`L133` `installation-id`; note: auto-fires on `#13472` merge and legitimately exits `result=noop` because zero baked `cp` carriers or `Dockerfile` lines change).
  - `.github/workflows/scheduled-terraform-drift.yml` (`L1519` `installation-id`, plus `L1713-1714,1749,1816-1817,1886,1890` Actions event policy titles/body/email subject).
  - `.github/workflows/weakness-miner.yml` (`L112` `installation-id`).
  - `.github/actions/mint-infra-app-token/action.yml` (`L45` description).
  - `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh` (`GH_INSTALLATION_ID="188937241"` and `GH_REPO_FULL="soleur-ai/soleur"`).
- **Workflow repository guards & watch/probe scripts:**
  - `.github/workflows/code-quality-followups-watch.yml` (3 job `if:` guards → `'soleur-ai/soleur'`), `.github/workflows/shard-balance-watch.yml` (1 guard), `.github/workflows/wallclock-p90-watch.yml` (1 guard).
  - `.github/workflows/inngest-provision-rehearsal.yml` (3 `RUN_URL` lines → `https://github.com/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}`).
  - `scripts/watch-shard-balance-11564.sh` (`GH_REPO` default), `scripts/watch-wallclock-p90-11774.sh` (`GH_REPO` default), `scripts/watch-lint-ratchet-reeval-10515.sh` (`L90,147` `repo:soleur-ai/soleur`; preserve `orgs/jikig-ai/settings/billing/usage` historical billing endpoint!), `scripts/inngest-provision-rehearsal-probe.sh` (`L22`), `scripts/followthroughs/inngest-provision-rehearsal-capture.sh` (`L122-126`, strict `soleur-ai/soleur` regex & prefix strip).
- **Paired live-pin tests (lockstep updates):**
  - `tests/scripts/test-apply-github-infra-mint-shape.sh` (`L62` `"188937241"` + `L231-232` `RAW_URL` mutation anchor).
  - `tests/scripts/test-weakness-miner.sh` (`INSTALLATION_ID`, `REMOTE_PREFIX`, `31-installation-id-changed` anchor, H2 fixture, **and recomputed `WM_OPENPR_JOB_PIN` sha256** paired with the mandated `ADR-285` update in Phase 6).
  - `.github/scripts/test/test-bump-inngest-bootstrap-pin.sh` (`S18:bump-mint-exact` + fixture hygiene).
  - `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh` (`exact("app", ...)` + `app-scope` + fixture hygiene).
  - `apps/web-platform/infra/cf-access-deploy-token-mint.test.sh` (curl/gh matchers + `soleur-ai/soleur` assertions).
  - `plugins/soleur/test/terraform-drift-step-order.test.sh` (`L155-156` titles).
  - `scripts/watch-{code-quality-reeval-9730,brand-hex-triggers-11177,shard-balance-11564,wallclock-p90-11774,lint-ratchet-reeval-10515}.test.sh` and `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh`.
  - Explicitly untouched: `.github/workflows/board-status-sync.yml` (`#13474`), `plugins/soleur/test/operator-digest-workflow.test.sh` (permanent GDPR Art. 32 separation), synthetic `166065653` fixtures in `tests/scripts/test-infra-privileged-tier-census.sh`, `scripts/verify-marketplace-ruleset.test.sh`, and `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh:251` (run unmodified to verify green).

#### Phase 3: All 5 OCI / GHCR / Zot Pipelines + Non-Starving Dual-Org Zot Mirroring
- **Pipeline 1 — `soleur-web-platform`:**
  - `.github/workflows/web-platform-release.yml` (`L130` `docker_image`, `L1635` deploy payload → `ghcr.io/soleur-ai/soleur-web-platform`) + `plugins/soleur/test/zot-bridge-marker-emission.test.sh` (`L230,570`).
  - `.github/actions/dispatch-web-redeploy/track.sh` (`L159`) + `tests/scripts/test-dispatch-web-redeploy.sh` (`L243`).
  - `.github/workflows/apply-deploy-pipeline-fix.yml` (`L2355`) + `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh` (`L614`).
  - `.github/workflows/apply-web-platform-infra.yml` (`L4648,5093` `IMAGE_REPO` in `web_host_create`/`web_host_replace`; keep `L788-789` `#12937` v0.415.0 recovery hint aligned with `server.tf`).
  - `scripts/image-cve-scan.sh` (`L94` `IMAGE_REPO` default) + `scripts/image-cve-scan.test.sh` (`L294,446,449`).
- **Pipeline 2 — `soleur-inngest-bootstrap` (CTO Ruling 2 + Non-Starving Live-First Dual-Org Zot Push):**
  - `.github/workflows/build-inngest-bootstrap-image.yml` (`L339,564,668` `IMAGE: ghcr.io/soleur-ai/soleur-inngest-bootstrap`; in the Zot mirror step `L832-936`, reuse one GHCR `SRC_DIGEST` read and loop `for ns in jikig-ai soleur-ai` — mirroring live-consumed `127.0.0.1:5000/jikig-ai/soleur-inngest-bootstrap:$TAG` **first** and `127.0.0.1:5000/soleur-ai/soleur-inngest-bootstrap:$TAG` second — with non-starving per-leg failure accumulation, digest parity + dark-launched `crane validate --remote` on BOTH legs, `mirror_status=ok` requiring **both** legs to pass before `bump-cloud-init-pin` proceeds, and `mirror_only=true` exiting `1` if either leg fails).
  - Lockstep test update: `apps/web-platform/infra/inngest-bootstrap-mirror-only.test.sh` (`L353,414` structural regex pins, `L532`, plus dual-leg happy + partial-failure assertions).
  - `.github/workflows/deploy-inngest-image.yml` (`L83` deploy payload → `ghcr.io/soleur-ai/soleur-inngest-bootstrap`) + `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh` (`L302`).
  - `.github/scripts/bump-inngest-bootstrap-pin.sh` (`L139` `IMAGE='ghcr.io/soleur-ai/soleur-inngest-bootstrap'`, `L242` `REPO` fallback `soleur-ai/soleur`, `L536` ADR-232 URL; extract `readonly PIN_REPO='jikig-ai/soleur-inngest-bootstrap'` with a `#13477` `SOLEUR-DEBT` retirement marker across the 5 cloud-init grep/rewrite sites `L149,156,308-309,430-431` per CTO Ruling 2 + Plan Review T3) + `.github/scripts/test/test-bump-inngest-bootstrap-pin.sh`.
  - `.github/scripts/vinngest-digest-freshness.sh` (`L105` `IMAGE` default → `ghcr.io/soleur-ai/soleur-inngest-bootstrap`, plus explicit `VDF_MIN_TAG="${VDF_MIN_TAG:-v1.1.77}"` semver-validated cutover floor skipping unpinned pre-cutover tags strictly `< $VDF_MIN_TAG` while still failing loud if any pinned tag is `< $VDF_MIN_TAG` or unresolvable — eliminates weekly Slack false-alerts on historical `ghcr.io/jikig-ai/*` tags!) + `.github/scripts/test/test-vinngest-digest-freshness.sh` (including cutover-floor + pinned-below-floor assertions).
  - `.github/scripts/mint-inngest-bootstrap-tag.sh` (`L192` `REPO` fallback → `soleur-ai/soleur`) + `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh`.
- **Pipelines 3 & 4 — `soleur-inngest-config` & `cosign` (ADR-340 Option C 4-Leg Non-Starving Dual-Org Zot Push):**
  - `.github/workflows/build-inngest-config-bundle.yml`:
    - Flip `L53` (`IMAGE: ghcr.io/soleur-ai/soleur-inngest-config`) and `L134` (`IDENTITY_REGEXP` → `soleur-ai/soleur`).
    - Keep immediate `exit 0` inside `degraded()` for pre-copy fatal stages (`bridge_down`, `crane_download`, `crane_checksum`, `crane_extract`) so `SENTINEL_REACHED == 0` stays intact.
    - Introduce a concise `mirror_leg <src> <dst> <expected_digest> <reason_prefix>` helper executing all 4 Zot targets live-first: `jikig-ai/soleur-inngest-config:v${VERSION}`, `soleur-ai/soleur-inngest-config:v${VERSION}`, `jikig-ai/cosign:v3.1.1`, `soleur-ai/cosign:v3.1.1` — accumulating any failed `dst` + `reason` without starving remaining legs, emitting single-line `mirror_status=degraded` + failed destinations to `$GITHUB_OUTPUT` and a `DO NOT PROMOTE` warning in the mirror step's `$GITHUB_STEP_SUMMARY` (no redundant cross-step plumbing into `Emit published digest`).
  - `plugins/soleur/test/inngest-config-bundle-mirror.test.sh`: update `struct.py` (`L229-239`), `mutate.py` (`L760-770`), `degraded_ok` (`L463-479`), argv-strict `crane` stub (4 legs), and partial-failure assertions (primary fail + legacy ok; primary ok + legacy fail) while preserving `MIN_ASSERTIONS` (`L939`).
  - `.github/workflows/diagnose-inngest-verify.yml` (`L74` `BREF` → `ghcr.io/soleur-ai/soleur-inngest-config`, `L77` `IDENTITY_REGEXP` → `(jikig-ai|soleur-ai)/soleur`).
- **Pipeline 5 — `iron-proxy`:**
  - `scripts/iron-proxy-image-mirror.sh` (`L68` regex `^soleur-ai/[a-z0-9._-]+$`), `apps/web-platform/infra/iron-proxy-image.provenance.md` (`L19` `mirror_repo` → `soleur-ai/iron-proxy`), `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` (`L105-108,118,134,398,426,522-523`).
- **D10 Emergency Recut Gate (CTO Ruling 3):**
  - `scripts/registry-pull-path-health.sh` (`L238-251` `REQUIRED_PINS` + `CONDITIONAL_PINS` → `soleur-ai/*`, preserving `FLOOR=4`) + `tests/scripts/test-registry-pull-path-health.sh` (`L57-59`) + `tests/scripts/test-registry-gate-mutation-battery.sh` (`L298`).

#### Phase 4: Marketplace Manifest, CI Guards & `pull_request_target` Actions Event Policy
- `infra/github/soleur-marketplace-manifest.json`: flip `.description` (`L4`) and `.plugins[0].source.url` (`L21`, `"https://github.com/soleur-ai/soleur.git"`); preserve `"name": "soleur-marketplace"`, keyless `plugins[0]` (ADR-182), and `jean.deruelle@jikigai.com`.
- `scripts/marketplace-manifest-validate.sh` (`L140-141` `src_url` regex & message → `soleur-ai/soleur`) + `scripts/marketplace-manifest-validate.test.sh` (`L108,111,114`, preserving non-canonical SSH/no-`.git`/trailing-slash must-PASS fixtures).
- `.github/workflows/scheduled-marketplace-drift.yml` (`MANIFEST_URL`, `PLUGIN_URL`, `src_url` regex, issue body strings, comments → `soleur-ai/*`; keep `soleur-marketplace` name and `jean.deruelle@jikigai.com`) + `scripts/marketplace-drift-check.test.sh`.
- `.github/workflows/test-pretooluse-hooks.yml` (`L80` `plugin_marketplaces` → `'https://github.com/soleur-ai/soleur-marketplace.git'`; keep `plugins: 'soleur@soleur-marketplace'`).
- `scripts/verify-published-manifest.sh` (`L5,21` `RAW_URL` default → `soleur-ai/soleur-marketplace`).
- `scripts/plugin-delivery-canary.sh` (`L98-99` `REPO`/`MARKETPLACE_REPO` → `soleur-ai/*`; keep `PLUGIN_ID="soleur@soleur-marketplace"`) + `scripts/plugin-delivery-canary.test.sh` (`L767`).
- `scripts/plugin-legacy-resolver-probe.sh`: keep scalar `.target_repo: "soleur-ai/soleur"` for backwards compatibility, add `.target_repos: ["soleur-ai/soleur", "jikig-ai/soleur"]` by default (single `[$target]` when `--repo` is supplied), match via `any($targets[]; same_repo($r; .))`, and fail closed (`exit 2`) if the target list is empty + `scripts/plugin-legacy-resolver-probe.test.sh`.
- `scripts/audit-ruleset-bypass.sh` (`L50` `RULESET_URL` → `soleur-ai/soleur/rulesets/14145388`).
- `scripts/rotate-sentry-actions-ro-token.sh` (`L11,87` `GH_REPO_PINNED` → `github.com/soleur-ai/soleur`; preserve `ORG="jikigai-eu"` and `ORG_HOST="https://jikigai-eu.sentry.io"`!) + `scripts/rotate-sentry-actions-ro-token.test.sh`.
- `scripts/actions-event-policy-canonical.json` (`L2` `"repository": "soleur-ai/soleur"`) + `scripts/actions-event-policy.test.sh` (11 refs).

#### Phase 5: Day-0 Primary Conversion, Manifests, npm OIDC Metadata & Eleventy Core Data
- **Eleventy core data (`plugins/soleur/docs/_data/`):**
  - `site.json` (`L7` `"github": "https://github.com/soleur-ai/soleur"`; preserve `L11` `linkedinCompany: "https://www.linkedin.com/company/jikigai/"`).
  - `github.js` & `githubStats.js` (CPO Condition 1 + Plan Review): resolve `const repo = process.env.GITHUB_REPOSITORY === "jikig-ai/soleur" ? "jikig-ai/soleur" : "soleur-ai/soleur";` **at call time** inside `fetchGithub()` and `fetchGithubStats()` (not module-load `const`). Add unit tests in existing `plugins/soleur/test/github-stats-data.test.ts` and `plugins/soleur/test/plugin-version-fallback.test.ts` (saving/restoring `process.env.GITHUB_REPOSITORY` in `restoreEnv()`).
- **Day-0 Eleventy pages (pure URL-copy swap; zero layout/DOM change):**
  - `plugins/soleur/docs/pages/getting-started.njk` (`L60,82,92` install `<pre><code>` blocks → `soleur-ai/*`; preserve `L22` `ops@jikigai.com`).
  - `plugins/soleur/docs/pages/changelog.njk` (`L21` releases link → `{{ site.github }}/releases`, single-sourced from `site.json` per CMO T1).
- **Plugin version script & sibling tests:**
  - `plugins/soleur/scripts/plugin-version.sh` (`L57-58` `REPO_URL` & `COMPARE_API` → `soleur-ai/soleur`; preserve `-q -fsSL --proto =https --proto-redir =https --max-redirs 5` from `#13470`).
  - Lockstep test updates: `plugins/soleur/test/plugin-version.test.sh` (6 lines) and `plugins/soleur/test/version-banner-hook.test.sh` (9 lines).
- **Harness manifests & root repo conversion files:**
  - All 4 `plugins/soleur/.{claude,codex,antigravity,devin}-plugin/plugin.json` (`L10` `"repository"` → `"https://github.com/soleur-ai/soleur"`; preserve keyless manifest, `jean.deruelle@jikigai.com`, and `developerName: "Jikigai"`).
  - `.devin/config.json` (`L5` `.requiredPlugins[0].url` → `"https://github.com/soleur-ai/soleur.git"`).
  - `.cursor-plugin/marketplace.json` (`L4` `.owner.name` → `"soleur-ai"`) + `plugins/soleur/test/cursor-plugin.test.ts` (`L98`).
  - `README.md` (`L7` **both** shields.io badge URL and `/releases` link target, plus `L21,33,77,86,92,112`), `plugins/soleur/README.md` (`L12,20,46,51,396,404,422,428,448,522,737`; preserve `L749` `Jikigai`), `CONTRIBUTING.md` (`L10` + `L165` **all 3** `jikig-ai` substrings on the keyless-manifest line; preserve `Jikigai` & `legal@jikigai.com`), `LICENSE` (`L23` URL only; preserve `Jikigai` licensor verbatim on `L6,8,12,16`), `plugins/soleur/LICENSE` (`L23` URL only), `.github/ISSUE_TEMPLATE/bug_report.yml` (`L35`).
  - `.github/FUNDING.yml`: flip `github: [jikig-ai]` → `github: [soleur-ai]` (operator confirmed `soleur-ai` is enrolled in GitHub Sponsors).
- **npm OIDC Trusted Publishing package metadata (CTO Ruling 4 / SpecFlow C4):**
  - `packages/opencode-plugin/package.json` (`L34` `"url": "git+https://github.com/soleur-ai/soleur.git"`; preserve `L30` `"author": "Jean Deruelle <jean.deruelle@jikigai.com>"`), `packages/opencode-plugin/README.md` (`L41`), `.github/workflows/npm-publish.yml` (`L81`), `.github/scripts/npm-oidc-diagnose.sh` (`L51`), `plugins/soleur/test/npm-publish-oidc.test.sh` (`L850,853,981,985,987`).

#### Phase 6: Architecture Records (`ADR-340` & `ADR-285` Addenda + C4 Diagrams)
- Amend `knowledge-base/engineering/architecture/decisions/ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md` with a concise `## Phase B Cutover Addendum (#13472, 2026-12-04)` recording: (1) verified `soleur-ai` GitHub App `installation_id`s (`soleur-infra=188937241`, `soleur-ai=188936549`), (2) producer-first live-first dual-org Zot mirroring (`build-inngest-bootstrap-image.yml` + 4-leg `build-inngest-config-bundle.yml`) and `#13477` deferral of `zot_mirror_repo` + `variables.tf` + 5-way probe/pin flip, (3) `actions-event-policy-canonical.json` transfer parity gate, (4) explicit `#13472` post-transfer fix-forward-only rollback asymmetry (reverting `#13472` post-transfer is a multi-surface Sev-1 matching Decision 6), and (5) soak-window `registry-luks-recut` backfill note (`build-inngest-bootstrap-image.yml -f mirror_only=true` + `crane copy` for `jikig-ai/soleur-web-platform:latest` and `jikig-ai/cosign:v3.1.1`).
- Amend `knowledge-base/engineering/architecture/decisions/ADR-285-bot-prs-are-authored-pushed-and-armed-by-the-soleur-infra-app.md` (mandated by `tests/scripts/test-weakness-miner.sh:321`) recording the deliberate `WM_OPENPR_JOB_PIN` re-pin for `soleur-ai`'s `soleur-infra` installation `188937241`.
- Update all 16 `jikig-ai` prose/edge references (including `166065653` → `188937241` at `L778`) in `knowledge-base/engineering/architecture/diagrams/model.c4` (preserving legal-entity `Jikigai` / `jikigai-eu` / `ops@jikigai.com` mentions and all 9 `c4-count-parity` clauses).
- Run `bash scripts/regenerate-c4-model.sh` to refresh `knowledge-base/engineering/architecture/diagrams/model.likec4.json` and verify `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS) + `cd apps/web-platform && ./node_modules/.bin/vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts`.

#### Phase 7: Pre-Transfer Verification Battery & Draft PR Handoff
- Run full local verification across all touched suites + repo-global ratchets/censuses:
  - Offline Terraform `init -backend=false && validate` on all 3 roots.
  - All updated bash/bun/vitest suites (`test-apply-github-infra-mint-shape.sh`, `test-weakness-miner.sh`, `test-infra-privileged-tier-census.sh`, `test-bump-inngest-bootstrap-pin.sh`, `test-mint-inngest-bootstrap-tag.sh`, `test-vinngest-digest-freshness.sh`, `cf-access-deploy-token-mint.test.sh`, `inngest-config-bundle-mirror.test.sh`, `inngest-bootstrap-mirror-only.test.sh`, `zot-bridge-marker-emission.test.sh`, `test-dispatch-web-redeploy.sh`, `06-s4-guard2-rows13-24.sh`, `image-cve-scan.test.sh`, `cd apps/web-platform && ./node_modules/.bin/vitest run test/infra/iron-proxy-image-pin.test.ts test/c4-code-syntax.test.ts test/c4-render.test.ts`, `test-registry-pull-path-health.sh`, `test-registry-gate-mutation-battery.sh`, `marketplace-manifest-validate.test.sh`, `marketplace-drift-check.test.sh`, `plugin-delivery-canary.test.sh`, `plugin-legacy-resolver-probe.test.sh`, `rotate-sentry-actions-ro-token.test.sh`, `actions-event-policy.test.sh`, `verify-marketplace-ruleset.test.sh`, `terraform-drift-step-order.test.sh`, all 5 `watch-*.test.sh`, `inngest-provision-rehearsal-capture.test.sh`, `plugin-version.test.sh`, `version-banner-hook.test.sh`, `github-stats-data.test.ts`, `plugin-version-fallback.test.ts`, `cursor-plugin.test.ts`, `components.test.ts`, `npm-publish-oidc.test.sh`, `web-zot-consumer-probe.test.sh`, `c4-count-parity.test.sh`).
  - Repo-global ratchets & workflow caps: `bun test plugins/soleur/test/workflow-file-size.test.ts`, `python3 scripts/lint-encryption-posture.py`, `python3 scripts/lint-actions-event-policy.py`, `.claude/hooks/grep-q-pipe-guard.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`, `plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `scripts/guard-vacuity-floor.test.sh`, `scripts/lint-orphan-test-suites.sh`, `npx @11ty/eleventy` build check.
- Open PR as **Draft** with `semver:patch` label, plain-language public `## Changelog` (rendered directly onto `soleur.ai/changelog/`, free of internal Terraform/Zot/installation-ID detail, using CMO's pre-`v3.417.3` upgrade wording: *"Soleur's GitHub home has moved to `github.com/soleur-ai/soleur` (existing installs continue working via GitHub redirects). If you are on a version earlier than `v3.417.3`, run `claude plugin marketplace update soleur-marketplace && claude plugin update soleur@soleur-marketplace` and restart Claude Code so `/soleur:version` update checks stay active."*), `Closes #13472` (and non-closing `Ref #13478`, `Blocks #13473` — zero closing keywords adjacent to `#13473` or `#13478`), and confirm all non-org-coupled CI checks turn green on `jikig-ai/soleur` (verifying `infra-validation.yml` `plan` behavior with `jikig-ai/soleur`'s `github.token` against `owner = "soleur-ai"`; if provider `Configure()` 403s pre-transfer, classify `plan` as org-coupled).

## Files to Edit

### Terraform Roots (9 files)
- `infra/github/main.tf`
- `infra/github/variables.tf`
- `infra/github/repository-marketplace.tf`
- `infra/github/ruleset-marketplace-pr-required.tf`
- `infra/github/soleur-marketplace-manifest.json`
- `infra/github/README.md`
- `apps/web-platform/infra/main.tf`
- `apps/web-platform/infra/git-data-root-key/main.tf`
- `apps/web-platform/infra/git-data-root-key/variables.tf`

### GitHub Actions Workflows, Composite Actions & Scripts (24 files)
- `.github/workflows/apply-github-infra.yml`
- `.github/workflows/apply-deploy-pipeline-fix.yml`
- `.github/workflows/apply-web-platform-infra.yml`
- `.github/workflows/build-inngest-bootstrap-image.yml`
- `.github/workflows/build-inngest-config-bundle.yml`
- `.github/workflows/code-quality-followups-watch.yml`
- `.github/workflows/deploy-inngest-image.yml`
- `.github/workflows/diagnose-inngest-verify.yml`
- `.github/workflows/inngest-provision-rehearsal.yml`
- `.github/workflows/mint-inngest-bootstrap-tag.yml`
- `.github/workflows/npm-publish.yml`
- `.github/workflows/scheduled-marketplace-drift.yml`
- `.github/workflows/scheduled-terraform-drift.yml`
- `.github/workflows/shard-balance-watch.yml`
- `.github/workflows/test-pretooluse-hooks.yml`
- `.github/workflows/wallclock-p90-watch.yml`
- `.github/workflows/weakness-miner.yml`
- `.github/workflows/web-platform-release.yml`
- `.github/actions/dispatch-web-redeploy/track.sh`
- `.github/actions/mint-infra-app-token/action.yml`
- `.github/scripts/bump-inngest-bootstrap-pin.sh`
- `.github/scripts/mint-inngest-bootstrap-tag.sh`
- `.github/scripts/npm-oidc-diagnose.sh`
- `.github/scripts/vinngest-digest-freshness.sh`

### Ops, Marketplace, Registry & Policy Scripts (17 files)
- `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh`
- `apps/web-platform/infra/iron-proxy-image.provenance.md`
- `scripts/actions-event-policy-canonical.json`
- `scripts/audit-ruleset-bypass.sh`
- `scripts/image-cve-scan.sh`
- `scripts/inngest-provision-rehearsal-probe.sh`
- `scripts/iron-proxy-image-mirror.sh`
- `scripts/marketplace-manifest-validate.sh`
- `scripts/plugin-delivery-canary.sh`
- `scripts/plugin-legacy-resolver-probe.sh`
- `scripts/registry-pull-path-health.sh`
- `scripts/rotate-sentry-actions-ro-token.sh`
- `scripts/verify-published-manifest.sh`
- `scripts/watch-lint-ratchet-reeval-10515.sh`
- `scripts/watch-shard-balance-11564.sh`
- `scripts/watch-wallclock-p90-11774.sh`
- `scripts/followthroughs/inngest-provision-rehearsal-capture.sh`

### Day-0 Docs, Plugin Manifests, npm Package & Eleventy Core Data (21 files)
- `README.md`
- `CONTRIBUTING.md`
- `LICENSE`
- `.github/FUNDING.yml`
- `.github/ISSUE_TEMPLATE/bug_report.yml`
- `.devin/config.json`
- `.cursor-plugin/marketplace.json`
- `packages/opencode-plugin/package.json`
- `packages/opencode-plugin/README.md`
- `plugins/soleur/LICENSE`
- `plugins/soleur/README.md`
- `plugins/soleur/.antigravity-plugin/plugin.json`
- `plugins/soleur/.claude-plugin/plugin.json`
- `plugins/soleur/.codex-plugin/plugin.json`
- `plugins/soleur/.devin-plugin/plugin.json`
- `plugins/soleur/scripts/plugin-version.sh`
- `plugins/soleur/docs/_data/site.json`
- `plugins/soleur/docs/_data/github.js`
- `plugins/soleur/docs/_data/githubStats.js`
- `plugins/soleur/docs/pages/getting-started.njk`
- `plugins/soleur/docs/pages/changelog.njk`

### Architecture & C4 Diagrams (4 files)
- `knowledge-base/engineering/architecture/decisions/ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md`
- `knowledge-base/engineering/architecture/decisions/ADR-285-bot-prs-are-authored-pushed-and-armed-by-the-soleur-infra-app.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (regenerated via `scripts/regenerate-c4-model.sh`)

### Paired Tests (34 files)
- `.github/scripts/test/test-bump-inngest-bootstrap-pin.sh`
- `.github/scripts/test/test-mint-inngest-bootstrap-tag.sh`
- `.github/scripts/test/test-vinngest-digest-freshness.sh`
- `apps/web-platform/infra/cf-access-deploy-token-mint.test.sh`
- `apps/web-platform/infra/inngest-bootstrap-mirror-only.test.sh`
- `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`
- `plugins/soleur/test/cursor-plugin.test.ts`
- `plugins/soleur/test/github-stats-data.test.ts`
- `plugins/soleur/test/inngest-config-bundle-mirror.test.sh`
- `plugins/soleur/test/npm-publish-oidc.test.sh`
- `plugins/soleur/test/plugin-version-fallback.test.ts`
- `plugins/soleur/test/plugin-version.test.sh`
- `plugins/soleur/test/terraform-drift-step-order.test.sh`
- `plugins/soleur/test/version-banner-hook.test.sh`
- `plugins/soleur/test/zot-bridge-marker-emission.test.sh`
- `scripts/actions-event-policy.test.sh`
- `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh`
- `scripts/image-cve-scan.test.sh`
- `scripts/marketplace-drift-check.test.sh`
- `scripts/marketplace-manifest-validate.test.sh`
- `scripts/plugin-delivery-canary.test.sh`
- `scripts/plugin-legacy-resolver-probe.test.sh`
- `scripts/rotate-sentry-actions-ro-token.test.sh`
- `scripts/watch-brand-hex-triggers-11177.test.sh`
- `scripts/watch-code-quality-reeval-9730.test.sh`
- `scripts/watch-lint-ratchet-reeval-10515.test.sh`
- `scripts/watch-shard-balance-11564.test.sh`
- `scripts/watch-wallclock-p90-11774.test.sh`
- `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh`
- `tests/scripts/test-apply-github-infra-mint-shape.sh`
- `tests/scripts/test-dispatch-web-redeploy.sh`
- `tests/scripts/test-registry-gate-mutation-battery.sh`
- `tests/scripts/test-registry-pull-path-health.sh`
- `tests/scripts/test-weakness-miner.sh`

## Files to Create

None — all deliverables edit existing files or regenerate `model.likec4.json` in place.

## Open Code-Review Overlap

Checked 101 open `code-review` issues via `gh issue list --label code-review --state open --limit 200` + standalone `jq`:

- `#13327` (`test(infra): close three P3 gaps in the iron-proxy mirror guards` — active in sibling worktree `feat-one-shot-13327-iron-proxy-mirror-guard-p3s`): **Acknowledge.** Separate guard-hardening PR in flight; `#13472` updates only the org string in `iron-proxy-image-mirror.sh`, `iron-proxy-image.provenance.md`, and `iron-proxy-image-pin.test.ts` and will rebase cleanly if `#13327` merges first.
- `#12784` (`infra(alerts): anchor inngest_luks_wrong_volume needles`), `#11171` (`inner-c stage grammar`), `#10462` (`rename zot fill-rate probe`), `#10243` (`nft comment correction`), `#8487` (`capability-gate corpus follow-ups`), `#7098` (`audit 56 run: bodies whose set omits -e`), `#3829` (`new Sentry monitor type -> sentry-scrub.ts`), `#3220` (`postmerge verification of trigger-bearing migrations`), `#2197` (`SubscriptionStatus refactor`): **Acknowledge.** All 9 are unrelated concerns in separate cleanup cycles; `#13472` preserves `set -euo pipefail` in all touched steps and does not alter alert needles, firewall rules, or migrations.

## Alternative Approaches Considered

| Alternative | Why Rejected | Tracking Issue for Deferred Scope |
|---|---|---|
| Flip `zot-registry.tf` (`zot_mirror_repo`) or `apps/web-platform/infra/variables.tf` in `#13472` | Both trigger `.github/workflows/registry-host-replace-dispatch.yml` (fails toward un-gated live Zot replace on watermark miss); `cloud-init-registry.yml` is already 301-safe (CTO Ruling 1 + Plan Review) | `#13477` |
| Flip all 5 interlocked consumer/probe/pin files (`variables.tf:image_name`, `web-probe.tf`, `cloud-init*.yml`, `ci-deploy.sh:ALLOWED_IMAGES`) in `#13472` | Causes immediate `web-1` `web-zot-consumer-probe` 404 Better Stack paging before `soleur-ai/*` images exist in Zot AND creates ForceNew `hcloud_server.inngest` drift requiring an unplanned `inngest-host-replace` (CTO Ruling 2) | `#13477` |
| Flip `board-status-sync.yml` (`166065918` → `188937277`) in `#13472` | Kanban Project v2 still lives under `jikig-ai/projects/2`; flipping early immediately 403s all board syncs | `#13474` |
| Split `#13472` into separate Terraform, CI, OCI, Marketplace, and Docs PRs | Cross-coupled CI guards (`marketplace-manifest-guard`, `actions-event-policy`, `apply-github-infra.yml` + `RAW_URL`, `version-bump-and-release.yml` + `npm-publish.yml`) require atomic merge so `soleur-ai/soleur` never enters a half-migrated state | Single atomic Cutover PR (`#13472`) |
| Mint a new ADR-341 for org-migration invariants | Duplicates `ADR-340` which already landed on `origin/main` in PR `#13492` | Amend `ADR-340` + `ADR-285` in `#13472` |
| Bundle secondary Eleventy pages (6 `.njk`), `schedule/SKILL.md` (`L326,452`), blog posts (16), `dns.tf`, `betterstack-logs-alerts.tf`, `git-data-birth-disclosure.yml`, `update-ci-required-ruleset.sh`, `merge-bypass-audit.sh`, `preflight-required-check-bypass.sh`, `trusted-verdict.sh`, and `encryption-posture-ledger.json` `L395` in `#13472` | All are 301-safe or non-blocking Wave 2 content/runbook items outside Day-0 cutover | `#13476` (prompt Day-0/Day-1 Wave 2 sweep) & `#13475` |
| Bundle `compliance-posture.md` GitHub DPA row & 7 paired `docs/legal/*` mirrors in `#13472` | Requires CLO Phase 5.5 attestation and Tier 3 legal SHA re-pinning | `#13475` |

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - **Broken Claude Code / Codex / Devin / Cursor plugin installs & updates:** A malformed `soleur-marketplace-manifest.json` (or `github_repository_file.marketplace_manifest` destroy) returns 404 or bricks `claude plugin install/update soleur@soleur-marketplace` for every user.
  - **Broken `@soleur/opencode` npm releases:** Stale `packages/opencode-plugin/package.json:repository.url` breaks npm OIDC Trusted Publishing provenance immediately upon `#13472` merge.
  - **Production deploy & Inngest config-refresh failure:** Broken `soleur-infra` installation ID (`188937241`), wrong `IDENTITY_REGEXP`, or starving live-consumed `jikig-ai/*` Zot legs stalls web deploys (withholding `GITHUB_APP_PRIVATE_KEY` overlay per ADR-241 D10) or starves `soleur-inngest` config refreshes.
  - **Broken `soleur.ai` getting-started/changelog docs & `/soleur:version` update checks:** Broken `_data/github*.js` or `plugin-version.sh` URLs degrade onboarding install snippets and release feeds.
- **If this leaks, the user's [data / workflow / money] is exposed via:** Misconfigured Terraform `provider "github"` installation scoping or accidental `actions/policies` drop could expose or deadlock Tier-B `infra-privileged` CI workflows; accidental inclusion of private `jikig-ai/operator-digest` or `Jikigai` legal-entity changes would violate GDPR Art. 32 separation and controller attribution (`ADR-340`).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single broken `soleur-marketplace` manifest, failed Cosign/OCI deploy withholding `GITHUB_APP_PRIVATE_KEY`, or broken `@soleur/opencode` publish immediately breaks active users or production operations, matching the brainstorm's unconditional `single-user incident` classification (ADR-267).
- **CPO Plan-Time Sign-Off:** `APPROVED WITH CONDITIONS` (2026-12-04 — all 3 conditions folded into Phases 4–7).
- **Review-time enforcement:** `soleur:engineering:review:user-impact-reviewer` will be invoked automatically at PR review time (`plugins/soleur/skills/review/SKILL.md` conditional-agent block).

> **Sharp Edge:** A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Every required line and CPO sign-off condition is populated above.

## Observability

```yaml
liveness_signal:
  what: "GitHub Actions scheduled-terraform-drift (3 TF roots + actions-event-policy), scheduled-marketplace-drift (manifest pointer + uncredentialed delivery canary), scheduled-vinngest-digest-freshness (post-cutover pinned tag reconciler), web-zot-consumer-probe Better Stack heartbeats (web-1/web-2), and post-merge apply-github-infra / apply-web-platform-infra / web-platform-release runs"
  cadence: "web-zot-consumer-probe every 180s (grace 60s); scheduled-terraform-drift 2x/day; scheduled-marketplace-drift daily; scheduled-vinngest-digest-freshness weekly; apply/release per push to main"
  alert_target: "Better Stack email alert (ops@jikigai.com), Sentry cron monitors (jikigai-eu), Slack alerts (vinngest freshness), and automated GitHub infra-drift / marketplace-drift issues on soleur-ai/soleur"
  configured_in: "apps/web-platform/infra/web-probe.tf, .github/workflows/scheduled-terraform-drift.yml, .github/workflows/scheduled-marketplace-drift.yml, .github/workflows/scheduled-vinngest-digest-freshness.yml, .github/workflows/apply-github-infra.yml"

error_reporting:
  destination: "Sentry project web-platform (jikigai-eu via SENTRY_DSN) for deploy/runtime errors; GitHub Actions ::error:: annotations + auto-filed drift issues + Sentry cron check-in error status for CI/Terraform/marketplace pipelines"
  fail_loud: "apply-github-infra.yml emits ::error title=infra-app-installation:: on installation_id mismatch and aborts on destroy_count > 0; build-inngest-bootstrap-image.yml and build-inngest-config-bundle.yml emit mirror_status=degraded naming every failed Zot dst + DO-NOT-PROMOTE summary warning without starving live jikig-ai/* legs; registry-pull-path-health.sh aborts A1/A3 with classified crane error"

failure_modes:
  - mode: "infra/github apply plans destroy on github_repository_file.marketplace_manifest or installation ID mismatches 188937241"
    detection: "apply-github-infra.yml pre-apply installation-ID guard (L189) + destroy-guard-filter.jq (resource_deletes > 0) + post-apply verify-published-manifest.sh"
    alert_route: "GitHub Actions workflow failure notification + Sentry cron monitor on scheduled-terraform-drift.yml"
  - mode: "build-inngest-config-bundle.yml or build-inngest-bootstrap-image.yml fails to mirror to either live jikig-ai/* or soleur-ai/* on Zot"
    detection: "Live-first non-starving per-leg crane digest verification emitting mirror_status=degraded + failed dst list in step summary and GITHUB_OUTPUT (gating bump-cloud-init-pin on both-legs-ok)"
    alert_route: "GitHub Actions workflow summary DO-NOT-PROMOTE warning + mirror_only=true exit 1; web-zot-consumer-probe Better Stack heartbeat for bootstrap pin"
  - mode: "pull_request_target Actions event policies lost on cross-org transfer causing cla.yml/cla-evidence.yml startup_failure"
    detection: "scripts/apply-actions-event-policy.sh --check pre-merge in #13473 + scheduled-terraform-drift.yml 2x/day live policy check + plugins/soleur/scripts/required-absent-startup-failure.sh"
    alert_route: "Auto-filed Actions event policy drift issue on soleur-ai/soleur + Sentry cron monitor"
  - mode: "soleur-marketplace published manifest drifts or breaks plugin delivery post-cutover"
    detection: "scheduled-marketplace-drift.yml (direct raw.githubusercontent.com --max-redirs 0 fetch + uncredentialed plugin-delivery-canary.sh diff vs git archive)"
    alert_route: "Auto-filed marketplace-drift GitHub issue + Sentry cron monitor"

logs:
  where: "GitHub Actions run logs (apply-github-infra, apply-web-platform-infra, web-platform-release, build-inngest-bootstrap-image, build-inngest-config-bundle, scheduled-terraform-drift, scheduled-marketplace-drift, deploy-docs) and Better Stack Logs (web-1/web-2/inngest Vector pipelines)"
  retention: "GitHub Actions logs 90 days; Better Stack free-tier Logs 3 days; Sentry issues 90 days"

discoverability_test:
  command: "bash scripts/marketplace-manifest-validate.sh infra/github/soleur-marketplace-manifest.json"
  expected_output: "marketplace-manifest-validate: OK"
```

## Infrastructure (IaC)

All infrastructure changes in `#13472` are strictly declarative edits to existing Terraform roots and their CI apply/drift workflows (zero new servers, zero new volumes, zero new Doppler environments, and zero out-of-band host mutations per `hr-all-infrastructure-provisioning-servers`).

### Terraform changes

- **Root 1 — `infra/github/`** (R2 backend: `soleur-terraform-state`, key `github/terraform.tfstate`; `versions.tf` `required_version >= 1.6`, `integrations/github ~> 6.10` locked `6.12.1`): `main.tf` (`owner = "soleur-ai"`, legacy fallback `"188936549"`), `variables.tf` (`gh_owner` default `"soleur-ai"`), `repository-marketplace.tf` (`description`, in-place 0 destroy), `ruleset-marketplace-pr-required.tf` (`commit_message` `L201`, in-place 0 destroy), `soleur-marketplace-manifest.json`, `README.md`.
- **Root 2 — `apps/web-platform/infra/`** (R2 backend: `soleur-terraform-state`, key `web-platform/terraform.tfstate`; constraints in `main.tf`: `required_version >= 1.7`, `integrations/github 6.12.1`, `hcloud 1.63.0`, `cloudflare 4.52.7`, `doppler 1.21.2`, `better-uptime 0.20.17`, `logtail 11.2.0`, `random 3.9.0`, `tls 4.3.0`, `supabase 1.11.0`): **`main.tf` ONLY** (`owner = "soleur-ai"`, legacy fallback `"188936549"`). `variables.tf`, `zot-registry.tf`, `web-probe.tf`, `cloud-init*.yml`, `server.tf`, `dns.tf`, `betterstack-logs-alerts.tf`, and `web-host-birth-environment.tf` stay **untouched** so `registry-host-replace-dispatch.yml` never fires on merge.
- **Root 3 — `apps/web-platform/infra/git-data-root-key/`** (R2 partial backend: `soleur-terraform-state-privileged`, key `web-platform/git-data-root-key/terraform.tfstate`; constraints in `main.tf`: `required_version >= 1.7`, `integrations/github 6.12.1`, `doppler 1.21.2`, `hcloud 1.63.0`, `tls 4.3.0`): `main.tf` (`owner = "soleur-ai"`, legacy fallback `"188936549"`), `variables.tf` (description).
- **Sensitive variables & Doppler sources (zero new variables; zero `.terraform.lock.hcl` edits; CI `TERRAFORM_VERSION: "1.10.5"`):** Tier-B `TF_VAR_github_infra_app_*`, `TF_VAR_hcloud_token`, `TF_VAR_doppler_token_tf`, `TF_STATE_AWS_*`, `GIT_DATA_ROOT_STATE_AWS_*` from `soleur-infra-privileged/prd` via `.github/actions/infra-credentials` (`secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED`); `TF_VAR_cf_api_token*`, `TF_VAR_betterstack_api_token`, `TF_VAR_supabase_access_token` from `soleur/prd_terraform`; `TF_VAR_github_plan_actions_credential` from PR `github.token`.

### Apply path

**Chosen path:** In-place API-only Terraform reconciliation via existing GitHub Actions workflows — **zero host replacements, zero cloud-init re-runs, zero SSH bootstrap scripts, zero seconds of user-facing downtime**. Executed inside the `#13473` Cutover Handoff Contract (below): pre-apply R2 backups of all 3 state objects → Root 1 `apply-github-infra.yml` (`0 destroy`, in-place `marketplace_manifest` update) + Root 2 `apply-web-platform-infra.yml` (`0 destroy`, `0` SSH stage changes; `registry-host-replace-dispatch.yml` does **not** trigger) → Root 3 `apply-git-data-root-key.yml` (`workflow_dispatch` `confirm=APPLY-GIT-DATA-ROOT-KEY`, `0 add, 0 change, 0 destroy`). Fleet hosts (`registry`, `inngest`, `web-1`, `web-2`) remain untouched.

### Host fan-out

`#13472` **adds, edits, and triggers ZERO SSH `terraform_data` provisioners** under `apps/web-platform/infra/`. Full fleet census (verified against `apps/web-platform/infra/web-host-provisioner-parity.test.sh`, `FLEET_SSH_HOSTS = {"web-1", "web-2"}`):

| Provisioner Group | File | Sibling Classification (`plan-host-fanout.md`) | Touched / Triggered in `#13472`? |
|---|---|---|---|
| `web_bash_synthetic_install`, `host_kernel_marker_install`, `journald_persistent`, `nonlocal_bind_sysctl`, `disk_monitor_install`, `egress_gateway` + `_web2` twins (12) | `server.tf` | `twin` | No |
| `deploy_pipeline_fix` (local-exec) + `deploy_pipeline_fix_web2` (SSH) (2) | `server.tf` | `twin` | No (`ci-deploy.sh` dual-accept already delivered in `#13471`) |
| `infra_config_handler_bootstrap`, `web_1_host_key_probe` (2) | `server.tf` | `role-only` | No |
| `zot_consumer_probe_install` (1) | `server.tf` | `birth-covered` (held constant by CTO Ruling 2 so `web-1` never diverges or 404-pages) | No |
| Remaining 13 `web-1` host-hardening/probe provisioners (`apparmor_bwrap_profile` .. `send_failed_alert_probe`) | `server.tf` | `birth-covered` | No |
| `luks_monitor_token_install`, `luks_monitor_install`, `workspaces_boot_unlock_install` (3) | `workspaces-luks.tf` | `birth-covered` / `role-only` | No |
| `root_authorized_keys` (1) | `ci-ssh-key.tf` | `birth-covered` | No |

### Distinctness / drift safeguards

- **`dev != prd` & Tier-B isolation:** Unchanged (`soleur-infra-privileged/prd` and `soleur-git-data-root/prd` remain strictly isolated from `soleur/prd_terraform` and `soleur/dev`).
- **`lifecycle.ignore_changes`:** `hcloud_server.web` keeps `ignore_changes = [user_data, ssh_keys, image, placement_group_id]`; `registry`/`inngest`/`git_data`/`bastion` carry no `ignore_changes = [user_data]` and are protected by leaving `variables.tf`, `zot-registry.tf`, and all `cloud-init*.yml` untouched.
- **`0-destroy` & `prevent_destroy`:** `github_repository_file.marketplace_manifest` lacks `keep_on_destroy` at `6.12.1` and is protected by `apply-github-infra.yml`'s `destroy-guard-filter.jq` (`0 destroy`, no `[ack-destroy]`). All 5 `git-data-root-key` resources retain `lifecycle { prevent_destroy = true }`.
- **`web-host-birth-environment.tf` one-shot `import` block:** Retains `id = "soleur:web-platform-infra-apply:49861552"` + `prevent_destroy = true` (`#9060`). `#13473` snapshot diff verifies policy ID `49861552` survives transfer before `apply-web-platform-infra.yml` runs.
- **R2 state backend & drift continuity:** All 3 roots use `use_lockfile = false` serialized via workflow concurrency groups (`cancel-in-progress: false`); `scheduled-terraform-drift.yml` flips `installation-id` to `188937241` and Actions event policy titles to `soleur-ai/soleur`.

### Vendor-tier reality check

- **GitHub Team (`soleur-ai`, verified in `#13469`):** 2 seats, 60 concurrent hosted Actions jobs (ADR-032), rulesets, merge queue, environment required reviewers/deployment branch policies active. `jikig-ai` remains on Team until `#13477`.
- **Better Stack free tier:** `betterstack_paid_tier = false` unchanged; zero paid resources added; holding `web-probe.tf` prevents a 404 log storm against the 25k/day Logs ingest budget.
- **Cloudflare R2 & Doppler:** Zero new buckets, projects, environments, or configs created.

## Encryption Posture

No new persistent data store and no new cross-component or network connection is introduced by `#13472`, and `scripts/encryption-posture-ledger.json` is left untouched (static ADR-198 URL deferred to `#13475`/`#13476`). Existing Terraform roots repoint `provider "github"` to `soleur-ai`; below confirms the unchanged encryption posture of the existing stores and connections touched by this cutover:

```yaml
at_rest:
  - store: cloudflare_r2_bucket.terraform_state_and_privileged
    mechanism: "provider-managed:Cloudflare AICPA SOC 2 Type II (AES-256-GCM server-side encryption on R2 objects)"
    evidence: "https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/ (retrieved_on: 2026-08-20); buckets soleur-terraform-state and soleur-terraform-state-privileged (infra/github/main.tf, apps/web-platform/infra/main.tf, apps/web-platform/infra/git-data-root-key/main.tf)"
    defends_against: "physical-media compromise in Cloudflare R2 storage infrastructure; bucket-scoped Tier-B R2 keys isolate soleur-terraform-state-privileged from Tier-A prd_terraform credentials (ADR-241 D7)"
    does_not_defend: "compromise of Tier-B TF_STATE_AWS_* or GIT_DATA_ROOT_STATE_AWS_* R2 credentials, which can read sensitive attributes stored in clear inside terraform.tfstate"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed R2 server-side encryption; Cloudflare SOC 2 Type II report is NDA-gated"
in_transit:
  - connection: "GitHub Actions Terraform runners -> GitHub API (soleur-ai) & Cloudflare R2 state backend"
    enforced_at: "infra/github/main.tf, apps/web-platform/infra/main.tf, apps/web-platform/infra/git-data-root-key/main.tf (HTTPS R2 endpoint + integrations/github v6.12.1 HTTPS client)"
    tls: "HTTPS / TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "compromised Tier-B soleur-infra GitHub App private key or Doppler service token executing authorized API writes"
    disclosed_as: not-publicly-claimed
  - connection: "GitHub Actions OCI/Zot mirror workflows -> GHCR (ghcr.io/soleur-ai/*) & Cloudflare Tunnel Zot (registry.soleur.ai)"
    enforced_at: ".github/workflows/build-inngest-config-bundle.yml, .github/workflows/build-inngest-bootstrap-image.yml, .github/workflows/reusable-release.yml, scripts/iron-proxy-image-mirror.sh (crane/docker HTTPS + Cosign OIDC verification)"
    tls: "HTTPS / TLS 1.2+ (edge Cloudflare Tunnel TLS to web-2 connector; private-net hop to 10.0.1.30:5000 covered by existing ledger row 'web hosts -> zot registry' exception #6897)"
    cert_verification: "on"
    does_not_defend: "compromise of ZOT_PUSH_TOKEN or a malicious image signed by a compromised main-branch workflow"
    disclosed_as: not-publicly-claimed
```

## Architecture Decision (ADR/C4)

### ADR

Amend two existing ADRs in place (do NOT mint a duplicate ADR):
1. `knowledge-base/engineering/architecture/decisions/ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md` (`## Phase B Cutover Addendum (#13472, 2026-12-04)`): verified `soleur-ai` installation IDs (`soleur-infra=188937241`, `soleur-ai=188936549`); producer-first live-first dual-org Zot mirroring + `#13477` deferral of `zot_mirror_repo`/`variables.tf`/5-way probe-pin flip; `actions-event-policy-canonical.json` transfer parity gate; `#13472` post-transfer fix-forward-only rollback asymmetry; and soak-window `registry-luks-recut` Zot backfill note.
2. `knowledge-base/engineering/architecture/decisions/ADR-285-bot-prs-are-authored-pushed-and-armed-by-the-soleur-infra-app.md`: record the deliberate `WM_OPENPR_JOB_PIN` re-pin for `soleur-ai` installation `188937241` (mandated by `tests/scripts/test-weakness-miner.sh:321`).

### C4 views

All three C4 model files were read in full (`knowledge-base/engineering/architecture/diagrams/{spec.c4,views.c4,model.c4}`):
- **External human actors verified:** `emailSender`, `publicReader`, `supportUser`, `betaContact`, `contributor` (+ internal `founder`). All modeled; `publicReader` (`model.c4:109`) updates `jikig-ai/soleur` → `soleur-ai/soleur`.
- **External systems & containers verified:** 23 `#external` systems + `#selfhosted` `zotRegistry` + `platform` (`webapp`, `engine`, `plugin`, `grokBuild`, `infra`). Zero new elements or relationship topologies needed; `spec.c4` (54 lines) and `views.c4` (157 lines) contain 0 `jikig-ai` references.
- **In-scope `model.c4` updates (all 16 `jikig-ai` prose/edge references, plus `166065653` → `188937241` at `L778`):** `publicReader` (`L109`), `npmRegistry` (`L477`), `soleurMarketplace` (`L486`), `ghcr` (`L542`), `projectZot` (`L554`), `founder -> github` (`L652`), `founder -> soleurMarketplace` (`L770`), `github -> soleurMarketplace` (`L778`, 2 org hits + installation ID), `plugin -> github` comment & edge (`L782,788`), `github -> doppler` (`L873`, 2 hits), `hetzner -> zotRegistry` (`L938`, noting dual-org soak mirror), `github -> gitDataStore` (`L987`), and `betterstack -> github` (`L1114`). Legal-entity `Jikigai`, Sentry org `jikigai-eu`, and `ops@jikigai.com` remain verbatim.
- **Derived cardinality & regeneration check:** `bash scripts/regenerate-c4-model.sh` refreshes `model.likec4.json`; `bash plugins/soleur/test/c4-count-parity.test.sh` (currently 13/13 PASS) + `cd apps/web-platform && ./node_modules/.bin/vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts` re-run green after edits.

### Sequencing

The `ADR-340` / `ADR-285` addenda and `model.c4` / `model.likec4.json` updates land in `#13472` directly. Removing the dual-org soak note on `hetzner -> zotRegistry` follows in `#13477`.

## Guard Contract

`#13472` updates existing validation, mirror, and resolver guards to enforce the `soleur-ai` org boundary without weakening vacuity floors or dropping legacy safety coverage.

### Guard 1 — `marketplace-manifest-validate` (`scripts/marketplace-manifest-validate.sh`)

**Property.** Every valid `soleur-marketplace` manifest points `plugins[0].source.url` strictly at `soleur-ai/soleur` (HTTPS or SSH, optional `.git` / trailing `/`), carries `"name": "soleur-marketplace"`, and omits `version`/`ref`/`sha` on `plugins[0]`.

**Assembly.** `scripts/marketplace-manifest-validate.sh` (invoked by `.github/workflows/ci.yml` `guards-ruleset` and `scripts/marketplace-manifest-validate.test.sh`) and its live mirror in `.github/workflows/scheduled-marketplace-drift.yml` (`src_url` regex, tested by `scripts/marketplace-drift-check.test.sh`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Mutate `plugins[0].source.url` in manifest to `https://github.com/jikig-ai/soleur.git` (old org) | RED |
| 2 | Bypass or short-circuit validator dispatch so 0 files/checks execute (anti-vacuity floor in `marketplace-manifest-validate.test.sh`) | RED |
| 3 | Add a second entry in `plugins[]` after a compliant first entry with an invalid `source.url` or forbidden `version` key | RED |
| 4 | Suite harness mutation: break a predicate assertion helper in `marketplace-manifest-validate.test.sh` | RED |
| 5 | Non-canonical must-PASS input: `git@github.com:soleur-ai/soleur` (SSH URL without `.git`) with valid `soleur-marketplace` name | PASS |

### Guard 2 — `plugin-legacy-resolver-probe` (`scripts/plugin-legacy-resolver-probe.sh`)

**Property.** By default (when `--repo` is not overridden), the legacy resolver probe detects monorepo registrations pointing at EITHER `soleur-ai/soleur` OR pre-transfer `jikig-ai/soleur` in `known_marketplaces.json`, fails closed (`exit 2`) if the target list is empty, and reports `clean` for `soleur-ai/soleur-marketplace`.

**Assembly.** Default target-repo matcher (`any($targets[]; same_repo($r; .))`) and empty-target preflight in `scripts/plugin-legacy-resolver-probe.sh`, verified by `scripts/plugin-legacy-resolver-probe.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Fixture `known_marketplaces.json` contains a monorepo entry pointing to `jikig-ai/soleur` (pre-transfer legacy install) | RED (flagged legacy) |
| 2 | Fixture `known_marketplaces.json` contains a monorepo entry pointing to `soleur-ai/soleur` (post-transfer misconfiguration) | RED (flagged legacy) |
| 3 | Pass empty `--repo ""` or remove the empty-target preflight so 0 targets are evaluated | RED (`exit 2` fail-closed) |
| 4 | Fixture contains a compliant `soleur-ai/soleur-marketplace` entry followed by a second legacy `jikig-ai/soleur` entry | RED (second entry caught) |
| 5 | Non-canonical must-PASS input: `known_marketplaces.json` pointing to `soleur-ai/soleur-marketplace` (plus unrelated third-party marketplace) | PASS (`clean`) |

### Guard 3 — Live-First Dual-Org Zot Mirrors (`build-inngest-config-bundle.yml` & `build-inngest-bootstrap-image.yml`)

**Property.** Both `build-inngest-config-bundle.yml` (4 legs: `jikig-ai`/`soleur-ai` × `soleur-inngest-config` & `cosign:v3.1.1`) and `build-inngest-bootstrap-image.yml` (2 legs: `jikig-ai`/`soleur-ai` × `soleur-inngest-bootstrap`) mirror live-consumed `jikig-ai/*` first and digest-verify every leg without starving remaining legs on failure, gating `mirror_status=ok` on all legs succeeding.

**Assembly.** The Zot mirror step in `.github/workflows/build-inngest-config-bundle.yml` (verified by `plugins/soleur/test/inngest-config-bundle-mirror.test.sh` with `MIN_ASSERTIONS`) and the Zot mirror step in `.github/workflows/build-inngest-bootstrap-image.yml` (verified by `apps/web-platform/infra/inngest-bootstrap-mirror-only.test.sh`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Primary `soleur-ai/*` `crane copy` fails; verify live-consumed `jikig-ai/*` leg still executes AND `mirror_status=degraded` names `soleur-ai/*` | RED on early-exit starvation |
| 2 | Legacy `jikig-ai/*` `crane copy` fails while `soleur-ai/*` succeeds; verify `mirror_status=degraded` names `jikig-ai/*` (and `bump-cloud-init-pin` is NOT unblocked) | RED on wrong `dst` / false-ok |
| 3 | Drop one Zot mirror leg so only 1 of 2 (bootstrap) or 2–3 of 4 (config-bundle) `crane copy` calls execute | RED (mirror test suites) |
| 4 | Suite harness mutation: lower `MIN_ASSERTIONS` (`inngest-config-bundle-mirror.test.sh:939`) or skip `crane` invocation count check | RED |
| 5 | Non-canonical must-PASS input: all legs succeed with distinct valid tag `v9.9.9` and matching sha256 digest | PASS (`mirror_status=ok`) |

### Guard 4 — `iron-proxy-image-mirror` & `actions-event-policy` Canonical Pinning

**Property.** `scripts/iron-proxy-image-mirror.sh` admits only `^soleur-ai/[a-z0-9._-]+$` mirror repos matching `apps/web-platform/infra/iron-proxy-image.provenance.md` (closed allowlist in `iron-proxy-image-pin.test.ts`), and `scripts/actions-event-policy-canonical.json` pins `"repository": "soleur-ai/soleur"` matching `scripts/actions-event-policy.test.sh` and `plugins/soleur/test/terraform-drift-step-order.test.sh`.

**Assembly.** `scripts/iron-proxy-image-mirror.sh` + `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` (Guards 1/2/2b/2c/3), and `scripts/actions-event-policy-canonical.json` + `scripts/actions-event-policy.test.sh` + `plugins/soleur/test/terraform-drift-step-order.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Set `MIRROR_REPO=jikig-ai/iron-proxy` in `iron-proxy-image-mirror.sh` or `provenance.md` | RED (`iron-proxy-image-pin.test.ts` Guard 1 & 2c) |
| 2 | Leave `"repository": "jikig-ai/soleur"` in `actions-event-policy-canonical.json` while `scheduled-terraform-drift.yml` expects `soleur-ai/soleur` | RED (`actions-event-policy.test.sh` / `terraform-drift-step-order.test.sh`) |
| 3 | Add an unlisted file referencing `iron-proxy` outside Guard 3's closed allowlist | RED (`iron-proxy-image-pin.test.ts` Guard 3) |
| 4 | Non-canonical must-PASS input: alternate valid repo slug `soleur-ai/iron-proxy-alt` passed to regex validator | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13472] Flip `owner = \"soleur-ai\"` and update legacy installation ID fallbacks in `infra/github/{main.tf,variables.tf,repository-marketplace.tf,ruleset-marketplace-pr-required.tf,README.md}`, `apps/web-platform/infra/{main.tf,variables.tf,zot-registry.tf,web-probe.tf,server.tf}`, and `apps/web-platform/infra/git-data-root-key/{main.tf,variables.tf}`." | Phase 1 (`infra/github/*`, `apps/web-platform/infra/main.tf`, `apps/web-platform/infra/git-data-root-key/*`); `variables.tf`, `zot-registry.tf`, `web-probe.tf`, `server.tf` held constant per CTO Rulings 1–2 + Plan Review | mapped (partial deferral to `#13477` / `#13134` justified — prevents un-gated live Zot replace and `web-1` 404 Better Stack paging) |
| 2 | "[issue #13472] Verify `infra/github` plan shows **0 destroys** (especially `github_repository_file.marketplace_manifest` which has no `keep_on_destroy` per ADR-182)." | Phase 1 + Phase 7 + `## Infrastructure (IaC)` Apply path | mapped |
| 3 | "[issue #13472] Replace hardcoded `166065653` (and strict check in `apply-github-infra.yml:189-190`) with the new `soleur-ai` `soleur-infra` installation ID across `apply-github-infra.yml`, `build-inngest-bootstrap-image.yml`, `mint-inngest-bootstrap-tag.yml`, `weakness-miner.yml`, `.github/actions/mint-infra-app-token/action.yml`, `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh`, and paired tests (`test-apply-github-infra-mint-shape.sh`, `test-infra-privileged-tier-census.sh`, `test-weakness-miner.sh`)." | Phase 2 (all 7 live `166065653` files including `scheduled-terraform-drift.yml` + paired live-pin tests + `WM_OPENPR_JOB_PIN`/`ADR-285`; `test-infra-privileged-tier-census.sh` verified unmodified because its `166065653` strings are synthetic fixtures) | mapped |
| 4 | "[issue #13472] Fix hardcoded `github.repository == 'jikig-ai/soleur'` job guards in `code-quality-followups-watch.yml` (3 jobs), `shard-balance-watch.yml`, `wallclock-p90-watch.yml`, plus `inngest-provision-rehearsal.yml` `RUN_URL` (use `${GITHUB_REPOSITORY}`)." | Phase 2 (all 4 workflows + paired watch/probe/capture scripts & tests) | mapped |
| 5 | "[issue #13472] All 5 OCI / GHCR / Zot pipelines (`ghcr.io/soleur-ai/*` & `soleur-ai/*`): `soleur-web-platform`, `soleur-inngest-bootstrap`, `soleur-inngest-config`, `cosign`, `iron-proxy`: update `web-platform-release.yml`, `dispatch-web-redeploy/track.sh`, `apply-deploy-pipeline-fix.yml`, `apply-web-platform-infra.yml`, `build-inngest-bootstrap-image.yml`, `deploy-inngest-image.yml`, `build-inngest-config-bundle.yml`, `diagnose-inngest-verify.yml`, `.github/scripts/{bump-inngest-bootstrap-pin,vinngest-digest-freshness,mint-inngest-bootstrap-tag,npm-oidc-diagnose}.sh`, `scripts/{registry-pull-path-health,iron-proxy-image-mirror,image-cve-scan}.sh`, `zot-registry.tf` (`zot_mirror_repo`), `web-probe.tf`, and paired tests." | Phase 3 (all 5 pipelines + live-first dual-org Zot mirroring + `VDF_MIN_TAG` cutover floor + `iron-proxy-image.provenance.md` + `iron-proxy-image-pin.test.ts` + `06-s4-guard2-rows13-24.sh`; `zot-registry.tf` & `web-probe.tf` deferred to `#13477` per CTO Rulings 1–2) | mapped |
| 6 | "[issue #13472] Update `infra/github/soleur-marketplace-manifest.json` (`url: \"https://github.com/soleur-ai/soleur.git\"`), `scripts/marketplace-manifest-validate.sh:140`, `scheduled-marketplace-drift.yml`, `test-pretooluse-hooks.yml`, `scripts/{verify-published-manifest,plugin-delivery-canary,plugin-legacy-resolver-probe,audit-ruleset-bypass,rotate-sentry-actions-ro-token}.sh`, and paired tests." | Phase 4 (all listed files + dual-slug `plugin-legacy-resolver-probe.sh`) | mapped |
| 7 | "[issue #13472] Day-0 primary conversion, manifest & Eleventy core data: `plugins/soleur/docs/_data/{site.json,github.js,githubStats.js}` ..., `README.md`, `plugins/soleur/README.md`, `plugins/soleur/docs/pages/{getting-started.njk,changelog.njk}`, `plugins/soleur/scripts/plugin-version.sh`, all 4 `plugins/soleur/.{claude,codex,antigravity,devin}-plugin/plugin.json`, `.devin/config.json`, `.cursor-plugin/marketplace.json`, `.github/FUNDING.yml`, `.github/ISSUE_TEMPLATE/bug_report.yml`, `CONTRIBUTING.md`, `LICENSE` (URL only — preserve `Jikigai` licensor verbatim), `plugins/soleur/LICENSE`." | Phase 5 (all listed files including `.github/FUNDING.yml` → `github: [soleur-ai]` + paired tests) | mapped |
| 8 | "[issue #13472] Create ADR via `soleur:architecture create` documenting the org-transfer invariants, dual-accept soak window, and permanent redirect-preservation rule (`jikig-ai/soleur` and `jikig-ai/soleur-marketplace` must never be recreated)." | Phase 6 (`ADR-340` already merged in PR `#13492` covering all 3 invariants; amended with Phase B addendum + `ADR-285` + C4 `model.c4` updates delegated by `ADR-340`) | descoped — justification: `ADR-340` already landed on `origin/main` in PR `#13492` (`aa26044cc2`); amending `ADR-340` + updating C4 avoids a duplicate ADR |
| 9 | "[issue #13472] Branch passes all non-org-coupled CI checks prior to transfer window." | Phase 5 (call-time `GITHUB_REPOSITORY` resolution in `github.js`/`githubStats.js`) + Phase 7 full local + Draft PR CI verification | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 1 (3 Terraform roots) | asks 1–2 | asked |
| Phase 2 (7 live `166065653` → `188937241` sites & repo guards) | asks 3–4 | asked |
| Phase 2 (`scheduled-terraform-drift.yml` + `actions-event-policy-canonical.json` + `actions-event-policy.test.sh` + `terraform-drift-step-order.test.sh`) | — | inferred — justification: `scheduled-terraform-drift.yml:1519` also hardcodes `166065653`, and PR `#13446` added `actions-event-policy-canonical.json` (`"repository": "jikig-ai/soleur"`) which gates `pull_request_target` (`cla.yml`/`cla-evidence.yml`) and `guards-ruleset` |
| Phase 2 (`scripts/watch-lint-ratchet-reeval-10515.{sh,test.sh}`, `scripts/inngest-provision-rehearsal-probe.sh`, `scripts/followthroughs/inngest-provision-rehearsal-capture.{sh,test.sh}`) | — | inferred — justification: direct callers/paired validators of ask 4 workflows (`code-quality-followups-watch.yml`, `inngest-provision-rehearsal.yml`) whose search queries or curl probes break post-transfer |
| Phase 3 (5 OCI / GHCR / Zot pipelines + live-first dual-org Zot mirroring + `VDF_MIN_TAG` floor + `iron-proxy-image.provenance.md` + `iron-proxy-image-pin.test.ts` + `06-s4-guard2-rows13-24.sh`) | ask 5 | asked (`iron-proxy-image.provenance.md`, `iron-proxy-image-pin.test.ts`, and `06-s4-guard2-rows13-24.sh` are lockstep tests/provenance for ask 5 scripts/workflows) |
| Phase 4 (Marketplace manifest, CI guards & paired tests) | ask 6 | asked |
| Phase 5 (Day-0 docs, manifests, Eleventy `_data`, `plugin-version.sh` & paired tests) | asks 7, 9 | asked (`plugin-version.test.sh`, `version-banner-hook.test.sh`, `cursor-plugin.test.ts`, `github-stats-data.test.ts`, `plugin-version-fallback.test.ts` required to keep ask 9 CI green) |
| Phase 5 (`packages/opencode-plugin/{package.json,README.md}` + `.github/workflows/npm-publish.yml:81`) | — | inferred — justification: CTO Ruling 4 / SpecFlow C4 — `#13472` edits `plugins/soleur/**`, firing `version-bump-and-release.yml` → `npm-publish.yml` automatically on merge; `npm@11.21.1` OIDC Trusted Publishing rejects `package.json:repository.url` mismatch (`jikig-ai` vs `soleur-ai`) |
| Phase 6 (`ADR-340` + `ADR-285` addenda, C4 `model.c4` + `model.likec4.json`) | ask 8 | asked (`ADR-340` delegated C4 updates to `#13472`; `ADR-285` update mandated by `test-weakness-miner.sh:321`) |
| Phase 7 (Pre-transfer CI battery & Draft PR handoff) | ask 9 | asked |

### Split Assessment

- Subsystems touched: 6 — `infra/`, `apps/web-platform`, `.github/`, `scripts/`, `plugins/soleur`, `packages/opencode-plugin` (plus `knowledge-base/`, `tests/`, root docs)
- Planned files: 109 (75 code/config/docs + 34 paired test files) | Estimated changed lines: ~420–560
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — exceeded 4 subsystem roots and 25 planned files, **explicitly retained as a single atomic Cutover PR** because splitting `#13472` across multiple PRs breaks cross-coupled CI guards (`marketplace-manifest-guard`, `actions-event-policy`, `apply-github-infra.yml` + `RAW_URL`, `version-bump-and-release.yml` + `npm-publish.yml`) and would leave `soleur-ai/soleur` in a partially-migrated state during the 15–30 min `#13473` cutover window.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

- [ ] **AC1 — 3 Terraform roots flipped with 0 destroys and 0 host-replace triggers:** `infra/github/{main,variables,repository-marketplace,ruleset-marketplace-pr-required}.tf`, `apps/web-platform/infra/main.tf`, and `apps/web-platform/infra/git-data-root-key/{main,variables}.tf` set `owner = "soleur-ai"` and legacy installation ID fallback `"188936549"`, pass offline `terraform validate`, produce `0 destroy` on `infra/github`, and leave `apps/web-platform/infra/{variables.tf,zot-registry.tf,web-probe.tf,cloud-init*.yml,server.tf}` completely untouched.
- [ ] **AC2 — Zero stale live `166065653` references & repo guards flipped:** All 7 live workflow/action/script sites (`apply-github-infra.yml`, `build-inngest-bootstrap-image.yml`, `mint-inngest-bootstrap-tag.yml`, `scheduled-terraform-drift.yml`, `weakness-miner.yml`, `.github/actions/mint-infra-app-token/action.yml`, `cf-access-deploy-token-mint.sh`) use `188937241`; `code-quality-followups-watch.yml` (3 jobs), `shard-balance-watch.yml`, `wallclock-p90-watch.yml`, and `inngest-provision-rehearsal.yml` (`${GITHUB_REPOSITORY}`) flip cleanly; `board-status-sync.yml` (`#13474`) remains untouched; all paired tests (including recomputed `WM_OPENPR_JOB_PIN` in `test-weakness-miner.sh` + `ADR-285` note and unmodified `test-infra-privileged-tier-census.sh`) pass.
- [ ] **AC3 — All 5 OCI / GHCR / Zot pipelines & live-first dual-org Zot mirroring verified:** `web-platform-release.yml`, `dispatch-web-redeploy/track.sh`, `apply-deploy-pipeline-fix.yml`, `apply-web-platform-infra.yml` (`L4648,5093`), `build-inngest-bootstrap-image.yml` (non-starving live-first dual-org Zot push + both-legs-ok gate), `deploy-inngest-image.yml`, `build-inngest-config-bundle.yml` (4-leg live-first non-starving `mirror_leg` helper + `L134` `IDENTITY_REGEXP` + degraded DO-NOT-PROMOTE summary), `diagnose-inngest-verify.yml`, `.github/scripts/{bump-inngest-bootstrap-pin,vinngest-digest-freshness,mint-inngest-bootstrap-tag,npm-oidc-diagnose}.sh` (with `VDF_MIN_TAG` cutover floor), `scripts/{registry-pull-path-health,iron-proxy-image-mirror,image-cve-scan}.sh`, and `apps/web-platform/infra/iron-proxy-image.provenance.md` pass all paired tests (including `inngest-config-bundle-mirror.test.sh`, `inngest-bootstrap-mirror-only.test.sh`, `06-s4-guard2-rows13-24.sh`, `iron-proxy-image-pin.test.ts`, and `web-zot-consumer-probe.test.sh` T7).
- [ ] **AC4 — Marketplace manifest, CI guards & Actions event policy flipped:** `infra/github/soleur-marketplace-manifest.json` (`"name": "soleur-marketplace"` and keyless `plugins[0]` preserved; `source.url` = `https://github.com/soleur-ai/soleur.git`), `scripts/marketplace-manifest-validate.sh`, `scheduled-marketplace-drift.yml`, `test-pretooluse-hooks.yml`, `scripts/{verify-published-manifest,plugin-delivery-canary,plugin-legacy-resolver-probe,audit-ruleset-bypass,rotate-sentry-actions-ro-token}.sh`, and `scripts/actions-event-policy-canonical.json` pass all paired tests; `plugin-legacy-resolver-probe.sh` emits `.target_repo` + `.target_repos`, detects both `soleur-ai/soleur` and `jikig-ai/soleur` monorepo registrations by default, and exits `2` on empty targets; Sentry org `jikigai-eu` and `jean.deruelle@jikigai.com` remain intact.
- [ ] **AC5 — Day-0 conversion, manifests, npm OIDC metadata & Eleventy core data flipped:** `plugins/soleur/docs/_data/{site.json,github.js,githubStats.js}` (`github.js`/`githubStats.js` resolving `GITHUB_REPOSITORY` at call time), `getting-started.njk`, `changelog.njk` (`{{ site.github }}/releases`), `plugin-version.sh`, all 4 `plugin.json` manifests, `.devin/config.json`, `.cursor-plugin/marketplace.json`, `packages/opencode-plugin/{package.json,README.md}`, `.github/workflows/npm-publish.yml`, `.github/FUNDING.yml` (`github: [soleur-ai]`), `README.md` (all occurrences on badge line), `plugins/soleur/README.md`, `CONTRIBUTING.md` (all 3 occurrences on `L165`), `LICENSE` + `plugins/soleur/LICENSE` (URL only — `Jikigai` licensor verbatim), and `.github/ISSUE_TEMPLATE/bug_report.yml` pass `components.test.ts`, `cursor-plugin.test.ts`, `github-stats-data.test.ts`, `plugin-version-fallback.test.ts`, `plugin-version.test.sh`, `version-banner-hook.test.sh`, `npm-publish-oidc.test.sh`, and live Eleventy build.
- [ ] **AC6 — Architecture records & C4 diagrams updated:** `ADR-340` carries the Phase B Cutover Addendum (`#13472`), `ADR-285` documents the `WM_OPENPR_JOB_PIN` re-pin, all 16 `model.c4` references update to `soleur-ai` with regenerated `model.likec4.json`, `c4-count-parity.test.sh` passes 13/13, and `vitest` C4 syntax/render tests pass.
- [ ] **AC7 — Pre-transfer Draft PR CI green & cutover-safe:** PR opens as **Draft** with `semver:patch` label, user-facing `## Changelog` (including the pre-`v3.417.3` upgrade reminder), `Closes #13472` (no closing keywords adjacent to `#13473` or `#13478`), passes `workflow-file-size.test.ts` + repo-global ratchets + all non-org-coupled CI checks on `jikig-ai/soleur` (`test-bun`, `critical-css-gate`, `guards-ruleset`, `infra-validation` `validate` & `deploy-script-tests`).

## Domain Review

**Domains relevant:** Engineering, Operations, Product, Legal, Marketing (carried forward from brainstorm `knowledge-base/project/brainstorms/archive/20261203-190541-2026-12-03-org-migration-soleur-ai-brainstorm.md` + fresh Phase 2.5/2.6/2.8/Plan Review passes)

### Engineering

**Status:** reviewed
**Assessment:** Brainstorm carry-forward + fresh CTO technical rulings (2026-12-04, Items 1–4) + Terraform Architect Phase 2.8 review + 6-seat Plan Review panel (DHH, Kieran, Code Simplicity, Architecture Strategist, CMO, Scoped Advisor). Zero-downtime cutover achieved via producer-first split (`zot_mirror_repo`, `variables.tf`, and 5-way `web-probe.tf`/`cloud-init*.yml` interlock deferred to `#13477`), live-first non-starving dual-org Zot mirroring (`build-inngest-bootstrap-image.yml` + 4-leg `build-inngest-config-bundle.yml`), `VDF_MIN_TAG` cutover floor in `vinngest-digest-freshness.sh`, `soleur-ai/*` D10 recut pins paired with `#13473` Step 7 seeding, and `@soleur/opencode` npm OIDC metadata folded into `#13472`.

### Operations

**Status:** reviewed
**Assessment:** Brainstorm carry-forward + Terraform Architect verification. `soleur-ai` GitHub Team (60 concurrent jobs, 2 seats) is live (`#13469`). Pre-merge `#13473` sequence enforces R2 state backup, empty-diff snapshot + `apply-actions-event-policy.sh --check`, Doppler `GITHUB_INFRA_APP_INSTALLATION_ID=188937241` + `SOLEUR_REPO_OWNER=soleur-ai` flips, and npm Trusted Publisher re-binding before merging `#13472`.

### Legal

**Status:** reviewed
**Assessment:** Brainstorm carry-forward + Phase 2.7 `soleur:gdpr-gate` advisory check.
> **This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**
- Zero regulated-data schemas, migrations, auth routes, API routes, or `.sql` files are modified (`GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller`, `GDPR-Art-9`: 0 findings; `GDPR-Chapter-V`: no new vendor env vars; GitHub DPA row update in `compliance-posture.md` and 7 paired `docs/legal/*` mirrors remain tracked in `#13475`).
- `Jikigai` (`Jikigai SARL`, `legal@jikigai.com`, `jean.deruelle@jikigai.com`, Sentry org `jikigai-eu`) is preserved verbatim across `LICENSE`, `CONTRIBUTING.md`, `plugin.json`, and `site.json`; private `jikig-ai/operator-digest` remains strictly separated in `jikig-ai` per GDPR Art. 32.

### Marketing

**Status:** reviewed
**Assessment:** Brainstorm carry-forward + CMO Plan Review sign-off. Day-0 conversion surfaces (`site.json`, `github.js`, `githubStats.js`, `getting-started.njk`, `changelog.njk`, `README.md`, `plugins/soleur/README.md`) unify entity identity under `soleur-ai/soleur` while preserving `linkedinCompany` (`jikigai`) and permanent 301 redirects from `jikig-ai/*`. Secondary 6 SEO/AEO pillar pages and blog posts remain tracked in `#13476` (scheduled promptly post-`#13473`).

### Product/UX Gate

**Tier:** advisory (pure URL-copy replacement on `getting-started.njk` and `changelog.njk` — zero structural/layout/component/flow changes, explicitly Excluded from `.pen` wireframes per `plugins/soleur/skills/brainstorm/references/ui-surface-terms.md` §Excluded)
**Decision:** reviewed
**Agents invoked:** `soleur:product:cpo`, `soleur:product:spec-flow-analyzer`
**Skipped specialists:** none (`soleur:product:design:ux-design-lead` not required — pure URL-string swap on existing `<pre><code>` and `<a>` nodes, Excluded per `ui-surface-terms.md` §Excluded)
**Pencil available:** N/A (no UI surface — pure URL-copy replacement on existing `.njk` nodes per `ui-surface-terms.md` §Excluded)

#### Findings

- **CPO Plan-Time Sign-Off (`APPROVED WITH CONDITIONS`):** All 3 conditions folded into plan (call-time `GITHUB_REPOSITORY` resolution in `github.js`/`githubStats.js`, hard Draft hold + `semver:patch` + `## Changelog`, and §Excluded copy-only waiver + prose completeness).
- **SpecFlow Analyzer:** Surfaced C1–C6, H1–H4, M1–M4 — all folded into Phases 2–7 and the `#13473` Cutover Handoff Contract.

## Test Scenarios

- **TS1 (`unit`):** Given `infra/github/soleur-marketplace-manifest.json` updated to `soleur-ai/soleur.git`, when `bash scripts/marketplace-manifest-validate.sh infra/github/soleur-marketplace-manifest.json` and `bash scripts/marketplace-manifest-validate.test.sh` run, then validation outputs `marketplace-manifest-validate: OK`, old-org `jikig-ai/soleur` fails RED, and non-canonical SSH `git@github.com:soleur-ai/soleur` passes GREEN.
- **TS2 (`unit`):** Given `plugins/soleur/docs/_data/{github.js,githubStats.js}` resolving `GITHUB_REPOSITORY` at call time, when `bun test plugins/soleur/test/github-stats-data.test.ts plugins/soleur/test/plugin-version-fallback.test.ts` runs with `GITHUB_REPOSITORY=jikig-ai/soleur`, `soleur-ai/soleur`, `evil/repo`, and unset (restored in `restoreEnv()`), then `jikig-ai/soleur` resolves `jikig-ai/soleur` while all others default to `soleur-ai/soleur`.
- **TS3 (`unit`):** Given live-first non-starving dual-org Zot pushes in `build-inngest-config-bundle.yml` (4 legs) and `build-inngest-bootstrap-image.yml` (2 legs), when `bash plugins/soleur/test/inngest-config-bundle-mirror.test.sh` and `bash apps/web-platform/infra/inngest-bootstrap-mirror-only.test.sh` run happy-path + primary-fail/legacy-ok + primary-ok/legacy-fail fixtures, then live `jikig-ai/*` legs are never starved, `mirror_status=degraded` names every failing `dst`, and `mirror_status=ok` requires all legs to succeed.
- **TS4 (`unit`):** Given updated `installation-id: "188937241"`, `WM_OPENPR_JOB_PIN`, and `VDF_MIN_TAG` cutover floor, when `bash tests/scripts/test-apply-github-infra-mint-shape.sh`, `bash tests/scripts/test-weakness-miner.sh`, `bash tests/scripts/test-infra-privileged-tier-census.sh`, `bash .github/scripts/test/test-bump-inngest-bootstrap-pin.sh`, `bash .github/scripts/test/test-mint-inngest-bootstrap-tag.sh`, `bash .github/scripts/test/test-vinngest-digest-freshness.sh`, `bash apps/web-platform/infra/cf-access-deploy-token-mint.test.sh`, and `bash tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh` run, then all suites pass with zero failures.
- **TS5 (`unit`):** Given `scripts/plugin-legacy-resolver-probe.sh` updated with `.target_repo` + `.target_repos` and `exit 2` empty-target guard, when `bash scripts/plugin-legacy-resolver-probe.test.sh` runs against fixtures containing pre-transfer `jikig-ai/soleur`, post-transfer `soleur-ai/soleur`, empty `--repo ""`, and clean `soleur-ai/soleur-marketplace`, then both monorepo fixtures flag legacy, empty target exits `2`, and `soleur-marketplace` reports `clean`.
- **TS6 (`integration`):** Given all 3 Terraform roots flipped to `owner = "soleur-ai"` while holding `apps/web-platform/infra/{variables.tf,zot-registry.tf,web-probe.tf,cloud-init*.yml,server.tf}` unchanged, when offline `terraform init -backend=false && terraform validate` runs in `infra/github`, `apps/web-platform/infra`, and `apps/web-platform/infra/git-data-root-key`, and `bash apps/web-platform/infra/web-zot-consumer-probe.test.sh` runs, then all 3 roots validate cleanly and T7/P12 pass 100% green.
- **TS7 (`integration`):** Given `iron-proxy-image-mirror.sh`, `iron-proxy-image.provenance.md`, `iron-proxy-image-pin.test.ts`, `actions-event-policy-canonical.json`, and `model.c4` + regenerated `model.likec4.json`, when `cd apps/web-platform && ./node_modules/.bin/vitest run test/infra/iron-proxy-image-pin.test.ts test/c4-code-syntax.test.ts test/c4-render.test.ts`, `bash scripts/actions-event-policy.test.sh`, `python3 scripts/lint-actions-event-policy.py`, `bash plugins/soleur/test/c4-count-parity.test.sh`, `python3 scripts/lint-encryption-posture.py`, and `bun test plugins/soleur/test/workflow-file-size.test.ts` run, then every suite passes 0 failures.
- **TS8 (`integration`):** Given the Draft PR pushed to `jikig-ai/soleur`, when GitHub Actions runs `ci.yml` (`test-bun`, `critical-css-gate`, `guards-ruleset`) and `infra-validation.yml` (`validate`, `deploy-script-tests*`), then all non-org-coupled checks pass green.

## Dependencies & Risks

- **Dependencies:** Phase A (`#13469`, `#13470`, `#13471`) — all `CLOSED` and verified live. Blocks `#13473` (Wave 1 execution).
- **Concurrent PR rebase awareness:** Sibling `#13327` is currently active in `.worktrees/feat-one-shot-13327-iron-proxy-mirror-guard-p3s` touching `scripts/iron-proxy-image-mirror.sh` / `iron-proxy-image-pin.test.ts`. Rebase cleanly if `#13327` merges before `#13472`.
- **Risk — Accidental premature merge:** Merging `#13472` while the repo is still at `jikig-ai/soleur` would fail `apply-github-infra.yml` on the `188937241` guard (fail-closed) but still publish a plugin release pointing at `soleur-ai/soleur` before transfer. **Mitigation:** Keep PR strictly in **Draft** until `#13473` transfer + pre-merge checklist passes.
- **Risk — Post-transfer rollback asymmetry:** After `#13473` transfers the repos and merges `#13472`, reverting `#13472` is a multi-surface Sev-1 (matching `ADR-340` Decision 6); any post-cutover issue MUST fix forward.

### Cutover Handoff Contract (Executed in `#13473` Cutover Window)

Record this exact ordered sequence in the `#13472` Draft PR description so `#13473` executes cleanly:
1. Back up all 3 R2 Terraform state objects (`github/terraform.tfstate`, `web-platform/terraform.tfstate`, `web-platform/git-data-root-key/terraform.tfstate`).
2. Drain merge queue and execute atomic Wave 1 transfer of `jikig-ai/soleur` + `jikig-ai/soleur-marketplace` → `soleur-ai`.
3. Run `scripts/gh-org-transfer-snapshot.sh` post-transfer empty-diff gate (confirming ruleset IDs `14145388`/`13304872`/`20802604`, all 11 environments / 12 env-scoped tokens, and `web-platform-infra-apply` policy ID `49861552`).
4. Verify `pull_request_target` Actions event policies (`bash scripts/apply-actions-event-policy.sh --check` from `#13472` worktree; apply if dropped on transfer so `cla.yml`/`cla-evidence.yml` do not `startup_failure`).
5. Update Doppler secrets **before** merging `#13472`:
   - `soleur-infra-privileged/prd` `GITHUB_INFRA_APP_INSTALLATION_ID` (`166065653` → `188937241`).
   - `soleur/prd` (and `soleur/dev`) `SOLEUR_REPO_OWNER=soleur-ai` (so `#13472`'s auto-fired `web-platform-release.yml` rolls `web-1`/`web-2` onto `soleur-ai` with zero extra restart, satisfying `soleur-repo-owner-13473.sh`; also check any Supabase/runtime rows referencing `122213433` → `188936549`).
   - Update `@soleur/opencode` npm OIDC Trusted Publisher on npmjs.com to `soleur-ai/soleur` + `npm-publish.yml`.
6. Undraft and merge `#13472` (`semver:patch`, no `[ack-destroy]`), then verify green `apply-github-infra.yml` (`0 destroy`), `apply-web-platform-infra.yml`, `apply-git-data-root-key.yml` (`workflow_dispatch`), `web-platform-release.yml`, `version-bump-and-release.yml`, `npm-publish.yml`, `deploy-docs.yml`, and expected `result=noop` on `mint-inngest-bootstrap-tag.yml`.
7. Cut one post-transfer `vinngest-v1.1.77` tag explicitly (`git tag -a vinngest-v1.1.77 <main-sha> && git push origin vinngest-v1.1.77`, then `gh workflow run build-inngest-bootstrap-image.yml --ref main -f ref=vinngest-v1.1.77`, then merge its auto-opened pin-bump PR) so both `scripts/registry-pull-path-health.sh` (D10 gate) and `vinngest-digest-freshness.sh` (`VDF_MIN_TAG=v1.1.77`) resolve green on `ghcr.io/soleur-ai/soleur-inngest-bootstrap`.

## References

- Issue: `#13472` (Epic `#13478`; Phase A `#13469`, `#13470`, `#13471`; Phase B execution `#13473`; Phase C `#13474`–`#13477`)
- Brainstorm: `knowledge-base/project/brainstorms/archive/20261203-190541-2026-12-03-org-migration-soleur-ai-brainstorm.md`
- Spec: `knowledge-base/project/specs/archive/20261203-190541-feat-org-migration-soleur-ai/spec.md`
- ADRs: `knowledge-base/engineering/architecture/decisions/ADR-340-soleur-ai-org-migration-dual-accept-and-redirect-invariants.md`, `knowledge-base/engineering/architecture/decisions/ADR-285-bot-prs-are-authored-pushed-and-armed-by-the-soleur-infra-app.md` (and related `ADR-135`, `ADR-169`, `ADR-182`, `ADR-241`, `ADR-329`)
- Pre-transfer snapshots: `/var/tmp/soleur-org-migration-snapshots-2026-12-04/`
