import {
  existsSync,
  lstatSync,
  mkdirSync,
  readdirSync,
  realpathSync,
  symlinkSync,
  unlinkSync,
  writeFileSync,
} from "fs";
import { basename, join, resolve } from "path";
import { execFile, execFileSync } from "child_process";
import { createChildLogger } from "./logger";
import {
  gitWithInstallationAuth,
  GIT_READ_TOKEN_PERMISSIONS,
  classifyGitError,
  sanitizeGitStderr,
  GitOperationError,
} from "./git-auth";
import { generateInstallationToken, checkRepoAccess } from "./github-app";
import { getPluginPath } from "./plugin-path";
import { hashUserId, reportSilentFallback } from "./observability";
import { idHashPrefix } from "./workspace-tree-erasure-ledger";
import { ALLOW_PROTOCOL_NONE, assertWorkspaceGitShape, HostGitRefusedError, hostGitInvocation } from "./host-git";
import { seedWorktreeConfig } from "./worktree-config-seed";
import { atomicGitConfig } from "./git-config-atomic";
import {
  WorkspaceReapError,
  WorkspaceReapInProgressError,
  type ReapFailure,
  type ReapFailureKind,
  type ReapFailureRoot,
} from "./workspace-reap-error";

import { assertWorkspaceNotBeingReaped, beginReapChild, runExclusiveReap } from "./workspace-reap-guard";

export { WorkspaceReapError, WorkspaceReapInProgressError };
export type { ReapFailure, ReapFailureKind, ReapFailureRoot };
import {
  canonicalizeRoot,
  workspaceReapRoots,
  type ReapRootLabel,
} from "./workspace-resolver";
import { approvedPushRoot, parseApprovedPushRunName } from "./git-hardened-env";
import { claudeProjectSlug } from "./agent-outer-wrap";
import { sessionTranscriptDirs } from "./agent-runner-sandbox-config";
import { listApprovedPushRoot } from "./approved-push-reaper";
import { endApprovedPushRuns, waitForApprovedPushRuns } from "./approved-push-runs";
import { DSAR_EXPORT_TEMP_PREFIX } from "./dsar-workspace-source";
import { removeWorkspaceGitDataMarkers, writeWorkspaceErasureTombstone } from "./git-data-markers";

// Minimal structural type for the Storage remove path — avoids dragging the
// full SupabaseClient generic into this FS/git-focused module.
interface StorageRemoveClient {
  storage: {
    from: (bucket: string) => {
      remove: (paths: string[]) => Promise<{ error: unknown }>;
    };
  };
}

/**
 * Purge a workspace's logo Storage object (#4916). Called from the SOLE-OWNED
 * workspace teardown in account-delete (where `workspaceId === userId` per the
 * N2 invariant) — NOT on shared-workspace member removal, which would delete a
 * shared asset. Uses the Storage API `.remove()` (the sanctioned path —
 * Supabase's `protect_delete` trigger blocks direct SQL DELETE on
 * storage.objects). Best-effort: a remove failure is reported, never thrown,
 * so it cannot abort the Art. 17 cascade. Retention = workspace lifetime.
 */
export async function purgeWorkspaceLogoObjects(
  workspaceId: string,
  service: StorageRemoveClient,
): Promise<void> {
  const { error } = await service.storage
    .from("workspace-logos")
    .remove([`${workspaceId}/logo.webp`]);
  if (error) {
    reportSilentFallback(error, {
      feature: "workspace-logo",
      op: "purge-on-account-delete",
      extra: { workspaceId },
    });
  }
}

const GITHUB_URL_RE =
  /^https:\/\/github\.com\/([a-zA-Z0-9._-]+)\/([a-zA-Z0-9._-]+?)(?:\.git)?\/?$/;

