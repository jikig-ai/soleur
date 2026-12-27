---
title: "KB Semantic Stage 3: Cross-Bundle globalThis Singleton, Delete-Only Art. 17 Prune, Segment-Walk Symlink Safety, and Flagsmith Env-Var Trap"
date: 2026-12-03
category: engineering
tags:
  - kb-semantic
  - art-17
  - sqlite
  - flagsmith
  - symlink-security
  - dual-bundle
  - followthrough
related_issues:
  - "#13311"
  - "#13363"
  - "#13455"
  - "#12525"
  - "#1715"
related_pr: "#13450"
related_adrs:
  - "ADR-337"
---

# Learning: KB Semantic Stage 3 — Hosted Dual-Bundle Runtime, Delete-Only Art. 17 Prune, Segment-Walk Symlink Safety, and Flagsmith Fast-Path Env Pin

## Problem

Rolling out Stage 3 of `ADR-337` (`#13311`, PR `#13450`) moved the offline-core hybrid semantic retrieval modules (`paths.mjs`, `store.mjs`, `embedder.mjs`, `search.mjs`) into `apps/web-platform` behind the dark-launched `kb-semantic-search` Flagsmith flag across both `dist/server/index.cjs` (esbuild custom server / Concierge) and `.next/server/**` (Next.js App Router `/api/kb/search`). Multiple subtle failure modes surfaced across the 12-seat review panel and targeted 6-seat fix-round:

1. **Wrong Flagsmith env var in fast-path short-circuit (`FLAGSMITH_SERVER_KEY` vs `FLAGSMITH_ENVIRONMENT_KEY`):** Adding a zero-DB dark fast-path in `/api/kb/search/route.ts` and `cc-dispatcher.ts` checked `process.env.FLAGSMITH_SERVER_KEY` (which is never set in production — `lib/feature-flags/server.ts` reads `process.env.FLAGSMITH_ENVIRONMENT_KEY`), which would have silently kept Flagsmith per-role/per-org dark-launch targeting permanently bypassed when `FLAG_KB_SEMANTIC_SEARCH=0`.
2. **POSIX `lstat(2)` leaf-only symlink bypass:** Checking `fs.lstatSync(path.join(workspaceRoot, relPath))` only rejects symlinks at the final path component while silently traversing intermediate directory symlinks (e.g., `knowledge-base/project/linkdir -> /outside` or `-> ../../archive`), letting tampered `index.sqlite` rows bypass Concierge filtering or survive Art. 17 pruning.
3. **Art. 17 delete-only prune corrupting `meta.write_gen` and racing in-flight jobs / reaps:** Calling `syncCorpus()` on KB delete/sync while `kb-semantic-search` was toggled OFF violated CLO's dark-launch boundary (reading and upserting new Markdown files while OFF) and stalled on O(corpus) hashing. Replacing it with a delete-only SQL pass initially used `CAST(value AS INTEGER) + 1` on `store.mjs`'s `<uuid>:<seq>` `write_gen` format (collapsing hex UUIDs starting with `a-f` to `'1'`, risking `vectorMatrixLru` collisions) and ran `PRAGMA incremental_vacuum` before `evictAllVectorCaches()`.
4. **`Promise.race` backpressure & unhandled rejection leak on `embedQuery` timeout:** Decrementing `activeQueryCount` in the outer `try/finally` after a timeout freed the concurrency slot while the serialized ONNX call remained queued, and left the losing `queryOp` promise unhandled if it later rejected on shutdown.
5. **Follow-through script bash traps:** Unquoted `${VAR:-{"data":[]}}` in bash test mocks truncated at the inner `}`, and extracting `SENTRY_EVENTS_URL=".../events/"` to a separate variable broke `lint-followthrough-varq-ban.sh` rule 6 (which requires `start=`+`end=` or `sort=` on the same logical line as `/events/`).

## Solution

- **Dual-bundle singleton + native ESM load:** Anchored both `kb-semantic-service.ts` runtime (`Symbol.for("soleur.kbSemantic.hostedRuntime")`) and `workspace-reap-guard.ts` (`Symbol.for("soleur.workspaceReapGuard")`) on `globalThis`, loaded the 4 byte-identical `.mjs` mirrors via native Node ESM `import(/* webpackIgnore: true */ pathToFileURL(...))`, tracked every foreground and background `openStore` handle in `rt.openStores`, and re-checked `rt.shuttingDown || rt.integrityTripped || isWorkspaceBeingReaped(workspaceId)` after every async boundary (`loadKbSemanticModules`, `abortAndEvictWorkspaceSemanticIndex`) before opening SQLite or calling `removeWorkspaceDir`.
- **Strictly delete-only Art. 17 prune (`pruneDeletedKbSemanticDocs`):** Aborts/awaits `inFlightJobs`, never reads or upserts Markdown content, validates every row with segment-walking `fileExistsRegularNoFollowWithin(workspaceRoot, relPath)` (`lstatSync` on every intermediate and leaf segment + `realpathSync` containment), preserves `<instanceId>:<seq + 1>` in `meta.write_gen`, calls `evictAllVectorCaches()` immediately after `COMMIT` before best-effort `PRAGMA incremental_vacuum`, and self-heals `SQLITE_CORRUPT`/`SQLITE_NOTADB` via `verifyIntegrity: true`.
- **Exact Flagsmith fast-path parity:** Checked `process.env.FLAGSMITH_ENVIRONMENT_KEY?.trim()` and strict `process.env.FLAG_KB_SEMANTIC_SEARCH === "1"` (matching `lib/feature-flags/server.ts:envIsOn()`), with tests asserting `"true"` does not bypass.
- **True ONNX backpressure tracking:** Wrapped `base.embedQuery(text)` in `Promise.resolve().then(...)` and attached `.then(..., () => {}).finally(...)` directly to `queryOp` so `activeQueryCount` and `embedderInitInFlight` clear only when ONNX actually settles.

