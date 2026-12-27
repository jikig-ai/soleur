# Tasks: Multi-Provider External Skills Integration (Cloudflare + AWS Core)

**Issue:** #14052
**Plan:** `knowledge-base/project/plans/2026-12-12-feat-provider-skills-integration-plan.md`
**Spec:** `knowledge-base/project/specs/feat-provider-skills-integration/spec.md`
**Branch:** `feat-provider-skills-integration`
**PR:** #14051

## Phase 1: Lockfile Schema & Zero-Dep Deterministic Hydrator/Scrubber

- [x] 1.1 Write failing TDD tests in `plugins/soleur/test/provider-skills.test.ts` covering Guard 1 (tampered SHA-256, empty `providers: []`, second-provider failure, tar traversal/symlink/executable rejection, feedback-strip + Apache-2.0 §4(b) header + fail-closed verify, nullable `notice_sha256`, concurrent atomic rename, stdout staleness banner >30d/>90d, non-canonical MIT must-PASS) and Guard 3 (`HIGH-RISK`, 0-scanned, second-file failure, `run-scan.sh` exit-2 / `rule_id: "check-failed"`, non-canonical must-PASS)
- [x] 1.2 Create `plugins/soleur/providers.lock.json` pinning verified live commits + `archive_sha256` + `license_sha256` + nullable `notice_sha256` for `cloudflare` (`cloudflare/skills`, 25 markdown skills) and `aws-core` (`aws/agent-toolkit-for-aws`, `plugins/aws-core/skills/**`, 29 markdown skills) under `Apache-2.0`
- [x] 1.3 Implement zero-dependency Node ESM `plugins/soleur/scripts/sync-providers.mjs` (`hydrate`, `verify`, `check-updates`, `status`):
  - [x] 1.3.1 Redirect-manual HTTPS tarball download (`github.com`/`codeload.github.com` per-hop allowlist, 429/5xx retry backoff, mandatory `archive_sha256` verification)
  - [x] 1.3.2 Pure-JS ustar + `node:zlib` gunzip allowlisted extraction rejecting `..`, leading `/`, symlinks/hardlinks, and all non-`.md`/`LICENSE`/`NOTICE` files, with sibling `mkdtempSync` staging + `.hydrated.json` stamp + atomic `renameSync`
  - [x] 1.3.3 Deterministic feedback-directive scrubber (`## Skill feedback`, `## Cloudflare product feedback`, `references/skill-feedback.md`) + Apache-2.0 §4(b) modification header + fail-closed post-strip verifier + nullable `notice_sha256` verification
  - [x] 1.3.4 Bounded-parallel `skill-security-scan/scripts/run-scan.sh` runner (`SKILL_SECURITY_SCAN_OFFLINE=1`, isolated temp dir cleaned on exit, fail-closed on non-zero exit, missing verdict, `rule_id: "check-failed"`, or `HIGH-RISK`)
  - [x] 1.3.5 Stdout `SOLEUR_PROVIDER_PACK_STATUS` staleness emitter (>30d `stale_warn`, >90d `stale_posture`)
- [x] 1.4 Verify `bun test plugins/soleur/test/provider-skills.test.ts` passes and live `node plugins/soleur/scripts/sync-providers.mjs verify --scan` passes for both `cloudflare` and `aws-core`

## Phase 2: Core Router Skill, Harness Registration & Legal/Brand Provenance

- [x] 2.1 Create `plugins/soleur/skills/provider-skills/SKILL.md` (19-word third-person description, Concierge `/usr/local/share/soleur/providers/` first + graceful fallback + CLI `~/.soleur/providers/` on-demand hydration, relative-pattern `Glob`/`Grep` instructions, nominative non-endorsement notice)
- [x] 2.2 Raise `SKILL_DESCRIPTION_WORD_BUDGET` (`2587 → 2606`) in `plugins/soleur/test/components.test.ts` preserving 21-word headroom; register `"provider-skills": "Development"` in `plugins/soleur/docs/_data/skills.js`; regenerate Cursor stub via `bun plugins/soleur/scripts/sync-cursor-name-map.ts`; update `README.md` & `plugins/soleur/README.md` (`112 → 113`)
- [x] 2.3 Update `plugins/soleur/LICENSE` (BUSL-1.1 carve-out for third-party Apache-2.0 packs), `plugins/soleur/NOTICE`, `knowledge-base/legal/compliance-posture.md` §Vendored Code Provenance, and `knowledge-base/engineering/policies/content-vendoring.md`
- [x] 2.4 Verify `bun test plugins/soleur/test/components.test.ts plugins/soleur/test/skill-security-scan.test.ts` and `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check` pass

