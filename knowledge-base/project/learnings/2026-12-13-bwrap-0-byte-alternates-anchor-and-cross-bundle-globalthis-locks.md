---
title: "Learning: bwrap 0-byte alternates anchor, cross-bundle globalThis locks, and .cause PII leaks"
date: 2026-12-13
category: bug-fixes
module: web-platform/server
issues: [13347, 14085, 14110]
pr: 14088
tags: [host-git, bwrap, claude-agent-sdk, git-data, concurrency, globalthis, pii, testing]
---

# Learning: bwrap 0-byte alternates anchor, cross-bundle globalThis locks, and `.cause` PII leaks

## Problem

Two fleet-wide production faults blocked the J-b2 jump-holder flip (`#12867`):

1. **`#13347` (`host git refused: git-dir-shape`):** After any Linux bubblewrap (`bwrap`) agent turn using `@anthropic-ai/claude-agent-sdk@0.3.321` (vendored CLI `2.1.321`, `tengu_enchanted_kite`), every subsequent host-side `git` call on the workspace refused with `host git refused: git-dir-shape` (no sub-reason), breaking `replicateToGitData`, `seedWorktreeConfig`, `createIsolatedPushDir`, and `session-sync`.
2. **`#14085` (`git-data-overlay` `fatal: shallow file has changed since we read it`):** Concurrent cold dispatches (`cc-dispatcher`, `cc-reprovision`, `agent-runner`, and `workspace-reconcile-on-push`) ran `ensureWorkspaceRepoCloned` (`isValidGitWorkTree` -> `graftFn` -> `seedWorktreeConfig` -> `fetchFromGitData` `--update-shallow`) outside `withWorkspacePermissionLock`, causing concurrent `git fetch --update-shallow` processes to race on `.git/shallow`.

## Solution

1. **Allow ONLY the exact inert bwrap mount anchor (`#13347`):**
   - Vendored CLI `xo()` creates a permanent 0-byte plain regular single-link `.git/objects/info/alternates` (`mode 0644`, `nlink === 1`) via `O_CREAT|O_EXCL` as a `bwrap --ro-bind` mount anchor and leaves it on disk. Real `git 2.56.1` treats a 0-byte `alternates` file as inert (whereas 0-byte `commondir` fails closed with exit 128).
   - Exported `isInertSandboxAlternatesAnchor(st)` (`!st.isSymbolicLink() && st.isFile() && st.size === 0 && st.nlink === 1`) from leaf `apps/web-platform/server/host-git.ts` and reused it in sibling `apps/web-platform/server/git-isolated-push-dir.ts` (`assertObjectStorePlain`), re-anchoring Guard 1 `G1-HD8` in `apps/web-platform/test/approval-guard1-mutation.test.sh`.
   - Kept `commondir`, `objects/info/http-alternates`, and `info/grafts` unconditionally refused even at 0 bytes; added closed path-free `HostGitRefusedError.detail` across all 6 consumers; attached `{ cause: err }` in `ensureGitDataRemote` **only** when `err instanceof HostGitRefusedError` (scrubbing non-refusal error messages via `scrubErasureDetail` and omitting unscrubbed `.cause` so pino `pino-std-serializers` and Sentry `LinkedErrors` cannot walk raw `workspaceId`/paths).
2. **Serialize the full cold-clone + overlay window across BOTH server bundles (`#14085`):**
   - Wrapped `ensureWorkspaceRepoCloned` in one outer `withWorkspacePermissionLock(workspacePath, ...)` (removing the 3 inner lock acquisitions to prevent self-deadlock).
   - Anchored `_locks` in `apps/web-platform/server/workspace-permission-lock.ts` on `globalThis[Symbol.for("soleur.workspacePermissionLocks")]` (mirroring `workspace-reap-guard.ts`) because `dist/server/index.cjs` (`cc-dispatcher`, `cc-reprovision`, `agent-runner`) and `.next/server/**` (`/api/inngest` -> `workspace-reconcile-on-push`) run in the same Node process with separate module instances.
   - Added non-re-entrant `await withWorkspacePermissionLock(workspacePath, () => isReadyGitWorkTree(workspacePath))` barriers in `cc-reprovision.ts` and `workspace-reconcile-on-push.ts`, releasing the lock before invoking `ensureWorkspaceRepoCloned`.
   - Deferred untouched pre-existing sibling gaps (`SE-3`/`SE-4`/`SE-6`) to `#14110` per CTO ruling row 8.

## Key Insight

