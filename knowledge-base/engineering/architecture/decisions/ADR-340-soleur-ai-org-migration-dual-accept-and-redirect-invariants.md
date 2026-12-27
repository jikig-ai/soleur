---
title: Migrate public Soleur repositories to lowercase soleur-ai behind a pre-staged dual-accept bridge and permanent redirect lock
status: active
date: 2026-12-03
issue: 13478
amends: [ADR-135, ADR-182, ADR-241]
supersedes: none
related_adrs: [ADR-006, ADR-032, ADR-080, ADR-096, ADR-100, ADR-169, ADR-329]
related_runbooks:
  - knowledge-base/engineering/operations/runbooks/inngest-server.md
---

# ADR-340: Migrate public Soleur repositories to lowercase `soleur-ai` behind a pre-staged dual-accept bridge and permanent redirect lock

Plan: `knowledge-base/project/plans/2026-12-03-feat-org-migration-soleur-ai-plan.md`.
Spec: `knowledge-base/project/specs/feat-org-migration-soleur-ai/spec.md`.
Epic: `#13478` (Phase A `#13469`, `#13470`, `#13471`; Phase B `#13472`, `#13473`; Phase C `#13474`–`#13477`).

## Context

Soleur's primary public repository (`jikig-ai/soleur`), plugin marketplace (`jikig-ai/soleur-marketplace`), and KB seed template (`jikig-ai/kb-template`) currently reside under the legal-entity GitHub organization `jikig-ai` rather than the product organization `soleur-ai`. Consolidating the public product repositories under lowercase `soleur-ai` resolves brand and AEO entity-split friction without altering the underlying legal entity.

Transferring repositories across GitHub organizations without preparation triggers five immediate production failures:

