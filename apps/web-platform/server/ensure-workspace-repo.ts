import { existsSync } from "node:fs";
import { rm, rename, cp, readdir, mkdir } from "node:fs/promises";
import { join, basename } from "node:path";
import { randomUUID } from "node:crypto";

import { gitWithInstallationAuth, sanitizeGitStderr } from "@/server/git-auth";
import { reportSilentFallback } from "@/server/observability";
import { reportRepoCloneFailed } from "@/server/repo-resolver-divergence";
import { createChildLogger } from "@/server/logger";
import {
  isValidGitWorkTree,
  isEmptyCorruptGitDir,
  probeGitWorktreeShape,
  isStrandingFilePointer,
} from "@/server/git-worktree-validity";
import { withWorkspacePermissionLock } from "@/server/workspace-permission-lock";
import { isGitDataStoreEnabled } from "@/server/workspace-resolver";
import { isWorkspaceBeingReaped } from "@/server/workspace-reap-guard";
import { fetchFromGitData } from "@/server/git-data-client";
import { resolveWorktreeId } from "@/server/worktree-write-lease";
import { seedWorktreeConfig } from "@/server/worktree-config-seed";
import { runWorkspaceLocalGit } from "@/server/workspace-local-git";
import {
  FULL_SHA_RE,
  isFirstSessionStoreMiss,
  preserveStoreTip as preserveStoreTipWith,
} from "@/server/git-data-rescue";
import { clearGitDataMarker, writeGitDataMarker } from "@/server/git-data-markers";
import {
  classifyGitDataUnavailable,
  reportGitDataStoreTipRescued,
  reportGitDataUnavailable,
} from "@/server/git-data-availability";
import { gitErrorFacts, gitErrorName } from "@/server/git-error-facts";
import { classifyGitDataPinFault } from "@/server/git-data-pin-fault";

const log = createChildLogger("ensure-workspace-repo");

// Sub-PR 3.D (#5274 Phase 3, ADR-068) — the clone-from-git-data overlay runs a
// handful of LOCAL, network-free git ops (rev-parse / show-ref / merge-base --is-ancestor /
// branch / reset --hard) against the freshly-cloned workspace. `reset --hard` is conditional:
// it runs only when the store tip descends from the clone tip AND the clone is not already at
// the store tip; `branch` runs only to preserve a store tip the overlay declines to adopt (or
// cannot classify). These are deliberately NOT routed
// through `gitWithInstallationAuth`: that helper injects the GitHub App
// installation token via GIT_ASKPASS for the AUTHED clone, but these ops touch
// only the local object store / refs — no network, no credentials. They run
// through the shared token-free workspace runner (#12600, CTO ruling D21: the
// twin that lived here is merged): host-git hardening + scrubbed env,
// `GIT_ALLOW_PROTOCOL=none`, an array-form exec (no shell → no argv/flag-
// smuggling) with cwd pinned to the workspace, a 30 s bound and SIGKILL.
type LocalGitFn = (args: string[], cwd: string) => Promise<{ stdout: string }>;

const realLocalGit: LocalGitFn = async (args, cwd) => ({
  stdout: (await runWorkspaceLocalGit(args, { cwd, timeout: 30_000 })).toString(),
});

let localGitFn: LocalGitFn = realLocalGit;

/** @internal test seam — the local (network-free) git exec used by the git-data
 * overlay, injectable so show-ref present/absent is controllable without a live
 * git or real refs. */
export function __setLocalGitForTests(fn: LocalGitFn): void {
  localGitFn = fn;
}

// #11704 / #13891 (CTO V2 (9)) — the rescue helpers and the first-session-miss classifier live in the
// leaf module git-data-rescue.ts, shared with the session-end pre-push check.

const preserveStoreTip = (workspacePath: string, dataRef: string): Promise<void> =>
  preserveStoreTipWith(localGitFn, workspacePath, dataRef);

/**
 * The name of the checked-out branch, or `HEAD` for a detached copy (which no stored branch is named after). From the full ref
 * (#15006, C5): with a tag of the same name, git's short form is `heads/<branch>`.
 */
async function checkedOutBranch(workspacePath: string): Promise<string> {
  try {
    const ref = (await localGitFn(["symbolic-ref", "-q", "HEAD"], workspacePath)).stdout.trim();
    return ref.startsWith("refs/heads/") ? ref.slice("refs/heads/".length) : "HEAD";
  } catch (err) {
    if ((err as { code?: unknown } | null)?.code === 1) return "HEAD";
    throw err;
  }
}

