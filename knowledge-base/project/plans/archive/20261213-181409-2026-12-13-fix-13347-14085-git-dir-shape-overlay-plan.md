---
title: "fix: allow SDK 0-byte alternates anchor in host-git and serialize git-data overlay (#13347, #14085)"
type: fix
date: 2026-12-13
slug: fix-13347-14085-git-dir-shape-overlay
branch: feat-one-shot-fix-13347-14085-git-dir-shape-overlay
issue: 13347
issues: [13347, 14085]
closes: [13347, 14085]
priority: p1-high
domain: engineering
lane: single-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix: allow SDK 0-byte alternates anchor in host-git and serialize git-data overlay (#13347, #14085)

## Enhancement Summary

**Deepened on:** 2026-12-13
**Sections enhanced:** Root Cause Evidence, Design & Security Analysis, Implementation Tasks, Test Scenarios, Files to Edit, Scope Check, Acceptance Criteria, Domain Review
**Agents used:** `soleur:engineering:cto` (5 technical rulings), `soleur:product:cpo` (plan-time sign-off: `approved`), Deepen Security & Edge-Case Reviewer

### Key Improvements
1. **Closed all 6 `HostGitRefusedError` consumer sites consistently:** Added `apps/web-platform/server/session-sync.ts` (`autoCommit`) to `## Files to Edit`, `Phase 2.3`, `## Observability`, `## Scope Check`, and `AC2` so auto-commit refusals also carry `extra.detail`, and specified re-throwing `hostGitRefusal ?? err` in `replicateToGitData` so callers never receive a `workspaceId`-bearing wrapper.
2. **Eliminated two vacuous-test / mock-collision traps before `work`:** Moved the real `seedWorktreeConfig` post-SDK test to `worktree-config-seed.test.ts` (mocked to `vi.fn()` in `host-git-consumers-real-git.test.ts`) and moved the `ensureGitDataRemote` → `replicateToGitData` refusal-routing test to `git-data-replication.test.ts` (`sshWithPrivateKeyAuth` is unmocked in `host-git-consumers-real-git.test.ts`), while preserving `canaryCheckedRuns`/`residualRows` counts.
3. **Eliminated an event-loop blocking trap in the `#14085` concurrency test:** Pinned `Phase 1.3` (`ensure-workspace-repo-ancestry-real-git.test.ts`) to use **async `execFile` (`promisify(execFile)`)** (not the file's sync `execFileSync` helper) in both `graftFn` and `H.fetchImpl`, plus an explicit ordering witness and a Caller-1-failure lock-release recovery row.
4. **Pinned single-line import and single-occurrence marker constraints:** Documented `host-git.test.ts`'s single-line `/^import .* from "([^"]+)";$/gm` layering regex (keep `node:fs` import with `, type Stats` on one line), `git-data-replication.test.ts`'s exact-once `"git_data_replication_success=1"` server-tree assertion, `git-isolated-push-dir.test.ts` `h.lstatFault` `ENOENT`/`EACCES` coverage, and the exact path `apps/web-platform/infra/git-data-stale-clone-push.test.sh`.

### New Considerations Discovered
- `apps/web-platform/server/git-isolated-push-dir.ts` (`assertObjectStorePlain`) refuses the exact same SDK-created 0-byte `.git/objects/info/alternates` across 5 live push/sync paths (`session-sync`, `push-branch`, `kb-sync-publish`, `kb-sync-held-refresh`, `workspace-sync`); CTO ruled fixing it in this PR alongside Guard 1 `G1-HD8` in `approval-guard1-mutation.test.sh`.
- `ensureGitDataRemote` wraps `HostGitRefusedError` in a plain `Error` (embedding raw `workspaceId`), causing `replicateToGitData` to miss its `instanceof HostGitRefusedError` branch and misroute refusals to `op: "git_data_replication_push"` instead of `op: "git_data_replication_refused"`.

## Overview

Two production bugs block the J-b2 infrastructure flip (`#12867`, CTO T6 gate):

1. **Ref #13347 — Fleet-wide `host git refused: git-dir-shape` after bwrap sandbox turns:** Live telemetry shows `git_data_replication_success=1` is `0` across `web-1` and `web-2` over 30 days. Fresh clones pass `seedWorktreeConfig` (`assertWorkspaceGitShape`) cleanly, then a single sandboxed Claude Agent SDK (`@anthropic-ai/claude-agent-sdk@0.3.321` / vendored CLI `2.1.321`) turn runs under Linux `bwrap`, and every subsequent host-side git operation (`ensureGitDataRemote` → `replicateToGitData`, `inflight-checkpoint`, `session-sync`, `worktree-config-seed`, `context-queries-hook`, and push-reconcile webhooks) fails with `HostGitRefusedError: host git refused: git-dir-shape`. The sibling isolated-push guard (`apps/web-platform/server/git-isolated-push-dir.ts`) refuses the exact same file with `IsolatedPushDirRefusal("object_store_redirect")`, blocking `session-sync`, `push-branch`, `kb-sync-publish`, `kb-sync-held-refresh`, and `workspace-sync`.
2. **Ref #14085 — `git-data-overlay` fails with `warning: no common commits` / `fatal: shallow file has changed since we read it` on fresh `--depth 1` clones:** On `soleur-web-2` (`2026-12-13T11:21:55.561734Z`, workspace `754ee124-706a-4f21-a4f4-e828257b0380`), `fetchFromGitData` failed 3 seconds after `op: git-data-overlay-not-descendant` (`11:21:52.565Z`) and emitted an `ensure-workspace-repo silent fallback` (`op: git-data-overlay`) row, which `scripts/jump-flip-preflight.sh` (`it_uf_c`) treats as a hard 24h `bad` fault.

Both root causes were reproduced locally in `/tmp` on 2026-12-13 against real `git 2.56.1`, real `bubblewrap 0.13.1`, and the real vendored `@anthropic-ai/claude-agent-sdk@0.3.321` / CLI `2.1.321` binary. This plan implements the CTO-ruled fixes for both bugs, adds a closed-vocabulary path-free sub-reason to `HostGitRefusedError`, aligns the sibling `git-isolated-push-dir.ts` guard and Guard 1 mutation test, updates ADR-050 and ADR-309 with dated addenda, and adds deterministic real-git and real-lock regression tests.

## Root Cause Evidence (Measured Locally)

### 1. Bug #13347: Vendored CLI `2.1.321` pre-creates a permanent 0-byte `.git/objects/info/alternates` mount anchor

**Static inspection of vendored CLI binary (`apps/web-platform/node_modules/@anthropic-ai/claude-agent-sdk-linux-x64/claude`, CLI `2.1.321` / SDK `0.3.321`):**

- In the Linux sandbox write-deny builder `xo(X, ue)` (around byte offset `290637000`):
  - `aa = x()==="linux" || x()==="wsl"` (`true` on Linux).
  - `Fc = aa && Rt("tengu_enchanted_kite", { safe: true })` (`true` by default).
  - `xt = (Fc || Gd) && Mv(X) && Mv(Ut(X, "objects")) && Mv(Ut(X, "objects", "info"))` — `true` for every standard `git clone --depth 1` repo (confirmed locally: `git clone --depth 1` creates `.git/objects/info/`).
  - In `for (let He of ["alternates", "http-alternates"])`: when `He === "alternates" && xt`, the CLI calls `In(X, "objects", "info", "alternates")` → `h$(X, "objects", "info", "alternates")` (byte offset `290763385`), which opens `.git/objects/info/alternates` with `"wx"` (`O_CREAT | O_EXCL`, 0 bytes, regular file, mode `0644`, `nlink=1`) and closes it, then appends it to `denyWithinAllow` so `bwrap` mounts `--ro-bind` over it inside the sandbox.
  - Because `h$()` pre-creates the file *before* `bwrap` starts (rather than registering it in `bwrap`'s `$E` temporary placeholder cleanup set), the CLI **intentionally leaves the 0-byte file on disk permanently** after the sandbox exits.

**Live reproduction (2026-12-13, `/tmp`, real `git 2.56.1` + real `bwrap 0.13.1` + real `@anthropic-ai/claude-agent-sdk@0.3.321` against a local stub HTTP server running one `Bash: true` turn):**

Before turn: `.git/objects/info` existed and was empty; `assertWorkspaceGitShape` passed.
After one real SDK sandboxed turn (`SDK result subtype: success`), exact diff inside `.git/`:

```text
NEW: {"rel":"branches","kind":"dir","size":40,"nlink":2,"mode":"755"}
NEW: {"rel":"config.worktree","kind":"file","size":0,"nlink":1,"mode":"644"}
NEW: {"rel":"info/.claude-sandbox-noreplace","kind":"dir","size":40,"nlink":2,"mode":"755"}
NEW: {"rel":"objects/info/.claude-sandbox-noreplace","kind":"dir","size":40,"nlink":2,"mode":"755"}
NEW: {"rel":"objects/info/alternates","kind":"file","size":0,"nlink":1,"mode":"644"}
NEW: {"rel":"objects/info/commit-graphs","kind":"dir","size":60,"nlink":3,"mode":"755"}
NEW: {"rel":"objects/info/commit-graphs/.claude-sandbox-noreplace","kind":"dir","size":40,"nlink":2,"mode":"755"}
NEW: {"rel":"remotes","kind":"dir","size":40,"nlink":2,"mode":"755"}
```

- `apps/web-platform/server/host-git.ts` `assertWorkspaceGitShape()` checks `REDIRECTING_GIT_FILES = ["commondir", "objects/info/alternates", "objects/info/http-alternates", "info/grafts"]` and unconditionally refuses whenever `lstatSync(join(gitDir, rel))` does not throw `ENOENT`. Thus the SDK's permanent 0-byte `objects/info/alternates` trips `HostGitRefusedError("git-dir-shape")` on every subsequent host git call across the fleet.
- Sibling hit: `apps/web-platform/server/git-isolated-push-dir.ts` `assertObjectStorePlain()` checks `if (name === "info" && (e.name === "alternates" || e.name === "http-alternates")) throw new IsolatedPushDirRefusal("object_store_redirect")` — unconditionally refusing the exact same 0-byte file on all five isolated-push consumers (`session-sync.ts`, `push-branch.ts`, `kb-sync-publish.ts`, `kb-sync-held-refresh.ts`, `workspace-sync.ts`).
- Secondary observability defect discovered during inspection: `apps/web-platform/server/git-data-replication.ts` `ensureGitDataRemote()` catches `HostGitRefusedError` and wraps it in a plain `new Error(...)` (without preserving `{ cause: err }` or re-throwing `HostGitRefusedError`), causing `replicateToGitData()`'s `if (err instanceof HostGitRefusedError)` classifier to miss it and misroute the event to `op: "git_data_replication_push"` (`"git-data replication push failed"`) instead of `op: "git_data_replication_refused"`.

**Real `git 2.56.1` behavior on 0-byte regular files (measured locally 2026-12-13 in `/tmp`):**

| 0-byte regular file (`nlink=1`) | `git status` | `git rev-parse HEAD` | `git fsck` | Borrows object from foreign repo? | Verdict |
|---|---|---|---|---|---|
| `objects/info/alternates` | rc=0, empty stderr | rc=0, empty stderr | rc=0, empty stderr | `False` (non-empty control: `True`) | Inert; safe to allow under strict predicate |
| `objects/info/http-alternates` | rc=0, empty stderr | rc=0, empty stderr | rc=0, empty stderr | `False` | Keep unconditionally refused (no SDK producer; CTO Item 1) |
| `commondir` | **rc=128** (`fatal: failed to read .../commondir`) | **rc=128** | **rc=128** | `False` | Real git fails closed; MUST remain unconditionally refused |
| `info/grafts` | rc=0, deprecation hint on stderr | rc=0 | rc=0, deprecation hint | `False` | Keep unconditionally refused (no SDK producer; emits stderr noise) |

### 2. Bug #14085: Unserialized concurrent cold-dispatch `fetchFromGitData` races on `.git/shallow`

**Code inspection (`apps/web-platform/server/ensure-workspace-repo.ts`):**

- `ensureWorkspaceRepoCloned()` currently runs `isValidGitWorkTree()`, `graftFn()`, `seedWorktreeConfig()`, and `fetchFromGitData()` **outside** `withWorkspacePermissionLock(workspacePath, ...)`, acquiring the lock only for three narrow inner blocks (stale pointer `rm`, empty-corrupt `rm`, and the post-fetch ancestry check + `reset --hard`).
- When two concurrent cold callers arrive for the same `.git`-less workspace (e.g., two tabs, `cc-dispatcher` + `cc-reprovision`, or `workspace-reconcile-on-push` + `cc-dispatcher`):
  1. Both observe `!isValidGitWorkTree(ws)` and run `graftFn()` concurrently. Caller 1 wins `rename(tmp/.git, ws/.git)`. Caller 2 sees `isValidGitWorkTree(ws) === true`, skips `rename`, and returns normally.
  2. Both Caller 1 and Caller 2 proceed concurrently to `seedWorktreeConfig(ws)` and `fetchFromGitData(...)` (`git fetch --update-shallow`).
  3. Caller 1 rewrites `.git/shallow` (appending the store's shallow boundary), then checks `merge-base --is-ancestor` and logs `op: git-data-overlay-not-descendant` (`11:21:52.565Z`).
  4. Caller 2 (which already read the pre-Caller-1 `.git/shallow`) attempts to commit its shallow update 3 seconds later (`11:21:55.561Z`) and aborts with exit 128 `warning: no common commits` / `fatal: shallow file has changed since we read it` → caught as `ensure-workspace-repo silent fallback` (`op: git-data-overlay`).
- Two additional concurrency hazards share the same root cause:
  - `realGraftRepoClone`'s comment (`ensure-workspace-repo.ts` `realGraftRepoClone` doc) explicitly noted its unserialized working-tree `cp` loop is safe only while both racers converge to identical GitHub HEAD bytes ("If that premise ever changes, serialize via the existing `withWorkspacePermissionLock(workspacePath, …)` instead"). Sub-PR 3.D's git-data overlay (`reset --hard refs/remotes/git-data/<primary>`) broke that premise: a slow racer's `cp` can overwrite a post-overlay working tree back to stale GitHub HEAD bytes.
  - An unlocked `isValidGitWorkTree` fast path lets Caller 2 observe `.git` immediately after Caller 1's `rename` and return `"ok"` to launch a live agent session *while* Caller 1 is still running `fetchFromGitData` + `reset --hard`.

**Live reproduction (2026-12-13, `/tmp`, real `git 2.56.1`):**

Two concurrent `git fetch --update-shallow` processes against the same fresh `--depth 1` clone with a divergent shallow bare store (one delayed 1.0s after sending `want`/`shallow` lines):

```text
ws shallow BEFORE: ['4ae3b4ad6e511b9f5bb3db33022380e6c9c4e90d']
ws shallow AFTER:  ['4ae3b4ad6e511b9f5bb3db33022380e6c9c4e90d', '04620bf86bd53aa2fbcba8a91ce80382ad9ad46c']
proc1: rc=0  stderr='From file://.../git-data-store\n * [new ref] refs/soleur/worktrees/u1/heads/main -> git-data/main'
proc2: rc=128 stderr='error: Could not read 1a319762f7dc750d45c8e12f9fcdd267191bdacc\nfatal: shallow file has changed since we read it'
```

Sequential execution (same fixture, proc1 then proc2): both exit `0`, zero stderr on proc2.

## Research Insights

### Premise Validation (Phase 0.6)

- Checked `gh issue view 13347`, `gh issue view 14085`, and `gh issue view 12867`: all three are `OPEN`.
- Collision precheck (`plugins/soleur/scripts/collision-precheck.sh 13347` and `14085`): only our own draft PR `#14088` references these issues; one unrelated background `test-all.sh` process runs in sibling worktree `feat-credential-broker-pr3b2-11637`.
- Checked cited files on `HEAD` (`host-git.ts`, `git-isolated-push-dir.ts`, `ensure-workspace-repo.ts`, `git-data-client.ts`, `workspace-permission-lock.ts`, `git-data-replication.ts`, `session-sync.ts`): all exist and match the reported symptoms.
- Checked ADR corpus: ADR-050 (2026-11-09 follow-on) and ADR-309 (2026-11-06 addendum, item E5) both state unconditional refusal of `objects/info/alternates`; neither considered a 0-byte SDK bwrap mount anchor. Both receive dated 2026-12-13 addenda in this PR.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. Host-side git (`host-git.ts`) and isolated-push setup (`git-isolated-push-dir.ts`) accept a workspace carrying the Claude SDK's 0-byte plain single-link `.git/objects/info/alternates` mount anchor while continuing to refuse every non-empty, symlinked, hardlinked (`nlink > 1`), or non-regular `alternates` file as well as all `commondir`, `http-alternates`, and `info/grafts` entries.
2. Every `HostGitRefusedError` with `reason === "git-dir-shape"` carries a closed-vocabulary, path-free `detail` sub-reason visible in logs and Sentry without SSH across all 6 consumer sites, without breaking existing `err.reason` or consumer error-message contracts.
3. Concurrent calls to `ensureWorkspaceRepoCloned` for the same workspace serialize cleanly so `.git/shallow`, working-tree `cp`, and `reset --hard` never interleave, and no caller returns `"ok"` mid-overlay.

**Cut List:**
- New lock primitive (`ensureRepoLock` map) → Property 3 → already covered by `withWorkspacePermissionLock` (`apps/web-platform/server/workspace-permission-lock.ts`), which is already imported in `ensure-workspace-repo.ts`, keyed on `path.resolve(workspacePath)`, and used by `patchWorkspacePermissions` and `inflight-checkpoint`. Reusing it also serializes session-start permission patching and abort checkpoints against in-flight clone+overlay.
- Deleting `.git/objects/info/alternates` host-side after every turn → Property 1 → rejected: races with concurrent/next SDK bwrap `--ro-bind` startup (the SDK re-creates it on every turn anyway) and violates least-surprise mutation of `.git`. Allowing the provably inert 0-byte single-link regular file at the guard boundary is stateless and race-free.
- Retrying `fetchFromGitData` on `shallow file has changed` → Property 3 → treats the symptom instead of the race and leaves the `cp`-over-overlay and mid-overlay session-start hazards open. Serializing under `withWorkspacePermissionLock` fixes the root cause.

### Institutional Learnings & Source-Anchor Census

- `knowledge-base/project/learnings/2026-11-10-a-redirect-guard-was-widened-one-level-at-a-time-and-reviewed-into-the-class-in-two-rounds.md`:
  - Check the whole CLASS, not just the reported instance (led directly to discovering sibling `git-isolated-push-dir.ts` and `ensureGitDataRemote`'s error-wrapping misroute).
  - Grep all shell/test source anchors BEFORE editing:
    - `apps/web-platform/test/host-git.test.ts`: pins exact import list of `host-git.ts` via single-line regex `/^import .* from "([^"]+)";$/gm` (`["./inngest/functions/_git-hardening", "node:fs", "node:os", "node:path"]`) — `import { accessSync, constants, lstatSync, readdirSync, statSync, type Stats } from "node:fs";` **MUST remain on a single line** (never wrapped across lines by a formatter).
    - `apps/web-platform/test/approval-guard1-mutation.test.sh` (`G1-HD8-isolated-dir-allows-an-alternates-chain-file`): string-matches the alternates check block in `git-isolated-push-dir.ts`; MUST be updated in the same PR so `G1-HD8` stays active and kills non-empty/hardlink/symlink/http-alternates mutants, keeping existing test titles verbatim (`FLOOR["test/git-isolated-push-dir.test.ts"]=59` is a lower bound).
    - `apps/web-platform/test/server/ensure-workspace-repo-write-boundary.test.ts`: asserts exactly 2 `.git`-targeting `rm(` calls and 3 total `rm(` calls in `ensure-workspace-repo.ts` — untouched by our lock refactor.
    - `apps/web-platform/test/host-git-consumers-real-git.test.ts`: asserts exact strings `"session-sync refused: git-dir-shape"` and `/failed to configure the git-data remote/` on `ensureGitDataRemote`, mocks `seedWorktreeConfig` to `vi.fn()`, does NOT mock `sshWithPrivateKeyAuth`, and pins `canaryCheckedRuns` / `residualRows` floor counts (new tests there must NOT mutate those counters).
    - `apps/web-platform/test/worktree-config-seed.test.ts`: unmocked `seedWorktreeConfig` with spied `reportSilentFallback`; asserts `"worktree-config-seed refused: git-dir-shape"` — ideal home for real `seedWorktreeConfig` post-SDK layout and `extra.detail` tests.
    - `apps/web-platform/test/git-data-replication.test.ts`: mocks `sshProvision`/`gitPush` while running real `ensureGitDataRemote` + `host-git.ts` in `describe("replicateToGitData — real git store ...")` — ideal home for the `ensureGitDataRemote` → `replicateToGitData` refusal-routing test. Also asserts `"git_data_replication_success=1"` occurs **exactly once** under `apps/web-platform/server/` (never repeat that literal in comments under `apps/web-platform/server/`).
    - `apps/web-platform/test/ensure-workspace-repo.test.ts`: `file-pointer heal: a racer that grafts a valid .git mid-lock` relies on the old double-probe-across-lock sequence; MUST be updated to reflect single-lock serialization.
    - `apps/web-platform/infra/git-data-refs-assert.sh`: runs on the bare store on the git-data host (never touched by a Claude sandbox) — intentionally left strict.

### Stack Skills

- `soleur:typescript-node`

## Design & Security Analysis

All five technical design forks were ruled by `soleur:engineering:cto` on 2026-12-13 (persisted in `knowledge-base/project/specs/feat-one-shot-fix-13347-14085-git-dir-shape-overlay/decision-challenges.md`).

### 1. Strict 0-byte `objects/info/alternates` predicate (`host-git.ts` + `git-isolated-push-dir.ts`)

Export a single pure helper from leaf `apps/web-platform/server/host-git.ts` (zero new runtime imports — keep `import { accessSync, constants, lstatSync, readdirSync, statSync, type Stats } from "node:fs";` on ONE single line to satisfy `host-git.test.ts`'s import-layering regex):

```ts
/**
 * True iff `st` (MUST come from `lstatSync`, never `statSync`) is a 0-byte plain regular single-link file:
 * the exact inert anchor vendored Claude CLI (`@anthropic-ai/claude-agent-sdk` 0.3.321)
 * pre-creates at `.git/objects/info/alternates` for Linux bwrap `--ro-bind`.
 * Rejects symlinks, directories, FIFOs/sockets/devices, non-empty files (even 1 byte),
 * and hardlinks (`nlink !== 1`, which could mutate the same inode from another link).
 */
export function isInertSandboxAlternatesAnchor(st: Pick<Stats, "isSymbolicLink" | "isFile" | "size" | "nlink">): boolean {
  return !st.isSymbolicLink() && st.isFile() && st.size === 0 && st.nlink === 1;
}
```

- **In `apps/web-platform/server/host-git.ts` (`assertWorkspaceGitShape`):**
  - Replace bare `REDIRECTING_GIT_FILES` loop with a typed `[rel, detail]` table:
    - `["commondir", "redirect-commondir"]` — unconditional refusal on any non-ENOENT `lstatSync`.
    - `["objects/info/alternates", "redirect-alternates"]` — call `const st = lstatSync(join(gitDir, rel))`; if `isInertSandboxAlternatesAnchor(st)` is `true`, `continue`; otherwise `refuse("redirect-alternates")`. Any non-ENOENT `lstatSync` error (including `ENOTDIR` if `objects/info` is a regular file or `EACCES`) refuses fail-closed with `"stat-error"`.
    - `["objects/info/http-alternates", "redirect-http-alternates"]` — unconditional refusal on any non-ENOENT `lstatSync`.
    - `["info/grafts", "redirect-grafts"]` — unconditional refusal on any non-ENOENT `lstatSync`.
  - Note: `.git/objects` (first-level `.git` symlink check) and `.git/objects/info` (direct child of `objects/` symlink check) are ALREADY verified to be non-symlinks before this loop runs, so `join(gitDir, "objects/info/alternates")` cannot traverse a symlinked parent directory.
  - Note: `core.alternateRefsCommand=` remains in `HOST_GIT_EXTRA_ARGS` as defense-in-depth, and real `git 2.56.1` does not invoke `alternateRefsCommand` when `alternates` is 0 bytes.

- **In `apps/web-platform/server/git-isolated-push-dir.ts` (`assertObjectStorePlain`):**
  - Import `isInertSandboxAlternatesAnchor` from `./host-git` (which is a pure leaf; no cycles, no heavy graph, no layering pin violated).
  - Execution order verified against `scan()` / `kindOf()`:
    - Symlink, FIFO, socket, or device at `objects/info/alternates` → `kindOf()` returns `"other"` → `scan()` throws `IsolatedPushDirRefusal("object_store_redirect")` before `visit()` even runs.
    - Directory at `objects/info/alternates` → `kindOf()` returns `"dir"` → reaches `visit()` → `lstatSync` + `isInertSandboxAlternatesAnchor(st)` rejects (`st.isFile() === false`) → throws `IsolatedPushDirRefusal("object_store_redirect")`.
    - Regular file at `objects/info/alternates` → `kindOf()` shortcuts on `Dirent.isFile()` without calling `lstatSync` → reaches `visit()` → MUST explicitly call `lstatSync(join(objects, name, e.name))`:
      - If `isEnoent(err)` → return (vanished entry during concurrent `git gc`, consistent with `mayBeGone = true`).
      - If any other `lstatSync` error → rethrow (maps via `wrapFs` to `setup_failed` / `git_dir_not_plain`).
      - If `!isInertSandboxAlternatesAnchor(st)` → `throw new IsolatedPushDirRefusal("object_store_redirect")`.
    - `e.name === "http-alternates"` → unconditionally `throw new IsolatedPushDirRefusal("object_store_redirect")`.
  - Update `apps/web-platform/test/approval-guard1-mutation.test.sh` `G1-HD8` to target the updated `info` alternates block, keeping existing kill test titles verbatim (`"objects/info/alternates present (git follows the chain)"` and `"objects/info/http-alternates present (git follows the chain)"`).

### 2. Closed-vocabulary, path-free sub-reason on `HostGitRefusedError`

```ts
export type HostGitDirShapeDetail =
  | "not-dir"
  | "stat-error"
  | "readdir-error"
  | "symlink"
  | "walk-depth"
  | "walk-entries"
  | "redirect-commondir"
  | "redirect-alternates"
  | "redirect-http-alternates"
  | "redirect-grafts";

export class HostGitRefusedError extends Error {
  constructor(
    readonly reason: "git-dir-shape" | "cwd" | "extra-env" | "args",
    readonly detail?: HostGitDirShapeDetail,
  ) {
    super(detail ? `host git refused: ${reason} (${detail})` : `host git refused: ${reason}`);
    this.name = "HostGitRefusedError";
  }
}
```

- **Mapping every `assertWorkspaceGitShape` refusal branch to its closed `detail`:**
  - `st.isSymbolicLink() || !st.isDirectory()` on `.git` → `st.isSymbolicLink() ? "symlink" : "not-dir"`
  - non-ENOENT `lstatSync(gitDir)` error → `"stat-error"`
  - `readdirSync` error on `gitDir`, `refs/`, `logs/`, or `objects/` → `"readdir-error"`
  - `e.isSymbolicLink()` / `c.isSymbolicLink()` (top-level `.git`, `refs/`, `logs/`, `objects/`) → `"symlink"`
  - `depth > MAX_WALK_DEPTH` → `"walk-depth"`
  - `++visited > MAX_WALK_ENTRIES` → `"walk-entries"`
  - `REDIRECTING_GIT_FILES` entry fails check → `"redirect-commondir" | "redirect-alternates" | "redirect-http-alternates" | "redirect-grafts"`
- **No-path invariant:** Every `detail` value is a static literal in a closed union; no tenant path, workspace UUID, or filename from disk can ever enter `err.message` or `err.detail`.
- **Consumer propagation across all 6 `HostGitRefusedError` server consumers (preserving every existing `err.reason` and error-message string):**
  1. `apps/web-platform/server/connected-repo-git.ts` (`mirrorGitRefusal`): include `...(err.detail ? { detail: err.detail } : {})` in both `log.warn` and `reportSilentFallback` `extra` (message stays `"session-sync refused: ${err.reason}"`).
  2. `apps/web-platform/server/worktree-config-seed.ts` (`seedWorktreeConfig`): include `...(err.detail ? { detail: err.detail } : {})` in `log.warn` and `reportSilentFallback` `extra` (message stays `"worktree-config-seed refused: ${err.reason}"`).
  3. `apps/web-platform/server/git-data-replication.ts`:
     - In `ensureGitDataRemote`: attach `{ cause: err }` on the wrapped `Error` so `host-git-consumers-real-git.test.ts`'s `/failed to configure the git-data remote/` assertion stays green AND the underlying `HostGitRefusedError` (with `detail`) is preserved on `cause` (and `err.message` already includes `(${detail})`).
     - In `replicateToGitData`: unwrap `const hostGitRefusal = err instanceof HostGitRefusedError ? err : err instanceof Error && err.cause instanceof HostGitRefusedError ? err.cause : undefined;` so `ensureGitDataRemote`'s refusal routes cleanly to `op: "git_data_replication_refused"` with `...(hostGitRefusal?.detail ? { detail: hostGitRefusal.detail } : {})` in `extra`, passes `hostGitRefusal ?? err` to `reportSilentFallback`, and re-throws `hostGitRefusal ?? err` (so neither Sentry nor callers receive a `workspaceId`-bearing wrapper).
  4. `apps/web-platform/server/context-queries-hook.ts`: include `...(err.detail ? { detail: err.detail } : {})` in `reportSilentFallback` `extra`.
  5. `apps/web-platform/server/workspace.ts` (`provisionWorkspace`): include `...(err.detail ? { detail: err.detail } : {})` in `reportSilentFallback` `extra` (message stays `"provisionWorkspace refused: ${err.reason}"`).
  6. `apps/web-platform/server/session-sync.ts` (`autoCommit`): keep `autoCommitFailure` message intact (`auto-commit-${stage} refused: ${err.reason}`) and propagate `...(err instanceof HostGitRefusedError && err.detail ? { detail: err.detail } : {})` in both `log.warn` and `reportSilentFallback` `extra`.

### 3. Per-workspace serialization of `ensureWorkspaceRepoCloned` (#14085)

**Lock Architecture & Precedent-Diff (`withWorkspacePermissionLock`):**

| Property | Existing precedent (`agent-runner.ts` / `inflight-checkpoint.ts`) | Updated `ensureWorkspaceRepoCloned` (`ensure-workspace-repo.ts`) |
|---|---|---|
| Lock key | `path.resolve(workspacePath)` | Identical (`withWorkspacePermissionLock(workspacePath, ...)`) |
| Re-entrancy | Non-re-entrant FIFO promise chain; callers never nest | Single outer lock; all 3 inner `withWorkspacePermissionLock` calls removed (zero nesting) |
| Callee safety | `atomicWriteJson` / `runPlumbingGit` acquire no locks | Verified: `probeGitWorktreeShape`, `isValidGitWorkTree`, `isEmptyCorruptGitDir`, `rm`, `graftFn`, `seedWorktreeConfig`, `fetchFromGitData`, `localGitFn` acquire NO locks |
| Caller safety | None of the callers hold `withWorkspacePermissionLock` | Verified across all 5 callers (`agent-runner.ts`, `cc-dispatcher.ts`, `cc-reprovision.ts`, `repo-readiness-self-heal.ts`, `workspace-reconcile-on-push.ts`); documented as a non-re-entrant precondition on `ensureWorkspaceRepoCloned` |
| Error recovery | `finally` always calls `release()` and resolves `tail` (never poisons lock) | If Caller 1's `graftFn` fails, `.git` does not land, Caller 1 returns `"failed"` and releases lock, and Caller 2 wakes up inside the lock, sees `isValidGitWorkTree === false`, and retries cleanly |
| Cross-workspace concurrency | Different workspaces run fully concurrently | Identical — lock map is keyed per canonicalized `workspacePath` |

**Exact control flow in `ensureWorkspaceRepoCloned`:**

1. Pre-lock stateless/in-memory fast exits:
   - `if (installationId === null || !repoUrl) return "ok";`
   - `if (isWorkspaceBeingReaped(basename(workspacePath))) return "failed";`
2. Acquire `return await withWorkspacePermissionLock(workspacePath, async () => { ... });`:
   - Re-check `if (isWorkspaceBeingReaped(basename(workspacePath))) return "failed";` (defense-in-depth if a reap began while queued).
   - Stale escaping `.git` file-pointer heal (`if (isStrandingFilePointer(probeGitWorktreeShape(workspacePath)))`): preserve `try/catch` (`op: "gitdir-pointer-rm"` → `"failed"`) around `await rm(join(workspacePath, ".git"), { force: true })` (no nested lock needed), then emit `op: "gitdir-pointer-reclone"`.
   - `if (isValidGitWorkTree(workspacePath))`: call `seedWorktreeConfig(workspacePath); return "ok";`.
     - **Why inside the lock:** a second cold caller that queued behind Caller 1's clone+overlay wakes up here *after* Caller 1's `fetchFromGitData` + ancestry check + `reset --hard` completes, sees `isValidGitWorkTree(workspacePath) === true`, runs idempotent `seedWorktreeConfig`, and returns `"ok"` without running a second `git clone`, without `cp`-overwriting the overlaid tree, and without launching an agent mid-overlay.
   - Corrupt `.git` gate (`if (existsSync(join(workspacePath, ".git")))`): if `!isEmptyCorruptGitDir(workspacePath)` → honest-block `"failed"`; else preserve `try/catch` (`op: "corrupt-worktree-rm"` → `"failed"`) around `await rm(join(workspacePath, ".git"), { recursive: true, force: true })` (no nested lock needed).
   - URL allowlist gate (`if (!GITHUB_HTTPS_REPO_RE.test(repoUrl))` → `"ok"` — kept after `isValidGitWorkTree` so valid existing repos with a bad DB `repoUrl` do not emit spurious `validate-repo-url` alerts).
   - `try { await graftFn(...); seedWorktreeConfig(workspacePath); if (isGitDataStoreEnabled()) { ... fetchFromGitData ... rev-parse ... show-ref ... if (refPresent && isValidGitWorkTree(workspacePath)) { merge-base / preserveStoreTip / N27 / reset --hard } } log.info({ action: "cloned" }, ...); return "ok"; } catch (err) { ... return "failed"; }`
   - Note: keeping the post-`graftFn` `if (isValidGitWorkTree(workspacePath))` check inside the overlay preserves `ensure-workspace-repo.test.ts`'s `mockIsValid.mockReturnValueOnce(false).mockReturnValue(true)` expectations AND guards against a stub/no-op `graftFn`.
3. `realGraftRepoClone` retains its per-attempt unique `.ensure-repo-tmp-<uuid>` dir and pre-rename `isValidGitWorkTree` check as defense-in-depth (keeping `test/ensure-workspace-repo-graft-race.test.ts` 100% green).

### 4. Verify-the-Negative Security Audit (Deepen Pass §4.45)

| Negative security claim | Verified implementation chokepoint | Verdict |
|---|---|---|
| `HostGitRefusedError` NEVER leaks a workspace path or UUID in `message` or `detail` | `host-git.ts` `HostGitRefusedError` formats only static `reason` + static `HostGitDirShapeDetail` literals; `git-data-replication.ts` `replicateToGitData` passes and re-throws unwrapped `hostGitRefusal` (never the `workspaceId`-bearing wrapper) | **confirms** |
| Non-empty, symlinked, hardlinked (`nlink > 1`), or non-regular `objects/info/alternates` MUST NOT pass | Both `host-git.ts` (`assertWorkspaceGitShape`) and `git-isolated-push-dir.ts` (`assertObjectStorePlain`) call `lstatSync` and require `isInertSandboxAlternatesAnchor(st)` (`!isSymbolicLink() && isFile() && size === 0 && nlink === 1`) | **confirms** |
| `commondir`, `objects/info/http-alternates`, and `info/grafts` MUST NOT have a 0-byte exception | Both `host-git.ts` and `git-isolated-push-dir.ts` refuse them unconditionally on mere non-ENOENT existence | **confirms** |
| `ensureWorkspaceRepoCloned` MUST NOT add any new `.git`-targeting `rm()` call | Only the 2 existing positively-fingerprint-gated `rm(join(workspacePath, ".git"), ...)` sites remain (asserted by `ensure-workspace-repo-write-boundary.test.ts`) | **confirms** |
| `ensureWorkspaceRepoCloned` MUST NOT deadlock via nested `withWorkspacePermissionLock` | All 3 inner `withWorkspacePermissionLock` calls removed; audited all 5 callers and all callees — zero nested lock acquisitions | **confirms** |

## User-Brand Impact

- **If this lands broken, the user experiences:** Either (a) continued silent loss of git-data replication, inflight-checkpoint saves, session-sync auto-commits, and approved pushes after their first Concierge turn (`git-dir-shape` / `object_store_redirect`), or (b) on a security regression in the `alternates` guard, cross-repository object borrowing / unauthorized host-git redirection in a tenant's workspace, or (c) workspace corruption or lost work from interleaved shallow overlay fetches and working-tree `cp` on cold session start.
- **If this leaks, the user's data / workflow is exposed via:** A weakened `.git/objects/info/alternates` guard (e.g., allowing a symlink, hardlink alias, or non-empty alternates file) could let an attacker-authored workspace direct host-side git or `createIsolatedPushDir` to read objects from another repository's object store; a path leak in `HostGitRefusedError` would expose raw workspace UUIDs (equal to user IDs for solo workspaces) into Sentry event titles.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Security-boundary guards on host-side git (`host-git.ts`, `git-isolated-push-dir.ts`) and tenant workspace rehydration (`ensure-workspace-repo.ts`) directly govern cross-tenant object isolation and single-user committed work integrity; a single breach or silent data-loss event crosses the brand-survival bar, requiring CPO sign-off at plan time (`requires_cpo_signoff: true`) and `soleur:engineering:review:user-impact-reviewer` at review time.

## Target User Impact

For Concierge end users on the hosted platform (`web-1`, `web-2`), every connected workspace currently stops replicating to `git-data`, stops saving abort checkpoints, and fails host-side git sync/push immediately after its first sandboxed Claude turn, while concurrent cold starts can drop the git-data overlay on `.git/shallow` races. Fixing both bugs restores end-to-end work durability (replication, abort checkpoints, session sync, isolated push, and race-free cold rehydration) automatically on existing production workspaces without wiping unpushed local work, and unblocks the J-b2 flip (`#12867`) without compromising tenant isolation.

## Observability

```yaml
liveness_signal:
  what: "git_data_replication_success=1 count > 0 across web-1 and web-2 post-deploy, paired with zero host-git git-dir-shape refusals on healthy post-sandbox workspaces and zero op=git-data-overlay shallow-race fallbacks"
  cadence: "per-session-close (replication) and per-cold-dispatch (overlay); verified over 24h uf_c_before window by scripts/jump-flip-preflight.sh"
  alert_target: "Sentry issue alerts (web-platform project) + Better Stack log queries / jump-flip-preflight.sh gate"
  configured_in: "scripts/jump-flip-preflight.sh (it_uf_c) and Sentry web-platform project issue alerts (apps/web-platform/infra/sentry/issue-alerts.tf)"

error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (reportSilentFallback + Pino error mirror)"
  fail_loud: "HostGitRefusedError now emits closed path-free detail in message ('host git refused: git-dir-shape (<detail>)') and extra.detail across connected-repo-git, worktree-config-seed, git-data-replication (op=git_data_replication_refused), context-queries-hook, workspace-provision, and session-sync (autoCommit); overlay failures emit reportSilentFallback with feature=ensure-workspace-repo, op=git-data-overlay"

failure_modes:
  - mode: "Future SDK release creates a new .git redirect file (e.g. objects/info/http-alternates) or tampers with .git shape"
    detection: "Pino -> Sentry breadcrumb mirror (server/logger.ts) + reportSilentFallback emitting HostGitRefusedError with closed extra.detail (redirect-http-alternates / symlink / not-dir / etc.) and Sentry release context (sentry.server.config.ts)"
    alert_route: "Sentry web-platform issue alert + Better Stack structured pino logs (layer: pino + Sentry release)"
  - mode: "ensureGitDataRemote hits HostGitRefusedError during session-end replication"
    detection: "replicateToGitData unwraps cause and mirrors via reportSilentFallback with feature=worktree_lease, op=git_data_replication_refused, extra.detail (layer: pino + Sentry release)"
    alert_route: "Sentry web-platform + Better Stack structured pino logs (no longer misrouted as generic git_data_replication_push)"
  - mode: "Isolated push hits non-empty/symlink/hardlink alternates after a turn"
    detection: "createIsolatedPushDir throws IsolatedPushDirRefusal('object_store_redirect') reported via reportIsolatedRefusal / reportSilentFallback in push-branch, session-sync, kb-sync-publish, workspace-sync (layer: pino + Sentry release)"
    alert_route: "Sentry web-platform issue + Better Stack logs"
  - mode: "Concurrent cold-dispatch overlay encounters a genuine git-data fetch/ancestry failure"
    detection: "ensureWorkspaceRepoCloned catches non-first-session-miss errors and mirrors via reportSilentFallback(feature=ensure-workspace-repo, op=git-data-overlay) (layer: pino + Inngest sentry-correlation middleware when invoked from workspace-reconcile-on-push)"
    alert_route: "Sentry web-platform + Better Stack + jump-flip-preflight.sh it_uf_c gate"

logs:
  where: "Better Stack (shipped by Vector journald shipper from web-1/web-2 container stdout pino JSON) and Sentry web-platform"
  retention: "Better Stack 30 days; Sentry 90 days"

discoverability_test:
  command: "bash -c 'doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep \"git-dir-shape|git-data-overlay|git_data_replication_success\" | head -n 5 && echo \"PROBE_OK\"'"
  expected_output: "PROBE_OK"
  credentials_required: "Doppler soleur/prd_terraform (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}) — live fleet git-dir-shape, git-data-overlay, and git_data_replication_success telemetry lives in Better Stack Logs with no unauthenticated public endpoint"
```

## Guard Contract

### Guard 1 — `assertWorkspaceGitShape` (`apps/web-platform/server/host-git.ts`)

**Property.** No host-side git invocation with a workspace `cwd` may run when `.git` is non-directory/symlink, carries symlinked entries under `.git`, `refs/**`, `logs/**`, or `objects/*`, exceeds walk bounds, or carries any redirecting git file (`commondir`, `objects/info/http-alternates`, `info/grafts`, or any `objects/info/alternates` that is not a 0-byte plain single-link regular file).

**Assembly.** Every host-side git call with a workspace `cwd` flows through the single chokepoint `hostGitInvocation()` → `assertWorkspaceGitShape()` in `apps/web-platform/server/host-git.ts` (plus direct pre-`init` calls at `workspace.ts` and `git-auth.ts`). The shared inert-anchor predicate `isInertSandboxAlternatesAnchor(st)` is the sole gate admitting a 0-byte `objects/info/alternates`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `st.size === 0` from `isInertSandboxAlternatesAnchor` so a 1-byte or populated `objects/info/alternates` passes | RED (`host-git.test.ts` non-empty alternates refusal + real-git object-borrow control) |
| 2 | Remove `st.nlink === 1` from `isInertSandboxAlternatesAnchor` so a 0-byte hardlinked `objects/info/alternates` passes | RED (`host-git.test.ts` hardlinked 0-byte alternates refusal) |
| 3 | Extend the 0-byte exception to a second member (`objects/info/http-alternates` or `commondir`) after `objects/info/alternates` | RED (`host-git.test.ts` 0-byte `commondir` / `http-alternates` / `info/grafts` refusal rows) |
| 4 | Short-circuit `assertWorkspaceGitShape` dispatch (return early before the `REDIRECTING_GIT_FILES` loop) | RED (`host-git.test.ts` + `host-git-consumers-real-git.test.ts` refusal matrix) |

### Guard 2 — `assertObjectStorePlain` (`apps/web-platform/server/git-isolated-push-dir.ts`)

**Property.** `createIsolatedPushDir()` refuses with `IsolatedPushDirRefusal("object_store_redirect")` whenever `<ws>/.git/objects/info/` contains `http-alternates` (any size/kind) or `alternates` that is not a 0-byte plain single-link regular file (`isInertSandboxAlternatesAnchor`).

**Assembly.** Every isolated push (`session-sync.ts`, `push-branch.ts`, `kb-sync-publish.ts`, `kb-sync-held-refresh.ts`, `workspace-sync.ts`) obtains its branded `IsolatedPushDir` handle solely from `createIsolatedPushDir()` → `assertObjectStorePlain()`, which streams `objects/info` and `lstatSync`s `alternates` through `isInertSandboxAlternatesAnchor` from `./host-git`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the `name === "info"` alternates check in `assertObjectStorePlain` (`approval-guard1-mutation.test.sh` `G1-HD8`) | RED (`git-isolated-push-dir.test.ts` non-empty `alternates` & `http-alternates` rows) |
| 2 | Drop `st.nlink === 1` or `!st.isSymbolicLink()` check on `objects/info/alternates` | RED (`git-isolated-push-dir.test.ts` hardlinked 0-byte `alternates` and symlinked-to-`/dev/null` `alternates` rows) |
| 3 | Allow 0-byte `objects/info/http-alternates` alongside 0-byte `objects/info/alternates` | RED (`git-isolated-push-dir.test.ts` 0-byte `http-alternates` refusal row) |
| 4 | Skip `lstatSync` on `e.name === "alternates"` (rely on `Dirent.isFile()` without inspecting `size`/`nlink`) | RED (`git-isolated-push-dir.test.ts` non-empty `alternates` + hardlinked 0-byte `alternates` rows) |

## Architecture Decision (ADR/C4)

### ADR

- **Amend `knowledge-base/engineering/architecture/decisions/ADR-050-likec4-runtime-rerender-via-out-of-process-cli.md`:** Append a dated `## Addendum — 2026-12-13 (#13347)` documenting the strict 0-byte plain single-link `objects/info/alternates` accommodation in `host-git.ts` for vendored Claude CLI `2.1.321` (`@anthropic-ai/claude-agent-sdk@0.3.321`) Linux bwrap `--ro-bind` mount anchors, the closed path-free `HostGitRefusedError.detail` vocabulary, and unchanged unconditional refusals (`commondir`, `http-alternates`, `info/grafts`, non-empty/symlink/hardlink `alternates`).
- **Amend `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md`:** Append a dated `## Addendum — 2026-12-13 (#13347)` documenting the identical strict 0-byte plain single-link `objects/info/alternates` accommodation in `git-isolated-push-dir.ts` (item E5 / Guard 1 `G1-HD8`), leaving non-empty/symlink/hardlink/non-regular `alternates` and all `http-alternates` refused as `object_store_redirect`.

### C4 views

No C4 model edits required. Verified by reading all three C4 source files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) and running `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS, 0 failures on 2026-12-13):
- External human actors (`founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser`): unchanged.
- External systems (`github`, `anthropic`, `sentry`, `betterstack`, etc.): unchanged.
- Containers/data stores (`platform.webapp`, `platform.infra.gitDataStore`, `platform.infra.workspacesVolume`): unchanged.
- Access relationships and derived workflow/agent/monitor cardinalities: unchanged (`c4-count-parity.test.sh` green).

### Sequencing

Both ADR addenda ship in this same PR alongside the code changes (`wg-architecture-decision-is-a-plan-deliverable`).

## Files to Edit

1. `apps/web-platform/server/host-git.ts` — Add `HostGitDirShapeDetail` union, optional `detail` on `HostGitRefusedError` (with `(${detail})` in message), export `isInertSandboxAlternatesAnchor(st)`, apply it strictly to `objects/info/alternates` in `assertWorkspaceGitShape`, pass closed `detail` on every `git-dir-shape` refusal (keeping `node:fs` import with `, type Stats` on one line).
2. `apps/web-platform/server/git-isolated-push-dir.ts` — Import `isInertSandboxAlternatesAnchor` from `./host-git`; in `assertObjectStorePlain` `name === "info"`, keep `http-alternates` unconditionally refused and `lstatSync` `alternates` through `isInertSandboxAlternatesAnchor` (treating `ENOENT` as gone).
3. `apps/web-platform/server/connected-repo-git.ts` — Propagate `...(err.detail ? { detail: err.detail } : {})` in `mirrorGitRefusal` log and Sentry `extra`.
4. `apps/web-platform/server/worktree-config-seed.ts` — Propagate `...(err.detail ? { detail: err.detail } : {})` in `seedWorktreeConfig` log and Sentry `extra`.
5. `apps/web-platform/server/git-data-replication.ts` — Preserve `{ cause: err }` in `ensureGitDataRemote`'s error wrapper; unwrap `HostGitRefusedError` from `err` or `err.cause` in `replicateToGitData` so refusals route to `op: "git_data_replication_refused"` with `extra.detail`, pass `hostGitRefusal ?? err` to `reportSilentFallback`, and re-throw `hostGitRefusal ?? err` (never repeating `"git_data_replication_success=1"` in comments).
6. `apps/web-platform/server/context-queries-hook.ts` — Propagate `...(err.detail ? { detail: err.detail } : {})` in Sentry `extra`.
7. `apps/web-platform/server/workspace.ts` — Propagate `...(err.detail ? { detail: err.detail } : {})` in `provisionWorkspace` Sentry `extra`.
8. `apps/web-platform/server/session-sync.ts` — Keep `autoCommitFailure` message intact (`auto-commit-${stage} refused: ${err.reason}`) and propagate `...(err instanceof HostGitRefusedError && err.detail ? { detail: err.detail } : {})` in `autoCommit` `log.warn` and `reportSilentFallback` `extra`.
9. `apps/web-platform/server/ensure-workspace-repo.ts` — Serialize the entire `ensureWorkspaceRepoCloned` decision + heal + graft + config-seed + git-data overlay inside ONE outer `withWorkspacePermissionLock(workspacePath, ...)` (after stateless `installationId`/`repoUrl` and `isWorkspaceBeingReaped` fast exits), removing the 3 inner lock calls and documenting the non-re-entrant caller precondition.
10. `apps/web-platform/test/host-git.test.ts` — Add unit + real-git tests for `isInertSandboxAlternatesAnchor` (0-byte plain passes, real git inertness, non-empty / 1-byte / symlink-to-`/dev/null` / hardlink `nlink=2` / dir / FIFO `alternates` refused, 0-byte `commondir` / `http-alternates` / `info/grafts` refused) and every `HostGitDirShapeDetail` branch + path-free assertion.
11. `apps/web-platform/test/host-git-consumers-real-git.test.ts` — Add real-git regression test verifying a workspace with SDK-shaped `.git/` artifacts (0-byte `objects/info/alternates`, 0-byte `config.worktree`, `.claude-sandbox-noreplace` dirs, `branches/`, `remotes/`) passes `ensureGitDataRemote`, `checkpointInflightWork`, and `syncPush` (without mutating `canaryCheckedRuns` / `residualRows`).
12. `apps/web-platform/test/worktree-config-seed.test.ts` — Add real-git post-SDK `.git/` layout test (passes cleanly without `reportSilentFallback`) and verify `extra.detail` is reported on `git-dir-shape` refusal while preserving `"worktree-config-seed refused: git-dir-shape"`.
13. `apps/web-platform/test/git-data-replication.test.ts` — Inside `describe("replicateToGitData — real git store ...")`, add test verifying `ensureGitDataRemote` → `replicateToGitData` refusal routes to `op: "git_data_replication_refused"` with `extra.detail === "redirect-commondir"`, no raw `workspaceId` in the captured or re-thrown error, and post-SDK 0-byte `objects/info/alternates` replicates cleanly.
14. `apps/web-platform/test/git-isolated-push-dir.test.ts` — Add tests for 0-byte plain `objects/info/alternates` and full SDK `objects/info/` layout (`.claude-sandbox-noreplace`, `commit-graphs/`) passing; 1-byte / populated / hardlinked 0-byte (`nlink=2`) / symlink-to-`/dev/null` / dir / FIFO `alternates` and 0-byte `http-alternates` refusing with `object_store_redirect`; plus `h.lstatFault` `ENOENT` (skipped/passes) and `EACCES` (`setup_failed`) on `objects/info/alternates`.
15. `apps/web-platform/test/approval-guard1-mutation.test.sh` — Re-anchor `G1-HD8-isolated-dir-allows-an-alternates-chain-file` onto the updated `git-isolated-push-dir.ts` block and verify mutation kill.
16. `apps/web-platform/test/ensure-workspace-repo.test.ts` — Update the stale double-probe-across-lock test (`file-pointer heal: a racer that grafts a valid .git mid-lock`) to match the single outer lock invariant, and verify all existing overlay/ancestry tests remain green.
17. `apps/web-platform/test/ensure-workspace-repo-ancestry-real-git.test.ts` — Add real-git + real-`withWorkspacePermissionLock` concurrency regression test using **async `execFile` (`promisify(execFile)`)** in both `graftFn` and `H.fetchImpl` (two simultaneous `ensureWorkspaceRepoCloned` calls against a fresh `.git`-less workspace with a divergent shallow store and delayed `upload-pack`, asserting zero `fatal: shallow file has changed since we read it` errors, exactly 1 `graftFn` call, exactly 1 `fetchFromGitData` call, zero `reportSilentFallback` calls, explicit ordering witness that Caller 2 resolves only after Caller 1 finishes overlay, plus a Caller-1-`graftFn`-failure lock-release recovery row where Caller 2 retries cleanly and returns `"ok"`).
18. `knowledge-base/engineering/architecture/decisions/ADR-050-likec4-runtime-rerender-via-out-of-process-cli.md` — Append dated 2026-12-13 addendum.
19. `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md` — Append dated 2026-12-13 addendum.

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --limit 200` on 2026-12-13 against all 10 target server files (including `session-sync.ts`); zero matches.

## Implementation Tasks

### Phase 1: Failing Tests First (TDD Red — `cq-write-failing-tests-before`)

- **1.1** In `apps/web-platform/test/host-git.test.ts`, add failing tests for:
  - 0-byte plain regular single-link `objects/info/alternates` accepted by `assertWorkspaceGitShape` / `hostGitInvocation` AND real git exits 0 without borrowing objects from another repo.
  - Non-empty (`\n`, foreign path), symlink to `/dev/null`, hardlinked 0-byte (`linkSync`, `nlink === 2`), directory, and FIFO at `objects/info/alternates` all throw `HostGitRefusedError` with `reason === "git-dir-shape"` and `detail === "redirect-alternates"`.
  - 0-byte `commondir` (`redirect-commondir`), 0-byte `objects/info/http-alternates` (`redirect-http-alternates`), and 0-byte `info/grafts` (`redirect-grafts`) all still throw `HostGitRefusedError` with their exact `detail`.
  - All other `HostGitDirShapeDetail` values (`not-dir`, `symlink`, `walk-depth`, `walk-entries`, `readdir-error`) asserted with path-free `err.message` check.
- **1.2** In `apps/web-platform/test/git-isolated-push-dir.test.ts`, add failing tests for:
  - 0-byte plain single-link `objects/info/alternates` and full SDK `objects/info/` layout (`.claude-sandbox-noreplace/`, `commit-graphs/.claude-sandbox-noreplace/`, 0-byte `alternates`) succeed (`createIsolatedPushDir` returns handle and disposes cleanly).
  - Hardlinked 0-byte `objects/info/alternates`, symlink to `/dev/null` `objects/info/alternates`, 1-byte `objects/info/alternates`, directory `objects/info/alternates`, and 0-byte `objects/info/http-alternates` all throw `IsolatedPushDirRefusal("object_store_redirect")`.
  - `h.lstatFault` injecting `ENOENT` on `objects/info/alternates` skips cleanly (passes) and `EACCES` maps to `IsolatedPushDirRefusal("setup_failed")`.
- **1.3** In `apps/web-platform/test/ensure-workspace-repo-ancestry-real-git.test.ts`, add failing real-git concurrency regression tests using **async `execFile` (`promisify(execFile)`)** (NOT synchronous `execFileSync`) in BOTH `graftFn` (unique tmp dir + pre-rename `isValidGitWorkTree`, matching `realGraftRepoClone`) and `H.fetchImpl` (delayed `git-upload-pack` wrapper), under the real unmocked `withWorkspacePermissionLock`:
  - Concurrent cold-dispatch test: two simultaneous `ensureWorkspaceRepoCloned` calls against a `.git`-less workspace + divergent shallow store both return `"ok"`, `graftFn` runs once, `fetchFromGitData` runs once, `reportSilentFallback` is called 0 times (no `fatal: shallow file has changed since we read it`), rescue branch exists, and an explicit ordering witness proves Caller 2 resolves only after Caller 1 completes overlay.
  - Lock-release recovery test: Caller 1's `graftFn` rejects → returns `"failed"` and releases lock; queued Caller 2 wakes up, runs `graftFn` cleanly, and returns `"ok"`.
- **1.4** Add failing consumer tests in their unmocked suites:
  - `apps/web-platform/test/host-git-consumers-real-git.test.ts`: post-SDK `.git/` layout passes `ensureGitDataRemote`, `checkpointInflightWork`, and `syncPush` (without mutating `canaryCheckedRuns` or `residualRows`).
  - `apps/web-platform/test/worktree-config-seed.test.ts`: post-SDK `.git/` layout passes `seedWorktreeConfig` with zero `reportSilentFallback` calls; `commondir` refusal reports `"worktree-config-seed refused: git-dir-shape"` with `extra.detail === "redirect-commondir"`.
  - `apps/web-platform/test/git-data-replication.test.ts` (inside `describe("replicateToGitData — real git store ...")`): `ensureGitDataRemote` → `replicateToGitData` refusal on `commondir` routes to `op: "git_data_replication_refused"` with `extra.detail === "redirect-commondir"`, no raw `workspaceId` in captured/re-thrown error; post-SDK 0-byte `objects/info/alternates` replicates cleanly.

### Phase 2: Core Fixes (#13347 — `host-git.ts`, `git-isolated-push-dir.ts`, and Consumer Telemetry)

- **2.1** Edit `apps/web-platform/server/host-git.ts`:
  - Keep imports strictly within `["./inngest/functions/_git-hardening", "node:fs", "node:os", "node:path"]`, keeping `import { accessSync, constants, lstatSync, readdirSync, statSync, type Stats } from "node:fs";` on **one single line** (required by `host-git.test.ts` layering regex).
  - Export `HostGitDirShapeDetail`, update `HostGitRefusedError` with optional `readonly detail?: HostGitDirShapeDetail` and message formatting `detail ? \`host git refused: ${reason} (${detail})\` : \`host git refused: ${reason}\``.
  - Export `isInertSandboxAlternatesAnchor(st)` (`!st.isSymbolicLink() && st.isFile() && st.size === 0 && st.nlink === 1`) with JSDoc requiring `lstatSync` input.
  - Update `assertWorkspaceGitShape` to pass the exact closed `HostGitDirShapeDetail` at every refusal site and apply `isInertSandboxAlternatesAnchor` strictly to `objects/info/alternates`.
- **2.2** Edit `apps/web-platform/server/git-isolated-push-dir.ts`:
  - Import `isInertSandboxAlternatesAnchor` from `./host-git`.
  - In `assertObjectStorePlain` (`name === "info"`), keep `e.name === "http-alternates"` unconditionally throwing `IsolatedPushDirRefusal("object_store_redirect")`; for `e.name === "alternates"`, explicitly `lstatSync(join(objects, name, e.name))` (treating `ENOENT` as gone) and throw `IsolatedPushDirRefusal("object_store_redirect")` unless `isInertSandboxAlternatesAnchor(st)`.
- **2.3** Propagate `detail` across all 6 `HostGitRefusedError` consumers (`connected-repo-git.ts`, `worktree-config-seed.ts`, `git-data-replication.ts`, `context-queries-hook.ts`, `workspace.ts`, `session-sync.ts`) while preserving all existing `err.reason` and consumer message contracts; attach `{ cause: err }` in `ensureGitDataRemote` and unwrap/re-throw `hostGitRefusal ?? err` in `replicateToGitData` (never repeating `"git_data_replication_success=1"` in comments).

### Phase 3: Core Fix (#14085 — `ensure-workspace-repo.ts`)

- **3.1** Edit `apps/web-platform/server/ensure-workspace-repo.ts`:
  - Keep pre-lock fast exits for `installationId === null || !repoUrl` (`"ok"`) and `isWorkspaceBeingReaped` (`"failed"`).
  - Wrap the entire decision + stale-pointer heal + `isValidGitWorkTree` + empty-corrupt heal + URL validation + `graftFn` + `seedWorktreeConfig` + `fetchFromGitData` + overlay ancestry/reset inside ONE outer `withWorkspacePermissionLock(workspacePath, async () => { ... })`.
  - Remove the three inner `withWorkspacePermissionLock` calls (zero nesting / zero deadlock) while preserving the `try/catch` error handlers around both `rm()` calls (`op: "gitdir-pointer-rm"` and `op: "corrupt-worktree-rm"`).
  - Re-check `isWorkspaceBeingReaped` inside the lock.
  - Keep the exact two `.git`-targeting `rm()` sites (`ensure-workspace-repo-write-boundary.test.ts` invariant) and the post-`graftFn` `isValidGitWorkTree` guard before the overlay reset.
  - Document the non-re-entrant caller precondition on `ensureWorkspaceRepoCloned` (`// Callers MUST NOT hold withWorkspacePermissionLock`).
- **3.2** Update `apps/web-platform/test/ensure-workspace-repo.test.ts` (`file-pointer heal: a racer that grafts a valid .git mid-lock`) to reflect single-lock serialization rather than double-probe-across-lock.

### Phase 4: Guard Mutation Anchor, ADR Addenda, and Verification

- **4.1** Update `G1-HD8-isolated-dir-allows-an-alternates-chain-file` in `apps/web-platform/test/approval-guard1-mutation.test.sh` to match the updated `git-isolated-push-dir.ts` block and run the `G1-HD8` mutant to confirm it is KILLED.
- **4.2** Append dated 2026-12-13 addenda to `ADR-050` and `ADR-309`.
- **4.3** Run full verification battery:
  - Vitest suites: `host-git.test.ts`, `host-git-consumers-real-git.test.ts`, `git-isolated-push-dir.test.ts`, `push-branch-isolated-real-git.test.ts`, `worktree-config-seed.test.ts`, `git-data-replication.test.ts`, `git-data-remote-url-wrapper.test.ts`, `ensure-workspace-repo.test.ts`, `ensure-workspace-repo-ancestry-real-git.test.ts`, `ensure-workspace-repo-graft-race.test.ts`, `server/ensure-workspace-repo-write-boundary.test.ts`.
  - Shell/parity suites: `apps/web-platform/test/approval-guard1-mutation.test.sh` (targeting `G1-HD8` / `ISOD` rows), `apps/web-platform/infra/git-data-stale-clone-push.test.sh`, `plugins/soleur/test/c4-count-parity.test.sh`.
  - Typecheck + lint (`tsc --noEmit` and ESLint on all touched files — zero new unused vars/imports).

## Test Scenarios

1. **`unit` — 0-byte plain single-link `objects/info/alternates` passes `assertWorkspaceGitShape` and real git is inert:**
   - Given a freshly initialized repo with a 0-byte regular single-link `.git/objects/info/alternates` (mode `0644`, `nlink=1`), when `hostGitInvocation(["status"], { cwd, allowProtocol: "none" })` runs, then it succeeds without throwing and real `git` exits 0 without seeing objects from a separate repository.
2. **`unit` — adversarial `objects/info/alternates` variants still refuse with `detail: "redirect-alternates"`:**
   - Given a repo whose `.git/objects/info/alternates` is (a) populated with a foreign object dir, (b) 1 byte (`"\n"`), (c) a symlink to `/dev/null`, (d) a 0-byte hardlink (`nlink === 2`), (e) a directory, or (f) a FIFO, when `assertWorkspaceGitShape(ws)` runs, then every case throws `HostGitRefusedError` with `reason === "git-dir-shape"`, `detail === "redirect-alternates"`, and `message` containing neither the workspace path nor any disk path.
3. **`unit` — other `REDIRECTING_GIT_FILES` keep unconditional refusal even at 0 bytes:**
   - Given a repo with a 0-byte regular file at `.git/commondir`, `.git/objects/info/http-alternates`, or `.git/info/grafts`, when `assertWorkspaceGitShape(ws)` runs, then it throws `HostGitRefusedError` with `detail` equal to `"redirect-commondir"`, `"redirect-http-alternates"`, or `"redirect-grafts"` respectively.
4. **`unit` — every `HostGitDirShapeDetail` branch emits its closed sub-reason and zero paths:**
   - Given fixtures triggering `.git` file (`not-dir`), `.git` symlink / `refs/heads/x` symlink (`symlink`), nested `refs/` depth > 8 (`walk-depth`), > 20,000 entries (`walk-entries`), and unreadable subdir (`readdir-error`), when `assertWorkspaceGitShape(ws)` runs, then `err.reason === "git-dir-shape"`, `err.detail` matches the expected closed literal, and `err.message` contains `(${err.detail})` and no path segment.
5. **`integration` — post-SDK `.git/` layout passes all host-git consumers and `createIsolatedPushDir`:**
   - Given a fresh `--depth 1` clone containing the exact entries created by vendored CLI `2.1.321` (`objects/info/alternates` 0-byte plain, `config.worktree` 0-byte plain, `.claude-sandbox-noreplace` dirs, `objects/info/commit-graphs/.claude-sandbox-noreplace`, `branches/`, `remotes/`), when `ensureGitDataRemote`, `checkpointInflightWork`, and `syncPush` (`host-git-consumers-real-git.test.ts`), `seedWorktreeConfig` (`worktree-config-seed.test.ts`), `replicateToGitData` (`git-data-replication.test.ts`), and `createIsolatedPushDir` (`git-isolated-push-dir.test.ts`) run against real `git`, then all succeed with zero refusals.
6. **`unit` — `createIsolatedPushDir` still refuses adversarial `alternates`, refuses 0-byte `http-alternates`, and handles `ENOENT`/`EACCES`:**
   - Given a repo with non-empty `alternates`, 1-byte `alternates`, hardlinked 0-byte `alternates` (`nlink === 2`), symlink-to-`/dev/null` `alternates`, directory `alternates`, or 0-byte `http-alternates`, when `createIsolatedPushDir(ws)` runs, then every case throws `IsolatedPushDirRefusal("object_store_redirect")`; `lstatSync` `ENOENT` on `alternates` passes (vanished entry) and `EACCES` throws `IsolatedPushDirRefusal("setup_failed")`.
7. **`integration` — `ensureGitDataRemote` → `replicateToGitData` refusal routing and telemetry (`git-data-replication.test.ts`):**
   - Given a workspace with `.git/commondir`, when `replicateToGitData` calls `ensureGitDataRemote`, then `ensureGitDataRemote` still throws an error matching `/failed to configure the git-data remote/` with `cause` = `HostGitRefusedError`, and `replicateToGitData` reports `op: "git_data_replication_refused"` with `extra.detail === "redirect-commondir"` and passes/re-throws the unwrapped `HostGitRefusedError` (zero raw `workspaceId` in captured or re-thrown error).
8. **`integration` — concurrent cold-dispatch `ensureWorkspaceRepoCloned` eliminates `.git/shallow` race and recovers from Caller-1 failure (`ensure-workspace-repo-ancestry-real-git.test.ts`):**
   - Given a `.git`-less workspace and a divergent shallow bare store with an **async** delayed `git-upload-pack` (`promisify(execFile)`), when two `ensureWorkspaceRepoCloned` calls execute concurrently under the real `withWorkspacePermissionLock`, then both resolve `"ok"`, `graftFn` runs once, `fetchFromGitData` runs once, `reportSilentFallback` is called 0 times, the rescue branch is created once, and Caller 2 resolves only after Caller 1 completes overlay. When Caller 1's `graftFn` fails, Caller 1 returns `"failed"` and releases the lock so queued Caller 2 retries cleanly and returns `"ok"`.
9. **`integration` — Guard 1 mutation check `G1-HD8` stays KILLED:**
   - Given the updated `apps/web-platform/test/approval-guard1-mutation.test.sh` anchor for `G1-HD8`, when the mutation runner executes `G1-HD8`, then the mutant is killed by `git-isolated-push-dir.test.ts`.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] #13347: Fleet-wide `host git refused: git-dir-shape` after bwrap sandbox turns in `apps/web-platform/server/host-git.ts` ... (a) Reproduce locally in `/tmp` ... inspect the vendored `@anthropic-ai/claude-agent-sdk` ... to confirm the EXACT entry/entries causing the refusal" | `## Root Cause Evidence (Measured Locally)` §1 + Phase 1.1 / 1.4 / 2.1 | mapped |
| 2 | "[brief] (b) Add a closed-vocabulary, path-free sub-reason to `HostGitRefusedError` (`not-dir` / `symlink` / `walk-depth` / `walk-entries` / `redirect-file` or refined closed vocabulary — check existing `HostGitRefusedError` callers/tests so nothing breaks!) so future refusals are diagnosable without SSH." | `## Design & Security Analysis` §2 + Phase 1.1 / 1.4 / 2.1 / 2.3 | mapped |
| 3 | "[brief] (c) Verify the fix design against real `git` (e.g., how real `git` behaves with 0-byte `commondir`, `objects/info/alternates`, `objects/info/http-alternates`, `info/grafts`, or whatever exact file/dir bwrap creates — do NOT weaken symlink/redirect protections blindly! Test real git behavior in `/tmp`!)." | `## Root Cause Evidence (Measured Locally)` §1 table + `## Design & Security Analysis` §1 + Phase 1.1 / 2.1 / 2.2 | mapped |
| 4 | "[brief] #14085: `git-data-overlay` fails with `warning: no common commits` / `fatal: shallow file has changed since we read it` in `fetchFromGitData` (`apps/web-platform/server/git-data-client.ts`) / `ensureWorkspaceRepoCloned` (`apps/web-platform/server/ensure-workspace-repo.ts`) on fresh `--depth 1` clones." | `## Root Cause Evidence (Measured Locally)` §2 + `## Design & Security Analysis` §3 + Phase 1.3 / 3.1 / 3.2 | mapped |
| 5 | "[issue #14085] Serialize the overlay fetch (or make the shallow update atomic/idempotent under `withWorkspacePermissionLock`) and cover with a regression test." | Phase 1.3 / 3.1 / 3.2 + `apps/web-platform/server/ensure-workspace-repo.ts` + `ensure-workspace-repo-ancestry-real-git.test.ts` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/server/host-git.ts` + `test/host-git.test.ts` | Asks 1, 2, 3 ("Fleet-wide `host git refused: git-dir-shape` after bwrap sandbox turns in `apps/web-platform/server/host-git.ts`", "Add a closed-vocabulary, path-free sub-reason to `HostGitRefusedError`") | asked |
| `apps/web-platform/server/git-isolated-push-dir.ts` + `test/git-isolated-push-dir.test.ts` + `test/approval-guard1-mutation.test.sh` | — | inferred — justification: CTO ruling Item 2 (2026-12-13) and class-level audit (`2026-11-10` learning): `createIsolatedPushDir` refuses the exact same SDK-created 0-byte `.git/objects/info/alternates` across 5 live push/sync callers (`session-sync`, `push-branch`, `kb-sync-publish`, `kb-sync-held-refresh`, `workspace-sync`); leaving it unfixed ships half a fix, and `G1-HD8` anchors directly on those lines |
| `apps/web-platform/server/connected-repo-git.ts`, `worktree-config-seed.ts`, `git-data-replication.ts`, `context-queries-hook.ts`, `workspace.ts`, `session-sync.ts` + consumer tests (`host-git-consumers-real-git.test.ts`, `worktree-config-seed.test.ts`, `git-data-replication.test.ts`) | Ask 2 ("check existing `HostGitRefusedError` callers/tests so nothing breaks! so future refusals are diagnosable without SSH") | asked |
| `apps/web-platform/server/ensure-workspace-repo.ts` + `ensure-workspace-repo.test.ts` + `ensure-workspace-repo-ancestry-real-git.test.ts` | Asks 4, 5 ("Serialize the overlay fetch ... under `withWorkspacePermissionLock` and cover with a regression test") | asked |
| `ADR-050` & `ADR-309` dated 2026-12-13 addenda | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` + CTO ruling Item 5 (2026-12-13): both ADRs explicitly state unconditional `objects/info/alternates` refusal and would contradict production code + Guard 1 after this PR |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 19 | Estimated changed lines: ~420
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — both issues block CTO T6 / J-b2 flip (`#12867`), were explicitly bundled by CTO T6, and stay well under all split thresholds (2 roots, 19 files, ~420 lines).

## Acceptance Criteria

- [x] **AC1 (`apps/web-platform/server/host-git.ts`):** `isInertSandboxAlternatesAnchor(st)` is exported from `host-git.ts` and returns `true` iff `!st.isSymbolicLink() && st.isFile() && st.size === 0 && st.nlink === 1`; `assertWorkspaceGitShape` applies it ONLY to `objects/info/alternates` while unconditionally refusing `commondir`, `objects/info/http-alternates`, and `info/grafts` (even at 0 bytes) and refusing non-empty, symlinked, hardlinked (`nlink > 1`), or non-regular `objects/info/alternates`. `host-git.ts` import list stays strictly `["./inngest/functions/_git-hardening", "node:fs", "node:os", "node:path"]` with the `node:fs` import kept on one single line.
- [x] **AC2 (`apps/web-platform/server/host-git.ts` + all 6 consumers):** `HostGitRefusedError` carries optional `readonly detail?: HostGitDirShapeDetail` (closed, path-free union), formats `message` as `host git refused: ${reason} (${detail})` when `detail` is set, keeps `reason` unchanged (`"git-dir-shape"`), and all 6 consumer sites (`connected-repo-git.ts`, `worktree-config-seed.ts`, `git-data-replication.ts`, `context-queries-hook.ts`, `workspace.ts`, `session-sync.ts`) propagate `detail` in structured telemetry while preserving existing consumer error-message contracts (`session-sync refused: git-dir-shape`, `worktree-config-seed refused: git-dir-shape`, `auto-commit-${stage} refused: git-dir-shape`, `provisionWorkspace refused: git-dir-shape`, `ensureGitDataRemote` `/failed to configure the git-data remote/`). `replicateToGitData` unwraps `ensureGitDataRemote`'s `cause` so `HostGitRefusedError` routes to `op: "git_data_replication_refused"` and re-throws the unwrapped refusal without leaking raw `workspaceId`.
- [x] **AC3 (`apps/web-platform/server/git-isolated-push-dir.ts` + `apps/web-platform/test/approval-guard1-mutation.test.sh`):** `assertObjectStorePlain` uses `lstatSync` + `isInertSandboxAlternatesAnchor` for `objects/info/alternates` (treating `ENOENT` as gone), keeps `http-alternates` unconditionally refused, and `G1-HD8` in `approval-guard1-mutation.test.sh` is re-anchored and killed.
- [x] **AC4 (`apps/web-platform/server/ensure-workspace-repo.ts`):** `ensureWorkspaceRepoCloned` serializes worktree validity check, stale-pointer/corrupt heal, `graftFn`, `seedWorktreeConfig`, and `fetchFromGitData` + overlay ancestry/reset inside a single outer `withWorkspacePermissionLock(workspacePath, ...)` with zero nested locks, preserving the exact 2 `.git`-targeting `rm()` write-boundary contract (`ensure-workspace-repo-write-boundary.test.ts`).
- [x] **AC5 (Regression coverage):** Real-git tests pass for (a) 0-byte `objects/info/alternates` inertness & adversarial variant refusals in `host-git.test.ts` and `git-isolated-push-dir.test.ts` (including `ENOENT`/`EACCES` `lstatFault`), (b) post-SDK `.git/` layout across `host-git-consumers-real-git.test.ts`, `worktree-config-seed.test.ts`, and `git-data-replication.test.ts`, and (c) concurrent cold-dispatch `ensureWorkspaceRepoCloned` (async `execFile` + real `withWorkspacePermissionLock` + delayed `git-upload-pack` + lock-release recovery on Caller-1 failure) in `ensure-workspace-repo-ancestry-real-git.test.ts` with zero `fatal: shallow file has changed since we read it` errors.
- [x] **AC6 (Architecture docs & checks):** Dated 2026-12-13 addenda added to `ADR-050` and `ADR-309`; `tsc --noEmit`, ESLint on touched files, all listed Vitest suites, `G1-HD8` mutation check (`apps/web-platform/test/approval-guard1-mutation.test.sh`), `apps/web-platform/infra/git-data-stale-clone-push.test.sh`, and `plugins/soleur/test/c4-count-parity.test.sh` exit 0.

## Domain Review

**Domains relevant:** Engineering, Product (CPO plan-time sign-off for `brand_survival_threshold: single-user incident`)

### Engineering

**Status:** reviewed
**Assessment:** CTO agent (`soleur:engineering:cto`) ruled on all 5 design forks on 2026-12-13 (strict `objects/info/alternates`-only 0-byte single-link predicate, sibling `git-isolated-push-dir.ts` + `G1-HD8` inclusion, closed path-free `HostGitRefusedError.detail` shape, full outer `withWorkspacePermissionLock` serialization including `isValidGitWorkTree` fast path, and ADR-050/ADR-309 dated addenda).

### Product/UX Gate

**Tier:** none (backend-only security & git rehydration bugfix; zero UI surfaces in `## Files to Edit`)
**Decision:** reviewed — CPO plan-time sign-off **`approved`** (2026-12-13; single alignment tweak for `session-sync.ts` folded into `## Files to Edit`, `Phase 2.3`, and `AC2`; `soleur:engineering:review:user-impact-reviewer` scheduled for review phase)
**Agents invoked:** `soleur:engineering:cto`, `soleur:product:cpo`
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

- CPO verified single-user work durability (existing production workspaces recover automatically with zero wipe of unpushed local work), cross-tenant safety (strict 0-byte single-link `objects/info/alternates`-only predicate + Guard 1 `G1-HD8`), and honest messaging; requested adding `session-sync.ts` (`autoCommit`) to `detail` propagation (applied).

## Non-Goals

- Changing `@anthropic-ai/claude-agent-sdk`'s vendored Linux bwrap mount-anchor strategy or disabling `tengu_enchanted_kite` (upstream vendor security control; safe and inert when accommodated strictly at 0 bytes).
- Allowing 0-byte `commondir`, `objects/info/http-alternates`, or `info/grafts` (no observed producer; `commondir` breaks real `git` with exit 128).
- Modifying `apps/web-platform/infra/git-data-refs-assert.sh` on the bare git-data host (no Claude sandbox executes against the bare store).
- Adding multi-process distributed locking across containers for `ensureWorkspaceRepoCloned` (single Next.js worker per container at current scale; cross-host coordination is already owned by the worktree write lease).
- Running the live 24h `uf_c_before` soak or executing the J-b2 flip (`#12867`) itself (post-merge operational step after this PR deploys).