function parseGithubRepoUrl(
  repoUrl: string,
): { owner: string; repo: string } | null {
  const match = repoUrl.match(GITHUB_URL_RE);
  if (!match) return null;
  return { owner: match[1], repo: match[2] };
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const log = createChildLogger("workspace");

function getWorkspacesRoot(): string {
  return process.env.WORKSPACES_ROOT || "/workspaces";
}

const KNOWLEDGE_BASE_PROJECT_DIRS = [
  "brainstorms",
  "specs",
  "plans",
  "learnings",
] as const;

const DEFAULT_SETTINGS = {
  permissions: {
    allow: [] as string[],
  },
  sandbox: {
    enabled: true,
  },
};

/**
 * Provisions a workspace directory.
 *
 * Creates the directory structure, symlinks the Soleur plugin,
 * initializes a git repo, and writes default Claude settings.
 *
 * @param workspaceId The UUID of the workspace (`workspaces.id`). Solo signup
 *   passes `user.id` directly because migration 053 §1.1.7 N2 invariant
 *   guarantees `workspaces.id === user.id` for backfilled and trigger-created
 *   solo workspaces. Team-invite callers (Phase 5) resolve to the target
 *   workspace_id via `resolveWorkspacePathForUser` before calling this.
 * @returns The absolute path to the provisioned workspace.
 */
export async function provisionWorkspace(workspaceId: string): Promise<string> {
  if (!UUID_RE.test(workspaceId)) {
    throw new Error(`Invalid workspaceId format: ${workspaceId}`);
  }
  // Lowercase AFTER the case-insensitive shape check: the filesystem is case-sensitive, and
  // delete reaps the lowercase path, so every entry point must build the same one.
  // Refuse while a reap of this id is still running (its async rm would delete the new tree).
  assertWorkspaceNotBeingReaped(workspaceId);
  const workspacePath = join(getWorkspacesRoot(), workspaceId.toLowerCase());

  // 1. Create workspace root (skip if exists)
  ensureDir(workspacePath);

  // 2-4. Scaffold KB dirs, .claude/, plugin symlink (single entry point
  // — the `provisionWorkspaceWithRepo` path reuses the same helper).
  // `provisionWorkspace` is the default ("Start Fresh") path and always
  // writes the welcome sentinel; the repo-cloning path only writes it
  // when explicitly opted in.
  scaffoldWorkspaceDefaults(workspacePath, { suppressWelcomeHook: true });

  // 5. Initialize git repo (execFileSync avoids shell injection)
  try {
    // Reachable on an EXISTING workspace (any login whose workspace_status is not ready), so a `.git` an agent session
    // authored can be present: the shared host-git invocation (hardening arguments, scrubbed environment, `.git`
    // shape check). `init` takes no cwd/GIT_DIR (there is nothing to pin yet); `add`/`commit` pin the workspace's own.
    const runGit = (args: string[], pin: boolean): void => {
      const h = hostGitInvocation(args, { ...(pin ? { cwd: workspacePath } : {}), allowProtocol: ALLOW_PROTOCOL_NONE });
      execFileSync("git", h.args, { cwd: workspacePath, stdio: "pipe", env: h.env });
    };
    assertWorkspaceGitShape(workspacePath); // `init` re-initialises whatever a gitfile or symlink names: refuse first
    runGit(["init"], false);
    const hasCommit = (): boolean => {
      try {
        runGit(["rev-parse", "--verify", "--quiet", "HEAD"], true);
        return true;
      } catch (err) {
        if ((err as { status?: unknown }).status === 1) return false;
        throw err;
      }
    };
    // Not in a workspace that is in use: `add .` would take every unsaved file there, also those of another repository (Z10).
    if (!hasCommit()) {
      runGit(["add", "."], true);
      runGit(["commit", "-m", "Initial workspace"], true);
    }
  } catch (err) {
    log.warn({ err, workspaceIdHash: hashUserId(workspaceId) }, "Git init failed");
    // A refused `.git` (gitfile, symlink, commondir, redirecting entry) leaves a workspace that session-sync will also
    // refuse; the warn above is a breadcrumb only, so raise it (reason only: no path, no id).
    if (err instanceof HostGitRefusedError) {
      reportSilentFallback(new Error(`provisionWorkspace refused: ${err.reason}`), {
        feature: "workspace-provision",
        op: "git-refused",
        ...(err.detail ? { extra: { detail: err.detail } } : {}),
        message: "Host git refused the workspace .git shape during provisioning",
      });
    }
  }

  // Heal worktree git config HOST-SIDE (#4826): remove any extensions.worktreeConfig
  // that would force in-sandbox git to read the masked/unreadable .git/config.worktree
  // and fatal. Deliberately OUTSIDE the init/commit try so it runs whenever `git init`
  // produced a `.git/` even if `git add`/`git commit` failed (e.g. no git identity on a
  // runner). Best-effort + no-op on a healthy/absent-`.git` workspace.
  seedWorktreeConfig(workspacePath);

  return workspacePath;
}

/**
 * Provisions a workspace by cloning an existing GitHub repository.
 *
 * Uses a temporary credential helper to authenticate the clone via
 * GitHub App installation token. After cloning, overlays the Soleur
 * plugin symlink, creates .claude/settings.json, and scaffolds
 * knowledge-base/ subdirectories if missing.
 *
 * @param workspaceId    Workspace UUID (`workspaces.id`); for solo signup
 *                       this equals `user.id` per migration 053 N2 invariant.
 * @param repoUrl        HTTPS URL of the repo to clone
 * @param installationId GitHub App installation ID for token generation
 * @param userName       Git user.name for commits
 * @param userEmail      Git user.email for commits
 * @returns The absolute path to the provisioned workspace.
 */
export async function provisionWorkspaceWithRepo(
  workspaceId: string,
  repoUrl: string,
  installationId: number,
  userName?: string,
  userEmail?: string,
  options?: { suppressWelcomeHook?: boolean },
): Promise<string> {
  if (!UUID_RE.test(workspaceId)) {
    throw new Error(`Invalid workspaceId format: ${workspaceId}`);
  }

  assertWorkspaceNotBeingReaped(workspaceId);
  const workspacePath = join(getWorkspacesRoot(), workspaceId.toLowerCase());

  // 1. Pre-fetch the installation token so token-generation failures surface
  //    with a distinct "Token generation failed: …" message. The result is
  //    cached in memory by `generateInstallationToken` (5-min safety margin),
  //    so the redundant call inside `gitWithInstallationAuth` is free.
  try {
    // The permissions the clone below asks for, or this would warm another cache entry (#12668).
    await generateInstallationToken("customer", installationId, {
      permissions: { ...GIT_READ_TOKEN_PERMISSIONS },
    });
  } catch (err) {
    throw new Error(`Token generation failed: ${(err as Error).message}`);
  }

  // 2. Run preflight repo-access check in parallel with workspace cleanup.
  //    Preflight distinguishes "repo is gone / app has no access" from
  //    "git.github.com hiccup" — a degraded GitHub API does NOT block the
  //    clone. Parallelizing with `removeWorkspaceDir` (disk I/O) removes
  //    the ~150-400ms preflight from the happy-path critical path.
  // A reap may have started during the token await above; re-check before ANY removal or clone.
  assertWorkspaceNotBeingReaped(workspaceId);
  const parsed = parseGithubRepoUrl(repoUrl);
  const [access] = await Promise.all([
    parsed
      ? checkRepoAccess("customer", installationId, parsed.owner, parsed.repo)
      : Promise.resolve("degraded" as const),
    (async () => {
      if ((globalThis as Record<symbol, unknown>)[Symbol.for("soleur.kbSemantic.hostedRuntime")]) {
        try {
          const { abortAndEvictWorkspaceSemanticIndex } = await import("@/server/kb-semantic-service");
          await abortAndEvictWorkspaceSemanticIndex(workspaceId.toLowerCase(), [getWorkspacesRoot()]);
        } catch {
          // best-effort abort before repo re-provision
        }
        // Re-check reap barrier after async abort/evict wait before touching workspacePath.
        assertWorkspaceNotBeingReaped(workspaceId);
      }
      removeWorkspaceDir(workspacePath);
    })(),
  ]);

  if (access === "not_found") {
    throw new GitOperationError(
      "REPO_NOT_FOUND",
      "",
      "Repository not found or no longer accessible. Reinstall the Soleur GitHub App or choose a different repository.",
    );
  }
  if (access === "access_revoked") {
    throw new GitOperationError(
      "REPO_ACCESS_REVOKED",
      "",
      "The Soleur GitHub App no longer has access to this repository. Reinstall the app, then try again.",
    );
  }

  // ...and again after the preflight await: the clone must never start into a tree being reaped.
  assertWorkspaceNotBeingReaped(workspaceId);

  // 3. Clone the repository (shallow for speed). `gitWithInstallationAuth`
  //    uses GIT_ASKPASS + GIT_TERMINAL_PROMPT=0 so the token never appears
  //    in argv and any auth failure produces deterministic stderr instead
  //    of the silent "could not read Username" fall-through.
  try {
    await gitWithInstallationAuth(
      ["clone", "--depth", "1", repoUrl, workspacePath],
      installationId,
      { timeout: 120_000 },
    );
    log.info({ workspaceId, repoUrl }, "Repository cloned successfully");
  } catch (err) {
    const rawStderr = (err as { stderr?: Buffer })?.stderr?.toString() ?? "";
    const stderr = sanitizeGitStderr(rawStderr);
    const errorCode = classifyGitError(rawStderr);
    throw new GitOperationError(
      errorCode,
      stderr,
      `Git clone failed: ${stderr || (err as Error).message}`,
    );
  }

  // 6. Set git identity per workspace. Route the raw `git config` writes through
  //    the lock-free atomic writer (#6191, ADR-099 §Known latent surfaces): atomic
  //    by rename(2), so a stale/masked `.git/config.lock` cannot EEXIST the seed.
  //    Still best-effort — the outer try/catch → log.warn keeps a seed failure from
  //    ever stranding provisioning (atomicGitConfig itself never throws).
  if (userName) {
    try {
      atomicGitConfig(workspacePath, ["config", "user.name", userName]);
    } catch (err) {
      log.warn({ err, workspaceId }, "Failed to set git user.name");
    }
  }
  if (userEmail) {
    try {
      atomicGitConfig(workspacePath, ["config", "user.email", userEmail]);
    } catch (err) {
      log.warn({ err, workspaceId }, "Failed to set git user.email");
    }
  }

  // 6.5. Heal worktree git config HOST-SIDE (#4826): a fresh clone has no
  // extensions.worktreeConfig, so this is a no-op here — but keeps the provision and
  // session-boot paths symmetric with ensureWorkspaceRepoCloned.
  seedWorktreeConfig(workspacePath);

  // 7-9. Overlay plugin symlink, .claude/settings.json, and KB scaffolding
  // via the shared helper. Missing entries are created; existing directories
  // are preserved (e.g., when the clone already provides knowledge-base/).
  // Non-directory entries (files, symlinks) at expected-directory paths
  // throw — see `ensureDir` for the symlink-traversal rationale (#2333).
  scaffoldWorkspaceDefaults(workspacePath, {
    suppressWelcomeHook: options?.suppressWelcomeHook,
  });

  return workspacePath;
}

/** Pause before the final re-verification, so a straggling writer's file is caught. */
export const REAP_RECHECK_DELAY_MS = 250;

/**
 * Deletes a workspace's directories (Art. 17 erasure of the local working tree).
 *
 * Reaps `<root>/<workspaceId>` under every root from {@link workspaceReapRoots}:
 * `WORKSPACES_ROOT` FIRST, then `WORKTREE_ROOT` (raw and flag-independent, so the
 * live clone with the git-data split on AND a tree left behind after a rollback are
 * both erased, #8211). Roots resolve per root: a bad or unresolvable root is
 * recorded as a `resolver` failure and never skips the other. Each root's
 * `<id>.orphaned-<ms timestamp>` siblings (left by a PROVISION-time move-aside,
 * which ignores the outcome; nothing sweeps a `WORKTREE_ROOT`
 * orphan before the next deploy) are reaped
 * too, matched strictly on the exact validated id. Every target is attempted;
 * failures are thrown together as one {@link WorkspaceReapError} after the loop.
 *
 * "Erased" is decided by the tree being GONE, not by the original path being
 * absent: a move-aside (`removeWorkspaceDir` phase 3) counts as a FAILURE, the
 * path is re-checked after a short delay, and a symlink at the path is unlinked,
 * never followed. Uses execFileSync to avoid shell injection via the workspace
 * identifier; the id is lowercased before any path is built (the UUID check is
 * case-insensitive, the filesystem is not).
 *
 * @param workspaceId Workspace UUID. For solo account deletion this equals
 *   `user.id` per the N2 invariant; the caller (account-delete.ts) passes
 *   the userId directly because the user is by definition the sole member
 *   of their own backfilled workspace. Cross-workspace cleanup (member
 *   removal, Phase 5.5) does NOT call this path — it only revokes the
 *   membership row.
 */
export async function deleteWorkspace(workspaceId: string): Promise<void> {
  if (!UUID_RE.test(workspaceId)) {
    throw new Error(`Invalid workspaceId format: ${workspaceId}`);
  }
  const id = workspaceId.toLowerCase();
  // ONE reap per id at a time, registered synchronously (before the first await) so a provision
  // that arrives a tick later already sees it. A concurrent delete for the same id joins this
  // promise instead of racing its move-aside; the registration is released in `finally`.
  return runExclusiveReap(id, () => reapWorkspace(id, { tenantArtifacts: false }));
}

/**
 * The Art. 17 host-local reap of EVERYTHING this host keeps for a deleted workspace id (#13364,
 * CTO T1, CLO L7(c)). Called by account-delete (step 3) and by the per-host reconciler
 * (server/workspace-tree-erasure-reconciler.ts, only through its `reapIfOwnerGone` chokepoint), so
 * the local path and the cross-host path cannot diverge. It removes, with the same failure
 * accounting, guards and {@link WorkspaceReapError} as {@link deleteWorkspace}:
 *   - `<root>/<id>` and its `<id>.orphaned-<ts>` siblings under every raw reap root;
 *   - for each `sessionTranscriptDirs()` entry `T` and each reap root `R` (raw and canonical), the
 *     transcript entry `T/<claudeProjectSlug(R/<id>)>`, every `T/<that slug>-*` sibling and every
 *     `T/<that slug>.orphaned-<digits>` sibling. Each is a
 *     DIRECT child of `T` whose name contains the id; a symlink there is unlinked, never followed;
 *   - every `<root>/.dsar-export-<id>-<uuid>` export temp dir (CTO B-4: the name exists the moment
 *     `mkdir` succeeds);
 *   - every `<worktree root>/.soleur-push/run-<id>-<uuid>`, the private copy of an approved push (#14597). Runs of this
 *     workspace that have not started are ended first; one that has started is waited for, inside the same deadline.
 * A missing entry counts as success; any failure throws (the caller keeps the request open).
 *
 * `deleteWorkspace` (tree only) is NOT this function on purpose: repo/disconnect calls it for a LIVE
 * user, whose transcripts and in-flight export temp dir must survive.
 */
export async function reapWorkspaceTenantArtifacts(workspaceId: string): Promise<void> {
  if (!UUID_RE.test(workspaceId)) {
    throw new Error("Invalid workspaceId format");
  }
  const id = workspaceId.toLowerCase();
  return runExclusiveReap(id, () => reapWorkspace(id, { tenantArtifacts: true }));
}

/** Strictly `.dsar-export-<id>-<uuid>` (CTO B-4) for the exact (validated, lowercased) id. */
function isDsarExportTempOf(id: string, name: string): boolean {
  // The writer's own naming (dsarExportTempDirName = `${DSAR_EXPORT_TEMP_PREFIX}${id}-${uuid}`), never a copy.
  const prefix = `${DSAR_EXPORT_TEMP_PREFIX}${id}-`;
  return name.startsWith(prefix) && UUID_RE.test(name.slice(prefix.length));
}

/**
 * Transcript entries for `id` directly under transcripts dir `t`: the CLI's project slug of each reap
 * root's `<root>/<id>` (raw and canonical spellings), exact, followed by `-` (a session cwd below
 * the tree), or followed by `.orphaned-<digits>` (a moved-aside entry or tree). Returns the allowed root to guard removal with (the real path of `t`) and the targets.
 */
function transcriptTargets(
  id: string,
  t: string,
  roots: readonly string[],
): { allowed: string; paths: string[] } | null {
  const st = lstatOrNull(t);
  if (!st) return null; // ENOENT: nothing kept here
  const allowed = st.isSymbolicLink() ? realpathSync(t) : t;
  if (!lstatSync(allowed).isDirectory()) return null;
  const slugs = new Set<string>();
  for (const r of roots) {
    slugs.add(claudeProjectSlug(join(r, id)));
    try {
      const canon = canonicalizeRoot(r);
      if (canon) slugs.add(claudeProjectSlug(join(canon, id)));
    } catch {
      // the raw spelling is still covered
    }
  }
  const paths: string[] = [];
  for (const name of readdirSync(allowed)) {
    if (!name.includes(id)) continue;
    for (const slug of slugs) {
      // `<slug>.orphaned-<ms>` (E6): a transcript entry a failed earlier reap moved aside, or a session cwd
      // under a moved-aside tree; matched strictly like isOrphanOf (digits only after `.orphaned-`).
      if (name === slug || name.startsWith(`${slug}-`) || isOrphanOf(slug, name)) {
        paths.push(join(allowed, name));
        break;
      }
    }
  }
  return { allowed, paths };
}

/** Overall budget for one deleteWorkspace, across all roots and orphans. */
export const REAP_DEADLINE_MS = 5 * 60_000;

async function reapWorkspace(id: string, opts: { tenantArtifacts: boolean }): Promise<void> {
  // The 8-hex HMAC prefix, never the full HMAC (Art. 30 PA-39 (c): erasure monitoring carries a shortened code).
  const idHash = idHashPrefix(id);
  const deadline = Date.now() + REAP_DEADLINE_MS;
  // First, so that a push that is still preparing stops reading the tree this reap removes.
  if (opts.tenantArtifacts) endApprovedPushRuns({ workspaceId: id }, { endedBy: "workspace_erased" });

  const failures: ReapFailure[] = [];
  const errors: Error[] = [];
  const fail = (
    root: ReapFailureRoot,
    kind: ReapFailureKind,
    err?: unknown,
    label?: ReapRootLabel,
  ) => {
    const code =
      err && typeof (err as NodeJS.ErrnoException).code === "string"
        ? (err as NodeJS.ErrnoException).code
        : undefined;
    failures.push({ root, kind, ...(code ? { code } : {}), ...(label ? { label } : {}) });
    // Path-free summary: the raw error's message embeds `<root>/<uuid>`, so the raw error
    // is never logged or forwarded.
    const summary = Object.assign(
      new Error(
        `reap ${label ?? root} ${kind}${code ? ` (${code})` : err instanceof Error ? ` (${err.name})` : ""}`,
      ),
      code ? { code } : {},
    );
    errors.push(summary);
    log.error({ workspaceIdHash: idHash, root, label, kind, code }, "Workspace root reap failed");
  };

  // Roots resolve PER ROOT (see workspaceReapRoots): WORKSPACES_ROOT comes first and a
  // fault on one root is recorded without skipping the other. Nothing is resolved against
  // the cwd: a relative root is a fault, not a path.
  let roots: { label: ReapRootLabel; root: string }[] = [];
  let resolverFaults = 0;
  let worktreeRootFault = false;
  try {
    const resolved = workspaceReapRoots();
    roots = resolved.roots;
    for (const f of resolved.faults) {
      resolverFaults += 1;
      if (f.label === "worktree") worktreeRootFault = true;
      fail("resolver", "error", f.err, f.label);
    }
  } catch (err) {
    resolverFaults += 1;
    fail("resolver", "error", err);
  }

  // Abort any in-flight KB semantic background indexing and evict cached
  // Float32 vector matrices across both module bundles before rm -rf (#13311, CTO T2-r/T5).
  // Fast-path: skip cold dynamic import when hosted semantic runtime has never initialized in this process.
  if (roots.length > 0 && (globalThis as Record<symbol, unknown>)[Symbol.for("soleur.kbSemantic.hostedRuntime")]) {
    try {
      const { abortAndEvictWorkspaceSemanticIndex } = await import("./kb-semantic-service");
      await abortAndEvictWorkspaceSemanticIndex(
        id,
        roots.map((r) => r.root),
      );
    } catch {
      // Best-effort abort/eviction; reap must continue.
    }
  }

  // Each unit is one path to erase: the tree itself, plus any `<id>.orphaned-<ts>` sibling a
  // PROVISION-time move-aside left behind (that caller ignores the outcome, and nothing sweeps
  // a WORKTREE_ROOT orphan before the next deploy). Orphans are listed BEFORE the tree is touched, so the orphan this
  // very call may create stays a reported failure rather than being retried silently.
  const units: { label: ReapFailureRoot; root: string; path: string }[] = [];
  for (const { label, root } of roots) {
    try {
      for (const name of readdirSync(root)) {
        if (isOrphanOf(id, name)) units.push({ label, root, path: join(root, name) });
        else if (opts.tenantArtifacts && isDsarExportTempOf(id, name)) {
          units.push({ label: "dsar-export", root, path: join(root, name) });
        }
      }
    } catch (err) {
      if ((err as NodeJS.ErrnoException)?.code !== "ENOENT") fail(label, "error", err);
    }
    units.push({ label, root, path: join(root, id) });
  }

  // Session transcripts (CTO T1): direct children of each transcripts dir, keyed by the CLI's
  // project slug of `<root>/<id>`. A dir that is absent holds nothing (missing entry = success).
  if (opts.tenantArtifacts) {
    let transcriptDirs: string[] = [];
    try {
      transcriptDirs = sessionTranscriptDirs();
    } catch (err) {
      fail("transcripts", "error", err);
    }
    for (const t of transcriptDirs) {
      try {
        const found = transcriptTargets(id, t, roots.map((r) => r.root));
        for (const p of found?.paths ?? []) units.push({ label: "transcripts", root: found!.allowed, path: p });
      } catch (err) {
        fail("transcripts", "error", err);
      }
    }
  }

  // Each reap child holds the id until its callback fires, past the hard stop and past this reap
  // settling; the ceiling drops a never-exiting child's hold with one hashed breadcrumb.
  const childHold: ChildHold = {
    begin: () =>
      beginReapChild(id, () =>
        log.warn(
          { workspaceIdHash: idHash },
          "An abandoned reap child is still running at the hold ceiling; releasing the workspace id",
        ),
      ),
  };

  const removed: typeof units = [];
  const removeUnit = async (t: (typeof units)[number]): Promise<void> => {
    if (Date.now() >= deadline) {
      // Out of budget: record the unit as a timeout instead of starting another child.
      log.warn({ workspaceIdHash: idHash, root: t.label }, "Reap deadline exceeded; skipping remaining targets");
      fail(t.label, "timeout");
      return;
    }
    try {
      const existed = lstatOrNull(t.path) !== null;
      const outcome = await removeWorkspaceDirAsync(t.path, [t.root], childHold);
      if (outcome === "moved-aside") {
        fail(t.label, "moved-aside");
      } else if (lstatOrNull(t.path)) {
        // Verify, don't assume: lstat (never follows a link) must now report ENOENT.
        fail(t.label, "survived");
      } else if (existed) {
        removed.push(t);
        log.info({ workspaceIdHash: idHash, root: t.label }, "Workspace deleted");
      }
    } catch (err) {
      fail(t.label, err instanceof RemoveTimeoutError ? "timeout" : "error", err);
    }
  };
  for (const t of units) await removeUnit(t);

  // Last, because a push that has started is waited for: nothing else of the workspace waits with it. No new run can start
  // here, `beginApprovedPushRun` refuses a workspace that is being reaped.
  let pushFailureRecorded = 0;
  if (opts.tenantArtifacts) {
    try {
      if (await waitForApprovedPushRuns({ workspaceId: id }, Math.max(0, deadline - Date.now()))) {
        const root = approvedPushRoot();
        for (const name of await listApprovedPushRoot(root)) {
          if (parseApprovedPushRunName(name)?.workspaceId !== id) continue;
          const unit = { label: "approved-push", root, path: join(root, name) } as const;
          units.push(unit);
          await removeUnit(unit);
        }
      } else {
        fail("approved-push", "timeout");
        pushFailureRecorded = 1;
      }
    } catch (err) {
      // A worktree root that is not usable is already recorded above, by the resolver.
      if (!worktreeRootFault) {
        fail("approved-push", "error", err);
        pushFailureRecorded = 1;
      }
    }
  }

  // (#13891, CTO V1, CLO L1) The workspace's host-only git-data markers (`<raw WORKTREE_ROOT>/.soleur-markers/<id>`):
  // per-user, pseudonymous file names, erased with the workspace. Not a reap unit (it is not a tree and has no
  // move-aside); a failure is still recorded, path-free, under the worktree label. The removal is ALWAYS attempted (a
  // worktree root that fails canonicalization, or resolves to `/` through a symlink, can still hold removable markers
  // under the raw path). The one record dropped is the same-cause duplicate: the worktree root already faulted AND the
  // marker root refused the same raw text (`gitDataMarkerRoot()` throws a plain Error, no errno). An I/O failure (an
  // errno `code`) is a different cause and is recorded. A recorded marker failure counts as its own reap target.
  let markerFailureRecorded = 0;
  try {
    removeWorkspaceGitDataMarkers(id);
  } catch (err) {
    const sameCause = worktreeRootFault && typeof (err as NodeJS.ErrnoException | null)?.code !== "string";
    if (!sameCause) {
      fail("worktree", "error", err, "worktree");
      markerFailureRecorded = 1;
    }
  }

  // (#13975, CLO M2) An erased id never comes back, so leave a tombstone: the redeploy reap deletes any copy of this
  // workspace that an earlier generation retained (backup-pending). Never throws, never fails the reap (it reports).
  // Not on a tree-only delete (repo disconnect): that id lives on, and its later retained copy must stay.
  if (opts.tenantArtifacts) writeWorkspaceErasureTombstone(id);

  if (removed.length > 0) {
    await new Promise<void>((r) => setTimeout(r, REAP_RECHECK_DELAY_MS));
    for (const t of removed) {
      try {
        if (lstatOrNull(t.path)) fail(t.label, "recreated");
      } catch (err) {
        fail(t.label, "error", err);
      }
    }
  }

  if (failures.length > 0) {
    throw new WorkspaceReapError(failures, errors, units.length + resolverFaults + markerFailureRecorded + pushFailureRecorded);
  }
}

/**
 * Strictly `<id>.orphaned-<digits>`: the exact (already validated, lowercased) id, the
 * literal `.orphaned-`, and a millisecond timestamp (`Date.now()`) and nothing else. Never
 * a broader glob: another tenant's orphan, `<id>x`, or a doubly-orphaned name must not match.
 */
function isOrphanOf(id: string, name: string): boolean {
  const prefix = `${id}.orphaned-`;
  return name.startsWith(prefix) && /^\d{10,16}$/.test(name.slice(prefix.length));
}

function lstatOrNull(path: string): ReturnType<typeof lstatSync> | null {
  try {
    return lstatSync(path);
  } catch (err) {
    if ((err as NodeJS.ErrnoException)?.code === "ENOENT") return null;
    throw err;
  }
}

/**
 * Log fields for a workspace path: the leaf is a workspace UUID (= a user id for
 * solo workspaces), and these logs reach Sentry through the pino mirror, so the
 * raw path never travels, only the hashed leaf.
 */
function pathFields(workspacePath: string): { workspaceIdHash: string } {
  return { workspaceIdHash: idHashPrefix(basename(workspacePath)) };
}

/** What {@link removeWorkspaceDir} did to the path. */
export type RemoveOutcome = "removed" | "unlinked" | "absent" | "moved-aside";

/** Per-child time limits for the ASYNC reap (the sync path has none, unchanged). */
export const REAP_CMD_TIMEOUT_MS = {
  rm: 60_000,
  chmod: 30_000,
  find: 60_000,
  rmdir: 10_000,
  mv: 10_000,
} as const;

/** A removal child process was killed at its time limit (async path only). */
export class RemoveTimeoutError extends Error {
  readonly code = "ETIMEDOUT";
  constructor(cmd: string) {
    super(`Workspace cleanup timed out in ${cmd}`);
    this.name = "RemoveTimeoutError";
  }
}

// The command-runner seam shared by the sync and async removers. The phase LOGIC lives once
// in `removeSteps`; a runner only executes one command and reports whether it succeeded, so
// the two entry points cannot drift apart.
interface RemoveStep {
  cmd: keyof typeof REAP_CMD_TIMEOUT_MS;
  args: string[];
  /** The guard-resolved path this step works on (for the hashed breadcrumb only). */
  target: string;
}
type RemoveStepResult = { ok: true } | { ok: false; timedOut: boolean; code?: string };

function* removeSteps(
  workspacePath: string,
  allowedRoots: string[],
): Generator<RemoveStep, RemoveOutcome, RemoveStepResult> {
  const resolved = resolve(workspacePath);
  const allowed = allowedRoots.some((r) => {
    // A "/" root can never match: resolve("/") + "/" is "//", which no resolved path starts with.
    const root = resolve(r);
    return resolved !== root && resolved.startsWith(root + "/");
  });
  if (!allowed) {
    throw new Error("Refusing to remove path outside workspace root");
  }

  // lstat (not existsSync): existsSync follows links, so a dangling link looks
  // absent, and a link to a directory would be treated as the directory itself.
  // From here on use the GUARD-RESOLVED path, not the caller's string: it is absolute and
  // normalized, so no command can read it as an option, and what was authorised is what is run.
  // Where the command supports it, `--` also ends option parsing before the path (GNU
  // coreutils on node:22-slim: rm, chmod, rmdir, mv). `find` takes the absolute path as its
  // starting point ahead of the expression, which cannot be mistaken for an option either.
  if (lstatOrNull(resolved)?.isSymbolicLink()) {
    unlinkSync(resolved);
    return "unlinked";
  }

  if (!existsSync(resolved)) return "absent";

  const run = function* (step: RemoveStep): Generator<RemoveStep, RemoveStepResult, RemoveStepResult> {
    const r = yield step;
    if (!r.ok && r.timedOut) throw new RemoveTimeoutError(step.cmd);
    return r;
  };

  // Phase 1: Direct removal (works when all files owned by current user)
  if ((yield* run({ cmd: "rm", args: ["-rf", "--", resolved], target: resolved })).ok) return "removed";
  log.warn({ ...pathFields(resolved) }, "Direct rm -rf failed, attempting partial cleanup");

  // Phase 2: Fix permission bits on user-owned files, then delete individually.
  // chmod fixes restrictive modes (git pack 444, dirs 555) on files WE own; it may fail on
  // root-owned files -- continue to find -delete. find -delete continues past root-owned
  // files instead of aborting; its aggregate exit code is ignored.
  yield* run({ cmd: "chmod", args: ["-R", "u+rwX", "--", resolved], target: resolved });
  yield* run({ cmd: "find", args: [resolved, "-mindepth", "1", "-delete"], target: resolved });

  // Check if workspace dir is now empty (else: directory not empty -- root-owned files remain)
  if ((yield* run({ cmd: "rmdir", args: ["--", resolved], target: resolved })).ok) return "removed";

  // Phase 3: Move aside so provisioning can proceed.
  // mv (rename) operates on the parent directory's inode, not the contents,
  // so it succeeds even when the directory contains root-owned files.
  const orphanedPath = resolved + `.orphaned-${Date.now()}`;
  const mv = yield* run({ cmd: "mv", args: ["--", resolved, orphanedPath], target: resolved });
  if (mv.ok) {
    log.warn(
      { ...pathFields(resolved), orphanedAt: orphanedPath.slice(resolved.length) },
      "Workspace contained undeletable files; moved aside for background cleanup",
    );
    return "moved-aside";
  }
  log.error(
    { ...pathFields(resolved), errCode: mv.code },
    "Workspace cleanup failed: cannot move aside",
  );
  throw new Error("Workspace cleanup failed \u2014 please try again or contact support");
}

function runStepSync(step: RemoveStep): RemoveStepResult {
  try {
    execFileSync(step.cmd, step.args, { stdio: "pipe" });
    return { ok: true };
  } catch (err) {
    return { ok: false, timedOut: false, code: (err as NodeJS.ErrnoException)?.code };
  }
}

/**
 * Extra time past a child's own limit before the caller stops WAITING for it. A child stuck in
 * uninterruptible I/O ignores SIGKILL, so the per-child `timeout` alone can leave the await
 * pending forever; this hard stop records a timeout and moves on.
 */
export const REAP_HARD_STOP_GRACE_MS = 5_000;

/** Lets the async remover tell the per-id guard a child is alive (see workspace-reap-guard.ts). */
export interface ChildHold {
  begin: () => () => void;
}

function runStepAsync(step: RemoveStep, hold?: ChildHold): Promise<RemoveStepResult> {
  return new Promise((resolveStep) => {
    // The hold lasts until the child's callback ACTUALLY fires, not until the hard stop: an
    // abandoned child may still be running its rm (see workspace-reap-guard.ts).
    const releaseHold = hold?.begin();
    const hardStop = setTimeout(() => {
      log.warn(
        { ...pathFields(step.target), cmd: step.cmd, hardStop: true },
        "Reap child did not exit after its time limit; abandoning it",
      );
      resolveStep({ ok: false, timedOut: true });
    }, REAP_CMD_TIMEOUT_MS[step.cmd] + REAP_HARD_STOP_GRACE_MS);
    execFile(
      step.cmd,
      step.args,
      { timeout: REAP_CMD_TIMEOUT_MS[step.cmd], killSignal: "SIGKILL" },
      (err) => {
        clearTimeout(hardStop);
        releaseHold?.();
        if (!err) return resolveStep({ ok: true });
        const e = err as NodeJS.ErrnoException & { killed?: boolean };
        resolveStep({ ok: false, timedOut: e.killed === true, code: e.code ? String(e.code) : undefined });
      },
    );
  });
}

/**
 * Removes a workspace directory, handling permission-denied errors from
 * root-owned files (created by bubblewrap sandbox UID remapping).
 *
 * Phase 1: Direct rm -rf (fast path for user-owned files).
 * Phase 2: chmod to fix restrictive permission bits, then find -delete
 *          which continues past individual permission errors.
 * Phase 3: move the tree aside (`<path>.orphaned-<ts>`) when files remain.
 *
 * Throws if the directory cannot be fully removed AND cannot be moved aside.
 *
 * `allowedRoots` is the set of roots the path must be a strict child of; it
 * DEFAULTS to the single workspaces root, so existing callers keep the exact
 * guard. A `/` root never matches. A symlink at the path is unlinked, never
 * followed.
 *
 * Returns what happened. `"moved-aside"` means the tree was only RENAMED to
 * `<path>.orphaned-<ts>` (undeletable files remain on disk): the path is free for
 * re-provisioning, which is all the provision caller needs and why it ignores the
 * return, but it is NOT an erasure, so `deleteWorkspace` treats it as a failure.
 *
 * SYNCHRONOUS: it blocks the event loop for the length of the removal. Only the
 * provision callers use it; the erasure path uses {@link removeWorkspaceDirAsync}.
 */
export function removeWorkspaceDir(
  workspacePath: string,
  allowedRoots: string[] = [getWorkspacesRoot()],
): RemoveOutcome {
  const gen = removeSteps(workspacePath, allowedRoots);
  let next = gen.next();
  while (!next.done) next = gen.next(runStepSync(next.value));
  return next.value;
}

/**
 * Same phases, guards, allowed-roots, symlink handling and {@link RemoveOutcome}s as
 * {@link removeWorkspaceDir} (one shared step generator), but every child process runs
 * through async `execFile` with a per-command time limit ({@link REAP_CMD_TIMEOUT_MS}),
 * so a node_modules-heavy tree does not block the event loop and a wedged `rm` cannot hang
 * the caller: a timeout rejects with {@link RemoveTimeoutError}.
 */
export async function removeWorkspaceDirAsync(
  workspacePath: string,
  allowedRoots: string[] = [getWorkspacesRoot()],
  hold?: ChildHold,
): Promise<RemoveOutcome> {
  const gen = removeSteps(workspacePath, allowedRoots);
  let next = gen.next();
  while (!next.done) next = gen.next(await runStepAsync(next.value, hold));
  return next.value;
}

/**
 * Create `dirPath` if missing; throw if an existing entry at the path is not
 * a directory (file, symlink, FIFO, etc.).
 *
 * TOCTOU-safe: uses a single `lstatSync` call to authoritatively classify the
 * entry without following symlinks, so we never "check then open" with two
 * syscalls (CWE-367). Rejects symlinks unconditionally — knowledge-base
 * scaffolding paths must never be symlinks in the first place (#2333).
 */
function ensureDir(dirPath: string): void {
  try {
    const st = lstatSync(dirPath);
    if (!st.isDirectory()) {
      throw new Error(`Refusing to scaffold over non-directory: ${dirPath}`);
    }
    return;
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code !== "ENOENT") throw err;
  }
  mkdirSync(dirPath, { recursive: true });
}

