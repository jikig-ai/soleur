---
feature: org-migration-soleur-ai
status: draft
lane: cross-domain
brand_survival_threshold: single-user incident
epic: 13478
branch: feat-org-migration-soleur-ai
draft_pr: 13468
brainstorm: knowledge-base/project/brainstorms/2026-12-03-org-migration-soleur-ai-brainstorm.md
created: 2026-12-03
---

# Feature: Migrate `jikig-ai/soleur` (and `soleur-marketplace`) to `soleur-ai` GitHub Org

## Problem Statement

Soleur's primary public repository (`jikig-ai/soleur`), plugin marketplace (`jikig-ai/soleur-marketplace`), and KB seed template (`jikig-ai/kb-template`) currently live under the legal-entity organization `jikig-ai` rather than the product organization `Soleur-ai`. This creates brand/AEO entity-clarity friction (flagged 7/10 in `2026-04-22-aeo-audit.md`) and splits brand surfaces across `jikig-ai` and `soleur.ai`. However, transferring the repo naively would immediately break production deploys (Cosign `IMAGE_VERIFY_MODE=enforce` exact-string repository match), starve CI concurrency (GitHub Free's 20-job cap vs Team's 60), risk destroying `.claude-plugin/marketplace.json`, break plugin update checks (`plugin-version.sh` missing `curl -L`), and risk exposing org secrets or private repos in `Soleur-ai`.

## Goals

