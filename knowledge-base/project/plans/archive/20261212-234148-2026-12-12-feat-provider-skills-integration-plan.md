---
title: "feat: multi-provider external skills integration (Cloudflare + AWS Core)"
type: feat
date: 2026-12-12
slug: feat-provider-skills-integration
branch: feat-provider-skills-integration
issue: 14052
closes: 14052
priority: P2
domain: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# feat: Multi-Provider External Skills Integration (Cloudflare + AWS Core)

## Overview

Implement a repeatable, security-gated **multi-provider external skill pack architecture** shipped inside Soleur for every user across all seven CLI harnesses (Claude Code, Codex, Devin, Cursor, OpenCode, Antigravity, Grok) and hosted Concierge (`app.soleur.ai`).

V1 ships **one thin core router skill** (`plugins/soleur/skills/provider-skills/SKILL.md`, 19 words) plus a committed **provider-pack lockfile** (`plugins/soleur/providers.lock.json`) pinning two upstream Apache-2.0 repositories by exact commit SHA and archive SHA-256 — **Cloudflare** (`github.com/cloudflare/skills`, all 25 markdown skills) and **AWS Core** (`github.com/aws/agent-toolkit-for-aws`, `plugins/aws-core/skills/**`, 29 markdown skills) — with **zero upstream skill bytes committed to git**. A single zero-dependency Node ESM hydrator/scrubber (`plugins/soleur/scripts/sync-providers.mjs`) powers three surfaces identically: CLI on-demand/explicit hydration into `~/.soleur/providers/<id>@<sha>/`, hosted Concierge Docker build-time baking into read-only `/usr/local/share/soleur/providers/<id>@<sha>/`, and a weekly GitHub Actions tree-diff sync opening **human-reviewed, `skill-security-scan`-gated PRs** (never auto-merged).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## User-Brand Impact

