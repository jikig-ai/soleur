import { deepenFromOrigin } from "./ensure-workspace-repo";
import { classifyGitDataUnavailable, reportGitDataUnavailable } from "./git-data-availability";
import { fetchStoreHeads } from "./git-data-client";
import { clearGitDataMarker, touchLastSession, writeGitDataMarker } from "./git-data-markers";
import { classifyGitDataPinFault } from "./git-data-pin-fault";
import { FULL_SHA_RE, isFirstSessionStoreMiss } from "./git-data-rescue";
import { gitErrorFacts, gitErrorName } from "./git-error-facts";
import { probeGitWorktreeShape } from "./git-worktree-validity";
import { hasLocalStoreTipBranch } from "./kb-sync-held";
import { createChildLogger } from "./logger";
import { runWorkspaceLocalGit } from "./workspace-local-git";
import { withWorkspacePermissionLock } from "./workspace-permission-lock";
import { isWorkspaceBeingReaped } from "./workspace-reap-guard";
import { isGitDataStoreEnabled } from "./workspace-resolver";
import { resolveWorktreeId } from "./worktree-write-lease";

const log = createChildLogger("store-catch-up");

/** Longer than for the other local commands: a merge that is killed halfway leaves a half-written working copy. */
const MERGE_TIMEOUT_MS = 120_000;

export interface ExistingCopy {
  userId: string;
  workspaceId: string;
  workspacePath: string;
  /** Asked only when the histories cannot be compared without fetching more of them from GitHub. */
  installationId: () => Promise<number | null>;
}

/** `current`: the copy holds everything the store has for its branch, or the store has nothing for it. */
type Outcome = "current" | "forwarded" | "copy_behind" | "copy_diverged";

/**
 * #14806: a session starts in a working copy that already exists. Records the session for the 30-day review, and while the store is
 * on, fast-forwards the copy to the user's saved work: two hosts serve users, so this copy can be older than work saved from the
 * other one. A fast-forward that would touch an edited, staged, untracked or git-ignored file is refused, and nothing changes.
 * When the copy is not brought up to date, the user sees the stale-work card and we are alerted (cto-ruling-pr-1b-1.md Q11).
 *
 * Runs before the clone step, which handles a workspace without a valid copy. Takes the workspace lock. Never throws.
 */
export async function openExistingCopy(copy: ExistingCopy): Promise<void> {
  const { userId, workspaceId, workspacePath } = copy;
  if (probeGitWorktreeShape(workspacePath).kind !== "dir-valid") return;
  touchLastSession(workspaceId, workspacePath);
  if (!isGitDataStoreEnabled()) return;
  await withWorkspacePermissionLock(workspacePath, async () => {
    if (isWorkspaceBeingReaped(workspaceId)) return;
    let worktreeId: string | null = null;
    try {
      worktreeId = resolveWorktreeId(userId);
      await fetchStoreHeads({ userId, workspaceId, worktreeId, workspacePath });
      const outcome = await catchUp(copy);
      if (outcome === "copy_behind" || outcome === "copy_diverged") {
        writeGitDataMarker("overlay-pending", workspaceId, worktreeId);
        reportGitDataUnavailable({ reason: outcome, phase: "session_start", userId });
      } else if (!hasLocalStoreTipBranch(workspacePath)) {
        // An earlier session could not load the saved work. With a rescue branch the card stays until the next clean save.
        clearGitDataMarker("overlay-pending", workspaceId, worktreeId);
      }
    } catch (err) {
      if (isFirstSessionStoreMiss(err)) return;
      if (worktreeId !== null) writeGitDataMarker("overlay-pending", workspaceId, worktreeId);
      // The message of a git error names the workspace.
      log.warn(
        { op: "git-data-catch-up", errName: gitErrorName(err), ...gitErrorFacts(err) },
        "the user's saved work could not be loaded into an existing working copy",
      );
      // Both of these have been reported already. By name: a module that is loaded twice defeats `instanceof`.
      if ((err as { name?: unknown } | null)?.name === "GitDataAuthorizationError") return;
      if (classifyGitDataPinFault(err, "git") !== null) return;
      reportGitDataUnavailable({ reason: classifyGitDataUnavailable(err, "git") ?? "other", phase: "session_start", userId });
    }
  });
}

async function catchUp({ workspacePath, installationId }: ExistingCopy): Promise<Outcome> {
  const git = async (args: string[], timeout = 30_000) =>
    (await runWorkspaceLocalGit(args, { cwd: workspacePath, timeout })).toString().trim();
  /** Null when git answers "no" (exit 1). Every other failure is thrown: it is not an answer. */
  const ask = async (args: string[]) => {
    try {
      return await git(args);
    } catch (err) {
      if ((err as { code?: unknown } | null)?.code === 1) return null;
      throw err;
    }
  };
  const branch = await ask(["symbolic-ref", "--short", "-q", "HEAD"]);
  if (branch === null) return "current"; // Detached: no branch to bring up to date.
  const head = await ask(["rev-parse", "--verify", "-q", "HEAD"]);
  const tip = await ask(["rev-parse", "--verify", "-q", `refs/remotes/git-data/${branch}`]);
  // A copy without a commit is left alone: git would replace git-ignored files there, whatever the flags.
  if (head === null || tip === null || head === tip) return "current";
  if (!FULL_SHA_RE.test(tip)) throw new Error("store catch-up: the store tip is no commit id");

  const compare = async (): Promise<"ahead" | "behind" | "neither"> => {
    if ((await ask(["merge-base", "--is-ancestor", tip, head])) !== null) return "ahead";
    return (await ask(["merge-base", "--is-ancestor", head, tip])) !== null ? "behind" : "neither";
  };
  let position = await compare();
  if (position === "neither") {
    // The clones are shallow, so the commit that joins the two histories can be missing here.
    const id = await installationId();
    if (id !== null) {
      try {
        await deepenFromOrigin(workspacePath, id);
        position = await compare();
      } catch (err) {
        log.warn(
          { op: "git-data-catch-up-deepen", errName: gitErrorName(err), ...gitErrorFacts(err) },
          "could not fetch more history to compare a working copy with the user's saved work",
        );
      }
    }
  }
  if (position === "ahead") return "current";
  if (position === "neither") return "copy_diverged";
  try {
    // Both `no` flags are needed: without them git replaces git-ignored files, and with `merge.autostash` in the repository's own
    // config it writes conflict markers into edited files. Both times it exits 0.
    await git(["merge", "--ff-only", "--no-overwrite-ignore", "--no-autostash", tip], MERGE_TIMEOUT_MS);
    return "forwarded";
  } catch (err) {
    log.warn(
      { op: "git-data-catch-up-refused", errName: gitErrorName(err), ...gitErrorFacts(err) },
      "a working copy could not be fast-forwarded to the user's saved work",
    );
    return "copy_behind";
  }
}