- Rename `Soleur-ai` → lowercase `soleur-ai` and harden its org governance, 2FA, org-secret scoping, member roster, and GitHub Team plan before transfer (#13469).
- Transfer `jikig-ai/soleur` and `jikig-ai/soleur-marketplace` atomically to `soleur-ai` with **zero production downtime** and **zero broken existing CLI/web installs** (#13470, #13471, #13472, #13473).
- Complete Wave 2 platform unification: blue/green `kb-template`, custom GitHub App ownership transfers (`soleur-infra`, `soleur-board`, `soleur-ai`), new `soleur-ai` Kanban Project v2, CLA reconciliation & legal-doc SHA re-pinning, public/blog/runbook link sweeps, and post-soak fallback retirement (#13474, #13475, #13476, #13477).
- Track all work cleanly under Epic **#13478** and preserve permanent GitHub 301 redirects from `jikig-ai/*`.

## Non-Goals

- Changing the legal entity, data controller, or licensor — `Jikigai` (`Jikigai SARL`, `legal@jikigai.com`), `ops@jikigai.com`, and Sentry org `jikigai-eu` remain unchanged.
- Transferring private `jikig-ai/operator-digest` (GDPR Art. 32 separation) or internal fixture `jikig-ai/mu1-fixture` into `soleur-ai`.
- Bulk-rewriting ~2,095 immutable historical KB files (`archive/`, `learnings/`, `post-mortems/`, `audits/`, `*-digest.md`) or historical R2 CLA evidence objects (10-year Object Lock).
- Deleting the `jikig-ai` GitHub organization or recreating `jikig-ai/soleur` / `jikig-ai/soleur-marketplace`.
- Bumping `TC_VERSION` (legal URL updates are Tier 3 cosmetic with `TC_DOCUMENT_SHA` / `LEGAL_DOC_SHAS` re-pins only).

## Functional Requirements

### FR1: Target Org Readiness & Hardening (#13469)

`Soleur-ai` is renamed to lowercase `soleur-ai`, the 8 non-admin members are converted to free Outside Collaborators on `soleur-benchmark`, `default_repository_permission` is set to `none`, `members_can_create_repositories` is disabled, org secrets are scoped to selected repos, 2FA is enforced, `soleur-ai` is upgraded to GitHub Team (60 concurrent Actions jobs; Code Quality OFF), `org-cla-guard.yml` exempts `soleur` + `soleur-marketplace`, required GitHub Apps are pre-installed and probed, `soleur-ai/.github/profile/README.md` is published, and `scripts/gh-org-transfer-snapshot.sh` captures and diffs repo state.

### FR2: Plugin Redirect Safety & Harness Verification (#13470)

`plugins/soleur/scripts/plugin-version.sh` passes `-L` to `curl` for Compare API calls so `/soleur:version` and `SOLEUR_UPDATE_CHECK=1` survive 301 redirects, and live 301 redirect behavior is verified across Claude Code, Codex, Devin CLI, and Devin Cloud (`git-manager.devin.ai`) before Wave 1 cutover.

### FR3: Zero-Downtime Atomic Wave 1 Cutover (#13471, #13472, #13473)

Live hosts (`web-1`, `web-2`, `inngest`) and `apps/web-platform/server/` accept both `jikig-ai/soleur` and `soleur-ai/soleur` before transfer. During a 15–30 min freeze window, `soleur` and `soleur-marketplace` transfer atomically, App installations / Doppler / npm OIDC Trusted Publisher / Linear / 11 deployment environments (12 env secrets) / 3 rulesets are verified via empty-diff snapshot, the pre-staged Cutover PR merges, and canary deploy + Terraform apply + docs deploy + plugin delivery canary all pass green.

### FR4: Wave 2 Platform Unification (#13474)

`kb-template` migrates via blue/green clone (`soleur-ai/kb-template` → `KB_TEMPLATE_OWNER=soleur-ai` → live `POST /generate` verification → archive old), `soleur-infra`/`soleur-board`/`soleur-ai` GitHub Apps transfer ownership to `soleur-ai`, a new `soleur-ai` Kanban Project v2 replaces `jikig-ai/projects/2`, and `jikig-ai/operator-digest` repoints its checkout/marketplace URLs to `soleur-ai/*`.

### FR5: CLA Evidence Continuity & Legal Docs (#13475)

The 3 live defects in `soleur-ai/.github` (`Elvalio` missing, `#3210` Art. 13 notice omitted, hardcoded `jikig-ai/soleur` in `cla-evidence-reusable.yml`) are fixed before CLA unification; `soleur`'s `cla-signatures` branch and monthly FreeTSA `.tsr` chain remain unbroken; all 7 paired `docs/legal/*.md` + Eleventy mirrors update repo URLs (Tier 3 cosmetic SHA re-pin, CLO Phase 5.5 attestation); and `article-30-register.md` records append-only dated markers.

### FR6: Public Content Sweep & Post-Soak Retirement (#13476, #13477)

Remaining public Eleventy pages (8), blog posts (16), `@soleur/opencode` npm metadata, chat bug-report link, active runbooks/Better Stack URLs, and social bios update to `soleur-ai/soleur`. After a 14–30 day green soak, `jikig-ai` dual-accept fallbacks are removed, `jikig-ai` downgrades Team → Free, residual scripts/tests are cleaned, and permanent redirect-preservation guardrails are verified.

## Technical Requirements

### TR1: Cosign Exact-String Repository Verification & 5 OCI/Zot Namespaces

Because `cosign verify --certificate-github-workflow-repository` is an exact string match (not a regex) and gates `GITHUB_APP_PRIVATE_KEY` overlay delivery (ADR-241 D10), `apps/web-platform/infra/ci-deploy.sh` MUST retry across `("jikig-ai/soleur" "soleur-ai/soleur")` during the soak window (active org first so Phase A deploys succeed on attempt 1) while widening `ALLOWED_IMAGES` (via `ALLOWED_IMAGE_ORGS`) and `COSIGN_IDENTITY_REGEXP`. All 5 OCI/Zot pipelines (`soleur-web-platform`, `soleur-inngest-bootstrap`, `soleur-inngest-config`, `cosign`, `iron-proxy`) migrate to lowercase `ghcr.io/soleur-ai/*` and Zot `soleur-ai/*`.

### TR2: Multi-Root Terraform Safety

All 3 `provider "github"` roots (`infra/github`, `apps/web-platform/infra`, `apps/web-platform/infra/git-data-root-key`) flip `owner = "soleur-ai"` together with pre-transfer R2 state backups, verified numeric ruleset IDs (`14145388`, `13304872`, `20802604`), and a hard `0 destroy` check protecting `github_repository_file.marketplace_manifest` (ADR-182).

### TR3: Compliance & Security Gates

- Any sub-issue touching `apps/web-platform/{lib/auth,server/*auth*,app/api,supabase/migrations}` MUST invoke `soleur:gdpr-gate` (`hr-gdpr-gate-on-regulated-data-surfaces`).
- Any sub-issue editing `docs/legal/**` MUST pass all 5 legal CI gates and CLO Phase 5.5 attestation.
- Every deployment environment's `main`-only branch policy, required reviewers, and environment secrets MUST pass the ADR-241 O0 read-back gate post-transfer.

## Epic & Sub-Issues

- **Epic:** #13478
- **Phase A (Prep):** #13469, #13470, #13471, #13472
- **Phase B (Cutover):** #13473
- **Phase C (Wave 2 & Cleanup):** #13474, #13475, #13476, #13477
