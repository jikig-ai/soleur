---
title: "feat(dsh): publish @soleur/dsh Cordis bundle on npm and plugin-market index (gated on @deepseek-ai/dsh >= 1.0.0)"
type: feat
date: 2026-12-28
slug: feat-publish-dsh-npm-gated
branch: feat-one-shot-14822-publish-dsh-npm
issue: 14822
closes: 14822
priority: p3-low
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# feat(dsh): publish @soleur/dsh Cordis bundle on npm and plugin-market index (gated on @deepseek-ai/dsh >= 1.0.0)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-28
**Sections enhanced:** Technical Approach (Architecture + Component Contracts), Implementation Phases (Phases 1–4), Observability, Guard Contract (Guards 1–4), Acceptance Criteria, Test Scenarios, Dependencies & Risks (Precedent-Diff Audit & Verify-the-Negative Audit)
**Research & review agents used:** `soleur:engineering:review:security-sentinel` (Verify-the-Negative §4.45 #1 + Precedent-Diff §4.4), `soleur:engineering:review:test-design-reviewer`, `soleur:engineering:review:observability-coverage-reviewer`, `soleur:engineering:research:git-history-analyzer` (Attribution Verification + Post-Edit Self-Audit §4.45 #2), `soleur:engineering:review:pattern-recognition-specialist`

### Key Improvements

1. **Hardened HTTP, atomic-write & file-walker trust boundaries (`S1`–`S7` + Precedent-Diff §4.4):** Added `redirect: "error"`, 16 MiB bounded response streaming (`MAX_PACKUMENT_BYTES`), escape-only log/annotation sanitization (`sanitizeLogValue` stripping `\x00-\x1f\x7f\u0080-\u009f\u2028\u2029` and `::`), `O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW` + `fchmodSync(0o644)` + `fsyncSync` + `catch` `unlinkSync` atomic writes in `dsh-market-index.ts`, `O_NOFOLLOW | O_APPEND` `$GITHUB_OUTPUT` writes, fail-closed `sync-dsh-package.ts` dir traversal + bidirectional `+x` / `Buffer.equals` verification + zero lifecycle-script/dependency assertions, and `persist-credentials: false` + `timeout-minutes` on both `gate-dsh` and `publish-dsh`.
2. **Closed 5 concrete test & guard traps before coding:** Mapped both `fetchNpmPackument` `error` and `evaluateUpstreamVersion` `invalid` unambiguously to stdout `DSH_NPM_PUBLISH_GATE=error reason=<sanitized>`; pinned `jobs.gate-dsh.if == jobs.publish.if` and `head_repository.full_name == github.repository` on `deploy-docs.yml`; added `run_diag()` positional-arg seam + job-specific `id-token-missing` assertions in `npm-publish-oidc.test.sh`; added `OFFSITE_AI_ORG` + `try/catch` JSON handling to `segment-b-positioning-guard.test.ts:scanSite()` (`dsh/index.json`) and `seedCleanRoot()` lockstep; added `retryDelayMs: 0` DI and isolated `npm_config_cache` for fast deterministic tests.
3. **Closed Observability Layer-6 citations & Verify-the-Negative accuracy:** Added explicit Layer-6 citations (`workflow run log` + `::error::` annotation + `$GITHUB_STEP_SUMMARY` row) across all 4 `failure_modes` so `deploy-docs.yml`'s `Publish verdict` never masks `DSH_MARKET_INDEX=error`; corrected the `deploy-docs.yml` Eleventy offline claim (offline only under `SOLEUR_DOCS_OFFLINE=1`; Eleventy itself performs zero npm calls).

### New Considerations Discovered

- **Verify-the-Negative contradiction resolved:** `deploy-docs.yml` runs `npx @11ty/eleventy` without `SOLEUR_DOCS_OFFLINE=1`, so `_data/{communityStats,github,githubStats}.js` fetch GitHub/Discord APIs during CI builds (while Eleventy performs zero npm calls and remains offline under `SOLEUR_DOCS_OFFLINE=1`).
- **Live citation verification (13/13 issues/PRs, 2/2 40-char Action SHAs, 2/2 rule IDs):** Confirmed 100% live accuracy with zero retired/fabricated citations and zero lingering dropped symbols across plan and `tasks.md`.

## Overview

Prepare `@soleur/dsh` (`packages/dsh-plugin/`) for automated npm publication via OIDC trusted publishing (`ADR-310`) and DSH plugin-market Format 1 discovery (`https://soleur.ai/dsh/index.json`), strictly gated so GitHub Actions publishes `@soleur/dsh` **only once** upstream `@deepseek-ai/dsh` reaches a stable `>= 1.0.0` release (zero prerelease or build-metadata suffix). While upstream remains in `< 1.0.0` developer preview (verified live at `0.4.0-rc.1` on 2026-12-28), the release workflow stays fail-closed and green-held without minting an OIDC token or publishing to npm, the plugin-market index emits no broken/404 entries, and the **Developer Preview** badge and `ADR-357` graduation criteria remain intact.

## Stack Skills

- soleur:typescript-node

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue `#14822`**: Verified `OPEN` (`priority/p3-low`, `type/feature`, `domain/engineering`, Milestone `#6 Post-MVP / Later`). Deferred from `#14820` (`CLOSED`) / PR `#14816` (`MERGED`) during the 2026-12-27 DSH brainstorm (`knowledge-base/project/brainstorms/archive/20261227-153011-2026-12-27-dsh-harness-adapter-brainstorm.md`).
- **Collision pre-check (`collision-precheck.sh 14822`)**: Returned PR `#14867`, which is this branch's own automated WIP draft PR (`headRefName: feat-one-shot-14822-publish-dsh-npm`, 0 files). Zero foreign PR collision.
- **Live npm registry state (2026-12-28)**:
  - `@deepseek-ai/dsh`: `dist-tags.latest = "0.4.0-rc.1"` (`alpha: 0.4.0-alpha.3`, `next: 0.4.0-rc.1`, `stage: 0.0.0-stage.1`) — **NOT yet `1.0.0`**.
  - `@soleur/dsh`: `E404 Not Found` (unpublished).
  - `@soleur/opencode`: published at `3.477.0`.
- **Live upstream `deepseek-ai/deepseek-harness` verification (`gh api`)**:
  - `docs/user/guide/plugin-market.md` (Format 1 spec): `"An index is a UTF-8 JSON file, at most 128 MiB by default, served with a 2xx status and without redirects. Put it on any static host, for example GitLab Pages, GitHub Pages, or an object store behind https."` Required root fields: `format: 1`, `title` (`LocalizedText`), `plugins[]`. Required per-plugin fields: `name`, `versions[]` (at least 1 entry; empty `versions` is rejected). Required per-version fields: `version` (exact SemVer), `publishTimestamp` (integer **Unix seconds**), `source: { type: "npm" }` (or `git`), optional `engines.dsh`.
  - `docs/cli-help.md` (CLI verification gate `#2566`): verifies `dsh plugin --profile <name> add <package>` forwards verbatim to `pnpm` in the profile directory (`<!-- verified: 2026-12-28 source: https://github.com/deepseek-ai/deepseek-harness/blob/main/docs/cli-help.md -->`).
- **npm OIDC first-publish & `npm trust` constraint (verified via `npm trust --help` on npm `11.21.3` + web docs)**: `npm trust github @soleur/dsh --file npm-publish.yml --repo jikig-ai/soleur --allow-publish` requires interactive 2FA login by the `@soleur` npm org maintainer (granular tokens rejected), requires the package entry to exist on npmjs.com (or an active trust configuration expires if no publish completes within 2 days). Thus day 0 of `@deepseek-ai/dsh@1.0.0` is cryptographically fail-closed until the maintainer completes the ADR-357 pre-flight graduation checklist and configures OIDC trust.
- **ADR corpus checked**:
  - `ADR-357` (`accepted`, 2026-12-27): local DSH adapter, Developer Preview graduation criteria (1–4), defers `@soleur/dsh` npm publish to `#14822`.
  - `ADR-310` (`accepted`, 2026-10-30, amended 2026-10-31): npm OIDC trusted publishing (`id-token: write`, zero `NPM_TOKEN`/`NODE_AUTH_TOKEN`/`registry-url`/`.npmrc` `_authToken`, `npm@^11` / exact `npm@11.21.1`, no `environment:`, GitHub-hosted runner, failure-only OIDC diagnostic).
  - `ADR-191` (single lockfile): `packages/dsh-plugin/package-lock.json` is registered in `scripts/assert-dependabot-drain.py` (`MIN_LOCKS = 7`).
- **Stack detectors (Phase 1.5)**:
  - `detect-nextjs-react.sh`: `stack=nextjs; app_dirs=apps/web-platform` (this plan touches zero files under `apps/web-platform/`, so `soleur:nextjs-react` does not apply).
  - `detect-mastra.sh`: `stack=none`.
  - `detect-ai-chat.mjs`: `AI_CHAT_SCREEN=no reason=no-ai-sdk`.
  - `packages/dsh-plugin/tsconfig.json` present -> `soleur:typescript-node` matched and applied.
- **Functional overlap check (Phase 1.5b)**: 0 relevant community plugins across Anthropic marketplace, `api.claude-plugins.dev`, and `claudepluginhub.com`. Existing in-repo stack (`npm-publish.yml`, `npm-oidc-diagnose.sh`, `sync-npm-package.ts`, `dsh-check.ts`) is reused and extended.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. `@soleur/dsh` produces a self-contained npm tarball with zero `../../plugins/soleur/` monorepo escapes, complete canonical payload (`dsh/`, `skills/`, `agents/`, `commands/`, `hooks/`, `scripts/`, `lib/`, `.claude-plugin/`, `providers.lock.json`), BSL-1.1 + third-party attribution (`LICENSE`, `NOTICE`, `licenses/`), preserved `+x` (`0755`) script bits, and zero breakage to local zero-build `--patch` checkouts.
2. CI gates `@soleur/dsh` npm publication strictly on upstream `@deepseek-ai/dsh` `dist-tags.latest` reaching stable SemVer `>= 1.0.0` (rejecting `0.x`, prereleases, and registry/parse errors fail-closed) without touching or risking `@soleur/opencode` releases.
3. Once upstream reaches stable `>= 1.0.0`, CI publishes `@soleur/dsh@<version>` via OIDC trusted publishing (`ADR-310`, zero long-lived `NPM_TOKEN`) and diagnoses OIDC trust mismatches with package-specific remediation guidance.
4. A deterministic Format 1 DSH plugin-market index generator + validator serves `https://soleur.ai/dsh/index.json` at HTTP 200 with zero redirects once `@soleur/dsh` has published npm versions, while emitting zero 404 entries pre-1.0 and keeping local Eleventy builds offline.
5. Developer docs, runbook, ADRs, C4 model, and non-vacuous drift/mutation guards reflect the gated npm path, preserve Developer Preview + privacy/trademark notices, and cover `packages/dsh-plugin/` under the `#13980` positioning guard.

**Cut List (mechanisms rejected before implementation):**

- **Separate `.github/workflows/npm-publish-dsh.yml` workflow** -> *Property 2/3* -> Already covered by adding sibling jobs `gate-dsh` + `publish-dsh` to `.github/workflows/npm-publish.yml` (reuses `adhoc-npm-install-pin-table.test.ts`, `merge-effect-class.ci-only.tsv`, `component-map.md`, and single `--file npm-publish.yml` OIDC binding; CTO T1).
- **Scheduled daily/weekly watcher cron polling npm for `1.0.0`** -> *Property 2* -> Already covered by `npm-publish.yml`'s `release` + `workflow_run: ["Version Bump and Release"]` + `workflow_dispatch` triggers (CTO T3).
- **GitHub Releases asset (`releases/latest/download/dsh-plugin-market-index.json`)** -> *Property 4* -> Disqualified by live upstream `plugin-market.md` ("served with a 2xx status and without redirects"); covered by existing Cloudflare Pages apex `https://soleur.ai/dsh/index.json` in `deploy-docs.yml` (CTO T5 revised).
- **Running unpinned `npm install @deepseek-ai/dsh` live canary inside `npm-publish.yml`** -> *ADR-357 graduation* -> Violates `adhoc-npm-install-pin-table.test.ts` and introduces unreviewed upstream code execution into release CI; covered cryptographically by the unarmed npm OIDC trust binding + ADR-357 pre-flight graduation checklist in the runbook (CTO P2).
- **Committing materialized payload copies under `packages/dsh-plugin/`** -> *Property 1* -> Tripped 4 repo-wide scanners on `packages/opencode-plugin/` (`2026-10-23` learning); covered by gitignored `packages/dsh-plugin/dist/` staged at build/publish time (CTO T2 + Plan Review simplicity cut: `dist/` is already skipped by 12+ repo scanners including `adhoc-npm-install-pin-table.test.ts` and `assert-dependabot-drain.py`, eliminating 2 guard edits and the `apps/web-platform` subsystem root).
- **Importing `install-opencode-adapter.ts` into `sync-dsh-package.ts` + adding `oven-sh/setup-bun` to `jobs.publish-dsh`** -> *Property 1* -> `install-opencode-adapter.ts` uses constructor parameter properties (`TS1294`), extensionless imports (`TS2835`), and Bun `import.meta.main` (`TS2339`), breaking `packages/dsh-plugin/tsconfig.json`; replaced by a self-contained ~40-line `O_NOFOLLOW | O_NONBLOCK` `node:fs` walker inside pure Node 24/26 ESM `sync-dsh-package.ts`, dropping `oven-sh/setup-bun` from `jobs.publish-dsh`.

### Key Codebase & Learning Findings

- **Pinned action SHAs verified live (`git grep`)**:
  - `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5` (`# v4.3.1`, 40-char SHA)
  - `actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020` (`# v4.4.0`, 40-char SHA)
  - `npm@11.21.1` pinned in `apps/web-platform/test/adhoc-npm-install-pin-table.test.ts` for `.github/workflows/npm-publish.yml`.
- **Critical runtime discovery (`plugins/soleur/dsh/plugin.ts:resolvePluginRoot`)**: `resolvePluginRoot()` checks `resolve(moduleDir, "..")` verified by `.claude-plugin/plugin.json` (`"name": "soleur"`). Inside a staged `dist/` directory containing `dsh/cordis-host.ts`, `dsh/plugin.ts`, and `.claude-plugin/plugin.json`, `resolve(import.meta.dirname, "..")` automatically resolves to the installed npm package root with zero `../` escapes (including through pnpm's `node_modules/@soleur/dsh` symlink!).
- **Installed `tsc` & Vitest runners verified live**:
  - TypeScript compiler lives at `./apps/web-platform/node_modules/.bin/tsc` (root `npx --no-install tsc` does not exist).
  - `apps/web-platform/bunfig.toml` sets `pathIgnorePatterns = ["**"]`, so Vitest tests under `apps/web-platform/test/` MUST run via `cd apps/web-platform && ./node_modules/.bin/vitest run test/<file>` (never `bun test`, which silently skips them and exits `0`).
- **Relevant learnings applied**:
  - `2026-10-23-committing-generated-npm-payload-tripped-four-repo-wide-scanners...`: gitignore generated payload (`dist/`), materialize into `mkdtempSync` in `bun test`, preserve `+x` (`0755`), rely on `workflow_run` trigger.
  - `2026-10-30-npm-e404-is-authz-masking-and-devin-commits-break-cla-check.md`: OIDC requires `id-token: write`, zero `registry-url`/`NODE_AUTH_TOKEN`/`.npmrc` `_authToken`, `npm@11.21.1`, no job `environment:`.
  - `2026-10-31-a-pattern-grep-guard-is-satisfied-by-dead-branches-pin-the-control-flow-skeleton.md`: preserve `npm-publish-oidc.test.sh` golden control-flow skeleton on `jobs.publish` and mirror it identically on `jobs.publish-dsh`.
  - `2026-11-27-my-fixtures-were-all-pretty-printed-so-a-minified-package-json-read-as-ok.md`: parse JSON via `JSON.parse` (never regex/awk), include minified single-line JSON fixtures in unit tests.
  - `2026-12-27-dsh-cordis-v4-plugin-adapter-and-fail-closed-guards.md`: `erasableSyntaxOnly: true`, literal `./`-rooted `exports`/`dsh.bundle.patch`, document `pnpm` requirement for `dsh plugin add`, preserve all CLO notices.

### Technical Rulings Summary (Persisted in `decision-challenges.md`)

All 8 technical/legal rulings (T1–T6, P2, L1–L5) were decided by `soleur:engineering:cto` and `soleur:legal:clo` on 2026-12-28 and recorded in `knowledge-base/project/specs/feat-one-shot-14822-publish-dsh-npm/decision-challenges.md`, alongside post-1.0 operator action `OP-1` and two plan-review `taste` records (`PRV-1`, `PRV-2`).

## Problem Statement / Motivation

Developers using DSH (`@deepseek-ai/dsh`) currently must clone the Soleur repository and pass `--patch ./plugins/soleur/dsh/cordis.patch.yml` locally. Issue `#14822` tracks shipping `@soleur/dsh` on npm and a DSH plugin-market Format 1 index so developers can install in one command (`dsh plugin --profile web add @soleur/dsh`) or discover Soleur via DSH's Discover tab once upstream `@deepseek-ai/dsh` stabilizes at `>= 1.0.0`.

Today, four concrete gaps prevent safe, automated publication when upstream reaches `1.0.0`:

1. `packages/dsh-plugin/index.ts` imports `../../plugins/soleur/dsh/cordis-host.ts` outside the package root, and `packages/dsh-plugin/` lacks materialized canonical skills/agents/commands/hooks/scripts/lib/`.claude-plugin`/`LICENSE`/`NOTICE`/`licenses/` — publishing it as-is would ship a broken, non-compliant tarball.
2. `.github/workflows/npm-publish.yml` and `.github/scripts/npm-oidc-diagnose.sh` only handle `@soleur/opencode`; there is no fail-closed `>= 1.0.0` upstream gate or `@soleur/dsh` OIDC publish job.
3. No Format 1 DSH plugin-market index generator/validator or zero-redirect static endpoint (`https://soleur.ai/dsh/index.json`) exists.
4. `packages/dsh-plugin/{package.json,README.md}` are missing canonical npm provenance metadata (`repository`, `homepage`, `publishConfig`, `author`, `keywords`), `segment-b-positioning-guard.test.ts` coverage, and updated runbook/ADR/C4 documentation.

## Proposed Solution

Implement an end-to-end, fail-closed, zero-token-secret publishing and discovery pipeline for `@soleur/dsh` strictly gated on upstream `@deepseek-ai/dsh >= 1.0.0`:

1. **Staged self-contained tarball builder (`plugins/soleur/scripts/sync-dsh-package.ts`)**: Pure Node 24/26 ESM script (`node:` built-ins only, `erasableSyntaxOnly: true`) that materializes `packages/dsh-plugin/dist/` (gitignored; automatically skipped by 12+ repo filesystem scanners; configurable via `--out-dir`) with the full canonical runtime payload (`dsh/`, `skills/`, `agents/`, `commands/`, `hooks/`, `scripts/`, `lib/`, `.claude-plugin/`, `providers.lock.json`), BSL-1.1 + third-party attribution (`LICENSE`, `NOTICE`, `licenses/` copied from `plugins/soleur/`), `README.md`, `cordis.patch.yml`, a static synchronous `./dsh/cordis-host.ts`-importing `index.ts`, and a publish-ready `package.json` (`private` removed, `"engines": { "node": ">=22.18.0", "dsh": ">=1.0.0" }`, expanded `"files"`). Committed `packages/dsh-plugin/package.json` stays `"private": true` (`EPRIVATE` safeguard against accidental raw publish) while adding canonical `publishConfig`, `repository`, `homepage`, `author: "Jikigai"`, and brand-neutral `keywords`.
2. **Least-privilege upstream `>= 1.0.0` gate (`plugins/soleur/scripts/dsh-release-gate.ts` + `jobs.gate-dsh`)**: Queries `https://registry.npmjs.org/@deepseek-ai%2fdsh` (`dist-tags.latest`, 3 bounded retries with short backoff on 429/5xx/timeout), validates exact stable SemVer `^([1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$` (rejects `0.x.y`, any `-prerelease`, `+build`, or malformed JSON). Emits `DSH_NPM_PUBLISH_GATE=hold-pre-1.0` (`ready=false`, exit `0`) on valid `< 1.0.0` / prerelease; emits `DSH_NPM_PUBLISH_GATE=ready` (`ready=true`, exit `0`) on valid stable `>= 1.0.0`; fails closed (`exit 1` after appending `ready=false`) on registry/network/parse errors. Runs in `jobs.gate-dsh` (`permissions: { contents: read }`, `persist-credentials: false`, zero `id-token`, `node-version: '24'`) ahead of `jobs.publish-dsh`.
3. **Isolated OIDC publish job (`jobs.publish-dsh` in `.github/workflows/npm-publish.yml`)**: Runs only when `needs.gate-dsh.outputs.ready == 'true'`. Mirrors `jobs.publish` (`permissions: { contents: read, id-token: write }`, `fetch-depth: 0` on checkout, `node-version: '24'`, `npm@11.21.1`, zero `NPM_TOKEN`/`NODE_AUTH_TOKEN`/`registry-url`, no job `environment:`, GitHub-hosted `ubuntu-latest`), runs `node plugins/soleur/scripts/sync-dsh-package.ts` (zero `oven-sh/setup-bun` needed), publishes from step-level `working-directory: packages/dsh-plugin/dist` with `npm version --no-git-tag-version -- "$VERSION"` and `npm publish --access public --ignore-scripts` (matching the exact parameterized golden skeleton), and invokes `bash .github/scripts/npm-oidc-diagnose.sh @soleur/dsh` on failure. Leaves `jobs.publish` (`@soleur/opencode`) byte-identical.
4. **Zero-redirect DSH Format 1 plugin-market index (`plugins/soleur/scripts/dsh-market-index.ts` + `.github/workflows/deploy-docs.yml`)**: Pure Node 24/26 ESM script sharing `STABLE_RELEASE_RE` and `fetchNpmPackument` from `dsh-release-gate.ts`, generating and strictly validating DSH Format 1 JSON (`format: 1`, `publishTimestamp` integer Unix seconds bounded to `[1_000_000_000, 100_000_000_000)`, `versions.length >= 1` filtered to stable SemVer only, `source: { type: "npm" }`, `engines.dsh: ">=1.0.0"`). Invoked after `Build docs` in `deploy-docs.yml` (`--from-npm --out _site/dsh/index.json`) with `"npm Publish"` added to `deploy-docs.yml`'s `on.workflow_run.workflows` and `workflow_run` guarded to `main` or plugin `v*` release tags. Sends `Accept: application/json` + `Cache-Control: no-cache` with 3 bounded retries on 429/5xx/timeout: on HTTP `404` (unpublished pre-1.0) or HTTP `200` with only prerelease/bootstrap versions, exits `0` without creating `_site/dsh/` or writing a file; on non-`200`/non-`404` or schema error after retries, exits `1` fail-closed so a transient npm outage never wipes a live `https://soleur.ai/dsh/index.json`.
5. **Guards, Docs, Runbook, ADRs & C4**: Extend `npm-publish-oidc.test.sh` (structural multi-job OIDC + gate + diagnose battery), `dsh-check.ts`, and `segment-b-positioning-guard.test.ts` (`OFFSITE_STATIC_FILES` + `classify()` + `scanSite()` JSON branch for `dsh/index.json`); add `dsh-npm-package.test.ts`; update Technical-register developer docs (`packages/dsh-plugin/README.md`, `README.md`, `plugins/soleur/README.md`, `plugins/soleur/dsh/INSTRUCTIONS.md`), `npm-publish-trusted-publisher.md` (with ADR-357 Criteria #2–#4 pre-flight graduation checklist + exact `0.0.0-bootstrap` runbook), `ADR-357`, `ADR-310`, and `model.c4` + `model.likec4.json`.

## Technical Approach

### Architecture

```text
Version Bump and Release (paths + path_filter: plugins/soleur/, packages/opencode-plugin/, packages/dsh-plugin/, plugin.json)
   │
   ├──▶ npm-publish.yml
   │       ├── jobs.publish (UNCHANGED) ──▶ OIDC ──▶ npmjs.org/@soleur/opencode
   │       └── jobs.gate-dsh (permissions: { contents: read }, persist-credentials: false, timeout: 10m, Node 24)
   │              └─ dsh-release-gate.ts (3 retries, redirect: error, 16 MiB cap) ──▶ GET registry.npmjs.org/@deepseek-ai%2fdsh
   │                    ├─ <1.0.0 / prerelease ──▶ ready=false (exit 0, DSH_NPM_PUBLISH_GATE=hold-pre-1.0)
   │                    ├─ network/5xx/parse   ──▶ ready=false + exit 1 (DSH_NPM_PUBLISH_GATE=error; opencode unaffected)
   │                    └─ stable >=1.0.0      ──▶ ready=true (exit 0, DSH_NPM_PUBLISH_GATE=ready)
   │                                                  │
   │                                                  ▼
   │                                          jobs.publish-dsh (id-token: write, fetch-depth: 0, persist-credentials: false, timeout: 15m, Node 24, no env)
   │                                             ├─ node plugins/soleur/scripts/sync-dsh-package.ts ──▶ packages/dsh-plugin/dist/
   │                                             ├─ npm@11.21.1 + step working-directory + npm publish --access public --ignore-scripts
   │                                             └─ on failure: npm-oidc-diagnose.sh @soleur/dsh
   │
   └──▶ deploy-docs.yml (workflow_run: ["Version Bump and Release", "npm Publish"], guarded to main or plugin v* tags + same repo)
           ├─ npx @11ty/eleventy (offline under SOLEUR_DOCS_OFFLINE=1; zero npm calls)
           ├─ node plugins/soleur/scripts/dsh-market-index.ts --from-npm --out _site/dsh/index.json
           │     ├─ HTTP 404 or prerelease-only ──▶ exit 0, no dir/file written (zero 404 entries)
           │     ├─ HTTP 200 (stable >=1 ver)   ──▶ validated Format 1 JSON (O_EXCL+fsync+rename) ──▶ https://soleur.ai/dsh/index.json (HTTP 200, 0 redirects)
           │     └─ HTTP 5xx/timeout/invalid    ──▶ exit 1 after 3 retries + ::error:: + step summary (fail-closed; protects live index)
           └─ wrangler pages deploy _site (Cloudflare Pages apex)
```

### Component Contracts

All three new scripts (`dsh-release-gate.ts`, `sync-dsh-package.ts`, `dsh-market-index.ts`) follow `soleur:typescript-node`: pure Node 24/26 ESM, `node:` built-in prefixes, `import type` / inline `type`, explicit `.ts` relative extensions, named exports only, `readonly` properties on exported interfaces/unions, `erasableSyntaxOnly: true`, zero `any` / unexplained `as` casts (using `isPlainObject(v: unknown): v is Record<string, unknown>` after `JSON.parse`), TSDoc on all exported symbols, `new Error("...", { cause: err })` error wrapping, and safe `noUncheckedIndexedAccess`-clean main-module guard (`const entry = process.argv[1]; const isMain = typeof entry === "string" && resolve(entry) === resolve(import.meta.filename);`) with `void main().catch(...)` (zero top-level `await`).

1. **`plugins/soleur/scripts/dsh-release-gate.ts`**:
   - Exported `STABLE_RELEASE_RE = /^([1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/` and `MAX_PACKUMENT_BYTES = 16 * 1024 * 1024`.
   - Exported `sanitizeLogValue(value: string, maxLen = 200): string`: strips `/[\x00-\x1f\x7f\u0080-\u009f\u2028\u2029]/g` -> `" "` (escape-only Unicode separators per `cq-regex-unicode-separators-escape-only`), strips `::`, and truncates to `maxLen`. Applied to EVERY externally-derived string emitted to stdout, stderr, `::error::` annotations, or `$GITHUB_STEP_SUMMARY` (never emit raw HTTP response body bytes).
   - Exported structural DI types (zero `as` casts in tests):

     ```ts
     export interface FetchResponseLike {
       readonly status: number;
       readonly headers?: { get(name: string): string | null };
       text(): Promise<string>;
       readonly body?: {
         cancel(): Promise<unknown>;
         getReader?: () => { read(): Promise<{ readonly done: boolean; readonly value?: Uint8Array }>; cancel?(): Promise<unknown> };
       } | null;
     }
     export type FetchLike = (
       url: string,
       init?: {
         readonly headers?: Readonly<Record<string, string>>;
         readonly signal?: AbortSignal;
         readonly redirect?: "error";
       },
     ) => Promise<FetchResponseLike>;
     export interface FetchPackumentOptions {
       readonly fetchImpl?: FetchLike;
       readonly timeoutMs?: number;
       readonly maxAttempts?: number;
       readonly retryDelayMs?: number;
       readonly maxBytes?: number;
     }
     ```

   - Exported `isPlainObject(v: unknown): v is Record<string, unknown>`.
   - Exported `fetchNpmPackument(url: string, options?: FetchPackumentOptions)`: sends `Accept: application/json` + `Cache-Control: no-cache` + `redirect: "error"`, enforces `AbortSignal.timeout(timeoutMs)` (default `15_000`), checks `Content-Length` and reads via bounded streaming (`body.getReader()`, falling back to byte-length-checked `text()` for tiny test stubs) capped at `MAX_PACKUMENT_BYTES` (canceling on overflow), retries up to `maxAttempts` (default `3`, `retryDelayMs` injectable `0` in tests) on `429`/`5xx`/network timeout (draining/canceling `await res.body?.cancel()` on retryable responses), returns `{ readonly kind: "ok"; readonly body: unknown } | { readonly kind: "not-found" } | { readonly kind: "error"; readonly reason: string }`.
   - Exported `evaluateUpstreamVersion(rawVersion: unknown)`: validates `typeof rawVersion === "string" && rawVersion.length > 0 && rawVersion.length <= 128` against strict SemVer 2.0.0 syntax before classifying into `{ readonly kind: "ready"; readonly version: string } | { readonly kind: "hold-pre-1.0"; readonly version: string } | { readonly kind: "invalid"; readonly reason: string }` (non-SemVer strings like `"latest"`, `"v1.0.0"`, `""`, control chars MUST return `invalid`, never `hold-pre-1.0`; callers end switches with `const _exhaustive: never`).
   - Exported `fetchUpstreamDshVersion(options?)` and `runLiveGate(options?)`: hardcodes `https://registry.npmjs.org/@deepseek-ai%2fdsh` (never env-overridable), reads `dist-tags.latest`.
   - CLI modes:
     - `--check-version <ver>`: pure offline evaluation (no network); prints to **stdout** `DSH_NPM_PUBLISH_GATE=ready` or `DSH_NPM_PUBLISH_GATE=hold-pre-1.0` and exits `0`, or prints `DSH_NPM_PUBLISH_GATE=error reason=<sanitized>` to **stdout** and exits `1` on invalid input.
     - `--live [--github-output <path>]`: queries live npm registry. Opens `--github-output` (validated non-empty, NUL-free) via `openSync(path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)` (never `writeFileSync` truncation, refuses symlinks): appends a single `ready=false\n` before any hold/error/catch exit (including the `main().catch` fallback if not yet written), and appends `ready=true\n` + `upstream_version=<ver>\n` ONLY after re-checking `STABLE_RELEASE_RE.test(ver)` inside the writer. Prints to **stdout**:
       - `DSH_NPM_PUBLISH_GATE=ready upstream=@deepseek-ai/dsh@<ver> required=>=1.0.0-stable` (exit `0`),
       - `DSH_NPM_PUBLISH_GATE=hold-pre-1.0 upstream=@deepseek-ai/dsh@<sanitized-ver> required=>=1.0.0-stable` (exit `0`), or
       - `DSH_NPM_PUBLISH_GATE=error reason=<sanitized>` (mapping BOTH `fetchNpmPackument` `error` AND `evaluateUpstreamVersion` `invalid` to `DSH_NPM_PUBLISH_GATE=error`, plus `::error title=DSH release gate::DSH_NPM_PUBLISH_GATE=error reason=<sanitized>` when `GITHUB_ACTIONS === "true"`, exit `1`).

2. **`plugins/soleur/scripts/sync-dsh-package.ts`**:
   - Self-contained ~45-line `O_NOFOLLOW | O_NONBLOCK` `walkPayloadFiles` / `readPayloadFile` using `node:fs` + `node:path` (zero import from `install-opencode-adapter.ts`, passing `packages/dsh-plugin/tsconfig.json` cleanly and running directly on `node` without Bun). Fails closed (throws) if any required `DSH_PAYLOAD_DIRS` entry is missing, symlinked (`lstatSync`), or unreadable (never silently swallows `readdirSync` errors). Reads/compares raw `Buffer` (`Buffer.equals`) so binary assets can never silently corrupt via UTF-8 replacement.
   - Constants:
     - `DSH_PAYLOAD_DIRS = ["dsh", "skills", "agents", "commands", "hooks", "scripts", "lib", ".claude-plugin", "licenses"] as const`
     - `DSH_PAYLOAD_FILES = ["providers.lock.json", "LICENSE", "NOTICE"] as const`
     - `DSH_STAGED_FILES`: `["README.md", "LICENSE", "NOTICE", "licenses", "package.json", "index.ts", "cordis.patch.yml", "dsh", "skills", "agents", "commands", "hooks", "scripts", "lib", ".claude-plugin", "providers.lock.json"]`
   - Default staging output dir: `packages/dsh-plugin/dist` (gitignored, automatically excluded by 12+ repo scanners; overrideable via `--out-dir DIR`). Refuses symlinked `outDir` via `lstatSync`.
   - Generates static synchronous `index.ts` inside `outDir`:

     ```ts
     export { apply, inject, name, type CordisHostContext } from "./dsh/cordis-host.ts";
     ```

   - Reads `packages/dsh-plugin/package.json`, `README.md`, and `cordis.patch.yml` uniformly via `O_NOFOLLOW | O_NONBLOCK` (never mutating committed files).
   - Derives staged `outDir/package.json` from committed `packages/dsh-plugin/package.json` (narrowed via `isPlainObject`): deletes `"private"`, sets `"files": DSH_STAGED_FILES`, sets `"engines": { "node": ">=22.18.0", "dsh": ">=1.0.0" }`, validates `name === "@soleur/dsh"`, `license === "BUSL-1.1"`, `publishConfig.access === "public"`, `author === "Jikigai"`, exact `repository.url === "git+https://github.com/jikig-ai/soleur.git"`, ALL four dependency maps absent/empty (zero runtime/dev/peer/optional deps), and zero npm lifecycle hooks (`preinstall`/`install`/`postinstall`/`prepare`/`prepublishOnly`).
   - Copies `DSH_PAYLOAD_DIRS` and `DSH_PAYLOAD_FILES` from `plugins/soleur/` (refuses symlinks, writes target files via `O_NOFOLLOW` with explicit `fchmodSync(fd, entry.executable ? 0o755 : 0o644)`).
   - `--check` uses single-fd `openSync(full, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)` + `fstatSync(fd)` on `outDir` to compare **every** staged file by `Buffer.equals` AND bidirectional executable mode (`currentExec === entry.executable`) across root generated files (`index.ts`, `cordis.patch.yml`, `README.md`, `package.json`) and payload subtrees, and walks the **entire** `outDir` recursively so any stray root/nested file (including `.npmrc`) is flagged as `EXTRA:` and removed by `writePackage`.
   - `--clean` guards against `/`, `repoRoot`, or symlinked `outDir` via `lstatSync` before removing `packages/dsh-plugin/dist/`.

3. **`plugins/soleur/scripts/dsh-market-index.ts`**:
   - Imports `STABLE_RELEASE_RE`, `fetchNpmPackument`, `isPlainObject`, `sanitizeLogValue`, `type FetchLike`, and `type FetchPackumentOptions` from `./dsh-release-gate.ts`.
   - Exported `buildMarketIndex(pkgMeta, publishedVersions)`, `validateMarketIndex(doc: unknown)` (returning `{ readonly ok: true; readonly index: DshMarketIndex } | { readonly ok: false; readonly errors: readonly string[] }`), and `runMarketIndexFromNpm(options)`.
   - Enforces every upstream Format 1 invariant from `deepseek-ai/deepseek-harness/docs/user/guide/plugin-market.md`:
     - `format === 1`
     - `title`: non-empty string or plain object with non-empty string `en` and all values non-empty strings (`LocalizedText`)
     - `plugins`: non-empty array with unique `name`
     - Per plugin: `name === "@soleur/dsh"`, `title: "Soleur for DSH"`, `description` (nominative, trademark-safe, non-empty), `author: "Jikigai"`, `homepage: "https://soleur.ai"`, `repository: { url: "https://github.com/jikig-ai/soleur", directory: "packages/dsh-plugin" }`, `versions`: non-empty array sorted descending by SemVer (numeric major/minor/patch compare without `!`)
     - Per version: `version` exact stable SemVer (`STABLE_RELEASE_RE`, unique within plugin, non-deprecated, non-private, `isPlainObject(v.dsh) && isPlainObject(v.dsh.bundle)`), `publishTimestamp` positive safe integer **Unix seconds** (`Object.hasOwn(timeObj, version)` + `typeof rawTs === "string"` -> `Math.floor(Date.parse(rawTs) / 1000)`, failing closed if missing/unparseable, bounded strictly to `ts >= 1_000_000_000 && ts < 100_000_000_000` — rejects floats, NaN, and millisecond epochs like `1790476800123`), `source: { type: "npm" }`, `engines: { dsh: ">=1.0.0" }` validated against `/^[><=~^0-9A-Za-z. *|-]{1,64}$/` (zero control chars), and serialized JSON byte length `<= 10 * 1024 * 1024`.
   - Atomic write helper (`writeIndexAtomically(outPath, jsonText)`): checks `lstatSync` on parent dir (if existing) and target `outPath` (refusing symlinks), creates parent dir with `mkdirSync(parentDir, { recursive: true, mode: 0o755 })`, opens `join(parentDir, ".index.json.tmp-" + randomBytes(16).toString("hex"))` with `O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW` mode `0o644`, writes bytes, calls `fchmodSync(fd, 0o644)` + `fsyncSync(fd)` + `closeSync(fd)`, renames via `renameSync(tmpPath, outPath)`, and unlinks `tmpPath` in `catch` (best-effort) so a failed write NEVER leaves a `.tmp` file inside `_site/dsh/`.
   - CLI `--from-npm --out <path>` (hardcoded `https://registry.npmjs.org/@soleur%2fdsh`, 3 bounded retries via `fetchNpmPackument`):
     - HTTP `404` -> prints `DSH_MARKET_INDEX=skipped-unpublished` to stdout (+ appends 1-line status to `$GITHUB_STEP_SUMMARY` if set), does NOT call `mkdirSync(dirname(outPath))` and writes NO file, exits `0`.
     - HTTP `200` -> iterates `Object.entries(packument.versions)` (never `Object.keys(packument.time)`), filters to non-deprecated stable SemVer versions (`STABLE_RELEASE_RE`, excluding `0.0.0-bootstrap`/prereleases) with `isPlainObject(v.dsh) && isPlainObject(v.dsh.bundle)`. If 0 eligible stable versions exist (e.g., during an `OP-1` `0.0.0-bootstrap` seed), prints `DSH_MARKET_INDEX=skipped-no-eligible-versions` to stdout (+ `$GITHUB_STEP_SUMMARY`), writes NO file, exits `0`. Otherwise parses `packument.time[version]` into integer Unix seconds (fail closed if missing/invalid), builds + self-validates Format 1 JSON, calls `writeIndexAtomically`, prints `DSH_MARKET_INDEX=written versions=<N>` to stdout (+ `$GITHUB_STEP_SUMMARY`), exits `0`.
     - Any non-`200`/non-`404` status after retries, timeout, network error, or schema error -> prints `DSH_MARKET_INDEX=error reason=<sanitized>` to stdout (+ `::error title=DSH market index::DSH_MARKET_INDEX=error reason=<sanitized>` when `GITHUB_ACTIONS === "true"` + `$GITHUB_STEP_SUMMARY` row) and exits `1`.

4. **`.github/scripts/npm-oidc-diagnose.sh`**:
   - Keeps `PACKAGE="@soleur/opencode"` verbatim at column 0 (preserves `npm-publish-oidc.test.sh` Guard 2 parity `sed`).
   - Places the closed positional argument validation **after** `RUNBOOK_NOTE="Runbook: $RUNBOOK"` (so `verdict`, `say`, `annotate`, and `$RUNBOOK_NOTE` are all defined) and **before** the `ACTIONS_ID_TOKEN_REQUEST_URL` check, deriving `JOB_NAME` strictly inside the closed `case` (never echoing `$1`), rejecting `$# > 1` as well as any unlisted `$1`:

     ```bash
     JOB_NAME="jobs.publish"
     if (( $# > 1 )); then
       verdict registry-error
       say detail "too many arguments; closed allowlist is @soleur/opencode or @soleur/dsh"
       annotate "Unsupported arguments passed to npm-oidc-diagnose.sh. $RUNBOOK_NOTE"
       exit 0
     fi
     case "${1:-}" in
       ""|"@soleur/opencode") ;;
       "@soleur/dsh")
         PACKAGE="@soleur/dsh"
         JOB_NAME="jobs.publish-dsh"
         ;;
       *)
         verdict registry-error
         say detail "unsupported package argument; closed allowlist is @soleur/opencode or @soleur/dsh"
         annotate "Unsupported package argument passed to npm-oidc-diagnose.sh. $RUNBOOK_NOTE"
         exit 0
         ;;
     esac
     ```

   - Updates the `id-token-missing` annotation to reference `"${JOB_NAME}.permissions"`.
   - Never env-overridable; `jobs.publish` continues calling `bash .github/scripts/npm-oidc-diagnose.sh` with 0 args; `jobs.publish-dsh` calls `bash .github/scripts/npm-oidc-diagnose.sh @soleur/dsh`.

5. **`.github/workflows/npm-publish.yml`**:
   - `jobs.publish` remains **100% unchanged**.
   - Adds `jobs.gate-dsh` (exact same `if:` event filter as `jobs.publish`, `runs-on: ubuntu-latest`, `timeout-minutes: 10`, `permissions: { contents: read }` — explicitly zero `id-token` and zero write scopes — `outputs: { ready: ${{ steps.gate.outputs.ready }}, upstream_version: ${{ steps.gate.outputs.upstream_version }} }`, checkout with `persist-credentials: false` + `setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020` `node-version: '24'` + `node plugins/soleur/scripts/dsh-release-gate.ts --live --github-output "$GITHUB_OUTPUT"`).
   - Adds `jobs.publish-dsh` (`needs: gate-dsh`, `if: needs.gate-dsh.outputs.ready == 'true'`, `runs-on: ubuntu-latest`, `timeout-minutes: 15`, `permissions: { contents: read, id-token: write }`, no `environment:`, checkout with `fetch-depth: 0` AND `persist-credentials: false` + `setup-node` `'24'` + `node plugins/soleur/scripts/sync-dsh-package.ts` + `npm install -g npm@11.21.1` + publish step `id: publish_dsh` with step-level `working-directory: packages/dsh-plugin/dist` (never job-level `defaults.run.working-directory`) and exact parameterized golden control-flow skeleton targeting `@soleur/dsh@$VERSION` with `npm version --no-git-tag-version -- "$VERSION"` + diagnose step `if: failure() && steps.publish_dsh.outcome == 'failure'` running `bash .github/scripts/npm-oidc-diagnose.sh @soleur/dsh`).

6. **`.github/workflows/deploy-docs.yml`**:
   - Updates `on.workflow_run.workflows` to `["Version Bump and Release", "npm Publish"]`.
   - Tightens `jobs.deploy.if` on `workflow_run` so neither fork runs, non-main `workflow_dispatch` runs, nor `web-v*`/`zot-*`/`vinngest-*` release runs fire a production Pages deploy:

     ```yaml
     if: >-
       (github.event_name != 'workflow_run' ||
        (github.event.workflow_run.conclusion == 'success' &&
         github.event.workflow_run.head_repository.full_name == github.repository &&
         (github.event.workflow_run.head_branch == 'main' ||
          (github.event.workflow_run.event == 'release' &&
           startsWith(github.event.workflow_run.head_branch, 'v') &&
           !startsWith(github.event.workflow_run.head_branch, 'vinngest-') &&
           !startsWith(github.event.workflow_run.head_branch, 'web-') &&
           !startsWith(github.event.workflow_run.head_branch, 'zot-'))))) &&
       github.ref == 'refs/heads/main'
     ```

   - Adds step immediately after `Build docs` (before `Validate SEO` / `Canonical-host gate`):

     ```yaml
     - name: Generate DSH plugin-market index (if @soleur/dsh is published on npm)
       run: node plugins/soleur/scripts/dsh-market-index.ts --from-npm --out _site/dsh/index.json
     ```

7. **NFR Impact Assessment (`knowledge-base/engineering/architecture/nfr-register.md`)**:
   - `NFR-011` (Automated Functional Testability): Extended with `dsh-npm-package.test.ts` + expanded `npm-publish-oidc.test.sh` structural mutation battery.
   - `NFR-015` (Documentation of Internal Services): Updated ADRs (`ADR-357`, `ADR-310`), runbook, C4 model, and package READMEs.
   - `NFR-016` / `NFR-035` / `NFR-036` (Continuous Automated Delivery, Semantic Versioning, Immutable Releases): Extended to `@soleur/dsh` gated on upstream `>= 1.0.0`, reusing git tag semver derivation and immutable npm releases.
   - `NFR-026` (Encryption In-Transit): All new registry reads/publishes run over HTTPS with TLS cert verification ON (see `## Encryption Posture`).
   - `NFR-034` (Stable Dependency Versioning): Exact `npm@11.21.1` pin reused, zero runtime dependencies in `@soleur/dsh`, `packages/dsh-plugin/package-lock.json` preserved (`MIN_LOCKS = 7`).

## Files to Create

- `plugins/soleur/scripts/dsh-release-gate.ts`
- `plugins/soleur/scripts/sync-dsh-package.ts`
- `plugins/soleur/scripts/dsh-market-index.ts`
- `plugins/soleur/test/dsh-npm-package.test.ts`

## Files to Edit

- `.github/workflows/npm-publish.yml`
- `.github/scripts/npm-oidc-diagnose.sh`
- `.github/workflows/version-bump-and-release.yml`
- `.github/workflows/deploy-docs.yml`
- `.gitignore`
- `packages/dsh-plugin/package.json`
- `packages/dsh-plugin/tsconfig.json`
- `packages/dsh-plugin/README.md`
- `plugins/soleur/scripts/dsh-check.ts`
- `plugins/soleur/test/npm-publish-oidc.test.sh`
- `plugins/soleur/test/segment-b-positioning-guard.test.ts`
- `scripts/lib/test-affected-paths.sh`
- `plugins/soleur/dsh/INSTRUCTIONS.md`
- `README.md`
- `plugins/soleur/README.md`
- `knowledge-base/engineering/operations/runbooks/npm-publish-trusted-publisher.md`
- `knowledge-base/engineering/architecture/decisions/ADR-357-add-a-dsh-plugin-adapter.md`
- `knowledge-base/engineering/architecture/decisions/ADR-310-npm-publish-oidc-trusted-publishing.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json`

## Open Code-Review Overlap

1 open code-review issue mentions a file in `## Files to Edit`:

- `#2965` (*review: evaluate build-time critical-CSS extractor for Eleventy docs*, deferred from `#2960`) mentions `.github/workflows/deploy-docs.yml` — **Acknowledge**: unrelated to this PR (critical-CSS HTML extraction vs our single post-build JSON generator step for `_site/dsh/index.json`); `#2965` remains open for its own cycle.

## Implementation Phases

### Phase 1: Package Metadata, `.gitignore`, Pure-Node Staging Script & Offline Checks

- **Tasks:**
  1. Update `.gitignore` to ignore `packages/dsh-plugin/dist/` (already in `SKIP_DIRS`/`skip` across 12+ repo-wide filesystem scanners, including `adhoc-npm-install-pin-table.test.ts` and `assert-dependabot-drain.py`).
  2. Update `packages/dsh-plugin/package.json` keeping `"private": true` and `"engines": { "node": ">=22.18.0", "dsh": "0.3.0-rc.5" }` (preserving `package-lock.json` parity with `assert-dependabot-drain.py`), and adding `"publishConfig": { "access": "public" }`, `"author": "Jikigai"`, `"homepage": "https://soleur.ai"`, `"repository": { "type": "git", "url": "git+https://github.com/jikig-ai/soleur.git", "directory": "packages/dsh-plugin" }`, and brand-neutral `"keywords": ["dsh", "dsh-plugin", "cordis", "soleur", "ai-agents", "ai-cto", "ai-engineering"]`.
  3. Create pure Node 24/26 ESM `plugins/soleur/scripts/sync-dsh-package.ts` (staging `packages/dsh-plugin/dist/` with canonical payload + `LICENSE` + `NOTICE` + `licenses/` + static `./dsh/cordis-host.ts` `index.ts` + public staged `package.json` with `engines.dsh: ">=1.0.0"`, self-contained `O_NOFOLLOW | O_NONBLOCK` walker, supporting `--check`, `--clean`, `--out-dir`, `--repo-root`).
  4. Update `plugins/soleur/scripts/dsh-check.ts` Check 4 to replace unguarded `as Record<string, unknown>` casts with `isPlainObject`, assert `"private": true` on committed manifest AND validate `"publishConfig.access === 'public'"`, exact `"repository"` URL/directory, `"author"`, and zero `"DeepSeek Harness"` in `name`/`keywords`.
  5. Update `packages/dsh-plugin/tsconfig.json` `include` with **individual explicit string entries** (never brace globs): `"../../plugins/soleur/scripts/dsh-release-gate.ts"`, `"../../plugins/soleur/scripts/sync-dsh-package.ts"`, `"../../plugins/soleur/scripts/dsh-market-index.ts"`.
- **Verification:** `bun plugins/soleur/scripts/dsh-check.ts` prints `dsh-adapter: ok`; `./apps/web-platform/node_modules/.bin/tsc --noEmit -p packages/dsh-plugin/tsconfig.json` exits `0`.

### Phase 2: Release Gate & DSH Plugin-Market Format 1 Generator

- **Tasks:**
  1. Create pure Node 24/26 ESM `plugins/soleur/scripts/dsh-release-gate.ts` (exporting `STABLE_RELEASE_RE`, `FetchLike`, `isPlainObject`, `fetchNpmPackument`, `evaluateUpstreamVersion`, `fetchUpstreamDshVersion`, `runLiveGate`, with 3 bounded retries + `res.body?.cancel()`, `--check-version`, `--live --github-output`, `appendFileSync` fail-closed `ready=false`, narrowed `process.argv[1]` + `void main().catch(...)`).
  2. Create pure Node 24/26 ESM `plugins/soleur/scripts/dsh-market-index.ts` (importing `STABLE_RELEASE_RE`, `fetchNpmPackument`, `isPlainObject`, `type FetchLike` from `./dsh-release-gate.ts`; exporting `buildMarketIndex`, `validateMarketIndex`, `runMarketIndexFromNpm`, enforcing upstream Format 1 spec with Unix-seconds bound `< 100_000_000_000`, stable-SemVer filter, same-dir atomic rename, no `mkdirSync` on 404).
  3. Create `plugins/soleur/test/dsh-npm-package.test.ts` covering:
     - `dsh-release-gate.ts` mutation matrix (`0.4.0-rc.1`, `0.9.9`, `1.0.0-rc.1`, `1.0.0-alpha.1`, `1.0.0+build.1`, `1.0.0`, `2.3.4`, malformed/empty/minified JSON, HTTP 503/429 retry exhaustion, `$GITHUB_OUTPUT` `appendFileSync` preservation + fail-closed `ready=false`).
     - `sync-dsh-package.ts` hermetic `mkdtempSync` materialization: zero drift across all root generated files + payload subtrees, `+x` (`0755`) preservation on hook/script files, `LICENSE`/`NOTICE`/`licenses/` presence, `DSH_PRIVACY_WARNING` / `emitPrivacyWarningOnce` intact, staged `index.ts` has zero `../../` escapes, staged `package.json` omits `private` and sets `engines.dsh === ">=1.0.0"`, `resolvePluginRoot({}, join(tempDist, "dsh"))` resolves to `realpathSync(tempDist)`, pnpm symlink fixture (`node_modules/@soleur/dsh -> node_modules/.pnpm/@soleur+dsh@3.480.0/node_modules/@soleur/dsh`) succeeds for both `resolvePluginRoot` and `loadCanonicalAuthority` while symlinked `.claude-plugin/plugin.json` or `hooks/*.sh` fail closed, stray root `.npmrc` detected as `EXTRA:`, and `npm pack --dry-run --json` stdout `files[].path` explicitly contains `index.ts`, `cordis.patch.yml`, `dsh/cordis-host.ts`, `dsh/plugin.ts`, `.claude-plugin/plugin.json`, `.claude-plugin/agents.manifest.json`, `LICENSE`, `NOTICE`, `licenses/Apache-2.0.txt`, `licenses/MPL-2.0.txt`, and `hooks/destructive-command-guard.sh` (including a fixture with a parent `.gitignore` ignoring `dist/`).
     - `dsh-market-index.ts` Format 1 schema validator & `--from-npm` tests: HTTP 404 skips cleanly without creating parent directory or writing a file, HTTP 200 with prerelease-only (`0.0.0-bootstrap`) skips cleanly, HTTP 200 with stable versions writes valid Format 1 JSON with integer Unix-second `publishTimestamp` sorted descending (sending `Accept: application/json` + `Cache-Control: no-cache`, atomic same-dir rename), HTTP 500/timeout/empty-versions/float-or-ms-timestamp/invalid-source/minified-packument fail closed after bounded retries.
- **Verification:** `bun test plugins/soleur/test/dsh-npm-package.test.ts plugins/soleur/test/dsh-plugin.test.ts` green; `node plugins/soleur/scripts/dsh-release-gate.ts --check-version 0.4.0-rc.1` prints `DSH_NPM_PUBLISH_GATE=hold-pre-1.0`.

### Phase 3: CI Workflows, OIDC Diagnostic & Guard Batteries

- **Tasks:**
  1. Update `.github/scripts/npm-oidc-diagnose.sh` with the closed 2-package positional allowlist (`PACKAGE="@soleur/opencode"` at column 0, `$# > 1` guard + `case` placed after `RUNBOOK_NOTE`, `@soleur/dsh` opt-in indented, unknown arg fail-closed, job-aware `id-token-missing` annotation).
  2. Update `.github/workflows/npm-publish.yml` to add `jobs.gate-dsh` (`permissions: { contents: read }`, `persist-credentials: false`, `node-version: '24'`) and `jobs.publish-dsh` (`needs: gate-dsh`, `if: needs.gate-dsh.outputs.ready == 'true'`, `permissions: { contents: read, id-token: write }`, `fetch-depth: 0`, `node-version: '24'`, `node plugins/soleur/scripts/sync-dsh-package.ts`, `npm@11.21.1`, step-level `working-directory: packages/dsh-plugin/dist`, `npm version --no-git-tag-version -- "$VERSION"`, OIDC publish, `bash .github/scripts/npm-oidc-diagnose.sh @soleur/dsh`), leaving `jobs.publish` untouched.
  3. Update `.github/workflows/version-bump-and-release.yml` to add `'packages/dsh-plugin/**'` to `on.push.paths` AND update `jobs.release.with.path_filter` to `"plugins/soleur/ packages/opencode-plugin/ packages/dsh-plugin/ plugin.json"` so `packages/dsh-plugin/**`-only PRs actually bump and release.
  4. Update `.github/workflows/deploy-docs.yml` to add `"npm Publish"` to `on.workflow_run.workflows`, tighten `jobs.deploy.if` on `workflow_run` to `main` or plugin `v*` tags (excluding `web-v*`/`zot-*`/`vinngest-*`), and add the post-build `node plugins/soleur/scripts/dsh-market-index.ts --from-npm --out _site/dsh/index.json` step.
  5. Extend `plugins/soleur/test/npm-publish-oidc.test.sh` structurally: discover ALL publish jobs in `npm-publish.yml` AND assert exact membership `{"publish", "publish-dsh"}` (failing if either is missing or a third unguarded publish job is added); assert `jobs.publish-dsh` has no write permissions beyond `id-token: write`; derive `.npmrc` scan paths structurally from every publish step's `working-directory` + parent dir + repo root; enforce `no-cred-wiring` across ALL jobs and assert zero non-publish jobs hold `id-token: write` or write permissions; pin `jobs.gate-dsh.if == jobs.publish.if` (normalized whitespace, with a mutation dropping `head_branch == 'main'`), assert full `gate-dsh` -> `publish-dsh` wiring (`permissions == {"contents": "read"}`, `persist-credentials: false`, `dsh-release-gate.ts --live --github-output "$GITHUB_OUTPUT"`, `outputs.ready`, `needs: gate-dsh`, `if:` conjunct set, `fetch-depth: 0`, `sync-dsh-package.ts` before `npm publish`, parameterized golden skeleton, exact per-job diagnose command); place `.npmrc` mutation fixtures under `$SANDBOX/<case>/.github/workflows/npm-publish.yml` with sibling `packages/dsh-plugin/[dist/].npmrc`; add a `DIAG_ARGS` positional-arg seam in `run_diag()`, run `@soleur/dsh` + extra-arg/hostile-arg + job-specific `id-token-missing` checks inside `diag_battery()`, add a `no-pkg-allowlist` mutant + indented `@soleur/dsh` `package.json` parity check, and raise both `_ctl_runs` and the assertion count floor.
  6. Update `scripts/lib/test-affected-paths.sh` to add `"packages/dsh-plugin/package.json"` to `AFFECTED_PLUGINS_SOLEUR_TEST_NPM_PUBLISH_OIDC_TEST_SH_PATHS` and `"packages/dsh-plugin/"` to `AFFECTED_PLUGINS_SOLEUR_PATHS`.
  7. Update `plugins/soleur/test/segment-b-positioning-guard.test.ts` to add `packages/dsh-plugin/package.json` and `packages/dsh-plugin/README.md` to `OFFSITE_STATIC_FILES` AND seed both in `seedCleanRoot(dir)` (+ mutation tests), classify exact `rel === "dsh/index.json"` (never `*.json`) as `kind: "scanned"` in `classify()`, AND add an explicit `if (f.rel === "dsh/index.json")` branch in `scanSite()` that parses JSON inside `try/catch` (emitting a violation on invalid JSON), walks string values via `walkJson`, and runs BOTH `scanSentences(..., { claims: true, caasAny: true })` AND `OFFSITE_AI_ORG` (plus clean + mutated fixture tests).
- **Verification:** `bash plugins/soleur/test/npm-publish-oidc.test.sh` (`NPM_PUBLISH_OIDC_SUITE=PASS`), `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts`, `cd apps/web-platform && ./node_modules/.bin/vitest run test/adhoc-npm-install-pin-table.test.ts`, `bash apps/web-platform/infra/pr5-anchor-integrity.test.sh`, `bash apps/web-platform/infra/www-apex-canonicalizer.test.sh`, `bash plugins/soleur/test/merge-effect-class-parity.test.sh`, `python3 scripts/assert-dependabot-drain.py`.

### Phase 4: Developer Docs, Runbook, ADRs & C4 Architecture

- **Tasks:**
  1. Update `packages/dsh-plugin/README.md`, `plugins/soleur/dsh/INSTRUCTIONS.md`, `README.md`, and `plugins/soleur/README.md` in Technical register: keep `--patch` as today's active install path, document `dsh plugin --profile web add @soleur/dsh` (`pnpm` prerequisite), `node plugins/soleur/scripts/sync-dsh-package.ts --clean` for local pack testing, and `https://soleur.ai/dsh/index.json` clearly marked as gated on upstream `@deepseek-ai/dsh >= 1.0.0`, and preserve all Developer Preview, Privacy/Session-Log Egress, BSL-1.1 vs MIT, and Trademark notices.
  2. Update `knowledge-base/engineering/operations/runbooks/npm-publish-trusted-publisher.md` to document:
     - `@soleur/dsh` OIDC trusted-publisher bootstrap (`npm trust github @soleur/dsh --file npm-publish.yml --repo jikig-ai/soleur --allow-publish`, `npm trust list @soleur/dsh`),
     - exact two-branch first-publish sequence (try `npm trust github` directly first; ONLY IF npm rejects package-not-found, stage `packages/dsh-plugin/dist/`, bump to `0.0.0-bootstrap`, `npm publish --access public --tag bootstrap --ignore-scripts`, bind `npm trust github`, immediately dispatch `gh workflow run npm-publish.yml --ref main` within npm's 2-day window, `npm deprecate @soleur/dsh@0.0.0-bootstrap`, and `--clean` — never manually publish the current `vX.Y.Z` tag),
     - scoping autonomous-session `#11633` comments strictly to `@soleur/opencode` (never spamming `#11633` on `@soleur/dsh` failures),
     - per-job `gh run view --job` log inspection for multi-job `npm-publish.yml`,
     - `DSH_NPM_PUBLISH_GATE=` verdicts and the expected red-`publish-dsh` holding window between `1.0.0` (1st release) and Criterion #2 (`>= 2` consecutive stable releases),
     - the **ADR-357 Criteria #2–#4 Pre-Flight Graduation Checklist** (including a pre-flight smoke check of the staged `packages/dsh-plugin/dist/` bundle against real `@deepseek-ai/dsh >= 1.0.0`).
  3. Amend `knowledge-base/engineering/architecture/decisions/ADR-357-add-a-dsh-plugin-adapter.md` and `knowledge-base/engineering/architecture/decisions/ADR-310-npm-publish-oidc-trusted-publishing.md` (clarifying `@soleur/opencode` is `accepted` while `@soleur/dsh` stays `gated-pre-1.0` until `OP-1`).
  4. Update `knowledge-base/engineering/architecture/diagrams/model.c4` (`npmRegistry`, `github -> npmRegistry` covering both `npm-publish.yml` and `deploy-docs.yml`'s fail-closed packument read, `cloudflare` / `github -> cloudflare` Pages `/dsh/index.json` delivery, and `dsh` descriptions) and regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh`.
- **Verification:** `bash plugins/soleur/test/c4-count-parity.test.sh`, `cd apps/web-platform && ./node_modules/.bin/vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts`, `./apps/web-platform/node_modules/.bin/tsc --noEmit -p packages/dsh-plugin/tsconfig.json`, `bun plugins/soleur/scripts/dsh-check.ts`, and affected test suites.

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| Separate `.github/workflows/npm-publish-dsh.yml` workflow | Duplicates triggers, OIDC guard suite, `adhoc-npm-install-pin-table.test.ts`, `merge-effect-class.ci-only.tsv`, and `component-map.md` rows; sibling jobs in `npm-publish.yml` isolate failures with zero registry duplication (CTO T1). |
| Top-level `await` conditional import in `packages/dsh-plugin/index.ts` + gitignored subtrees | Turns `index.ts` into an async ESM module (breaks sync loaders), ships dead `../../plugins/soleur/` escape paths in published tarballs, and shadows live edits locally (CTO T2). |
| Bespoke `.npm-dist/` directory instead of `dist/` | Forces edits to `adhoc-npm-install-pin-table.test.ts` and `assert-dependabot-drain.py` and misses 10 other repo scanners that already skip `dist/` (Plan Review simplicity cut). |
| GitHub Releases asset (`releases/latest/download/dsh-plugin-market-index.json`) | Returns HTTP 302 redirects, explicitly rejected by upstream `deepseek-ai/deepseek-harness/docs/user/guide/plugin-market.md` (CTO T5 revised). |
| Installing and running unpinned `@deepseek-ai/dsh >= 1.0.0` canary inside `npm-publish.yml` | Violates `adhoc-npm-install-pin-table.test.ts`, executes unreviewed upstream code on release runners, and still cannot satisfy ADR-357 Criteria #2–#4 (CTO P2). |
| Scheduled cron polling npm daily for `@deepseek-ai/dsh@1.0.0` | Burns runner minutes and causes recurring red runs post-1.0 before interactive 2FA OIDC setup; `npm-publish.yml` already triggers on every Soleur release and `workflow_dispatch` (CTO T3). |

*(No code deliverables are deferred to a new tracking issue; post-1.0 interactive 2FA `npm trust github @soleur/dsh` bootstrap is recorded as operator-only `OP-1` in `decision-challenges.md` and `npm-publish-trusted-publisher.md`.)*

## Architecture Decision (ADR/C4)

### ADR

- **Amend `ADR-357`** (`knowledge-base/engineering/architecture/decisions/ADR-357-add-a-dsh-plugin-adapter.md`): Add an Amendment section recording the automated `@deepseek-ai/dsh >= 1.0.0` publish gate (`jobs.gate-dsh` + `dsh-release-gate.ts`), `dist/` staged tarball materialization (`sync-dsh-package.ts`), and zero-redirect Format 1 market index (`https://soleur.ai/dsh/index.json` via `deploy-docs.yml`), while explicitly preserving the **Developer Preview** badge and all four graduation criteria until upstream 1.0 + canary graduation + maintainer OIDC bootstrap.
- **Amend `ADR-310`** (`knowledge-base/engineering/architecture/decisions/ADR-310-npm-publish-oidc-trusted-publishing.md`): Add an Amendment section recording `jobs.publish-dsh` for `@soleur/dsh` sharing `npm-publish.yml` OIDC trusted publishing and the closed 2-package positional allowlist in `.github/scripts/npm-oidc-diagnose.sh` (clarifying `@soleur/opencode` is `accepted` while `@soleur/dsh` stays `gated-pre-1.0` until `OP-1`).

### C4 Views

Read all three canonical files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS).

- **External actors checked**: `founder` (already modeled), `publicReader` (already modeled). No new external human actor introduced.
- **External systems checked**: `dsh` (`#external`, already modeled and included in `context` and `containers` views), `npmRegistry` (`#external`, already modeled and included in `context` and `containers` views), `github` (already modeled), `cloudflare` (Cloudflare Pages `soleur.ai`, already modeled). No new external system introduced.
- **Containers & relationships updated in `model.c4`**:
  - `npmRegistry` description: extend to note `@soleur/dsh` joins `@soleur/opencode` on `npm-publish.yml` OIDC trusted publishing once upstream `@deepseek-ai/dsh` reaches stable `>= 1.0.0`.
  - `github -> npmRegistry` edge description: record `jobs.gate-dsh` (`@deepseek-ai/dsh >= 1.0.0` gate), `jobs.publish-dsh` (`@soleur/dsh` OIDC trusted publishing, closed 2-package diagnostic allowlist), AND `deploy-docs.yml`'s fail-closed packument read (`registry.npmjs.org/@soleur%2fdsh`, alongside existing `npm ci` + `wrangler@4.124.0` npm dependency).
  - `cloudflare` / `github -> cloudflare` Pages description: note `deploy-docs.yml` triggers on `workflow_run: ["Version Bump and Release", "npm Publish"]` and serves `https://soleur.ai/dsh/index.json` (HTTP 200, zero redirects) once `@soleur/dsh` has published stable versions.
  - `dsh` description: note gated `@soleur/dsh` npm tarball staging and zero-redirect Format 1 plugin-market index at `https://soleur.ai/dsh/index.json` (while preserving Developer Preview status).
  - `views.c4` and `spec.c4`: no new elements or views required; existing `context` and `containers` views already include `dsh`, `github`, `npmRegistry`, and `cloudflare`.
  - Regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh` and re-run `c4-count-parity.test.sh`, `c4-code-syntax.test.ts`, and `c4-render.test.ts`.

### Sequencing

Amendments to `ADR-357`, `ADR-310`, and `model.c4` + `model.likec4.json` ship atomically in this PR. Status of `@soleur/dsh` remains Developer Preview / gated-pre-1.0 until the first post-1.0 green publish and ADR-357 Criteria #1–#4 are observed.

## User-Brand Impact

- **If this lands broken, the user experiences:** A developer running `dsh plugin --profile web add @soleur/dsh` (once published at DSH `>= 1.0.0`) installs a tarball whose `index.ts` throws `ERR_MODULE_NOT_FOUND` on `../../plugins/soleur/dsh/cordis-host.ts` or fails to load canonical Bash/credential/review guards (`AUTHORITY_INVALID`), OR a broken pre-1.0 gate publishes an unverified preview package prematurely onto npmjs.com, OR `deploy-docs.yml` publishes a broken/404 `https://soleur.ai/dsh/index.json` or breaks `@soleur/opencode` publishing.
- **If this leaks, the user's [data / workflow / money] is exposed via:** (1) An npm package missing `LICENSE`/`NOTICE`/`DSH_PRIVACY_WARNING` or shipping broken fail-closed guards exposes developers running DSH on proprietary/EU repos to silent destructive/credential execution or undisclosed DeepSeek session-log upload; (2) a misconfigured CI publish job carrying a long-lived `NPM_TOKEN` or weak OIDC guard exposes the `@soleur` npm scope to unauthorized package publication.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Carries forward unchanged from `ADR-357` and the 2026-12-27 DSH brainstorm (`#5175`): a broken public npm package or bypassed safety guard under `@soleur/dsh` compromises the very first developer who installs it and damages public brand trust immediately, warranting CPO sign-off (obtained in `## Domain Review`) and review-time `soleur:engineering:review:user-impact-reviewer` + `security-sentinel`.

## Observability

```yaml
liveness_signal:
  what: "GitHub Actions npm-publish.yml jobs.gate-dsh (DSH_NPM_PUBLISH_GATE=hold-pre-1.0|ready) + jobs.publish-dsh (NPM_OIDC_VERDICT=) + deploy-docs.yml DSH_MARKET_INDEX=skipped-unpublished|skipped-no-eligible-versions|written"
  cadence: "per-release (every Version Bump and Release completion, GitHub Release publication, or workflow_dispatch on main)"
  alert_target: "GitHub Actions workflow failure notification on main (loud-by-construction per ADR-310; jobs.publish for @soleur/opencode remains independent)"
  configured_in: ".github/workflows/npm-publish.yml (jobs.gate-dsh, jobs.publish-dsh) and .github/workflows/deploy-docs.yml"

error_reporting:
  destination: "GitHub Actions job logs, step error annotations (`::error title=npm trusted publisher::`), and structured stdout markers (`DSH_NPM_PUBLISH_GATE=`, `NPM_OIDC_VERDICT=`, `DSH_MARKET_INDEX=`)"
  fail_loud: "jobs.gate-dsh exits 1 after 3 retries on npm registry 5xx/timeout/parse failure (appending ready=false); jobs.publish-dsh exits 1 on publish failure and emits NPM_OIDC_VERDICT= with remediation; deploy-docs.yml exits 1 after 3 retries on non-200/404 packument failure or Format 1 schema error"

failure_modes:
  - mode: "Upstream @deepseek-ai/dsh registry query fails (5xx, 429, timeout, redirect, >16 MiB, malformed JSON)"
    detection: "Layer 6 workflow run log (`DSH_NPM_PUBLISH_GATE=error reason=<sanitized>` on stdout) + `::error title=DSH release gate::` annotation; exits 1 after 3 retries (`ready=false` appended via O_NOFOLLOW)"
    alert_route: "Layer 6 GitHub Actions workflow failure notification on npm-publish.yml (jobs.publish for @soleur/opencode stays green)"
  - mode: "Upstream @deepseek-ai/dsh reaches >= 1.0.0 before @soleur/dsh OIDC trusted-publisher entry is created"
    detection: "Layer 6 workflow run log (`NPM_OIDC_VERDICT=trusted-publisher-missing-or-mismatched` from `npm-oidc-diagnose.sh @soleur/dsh`) + `::error title=npm trusted publisher::` annotation + exact `npm trust github` command"
    alert_route: "Layer 6 GitHub Actions workflow failure notification on npm-publish.yml pointing to knowledge-base/engineering/operations/runbooks/npm-publish-trusted-publisher.md"
  - mode: "Staged dist/ payload drifts from canonical plugins/soleur/ or drops LICENSE/NOTICE/+x bits"
    detection: "Layer 6 workflow run log (`sync-dsh-package.ts` exits 1 with MISSING/DRIFT/EXTRA diagnostics before `npm publish` executes)"
    alert_route: "Layer 6 CI test suite (`dsh-npm-package.test.ts`) pre-merge and `jobs.publish-dsh` failure notification pre-publish"
  - mode: "Transient npm outage during deploy-docs.yml risks wiping live https://soleur.ai/dsh/index.json"
    detection: "Layer 6 workflow run log (`DSH_MARKET_INDEX=error reason=<sanitized>` on stdout) + `::error title=DSH market index::` annotation + `$GITHUB_STEP_SUMMARY` status row; exits 1 after 3 retries before `wrangler pages deploy` runs"
    alert_route: "Layer 6 GitHub Actions workflow failure notification on deploy-docs.yml (previous live Cloudflare Pages deployment stays active)"

logs:
  where: "GitHub Actions run logs for npm-publish.yml and deploy-docs.yml (readable via `gh run view <id> --log`)"
  retention: "90 days (GitHub Actions repository default)"

discoverability_test:
  command: "node plugins/soleur/scripts/dsh-release-gate.ts --check-version 0.4.0-rc.1"
  expected_output: "DSH_NPM_PUBLISH_GATE=hold-pre-1.0"
```

## Encryption Posture

```yaml
# No new persistent at_rest stores introduced; packages/dsh-plugin/dist/ is an ephemeral
# runner/gitignored build directory and _site/dsh/index.json is a public static asset on
# existing Cloudflare Pages (ADR-194).
at_rest: []
in_transit:
  - connection: "GitHub Actions runner (npm-publish.yml / deploy-docs.yml) -> registry.npmjs.org"
    enforced_at: "plugins/soleur/scripts/dsh-release-gate.ts:fetchNpmPackument, plugins/soleur/scripts/dsh-market-index.ts:runMarketIndexFromNpm, .github/workflows/npm-publish.yml:publish-dsh"
    tls: "TLS 1.3 + X25519MLKEM768 (Node 24 OpenSSL default) with TLS 1.2 classical fallback"
    min_tls_version: "1.2"
    cert_verification: on
    pqc_kex: vendor-blocked
    pqc_evidence: "registry.npmjs.org TLS termination and KEX group selection are controlled by npm/Cloudflare edge; Node 24 fetch and npm 11.21.1 preserve default TLS 1.3 hybrid KEX without capping maxVersion"
    does_not_defend: "compromised npm registry response, hijacked upstream @deepseek-ai/dsh maintainer account, or compromised GitHub Actions runner"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — Upstream `@deepseek-ai/dsh >= 1.0.0` Stable Release Gate

**Property.** No `@soleur/dsh` publish run may unlock (`ready=true`) unless `https://registry.npmjs.org/@deepseek-ai%2fdsh` returns HTTP 200 with a valid JSON `dist-tags.latest` string matching strict stable SemVer `major >= 1` with zero prerelease or build-metadata suffix.

**Assembly.** Every `@soleur/dsh` release path in `.github/workflows/npm-publish.yml` flows through the single chokepoint `jobs.gate-dsh` -> `plugins/soleur/scripts/dsh-release-gate.ts` (`evaluateUpstreamVersion` + `fetchNpmPackument` + `appendFileSync` `ready=false`), which is the sole producer of `needs.gate-dsh.outputs.ready` consumed by `jobs.publish-dsh` (and structurally pinned end-to-end by `npm-publish-oidc.test.sh`).

**Threat model.** accidental drift (a permissive regex accepting `1.0.0-rc.1`, `0.4.0`, failing open on HTTP 503 / malformed JSON, or weakening `publish-dsh`'s `if:` with `|| true`/`always()`); deliberate compromise of `registry.npmjs.org` itself is outside this gate's threat model and accepted as an external registry trust boundary.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Upstream `dist-tags.latest` is `"1.0.0-rc.1"` (prerelease with major 1) or `"0.4.0-rc.1"` or `"0.9.9"` | RED (must return `hold-pre-1.0`, `ready=false`, never `ready`) |
| 2 | Registry returns HTTP `503` / timeout / truncated JSON / missing `dist-tags.latest` across all 3 retries | RED (must append `ready=false` and exit `1`, never `ready=true` or silent `0`) |
| 3 | Guard dispatch bypass: remove `needs: gate-dsh`, alter `if:` to `always()`, or drop `dsh-release-gate.ts` from `jobs.gate-dsh` (checked by `npm-publish-oidc.test.sh`) | RED |
| 4 | Second-member / minified JSON: packument JSON is single-line minified with `"latest":"1.0.0-alpha.2"` and a second tag `"stable":"1.0.0"` | RED (gate reads `dist-tags.latest` only -> `hold-pre-1.0`, never `ready`) |
| 5 | Must-PASS non-canonical input: valid minified packument with `dist-tags.latest = "2.1.0"` | PASS (`ready=true`, exit `0`) |
| 6 | Harness mutation: invert assertion in `dsh-npm-package.test.ts` expecting `"1.0.0-rc.1"` to return `ready` | RED |

### Guard 2 — `@soleur/dsh` OIDC Trusted-Publishing Wiring & Closed Diagnose Allowlist

**Property.** Every npm publish job in `.github/workflows/npm-publish.yml` (`jobs.publish` and `jobs.publish-dsh`) authenticates exclusively via GitHub Actions OIDC (`id-token: write`, `npm@11.21.1` before publish, `--access public --ignore-scripts`, zero token/env/`registry-url`/`.npmrc` wiring across any job, no job `environment:`, GitHub-hosted runner, failure-only `npm-oidc-diagnose.sh` with closed 2-package allowlist), and zero non-publish jobs hold `id-token: write` or write permissions.

**Assembly.** `plugins/soleur/test/npm-publish-oidc.test.sh` parses `.github/workflows/npm-publish.yml` via `yaml.safe_load`, structurally discovers every job containing a publish step AND asserts exact membership against `{"publish", "publish-dsh"}`, derives `.npmrc` scan paths structurally from every publish step's `working-directory` + parent directory + repo root, enforces `no-cred-wiring` across ALL jobs, verifies `jobs.gate-dsh` -> `jobs.publish-dsh` wiring, and drives `.github/scripts/npm-oidc-diagnose.sh` under `env -i` with stub `curl` inside `diag_battery()` + `diag_mutant`.

**Threat model.** accidental drift (re-introducing `NPM_TOKEN`/`registry-url`, adding a job `environment:`, bypassing `gate-dsh`, or letting a second/third publish job escape OIDC checks); deliberate evasion by a repo maintainer with direct `main` bypass privileges is accepted as an admin-bypass residual.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `id-token: write` or add `environment: production` or `NODE_AUTH_TOKEN` on `jobs.publish-dsh` (second job after compliant `jobs.publish`) | RED |
| 2 | Add a third unguarded publish job or rename `jobs.publish-dsh` so the guard checks only 1 job (vacuous second-member dispatch) | RED |
| 3 | Pass an unlisted package argument (`@evil/pkg`), extra second arg (`@soleur/dsh @evil/pkg`), or `PACKAGE=@soleur/dsh` env override to `.github/scripts/npm-oidc-diagnose.sh`, OR apply the `no-pkg-allowlist` script mutant | RED |
| 4 | Place a `.npmrc` containing `_authToken` in `$SANDBOX/<case>/packages/dsh-plugin/` or `$SANDBOX/<case>/packages/dsh-plugin/dist/` | RED |
| 5 | Grant `id-token: write` or `contents: write` on `jobs.gate-dsh` | RED |
| 6 | Must-PASS non-canonical input: compliant superset workflow with extra unrelated `permissions.issues: read` on `jobs.publish-dsh` | PASS |
| 7 | Harness mutation: pass `DIAG_MEMBER_NEUTER=1` or delete one member from `wiring_probe` while a mutated `publish-dsh` is tested | RED |

### Guard 3 — Self-Contained `dist/` Tarball Payload & License/Disclosure Integrity

**Property.** Every materialized `@soleur/dsh` package staged by `sync-dsh-package.ts` is 100% self-contained inside its root (zero `../../` escapes, zero `@deepseek-ai/*` deps, `private` removed, `engines.dsh === ">=1.0.0"`), matches canonical `plugins/soleur/` with preserved `+x` (`0755`) bits, works through pnpm symlink mounts, and carries `LICENSE`, `NOTICE`, `licenses/`, `README.md`, `dsh/INSTRUCTIONS.md`, and `DSH_PRIVACY_WARNING`.

**Assembly.** `plugins/soleur/scripts/sync-dsh-package.ts` (`writePackage` / `packageProblems`), `plugins/soleur/scripts/dsh-check.ts` (`verifyDshAdapter` Check 4), and `plugins/soleur/test/dsh-npm-package.test.ts` quantify over the entire materialized directory tree via `O_NOFOLLOW | O_NONBLOCK` traversal and verify packed file lists via `npm pack --dry-run --json`.

**Threat model.** accidental drift (dropping `LICENSE`/`NOTICE`, stripping `+x` bits on hook scripts, re-introducing `../../plugins/soleur/` in staged `index.ts`, leaving stray `.npmrc` in `dist/`, removing `"private": true` from committed workspace `package.json`); symlink attacks inside source trees are blocked by `O_NOFOLLOW | O_NONBLOCK`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `LICENSE` or `NOTICE` or strip `+x` mode from `hooks/destructive-command-guard.sh` in staged `dist/` | RED (`packageProblems` non-empty) |
| 2 | Rewrite staged `index.ts` to import `../../plugins/soleur/dsh/cordis-host.ts` or add `"private": true` to staged `package.json` | RED |
| 3 | Add a stray `.npmrc` at `dist/` root or a second extra file inside `dist/hooks/` after a compliant first file, or remove `"private": true` from committed `packages/dsh-plugin/package.json` (`dsh-check.ts`) | RED |
| 4 | Dispatch vacuity: run `verifyDshAdapter` with fewer than `MIN_CHECKS_FLOOR` checks or unreadable root | RED (`FAIL` / `UNVERIFIABLE`) |
| 5 | Must-PASS non-canonical input: materialize into a fresh `mkdtempSync` `--out-dir` mounted through a pnpm-style `node_modules/@soleur/dsh` symlink | PASS (`packageProblems === []`, `resolvePluginRoot` and `loadCanonicalAuthority` succeed) |

### Guard 4 — DSH Format 1 Plugin-Market Index Schema & Off-Site Positioning Guard

**Property.** No Format 1 plugin-market index emitted by `dsh-market-index.ts` violates upstream `deepseek-ai/deepseek-harness/docs/user/guide/plugin-market.md` (format 1, non-empty stable-SemVer `versions`, integer Unix-second `publishTimestamp` `< 100_000_000_000`, valid `source`, `engines.dsh`), and no public `@soleur/dsh` package/README/index file carries retired Segment B / CaaS positioning phrases.

**Assembly.** `plugins/soleur/scripts/dsh-market-index.ts` (`buildMarketIndex` + `validateMarketIndex` chokepoint invoked by `deploy-docs.yml`) and `plugins/soleur/test/segment-b-positioning-guard.test.ts` (`OFFSITE_STATIC_FILES` scanned by `scanOffSiteSources` plus `classify()` + `scanSite()` JSON branch for `dsh/index.json`).

**Threat model.** accidental drift (emitting empty `versions: []` pre-1.0, writing millisecond/float `publishTimestamp`, wiping live `/dsh/index.json` on npm 5xx, crashing `scanSite()` on `_site/dsh/index.json`, or adding retired CaaS copy to `packages/dsh-plugin/README.md`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Feed `validateMarketIndex` a document with `versions: []`, float/ms `publishTimestamp` (`1790476800123` or `1790476800.5`), or `format: 2` | RED |
| 2 | Simulate HTTP `503` / timeout from `registry.npmjs.org/@soleur%2fdsh` across all 3 retries in `--from-npm` mode | RED (exits `1`, never silently skips like `404`) |
| 3 | Add a second version entry with duplicate `version` or prerelease SemVer after a compliant first version entry | RED |
| 4 | Inject `"AI organization"` or `"Company-as-a-Service"` into `packages/dsh-plugin/package.json`, `packages/dsh-plugin/README.md`, or fixture `_site/dsh/index.json` | RED (`segment-b-positioning-guard.test.ts` fails) |
| 5 | Must-PASS non-canonical input: valid minified multi-version npm packument (`3.480.0` + `3.481.0`, one deprecated + one `0.0.0-bootstrap` prerelease filtered out) | PASS (emits sorted 2-version Format 1 JSON, exits `0`) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] implement #14822 to publish @soleur/dsh to npm once upstream @deepseek-ai/dsh reaches 1.0" | Phase 2 (`dsh-release-gate.ts`), Phase 3 (`npm-publish.yml` `jobs.gate-dsh` + `jobs.publish-dsh`), Phase 1 (`sync-dsh-package.ts`) | mapped |
| 2 | "[issue #14822] Publish the `@soleur/dsh` Cordis bundle (`packages/dsh-plugin/`) to npm with an automated release workflow (mirroring `packages/opencode-plugin/` / `@soleur/opencode`)" | Phase 1 (`sync-dsh-package.ts`, `packages/dsh-plugin/package.json`, `.gitignore`), Phase 3 (`npm-publish.yml`, `version-bump-and-release.yml`, `npm-oidc-diagnose.sh`, `npm-publish-oidc.test.sh`) | mapped |
| 3 | "[issue #14822] and a DSH plugin-market index entry so developers can install via `dsh plugin --profile web add @soleur/dsh`" | Phase 2 (`dsh-market-index.ts`), Phase 3 (`deploy-docs.yml` -> `https://soleur.ai/dsh/index.json`), Phase 4 (`packages/dsh-plugin/README.md`, `README.md`, `plugins/soleur/README.md`, `dsh/INSTRUCTIONS.md`) | mapped |
| 4 | "[issue #14822] Trademark-safe naming (`@soleur/dsh`, zero `\"DeepSeek Harness\"` in package name per `BRAND_GUIDELINES.md`) and clean-room/MIT-notice audit are re-confirmed." | Phase 1 (`dsh-check.ts` Check 4, `sync-dsh-package.ts` packing `LICENSE` + `NOTICE` + `licenses/`), Phase 2 (`dsh-npm-package.test.ts`), Phase 3 (`segment-b-positioning-guard.test.ts`) | mapped |
| 5 | "[issue #14822] README install snippet" | Phase 4 (`packages/dsh-plugin/README.md`, `README.md`, `plugins/soleur/README.md`, `plugins/soleur/dsh/INSTRUCTIONS.md`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/scripts/dsh-release-gate.ts` | asks 1 ("once upstream @deepseek-ai/dsh reaches 1.0") | asked |
| `plugins/soleur/scripts/sync-dsh-package.ts` + `.gitignore` | asks 2 ("Publish the `@soleur/dsh` Cordis bundle (`packages/dsh-plugin/`) to npm ... mirroring `packages/opencode-plugin/`") | asked |
| `plugins/soleur/scripts/dsh-market-index.ts` + `.github/workflows/deploy-docs.yml` | asks 3 ("a DSH plugin-market index entry") | asked |
| `.github/workflows/npm-publish.yml` + `.github/workflows/version-bump-and-release.yml` | asks 1, 2 ("automated release workflow ... once upstream @deepseek-ai/dsh reaches 1.0") | asked |
| `packages/dsh-plugin/package.json` + `packages/dsh-plugin/README.md` | asks 2, 4, 5 ("`packages/dsh-plugin/package.json` publish config ... README install snippet") | asked |
| `README.md`, `plugins/soleur/README.md`, `plugins/soleur/dsh/INSTRUCTIONS.md` | asks 3, 5 ("README install snippet", "install via `dsh plugin --profile web add @soleur/dsh`") | asked |
| `.github/scripts/npm-oidc-diagnose.sh` + `plugins/soleur/test/npm-publish-oidc.test.sh` | — | inferred — justification: ADR-310 mandates OIDC trusted publishing with failure-only diagnostic and non-vacuous workflow wiring guard on every npm publish job in `npm-publish.yml` (`npm-publish-oidc.test.sh` fails if a second publish job is unguarded). |
| `plugins/soleur/scripts/dsh-check.ts` + `packages/dsh-plugin/tsconfig.json` | asks 4 ("Trademark-safe naming ... re-confirmed") | asked |
| `plugins/soleur/test/dsh-npm-package.test.ts` | — | inferred — justification: `cq-write-failing-tests-before` and Guard Contract (§2.12) require unit/mutation tests proving the `>= 1.0.0` gate, self-contained `dist/` tarball, and Format 1 schema validator fail closed. |
| `plugins/soleur/test/segment-b-positioning-guard.test.ts` | — | inferred — justification: CMO Domain Review P1 gap — `OFFSITE_STATIC_FILES` guards `packages/opencode-plugin/{package.json,README.md}` and must cover public `@soleur/dsh` package surfaces identically under `#13980`, plus classify and scan `_site/dsh/index.json` in `scanSite()` so post-1.0 docs builds do not crash or fail totality checks. |
| `scripts/lib/test-affected-paths.sh` | — | inferred — justification: `audit-suite-reads.sh` requires `packages/dsh-plugin/package.json` and `packages/dsh-plugin/` declared for suites reading them (`npm-publish-oidc.test.sh` and `plugins/soleur` bun tests). |
| `knowledge-base/engineering/operations/runbooks/npm-publish-trusted-publisher.md` | — | inferred — justification: ADR-310 runbook is cited directly by `npm-oidc-diagnose.sh` on failure and must document the `@soleur/dsh` `npm trust github` bootstrap, `0.0.0-bootstrap` branch, multi-job log check, and ADR-357 Criteria #2–#4 pre-flight checklist. |
| `ADR-357`, `ADR-310`, `model.c4`, `model.likec4.json` | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (plan Phase 2.10) requires ADR amendments and C4 model regeneration in the same PR when changing recorded architecture/distribution boundaries. |

### Split Assessment

- Subsystems touched: 6 — `.github`, `packages`, `plugins/soleur`, `scripts`, `knowledge-base`, repo root (`.gitignore`, `README.md`)
- Planned files: 24 (4 created, 20 edited, including regenerated `model.likec4.json`) | Estimated changed lines: ~1,150 (excluding regenerated `model.likec4.json`)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR 1 (packaging & pure-Node scripts: `dsh-release-gate.ts`, `sync-dsh-package.ts`, `dsh-market-index.ts`, `packages/dsh-plugin/*`, `dsh-check.ts`, `dsh-npm-package.test.ts`, `.gitignore`) and PR 2 (CI wiring, OIDC guard, docs, runbook, ADR/C4: `.github/*`, `npm-publish-oidc.test.sh`, `test-affected-paths.sh`, `segment-b-positioning-guard.test.ts`, READMEs, runbook, ADR-357/310, `model.c4`/`model.likec4.json`). *Single-PR justification if kept atomic:* file count (24 <= 25) is within the single-PR ceiling, zero files under `apps/web-platform/` are touched, `scripts/lib/test-affected-paths.sh` is a 2-line path registration, every piece is tightly coupled to issue `#14822`, and `wg-architecture-decision-is-a-plan-deliverable` requires ADR/C4 updates to land alongside the architectural change they describe.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (`dsh-release-gate.ts` strict `>= 1.0.0` gate):** `plugins/soleur/scripts/dsh-release-gate.ts` (pure Node 24/26 ESM) accepts ONLY stable SemVer `major >= 1` (`^([1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$`, length `<= 128`) on `dist-tags.latest` from `https://registry.npmjs.org/@deepseek-ai%2fdsh` (`redirect: "error"`, 16 MiB cap, 3 bounded retries on 429/5xx/timeout). Valid `< 1.0.0` or prerelease (`0.4.0-rc.1`, `1.0.0-rc.1`, `1.0.0+build.1`) prints `DSH_NPM_PUBLISH_GATE=hold-pre-1.0` to stdout, appends `ready=false` via `O_NOFOLLOW`, and exits `0`; network/HTTP/redirect/parse/invalid-version errors print `DSH_NPM_PUBLISH_GATE=error reason=<sanitized>` to stdout, append `ready=false`, and exit `1`.
- [ ] **AC-2 (`sync-dsh-package.ts` self-contained `dist/` staging):** `node plugins/soleur/scripts/sync-dsh-package.ts` stages `packages/dsh-plugin/dist/` containing `dsh/`, `skills/`, `agents/`, `commands/`, `hooks/`, `scripts/`, `lib/`, `.claude-plugin/`, `providers.lock.json`, `LICENSE`, `NOTICE`, `licenses/`, `README.md`, `cordis.patch.yml`, static `./dsh/cordis-host.ts` `index.ts` (zero `../../` escapes), and public `package.json` (`private` absent, `engines.dsh === ">=1.0.0"`, `publishConfig.access === "public"`, `author === "Jikigai"`), preserving `0755` executable bits, resolving cleanly through pnpm symlinks, and passing `npm pack --dry-run --json` with every required file path verified in stdout JSON.
- [ ] **AC-3 (Committed workspace manifest stays `private: true` + publish metadata):** Committed `packages/dsh-plugin/package.json` retains `"private": true`, `"engines.dsh": "0.3.0-rc.5"`, and `packages/dsh-plugin/package-lock.json` (`assert-dependabot-drain.py` passes), while adding `"publishConfig": { "access": "public" }`, `"author": "Jikigai"`, `"homepage": "https://soleur.ai"`, exact `"repository"`, and brand-neutral `"keywords"`. `bun plugins/soleur/scripts/dsh-check.ts` enforces these fields (using `isPlainObject`) and prints `dsh-adapter: ok`.
- [ ] **AC-4 (`npm-publish.yml` sibling OIDC jobs & release path trigger):** `.github/workflows/npm-publish.yml` adds `jobs.gate-dsh` (`permissions: { contents: read }`, `persist-credentials: false`, `node-version: '24'`) and `jobs.publish-dsh` (`needs: gate-dsh`, `if: needs.gate-dsh.outputs.ready == 'true'`, `permissions: { contents: read, id-token: write }`, `fetch-depth: 0`, `node-version: '24'`, `node plugins/soleur/scripts/sync-dsh-package.ts`, `npm@11.21.1`, step-level `working-directory: packages/dsh-plugin/dist`, `npm version --no-git-tag-version -- "$VERSION"`, `npm publish --access public --ignore-scripts`, failure-only `bash .github/scripts/npm-oidc-diagnose.sh @soleur/dsh`), leaving `jobs.publish` (`@soleur/opencode`) untouched. `.github/workflows/version-bump-and-release.yml` adds `'packages/dsh-plugin/**'` to `on.push.paths` AND updates `jobs.release.with.path_filter` to `"plugins/soleur/ packages/opencode-plugin/ packages/dsh-plugin/ plugin.json"`.
- [ ] **AC-5 (Closed 2-package diagnostic allowlist):** `.github/scripts/npm-oidc-diagnose.sh` keeps `PACKAGE="@soleur/opencode"` at column 0, validates `$# <= 1` and `$1` after `RUNBOOK_NOTE`, accepts `@soleur/dsh`, ignores env overrides, updates the `id-token-missing` job name per package, and rejects any other package argument fail-closed.
- [ ] **AC-6 (DSH Format 1 plugin-market index & zero-redirect delivery):** `plugins/soleur/scripts/dsh-market-index.ts` (pure Node 24/26 ESM) validates and emits exact upstream Format 1 JSON (`format: 1`, integer Unix-second `publishTimestamp` in `[1_000_000_000, 100_000_000_000)`, non-empty stable-SemVer `versions`, `source: { type: "npm" }`, validated `engines.dsh`) using `O_EXCL | O_NOFOLLOW` + `fchmodSync(0o644)` + `fsyncSync` + `renameSync` atomic writes. `.github/workflows/deploy-docs.yml` adds `"npm Publish"` to `on.workflow_run.workflows`, guards `workflow_run` to same-repo `main` or plugin `v*` release tags, and invokes `node plugins/soleur/scripts/dsh-market-index.ts --from-npm --out _site/dsh/index.json` emitting exact stdout markers `DSH_MARKET_INDEX=skipped-unpublished` (404, no dir/file), `DSH_MARKET_INDEX=skipped-no-eligible-versions` (prerelease-only, no dir/file), `DSH_MARKET_INDEX=written versions=<N>`, or `DSH_MARKET_INDEX=error reason=<sanitized>` (exit `1` after 3 retries + `::error::` + `$GITHUB_STEP_SUMMARY`).
- [ ] **AC-7 (Docs, runbook, ADRs, C4 & positioning guard):** `packages/dsh-plugin/README.md`, `plugins/soleur/dsh/INSTRUCTIONS.md`, `README.md`, and `plugins/soleur/README.md` keep `--patch` live today, document `dsh plugin --profile web add @soleur/dsh` (`pnpm` prerequisite) and `https://soleur.ai/dsh/index.json` as gated on `@deepseek-ai/dsh >= 1.0.0`, and preserve all 3 CLO notices. `npm-publish-trusted-publisher.md` documents `@soleur/dsh` OIDC bootstrap (including two-branch `0.0.0-bootstrap`, `#11633` scoping, per-job `--job` log filtering, holding-window note, and ADR-357 Criteria #2–#4 checklist). `ADR-357`, `ADR-310`, and `model.c4` + `model.likec4.json` are updated. `segment-b-positioning-guard.test.ts` covers `packages/dsh-plugin/{package.json,README.md}` AND classifies + scans `_site/dsh/index.json` in `scanSite()`.

### Non-Functional Requirements

- [ ] Zero `docs/legal/*` edits and zero `TC_VERSION` changes (verified via `git diff --name-only`).
- [ ] Zero `@deepseek-ai/*` or MPL-2.0 runtime dependencies in `packages/dsh-plugin/package.json` and `dist/package.json`.
- [ ] Zero outbound network calls from Soleur runtime scripts, and zero npm network calls during `npx @11ty/eleventy` builds (Eleventy itself stays offline under `SOLEUR_DOCS_OFFLINE=1`; `dsh-market-index.ts --from-npm` runs as a separate CI step in `deploy-docs.yml`).
- [ ] `NFR-011`, `NFR-015`, `NFR-016`, `NFR-026`, `NFR-034`, `NFR-035`, `NFR-036` verified compliant (no regressions in `nfr-register.md`).

### Quality Gates

- [ ] `./apps/web-platform/node_modules/.bin/tsc --noEmit -p packages/dsh-plugin/tsconfig.json` exits `0`.
- [ ] `bun test plugins/soleur/test/dsh-npm-package.test.ts plugins/soleur/test/dsh-plugin.test.ts plugins/soleur/test/opencode-npm-package.test.ts plugins/soleur/test/segment-b-positioning-guard.test.ts` passes with 0 failures.
- [ ] `cd apps/web-platform && ./node_modules/.bin/vitest run test/adhoc-npm-install-pin-table.test.ts test/c4-code-syntax.test.ts test/c4-render.test.ts` passes with 0 failures.
- [ ] `bash plugins/soleur/test/npm-publish-oidc.test.sh` prints `NPM_PUBLISH_OIDC_SUITE=PASS`.
- [ ] `bash plugins/soleur/test/c4-count-parity.test.sh`, `bash apps/web-platform/infra/pr5-anchor-integrity.test.sh`, `bash apps/web-platform/infra/www-apex-canonicalizer.test.sh`, `bash plugins/soleur/test/merge-effect-class-parity.test.sh`, and `python3 scripts/assert-dependabot-drain.py` pass.
- [ ] `node plugins/soleur/scripts/dsh-release-gate.ts --check-version 0.4.0-rc.1` prints `DSH_NPM_PUBLISH_GATE=hold-pre-1.0` and exits `0`.

## Domain Review

**Domains relevant:** Engineering, Legal, Product, Marketing

### Engineering (`soleur:engineering:cto`)

**Status:** reviewed
**Assessment:** Ruled on all technical architecture forks (T1–T6, P2): sibling `jobs.gate-dsh` (`permissions: { contents: read }`, `persist-credentials: false`, zero `id-token`) -> `jobs.publish-dsh` in `.github/workflows/npm-publish.yml` leaving `jobs.publish` untouched; `dist/` staged tarball materialization via pure Node 24/26 ESM `sync-dsh-package.ts` with committed `packages/dsh-plugin/package.json` permanently `"private": true`; pure Node 24/26 ESM `dsh-market-index.ts` invoked in `deploy-docs.yml` (adding `"npm Publish"` to `workflow_run.workflows`) serving `https://soleur.ai/dsh/index.json` at HTTP 200 with zero redirects; closed 2-package CLI allowlist in `npm-oidc-diagnose.sh`; no unpinned upstream `1.0.0` execution in release CI (relying on unarmed npm OIDC trust + runbook ADR-357 pre-flight graduation checklist); and atomic ADR-357/ADR-310/C4 updates.

### Legal (`soleur:legal:clo` + `soleur:gdpr-gate`)

**Status:** reviewed
**Assessment:** Conditional Pass for PR merge with zero `docs/legal/*` or `TC_VERSION` (`2.6.2`) edits and zero `compliance/critical` findings (`soleur:gdpr-gate` advisory run under Plan Phase 2.7 trigger (d): *This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.*). Mandatory conditions L1–L5 incorporated: materialize `LICENSE`, `NOTICE`, and `licenses/` from `plugins/soleur/` into `dist/`; zero `@deepseek-ai/*` or MPL-2.0 deps; set `"author": "Jikigai"` (data minimization); preserve Developer Preview, Privacy/Session-Log Egress, BSL-1.1 vs MIT, and Trademark notices in tarball + README + `INSTRUCTIONS.md` + `DSH_PRIVACY_WARNING`; enforce prerelease-rejecting fail-closed `>= 1.0.0` gate; keep ADR-357 Criteria #2–#4 pre-flight checklist before first live publish.

### Marketing (`soleur:marketing:cmo`)

**Status:** reviewed
**Assessment:** Confirmed `#13980` Segment B isolation (Technical register developer docs only; zero blog posts, offer pages, or external announcements). Closed P1 gap by adding `packages/dsh-plugin/{package.json,README.md}` to `OFFSITE_STATIC_FILES` and adding a `dsh/index.json` JSON scanning branch in `plugins/soleur/test/segment-b-positioning-guard.test.ts`, keeping `README.md`, `plugins/soleur/README.md`, `packages/dsh-plugin/README.md`, and `dsh/INSTRUCTIONS.md` honest and synced pre-1.0.

### Product (`soleur:product:cpo`)

**Status:** reviewed
**Assessment:** Confirmed `brand_survival_threshold: single-user incident` and granted Conditional Approval (`requires_cpo_signoff: true` satisfied at plan time) while upstream remains `< 1.0.0` and unpublished. Requires keeping the Developer Preview badge until all 4 ADR-357 graduation criteria hold, keeping `--patch` as today's active install command, and documenting `pnpm` as a prerequisite for `dsh plugin --profile web add @soleur/dsh`.

### Product/UX Gate

**Tier:** none (no UI surface files in `## Files to Create` or `## Files to Edit`; zero matches against `plugins/soleur/skills/brainstorm/references/ui-surface-terms.md`)
**Pencil available:** N/A (no UI surface)

## Test Scenarios

- **T1 (`unit` — `dsh-npm-package.test.ts`):** Given upstream `@deepseek-ai/dsh` `dist-tags.latest` values `0.4.0-rc.1`, `0.9.9`, `1.0.0-rc.1`, `1.0.0-alpha.3`, `1.0.0+build.1`, when `evaluateUpstreamVersion` / `runLiveGate` runs (with `retryDelayMs: 0`), then each returns `hold-pre-1.0` (`DSH_NPM_PUBLISH_GATE=hold-pre-1.0`, `ready=false`, exit `0`); given `1.0.0` or `2.4.1`, returns `ready` (`DSH_NPM_PUBLISH_GATE=ready`, `ready=true`, exit `0`); given empty string, `latest`, `v1.0.0`, newline-injected version, redirect error, >16 MiB body, or HTTP `503`/timeout/truncated JSON across 3 retries (`attempts === 3`), prints `DSH_NPM_PUBLISH_GATE=error` to stdout, appends `ready=false` to `$GITHUB_OUTPUT` (preserving pre-existing lines, refusing symlinked `$GITHUB_OUTPUT`), and exits `1`.
- **T2 (`unit` — `dsh-npm-package.test.ts`):** Given a minified single-line npm packument JSON for `@deepseek-ai/dsh`, when `fetchUpstreamDshVersion` parses it, then `dist-tags.latest` is extracted accurately regardless of formatting (no line-based regex).
- **T3 (`integration` — `dsh-npm-package.test.ts`):** Given a fresh `mkdtempSync` `--out-dir` (plus a parent `.gitignore` fixture ignoring `dist/` and a pnpm-style `node_modules/@soleur/dsh -> node_modules/.pnpm/@soleur+dsh@3.480.0/node_modules/@soleur/dsh` symlink fixture), when `sync-dsh-package.ts` writes the staged `@soleur/dsh` package, then `packageProblems()` returns `[]`, `LICENSE` + `NOTICE` + `licenses/{Apache-2.0,MPL-2.0}.txt` + `dsh/INSTRUCTIONS.md` exist, `DSH_PRIVACY_WARNING` is preserved, staged `index.ts` imports `./dsh/cordis-host.ts` (zero `../../`), `hooks/destructive-command-guard.sh` retains `+x` (`0755`) while non-executable files have `0644`, staged `package.json` omits `private` and sets `engines.dsh === ">=1.0.0"` with zero deps/lifecycle hooks, `resolvePluginRoot` and `loadCanonicalAuthority` succeed through the pnpm symlink while symlinked `.claude-plugin/plugin.json` or `hooks/*.sh` fail closed, and `npm pack --dry-run --json --loglevel=error` (with isolated `npm_config_cache` and `npm_config_update_notifier=false`) exits `0` with all required file paths verified in `files[].path`.
- **T4 (`unit` — `dsh-npm-package.test.ts`):** Given mutations on staged `dist/` (missing `LICENSE`, stripped `+x` bit, unexpected `+x` bit on non-executable file, stray root `.npmrc`, extra untracked file in `hooks/`, `../../` import in `index.ts`, `"private": true` in staged `package.json`, symlink inside `dist/`), when `packageProblems()` runs, then every mutation reports non-empty errors.
- **T5 (`unit` — `dsh-npm-package.test.ts`):** Given `dsh-market-index.ts --from-npm --out <tmp>/dsh/index.json` (with `retryDelayMs: 0`), when stub fetch returns HTTP `404`, then exit code is `0`, stdout prints `DSH_MARKET_INDEX=skipped-unpublished`, and neither `<tmp>/dsh/` nor `index.json` is created; when stub fetch returns HTTP `200` with only `0.0.0-bootstrap`, exit code is `0`, stdout prints `DSH_MARKET_INDEX=skipped-no-eligible-versions`, and no file is written; when stub fetch returns HTTP `503` across all 3 retries (`attempts === 3`), exit code is `1`, stdout prints `DSH_MARKET_INDEX=error`, and no file or `.tmp` residue exists; when stub fetch returns a valid minified packument with 2 stable versions + 1 deprecated + 1 prerelease version, exit code is `0`, stdout prints `DSH_MARKET_INDEX=written versions=2`, and `<tmp>/dsh/index.json` passes `validateMarketIndex` with 2 descending versions and integer Unix-second `publishTimestamp` values; when mutated (`versions: []`, float/ms timestamp `1790476800123`/`1790476800.5`, missing `time[v]`, invalid `engines.dsh`, `format: 2`, duplicate version), `validateMarketIndex` rejects.
- **T6 (`integration` — `npm-publish-oidc.test.sh`):** Given `.github/workflows/npm-publish.yml` and `.github/scripts/npm-oidc-diagnose.sh`, when the full OIDC wiring + structural mutation battery runs, then both `jobs.publish` and `jobs.publish-dsh` pass all 7 OIDC members (and a third unguarded publish job fails), `jobs.gate-dsh` enforces `permissions == {"contents": "read"}` + `persist-credentials: false` + zero `id-token` + `gate-dsh.if == publish.if` and feeds `jobs.publish-dsh`, all workflow mutations (including mutations on `jobs.publish-dsh`, `jobs.gate-dsh.if`, and `.npmrc` under `$SANDBOX/<case>/packages/dsh-plugin/[dist/]`) drive the guard RED, `npm-oidc-diagnose.sh @soleur/dsh` targets `@soleur%2fdsh` with `npm trust github @soleur/dsh` and `jobs.publish-dsh.permissions` on `id-token-missing`, unknown/extra args fail closed (`no-pkg-allowlist` mutant goes RED), and the suite prints `NPM_PUBLISH_OIDC_SUITE=PASS`.
- **T7 (`unit` — `dsh-plugin.test.ts` & `segment-b-positioning-guard.test.ts`):** Given committed `packages/dsh-plugin/{package.json,README.md}`, `verifyDshAdapter` passes (`dsh-adapter: ok`) and rejects missing `publishConfig`, wrong `repository.url`, removed `private: true`, or `"DeepSeek Harness"` in `name`/`keywords`; `scanOffSiteSources` scans both files and `scanSite()` scans a fixture `_site/dsh/index.json` (clean passes, retired CaaS copy fails).
- **T8 (`integration` — offline discoverability probe):** `node plugins/soleur/scripts/dsh-release-gate.ts --check-version 0.4.0-rc.1` runs offline with zero network calls and prints `DSH_NPM_PUBLISH_GATE=hold-pre-1.0`.

## Dependencies & Risks

- **Upstream `@deepseek-ai/dsh` remains `< 1.0.0` (`0.4.0-rc.1`):** Mitigated by `jobs.gate-dsh` holding cleanly at exit `0` until stable `>= 1.0.0`, and `dsh-market-index.ts` skipping cleanly on HTTP `404`.
- **First-ever publish of `@soleur/dsh` on npm OIDC (2-day window / package existence):** Documented explicitly in `npm-publish-trusted-publisher.md` and `decision-challenges.md` (`OP-1`). Day 0 of upstream `1.0.0` fails closed loudly with `NPM_OIDC_VERDICT=trusted-publisher-missing-or-mismatched` until the maintainer completes the ADR-357 pre-flight graduation checklist and interactive 2FA `npm trust github @soleur/dsh` setup, never blocking `@soleur/opencode`.
- **Upstream Format 1 plugin-market schema drift between `0.4.0-rc.1` and `1.0.0`:** Mitigated by strict `validateMarketIndex` schema checks and keeping the Format 1 schema pinned to verified upstream `docs/user/guide/plugin-market.md` (checked 2026-12-28).
- **`deploy-docs.yml` availability coupling to `registry.npmjs.org`:** `deploy-docs.yml` already requires `registry.npmjs.org` for `npm ci` and `wrangler@4.124.0` install; adding 3 bounded retries before fail-closed in `dsh-market-index.ts` prevents single-blip failures while ensuring a registry outage never wipes a live `https://soleur.ai/dsh/index.json`.
- **Double `deploy-docs.yml` run on releases (starting pre-1.0):** Adding `"npm Publish"` to `deploy-docs.yml`'s `on.workflow_run.workflows` triggers a second full serialized Playwright + Cloudflare Pages deploy (via `concurrency: { group: "pages", cancel-in-progress: false }`) on every plugin release starting **today (pre-1.0)** because `gate-dsh` succeeds with `publish-dsh` skipped, yielding `npm Publish` `conclusion: success` (~3 min runner time per release; accepted explicitly per CTO T5 to eliminate 1-release staleness on `https://soleur.ai/dsh/index.json` once `@soleur/dsh` publishes; persisted as `taste` item `PRV-1` in `decision-challenges.md`).
- **Red-`publish-dsh` holding window between `1.0.0` and ADR-357 Criterion #2 (`>= 2` consecutive stable releases):** When `@deepseek-ai/dsh@1.0.0` ships, `jobs.gate-dsh` flips to `ready=true` immediately, while ADR-357 Criterion #2 holds `OP-1` OIDC bootstrap until two consecutive stable releases pass `dsh-live-canary.sh`. During that window `jobs.publish-dsh` fails loudly with `NPM_OIDC_VERDICT=trusted-publisher-missing-or-mismatched` (leaving sibling `jobs.publish` for `@soleur/opencode` green and `Version Bump and Release` driving `deploy-docs.yml`; documented explicitly in `npm-publish-trusted-publisher.md` and persisted as `taste` item `PRV-2` in `decision-challenges.md`).

### Precedent-Diff Audit (Deepen-Plan §4.4)

| Pattern | Repo Precedent | Gap Caught & Hardening Applied in This Plan |
|---|---|---|
| Atomic JSON write (`dsh-market-index.ts`) | `apps/web-platform/server/session-file-write.ts:writeSessionFileSafely`, `opencode-model-config.ts:writeOpencodeModelConfig`, `kb-semantic/paths.mjs` | Added `lstatSync` parent/target symlink refusal, `mkdirSync(..., { mode: 0o755 })`, `openSync(tmp, O_WRONLY \| O_CREAT \| O_EXCL \| O_NOFOLLOW, 0o644)` with `randomBytes(16)`, `fchmodSync(0o644)` + `fsyncSync` before `renameSync`, and `catch` `unlinkSync` so no `.tmp` leaks into `_site/dsh/`. |
| `O_NOFOLLOW \| O_NONBLOCK` payload walker (`sync-dsh-package.ts`) | `plugins/soleur/scripts/install-opencode-adapter.ts:walkPayloadFiles`, `sync-npm-package.ts:writePackage` & `packageProblems` | Fixed 4 precedent flaws rather than copying them: fail closed on missing/unreadable `DSH_PAYLOAD_DIRS` (no silent `readdirSync` catch), refuse symlinked `outDir`, write with `O_NOFOLLOW` + explicit `fchmodSync(0o755 \| 0o644)`, compare `Buffer.equals` + bidirectional `currentExec === entry.executable` on a single `O_NOFOLLOW` fd in `--check`. |
| OIDC publish job wiring (`jobs.publish-dsh`) | `.github/workflows/npm-publish.yml:jobs.publish`, `plugins/soleur/test/npm-publish-oidc.test.sh:wiring_probe` | Added `persist-credentials: false` + `timeout-minutes` (`10`/`15`) on `gate-dsh`/`publish-dsh`, pinned `jobs.gate-dsh.if == jobs.publish.if` and exact per-job `working-directory`/permission contracts, and added `run_diag()` positional-arg support + `no-pkg-allowlist` mutant. |
| Bounded registry fetch (`fetchNpmPackument`) | `apps/factory-orchestrator/worker/src/contracts.ts:readBoundedResponseText`, `github-merge-queue-client.ts` | Added `redirect: "error"`, `MAX_PACKUMENT_BYTES = 16 MiB` streaming cap, `res.body?.cancel()` on retries, `retryDelayMs: 0` DI, and `sanitizeLogValue` stripping C0/C1/`\u2028`/`\u2029`/`::`. |

## References & Research

- Issue `#14822`: `feat(dsh): publish @soleur/dsh Cordis bundle on npm and plugin-market index`
- Related issues/PRs: `#14820` (`CLOSED`), PR `#14816` (`MERGED`), `#13980` (`OPEN`), `#11585`, `#11633`, `#11688`, `#10723`
- ADRs: `ADR-357-add-a-dsh-plugin-adapter.md`, `ADR-310-npm-publish-oidc-trusted-publishing.md`, `ADR-191-npm-single-lockfile-of-record.md`
- Upstream specs (verified live 2026-12-28):
  - [deepseek-harness plugin-market.md](https://github.com/deepseek-ai/deepseek-harness/blob/main/docs/user/guide/plugin-market.md)
  - [deepseek-harness cli-help.md](https://github.com/deepseek-ai/deepseek-harness/blob/main/docs/cli-help.md)
- Decision log: `knowledge-base/project/specs/feat-one-shot-14822-publish-dsh-npm/decision-challenges.md`
- Precedents: `plugins/soleur/scripts/sync-npm-package.ts`, `plugins/soleur/test/opencode-npm-package.test.ts`, `plugins/soleur/test/npm-publish-oidc.test.sh`, `.github/workflows/npm-publish.yml`, `.github/scripts/npm-oidc-diagnose.sh`
