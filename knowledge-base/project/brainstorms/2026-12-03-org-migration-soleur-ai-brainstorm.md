---
date: 2026-12-03
topic: org-migration-soleur-ai
lane: cross-domain
brand_survival_threshold: single-user incident
epic: 13478
branch: feat-org-migration-soleur-ai
draft_pr: 13468
---

# Brainstorm: Migrate `jikig-ai/soleur` (and `soleur-marketplace`) to `soleur-ai` GitHub Org

## User-Brand Impact

- **Artifact:** Transferring `jikig-ai/soleur` (and `jikig-ai/soleur-marketplace`) to the `soleur-ai` GitHub organization, along with all downstream runtime, CI/CD, Cosign OIDC, OCI/GHCR/Zot container pipelines, GitHub Apps, Terraform GitHub IaC, CLA evidence chain, legal/marketing links, and plugin install channels.
- **Vector:** Silent or loud outage of production deploys (Cosign OIDC `IMAGE_VERIFY_MODE=enforce` rejection withholding `GITHUB_APP_PRIVATE_KEY` overlay per ADR-241 D10, GHCR/Zot namespace mismatch), broken plugin update checks or installs for existing Claude Code / Devin / Codex / Cursor / OpenCode users, personal-account "Create Project" outage on `app.soleur.ai` (`POST /generate` 301→GET downgrade on `kb-template`), merge-queue deadlock or concurrency starvation (60→20 jobs on GitHub Free), CLA/R2 evidence-chain break, or accidental private-repo disclosure to non-admin org members (`default_repository_permission: read`, 4 members without 2FA).
- **Threshold:** `single-user incident` (tagged unconditionally per #5175).

## Lane

`cross-domain` (forced by `USER_BRAND_CRITICAL=true`; covers Engineering, Product, Legal, Operations, and Marketing).

## What We're Building

A zero-downtime, multi-wave migration transferring Soleur's public product repositories from `jikig-ai` to lowercase `soleur-ai` (renamed from `Soleur-ai` prior to transfer), updating every live runtime, CI/CD, Terraform, container registry, plugin distribution, legal, and marketing surface, while preserving permanent GitHub 301 redirects from `jikig-ai/*` and maintaining strict GDPR Art. 32 separation for private Jikigai-internal repositories.

### Phased Scope

- **Phase A (Pre-Transfer Prep — zero prod impact):**
  - Rename `Soleur-ai` → lowercase `soleur-ai`, convert 8 non-admin members to free Outside Collaborators on `soleur-benchmark`, harden org settings (`default_repository_permission: none`, `members_can_create_repositories: false`, selected-repo org secrets, 2FA required), upgrade `soleur-ai` to GitHub Team (60 concurrent Actions jobs, $4–$8/mo), exempt `soleur` + `soleur-marketplace` in `soleur-ai/.github` `org-cla-guard.yml`, pre-install required GitHub Apps and record/probe new `installation_id`s, publish `soleur-ai/.github/profile/README.md`, and build a reusable read-only org-transfer snapshot/diff script.
  - Patch `plugins/soleur/scripts/plugin-version.sh` (`curl -L`) and live-verify 301 redirect behavior on Claude Code, Codex, Devin CLI, and Devin Cloud (`git-manager.devin.ai`).
  - Ship dual-accept Cosign OIDC (`jikig-ai/soleur` ∪ `soleur-ai/soleur`) + `ALLOWED_IMAGES` (`ghcr.io/jikig-ai/*` ∪ `ghcr.io/soleur-ai/*`) bridge on live `web-1`/`web-2` and `inngest` hosts, plus dual-org runtime support in `apps/web-platform/server/` and `.claude/hooks/guardrails.sh`.
  - Pre-stage the Cutover PR covering all 3 Terraform `provider "github"` roots, hardcoded `installation-id`s, 3 hardcoded `github.repository` workflow guards, all 5 OCI/Zot pipelines (`soleur-web-platform`, `soleur-inngest-bootstrap`, `soleur-inngest-config`, `cosign`, `iron-proxy`), `soleur-marketplace-manifest.json`, Day-0 install/README/Eleventy core data (`site.json`, `github.js`, `githubStats.js`), and an org-transfer ADR.
- **Phase B (Freeze & Atomic Wave 1 Transfer — 15–30 min window, zero user downtime):**
  - Snapshot source state + back up all 3 R2 Terraform state objects; drain merge queue; transfer `jikig-ai/soleur` and `jikig-ai/soleur-marketplace` atomically; wire `soleur-ai` App installations, Doppler `GITHUB_INFRA_APP_INSTALLATION_ID` + `SOLEUR_REPO_OWNER`, and npm OIDC Trusted Publisher (`@soleur/opencode`); verify/re-seed all 11 deployment environments (12 environment-scoped Doppler tokens + 6 reviewer-gated policies), 3 rulesets, 30+ repo secrets, 7 vars, and `immutable-releases`; merge Cutover PR; run full canary deploy + Terraform apply + OAuth/marketplace smoke verification; post Discord notice.
- **Phase C (Wave 2 Completion, Legal/CLA, Content Sweep & Soak Retirement):**
  - Blue/green `kb-template` cutover (create public `soleur-ai/kb-template` → flip `KB_TEMPLATE_OWNER` → verify `POST /generate` → retire old); transfer ownership of `soleur-infra`, `soleur-board`, and `soleur-ai` GitHub Apps to `soleur-ai` and restore `public: false` on infra/board Apps; recreate `Soleur Kanban` Project v2 under `soleur-ai`; update `jikig-ai/operator-digest` checkout URLs (keeping `operator-digest` and `mu1-fixture` in `jikig-ai`).
  - Reconcile `soleur-ai/.github` CLA pipeline (migrate `Elvalio` verbatim, restore `#3210` `ccla-roster.json` Art. 13 notice, update `cla-evidence-reusable.yml`, keep FreeTSA monthly `.tsr` chain unbroken), update all 7 paired `docs/legal/*.md` + Eleventy mirrors (Tier 3 cosmetic: re-pin SHAs, no `TC_VERSION` bump; retain `Jikigai` legal entity & `legal@jikigai.com`), and append dated markers to `article-30-register.md`.
  - Sweep remaining Eleventy pillar/compare pages (8), blog posts (16), `@soleur/opencode` npm metadata, chat bug-report link, active runbooks & Better Stack runbook URLs, and social/directory profiles — explicitly leaving ~87% historical KB archives untouched.
  - After 14–30d green soak: retire `jikig-ai` dual-accept fallbacks, downgrade `jikig-ai` Team → Free (keep `jikig-ai` org active forever), clean residual test/watch scripts, and lock permanent do-not-recreate guardrails on `jikig-ai/soleur` and `jikig-ai/soleur-marketplace`.

## Why This Approach

A naive flag-day transfer breaks production deploys immediately (Cosign `IMAGE_VERIFY_MODE=enforce` exact-string repository match on live hosts), breaks CI runner capacity (GitHub Free 20-job cap vs Team's 60), risks destroying `.claude-plugin/marketplace.json` (`github_repository_file` has no `keep_on_destroy`), and risks exposing private repos or org secrets to 8 non-admin `Soleur-ai` members. Staging a dual-accept bridge before transfer — paired with the proven ADR-329 Cloudflare migration guardrails (read-only snapshot, pre-staged credentials, merge freeze, empty-diff verification) — achieves zero customer downtime and a clean rollback path during a 14–30 day soak.

## Key Decisions

| Decision | Choice | Decided By | Rationale |
|---|---|---|---|
| **Org casing** | Rename `Soleur-ai` → lowercase `soleur-ai` **before** transfer | Operator (A3) | Eliminates the OIDC-vs-OCI case split (`soleur-ai/soleur` across GitHub URLs, Cosign OIDC, npm Trusted Publisher, GHCR, Zot, and CLI commands). |
| **Org membership & Team plan** | Convert 8 non-admin members to free Outside Collaborators on `soleur-benchmark`, set `default_repository_permission: none`, disable repo creation, scope org secrets to selected repos, enforce 2FA, then upgrade `soleur-ai` to GitHub Team ($4–$8/mo) | Operator (A1) + CLO/COO/CTO | Preserves 60-job Actions concurrency (#8450), prevents 9× Team seat-cost spike ($40/mo), and closes Art. 32 access/secret-exposure gaps before prod CI/CD moves. |
| **Wave 1 vs Wave 2 repo & App scope** | Wave 1 atomic: `soleur` + `soleur-marketplace`. Wave 2: blue/green `kb-template`, transfer `soleur-infra`/`soleur-board`/`soleur-ai` Apps, new `soleur-ai` Kanban Project v2. Stay in `jikig-ai`: `operator-digest` & `mu1-fixture`. | Operator (A2) + CTO/CPO/CLO | Keeps `infra/github` single-provider (no `marketplace_manifest` destroy hazard), protects `POST /generate` on `kb-template`, aligns customer-facing App publisher, and maintains Art. 32 separation for private `operator-digest`. |
| **Host & runtime cutover pattern** | Dual-accept bridge (`jikig-ai/soleur` ∪ `soleur-ai/soleur`) shipped to live hosts & prod web-platform before transfer; retired after 14–30d soak | CTO (technical ruling) | `ci-deploy.sh` enforces exact Cosign `--certificate-github-workflow-repository` and `ALLOWED_IMAGES`; dual-accept guarantees zero downtime and rollback verifiability. |
| **Zot registry namespace** | Migrate Zot namespace from `jikig-ai/*` to lowercase `soleur-ai/*` across all 5 OCI images with dual-accept overlap | CTO (technical ruling) | `ci-deploy.sh:2997` derives Zot path directly from `IMAGE#ghcr.io/`; avoiding split GHCR/Zot org names prevents permanent drift. |
| **GitHub App migration method** | Transfer ownership of existing Apps (`soleur-infra`, `soleur-board`, `soleur-ai`) instead of creating new Apps | CTO (technical ruling) | Preserves App IDs (`5118911`, `3261325`), bot UIDs (`335404629`), signing keys, ruleset bypass actors, and CLA allowlist; only `installation_id`s change. |
| **`org-cla-guard.yml` sequencing** | Exempt `soleur` + `soleur-marketplace` in `soleur-ai/.github` pre-transfer; unify CLA in Wave 2 after fixing 3 live defects (`Elvalio`, `#3210` Art. 13 notice, `cla-evidence-reusable.yml` repo refs) | CTO + CLO (technical/legal ruling) | Decouples R2 Object Lock + `merge_group` synthetics from org-transfer blast radius. |
| **Legal entity vs GitHub org** | Keep `Jikigai` (`Jikigai SAS`, `legal@jikigai.com`) verbatim as legal controller/licensor; update only GitHub org URLs (`docs/legal/*` Tier 3 cosmetic, re-pin SHAs, no `TC_VERSION` bump) | CLO + CMO | Operational hosting namespace move is not a legal-entity or controller change; avoids forced T&C re-acceptance. |
| **Historical KB archives** | Do NOT bulk-rewrite ~2,095 historical KB files (`archive/`, `learnings/`, `post-mortems/`, `audits/`, `*-digest.md` = 87% of 5,377 KB matches) | Repo Research + CLO + CMO | Preserves historical accuracy and append-only audit trails; GitHub 301 redirects keep old links resolving. |
| **Permanent redirect invariant** | Never delete `jikig-ai` org and never recreate `jikig-ai/soleur` or `jikig-ai/soleur-marketplace` | CTO + CPO + CMO | GitHub preserves web, API, and git 301 redirects permanently only while the old org exists and slugs stay unclaimed. |
| **Productize Candidate** | `scripts/gh-org-transfer-snapshot.sh` (reusable read-only GitHub org/repo pre-flight snapshot & post-transfer empty-diff gate — tracked in Sub-Issue 1) | COO | Closes the operational verification gap first exposed by the 2026-11-18 Cloudflare account move. |

## Blast-Radius Inventory (Measured at `origin/main` `bb03ea88ad`)

- **Total `jikig-ai` references:** **7,125** exact (7,130 case-insensitive) across **2,767 tracked files**:
  - `knowledge-base/`: 2,261 files / 5,377 matches (~87% historical immutable archives; ~147 live operational/legal/runbook files to update selectively)
  - `apps/`: 184 files / 650 matches (web-platform runtime, infra, CLA scripts, tests)
  - `scripts/`: 133 files / 361 matches (35 active ops/CI scripts + 46 followthroughs + tests)
  - `plugins/`: 104 files / 265 matches (manifests, `plugin-version.sh`, skills, Eleventy docs/blog, tests)
  - `.claude/`: 7 files / 182 matches (`guardrails.sh:786` + hook tests)
  - `.github/`: 34 files / 108 matches (workflows, actions, scripts, funding/templates)
  - `tests/`: 21 files / 102 matches (script tests + TF plan fixtures)
  - `infra/`: 6 files / 35 matches (`infra/github/` Terraform root)
  - `docs/`: 7 files / 27 matches (`docs/legal/*.md` only)
  - Root / `packages/` / `.devin/` / `.cursor-plugin/`: 10 files / 18 matches
- **Live GitHub state:** 3 active rulesets (`14145388`, `13304872`, `13044280`), 11 deployment environments (5 holding 12 environment-scoped Doppler tokens, 6 with `@deruelle` required reviewers), 30+ repo secrets, 7 repo vars, 9 installed GitHub Apps on `jikig-ai` (1 on `Soleur-ai`), 1 org Project v2 (`jikig-ai/projects/2`), `immutable-releases` enabled, dormant GitHub Pages (`cname: soleur.ai`; live `soleur.ai` is Cloudflare Pages direct upload with zero GitHub coupling).

## Open Questions

1. **Org Admin confirmation (`agafox`):** Confirm in Sub-Issue 1 whether `agafox` should retain `OrganizationAdmin` (which carries `CI Required`/`CLA Required` ruleset bypass and environment/secret access) on `soleur-ai` once production `soleur` moves in.
2. **GitHub Copilot & unused Apps (`entire`, `boxes-dev`):** Confirm in Sub-Issue 1 whether GitHub Copilot ($10/mo) is billed on `jikig-ai` org or personal account, and whether `entire` and `boxes-dev` Apps (zero repo references) can be dropped instead of reinstalled on `soleur-ai`.
3. **Devin Cloud redirect behavior:** Live-test `git-manager.devin.ai` proxy against a transferred test repo in Sub-Issue 2 before Wave 1 freeze.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering
**Summary:** Zero-downtime transfer is achievable only by shipping a dual-accept bridge on live hosts (`ci-deploy.sh` Cosign exact-string repository match + `ALLOWED_IMAGES`, `cloud-init-inngest.yml`) and `apps/web-platform/server/` before transfer, transferring `soleur` + `soleur-marketplace` atomically (shared `infra/github` Terraform provider, no `keep_on_destroy` on `marketplace_manifest`), migrating all 5 OCI/Zot namespaces to lowercase `soleur-ai/*`, and re-wiring new GitHub App installation IDs + npm OIDC Trusted Publisher. Keep `operator-digest` and `mu1-fixture` in `jikig-ai`.

### Product
**Summary:** Tagged `single-user incident`. Code-verified two user-facing traps: `plugins/soleur/scripts/plugin-version.sh` invokes `curl` without `-L` (breaking `/soleur:version` and update checks on 301 unless patched pre-transfer), and `apps/web-platform/server/github-app.ts` `POST /repos/.../generate` on `kb-template` downgrades 301→GET (requiring a Wave 2 blue/green clone instead of raw transfer). Live-verify Claude Code, Codex, Devin CLI, and Devin Cloud 301 redirects before cutover and never rename `"name": "soleur-marketplace"`.

### Legal
**Summary:** No legal blocker to transferring public `soleur` once Art. 32 org governance (`default_repository_permission: none`, `members_can_create_repositories: false`, selected-repo org secrets, 2FA after re-scoping 4 non-2FA members) is hardened. Hard blocker on moving private `operator-digest` into `soleur-ai`. Before unifying CLA into `soleur-ai/.github`, fix 3 live defects (missing `Elvalio` signature, omitted `#3210` `ccla-roster.json` Art. 13 notice, hardcoded `jikig-ai/soleur` in `cla-evidence-reusable.yml`). Update 7 paired `docs/legal/*.md` + mirrors as Tier 3 cosmetic (re-pin SHAs, no `TC_VERSION` bump; keep `Jikigai` controller and `legal@jikigai.com` unchanged) and run `soleur:gdpr-gate` on any sub-issue touching `apps/web-platform/{lib/auth,server/*auth*,app/api}`.

### Operations
**Summary:** Upgrading `soleur-ai` to GitHub Team is a hard pre-transfer blocker (60 vs 20 concurrent Actions jobs per #8450), and pruning the 8 non-admin members to free Outside Collaborators before upgrading avoids a 9× billing spike ($40/mo vs $4–$8/mo). Apply ADR-329 Cloudflare migration guardrails: read-only source snapshot + post-transfer empty-diff gate (including all 11 environments / 12 env-scoped tokens), pre-staged App tokens, 7-day rollback soak with `jikig-ai` kept on Team, and confirm GitHub Code Quality stays OFF (#9730).

### Marketing
**Summary:** Net positive for brand and AEO (resolves the 7/10 entity-clarity penalty flagged in `2026-04-22-aeo-audit.md`). `soleur.ai` (Cloudflare Pages direct upload) has zero canonical/downtime risk. Day-0 lever is updating `plugins/soleur/docs/_data/{site.json,github.js,githubStats.js}`, `README.md`, `getting-started.njk`, `changelog.njk`, and publishing `soleur-ai/.github/profile/README.md`, followed by batched updates to 8 pillar/compare pages, 16 blog posts, npm metadata, and social bios while enforcing permanent redirect preservation on `jikig-ai/*`.

## Capability Gaps

- **Reusable GitHub-org pre-flight snapshot & post-transfer empty-diff script (Operations):** Checked `scripts/` and `plugins/soleur/skills/` via `git ls-files | grep -iE 'org[-_ ]transfer|repo[-_ ]transfer|snapshot'` (zero matches). Unlike Cloudflare's migration runbook (`cloudflare-account-migration.md`), no script exists to snapshot GitHub repo rulesets, deployment environments, reviewers, secret names, variables, webhooks, and Pages settings for automated post-transfer diff verification. Tracked in #13469.

## Tracking Epic & Sub-Issues

- **Epic:** #13478 — `epic: migrate jikig-ai/soleur (and soleur-marketplace) to soleur-ai GitHub org`
- **Phase A (Pre-Transfer Prep):** #13469, #13470, #13471, #13472
- **Phase B (Atomic Wave 1 Cutover):** #13473
- **Phase C (Wave 2 Completion & Soak Retirement):** #13474, #13475, #13476, #13477
