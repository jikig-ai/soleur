import { lstatSync } from "node:fs";
import { endApprovedPushRuns } from "./approved-push-runs";
import type { SupabaseLike } from "./current-workspace-id";
import { createChildLogger } from "./logger";
import { mirrorWarnWithDebounce, reportSilentFallback } from "./observability";
import { newAgentSessionsRefused } from "./quiet-window";
import { REPO_CLONING_MSG, RepoNotReadyError } from "./repo-readiness";
import { deleteWorkspace } from "./workspace";
import { classifyCopyAge, type CopyAge, probeCopyAge } from "./workspace-copy-age";
import { readRepoDisconnectedAt, type RepoDisconnectedRead } from "./workspace-disconnect-record";
import { WorkspaceNotReadyError } from "./workspace-not-ready";
import { withWorkspacePermissionLock } from "./workspace-permission-lock";
import { WORKSPACE_TREE_ERASURE_OP, WorkspaceReapError } from "./workspace-reap-error";
import { isWorkspaceBeingProvisioned, isWorkspaceBeingReaped } from "./workspace-reap-guard";
import { resolveActiveWorkspace, workspacePathForWorkspaceId } from "./workspace-resolver";
import { idHashPrefix } from "./workspace-tree-erasure-ledger";
import {
  ccTreeSessionKey,
  enterWorkspaceTree,
  waitForWorkspaceTreeSessions,
  workspaceTreeSessions,
  type WorkspaceTreeSession,
} from "./workspace-tree-sessions";

const log = createChildLogger("stale-workspace-copy");
const FEATURE = "stale-copy-after-disconnect";

/** How long the sessions that work in the leftover get to stop. After that nothing is deleted. */
export const STALE_COPY_STOP_WAIT_MS = 5_000;

/**
 * What this process knows about a workspace's copy beyond its folder time (cto-ruling-pr-1b-1-review.md D1, D6). On
 * globalThis, because the server bundle and the Next.js bundle load separate copies of this module. Never cleared: a new
 * folder is newer than the mark, and a new disconnect has a new time.
 */
interface CopyMemory {
  /** The last time a session opened the copy while the disconnect time could not be read. */
  openedUnverifiedAt?: number;
  /** The disconnect time that the copy at the path was found newer than, or replaced for. */
  checkedAgainst?: number;
}
const MEMORY = Symbol.for("soleur.staleCopyMemory");
const g = globalThis as typeof globalThis & { [MEMORY]?: Map<string, CopyMemory> };
const memory = (g[MEMORY] ??= new Map<string, CopyMemory>());
function remember(workspaceId: string, facts: CopyMemory): void {
  const id = workspaceId.toLowerCase();
  memory.set(id, { ...memory.get(id), ...facts });
}

export function __resetStaleCopyMemoryForTests(): void {
  memory.clear();
}

export interface StaleCopyStep {
  /** Its membership was verified: for the session that starts, or on a warm turn when that session started. */
  workspaceId: string;
  workspacePath: string;
  /** Which dispatcher runs the step, for the reports. */
  feature: "agent-runner" | "cc-dispatcher";
  /** The session that starts. Absent on a turn of a session that is already registered, and before a download. */
  enter?: WorkspaceTreeSession;
  /** Tells which registered sessions belong to the conversation this runs for: they are stopped with `own: true`. */
  isOwn?: (key: string) => boolean;
  /** Set on a turn of a session that is already running. */
  warm?: {
    /** Read only when there is a leftover, before anything stops. `true` leaves everything as it is. */
    refuse: () => Promise<boolean>;
  };
}

/**
 * `kept`: the copy stays. `replaced`: the leftover is gone, and every session that worked in it was stopped. A warm turn also
 * gets it when the copy was kept after all once its own session had been stopped: either way it cannot go on in that session.
 * `refused`: there is a leftover, and `refuse` said no. `leave` ends the registration of `enter`.
 */
export interface StaleCopyResult {
  outcome: "kept" | "replaced" | "refused";
  /** When the repository was last disconnected or changed. `null`: never, or not known. */
  disconnectedAtMs: number | null;
  leave: () => void;
}

/**
 * #14806 — before a session uses its workspace's working copy: when the copy is older than the workspace's last repository
 * disconnect or change, stop the sessions that work in it and delete it. In doubt nothing is deleted (CLO S1 to S3,
 * cto-ruling-pr-1b-1.md Q1 to Q9). Runs before the folder is ensured and before the write lease, whether or not a repository
 * is connected.
 *
 * When there is a leftover, it throws `RepoNotReadyError` while a repository setup runs on this host, and
 * `WorkspaceNotReadyError` (`old-copy`) when a session does not stop in time or the deletion fails: the old copy is then
 * never opened. Both are expected states with their own message; each `old-copy` is reported here.
 */