1. **Deploy & key-overlay failure (ADR-241 D10):** `apps/web-platform/infra/ci-deploy.sh` verifies container images under `IMAGE_VERIFY_MODE=enforce` using Cosign's exact-string `--certificate-github-workflow-repository` pin (`jikig-ai/soleur`) and a single-org image allowlist. Post-transfer releases emit OIDC repository `soleur-ai/soleur`, causing deploys to fail and withholding `GITHUB_APP_PRIVATE_KEY` on `web-1` and `web-2`.
2. **Dedicated Inngest config-refresh rejection (ADR-135 HARD-1):** `apps/web-platform/infra/cloud-init-inngest.yml` pins `IDENTITY_REGEXP` to `jikig-ai/soleur`, and `inngest-config-refresh.sh` is structurally prohibited from modifying its own verifier regexp.
3. **CLI update-check breakage:** `plugins/soleur/scripts/plugin-version.sh` invokes `curl` without `-L`, turning GitHub Compare API 301 redirects into `compare-unparseable` (`relation=unknown`) for every existing user.
4. **Web-platform cron & webhook misrouting:** Eight runtime files under `apps/web-platform/server/` hardcode `jikig-ai` / `jikig-ai/soleur`.
5. **Target-org governance, concurrency, and verification exposure (ADR-329):** The target organization requires lowercase renaming (`Soleur-ai` → `soleur-ai`), member pruning to 2 organization admins (converting non-admin contributors to free public outside collaborators on benchmark repositories), 2FA and repository-permission hardening, GitHub Team concurrency (60 concurrent hosted Actions jobs vs Free's 20, per ADR-032), and a read-only snapshot + empty-diff verification gate covering ADR-241 O0 deployment environments, rulesets, secrets, variables, webhooks, Pages, and `immutable-releases`.

## Considered Options

- **Option A: Pre-staged dual-accept bridge + read-only snapshot/empty-diff gate + 14–30 day soak retirement (chosen).**
  Ship standalone CLI redirect safety (`#13470`, `semver:patch`) first, harden `soleur-ai` and commit a fail-closed snapshot/diff/hardening gate (`#13469`), land a strictly additive dual-accept bridge (`jikig-ai/soleur` ∪ `soleur-ai/soleur`) on `web-1`, `web-2`, `soleur-inngest`, web-platform runtime, and local guardrails (`#13471`), then execute an atomic Wave 1 transfer (`#13472`, `#13473`) verified by empty diff and retire fallbacks after a 14–30 day green soak (`#13477`).
- **Option B: Relax Cosign `--certificate-github-workflow-repository` to SAN-only or flip `IMAGE_VERIFY_MODE=warn` during transfer.**
  Rejected: violates ADR-241 D10 (SAN-only admits branch workflows referencing `reusable-release.yml@main`, and warn-mode returns exit `3` which still withholds `GITHUB_APP_PRIVATE_KEY`).
- **Option C: Add a multi-repo Zot pull loop inside `cloud-init-inngest.yml` or edit `cloud-init-registry.yml` during Phase A.**
  Rejected: `cloud-init-inngest.yml` operates near the 32,768 B Hetzner `user_data` cap (requiring dual-org mirroring on the CI producer side in `#13472`), and editing `cloud-init-registry.yml` triggers un-gated auto-replacement of the live registry host (ADR-169).
- **Option D: Transfer all repositories including internal/private legal and fixture repos into `soleur-ai`, then delete `jikig-ai`.**
  Rejected: violates GDPR Art. 32 separation for `operator-digest` and destroys permanent GitHub 301 redirects for every existing CLI, marketplace, and web link.

## Decision

1. **Lowercase product org & legal-entity boundary:** Public product repositories (`soleur`, `soleur-marketplace`, and in Wave 2 `kb-template`) move to lowercase `soleur-ai`. **`Jikigai SARL`** remains the sole legal entity, data controller, and licensor (`legal@jikigai.com`, `ops@jikigai.com`, Sentry org `jikigai-eu`).
2. **GDPR Art. 32 repository separation:** Private `jikig-ai/operator-digest` and internal test fixture `jikig-ai/mu1-fixture` remain in `jikig-ai` permanently and are never moved to `soleur-ai`.
3. **Pre-staged dual-accept invariants (Phase A, `#13471`):**
   - `apps/web-platform/infra/ci-deploy.sh` widens `COSIGN_IDENTITY_REGEXP` to `(jikig-ai|soleur-ai)` on `@refs/heads/main$` (zero tag arm), keeps `COSIGN_WORKFLOW_REF="refs/heads/main"` strict, iterates exact 2-entry `COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")` (active org first) around the single `docker run` site while preserving `#6129` exact attempt counts and `T-1a-7`/`G6s` pins, and keeps `ALLOWED_IMAGES` single-valued paired with exact 2-entry `ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai")`.
   - `apps/web-platform/infra/cloud-init-inngest.yml` widens `IDENTITY_REGEXP` to `(jikig-ai|soleur-ai)` on `@refs/heads/main$` paired with non-comment prose compaction keeping `user_data` headroom `>= 448 B` (`>= 64 B` above the 384 B floor) and is delivered via immutable `inngest-host-replace` + mandatory `#7228` `cutover-inngest.yml -f op=resume`.
   - `apps/web-platform/server/` reads `SOLEUR_REPO_OWNER` (default `"jikig-ai"`) uniformly at module load via leaf module `apps/web-platform/server/github/soleur-repo-owner.ts` (container restart required on flip, matching `KB_TEMPLATE_OWNER`) and dual-lists both orgs for push-reconcile ignore, draft-CI light path, and roadmap-review allowlist.
   - `.claude/hooks/guardrails.sh` treats both `jikig-ai` and `soleur-ai` (case-insensitive via lexer normalization) as first-party orgs.
4. **Fail-closed configuration parity & org-hardening gate (ADR-329, `#13469`):** `scripts/gh-org-transfer-snapshot.sh` captures all 8 repository surfaces (with ADR-241 O0 environment policies/reviewers/secret names, full 3-key ruleset payloads, strict array-type pagination with `total_count` parity, sanitized webhook URLs, mode `0700` outside git) plus minimized hashed `org.json`, enforcing `assert-hardened-org` pre-transfer and empty-diff parity post-transfer.
5. **CLI redirect continuity (`#13470`):** `plugins/soleur/scripts/plugin-version.sh` ships independently (`semver:patch`) passing `-q -fsSL --proto =https --proto-redir =https --max-redirs 5` so Compare API 301 redirects resolve safely without HTTP downgrade or credential forwarding.
6. **Pre- vs post-transfer rollback asymmetry:** Before Wave 1 transfer (`#13473`), Phase A dual-accept PRs are cleanly revertible. **After Wave 1 transfer (`#13473`), reverting the Phase A dual-accept bridge (`#13471`) is a Sev-1 outage** because `.github/workflows/apply-deploy-pipeline-fix.yml` would push single-org `jikig-ai/soleur` `ci-deploy.sh` back to `web-1` and `web-2`, breaking deploys and withholding `GITHUB_APP_PRIVATE_KEY`. Post-transfer issues MUST fix forward.
7. **Permanent redirect lock & soak retirement (`#13477`):** After a 14–30 day green soak post-transfer, dual-accept `jikig-ai` fallbacks are retired (`#13477`) and `jikig-ai` downgrades from Team to Free. The `jikig-ai` organization MUST remain alive permanently with the `soleur` and `soleur-marketplace` repository slugs permanently unclaimed so GitHub's web, git, and REST API 301 redirects remain valid indefinitely.

## Consequences

- **Positive:** Zero user-facing HTTP downtime across both Phase A and Wave 1 cutover; existing CLI and web plugin users survive the org move without manual reconfiguration; Cosign OIDC verification and `G6s` Tier-B census pins never relax to warn-only or SAN-only.
- **Trade-offs:** Delivering `cloud-init-inngest.yml`'s widened `IDENTITY_REGEXP` requires one bounded maintenance window (`15–60 min + inngest-cutover approval latency`) for `inngest-host-replace` + `op=resume` because ADR-135 HARD-1, ADR-100 single-writer, and Hetzner's single-attach LUKS volume preclude blue-green cutover; `SOLEUR_REPO_OWNER` flips require a web container restart on `web-1` and `web-2`.
- **Follow-up:** Dual-org Zot mirroring, 3-root Terraform flips, and C4 diagram text updates land in `#13472`; atomic transfer executes in `#13473`; Wave 2 migrations and soak retirement complete in `#13474`–`#13477`.
