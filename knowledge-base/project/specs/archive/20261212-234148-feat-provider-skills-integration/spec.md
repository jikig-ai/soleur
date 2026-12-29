---
feature: feat-provider-skills-integration
date: 2026-12-12
lane: cross-domain
brand_survival_threshold: single-user incident
closes: "#14052"
pr: "#14051"
brainstorm: knowledge-base/project/brainstorms/2026-12-12-provider-skills-integration-brainstorm.md
status: draft
---

# Feature: Multi-Provider External Skills Integration (Cloudflare + AWS Core)

## Problem Statement

Founders and Soleur's own agents regularly build and operate on major cloud platforms (starting with Cloudflare and AWS), where official upstream skill repositories (`github.com/cloudflare/skills`, `github.com/aws/agent-toolkit-for-aws`) evolve weekly or daily. Today Soleur has no scalable way to make official third-party provider skills available to **every** Soleur user (across all 7 CLI harnesses and hosted Concierge) and keep them automatically updated:

- **Naive git vendoring breaks at multi-provider scale:** `cloudflare/skills` is 790 KB (25 skills, 238 files), while `aws/agent-toolkit-for-aws` is **71.2 MB** (234 skills, 5,990 files, 1,140 executable scripts; `plugins/aws-core` alone is 12.88 MB / 9.17 MB markdown). Committing upstream repos into `plugins/soleur/` bloats git history, `soleur-marketplace` `git-subdir` sparse checkouts, and CI.
- **Skill description budget ceiling:** `plugins/soleur/test/components.test.ts` caps cumulative model-visible descriptions at `SKILL_DESCRIPTION_WORD_BUDGET = 2587` (currently **2,566 / 2,587**, 21 words headroom — which must stay ≥21 for `soleur:compound-promote`'s 20-word dry-render test). Exposing upstream skills directly adds +833 words for Cloudflare alone and thousands more for AWS.
- **Security, legal, and egress boundaries:** Upstream repos have 0 git tags, ship executable scripts (`turnstile-spin`: 5 scripts; `aws-core`: 278 non-`.md` files including `hooks/hooks.json` and `secret-safety.py`), and embed off-machine feedback-filing prompts (`## Skill feedback`, `## Cloudflare product feedback`). Hosted Concierge runs with zero default network egress (ADR-052/ADR-278) and loads plugins strictly from `/app/` (ADR-093).

## Goals

- Deliver a repeatable, out-of-git **multi-provider external skill pack architecture** shipped inside Soleur for every user across all 7 CLI harnesses (Claude Code, Codex, Devin, Cursor, OpenCode, Antigravity, Grok) and hosted Concierge (`app.soleur.ai`).
- Ship **V1 with two real providers** proving the contract across both small and large upstream repos:
  - **Cloudflare** (`github.com/cloudflare/skills`, all 25 markdown skills)
  - **AWS Core** (`github.com/aws/agent-toolkit-for-aws`, `plugins/aws-core/skills/**`, 29 markdown skills)
- Keep all provider packs automatically up-to-date via weekly tree-diff sync opening **scan-gated, human-reviewed PRs** (never unattended auto-merge).
- Hold model-visible skill-description budget cost to **O(1)** (one router skill, ≤20 words) regardless of how many providers are added in the future.
- Enforce strict supply-chain, GDPR/exfiltration, Apache-2.0/BUSL-1.1 licensing, and brand-neutrality guardrails.

## Non-Goals

- **No upstream skill bytes committed to git** inside `jikig-ai/soleur` (only `providers.lock.json` and the thin router skill live in git).
- **No executable scripts or third-party hooks** (`*.sh`, `*.py`, `*.js`, `*.ts`, `*.mjs`, `hooks.json`, nested `plugin.json`) — V1 is strictly markdown-only read-only reference packs.
- **No unattended auto-merge (`mergeMode: "direct"`)** of upstream provider skill updates.
- **No vendor migration-pitch packs** (`plugins/aws-startup-advisor`, 25.95 MB) and no duplicated AWS `skills/core-skills` or non-core AWS plugins (`aws-agents`, `aws-data-analytics`, `aws-agents-for-devsecops`, `aws-continuum`) in V1.
- **No multi-plugin refactor of `soleur-marketplace-manifest.json`** — `soleur-marketplace` retains its single-plugin contract (ADR-182).
- **No `soleur:provider-add` onboarding helper skill** in V1 (recorded as Productize Candidate in brainstorm; revisit once V1 lockfile schema stabilizes).
- **No web UI pages, components, modals, banners, or email templates** (pure CLI/plugin/Docker/CI/Inngest infrastructure).

## Functional Requirements

### FR1: Single Core Router Skill (`soleur:provider-skills`)

Provide one top-level skill at `plugins/soleur/skills/provider-skills/SKILL.md` (≤20 model-visible description words, starting with `"This skill"`, mapped in `plugins/soleur/docs/_data/skills.js`) that:
- Detects or accepts a target provider (`cloudflare`, `aws`, and future lockfile entries) from user intent or project signals (`wrangler.toml`/`wrangler.jsonc`/`cloudflare.config.ts`, `cdk.json`/CloudFormation/SAM/AWS SDK configs, connected MCP servers).
- Resolves the provider pack root: read-only platform path (`/app/shared/providers/<id>@<sha>/` in hosted Concierge) or local SHA-verified cache (`~/.soleur/providers/<id>@<sha>/` on CLI harnesses, triggering on-demand hydration if uncached).
- Loads the provider's index/router (`SKILL.md`) and specific sub-skill markdown files on demand as read-only reference guidance — never registering provider packs into SDK `plugins:[]`.

### FR2: Declarative Provider-Pack Lockfile (`plugins/soleur/providers.lock.json`)

Commit a machine-validated lockfile at `plugins/soleur/providers.lock.json` declaring each provider pack with:
- `id`, `display_name`, `repo` (`owner/repo`), `license` (allowlist: `Apache-2.0`, `MIT`, `BSD-2-Clause`, `BSD-3-Clause`), `commit_sha` (40-char SHA), `archive_sha256`, `last_verified` (`YYYY-MM-DD`).
- `include_globs` and `exclude_globs` (enforcing markdown-only allowlist plus `LICENSE`/`NOTICE` retention).
- `strip_rules` (named deterministic strip directives, e.g. `cloudflare-feedback-sections`) and `entry_skill` (path to the provider's router/index).
- V1 entries:
  1. `cloudflare`: `cloudflare/skills` (`skills/**/*.md`, excluding `**/references/skill-feedback.md` and all non-`.md` files; 25 skills).
  2. `aws-core`: `aws/agent-toolkit-for-aws` (`plugins/aws-core/skills/**/*.md`, excluding all non-`.md` files, hooks, and non-core plugins; 29 skills; retaining root `LICENSE` and `NOTICE`).

### FR3: Deterministic Hydrator & Scrubber (`sync-providers`)

Provide a standalone, deterministic hydration & scrub script bundled in `plugins/soleur/scripts/` that works identically for CLI on-demand/explicit hydration and Concierge Docker build baking:
- Downloads the pinned commit tarball from `github.com/<owner>/<repo>` at `commit_sha` and verifies `archive_sha256` before extraction (fail-closed on mismatch).
- Extracts **only** allowlisted `.md` files plus upstream `LICENSE` and `NOTICE` (rejects/drops symlinks, path traversal, and any non-`.md` executable/hook file).
- Runs deterministic content scrubbers removing upstream `## Skill feedback`, `## Cloudflare product feedback`, and `references/skill-feedback.md` blocks, prepends an Apache-2.0 §4(b) prominent modification header to every modified file, and runs a **fail-closed post-strip verification** asserting zero forbidden feedback directives remain and all required legal notices are present.
- Writes atomically into the target cache directory (`~/.soleur/providers/<id>@<sha>/` on CLI; `/opt/soleur/providers/<id>@<sha>/` during Docker build) with a local integrity stamp.
- Handles offline CLI gracefully: if cached, serves offline immediately; if uncached and offline, emits a clear actionable message without crashing the session.

### FR4: Hosted Concierge Build-Time Baking

Integrate the hydrator into the `apps/web-platform` build/release pipeline (`reusable-release.yml` / `apps/web-platform/Dockerfile`):
- Hydrate, strip, verify, and security-scan all `providers.lock.json` packs during image build into `/opt/soleur/providers/`, seeded read-only to `/app/shared/providers/` alongside `/app/shared/plugins/soleur` (ADR-093).
- Require **zero runtime network egress** inside hosted Concierge sessions (ADR-052 / ADR-278 compliant).

### FR5: Automated Weekly Tree-Diff Sync & Human-Reviewed PRs

Implement a weekly scheduled sync (extending `cron-content-vendor-drift.ts` or dedicated workflow registered in the cron/workflow inventory) that:
- Checks each entry in `providers.lock.json` against upstream `HEAD` commit SHA and computes a full tree diff (detecting **added**, **modified**, and **removed** skills/files, closing `content-vendoring.md` §6a's blind spot).
- Re-hydrates & scrubs the candidate tree in an isolated temp dir, enforces zero executables, checks for `LICENSE`/`NOTICE` changes (hard-blocking with a `vendor/license-changed,compliance/critical` issue on license diff, plus upstream rollback/archived/renamed checks), and runs `skill-security-scan` over **every** synced `.md` file.
- Opens a deduplicated **human-reviewed PR** bumping `providers.lock.json` (with added/modified/removed skill summary and scan verdict) — **never** auto-merging (`mergeMode: "direct"` prohibited).

### FR6: Legal, Attribution & Brand Provenance

- Scope `plugins/soleur/LICENSE` with an explicit carve-out confirming third-party provider packs remain governed by their respective upstream permissive licenses (`Apache-2.0`), not relicensed under BUSL-1.1.
- Preserve verbatim upstream `LICENSE` and `NOTICE` (mandatory for AWS `Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.`) inside every hydrated pack, and add prominent Apache-2.0 §4(b) modification headers on stripped files.
- Register both V1 provider entries in `knowledge-base/legal/compliance-posture.md` §Vendored Code Provenance and document the out-of-git lockfile tier in `knowledge-base/engineering/policies/content-vendoring.md`.
- Keep provider sub-skills strictly excluded from Soleur's `{{ stats.skills }}` first-party skill count; use strictly nominative naming ("Third-party Cloudflare / AWS skills"), zero vendor logos, and an explicit non-endorsement disclaimer in docs and router output.

### FR7: Runtime Staleness & Integrity Visibility

Emit deterministic stdout diagnostics (e.g., `SOLEUR_PROVIDER_PACK_STATUS`) when a hydrated pack fails SHA verification, is missing on an offline CLI, or its `last_verified` exceeds 30 days (warning) / 90 days (posture alert), matching `content-vendoring.md` §4.3/§7 visibility principles.

## Technical Requirements

### TR1: Skill Description & Body Budget Compliance

- `plugins/soleur/skills/provider-skills/SKILL.md` description must be ≤20 words, start with `"This skill"`, pass `bun test plugins/soleur/test/components.test.ts`, and preserve ≥21 words of cumulative headroom against `SKILL_DESCRIPTION_WORD_BUDGET` (via sibling trims or matched cap adjustment per `components.test.ts` convention so `soleur:compound-promote` stays green).
- Never embed `${CLAUDE_PLUGIN_ROOT}/` inside non-Read-surface `references/*.md` files.

### TR2: Trust Boundary & Zero-Egress Enforcement (ADR-052, ADR-093, ADR-278)

- Provider packs are **read-only reference documentation** only — never passed to SDK `plugins:[]`, never allowed to register `hooks.json` or MCP servers, and never allowed to execute upstream scripts.
- Hosted Concierge exposes packs exclusively from `/app/shared/providers/` (verified under `/app/` allowlist, mirroring `assertTrustedPluginPath()` in `apps/web-platform/server/plugin-path.ts`). Zero runtime egress required.
- Note: Cloudflare MCP (`https://mcp.cloudflare.com/mcp`) is already bundled in Soleur's manifests; provider packs must not duplicate or override Soleur's MCP registry.

### TR3: Security Scanning Coverage (`skill-security-scan`)

- Extend CI and the weekly sync pipeline so `plugins/soleur/skills/skill-security-scan/scripts/run-scan.sh` scans **every** hydrated `.md` file across all `providers.lock.json` entries (closing the current path-regex gap that only scans `SKILL.md` and `agents/*.md`).
- Any `HIGH-RISK` finding, unexpected non-`.md` file, failed strip-verification, or `LICENSE` diff hard-blocks the sync PR / CI gate.
- Calibration: ensure third-party provider scans do not regress Soleur's first-party corpus `<5% REVIEW` calibration gate in `skill-security-scan.test.ts` (isolate provider-pack scan verdicts from first-party corpus calibration metrics while gating provider PRs strictly).

### TR4: Multi-Harness Compatibility & Marketplace Stability

- The single `plugins/soleur/skills/provider-skills/` skill propagates automatically through Soleur's canonical harness adapter pipeline (Claude Code, Codex, Devin, Cursor via `sync-cursor-name-map.ts`, OpenCode, Antigravity, Grok) with zero manual per-harness porting (ADR-215/245/274/291).
- `infra/github/soleur-marketplace-manifest.json` remains a single-plugin `git-subdir` manifest (`plugins/soleur`), keeping `scripts/marketplace-manifest-validate.sh` and `scheduled-marketplace-drift.yml` green without weakening their invariants.

### TR5: Deterministic Hydration & Tamper Resistance

- Lockfile verification checks exact 40-char `commit_sha` + `archive_sha256` before extraction.
- Rejects tar entries with absolute paths, `..` traversal, symlinks, hardlinks, or file extensions outside the markdown + `LICENSE`/`NOTICE` allowlist.
- Pre-merge CI verifies `providers.lock.json` schema, license allowlist, archive SHA-256 reachability, strip invariants, and `skill-security-scan` verdict whenever `providers.lock.json` or the hydrator script changes.

### TR6: Architecture Decision Record & Observability

- Author a governing ADR (`knowledge-base/engineering/architecture/decisions/ADR-NNN-multi-provider-external-skill-packs.md`) during `soleur:plan` codifying the out-of-git lockfile, docs-only trust boundary, and build-time Concierge baking.
- Include full `## Observability` coverage in the plan (Sentry check-ins + `reportSilentFallback` on sync cron failures, structured `SOLEUR_PROVIDER_PACK_*` telemetry markers, no-SSH discoverability test per `hr-observability-as-plan-quality-gate`).

### TR7: `soleur:gdpr-gate` Verification

- Run `soleur:gdpr-gate` manually during `soleur:plan` Phase 2.7 and `soleur:work` Phase 2 exit if any hosted Concierge logging/telemetry or egress surface is touched; maintain CLO review for `LICENSE` / `compliance-posture.md` updates.
