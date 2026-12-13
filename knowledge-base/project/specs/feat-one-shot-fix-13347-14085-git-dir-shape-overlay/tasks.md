# Tasks: Fix #13347 (`host git refused: git-dir-shape`) and #14085 (`git-data-overlay` shallow file race)

- **Branch:** `feat-one-shot-fix-13347-14085-git-dir-shape-overlay`
- **Plan:** `knowledge-base/project/plans/2026-12-13-fix-13347-14085-git-dir-shape-overlay-plan.md`
- **Decisions:** `knowledge-base/project/specs/feat-one-shot-fix-13347-14085-git-dir-shape-overlay/decision-challenges.md`
- **Issues:** `#13347`, `#14085` (blocking J-b2 flip `#12867`, CTO T6)

## Phase 1: Failing Regression Tests (TDD Red)

- [ ] **1.1** Add failing unit + real-git tests in `apps/web-platform/test/host-git.test.ts` covering:
  - 0-byte plain single-link `objects/info/alternates` passes `assertWorkspaceGitShape` / `hostGitInvocation` and real `git` exits 0 without borrowing objects from another repo.
  - Non-empty, 1-byte (`"\n"`), symlink-to-`/dev/null`, hardlinked 0-byte (`linkSync`, `nlink === 2`), directory, and FIFO `objects/info/alternates` throw `HostGitRefusedError("git-dir-shape", "redirect-alternates")`.
  - 0-byte `commondir`, `objects/info/http-alternates`, and `info/grafts` still throw with `redirect-commondir`, `redirect-http-alternates`, and `redirect-grafts`.
  - Every `HostGitDirShapeDetail` branch (`not-dir`, `symlink`, `walk-depth`, `walk-entries`, `readdir-error`) emits its closed sub-reason and zero paths in `err.message`.
- [ ] **1.2** Add failing unit tests in `apps/web-platform/test/git-isolated-push-dir.test.ts` covering:
  - 0-byte plain single-link `objects/info/alternates` and full SDK `objects/info/` layout (`.claude-sandbox-noreplace/`, `commit-graphs/.claude-sandbox-noreplace/`) pass.
  - 1-byte, populated, hardlinked 0-byte (`nlink === 2`), symlink-to-`/dev/null`, and directory `objects/info/alternates` plus 0-byte `objects/info/http-alternates` throw `IsolatedPushDirRefusal("object_store_redirect")`.
  - `h.lstatFault` on `objects/info/alternates`: `ENOENT` skips cleanly (passes) and `EACCES` throws `IsolatedPushDirRefusal("setup_failed")`.
- [ ] **1.3** Add failing real-git concurrency tests in `apps/web-platform/test/ensure-workspace-repo-ancestry-real-git.test.ts` using **async `execFile` (`promisify(execFile)`)** (not synchronous `execFileSync`) in both `graftFn` and `H.fetchImpl` under the real unmocked `withWorkspacePermissionLock`:
  - Two concurrent `ensureWorkspaceRepoCloned` calls against a `.git`-less workspace + divergent shallow store with delayed `git-upload-pack`: both return `"ok"`, `graftFn` runs once, `fetchFromGitData` runs once, `reportSilentFallback` called 0 times, rescue branch created, and an ordering witness proves Caller 2 resolves only after Caller 1 finishes overlay.
  - Lock-release recovery: Caller 1's `graftFn` rejects → returns `"failed"` and releases lock; queued Caller 2 retries cleanly and returns `"ok"`.
- [ ] **1.4** Add failing consumer tests in their unmocked suites:
  - `apps/web-platform/test/host-git-consumers-real-git.test.ts`: post-SDK `.git/` layout passes `ensureGitDataRemote`, `checkpointInflightWork`, and `syncPush` (without mutating `canaryCheckedRuns` or `residualRows`).
  - `apps/web-platform/test/worktree-config-seed.test.ts`: post-SDK `.git/` layout passes `seedWorktreeConfig` with zero `reportSilentFallback` calls; `commondir` refusal reports `"worktree-config-seed refused: git-dir-shape"` with `extra.detail === "redirect-commondir"`.
  - `apps/web-platform/test/git-data-replication.test.ts` (`describe("replicateToGitData — real git store ...")`): `ensureGitDataRemote` → `replicateToGitData` refusal on `commondir` routes to `op: "git_data_replication_refused"` with `extra.detail === "redirect-commondir"` and zero raw `workspaceId` in captured or re-thrown error; post-SDK 0-byte `objects/info/alternates` replicates cleanly.

## Phase 2: Core Fixes for #13347 (`host-git.ts`, `git-isolated-push-dir.ts`, Consumers)