- **If this lands broken, the user experiences:** Missing or stale Cloudflare/AWS platform guidance via `soleur:provider-skills`, broken offline hydration on CLI, or Concierge `Read`/`Glob`/`Grep` denials when agents attempt to read `/usr/local/share/soleur/providers/`.
- **If this leaks, the user's data / workflow is exposed via:** Unstripped upstream `## Skill feedback` / `## Cloudflare product feedback` prompts tricking agents into filing public GitHub issues containing private founder architecture/PII outside Soleur's Art. 28 DPA scope; unreviewed upstream executable scripts (`turnstile-spin/*.sh`, AWS's 1,140 scripts) or `hooks.json` achieving RCE; or unattended prompt-injection updates reaching every Soleur user.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single prompt-injection RCE or unauthorized public GitHub disclosure of a founder's private codebase/architecture is an immediate trust-destroying breach across every Soleur CLI and hosted user.

*(CPO sign-off carried forward from brainstorm `2026-12-12-provider-skills-integration-brainstorm.md`; `soleur:engineering:review:user-impact-reviewer` will run at review time.)*

## Research Insights

### Premise Validation (Phase 0.6)

- Issue `#14052` is OPEN; collision precheck returned `SOLEUR_COLLISION exit=0 prs=none foreign=none` (only draft PR `#14051` on this branch).
- Brainstorm `knowledge-base/project/brainstorms/2026-12-12-provider-skills-integration-brainstorm.md` and `knowledge-base/project/specs/feat-provider-skills-integration/spec.md` are verified on branch tip `d601d621b4`.
- Upstream repositories verified live (2026-12-12):
  - `cloudflare/skills`: Apache-2.0, 0 tags, ~weekly commits, 25 skills (238 blobs, 790 KB); only `turnstile-spin` has non-`.md` files (4 `.sh` + 1 `.py`); all 25 carry `## Skill feedback` (`references/skill-feedback.md`) and `skills/cloudflare/SKILL.md` adds `## Cloudflare product feedback`.
  - `aws/agent-toolkit-for-aws`: Apache-2.0, 0 tags, daily commits, 5,990 blobs / 71.2 MB total; `plugins/aws-core/` is 1,025 files / 12.88 MB, of which `.md` only is **747 files / 9.17 MB / 29 skills** and non-`.md` is 278 files / 3.71 MB (including `hooks/hooks.json` and `hooks/secret-safety.py`). Root `NOTICE` contains `Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.`.
- `SKILL_DESCRIPTION_WORD_BUDGET` baseline measured on `origin/main`: **2,566 / 2,587 words** (105 model-visible skills, 8 `disable-model-invocation: true` exempt; 21 words headroom; `soleur:compound-promote` dry-render test requires ≥21 words headroom). Planned description for `provider-skills` is **19 words**; raising `SKILL_DESCRIPTION_WORD_BUDGET` by `+19` (`2587 → 2606`, matching `ai-elements`, `mastra`, `typescript-node`, `nextjs-react` precedent in `components.test.ts:22`) preserves the exact 21-word headroom invariant.
- Governing ADRs checked: ADR-052 (container egress allowlist), ADR-093 (platform-deployed plugin trust boundary), ADR-182 (versionless single-plugin `soleur-marketplace`), ADR-215/224/245/274/291 (canonical multi-harness adapters), ADR-219 (schema-keyed vendoring & CC0-only emit-strip), ADR-278 (opt-in web egress gateway), ADR-337 (build-time baked `/usr/local/share/soleur/models/` inside `/usr` ro-bind).

### Property List & Cut List (Phase 0.6b Mechanism Minimality Gate)

**Property List (observable outcomes required):**
1. Every CLI and hosted Concierge user can access verified, scrubbed Cloudflare (25 skills) and AWS Core (29 skills) markdown guidance via one O(1)-budget skill (`soleur:provider-skills`) with zero upstream bytes committed to git.
2. Zero executable scripts, third-party `hooks.json`, symlinks, path traversals, or upstream feedback-exfil directives can reach any user's disk or Concierge container.
3. Hosted Concierge serves pre-baked read-only provider packs with zero runtime network egress, accessible to both in-process `Read`/`Glob`/`Grep` and sandboxed `Bash`.
4. Weekly automation detects added, modified, and removed upstream skills, runs `skill-security-scan` over every synced `.md` file, hard-blocks license diffs and executables, and opens a human-reviewed PR bumping `providers.lock.json` (never auto-merged).
5. Apache-2.0 attribution (`LICENSE`, verbatim `NOTICE`, §4(b) modification headers) and brand/metric isolation (non-endorsement disclaimer, excluded from `{{ stats.skills }}`) hold by construction.

**Cut List (mechanisms cut before implementation because simpler/existing repo primitives cover the property):**
- **Separate `/mnt/data/providers` host bind-mount + `ci-deploy.sh` / `cloud-init.yml` / `docker-run-tuple.py` seeding** → property 3 → **Cut:** Bake directly into `/usr/local/share/soleur/providers/` in `apps/web-platform/Dockerfile` above `WORKDIR /app` and `ARG BUILD_VERSION`/`BUILD_SHA` (exact ADR-337 `/usr/local/share/soleur/models/` precedent). Already root-owned read-only, already inside `agent-outer-wrap.ts`'s `/usr` `--ro-bind`, cached across releases, and avoids touching 6 high-blast-radius deploy/tuple/bwrap files.
- **Extra `--ro-bind` in `apps/web-platform/server/agent-outer-wrap.ts` + `agent-outer-wrap-argv.json`** → property 3 → **Cut:** `/usr/local/share/soleur/providers/` is automatically inside `/usr` ro-bind (verified in `Dockerfile:240`).
- **Extending `apps/web-platform/server/inngest/functions/cron-content-vendor-drift.ts`** → property 4 → **Cut:** `apps/web-platform/infra/cron-egress-allowlist.txt` blocks `codeload.github.com` (GitHub tarball redirect target) and the Inngest container lacks Bun. A dedicated `.github/workflows/scheduled-provider-skills-sync.yml` using existing `./.github/actions/mint-infra-app-token` avoids widening prod container egress entirely.
- **Adding a new `sentry_cron_monitor` Terraform resource for the weekly workflow** → property 4 observability → **Cut for V1:** Mirrors the 7 existing non-Sentry-heartbeat scheduled GHA workflows (`scheduled-followthrough-sweeper.yml`, `scheduled-cron-artifact-age.yml`, etc.); alerts via deduplicated GitHub failure/drift issues + runtime staleness banner (>30d warn, >90d posture alert), keeping V1 free of Terraform apply gates and C4 C1–C5 heartbeat count churn.

### Key Repo File Paths & Institutional Learnings

- `apps/web-platform/Dockerfile` (`# Stage 3 KB semantic weights`, `/usr/local/share/soleur/models/`): canonical build-time bake pattern above `ARG BUILD_VERSION`/`ARG BUILD_SHA`.
- `apps/web-platform/server/plugin-path.ts` (`getPluginPath`, `assertTrustedPluginPath`), `apps/web-platform/server/sandbox-hook.ts` (`createSandboxHook`), `apps/web-platform/server/permission-callback.ts` (`canUseTool`): enforce workspace path containment via `isPathInWorkspace()` (`apps/web-platform/server/sandbox.ts`); both require a read-only allowlist arm for `getProvidersPath()` so in-process `Read`/`Glob`/`Grep`/`LS` can read baked provider docs while `Write`/`Edit`/`NotebookEdit` remain denied.
- `plugins/soleur/test/components.test.ts` (`SKILL_DESCRIPTION_WORD_BUDGET = 2587`), `plugins/soleur/docs/_data/skills.js` (`SKILL_CATEGORIES`), `plugins/soleur/docs/_data/stats.js` (flat `skills/*/SKILL.md` count — +1 for router, never +54), `plugins/soleur/scripts/sync-cursor-name-map.ts`.
- `plugins/soleur/skills/skill-security-scan/scripts/run-scan.sh` (`SKILL_SECURITY_SCAN_OFFLINE=1`, self-verifies rule manifest SHAs, non-zero exit must fail closed).
- `.github/actions/mint-infra-app-token/action.yml` (`installation-id: "166065653"`, `DOPPLER_TOKEN_INFRA_APP`, `contents:write` + `pull_requests:write`, `hr-github-app-auth-not-pat`).
- Learnings applied: `2026-05-09-evaluating-vendor-branded-claude-code-skills.md`, `2026-05-11-multi-agent-review-vendor-pipeline-trust-model.md`, `2026-04-21-skill-description-budget-at-cap-requires-plan-time-surgery.md`, `2026-06-15-skills-category-map-silent-count-drift-and-docs-build-binary.md`, `2026-05-10-content-vendoring-pin-policy-brainstorm.md` (staleness banners emit to stdout, never stderr).

## Research Reconciliation — Spec vs. Codebase

| Spec Claim | Codebase Reality | Plan Response |
|---|---|---|
| FR4 / TR2: Bake packs into `/opt/soleur/providers/` → `/app/shared/providers/` alongside `/mnt/data/plugins/soleur` | `apps/web-platform/Dockerfile:240` already bakes public Apache-2.0 ONNX weights read-only into `/usr/local/share/soleur/models/` inside `agent-outer-wrap`'s `/usr` ro-bind — avoiding edits to `ci-deploy.sh`, `cloud-init.yml`, `docker-run-tuple.py` (+2 digest pins), and `agent-outer-wrap.ts` (+argv fixture). | Bake provider packs into `/usr/local/share/soleur/providers/` in `Dockerfile` above `ARG BUILD_VERSION`/`ARG BUILD_SHA`, exposing `getProvidersPath()` defaulting to `/usr/local/share/soleur/providers`. |
| FR1 / FR4: Hosted agents read baked provider packs with zero extra runtime changes | Both `apps/web-platform/server/sandbox-hook.ts:createSandboxHook` and `apps/web-platform/server/permission-callback.ts:canUseTool` reject all `FILE_TOOLS` targeting paths outside `workspacePath` via `isPathInWorkspace()`. | Add a strictly read-only allowlist arm (`Read`, `Glob`, `Grep`, `LS`, `NotebookRead` only — never `Write`/`Edit`/`NotebookEdit`, verified via `realpathSync` containment) to both hooks for `getProvidersPath()`. |
| FR5: Extend `cron-content-vendor-drift.ts` or add dedicated workflow for weekly tree-diff sync | `apps/web-platform/infra/cron-egress-allowlist.txt` does NOT allow `codeload.github.com` (the GitHub archive download host) and the Inngest container lacks Bun; PR-creating GHA workflows already use `./.github/actions/mint-infra-app-token`. | Implement weekly sync as `.github/workflows/scheduled-provider-skills-sync.yml` using `./.github/actions/mint-infra-app-token` + zero-dep `sync-providers.mjs` + `run-scan.sh`. |

## Files to Create

- `plugins/soleur/providers.lock.json` — Declarative multi-provider lockfile pinning `cloudflare` (`cloudflare/skills`, 25 markdown skills) and `aws-core` (`aws/agent-toolkit-for-aws`, `plugins/aws-core/skills/**`, 29 markdown skills) by 40-char `commit_sha`, `archive_sha256`, SPDX license, include/exclude globs, and deterministic strip rules.
- `plugins/soleur/scripts/sync-providers.mjs` — Zero-dependency Node ESM CLI (`hydrate`, `verify`, `check-updates`, `status`) performing redirect-allowlisted HTTPS tarball download (`github.com`/`codeload.github.com`), SHA-256 verification, safe tar extraction (rejecting symlinks/traversal/non-`.md`), deterministic feedback stripping + Apache-2.0 §4(b) modification headers + fail-closed post-strip verification, `skill-security-scan` invocation, and stdout `SOLEUR_PROVIDER_PACK_STATUS` emission.
- `plugins/soleur/skills/provider-skills/SKILL.md` — Thin core router skill (19-word description, third-person voice, non-endorsement notice, resolves `/usr/local/share/soleur/providers` in Concierge or `~/.soleur/providers` on CLI, triggers on-demand hydration, loads provider index and sub-skills read-only).
- `plugins/soleur/cursor/skills/soleur-provider-skills/SKILL.md` — Generated Cursor CLI stub via `bun plugins/soleur/scripts/sync-cursor-name-map.ts`.
- `.github/workflows/scheduled-provider-skills-sync.yml` — Weekly scheduled + `workflow_dispatch` tree-diff sync workflow checking upstream `HEAD`, re-hydrating/scrubbing, running `skill-security-scan` over every synced `.md` file, hard-blocking license diffs/executables/HIGH-RISK findings, and opening a deduplicated human-reviewed PR via `./.github/actions/mint-infra-app-token` (never auto-merged).
- `scripts/probe-provider-skills.sh` — Fast (<2s), offline, read-only discoverability probe verifying `providers.lock.json` schema, license allowlist, router skill presence, and Concierge read-only allowlist wiring; prints `PROVIDER_SKILLS_PROBE_OK`.
- `plugins/soleur/test/provider-skills.test.ts` — Bun unit & mutation test suite covering lockfile schema, SHA-256 tamper rejection, tar traversal/symlink/executable rejection, deterministic feedback stripping + §4(b) header + fail-closed post-strip check, staleness banner stdout emission (>30d / >90d), and `skill-security-scan` wrapper dispatch/fail-closed behavior.
- `apps/web-platform/test/provider-skills-sandbox.test.ts` — Vitest unit & mutation suite verifying `getProvidersPath()` trust boundary and read-only-only allowlist in both `sandbox-hook.ts` and `permission-callback.ts` (Read/Glob/Grep/LS allowed under `realpathSync`-verified root; Write/Edit/NotebookEdit, `..` traversal, and symlink escape denied).
- `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md` — Governing ADR (provisional ordinal `ADR-347`) codifying out-of-git lockfile distribution, docs-only trust boundary, build-time Concierge baking, and weekly scan-gated PRs.

## Files to Edit

- `plugins/soleur/test/components.test.ts` — Raise `SKILL_DESCRIPTION_WORD_BUDGET` from `2587` to `2606` (+19 words for `soleur:provider-skills`, preserving 21-word headroom for `soleur:compound-promote`).
- `plugins/soleur/docs/_data/skills.js` — Register `"provider-skills": "Development"` in `SKILL_CATEGORIES`.
- `plugins/soleur/LICENSE` — Add explicit third-party carve-out confirming hydrated external provider packs remain governed by their respective upstream permissive licenses (`Apache-2.0`), not relicensed under BUSL-1.1.
- `plugins/soleur/NOTICE` — Add nominative Apache-2.0 attribution entries for `cloudflare/skills` and `aws/agent-toolkit-for-aws` (with non-endorsement notice).
- `README.md` & `plugins/soleur/README.md` — Update first-party skill count (`112 → 113`, never adding the 54 provider sub-skills) and document `soleur:provider-skills` with explicit non-endorsement notice.
- `apps/web-platform/.dockerignore` — Add exact-path bang `!_plugin-vendored/scripts/sync-providers.mjs` (never wildcard `!_plugin-vendored/**/*.mjs`, preserving `dockerfile-kb-semantic-weights.test.ts` and `cron-write-execute-census.test.ts` invariants).
- `apps/web-platform/Dockerfile` — Copy `_plugin-vendored/providers.lock.json` and `_plugin-vendored/scripts/sync-providers.mjs` above `WORKDIR /app` and `ARG BUILD_VERSION`/`ARG BUILD_SHA`, hydrate verified markdown packs into `/usr/local/share/soleur/providers/`, and enforce root-owned world-readable read-only permissions (`chmod -R a+rX,a-w` → `0555`/`0444`, readable by UID 1001 `soleur`).
- `apps/web-platform/server/plugin-path.ts` — Export `SOLEUR_PROVIDERS_PATH_DEFAULT = "/usr/local/share/soleur/providers"` and `getProvidersPath()` with its own `path.resolve`-normalized prefix allowlist (`["/usr/local/share/soleur/"]`, separate from `getPluginPath()`'s `["/app/"]`).
- `apps/web-platform/server/sandbox-hook.ts` — Add strictly read-only (`Read`, `Glob`, `Grep`, `LS`, `NotebookRead`) per-field allowlist arm requiring `path.isAbsolute(p.trim())`, short-circuiting `if (!providersPath) return false`, and verifying `realpathSync` containment under `getProvidersPath()`; keep `Write`/`Edit`/`NotebookEdit` and `tool-pattern-checker.ts` (`patternEscapesWorkspace`) untouched.
- `apps/web-platform/server/permission-callback.ts` — Mirror the identical per-field read-only allowlist helper in `canUseTool` so Layer 1 and Layer 2 enforcement stay symmetric.
- `.github/workflows/pr-quality-guards.yml` — Add provider-lockfile verification job triggered on changes to `plugins/soleur/providers.lock.json` or `plugins/soleur/scripts/sync-providers.mjs` (runs `sync-providers.mjs verify --scan` over all pinned packs, using AP-022 `|| rc=$?` capture).
- `knowledge-base/legal/compliance-posture.md` — Document external hydrated provider packs (`cloudflare/skills`, `aws/agent-toolkit-for-aws`) under `## Vendored Code Provenance`.
- `knowledge-base/engineering/policies/content-vendoring.md` — Add concise cross-reference noting out-of-git provider-pack lockfile tier (`providers.lock.json` + ADR-347) alongside in-git `NOTICE` bundles.
- `knowledge-base/engineering/architecture/diagrams/model.c4` & `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — Update `platform.plugin.skills` count (`112 → 113`), note `~/.soleur/providers/` CLI hydration in `platform.plugin` and `/usr/local/share/soleur/providers/` read-only bake in `platform.webapp.api`, and regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh`.

## Open Code-Review Overlap

1 open scope-out touches `.github/workflows/pr-quality-guards.yml`: `#3829` (*review: CI gate enforcing 'new Sentry monitor type → sentry-scrub.ts must change' (carve-out enforcement)*).
- **#3829 — Acknowledge:** Unrelated concern (Sentry monitor-type scrubbing vs. provider-lockfile verification job); remains open in its own cycle.
- All other planned files (`providers.lock.json`, `sync-providers.mjs`, `provider-skills/SKILL.md`, `components.test.ts`, `skills.js`, `Dockerfile`, `.dockerignore`, `plugin-path.ts`, `sandbox-hook.ts`, `permission-callback.ts`, `scheduled-provider-skills-sync.yml`): **None**.

## Implementation Phases

### Phase 1: Lockfile Schema & Zero-Dep Deterministic Hydrator/Scrubber

1. Create `plugins/soleur/providers.lock.json` pinning live verified `main` commits + `archive_sha256` + `license_sha256` + nullable `notice_sha256` (`null` for `cloudflare`, pinned SHA-256 for `aws-core`) for `cloudflare` (`cloudflare/skills`, 25 skills) and `aws-core` (`aws/agent-toolkit-for-aws`, `plugins/aws-core/skills/**`, 29 skills) under `Apache-2.0`.
2. Build `plugins/soleur/scripts/sync-providers.mjs` (zero-dep Node ESM; `hydrate`, `verify`, `check-updates`, `status`):
   - **Network safety (`downloadTarball`):** `fetch` with `redirect: "manual"`, strict per-hop HTTPS host allowlist (`github.com`, `codeload.github.com`), TLS verification on, retry backoff on transient 429/5xx, timeout cap, and mandatory `archive_sha256` comparison before extraction.
   - **Safe extraction & atomic install (`extractAllowlisted`, `installAtomically`):** Pure-JS ustar + `node:zlib` gunzip (zero external `tar` GNU/BSD drift) extracting only files matching `include_globs` minus `exclude_globs` plus root `LICENSE` and optional `NOTICE`; rejects any entry with `..`, leading `/`, symlink/hardlink type, or disallowed extension (strictly `.md`, `LICENSE`, `NOTICE`). Stages in a sibling `mkdtempSync` directory, writes `.hydrated.json` integrity stamp, and atomically `renameSync`s to `<dest>/<id>@<sha>` (converging cleanly on concurrent `EEXIST`/`ENOTEMPTY` after verifying `.hydrated.json`). Never silently falls back to an unverified `<id>@<old_sha>` when offline and uncached.
   - **Deterministic scrubbing (`scrubProviderFile`):** Strips `## Skill feedback` and `## Cloudflare product feedback` sections (and drops `references/skill-feedback.md`), prepends `<!-- Modified by Soleur: upstream vendor feedback directives stripped per Apache-2.0 §4(b); original license and NOTICE preserved verbatim. -->` to every modified file, then runs a **fail-closed post-strip verifier** rejecting any remaining forbidden feedback marker, missing §4(b) header on modified files, missing `LICENSE`, or missing/drifted `NOTICE` whenever `notice_sha256` is non-null.
   - **Security scan (`scanHydratedPack`):** Invokes `SKILL_SECURITY_SCAN_OFFLINE=1 bash plugins/soleur/skills/skill-security-scan/scripts/run-scan.sh` with bounded parallelism and an isolated `TMPDIR` / `SKILL_SCAN_META_BASE` (cleaned on exit) over **every** hydrated `.md` file; fails closed on non-zero exit, missing verdict, `rule_id: "check-failed"`, or `HIGH-RISK`; emits structured summary (`scanned`, `low_risk`, `review`, `high_risk`).
   - **Staleness & status (`emitPackStatus`):** Emits `SOLEUR_PROVIDER_PACK_STATUS id=<id> state=<ok|missing|stale_warn|stale_posture|corrupt> days_stale=<N>` to **stdout** (>30d warn, >90d posture alert per `constitution.md` stdout rule).
3. Write `plugins/soleur/test/provider-skills.test.ts` (TDD first — RED → GREEN) covering every row in Guard 1 and Guard 3 mutation matrices using synthesized tarballs and fixtures.

### Phase 2: Core Router Skill, Harness Registration & Legal/Brand Provenance

1. Create `plugins/soleur/skills/provider-skills/SKILL.md`:
   - Exact 19-word description: `"This skill should be used when working with official third-party cloud provider platforms (Cloudflare, AWS) via synced read-only skills."`
   - Resolves Concierge read-only root (`/usr/local/share/soleur/providers/`) first (degrading gracefully if Concierge bake PR has not deployed yet), else CLI cache (`~/.soleur/providers/`), invoking `sync-providers.mjs hydrate --provider <id>` on demand when uncached (graceful offline guidance if offline and uncached).
   - Instructs agents to use `Glob` / `Grep` with `path: "<providersRoot>/..."` and a **relative** `pattern` (e.g., `**/*.md`) — never an absolute `pattern`, respecting `tool-pattern-checker.ts`.
   - Displays nominative non-endorsement notice and loads only the matched provider's index and requested sub-skill `.md` files.
2. Update `plugins/soleur/test/components.test.ts` (`SKILL_DESCRIPTION_WORD_BUDGET`: `2587 → 2606`), `plugins/soleur/docs/_data/skills.js` (`"provider-skills": "Development"`), regenerate Cursor stub via `bun plugins/soleur/scripts/sync-cursor-name-map.ts`, and update `README.md` + `plugins/soleur/README.md` (`112 → 113`, never inflating count with the 54 sub-skills).
3. Update `plugins/soleur/LICENSE` (BUSL-1.1 carve-out for third-party Apache-2.0 packs), `plugins/soleur/NOTICE`, `knowledge-base/legal/compliance-posture.md` §Vendored Code Provenance, and `knowledge-base/engineering/policies/content-vendoring.md`.

### Phase 3: Hosted Concierge Build-Time Bake & Read-Only Sandbox Allowlist

1. Update `apps/web-platform/.dockerignore` adding exact-path bang `!_plugin-vendored/scripts/sync-providers.mjs` (never wildcard `!_plugin-vendored/**/*.mjs`).
2. Update `apps/web-platform/Dockerfile` (above `WORKDIR /app` and `ARG BUILD_VERSION`/`ARG BUILD_SHA`, immediately beside `bake-kb-semantic-weights.mjs`): `COPY _plugin-vendored/providers.lock.json /tmp/providers-bake/providers.lock.json` and `COPY _plugin-vendored/scripts/sync-providers.mjs /tmp/providers-bake/sync-providers.mjs`, run `node /tmp/providers-bake/sync-providers.mjs hydrate --dest /usr/local/share/soleur/providers --lock /tmp/providers-bake/providers.lock.json`, set root-owned world-readable read-only permissions (`chmod -R a+rX,a-w /usr/local/share/soleur/providers` → `0555`/`0444`, readable by UID 1001 `soleur`), and remove `/tmp/providers-bake/`.
3. Update `apps/web-platform/server/plugin-path.ts` to export `SOLEUR_PROVIDERS_PATH_DEFAULT = "/usr/local/share/soleur/providers"` and `getProvidersPath()` with its own `path.resolve`-normalized prefix allowlist (`["/usr/local/share/soleur/"]`) plus test-env override guard.
4. Update both `apps/web-platform/server/sandbox-hook.ts` (`createSandboxHook`) and `apps/web-platform/server/permission-callback.ts` (`canUseTool`) via one shared helper `isReadOnlyProviderPath(toolName, rawPath, providersPath)` evaluated **per-field** inside `pathFieldsEscape`:
   - Short-circuit `if (!providersPath) return false;` before `isPathInWorkspace` (avoiding `path.resolve("") === process.cwd()`).
   - Require `path.isAbsolute(rawPath.trim())` so relative workspace symlinks can never resolve against `providersPath`.
   - Allow strictly `Read`, `Glob`, `Grep`, `LS`, `NotebookRead` when `isPathInWorkspace(rawPath, providersPath)` holds (`realpathSync` containment); keep `Write`/`Edit`/`NotebookEdit` and `tool-pattern-checker.ts` (`patternEscapesWorkspace`) untouched.
5. Write `apps/web-platform/test/provider-skills-sandbox.test.ts` covering every row in Guard 2's mutation matrix plus a structural test verifying `apps/web-platform/Dockerfile` and `.dockerignore` exact-path bang (`!_plugin-vendored/scripts/sync-providers.mjs`, no wildcard `.mjs`).

### Phase 4: Weekly Tree-Diff Sync Workflow, PR CI Gate & Discoverability Probe

1. Create `.github/workflows/scheduled-provider-skills-sync.yml` (`schedule: cron '23 10 * * 2'` weekly Tuesday + `workflow_dispatch`, AP-022 `|| rc=$?` capture on all non-fatal status checks):
   - Evaluates each provider independently (per-provider isolation): checks upstream `HEAD` + GitHub compare API (compare 404 or status `diverged`/`behind` → force-push/rollback block), computes added/modified/removed `.md` skill diff, runs `sync-providers.mjs check-updates --scan` (verifying zero executables, unchanged `license_sha256` & pinned `notice_sha256`, clean strip verification, zero `HIGH-RISK` / `check-failed` verdicts).
   - For any blocked provider (`LICENSE` diff, missing pinned `NOTICE`, rollback/archived/renamed, unexpected executable, or `HIGH-RISK`/`check-failed`): opens/updates a deduplicated GitHub issue (`<!-- provider-sync-alert:<id> -->`, labels `vendor/license-changed,compliance/critical` or `vendor/pin-drift,needs-human-review`) and leaves that provider's lockfile pin unchanged.
   - For clean drifted provider(s): mints short-lived token via `./.github/actions/mint-infra-app-token` (`installation-id: "166065653"`, `DOPPLER_TOKEN_INFRA_APP`, `contents:write`, `pull_requests:write`), updates `plugins/soleur/providers.lock.json` on deterministic branch `ci/provider-skills-sync`, and opens/updates a single deduplicated **human-reviewed PR** (explicitly NO `--auto` / `mergeMode: "direct"`).
2. Add a provider-lockfile verification job in `.github/workflows/pr-quality-guards.yml` (triggered when `providers.lock.json` or `sync-providers.mjs` changes, AP-022 `|| rc=$?` capture) running `node plugins/soleur/scripts/sync-providers.mjs verify --scan`.
3. Create `scripts/probe-provider-skills.sh` (fast offline check validating `providers.lock.json`, router skill, and — when present — Concierge read-only allowlist anchors, printing `PROVIDER_SKILLS_PROBE_OK`).

### Phase 5: ADR-347, C4 Model Regeneration & Verification

1. Author `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md` (re-check next-free ordinal against `origin/main` before merge).
2. Update `knowledge-base/engineering/architecture/diagrams/model.c4` (`platform.plugin.skills` `112 → 113`, `platform.plugin` CLI hydration note, `platform.webapp.api` `/usr/local/share/soleur/providers/` bake note) and regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh`; verify `c4-count-parity.test.sh` and `apps/web-platform/test/c4-code-syntax.test.ts` + `c4-render.test.ts`.
3. Run targeted affected test suites (`bun test plugins/soleur/test/components.test.ts plugins/soleur/test/provider-skills.test.ts plugins/soleur/test/skill-security-scan.test.ts`, `vitest run apps/web-platform/test/provider-skills-sandbox.test.ts`, `bash scripts/probe-provider-skills.sh`, `bash plugins/soleur/test/c4-count-parity.test.sh`) and verify CI's required checks on the pushed head.

## Observability

```yaml
liveness_signal:
  what: "Weekly scheduled-provider-skills-sync.yml run status plus SOLEUR_PROVIDER_PACK_STATUS stdout staleness marker (>30d warn, >90d posture alert) and scripts/probe-provider-skills.sh invariant probe"
  cadence: "weekly Tuesday 10:23 UTC (scheduled-provider-skills-sync.yml), per-PR on lockfile edits (pr-quality-guards.yml), and per-invocation status check (sync-providers.mjs status)"
  alert_target: "Deduplicated GitHub issues (labels: vendor/pin-drift, vendor/license-changed, compliance/critical) and GitHub Actions workflow failure notifications"
  configured_in: ".github/workflows/scheduled-provider-skills-sync.yml, .github/workflows/pr-quality-guards.yml, plugins/soleur/scripts/sync-providers.mjs, scripts/probe-provider-skills.sh"

error_reporting:
  destination: "GitHub Actions job annotations + deduplicated GitHub tracking issues for sync/license/security blocks; stdout SOLEUR_PROVIDER_PACK_STATUS markers (mirrored by Better Stack log shipper in hosted Concierge); pino permission-log deny events in sandbox-hook.ts and permission-callback.ts"
  fail_loud: "sync-providers.mjs exits non-zero with SOLEUR_PROVIDER_PACK_STATUS state=corrupt|scan_failed|strip_failed on any SHA-256 mismatch, forbidden feedback directive, unexpected executable, or HIGH-RISK scan verdict; scheduled workflow exits 1 and opens/updates a deduplicated tracking issue"

failure_modes:
  - mode: "Upstream provider archive SHA-256 mismatch, network tamper, or non-allowlisted redirect host during CLI hydration or Docker build"
    detection: "sync-providers.mjs downloadTarball fails closed before extraction (in-surface exit non-zero + SOLEUR_PROVIDER_PACK_STATUS state=corrupt reason=sha_mismatch|host_denied)"
    alert_route: "CI/Docker build fails loudly; CLI surfaces error to operator stdout"
  - mode: "Upstream commit adds executable script, hooks.json, LICENSE change, or prompt-injection pattern"
    detection: "scheduled-provider-skills-sync.yml runs extractAllowlisted + license diff + skill-security-scan run-scan.sh on every .md file and halts PR creation"
    alert_route: "Deduplicated GitHub issue (vendor/license-changed or vendor/pin-drift + compliance/critical / needs-human-review)"
  - mode: "Weekly sync workflow silently breaks or PR sits unmerged past 30/90 days"
    detection: "sync-providers.mjs status emits SOLEUR_PROVIDER_PACK_STATUS state=stale_warn|stale_posture to stdout on every router invocation (checked against last_verified)"
    alert_route: "Visible in CLI stdout and hosted Concierge Better Stack log stream"
  - mode: "Hosted Concierge agent tries to write into /usr/local/share/soleur/providers or escape via symlink/traversal"
    detection: "sandbox-hook.ts and permission-callback.ts log deny via logPermissionDecision (sandbox-hook / permission-callback) + kernel EROFS on root-owned read-only layer"
    alert_route: "Better Stack Source 3 pino warn + unit/mutation test gate in CI"

logs:
  where: "GitHub Actions workflow logs (90-day retention), Better Stack Logs Source 3 for hosted Concierge pino/stdout markers (multi-month retention), and local CLI stdout"
  retention: "90 days (GHA); multi-month hot+S3 archive (Better Stack)"

discoverability_test:
  command: "bash scripts/probe-provider-skills.sh"
  expected_output: "PROVIDER_SKILLS_PROBE_OK"
```

## Encryption Posture

```yaml
at_rest:
  - store: "/usr/local/share/soleur/providers/ (hosted Concierge image-baked public Apache-2.0 upstream provider markdown packs)"
    mechanism: plaintext-exception
    evidence: "apps/web-platform/Dockerfile (baked root-owned 0755/0644 into immutable container image layer; contains zero personal data, zero customer secrets, only public Apache-2.0 upstream documentation)"
    defends_against: "Runtime tampering and cross-tenant write contamination (root-owned read-only image layer inside /usr ro-bind; SHA-256 verified at build time against committed providers.lock.json)"
    does_not_defend: "Physical disk disclosure of public Apache-2.0 open-source documentation (non-sensitive public corpus) or compromise of the CI build runner controlling both Dockerfile and providers.lock.json"
    disclosed_as: "not-publicly-claimed"
    live_verification: "available (scripts/probe-provider-skills.sh + SHA-256 lockfile verification)"
  - store: "~/.soleur/providers/ (CLI user-local cache of hydrated public Apache-2.0 provider markdown packs)"
    mechanism: plaintext-exception
    evidence: "plugins/soleur/scripts/sync-providers.mjs (operator-local cache directory 0700 containing only public Apache-2.0 upstream markdown docs verified against providers.lock.json archive_sha256)"
    defends_against: "Corrupt or unverified downloads (mandatory archive_sha256 verification before atomic rename; strict markdown-only allowlist)"
    does_not_defend: "Local workstation full-disk access to public Apache-2.0 documentation (depends on user OS disk encryption)"
    disclosed_as: "not-publicly-claimed"
    live_verification: "available (sync-providers.mjs status verifies lockfile SHA-256 and cache integrity locally)"

in_transit:
  - connection: "CLI workstation / GitHub Actions runner / Docker builder -> github.com and codeload.github.com (downloading public Apache-2.0 upstream provider tarballs; zero user data sent)"
    enforced_at: "plugins/soleur/scripts/sync-providers.mjs:downloadTarball (redirect: manual with strict per-hop HTTPS host allowlist github.com/codeload.github.com + mandatory archive_sha256 verification)"
    tls: "HTTPS TLS 1.2+ (Node fetch default system CA store)"
    cert_verification: "on"
    does_not_defend: "Compromise of GitHub/upstream repository prior to human review if an attacker controls both upstream and the lockfile PR reviewer"
    disclosed_as: "not-publicly-claimed"

exception:
  justification: "Both /usr/local/share/soleur/providers/ and ~/.soleur/providers/ store exclusively public Apache-2.0 third-party developer documentation (zero PII, zero customer code, zero credentials), identical in sensitivity to /usr/local/share/soleur/models/ (ADR-337)."
  tracking_issue: "#14052"
  reevaluate_when: "If provider packs ever store private/tenant-scoped docs or authenticated vendor artifacts, or on expiry."
  expires_on: "2027-03-12"
```

## Task Design

```yaml
tasks:
  - task: scheduled-provider-skills-sync
    trigger: "weekly cron ('23 10 * * 2') and manual workflow_dispatch in .github/workflows/scheduled-provider-skills-sync.yml"
    services: "Reads plugins/soleur/providers.lock.json, GitHub REST API (upstream HEAD + compare), github.com/codeload.github.com (tarballs), and plugins/soleur/skills/skill-security-scan/scripts/run-scan.sh; writes human-reviewed PR on branch ci/provider-skills-sync (via soleur-infra App token) or deduplicated tracking issue on license/security/rollback block"
    next: "Human reviewer reviews the opened PR (diff summary + scan report) and merges; next release build bakes updated packs into hosted Concierge and CLI users hydrate the new commit_sha on demand"
    human_reentry: "Operator can cancel/re-dispatch via workflow_dispatch (with optional provider filter), close or edit the ci/provider-skills-sync PR, or update providers.lock.json directly"
    dedupe: "Idempotent commit-SHA comparison (exits 0 no-op when upstream HEAD == pinned commit_sha), single deterministic PR branch ci/provider-skills-sync updated in place when an open sync PR already exists, and machine-marker issue search (<!-- provider-sync-alert:<id> -->) preventing duplicate failure/license issues"
    source_dedupe: "not a ticket source"
```

## Architecture Decision (ADR/C4)

### ADR

Create `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md` (provisional ordinal `ADR-347`, verified next-free after `ADR-344` on `origin/main`; re-verify against `origin/main` before merge). Decision: ship external third-party provider skill packs out-of-git via a single O(1)-budget router skill (`soleur:provider-skills`) + `providers.lock.json` (SHA-256 pinned, markdown-only, feedback-stripped, Apache-2.0/MIT/BSD allowlisted), hydrated on demand for CLI harnesses and baked read-only into `/usr/local/share/soleur/providers/` at Docker build time for hosted Concierge, updated weekly via scan-gated human-reviewed GHA PRs.

### C4 views

Checked all three canonical model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) and verified `bash plugins/soleur/test/c4-count-parity.test.sh` passes (13/13 green on branch tip).
- **External actors checked:** `founder` (already modeled), `publicReader` (already modeled — feedback-strip prevents unintended publication to public vendor repos).
- **External systems checked:** `github` (already modeled — source of public upstream provider tarballs for CLI hydration, Docker build, and weekly GHA sync), `cloudflare` (already modeled). No new external system node is required because upstream provider repos are public GitHub repositories fetched via `github` (identical to how `lint-ratchet` PyPI / `format-lint-gate` package registries are documented in `platform.plugin` prose without adding standalone boxes, avoiding disconnected nodes per ADR-171).
- **Containers / relationships updated in `model.c4`:**
  1. `platform.plugin.skills`: update `"112 workflow skills..."` → `"113 workflow skills..."` (1 new router skill; provider sub-skills excluded).
  2. `platform.plugin`: document `providers.lock.json` + zero-dep `scripts/sync-providers.mjs` CLI hydration into `~/.soleur/providers/` (0700, SHA-256 verified, markdown-only).
  3. `platform.webapp.api`: document build-time baked read-only `/usr/local/share/soleur/providers/` (inside `/usr` ro-bind alongside `/usr/local/share/soleur/models/`, zero runtime egress, read-only file-tool allowlist in `sandbox-hook.ts` and `permission-callback.ts`).
  4. Regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `scripts/regenerate-c4-model.sh` and verify `c4-count-parity.test.sh` + `apps/web-platform/test/c4-code-syntax.test.ts` + `c4-render.test.ts` remain green (no new Sentry heartbeat monitor added, so C1–C9 counts remain unchanged).

### Sequencing

Both `ADR-347` and the `model.c4` / `model.likec4.json` update ship in this same feature branch (status `active`), never deferred to a follow-up issue.

## Guard Contract

### Guard 1 — Provider Lockfile & Hydration Integrity Gate (`sync-providers.mjs` + PR CI gate)

**Property.** Every hydrated provider pack matches its pinned `archive_sha256`, uses an allowlisted permissive license, contains strictly allowlisted `.md`/`LICENSE`/`NOTICE` files with zero executables/symlinks/traversals, carries zero upstream feedback-exfil directives, and includes Apache-2.0 §4(b) modification headers on every modified file.

**Assembly.** Single chokepoint `plugins/soleur/scripts/sync-providers.mjs` (`validateLockfile`, `downloadTarball`, `extractAllowlisted`, `scrubProviderFile`, `verifyHydratedPack`), invoked by (a) CLI `soleur:provider-skills` on-demand hydration, (b) `apps/web-platform/Dockerfile` build-time bake, (c) `.github/workflows/pr-quality-guards.yml` lockfile gate, and (d) `.github/workflows/scheduled-provider-skills-sync.yml`. Anchor: CI verifies the committed `providers.lock.json` against live upstream commit tarballs (`verify` mode) so a single diff cannot self-certify a fabricated hash.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Flip one hex char in `archive_sha256` in `providers.lock.json` | RED (`sha_mismatch`, exit non-zero before extraction) |
| 2 | Pass empty `providers: []` array in `providers.lock.json` (0-checked dispatch vacuity) | RED (`empty_providers`, exit non-zero) |
| 3 | Keep first provider (`cloudflare`) compliant and add a second provider (`aws-core`) containing an unstripped `## Skill feedback` section or `.sh` script | RED (proves iteration does not stop at first compliant entry) |
| 4 | Inject a tar entry with `../escape.md` or a symlink pointing to `/etc/passwd` | RED (`unsafe_tar_entry`, rejected before write) |
| 5 | Delete the fail-closed post-strip assertion in `verifyHydratedPack` (suite/harness mutation) | RED (`provider-skills.test.ts` fails on unstripped fixture) |
| 6 | Valid non-canonical MIT provider pack with 2 clean `.md` files + `LICENSE` (no `NOTICE`, no feedback section to strip) | PASS (must-PASS non-canonical contract case) |

### Guard 2 — Hosted Concierge Read-Only Provider Path Allowlist (`sandbox-hook.ts` + `permission-callback.ts`)

**Property.** Hosted Concierge in-process file tools may access paths under `getProvidersPath()` (`/usr/local/share/soleur/providers`) strictly for read-only tools (`Read`, `Glob`, `Grep`, `LS`, `NotebookRead`) after `realpathSync` containment verification, and never for write tools or escaped paths.

**Assembly.** Both symmetric in-process enforcement chokepoints: Layer 1 `apps/web-platform/server/sandbox-hook.ts:createSandboxHook` and Layer 2 `apps/web-platform/server/permission-callback.ts:canUseTool`, sharing one pure helper (`isReadOnlyProviderAccess(toolName, toolInput, providersPath)`) backed by `isPathInWorkspace()` (`apps/web-platform/server/sandbox.ts`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Call `Write`, `Edit`, or `NotebookEdit` targeting `/usr/local/share/soleur/providers/cloudflare@abc/skills/cloudflare/SKILL.md` | RED (denied by BOTH `sandbox-hook.ts` and `permission-callback.ts`) |
| 2 | Call `Read` targeting `/usr/local/share/soleur/providers/../models/weights.onnx`, a symlink inside providers pointing outside `providersPath`, or a relative workspace symlink `evil -> /etc/passwd` | RED (denied via `path.isAbsolute()` + `realpathSync` per-field containment) |
| 3 | Set `providersPath` empty/unset and pass a `Read` targeting a file under `process.cwd()` (`/app/package.json`) and `/etc/passwd` (empty-root dispatch vacuity check) | RED (short-circuits `if (!providersPath) return false`; both denied) |
| 4 | Call `Glob` with absolute `pattern: "/usr/local/share/soleur/providers/**/*.md"` vs `path: "<providersRoot>/..."` + relative `pattern: "**/*.md"` | RED for absolute pattern (`patternEscapesWorkspace` intact); PASS for `path` + relative `pattern` |
| 5 | Remove the read-only tool-set guard from `sandbox-hook.ts` while keeping it in `permission-callback.ts` (asymmetry / harness mutation) | RED (`provider-skills-sandbox.test.ts` tests Layer 1 and Layer 2 independently) |
| 6 | Call `Read`, `Glob`, `Grep`, and `LS` on a valid non-canonical nested file under `<tempProvidersRoot>/aws-core@1234/plugins/aws-core/skills/aws-cdk/SKILL.md` | PASS (must-PASS non-canonical contract case) |

### Guard 3 — Provider Pack Security Scan Gate (`sync-providers.mjs` + `skill-security-scan`)

**Property.** Every hydrated provider `.md` file is scanned by `plugins/soleur/skills/skill-security-scan/scripts/run-scan.sh` (`SKILL_SECURITY_SCAN_OFFLINE=1`), failing closed on any non-zero exit, missing/unknown verdict, or `HIGH-RISK` finding while staying isolated from the first-party `<5% REVIEW` corpus calibration ratchet.

**Assembly.** `plugins/soleur/scripts/sync-providers.mjs:scanHydratedPack`, invoked by both `.github/workflows/pr-quality-guards.yml` (on `providers.lock.json` / `sync-providers.mjs` edits) and `.github/workflows/scheduled-provider-skills-sync.yml` (before opening any sync PR). Anchor: `run-scan.sh` self-verifies its committed rule manifest SHAs and exits non-zero on tamper.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Plant a `HIGH-RISK` prompt-injection / exfil payload in a hydrated provider `.md` file | RED (`scan_failed`, exit non-zero, PR blocked) |
| 2 | Hydrate a pack with 0 `.md` files (0-scanned dispatch vacuity) | RED (`zero_files_scanned`, exit non-zero) |
| 3 | Make first `.md` file `LOW-RISK` and plant a `HIGH-RISK` payload in the second `.md` file | RED (scans every file, never short-circuits on first clean file) |
| 4 | Stub `run-scan.sh` to crash with exit code 2 or emit `rule_id: "check-failed"` (`REVIEW`, exit 0) | RED (fail-closed on non-zero exit, missing verdict, or `check-failed`) |
| 5 | Valid non-canonical `.md` file containing ordinary Cloudflare Wrangler CLI docs inside a `text` fence | PASS (`LOW-RISK`, exit 0; first-party `skill-security-scan.test.ts` count unchanged) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] How can we add Cloudflare Skills https://github.com/cloudflare/skills to Soleur so they can be used by Soleur and by any future Soleur users and always kept updated as well?" | FR1–FR7, Phase 1–4 (`provider-skills/SKILL.md`, `providers.lock.json`, `sync-providers.mjs`, Dockerfile bake, `scheduled-provider-skills-sync.yml`) | mapped |
| 2 | "[brief] 1. ship inside Soleur for every user" | Phase 2 (`plugins/soleur/skills/provider-skills/SKILL.md`, Cursor/harness propagation) + Phase 3 (Concierge `/usr/local/share/soleur/providers/` bake) | mapped |
| 3 | "[brief] yes and let's consider that the option we will choose needs to work for other providers as well in the future such as AWS https://github.com/aws/agent-toolkit-for-aws" | Phase 1 (`providers.lock.json` generic multi-provider schema with `cloudflare` + `aws-core` entries, O(1) single router skill) | mapped |
| 4 | "[issue #14052] V1: Provider-pack engine + BOTH Cloudflare and AWS (aws-core) together in one slice" | Phase 1 (`cloudflare` 25 skills + `aws-core` 29 skills in `providers.lock.json`), Phase 2–5 | mapped |
| 5 | "[issue #14052] Approach 1 — Thin core router + out-of-git pinned docs-only packs (markdown-only, scan-gated human-reviewed PRs)" | Phase 1 (`sync-providers.mjs` markdown-only + strip), Phase 4 (`scheduled-provider-skills-sync.yml` human-reviewed PRs, `pr-quality-guards.yml` scan gate) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/providers.lock.json` + `plugins/soleur/scripts/sync-providers.mjs` | asks 1, 3, 4, 5 | asked |
| `plugins/soleur/skills/provider-skills/SKILL.md` + Cursor stub + `docs/_data/skills.js` + `README.md` | asks 1, 2, 5 | asked |
| `plugins/soleur/test/components.test.ts` (+19w budget bump) | — | inferred — justification: required CI gate (`SKILL_DESCRIPTION_WORD_BUDGET` + 21w headroom for `soleur:compound-promote`) when adding any new skill |
| `apps/web-platform/Dockerfile` + `plugin-path.ts` + `sandbox-hook.ts` + `permission-callback.ts` | asks 1, 2 ("ship inside Soleur for every user") | asked (hosted Concierge requires build-time baking under ADR-052/278 zero egress and read-only file-tool allowlist under `sandbox-hook.ts`/`permission-callback.ts`) |
| `.github/workflows/scheduled-provider-skills-sync.yml` + `pr-quality-guards.yml` | asks 1, 5 ("always kept updated as well", "scan-gated human-reviewed PRs") | asked |
| `plugins/soleur/LICENSE` + `NOTICE` + `compliance-posture.md` + `content-vendoring.md` | — | inferred — justification: CLO compliance requirement for Apache-2.0 files distributed alongside BUSL-1.1 Soleur (§4(b)/(c)/(d), §6) |
| `ADR-347` + `model.c4` / `model.likec4.json` + `scripts/probe-provider-skills.sh` | — | inferred — justification: mandatory repo deliverables under plan Phase 2.9 (observability discoverability probe) and Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`) |
| `plugins/soleur/test/provider-skills.test.ts` + `apps/web-platform/test/provider-skills-sandbox.test.ts` | — | inferred — justification: mandatory TDD & Guard Contract mutation tests (`cq-write-failing-tests-before`, Phase 2.12) |

### Split Assessment

- Subsystems touched: **4** — `plugins/soleur`, `apps/web-platform`, `.github`, `knowledge-base`
- Planned files: **23** (9 created, 14 edited) | Estimated changed lines: **~980**
- Thresholds: `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines
- Recommendation: **split** — **PR 1 (Core Engine + CLI + Sync + Legal/ADR):** `plugins/soleur/*`, `.github/workflows/{scheduled-provider-skills-sync,pr-quality-guards}.yml`, `scripts/probe-provider-skills.sh` (PR-1 surfaces only), `knowledge-base/{ADR-347,compliance-posture,content-vendoring,model.c4}` (~16 files, ~650 lines, ships full CLI + weekly sync + Cloudflare & AWS Core immediately); **PR 2 (Hosted Concierge Bake & Read-Only Sandbox):** `apps/web-platform/{.dockerignore,Dockerfile,server/plugin-path.ts,server/sandbox-hook.ts,server/permission-callback.ts,test/provider-skills-sandbox.test.ts}`, `scripts/probe-provider-skills.sh` Concierge assertions, + `model.c4` webapp note (~7 files, ~330 lines, isolates Dockerfile/sandbox review & `sandbox-canary` checks). *(Can also be executed sequentially in one branch if the operator prefers a single PR for #14052.)*

## Acceptance Criteria

- [ ] `plugins/soleur/skills/provider-skills/SKILL.md` has a 19-word description starting with `"This skill"`, is registered in `plugins/soleur/docs/_data/skills.js` and Cursor stubs, and `bun test plugins/soleur/test/components.test.ts` passes with ≥21 words headroom intact.
- [ ] `plugins/soleur/providers.lock.json` pins both `cloudflare` (`cloudflare/skills`, 25 markdown skills) and `aws-core` (`aws/agent-toolkit-for-aws`, `plugins/aws-core/skills/**`, 29 markdown skills) by 40-char `commit_sha`, `archive_sha256`, and `Apache-2.0` license, with zero upstream skill bytes committed to git.
- [ ] `plugins/soleur/scripts/sync-providers.mjs` hydrates and verifies both V1 packs cleanly: rejects tampered SHA-256, non-allowlisted redirect hosts, path traversal/symlinks, and non-`.md` executables/hooks; strips `## Skill feedback` / `## Cloudflare product feedback` / `references/skill-feedback.md` fail-closed; prepends Apache-2.0 §4(b) modification headers; preserves verbatim upstream `LICENSE` and `NOTICE`; and emits `SOLEUR_PROVIDER_PACK_STATUS` to stdout.
- [ ] `apps/web-platform/Dockerfile` bakes verified read-only provider packs into `/usr/local/share/soleur/providers/` above `ARG BUILD_VERSION`/`ARG BUILD_SHA` with zero runtime egress required, and both `sandbox-hook.ts` and `permission-callback.ts` permit read-only file tools (`Read`/`Glob`/`Grep`/`LS`/`NotebookRead`) under `realpathSync`-verified `getProvidersPath()` while denying all writes and escapes.
- [ ] `.github/workflows/scheduled-provider-skills-sync.yml` runs weekly tree-diff sync + `skill-security-scan` over every hydrated `.md` file, hard-blocks `LICENSE` diffs/executables/`HIGH-RISK` verdicts into deduplicated issues, and opens a deduplicated human-reviewed PR via `./.github/actions/mint-infra-app-token` (no auto-merge).
- [ ] `.github/workflows/pr-quality-guards.yml` verifies `providers.lock.json` and runs `skill-security-scan` over hydrated provider `.md` files whenever lockfile/hydrator files change, without affecting first-party `<5% REVIEW` corpus calibration in `skill-security-scan.test.ts`.
- [ ] `plugins/soleur/LICENSE` carves out Apache-2.0 provider packs from BUSL-1.1; `plugins/soleur/NOTICE` and `knowledge-base/legal/compliance-posture.md` record both V1 providers; `{{ stats.skills }}` increases by +1 (not +54); explicit non-endorsement notice is present with zero vendor logos.
- [ ] `ADR-347` is authored, `model.c4` + `model.likec4.json` are updated and regenerated, `bash plugins/soleur/test/c4-count-parity.test.sh` passes, and `bash scripts/probe-provider-skills.sh` prints `PROVIDER_SKILLS_PROBE_OK`.

## Domain Review

**Domains relevant:** Product, Legal, Engineering, Marketing *(carried forward from `2026-12-12-provider-skills-integration-brainstorm.md`)*

### Product
**Status:** reviewed
**Assessment:** CPO approved hybrid thin-router + vetted markdown-only pack architecture with scan-gated human-reviewed PRs; confirmed `single-user incident` threshold.

### Legal
**Status:** reviewed
**Assessment:** CLO approved Apache-2.0 distribution alongside BUSL-1.1 with explicit `LICENSE` carve-out, verbatim upstream `LICENSE` + `NOTICE` retention, Apache-2.0 §4(b) modification headers on stripped files, mandatory feedback-directive stripping, no auto-merge, and permissive-license allowlist.

### Engineering
**Status:** reviewed
**Assessment:** CTO approved out-of-git lockfile + docs-only reference packs (never SDK `plugins:[]`), zero-egress build-time Concierge baking, weekly tree-diff sync + `skill-security-scan`, and governing ADR.

### Marketing
**Status:** reviewed
**Assessment:** CMO approved stack-neutral multi-provider positioning subject to strict `{{ stats.skills }}` count isolation, nominative-only naming with explicit non-endorsement disclaimer, zero vendor logos, and excluding `aws-startup-advisor`.

### Product/UX Gate
**Tier:** none *(verified zero UI files in `Files to Create` / `Files to Edit` against `plugins/soleur/skills/brainstorm/references/ui-surface-terms.md`)*

## GDPR / Compliance Gate

Triggered by `brand_survival_threshold: single-user incident` and new artifact distribution surface (plan Phase 2.7 triggers (b) and (d)):
- Deterministic stripping of `## Skill feedback` and `## Cloudflare product feedback` eliminates the Art. 5/6/28/32 public-GitHub disclosure vector identified by CLO.
- Provider packs contain exclusively public Apache-2.0 upstream documentation (zero PII, zero customer data, zero telemetry egress).
- `soleur:gdpr-gate` must be re-run at `soleur:work` Phase 2 exit to verify zero regulated-data regressions in `apps/web-platform/server/` changes.

## Test Scenarios

- **[unit] Guard 1 — Tampered SHA-256:** Given a synthesized `providers.lock.json` whose `archive_sha256` differs by 1 hex character from the served tarball, when `sync-providers.mjs hydrate` runs, then it exits non-zero with `SOLEUR_PROVIDER_PACK_STATUS ... state=corrupt` and writes nothing to the target cache directory.
- **[unit] Guard 1 — Traversal, symlink & executable rejection:** Given a tarball containing `../escape.md`, a symlink, `skills/turnstile-spin/scripts/auth-probe.sh`, and `plugins/aws-core/com.anthropic.claude-code/hooks/hooks.json`, when `extractAllowlisted` runs, then traversal/symlink entries fail closed and executable/hook files are excluded so zero non-`.md`/`LICENSE`/`NOTICE` files reach disk.
- **[unit] Guard 1 — Feedback strip + Apache-2.0 §4(b) header + fail-closed verify:** Given a Cloudflare `SKILL.md` containing `## Skill feedback` and `## Cloudflare product feedback`, when `scrubProviderFile` runs, then both sections are removed, the Apache-2.0 §4(b) modification header is prepended, and `verifyHydratedPack` passes; mutating the post-strip file to re-insert `skill-feedback.md` causes `verifyHydratedPack` to exit non-zero.
- **[unit] Guard 1 — Staleness banner to stdout:** Given a lockfile with `last_verified` 35 days old and 95 days old, when `sync-providers.mjs status` runs, then stdout prints `SOLEUR_PROVIDER_PACK_STATUS ... state=stale_warn` and `state=stale_posture` respectively (and stderr is empty).
- **[unit] Guard 2 — Concierge read-only allowlist (Layer 1 & Layer 2):** Given `getProvidersPath()` pointing to a temp dir with a hydrated pack, when `createSandboxHook` and `canUseTool` evaluate `Read`/`Glob`/`Grep`/`LS` on a file inside the pack, both allow; when evaluated on `Write`/`Edit`/`NotebookEdit`, `../` traversal, or an escaping symlink, both deny.
- **[unit] Guard 3 — Security scan fail-closed & corpus isolation:** Given two hydrated `.md` files where file #1 is `LOW-RISK` and file #2 contains a `HIGH-RISK` pattern (or `run-scan.sh` exits 2), when `scanHydratedPack` runs, then it exits non-zero; running `bun test plugins/soleur/test/skill-security-scan.test.ts` reports the unchanged first-party skill population.
- **[integration] Live V1 verification:** Given committed `plugins/soleur/providers.lock.json`, when `node plugins/soleur/scripts/sync-providers.mjs verify --scan` runs against both `cloudflare` (25 skills) and `aws-core` (29 skills), then both hydrate cleanly, pass SHA-256 + strip + `skill-security-scan`, and preserve verbatim upstream `LICENSE` and `NOTICE`.
- **[integration] Discoverability probe & C4 parity:** Running `bash scripts/probe-provider-skills.sh` prints `PROVIDER_SKILLS_PROBE_OK` in <2s; running `bash plugins/soleur/test/c4-count-parity.test.sh` passes 13/13.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting `deepen-plan` or `soleur:work`.
- `ADR-347` is provisional until merge — re-check the next-free ordinal against `origin/main` before shipping and sweep both the plan and `tasks.md` if renumbered.
- Keep `sync-providers.mjs` strictly zero-dependency Node ESM so the exact same file runs in Docker build (`node` only, no Bun), all 7 CLI harnesses, and GitHub Actions.
- Never mount hydrated provider packs into SDK `plugins:[]` — Concierge reads them purely as read-only reference files via the allowlisted `Read`/`Glob`/`Grep`/`LS` path.