// (#13891, CTO R7) A `--depth 1` clone cannot tell "store behind the clone" (the user's GitHub branch moved on, e.g. a
// PR merged on GitHub) from "diverged": both answer exit 1. On that branch only, the clone is deepened once by a bounded
// number of commits over the authed origin, then asked whether the store tip is an ancestor of HEAD. The deeper history
// also lets the session-end pre-push check see the same ancestry. Past N commits behind it stays "set aside"
// (deferred: a --shallow-since/unshallow fallback).
export const GIT_DATA_OVERLAY_DEEPEN_COMMITS = 200;
type DeepenFn = (workspacePath: string, installationId: number, commits: number) => Promise<void>;
const realDeepen: DeepenFn = async (workspacePath, installationId, commits) => {
  await gitWithInstallationAuth(["fetch", `--deepen=${commits}`, "--no-tags", "origin"], installationId, {
    cwd: workspacePath,
    timeout: 30_000,
  });
};
let deepenFn: DeepenFn = realDeepen;
let deepenCommits = GIT_DATA_OVERLAY_DEEPEN_COMMITS;

/** @internal test seam: the overlay's bounded deepen and its commit count; `null` restores production's. */
export function __setOverlayDeepenForTests(fn: DeepenFn | null, commits: number = GIT_DATA_OVERLAY_DEEPEN_COMMITS): void {
  deepenFn = fn ?? realDeepen;
  deepenCommits = commits;
}

/**
 * True only when, after the bounded deepen, the store tip is an ancestor of HEAD (the store is behind the clone). A
 * deepen failure or timeout, or any ancestry answer but exit 0, is false: the caller sets the store tip aside as before.
 * Never throws.
 */
async function storeTipBehindClone(workspacePath: string, dataRef: string, installationId: number): Promise<boolean> {
  try {
    await deepenFn(workspacePath, installationId, deepenCommits);
  } catch (err) {
    // Path-free: the error embeds the clone's argv and paths. The store tip is set aside, as before R7.
    log.warn(
      { op: "git-data-overlay-deepen-failed", errName: gitErrorName(err), ...gitErrorFacts(err) },
      "git-data overlay: could not deepen the fresh clone to compare it with the store tip; the store tip is set aside",
    );
    return false;
  }
  try {
    await localGitFn(["merge-base", "--is-ancestor", dataRef, "HEAD"], workspacePath);
    return true;
  } catch {
    return false;
  }
}