- **Module-local registries silently split across the Next.js / custom-server bundle boundary:** Any in-process lock map or guard shared between `dist/server/index.cjs` and `.next/server/**` MUST be anchored on `globalThis[Symbol.for("soleur.<name>")]` and tested via `vi.resetModules()` + dynamic re-import.
- **`Error.cause` is a PII egress channel even when `Error.message` is scrubbed:** Both `pino-std-serializers` and Sentry `LinkedErrors` serialize `.cause` recursively, while `redactErrorForEmit` only redacts emails (not UUIDs or paths). Only attach `{ cause }` when the cause is itself path-free and ID-free (e.g. `HostGitRefusedError`).
- **Never test async lock barriers with guessed microtask loops (`for (let i = 0; i < N; i++) await Promise.resolve()`):** Dynamic `import()` and custom thenables consume more than 10 microtasks, making an undersized loop vacuously pass even with the lock deleted. Latch the step immediately preceding the lock and drain the entire microtask queue with `await new Promise<void>((r) => setImmediate(r))`.
- **Non-vacuous `lstatSync` tests must point a symlink at a 0-byte regular file:** A symlink to `/dev/null` is caught by `st.isFile() === false` even under `statSync`; only a symlink to a 0-byte plain file (`nlink === 1`) distinguishes `lstatSync` from `statSync`.

## Session Errors

1. **`gh issue view 13347 --comments --json comments` failed (mutually exclusive flags)** — Recovery: switched to `--json comments`. — **Prevention:** Never combine `--comments` with `--json` on `gh issue view`; use `--json comments` alone.
2. **`npx vitest run ... --reporter=basic` failed (Vitest v4 removed `basic` reporter)** — Recovery: dropped `--reporter=basic` and redirected output to a temp log file. — **Prevention:** Use Vitest v4's default or `dot`/`verbose` reporter when running targeted suites.
3. **`edit_file` on `ADR-050` missed one opening backtick and `test/workspace.test.ts` matched two occurrences of `await provisionWorkspace(userId);`** — Recovery: read exact surrounding lines and restored the healthy-case call at line 104. — **Prevention:** Include unique surrounding context on `edit_file` targets whenever a statement can repeat in a test file.
4. **`npx tsc --noEmit` without heap cap stalled >4.5 min under GC pressure** — Recovery: killed and re-ran with `NODE_OPTIONS="--max-old-space-size=6144" npx tsc --noEmit` (~40s). — **Prevention:** Always pass `NODE_OPTIONS="--max-old-space-size=6144"` for `apps/web-platform` `tsc --noEmit`.
5. **Running `approval-guard1-mutation.test.sh` concurrently with `tsc` + 188 `session-sync` tests caused a 16s timeout in `decide-boundary.test.ts`** — Recovery: re-ran `G1-HD8` alone after `tsc` finished (`KILLED`, 494/494 checks). — **Prevention:** Run heavy mutation/tsc verification sequentially rather than saturating CPU across parallel Node processes.
6. **Skipped re-running `tsc --noEmit` after the `5440176c59` review-fix commit, letting a TS2322 union-narrowing error in `git-data-replication.ts` reach CI (`web-platform-build`)** — Recovery: ran `tsc --noEmit`, narrowed `refusal` via `hostGitRefusal ?? (err instanceof GitDataUrlRewriteError ? err : undefined)`, and verified `TSC_RC=0`. — **Prevention:** Always re-run `NODE_OPTIONS="--max-old-space-size=6144" npx tsc --noEmit` after every review-fix commit before pushing.
7. **New plan's `credentials_required` line broke `preflight-discoverability-test.test.ts` `G1` baseline (`116 -> 117`) in CI `test-bun`** — Recovery: updated `BASELINE_DECLARED_PROBES` to `117` with the required `PLACEMENT`/`TRUTH`/`NO SUBSTITUTE` justification and fixed the env var name in the plan to `BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}`. — **Prevention:** Whenever a plan adds `credentials_required:` under `## Observability`, run `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` before pushing.
8. **First round of fix-round-2 `ensureGitDataRemote` PII fix kept `{ cause: err }` unconditionally, and `workspace-reconcile-on-push.test.ts` used a 10-tick `Promise.resolve()` loop (vacuous against ≥12-tick handler path)** — Recovery: restricted `{ cause: err }` to `HostGitRefusedError` only and switched the barrier tests to `reachedMembers` latch + `setImmediate` drain. — **Prevention:** Audit `.cause` serialization for PII on every error wrapper, and always use `setImmediate` (never fixed microtask counts) to test async lock barriers.
9. **Stray untracked file `24` created in worktree root from an accidental shell redirect (`24`)** — Recovery: inspected and removed `24` before staging/shipping. — **Prevention:** Inspect `git status -sb` before every commit/push and remove stray redirect artifacts immediately.

## Tags

category: bug-fixes
module: web-platform/server
