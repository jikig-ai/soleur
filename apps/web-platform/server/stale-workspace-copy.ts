import { lstatSync } from "node:fs";
import { endApprovedPushRuns } from "./approved-push-runs";
import { mirrorWarnWithDebounce, reportSilentFallback } from "./observability";
import { REPO_CLONING_MSG, RepoNotReadyError } from "./repo-readiness";
import { deleteWorkspace } from "./workspace";
import { probeCopyAge } from "./workspace-copy-age";
import { readRepoDisconnectedAt } from "./workspace-disconnect-record";
import { WorkspaceNotReadyError } from "./workspace-not-ready";
import { withWorkspacePermissionLock } from "./workspace-permission-lock";
import { WORKSPACE_TREE_ERASURE_OP, WorkspaceReapError } from "./workspace-reap-error";
import { isWorkspaceBeingProvisioned, isWorkspaceBeingReaped } from "./workspace-reap-guard";
import { idHashPrefix } from "./workspace-tree-erasure-ledger";
import {
  enterWorkspaceTree,
  waitForWorkspaceTreeSessions,
  workspaceTreeSessions,
  type WorkspaceTreeSession,
} from "./workspace-tree-sessions";

const FEATURE = "stale-copy-after-disconnect";

/** How long the sessions that work in the leftover get to stop. After that nothing is deleted. */
export const STALE_COPY_STOP_WAIT_MS = 5_000;

export interface StaleCopyStep {
  /** Membership-verified. */
  workspaceId: string;
  workspacePath: string;
  /** Which dispatcher runs the step, for the reports. */
  feature: "agent-runner" | "cc-dispatcher";
  /** The session that starts. Absent on a turn of a session that is already registered. */
  enter?: WorkspaceTreeSession;
  /** The registered key of the conversation whose turn this is: its session is stopped with `own: true`. */
  ownKey?: string;
  /** Read only when there is a leftover, before anything stops. `true` leaves everything as it is. */
  refuse?: () => Promise<boolean>;
}

/**
 * `kept`: the copy stays. `replaced`: the leftover is gone, and every session that worked in it was stopped. `refused`:
 * there is a leftover, and `refuse` said no. `leave` ends the registration of `enter`.
 */
export interface StaleCopyResult {
  outcome: "kept" | "replaced" | "refused";
  leave: () => void;
}

/**
 * #14806 — before a session uses its workspace's working copy: when the copy is older than the workspace's last repository
 * disconnect or change, stop the sessions that work in it and delete it. In doubt nothing is deleted (CLO S1 to S3,
 * cto-ruling-pr-1b-1.md Q1 to Q9). Runs before the folder is ensured and before the write lease, whether or not a repository
 * is connected.
 *
 * Throws `RepoNotReadyError` while a repository setup runs on this host, and `WorkspaceNotReadyError` (`old-copy`) when a
 * session does not stop in time or the deletion fails: the old copy is then never opened. Both are expected states with
 * their own message, already reported here where needed.
 */
export async function replaceStaleWorkspaceCopy(step: StaleCopyStep): Promise<StaleCopyResult> {
  const { workspaceId, workspacePath } = step;
  const read = await readRepoDisconnectedAt(workspaceId);
  const age = () => (read.ok ? probeCopyAge(workspacePath, read.atMs) : "current");

  let found = age();
  if (found === "stale" && step.refuse) {
    assertNoSetup(workspaceId);
    if (await step.refuse()) return { outcome: "refused", leave: () => {} };
    found = age();
  }
  if (found === "unsure" || found === "unreadable") {
    warn(step, `copy-${found}`, "a working copy could not be told apart from one that predates the disconnect; it is kept");
  }
  if (found === "stale") {
    // Same tick as the check above: whatever is registered now works in the leftover.
    assertNoSetup(workspaceId);
    for (const s of workspaceTreeSessions(workspaceId)) s.stop(s.key === step.ownKey);
    endApprovedPushRuns({ workspaceId }, { endedBy: "repo_disconnected" });
    if (!(await waitForWorkspaceTreeSessions(workspaceId, STALE_COPY_STOP_WAIT_MS))) {
      warn(step, "session-did-not-stop", "a session still works in the leftover copy; nothing was deleted");
      throw new WorkspaceNotReadyError({ kind: "old-copy" });
    }
  }
  const leave = await withWorkspacePermissionLock(workspacePath, async () => {
    // Checked again under the lock: another session may have replaced the copy already, and its clone must stay.
    if (found === "stale" && age() === "stale") {
      assertNoSetup(workspaceId);
      if (workspaceTreeSessions(workspaceId).length > 0) throw new WorkspaceNotReadyError({ kind: "old-copy" });
      await deleteLeftover(step, age);
    }
    return step.enter ? enterWorkspaceTree(workspaceId, step.enter) : () => {};
  });
  return { outcome: found === "stale" ? "replaced" : "kept", leave };
}

/** A setup writes a new copy at this path, and it registers before it changes the recorded time. */
function assertNoSetup(workspaceId: string): void {
  if (isWorkspaceBeingProvisioned(workspaceId)) throw new RepoNotReadyError("cloning", REPO_CLONING_MSG);
}

async function deleteLeftover(step: StaleCopyStep, age: () => string): Promise<void> {
  const { workspaceId, workspacePath } = step;
  let failure: unknown;
  try {
    await deleteWorkspace(workspaceId);
    if (age() !== "stale") return;
    failure = new Error("the leftover copy is still at its path");
  } catch (err) {
    failure = err;
  }
  // WorkspaceReapError and the message above hold no path or id; anything else is reduced to its name.
  reportSilentFallback(
    failure instanceof WorkspaceReapError
      ? failure
      : new Error(failure instanceof Error && failure.name !== "Error" ? failure.name : "leftover copy not deleted"),
    {
      feature: FEATURE,
      op: WORKSPACE_TREE_ERASURE_OP,
      extra: {
        surface: step.feature,
        workspaceIdHash: idHashPrefix(workspaceId),
        ...(failure instanceof WorkspaceReapError ? { failures: failure.failures } : {}),
      },
    },
  );
  // A copy that was only moved aside is gone from the path, so the session can start clean. Anything else stops it.
  if (isAbsent(workspacePath) && !isWorkspaceBeingReaped(workspaceId)) return;
  throw new WorkspaceNotReadyError({ kind: "old-copy" });
}

function isAbsent(path: string): boolean {
  try {
    lstatSync(path);
    return false;
  } catch (err) {
    return (err as NodeJS.ErrnoException).code === "ENOENT";
  }
}

function warn(step: StaleCopyStep, op: string, message: string): void {
  mirrorWarnWithDebounce(
    null,
    { feature: FEATURE, op, message, extra: { surface: step.feature, workspaceIdHash: idHashPrefix(step.workspaceId) } },
    step.workspaceId,
    `stale-copy:${op}`,
  );
}