/**
 * Idempotent scaffolding for a workspace directory: creates the
 * knowledge-base/ layout, writes `.claude/settings.json`, overlays the
 * Soleur plugin symlink, and (optionally) suppresses the welcome hook.
 *
 * Called from both `provisionWorkspace` ("Start Fresh") and
 * `provisionWorkspaceWithRepo` (git clone) so the two paths produce
 * identical workspaces. Any non-directory entry at an expected-directory
 * path (symlink, file) causes `ensureDir` to throw — see #2333.
 *
 * @param workspacePath   Absolute path to an already-existing workspace root.
 * @param options.suppressWelcomeHook  When true, writes
 *   `.claude/soleur-welcomed.local` so the guided onboarding flow does not
 *   re-trigger. `provisionWorkspace` passes true; the repo-cloning path
 *   passes the user's explicit choice.
 */
export function scaffoldWorkspaceDefaults(
  workspacePath: string,
  options: { suppressWelcomeHook?: boolean } = {},
): void {
  // Knowledge-base layout
  const kbRoot = join(workspacePath, "knowledge-base");
  ensureDir(kbRoot);
  ensureDir(join(kbRoot, "overview"));
  const projectDir = join(kbRoot, "project");
  ensureDir(projectDir);
  for (const sub of KNOWLEDGE_BASE_PROJECT_DIRS) {
    ensureDir(join(projectDir, sub));
  }

  // .claude/settings.json — canUseTool-routed permissions (see #725).
  const claudeDir = join(workspacePath, ".claude");
  ensureDir(claudeDir);
  writeFileSync(
    join(claudeDir, "settings.json"),
    JSON.stringify(DEFAULT_SETTINGS, null, 2) + "\n",
  );

  if (options.suppressWelcomeHook) {
    writeFileSync(join(claudeDir, "soleur-welcomed.local"), "");
  }

  // Soleur plugin symlink — best effort (warn-only on failure so a broken
  // symlink doesn't block workspace creation).
  const pluginsDir = join(workspacePath, "plugins");
  ensureDir(pluginsDir);
  const symlinkTarget = join(pluginsDir, "soleur");
  if (!existsSync(symlinkTarget)) {
    try {
      symlinkSync(getPluginPath(), symlinkTarget);
    } catch (err) {
      log.warn({ err, workspacePath }, "Failed to symlink plugin");
    }
  } else {
    // Diagnostic breadcrumb (C3 / ADR-093): the workspace already has a
    // plugins/soleur entry, so the symlink is skipped. If it is a REAL directory
    // (not our symlink), the connected repo ships its OWN committed plugin copy —
    // the previously-SILENT shadow condition behind the #4826 delivery wedge. This
    // is diagnostic-only, NOT an alert: both SDK factories load getPluginPath()
    // (the deployed root), so the committed copy is inert for the SDK — the fix
    // this ADR records already neutralizes it. Emitting the field makes the
    // collision path observable (it was blind during the 5-round saga).
    try {
      if (lstatSync(symlinkTarget).isDirectory()) {
        log.warn(
          { workspacePath, connectedRepoShipsPlugin: true },
          "connected repo ships plugins/soleur/ — deployed plugin is authoritative via SDK load (getPluginPath()); workspace copy is inert for the SDK (ADR-093)",
        );
      }
    } catch {
      // lstat race (entry removed between existsSync and lstat) — non-critical diagnostic; ignore.
    }
  }
}