## Phase 3: Hosted Concierge Build-Time Bake & Read-Only Sandbox Allowlist

- [x] 3.1 Write failing TDD tests in `apps/web-platform/test/provider-skills-sandbox.test.ts` covering Guard 2 (Layer 1 & Layer 2 independently: Read/Glob/Grep/LS allowed under `realpathSync`-verified `getProvidersPath()` with relative `pattern`; Write/Edit/NotebookEdit, `..`, escaping symlink, relative workspace symlink, empty-root `process.cwd()` access, and absolute `Glob.pattern` all denied) plus structural Dockerfile & `.dockerignore` exact-path bang assertions
- [x] 3.2 Update `apps/web-platform/.dockerignore` adding exact-path bang `!_plugin-vendored/scripts/sync-providers.mjs` (never wildcard `.mjs`)
- [x] 3.3 Update `apps/web-platform/Dockerfile` above `WORKDIR /app` and `ARG BUILD_VERSION`/`ARG BUILD_SHA` to copy `_plugin-vendored/providers.lock.json` and `_plugin-vendored/scripts/sync-providers.mjs`, hydrate into `/usr/local/share/soleur/providers/`, enforce `chmod -R a+rX,a-w` (`0555`/`0444`), and clean `/tmp/providers-bake/`
- [x] 3.4 Export `SOLEUR_PROVIDERS_PATH_DEFAULT = "/usr/local/share/soleur/providers"` and `getProvidersPath()` (normalized `["/usr/local/share/soleur/"]` allowlist) in `apps/web-platform/server/plugin-path.ts`
- [x] 3.5 Add shared per-field `isReadOnlyProviderPath` helper (short-circuit on empty root, require `path.isAbsolute(rawPath.trim())`, read-only tools only) to both `apps/web-platform/server/sandbox-hook.ts` and `apps/web-platform/server/permission-callback.ts` (keep `tool-pattern-checker.ts` untouched)
- [x] 3.6 Verify `npx vitest run apps/web-platform/test/provider-skills-sandbox.test.ts` and existing `sandbox-hook` / `permission-callback` / `dockerfile-kb-semantic-weights` tests pass

## Phase 4: Weekly Tree-Diff Sync Workflow, PR CI Gate & Discoverability Probe

- [x] 4.1 Create `.github/workflows/scheduled-provider-skills-sync.yml` (weekly Tuesday `23 10 * * 2` + `workflow_dispatch`, per-provider isolation, AP-022 `|| rc=$?` capture, force-push/rollback/license/executable/`HIGH-RISK`/`check-failed` issue blocking via `<!-- provider-sync-alert:<id> -->`, human-reviewed PR on `ci/provider-skills-sync` via `./.github/actions/mint-infra-app-token`, never auto-merged)
- [x] 4.2 Add provider-lockfile verification job in `.github/workflows/pr-quality-guards.yml` on `providers.lock.json` / `sync-providers.mjs` changes (AP-022 `|| rc=$?` capture)
- [x] 4.3 Create executable `scripts/probe-provider-skills.sh` printing `PROVIDER_SKILLS_PROBE_OK` in <2s

## Phase 5: ADR-347, C4 Model Regeneration & Final Verification

- [x] 5.1 Re-check next-free ADR ordinal against `origin/main` and author `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md` (sweeping plan & tasks if renumbered)
- [x] 5.2 Update `knowledge-base/engineering/architecture/diagrams/model.c4` (`platform.plugin.skills` `112 → 113`, `platform.plugin` CLI hydration note, `platform.webapp.api` `/usr/local/share/soleur/providers/` bake note), regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh`, and run `bash plugins/soleur/test/c4-count-parity.test.sh` + `npx vitest run apps/web-platform/test/c4-code-syntax.test.ts apps/web-platform/test/c4-render.test.ts`
- [x] 5.3 Run `soleur:gdpr-gate` at `soleur:work` Phase 2 exit, run the affected local test gate (`scripts/test-all.sh --affected`) + `bash scripts/probe-provider-skills.sh`, and verify CI's required `test` and `guards-ruleset` checks pass on the pushed head