// Strict github.com HTTPS allowlist. The clone arg is also `--`-guarded against
// argv flag-smuggling; this format check is defense-in-depth so a malformed /
// non-github repo_url never reaches `git clone` (review PR #4890, HIGH).
const GITHUB_HTTPS_REPO_RE =
  /^https:\/\/github\.com\/[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+(\.git)?$/;

// Test seam: the orchestration (`ensureWorkspaceRepoCloned`) is unit-tested by
// stubbing the graft mechanic so the decision logic + fail-soft posture are
// covered without touching real git/fs. Production uses the real implementation.
type GraftFn = (
  workspacePath: string,
  repoUrl: string,
  installationId: number,
) => Promise<void>;

let graftFn: GraftFn = realGraftRepoClone;

/** @internal test seam */
export function __setGraftForTests(fn: GraftFn): void {
  graftFn = fn;
}

/**
 * Result of a session-start re-provision attempt (#5340 / #5240 design item #2).
 * Deliberately 2-variant. There are now TWO consumers:
 *   1. the cc reconnect honest-message branch, which keys SOLELY on `"failed"`
 *      (its only question is "did recovery fail?"); and
 *   2. the push-reconcile surface (workspace-reconcile-on-push.ts), which ALSO
 *      reads the `"ok"` variant — but NOT as a heal proxy: `"ok"` folds every
 *      benign exit (not-connected, `.git`-present no-op, skipped-bad-url, cloned),
 *      so the reconcile caller pairs it with a readiness RE-PROBE
 *      (`outcome === "ok" && isReadyGitWorkTree(...)`, #5733 — NOT
 *      `isValidGitWorkTree`, which would falsely classify a re-clone-over-pointer
 *      since a `.git` FILE pointer passes the lstat-structural check) to
 *      distinguish an actual re-clone from a benign skip that healed nothing.
 * `"failed"` is ONLY the genuine clone-catch / honest-block signal. Callers may
 * key on `"ok"` (with a validity re-probe), not only on `"failed"`.
 */
export type ReprovisionOutcome = "failed" | "ok";

export interface EnsureWorkspaceRepoArgs {
  userId: string;
  workspacePath: string;
  /** Per-user installation (resolveInstallationId, membership-checked). null = not connected. */
  installationId: number | null;
  /** Per-user connected repo (getCurrentRepoUrl, normalized). null/empty = not connected. */
  repoUrl: string | null;
}

/**
 * Unconditional pre-sandbox workspace-dir guarantee.
 *
 * The agent runs inside an SDK bubblewrap sandbox whose `cwd` is frozen to
 * `workspacePath` at `query()` construction (`agent-runner-query-options.ts`);
 * bwrap `chdir`s into that path and REQUIRES it to EXIST. After a sandbox/host
 * reclaim the dir can be gone — and dir-existence is a STRONGER precondition
 * than clone-eligibility: `ensureWorkspaceRepoCloned` early-returns for
 * not-connected (no `installationId`/`repoUrl`) and `.git`-present workspaces
 * BEFORE it ever reaches `realGraftRepoClone`'s own mkdir, so a reclaimed
 * not-connected (or `.git`-present-but-root-deleted) workspace would otherwise
 * get NO dir re-creation and the sandbox builds against a non-existent CWD
 * (the "configured CWD `/workspaces/<uuid>` doesn't exist" symptom). This mkdir
 * is therefore UNCONDITIONAL and independent of the clone (PR #5367's conditional
 * mkdir stays — it is correct for the clone; this is the wider precondition).
 *
 * Fail-soft-but-loud (per the not-connected fail-soft hazard): one bounded retry,
 * then mirror to Sentry (`cq-silent-fallback-must-mirror-to-sentry`) and THROW.
 * It must NOT silently proceed to construct a sandbox against a still-missing dir
 * — for the not-connected case there is no clone to recover and no clone-`"failed"`
 * to surface the honest "workspace reclaimed" message, so silent-proceed would
 * reconstruct the exact original symptom with only a swallowed Sentry event. The
 * throw rides the caller's existing `query()`-construction catch, which surfaces
 * the retryable error envelope to the conversation.
 *
 * Creates ONLY the workspace root (`recursive: true`), never `.git` — so the
 * clone's `.git`-absent no-op guard and `"failed"` honest-message path are
 * unperturbed. Recursive mkdir on an existing dir is idempotent.
 */
export async function ensureWorkspaceDirExists(
  workspacePath: string,
  ctx: { feature: string; userId: string },
): Promise<void> {
  try {
    await mkdir(workspacePath, { recursive: true });
  } catch {
    try {
      await mkdir(workspacePath, { recursive: true }); // bounded single retry
    } catch (err) {
      reportSilentFallback(err, {
        feature: ctx.feature,
        op: "ensure-workspace-dir-presandbox",
        extra: { userId: ctx.userId },
        message:
          "pre-sandbox workspace-dir ensure failed; surfacing a retryable error instead of building a sandbox against a non-existent CWD",
      });
      throw new Error(
        "workspace directory could not be ensured before sandbox construction",
      );
    }
  }
}

/**
 * Session-start self-heal: ensure the user's connected repo is cloned into their
 * workspace WHEN — and only when — the workspace has NO git repository at all.
 * Generic per-user/per-repo (owner/repo + installation token are the caller's
 * membership-checked values; nothing is hardcoded).
 *
 * SAFETY (review PR #4890 — brand-survival single-user-incident threshold):
 *   - We ONLY act when `<workspacePath>/.git` is ABSENT (the exact prod symptom:
 *     "No Git repository found"). When ANY `.git` already exists we NO-OP and
 *     never touch it. This deliberately does NOT auto-repair an origin mismatch:
 *     blowing away an existing `.git` could destroy un-pushed commits /
 *     uncommitted edits, and would clobber a "Start Fresh" workspace (which has
 *     a `.git` with no origin by design). Repo *reconnect* is the canonical
 *     `/api/repo/setup` path's job (wipe-and-reclone), not this self-heal.
 *   - A workspace with no `.git` has no git history to lose → grafting is safe.
 *   - Fail-soft: any failure mirrors to Sentry
 *     (`cq-silent-fallback-must-mirror-to-sentry`) and the function resolves —
 *     it NEVER throws into the conversation.
 *   - The graft lands `.git` LAST (success sentinel) so a partial failure leaves
 *     the workspace `.git`-less and the next cold conversation retries — never a
 *     half-grafted state that the no-op guard would permanently mask.
 *
 * The installation token rides GIT_ASKPASS inside `gitWithInstallationAuth`
 * (never in a remote URL, never logged) — `hr-github-app-auth-not-pat`.
 * The clone is shallow (`--depth 1`) — a deliberate first-slice limitation
 * (full-history / branch checkout is follow-up scope).
 *
 * CONCURRENCY (#14085): the entire decision, heal, graft, config-seed, and
 * git-data overlay runs under ONE outer `withWorkspacePermissionLock(workspacePath)`
 * so concurrent cold dispatches never interleave working-tree `cp`,
 * `git fetch --update-shallow` (`.git/shallow` rewrite race), or `reset --hard`.
 * Callers MUST NOT hold `withWorkspacePermissionLock(workspacePath)` when calling
 * `ensureWorkspaceRepoCloned` (the lock is non-re-entrant FIFO).
 */
export async function ensureWorkspaceRepoCloned(
  args: EnsureWorkspaceRepoArgs,
): Promise<ReprovisionOutcome> {
  const { userId, workspacePath, installationId, repoUrl } = args;
  if (installationId === null || !repoUrl) return "ok"; // not connected → nothing to ensure

  // #8211: never re-clone into a workspace whose reap is still running (deleteWorkspace's async rm
  // would delete the new clone). Honest-blocking for the moment; the next boot finds the settled state.
  if (isWorkspaceBeingReaped(basename(workspacePath))) return "failed";

  return await withWorkspacePermissionLock(workspacePath, async () => {
    // Re-check under lock in case a reap began while this caller was queued.
    if (isWorkspaceBeingReaped(basename(workspacePath))) return "failed";

    // #5733 — STRANDING gitdir-POINTER heal (BEFORE the validity no-op below). A
    // `.git` FILE at a workspace ROOT is never a legitimate linked-worktree (a
    // personal workspace is always a top-level clone), yet `isValidGitWorkTree`
    // treats it as VALID (`git-worktree-validity.ts › isValidGitWorkTree()`). When that pointer's
    // `gitdir:` target ESCAPES the workspace (unreadable under the sandbox's
    // `denyRead:["/workspaces"]`), the agent's IN-BWRAP `git rev-parse` strands.
    // Only the ESCAPING/unclassifiable pointer is healed (`isStrandingFilePointer`)
    // — a non-escaping in-workspace pointer is readable in-sandbox, does NOT
    // strand, and is left untouched (never needlessly re-cloned, never risks user
    // work). Remove the stale pointer FILE and fall through to a fresh
    // self-contained clone from origin HEAD. This is NOT a widening of the
    // empty-corrupt rm fingerprint (a RECURSIVE `.git` DIR removal of an
    // object-bearing dir); a `.git` FILE is a single pointer with NO objects —
    // nothing to lose. Serialized by the outer `withWorkspacePermissionLock`;
    // the emit fires ONLY after a confirmed unlink.
    if (isStrandingFilePointer(probeGitWorktreeShape(workspacePath))) {
      try {
        await rm(join(workspacePath, ".git"), { force: true }); // single FILE, NOT recursive
      } catch (err) {
        reportSilentFallback(err, {
          feature: "ensure-workspace-repo",
          op: "gitdir-pointer-rm",
          extra: { userId, hasInstallation: true },
          message:
            "failed to remove stale gitdir pointer under lock; honest-blocking",
        });
        return "failed";
      }
      reportSilentFallback(new Error("workspace .git was a stale gitdir pointer"), {
        feature: "ensure-workspace-repo",
        op: "gitdir-pointer-reclone",
        extra: { userId, hasInstallation: true },
        message:
          "personal workspace .git was an escaping FILE pointer (strands the agent's in-bwrap git rev-parse); removed the pointer and re-cloning a self-contained repo",
      });
      // Pointer removed → fall through to the validity gate + clone below.
    }

    // NEVER touch a VALID repo (Start-Fresh, already-cloned, or a different origin
    // the user is intentionally using). Validity — not mere presence — is the
    // no-op gate (2026-06-19): a `.git` that exists but is corrupt must NOT mask
    // the heal the way bare `existsSync` did. (A STRANDING `.git` FILE pointer was
    // handled and removed just above; a non-stranding in-workspace pointer is a
    // valid linked tree we intentionally preserve here.)
    // Evaluated under the outer lock (#14085) so a queued cold caller wakes up
    // ONLY after the winner's clone + git-data overlay has finished.
    if (isValidGitWorkTree(workspacePath)) {
      // #4826 — HEAL the worktree git config HOST-SIDE on every session boot of an EXISTING
      // valid workspace. Workspaces damaged by the earlier (#6064/#6068) seed carry a
      // persisted `extensions.worktreeConfig=true` that makes in-sandbox git fatal on the
      // masked/unreadable `.git/config.worktree`; this unsets it (host-side, where that path
      // is readable) so git works and `git worktree add` runs natively. Idempotent +
      // best-effort (never throws); a no-op on an already-healthy workspace.
      seedWorktreeConfig(workspacePath);
      return "ok";
    }

    // `.git` EXISTS but is INVALID. The destructive removal is authorized ONLY by
    // the POSITIVE empty-corrupt fingerprint (`.git` dir + HEAD ENOENT + objects
    // ENOENT — no objects = no commits to lose). A populated-but-broken `.git`, an
    // EACCES/EIO blip, or a `.git` FILE does NOT match → honest-block ("failed"),
    // NEVER rm (deepen-plan F2: never destroy on the negation of validity).
    if (existsSync(join(workspacePath, ".git"))) {
      if (!isEmptyCorruptGitDir(workspacePath)) {
        reportSilentFallback(
          new Error("corrupt .git not safely removable"),
          {
            feature: "ensure-workspace-repo",
            op: "corrupt-worktree-block",
            extra: { userId, hasInstallation: true },
            message:
              "workspace .git exists but is invalid and does NOT match the empty-corrupt fingerprint (populated-broken / EACCES / gitdir-file); honest-blocking, NOT removing",
          },
        );
        return "failed";
      }
      // Empty-corrupt fingerprint matched → remove `.git` under the outer workspace lock.
      try {
        await rm(join(workspacePath, ".git"), { recursive: true, force: true });
      } catch (err) {
        reportSilentFallback(err, {
          feature: "ensure-workspace-repo",
          op: "corrupt-worktree-rm",
          extra: { userId, hasInstallation: true },
          message: "failed to remove empty-corrupt .git under lock; honest-blocking",
        });
        return "failed";
      }
    }

    if (!GITHUB_HTTPS_REPO_RE.test(repoUrl)) {
      reportSilentFallback(new Error("repo_url failed github-https allowlist"), {
        feature: "ensure-workspace-repo",
        op: "validate-repo-url",
        extra: { userId, hasInstallation: true },
        message: "connected repo_url is not a github.com HTTPS URL; skipping self-heal",
      });
      return "ok"; // benign skip — a malformed URL is NOT a recovery failure
    }

    try {
      await graftFn(workspacePath, repoUrl, installationId);

      // #4826 — heal worktree git config on the freshly-grafted `.git` (host-side),
      // same as the provision-time clone path. A no-op on a clean clone.
      seedWorktreeConfig(workspacePath);

      // Sub-PR 3.D (#5274 Phase 3, ADR-068) — clone-from-git-data read-source
      // OVERLAY. Rehydration = clone(GitHub) → overlay(git-data). git-data ⊇ the
      // GitHub origin in committed-ref completeness (syncPush only auto-commits
      // knowledge-base/** + reroutes protected-branch pushes to a PR branch, while
      // replicateToGitData pushes every differing local head and tag under a per-ref
      // `--force-with-lease`), so a fresh GitHub clone can be
      // strictly BEHIND the user's latest committed tip on git-data. After a fresh
      // graft we fetch the user's worktree namespace into refs/remotes/git-data/*
      // and, if the primary branch has a git-data tip that DESCENDS from the clone tip
      // (ancestry gate, #11704) and the clone is not already at it, reset --hard onto it.
      // A tip that does not descend is preserved on a local `soleur-store-tip-<hex>`
      // branch and the clone stands; an indeterminate ancestry result is preserved the
      // same way (best-effort) and then reported at level 50 with no reset.
      //
      // SAFETY INVARIANT (the CTO's proof): this block is reachable ONLY on the
      // fresh-graft path, which sits AFTER the early-return
      // `if (isValidGitWorkTree(workspacePath)) return "ok"` above. Any LIVE
      // worktree that could hold local-only commits returns BEFORE reaching here —
      // by construction zero local-only commits exist at the reset point, so the
      // reset can never discard user work.
      //
      // FAIL-SOFT: git-data is an OVERLAY, not a hard dependency — the GitHub clone
      // is a valid standalone fallback. A git-data reachability blip must NEVER
      // fail the clone, so the whole overlay is wrapped and any error is mirrored
      // to Sentry (cq-silent-fallback-must-mirror-to-sentry) while we still
      // `return "ok"`.
      if (isGitDataStoreEnabled()) {
        const workspaceId = basename(workspacePath);
        // (#13891, CTO V1) The overlay-pending marker is written BEFORE the fetch, so a process killed
        // mid-fetch still leaves it; it is cleared on every clean overlay outcome below. It drives only the
        // user's `stale_workspace` card and the agent directive; data safety is the session-end pre-push
        // check, which runs whether or not the marker exists.
        let worktreeId: string | null = null;
        try {
          worktreeId = resolveWorktreeId(userId); // validates + returns per-user id
          writeGitDataMarker("overlay-pending", workspaceId, worktreeId);
          const rescueHeadsLocal = await fetchFromGitData({ userId, workspaceId, worktreeId, workspacePath });
          let storeTipSetAside = false;

          // Resolve the freshly-cloned primary branch (LOCAL, network-free).
          const primary = await checkedOutBranch(workspacePath);
          const dataRef = `refs/remotes/git-data/${primary}`;

          // Does git-data hold a tip for this branch? `show-ref --verify --quiet`
          // exits non-zero (rejects) when the ref is absent (empty git-data /
          // first-ever session) — in which case we keep the GitHub clone as-is.
          let refPresent = true;
          try {
            await localGitFn(["show-ref", "--verify", "--quiet", dataRef], workspacePath);
          } catch {
            refPresent = false;
          }

          if (refPresent && isValidGitWorkTree(workspacePath)) {
            // #11704 (CTO F4/F7/F11/F14) — ANCESTRY GATE. Adopt the store tip only when it
            // descends from the fresh clone tip. Exit 0 = descends (reset); exit 1 = it
            // does not (skip; the store tip is preserved on a rescue branch unless the
            // deepened clone shows it is merely behind). Any other exit (e.g.
            // 128 on a missing object) is INDETERMINATE: not an answer. Behaviour (F14,
            // amends F4/F7): the store tip is still preserved best-effort (a failure of that
            // secondary step is swallowed), then the ORIGINAL error is rethrown into the
            // level-50 catch below, and the reset never runs. Without the rescue, no local branch
            // would hold the store tip, and only the next session-end push's pre-push check would
            // keep its per-ref lease push from replacing that tip with the clone line.
            // The clone is `--depth 1` and the store is shallow, so exit 1 alone cannot tell
            // "store behind the clone" from "diverged": the bounded deepen below decides (CTO R7).
            let descends = false;
            try {
              await localGitFn(
                ["merge-base", "--is-ancestor", "HEAD", dataRef],
                workspacePath,
              );
              descends = true;
            } catch (err) {
              if ((err as { code?: unknown } | null)?.code !== 1) {
                try {
                  await preserveStoreTip(workspacePath, dataRef);
                } catch {
                  // best-effort: the original ancestry error is the one that is reported
                }
                throw err;
              }
            }

            if (!descends) {
              // (CTO R7) The store is only behind the clone: nothing newer is saved there, so nothing is set aside,
              // nothing is reset, no page; the marker clears below. Counts only.
              if (await storeTipBehindClone(workspacePath, dataRef, installationId)) {
                log.info(
                  { action: "git-data-overlay-store-behind", deepen: deepenCommits },
                  "git-data overlay: the store tip is an ancestor of the fresh clone tip; keeping the clone",
                );
              } else {
                // Preserve the store tip on a local branch FIRST (the next push carries it into
                // the store as a head); any failure here (unresolvable tip, branch cannot be
                // created) rethrows into the level-50 catch before anything is skipped, and
                // the reset path is never reached.
                await preserveStoreTip(workspacePath, dataRef);
                storeTipSetAside = true;
                // Counts-only: no user id, workspace id, path or commit id in the line.
                // Key naming: this WARN carries `op:` (the same key the level-50 fallback below
                // uses for `git-data-overlay`), while the info breadcrumbs in this file
                // (`git-data-overlay-first-session-miss`, `cloned`) carry `action:`. The two keys are
                // pinned by tests (ensure-workspace-repo*.test.ts), so renaming one is a breaking change.
                log.warn(
                  { op: "git-data-overlay-not-descendant" },
                  "git-data overlay skipped: store tip is not a descendant of the fresh clone tip; preserved on a local rescue branch",
                );
              }
            } else {
              // N27: when the workspace already sits at the store tip there is
              // nothing to overlay, and `reset --hard` would be redundant/unsafe.
              // Only a valid full sha on BOTH sides counts as "equal"; any
              // failure of this optimisation falls back to the unconditional reset.
              let alreadyAtStoreTip = false;
              try {
                const head = (await localGitFn(["rev-parse", "HEAD"], workspacePath)).stdout.trim();
                const tip = (await localGitFn(["rev-parse", dataRef], workspacePath)).stdout.trim();
                alreadyAtStoreTip = FULL_SHA_RE.test(tip) && head === tip;
              } catch {
                // fall through to the reset
              }
              if (!alreadyAtStoreTip) {
                await localGitFn(["reset", "--hard", dataRef], workspacePath);
              }
            }
          }
          // Clean outcome (adopted, already at the tip, or no store ref) with every store rescue head local: the latest
          // saved work is here. A store tip set aside on a rescue branch keeps the card (review B3): paged here, and
          // cleared by the next clean session-end save. Rescue heads that did not land keep it too (already paged).
          if (storeTipSetAside) {
            reportGitDataStoreTipRescued({ phase: "session_start", userId, count: 1 });
          } else if (rescueHeadsLocal) {
            clearGitDataMarker("overlay-pending", workspaceId, worktreeId);
          }
        } catch (err) {
          // A first-session miss is clean (nothing saved yet). An authorization refusal KEEPS the marker (review D4):
          // authorizeGitDataAccess also refuses on an indeterminate membership check, so the user's saved history may
          // exist and this tree is stale; it is not paged (the refusal is already reported by git-data-authz).
          // By name, like classifyGitDataPinFault: a module loaded twice defeats `instanceof`.
          const authzRefusal = (err as { name?: unknown } | null)?.name === "GitDataAuthorizationError";
          if (worktreeId !== null && isFirstSessionStoreMiss(err)) {
            clearGitDataMarker("overlay-pending", workspaceId, worktreeId);
          } else if (worktreeId !== null && !authzRefusal && classifyGitDataPinFault(err, "git") === null) {
            // (#13891, CTO V4) The marker stays: this user's session runs on a stale workspace. Page now, so the
            // card's "We've been alerted" is true. A pin fault keeps the marker but sends nothing here
            // (`git_data_host_key_pin_fault` already pages). Paged at the retained marker, not at the pre-fetch
            // write, which every session makes.
            reportGitDataUnavailable({
              reason: classifyGitDataUnavailable(err, "git") ?? "other",
              phase: "session_start",
              userId,
            });
          }
          if (isFirstSessionStoreMiss(err)) {
            // Expected, self-healing (see isFirstSessionStoreMiss): info, no identifiers.
            log.info(
              { action: "git-data-overlay-first-session-miss" },
              "git-data overlay: store repository not provisioned yet (first session); keeping the GitHub clone",
            );
          } else {
            // MESSAGE PATH (#8629), path-free: the fetch error embeds its argv (the store URL names the workspace id,
            // === auth.users.id, and the refspec the user's namespace). The default message stays the runbook's phrase.
            reportSilentFallback(null, {
              feature: "ensure-workspace-repo",
              op: "git-data-overlay",
              extra: { userId, errName: gitErrorName(err), ...gitErrorFacts(err) },
            });
          }
          // fall through — the GitHub clone stands; overlay is best-effort.
        }
      }
      // No raw `userId` on this direct-logger breadcrumb — the advisory
      // userid-bypass-lint guard (#3698) scans source for `logger({ userId })`
      // sites. Runtime is already safe (pino formatters.log hashes top-level
      // userId), so this is source-hygiene. The two reportSilentFallback sites
      // are guard-allowlisted (they hash via hashExtraUserId) and keep userId.
      log.info({ action: "cloned" }, "ensure-workspace-repo: cloned connected repo");
      return "ok";
    } catch (err) {
      // Fail-soft: surface to Sentry, never crash the conversation. The token is
      // env-only inside gitWithInstallationAuth (never in argv/URL/stderr), so it
      // cannot ride `err`; the format-validated repoUrl is non-sensitive.
      // #5733 P2 (review) — sanitize the exception VALUE before capture: the
      // execFile rejection `.message` is `Command failed: git … <workspacePath>
      // <repoUrl>\n<stderr>`, carrying the absolute `/workspaces/<uuid>` path
      // (== solo userId) + repo URL, which the key-based `scrubSentryEvent` does
      // NOT scrub from `event.exception.values[].value`. Mirror the sibling
      // `reportRepoCloneFailed` sanitization so this op:clone breadcrumb does not
      // defeat the PR's own redaction in the same catch.
      const safeCloneErr =
        err instanceof Error
          ? new Error(sanitizeGitStderr(err.message))
          : new Error(sanitizeGitStderr(String(err)));
      reportSilentFallback(safeCloneErr, {
        feature: "ensure-workspace-repo",
        op: "clone",
        extra: { userId, hasInstallation: true },
        message: "ensure-workspace-repo clone failed; Concierge proceeds degraded (no clone)",
      });
      // #5733 D0 — also emit the DISTINCT, queryable + paging `repo_clone_failed`
      // event so the previously SWALLOWED clone failure is loud for EVERY caller
      // (cold/warm/reconcile). The reason is sanitized at the reporter's write
      // boundary (no token — askpass env; no absolute path / repo URL). The
      // workspace id is `basename(workspacePath)` (`<root>/<uuid>`), pre-hashed in
      // the reporter (== raw userId for a solo workspace). DEFENSIVE: a telemetry
      // failure must NEVER escape this catch and convert a graceful `"failed"`
      // clone outcome into an uncaught exception that crashes the dispatch.
      try {
        reportRepoCloneFailed({
          userId,
          activeWorkspaceId: basename(workspacePath),
          reason: err instanceof Error ? err.message : String(err),
        });
      } catch {
        // swallow — the op:clone mirror above already recorded the failure.
      }
      // The ONLY non-benign outcome: a genuine clone failure (token expired /
      // network / repo gone). This is the post-recovery-failure signal the cc
      // reconnect path threads to the honest "workspace reclaimed" message.
      return "failed";
    }
  });
}

/**
 * Clone the connected repo into a workspace dir that currently has NO `.git`
 * (may hold scaffold dirs like `.claude/`). Retry-safe: clone shallowly into a
 * temp subdir (same filesystem), materialize the tracked tree over the scaffold,
 * then move `.git` in LAST so `.git` presence is the all-or-nothing success
 * sentinel. The token is supplied via GIT_ASKPASS (env) inside
 * `gitWithInstallationAuth`, never embedded in the remote URL, and `--` guards
 * the URL arg against flag-smuggling.
 *
 * CONCURRENCY (#14085): `ensureWorkspaceRepoCloned` now serializes all callers
 * for a given `workspacePath` under ONE outer `withWorkspacePermissionLock`
 * (including `graftFn`, `seedWorktreeConfig`, and `fetchFromGitData` + overlay).
 * `realGraftRepoClone` MUST NOT re-acquire `withWorkspacePermissionLock`
 * (non-re-entrant FIFO). It retains per-attempt unique `.ensure-repo-tmp-<uuid>`
 * directories and the pre-rename `isValidGitWorkTree` sentinel re-check as
 * defense-in-depth for direct callers/tests.
 */
/** @internal — exported only for the direct concurrency unit test (graft-race). */
export async function realGraftRepoClone(
  workspacePath: string,
  repoUrl: string,
  installationId: number,
): Promise<void> {
  // `git clone` creates only the leaf (`.ensure-repo-tmp-<uuid>`), not missing
  // parents, so the workspace root must exist first — it can be gone after a
  // sandbox/host reclaim. Matches the operative mkdir of the signup path
  // (workspace.ts:111); not its symlink-rejection contract, which is irrelevant here.
  await mkdir(workspacePath, { recursive: true });
  const tmp = join(workspacePath, `.ensure-repo-tmp-${randomUUID()}`);
  try {
    await gitWithInstallationAuth(
      ["clone", "--depth", "1", "--", repoUrl, tmp],
      installationId,
      { timeout: 120_000 },
    );
    // Materialize the cloned working tree over the scaffold (everything except
    // .git), overwriting any scaffold path the repo also tracks.
    for (const entry of await readdir(tmp)) {
      if (entry === ".git") continue;
      await cp(join(tmp, entry), join(workspacePath, entry), {
        recursive: true,
        force: true,
      });
    }
    // Re-check the sentinel immediately before the move. A concurrent attempt
    // (another cold dispatch that also saw no `.git`) may have grafted first
    // while this one was cloning. A VALID `.git` (2026-06-19 — not mere
    // presence) is the all-or-nothing success sentinel, so if a valid one now
    // exists we lost the race — leave the winner's clone intact and skip, rather
    // than `rename`-ing onto a populated `.git` (which throws ENOTEMPTY and would
    // mirror a spurious failure to Sentry). A stale empty-corrupt `.git` does NOT
    // satisfy this, so the winner still grafts over it.
    if (isValidGitWorkTree(workspacePath)) return;
    // .git LAST — the success sentinel. A failure before this leaves the
    // workspace `.git`-less so the next cold dispatch retries cleanly.
    await rename(join(tmp, ".git"), join(workspacePath, ".git")); // same fs
  } finally {
    await rm(tmp, { recursive: true, force: true }).catch(() => {});
  }
}
