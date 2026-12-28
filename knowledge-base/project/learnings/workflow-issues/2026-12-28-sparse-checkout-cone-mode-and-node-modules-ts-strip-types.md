---
title: "Single-file sparse-checkout cone-mode, Node 24/26 node_modules type-stripping, and Undici redirect cause traps in npm-published TS bundles"
date: 2026-12-28
category: workflow-issues
tags:
  - dsh
  - npm-publish
  - github-actions
  - sparse-checkout
  - node-typescript
  - undici
  - test-affected-paths
related_issues:
  - "#14822"
  - "#14875"
related_prs:
  - "#14867"
---

# Single-file sparse-checkout cone-mode, Node 24/26 `node_modules` type-stripping, and Undici redirect `cause` traps

## Problem & Context

While implementing `#14822` (PR `#14867`) to package `@soleur/dsh` as a pure Node 24/26 ESM bundle gated on upstream `@deepseek-ai/dsh >= 1.0.0`, review rounds and live pnpm-symlink execution surfaced four sharp runtime/CI traps that pass unit mocks or look valid on inspection but break at execution time.

## Root Causes & Solutions

### 1. `actions/checkout@v4` `sparse-checkout:` defaults to cone mode (directories only)

- **Symptom:** Adding `sparse-checkout: plugins/soleur/scripts/dsh-release-gate.ts` to `jobs.gate-dsh` in `.github/workflows/npm-publish.yml` without `sparse-checkout-cone-mode: false` fails or widens checkout because `actions/checkout@v4` defaults `sparse-checkout-cone-mode` to `true` (`git sparse-checkout set --cone`), which only accepts directories.
- **Fix:** Always pair single-file `sparse-checkout:` lists with `sparse-checkout-cone-mode: false`, root-anchor root files (`/package.json` so Node 24 sees `"type": "module"` without checking out every nested workspace `package.json`), and pin `sparse-checkout-cone-mode: false` in the structural workflow guard (`npm-publish-oidc.test.sh` `dsh-gate` + mutation `m40`).

### 2. Node 24/26 native TypeScript strip-types refuses files under `node_modules/`

- **Symptom:** Running `node node_modules/@soleur/dsh/scripts/dsh-check.ts` against a pnpm-symlinked install throws `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING` because Node intentionally disables native `.ts` type-stripping whenever the resolved path contains `/node_modules/`. Separately, comparing `resolve(process.argv[1]) === resolve(import.meta.filename)` evaluates `false` through a symlink because Node ESM canonicalizes `import.meta.filename` while `process.argv[1]` stays lexical — causing CLI scripts to exit `0` silently.
- **Fix:**
  1. Compare `realpathSync(process.argv[1]) === realpathSync(import.meta.filename)` (with `resolve` fallback) in `isMain`.
  2. Document and test `bun` when invoking a shipped `.ts` script from inside `node_modules/` (while keeping `node` for monorepo and non-`node_modules` staged `dist/` paths).
  3. Always drive a real pnpm symlink fixture (`node_modules/@soleur/dsh -> node_modules/.pnpm/...`) via `spawnSync` in tests rather than calling only the imported function.

### 3. Node 24/26 Undici `fetch(..., { redirect: "error" })` puts redirect detail on `err.cause`

- **Symptom:** Checking `err instanceof TypeError && /redirect/i.test(err.message)` passes a synthetic test throwing `new TypeError("redirect mode is set to error")`, but on real Node 24/26 Undici throws `TypeError("fetch failed", { cause: Error("unexpected redirect") })`, bypassing fail-fast and wasting retry attempts.
- **Fix:** Inspect both `err.message` and `err.cause` (`cause instanceof Error ? cause.message : typeof cause === "string" ? cause : ""`), and test both the direct-message and Undici `err.cause` shapes.

### 4. Editing existing arrays in `scripts/lib/test-affected-paths.sh` inside a feature PR triggers `runner-changed`

- **Symptom:** Adding 2 lines to existing `AFFECTED_*` arrays in `scripts/lib/test-affected-paths.sh` tripped `INDEX-SHAPE` in `scripts/test-all.sh --print-selection`, degrading `--affected` to `AFFECTED_FALLBACK reason=runner-changed` (294-min full battery).
- **Fix:** Keep `scripts/lib/test-affected-paths.sh` untouched in feature PRs (GitHub CI runs `test-bun` and `test-scripts` unconditionally on non-docs PRs) and track local `--affected` array parity in a standalone small PR (`#14875`).

## Session Errors

1. **`bun test dsh-npm-package.test.ts` `T3` timed out at 5000ms** (`npm pack --dry-run` + repeated staging writes) — Recovery: split `T3` into atomic `T3a`/`T3b` with explicit `15_000`/`20_000`ms timeouts. **Prevention:** Give any test invoking `npm pack` or full-tree copies an explicit timeout and share one `beforeAll` staging pass for read-only assertions.
2. **`markdownlint-cli2` `MD031/blanks-around-fences` in `npm-publish-trusted-publisher.md`** — Recovery: added blank lines around fenced bash blocks. **Prevention:** Run `npx --no-install markdownlint-cli2` on every edited `.md` file before committing.
3. **`emit-review-trailer.sh --pr 14867` exited 2 (`unknown argument '--pr'`)** — Recovery: re-ran without `--pr`. **Prevention:** Check script usage or skill reference before passing flags not in `emit-review-trailer.sh`.
4. **Editing `scripts/lib/test-affected-paths.sh` triggered `INDEX-SHAPE` `runner-changed` fallback** — Recovery: reverted `scripts/lib/test-affected-paths.sh` to `origin/main` and filed `#14875`. **Prevention:** Run `bash scripts/test-all.sh --print-selection` before committing any edit to `scripts/lib/test-affected-paths.sh`; land existing-array edits in a standalone PR.
5. **Single-file `sparse-checkout:` omitted `sparse-checkout-cone-mode: false` on `jobs.gate-dsh`** — Recovery: added `sparse-checkout-cone-mode: false` + `/package.json` and pinned with `m40` in `npm-publish-oidc.test.sh`. **Prevention:** Always pair single-file `sparse-checkout:` with `sparse-checkout-cone-mode: false` and add a structural workflow mutation row.
6. **Node 24/26 threw `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING` on pnpm-symlinked `dsh-check.ts`** — Recovery: switched `node_modules/` README guidance and `T3b` symlink CLI test to `bun`, kept `node` for non-`node_modules` paths, and added `realpathSync` to `isMain`. **Prevention:** Execute shipped `.ts` CLIs inside a real `node_modules/.pnpm/...` symlink fixture during tests, not only via direct function import.
7. **Undici `fetch(..., { redirect: "error" })` put `"unexpected redirect"` in `err.cause` instead of `err.message`** — Recovery: checked both `err.message` and `err.cause` and added a test for the Undici shape. **Prevention:** Match Node/Undici's real `TypeError("fetch failed", { cause })` structure whenever mocking `fetch` errors.
8. **Speculative post-1.0 `dsh headless ... "noop"` smoke command in runbook lacked a boot-exit verifier plugin** — Recovery: cut to verified runnable commands (`dsh-live-canary.sh` + `sync-dsh-package.ts` + `dsh-check.ts`) plus the `ADR-357` Criterion #2 constraint. **Prevention:** Never write untested future-procedure CLI one-liners into runbooks; state verified commands and post-1.0 constraints only (`risk-tier-and-fix-rounds.md`).
9. **Untracked stray file `24` left in worktree root** — Recovery: removed with `rm -f 24`. **Prevention:** Check `git status --short` before finalizing review and never rely solely on `git add -u` to spot stray untracked files.