- [ ] **2.1** Update `apps/web-platform/server/host-git.ts`:
  - Keep `import { accessSync, constants, lstatSync, readdirSync, statSync, type Stats } from "node:fs";` on **one single line** (layering regex pin in `host-git.test.ts`).
  - Export `HostGitDirShapeDetail` union and add optional `readonly detail?: HostGitDirShapeDetail` to `HostGitRefusedError` (`super(detail ? \`host git refused: ${reason} (${detail})\` : \`host git refused: ${reason}\`)`).
  - Export `isInertSandboxAlternatesAnchor(st)` (`!st.isSymbolicLink() && st.isFile() && st.size === 0 && st.nlink === 1`, requiring `lstatSync` `Stats`).
  - Update `assertWorkspaceGitShape` to pass closed `HostGitDirShapeDetail` on every refusal and admit ONLY 0-byte plain single-link `objects/info/alternates`.
- [ ] **2.2** Update `apps/web-platform/server/git-isolated-push-dir.ts`:
  - Import `isInertSandboxAlternatesAnchor` from `./host-git`.
  - In `assertObjectStorePlain` (`name === "info"`), keep `http-alternates` unconditionally refused (`object_store_redirect`); for `alternates`, call `lstatSync(join(objects, name, e.name))` (skip on `ENOENT`, refuse unless `isInertSandboxAlternatesAnchor(st)`).
- [ ] **2.3** Propagate `detail` in structured logs and Sentry `extra` across all 6 `HostGitRefusedError` consumers while preserving existing `err.reason` and consumer message strings:
  - `apps/web-platform/server/connected-repo-git.ts` (`mirrorGitRefusal`)
  - `apps/web-platform/server/worktree-config-seed.ts` (`seedWorktreeConfig`)
  - `apps/web-platform/server/git-data-replication.ts` (attach `{ cause: err }` in `ensureGitDataRemote`; unwrap + report + re-throw `hostGitRefusal ?? err` under `op: "git_data_replication_refused"` in `replicateToGitData`; never repeat `"git_data_replication_success=1"` in comments)
  - `apps/web-platform/server/context-queries-hook.ts`
  - `apps/web-platform/server/workspace.ts` (`provisionWorkspace`)
  - `apps/web-platform/server/session-sync.ts` (`autoCommit`)

## Phase 3: Core Fix for #14085 (`ensure-workspace-repo.ts`)

- [ ] **3.1** Update `apps/web-platform/server/ensure-workspace-repo.ts`:
  - Keep stateless/in-memory pre-lock fast exits (`installationId === null || !repoUrl`, `isWorkspaceBeingReaped`).
  - Wrap decision, stale-pointer heal, `isValidGitWorkTree` fast path, empty-corrupt heal, URL validation, `graftFn`, `seedWorktreeConfig`, and `fetchFromGitData` + overlay ancestry/reset inside ONE outer `withWorkspacePermissionLock(workspacePath, async () => { ... })`.
  - Remove all three inner `withWorkspacePermissionLock` calls (zero nesting), re-check `isWorkspaceBeingReaped` inside the lock, preserve the two `.git`-targeting `rm()` sites and their `try/catch` error handlers, keep the post-`graftFn` `isValidGitWorkTree` guard, and document the non-re-entrant caller precondition on `ensureWorkspaceRepoCloned`.
- [ ] **3.2** Update `apps/web-platform/test/ensure-workspace-repo.test.ts` (`file-pointer heal: a racer that grafts a valid .git mid-lock`) for the single outer lock invariant.

## Phase 4: Guard Mutation Anchor, ADR Addenda, and Full Verification

- [ ] **4.1** Update `G1-HD8-isolated-dir-allows-an-alternates-chain-file` in `apps/web-platform/test/approval-guard1-mutation.test.sh` to match the updated `git-isolated-push-dir.ts` block and verify the `G1-HD8` mutant is KILLED.
- [ ] **4.2** Append dated `2026-12-13 (#13347)` addenda to:
  - `knowledge-base/engineering/architecture/decisions/ADR-050-likec4-runtime-rerender-via-out-of-process-cli.md`
  - `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md`
- [ ] **4.3** Run full verification battery and confirm exit 0:
  - Vitest: `host-git.test.ts`, `host-git-consumers-real-git.test.ts`, `git-isolated-push-dir.test.ts`, `push-branch-isolated-real-git.test.ts`, `worktree-config-seed.test.ts`, `git-data-replication.test.ts`, `git-data-remote-url-wrapper.test.ts`, `ensure-workspace-repo.test.ts`, `ensure-workspace-repo-ancestry-real-git.test.ts`, `ensure-workspace-repo-graft-race.test.ts`, `server/ensure-workspace-repo-write-boundary.test.ts`.
  - Shell/parity suites: `apps/web-platform/test/approval-guard1-mutation.test.sh` (`G1-HD8` / `ISOD` rows), `apps/web-platform/infra/git-data-stale-clone-push.test.sh`, `plugins/soleur/test/c4-count-parity.test.sh`.
  - Typecheck (`tsc --noEmit`) + ESLint on all touched files (zero new unused vars/imports).