export async function replaceStaleWorkspaceCopy(step: StaleCopyStep): Promise<StaleCopyResult> {
  const { workspaceId, workspacePath } = step;
  const read = await readRepoDisconnectedAt(workspaceId);
  // Set before the lock is taken, so that a session that waits there to delete sees it.
  if (!read.ok) remember(workspaceId, { openedUnverifiedAt: Date.now() });
  const disconnectedAtMs = read.ok ? read.atMs : null;
  const age = () => copyAge(step, read);

  let found = age();
  if (found === "stale" && step.warm) {
    assertNoSetup(workspaceId);
    if (await step.warm.refuse()) return { outcome: "refused", disconnectedAtMs, leave: () => {} };
    found = age();
  }
  let stopped = 0;
  if (found === "stale") {
    // Same tick as the check above: whatever is registered now works in the leftover.
    assertNoSetup(workspaceId);
    const sessions = workspaceTreeSessions(workspaceId);
    stopped = sessions.length;
    for (const s of sessions) s.stop(step.isOwn?.(s.key) ?? false);
    endApprovedPushRuns({ workspaceId }, { endedBy: "repo_disconnected" });
    if (!(await waitForWorkspaceTreeSessions(workspaceId, STALE_COPY_STOP_WAIT_MS))) {
      warn(step, "session-did-not-stop", "a session still works in the leftover copy; nothing was deleted", { sessionsStopped: stopped });
      throw new WorkspaceNotReadyError({ kind: "old-copy" });
    }
  }
  return withWorkspacePermissionLock(workspacePath, async () => {
    // Checked again under the lock: another session may have replaced the copy already, and its clone must stay.
    let now = age();
    if (found === "stale" && now === "stale") {
      assertNoSetup(workspaceId);
      if (workspaceTreeSessions(workspaceId).length > 0) {
        warn(step, "session-entered-leftover", "a session opened the leftover copy meanwhile; nothing was deleted", { sessionsStopped: stopped });
        throw new WorkspaceNotReadyError({ kind: "old-copy" });
      }
      await deleteLeftover(step, age, stopped, disconnectedAtMs);
      now = age();
    }
    if (now === "unsure" || now === "unreadable") warnKept(step, now, disconnectedAtMs, stopped);
    if (now === "current" && disconnectedAtMs !== null) remember(workspaceId, { checkedAgainst: disconnectedAtMs });
    return {
      outcome: found === "stale" && (now === "current" || step.warm) ? "replaced" : "kept",
      disconnectedAtMs,
      leave: step.enter ? enterWorkspaceTree(workspaceId, step.enter) : () => {},
    };
  });
}

/** A turn of a Concierge conversation whose Query is still open. */
export interface CcWarmTurn {
  conversationId: string;
  /** The workspace its session was started for (its membership was verified then). Not known: the active one is checked. */
  sessionWorkspaceId?: string;
  /** The workspace the conversation belongs to. Usually the session's, but see #14952. */
  conversationWorkspaceId: string;
}

/**
 * The step for a warm Concierge turn. It checks the workspace that the session works in, which is not the active one when the
 * user has switched meanwhile (cto-ruling-pr-1b-1-review.md D12). After `replaced` the turn starts cold, and a cold start uses
 * the active workspace: when that is not the conversation's, this throws `WorkspaceNotReadyError` (`changed-elsewhere`) instead.
 */
export async function replaceStaleCopyOnWarmTurn(
  userId: string,
  activeWorkspaceId: string,
  turn: CcWarmTurn,
): Promise<StaleCopyResult["outcome"]> {
  const workspaceId = turn.sessionWorkspaceId ?? activeWorkspaceId;
  const { outcome } = await replaceStaleWorkspaceCopy({
    workspaceId,
    workspacePath: workspacePathForWorkspaceId(workspaceId),
    feature: "cc-dispatcher",
    isOwn: (key) => key === ccTreeSessionKey(userId, turn.conversationId),
    warm: {
      // A deleted copy makes this turn a new session, so a pause on new sessions applies to it.
      refuse: () => newAgentSessionsRefused({ userId }),
    },
  });
  if (outcome === "replaced" && turn.conversationWorkspaceId.toLowerCase() !== activeWorkspaceId.toLowerCase()) {
    throw new WorkspaceNotReadyError({ kind: "changed-elsewhere", workspaceId: turn.conversationWorkspaceId });
  }
  return outcome;
}

/**
 * The step for a message with attachments, directly before they are downloaded into the working copy: the session's own step
 * comes later and would delete them with the leftover (cto-ruling-pr-1b-1-review.md D2). Registers nothing. Throws like
 * `replaceStaleWorkspaceCopy`, and `db-error` when the workspace cannot be resolved: a later lookup in the same message can
 * succeed, and the files would then go into the leftover.
 */
export async function replaceStaleCopyBeforeAttachments(args: {
  userId: string;
  tenant: SupabaseLike;
  feature: StaleCopyStep["feature"];
  isOwn?: StaleCopyStep["isOwn"];
  warm?: CcWarmTurn;
}): Promise<StaleCopyResult["outcome"]> {
  const { userId, tenant, feature, isOwn, warm } = args;
  const active = await resolveActiveWorkspace(userId, tenant);
  if (!active.ok) throw new WorkspaceNotReadyError({ kind: "db-error" });
  const { workspaceId } = active;
  if (warm) return replaceStaleCopyOnWarmTurn(userId, workspaceId, warm);
  const workspacePath = workspacePathForWorkspaceId(workspaceId);
  return (await replaceStaleWorkspaceCopy({ workspaceId, workspacePath, feature, isOwn })).outcome;
}