## Key Insight

- **A fix-round review is worth its weight in gold:** The 6-seat `--fix-round` caught a silent P1 production regression (`FLAGSMITH_SERVER_KEY` vs `FLAGSMITH_ENVIRONMENT_KEY`) and three real P2s (intermediate-directory `lstat` bypass, `meta.write_gen` `<uuid>:<seq>` collision, post-await reap TOCTOU) that were introduced by the first fix commit itself.
- **Always read the canonical helper before duplicating its env-var or state format:** Both `FLAGSMITH_ENVIRONMENT_KEY` (`lib/feature-flags/server.ts`) and `meta.write_gen` (`store.mjs:bumpWriteGen`) were one-file reads away; writing from memory produced silent mismatches that only real-contract inspection caught.

## Session Errors

1. **Wrong Flagsmith env var (`FLAGSMITH_SERVER_KEY` instead of `FLAGSMITH_ENVIRONMENT_KEY`) in fast-path short-circuit** — Recovery: Caught by fix-round `performance-oracle`; updated `route.ts`, `cc-dispatcher.ts`, and both test suites to `FLAGSMITH_ENVIRONMENT_KEY` + strict `=== "1"`. **Prevention:** Always read the canonical flag helper (`apps/web-platform/lib/feature-flags/server.ts`) before introducing any env-var fast-path, and prefer exporting a shared `isFlagsmithConfigured()` helper rather than re-reading env vars across call sites.
2. **Intermediate-directory symlink bypass in leaf-only `lstatSync` (`fileExistsRegularNoFollow`)** — Recovery: Caught by fix-round `security-sentinel`; replaced with segment-walking `fileExistsRegularNoFollowWithin(workspaceRoot, relPath)` plus `realpathSync` containment and a dedicated unit test. **Prevention:** Never use bare leaf `lstatSync(path.join(root, rel))` for containment; always walk every path segment from `realpathSync(root)` with `lstatSync` and assert prefix containment.
3. **`meta.write_gen` `<uuid>:<seq>` overwritten by SQL `CAST(value AS INTEGER) + 1` in `pruneDeletedKbSemanticDocs`** — Recovery: Caught by fix-round `data-integrity-guardian`; computed `<instanceId>:<seq + 1>` in JS matching `store.mjs:bumpWriteGen`, evicted `vectorMatrixLru` before best-effort `PRAGMA incremental_vacuum`, and added an explicit format assertion in `kb-semantic-service.test.ts`. **Prevention:** Read the owning store's serialization/invalidation helper (`store.mjs:bumpWriteGen`) before writing raw SQL against its `meta` table.
4. **Bash `${VAR:-{"data":[]}}` brace truncation in soak test mock & Rule-6 `/events/` variable extraction in `kb-semantic-oom-soak-13311.sh`** — Recovery: Assigned `default_body='{"data":[]}'` before expansion and inlined the hard-pinned Sentry URL on the bounded `start=&end=&sort=-timestamp` line; verified with `kb-semantic-oom-soak-13311.test.sh` (19/19) and `lint-followthrough-varq-ban.sh`. **Prevention:** Never embed JSON braces `{...}` inside `${VAR:-...}` parameter expansions in bash; keep hard-pinned `/events/` URLs on the same logical line as `start=`/`end=`/`sort=` so `lint-followthrough-varq-ban.sh` Rule 6 passes immediately.
5. **Missing `test/kb-semantic-mirror.test.ts` in `apps/web-platform/test/repo-wide-suites.ts`** — Recovery: Caught immediately by `test/repo-wide-containment.test.ts`; added in alphabetical order. **Prevention:** Whenever adding a Vitest file under `apps/web-platform/test/` that reads files outside `apps/web-platform/`, add it to `REPO_WIDE_SUITES` in `apps/web-platform/test/repo-wide-suites.ts` and run `test/repo-wide-containment.test.ts`.
6. **Wrong Vitest mock module path (`@/server/tenant-db` vs `@/lib/supabase/tenant`), `await import` in non-async Bun test, `lint-shell-capture-exit.py` `|| true` omissions, and wrong Privacy Policy Anthropic section cross-reference (`Section 5.4` vs `Section 5.1`)** — Recovery: Fixed each immediately after local Vitest/Bun/linter/legal-fix-round feedback. **Prevention:** Grep the exact import specifier and target section heading before writing mocks or legal cross-references, and always run `lint-shell-capture-exit.py` after editing any shell script or `.test.sh` file.

## Tags
category: engineering
module: apps/web-platform/server/kb-semantic-service.ts