/** The folder's age, corrected by what this process remembers. Synchronous: callers act on it in the same tick. */
function copyAge({ workspaceId, workspacePath }: StaleCopyStep, read: RepoDisconnectedRead): CopyAge {
  if (!read.ok) return "current";
  const known = memory.get(workspaceId.toLowerCase());
  if (read.atMs !== null && read.atMs === known?.checkedAgainst) return "current";
  const age = probeCopyAge(workspacePath, read.atMs);
  // Work may have been done in it since a session opened it unverified: it counts as made at that moment.
  const opened = known?.openedUnverifiedAt;
  return age === "stale" && opened !== undefined && classifyCopyAge(opened, read.atMs) !== "stale" ? "unsure" : age;
}

function warnKept(
  step: StaleCopyStep,
  age: "unsure" | "unreadable",
  disconnectedAtMs: number | null,
  sessionsStopped: number,
): void {
  if (age === "unreadable") {
    warn(step, "copy-unreadable", "a working copy has no usable creation time or is no folder; it is kept", {
      reason: unreadableReason(step.workspacePath),
    });
  } else if (probeCopyAge(step.workspacePath, disconnectedAtMs) === "stale") {
    warn(step, "copy-opened-unverified", "a leftover copy was opened while the disconnect time could not be read; it is kept", {
      sessionsStopped,
    });
  } else {
    warn(step, "copy-unsure", "a working copy was made within minutes of the disconnect; it is kept");
  }
}

/** Which of the three: the first means that the rule does nothing on that host. */
function unreadableReason(path: string): string {
  try {
    return lstatSync(path).isDirectory() ? "no-creation-time" : "not-a-folder";
  } catch (err) {
    return (err as NodeJS.ErrnoException).code ?? "unknown";
  }
}

/** A setup writes a new copy at this path, and it registers before it changes the recorded time. */
function assertNoSetup(workspaceId: string): void {
  if (isWorkspaceBeingProvisioned(workspaceId)) throw new RepoNotReadyError("cloning", REPO_CLONING_MSG);
}

async function deleteLeftover(
  step: StaleCopyStep,
  age: () => CopyAge,
  sessionsStopped: number,
  disconnectedAtMs: number | null,
): Promise<void> {
  const { workspaceId, workspacePath } = step;
  const facts = { surface: step.feature, workspaceIdHash: idHashPrefix(workspaceId) };
  const olderByMs = disconnectedAtMs === null ? null : Math.round(disconnectedAtMs - birthMs(workspacePath));
  const startedAt = Date.now();
  let failure: unknown;
  try {
    await deleteWorkspace(workspaceId);
    if (age() !== "stale") {
      // The only trace of a deletion that leaves the host: below WARN the log shipper drops it. No `err`, so no Sentry event.
      log.warn(
        { feature: FEATURE, op: "leftover-deleted", ...facts, olderByMs, sessionsStopped, durationMs: Date.now() - startedAt },
        "a leftover working copy was deleted",
      );
      return;
    }
    failure = new Error("the leftover copy is still at its path");
  } catch (err) {
    failure = err;
  }
  // `null`: with an Error, the logger's own Sentry capture comes first and the one with these tags is dropped (#8629), so the
  // alert on this op would never match. Only a WorkspaceReapError's summary is free of paths and ids.
  reportSilentFallback(null, {
    feature: FEATURE,
    op: WORKSPACE_TREE_ERASURE_OP,
    tags: { kind: "leftover-not-deleted" },
    message: "a leftover working copy could not be deleted",
    extra: {
      ...facts,
      sessionsStopped,
      errName: failure instanceof Error ? failure.name : "unknown",
      failures: failure instanceof WorkspaceReapError ? failure.failures : [],
    },
  });
  // A copy that was only moved aside is gone from the path, so the session can start clean. Anything else stops it.
  if (isAbsent(workspacePath) && !isWorkspaceBeingReaped(workspaceId)) return;
  throw new WorkspaceNotReadyError({ kind: "old-copy" });
}

function birthMs(path: string): number {
  try {
    return lstatSync(path).birthtimeMs;
  } catch {
    return Number.NaN; // Only the reported age is lost; the decision was made by probeCopyAge.
  }
}

function isAbsent(path: string): boolean {
  try {
    lstatSync(path);
    return false;
  } catch (err) {
    return (err as NodeJS.ErrnoException).code === "ENOENT";
  }
}

function warn(step: StaleCopyStep, op: string, message: string, facts: Record<string, string | number> = {}): void {
  mirrorWarnWithDebounce(
    null,
    { feature: FEATURE, op, message, extra: { surface: step.feature, workspaceIdHash: idHashPrefix(step.workspaceId), ...facts } },
    step.workspaceId,
    `stale-copy:${op}`,
  );
}
