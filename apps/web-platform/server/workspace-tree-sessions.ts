/**
 * #14806 (CTO ruling Q4) — the agent sessions that work in a workspace's working copy on this host, both lineages. A session
 * enters only after its own stale-copy step has passed (server/stale-workspace-copy.ts), so whatever is registered when that
 * step finds a leftover is a session that works IN the leftover. Sessions starting at the same moment are not registered yet
 * and therefore never stop each other.
 *
 * One object on globalThis, because the server bundle and the Next.js bundle load separate copies of this module.
 */
export interface WorkspaceTreeSession {
  /** Identifies the session within its workspace. */
  key: string;
  /** Asks the session to end. `own`: the caller is the same conversation's next turn. Must not throw. */
  stop: (own: boolean) => void;
}

const KEY = Symbol.for("soleur.workspaceTreeSessions");
type Entry = WorkspaceTreeSession & { left: Promise<void> };
const g = globalThis as typeof globalThis & { [KEY]?: Map<string, Set<Entry>> };
const byWorkspace = (g[KEY] ??= new Map<string, Set<Entry>>());
const norm = (workspaceId: string): string => workspaceId.toLowerCase();

/** Registers a session; call the result when it no longer touches the copy (idempotent). */
export function enterWorkspaceTree(workspaceId: string, session: WorkspaceTreeSession): () => void {
  const id = norm(workspaceId);
  let resolve: () => void = () => {};
  const entry: Entry = { ...session, left: new Promise<void>((r) => (resolve = r)) };
  const set = byWorkspace.get(id) ?? new Set<Entry>();
  byWorkspace.set(id, set.add(entry));
  return () => {
    set.delete(entry);
    if (set.size === 0 && byWorkspace.get(id) === set) byWorkspace.delete(id);
    resolve();
  };
}

/** The key of a Concierge session, shared by its cold start (which registers it) and its warm turns (which find it). */
export function ccTreeSessionKey(userId: string, conversationId: string): string {
  return `cc:${userId}:${conversationId}`;
}

export function workspaceTreeSessions(workspaceId: string): readonly WorkspaceTreeSession[] {
  return [...(byWorkspace.get(norm(workspaceId)) ?? [])];
}

/** Starts the key of a leader's session (`server/agent-runner.ts`). */
export const LEADER_TREE_KEY_PREFIX = "leader:";

/** The leader sessions among them: the ones that a disconnect stops and waits for. Concierge sessions: #14951. */
export function leaderTreeSessions(workspaceId: string): readonly WorkspaceTreeSession[] {
  return workspaceTreeSessions(workspaceId).filter((s) => s.key.startsWith(LEADER_TREE_KEY_PREFIX));
}

/** Waits until every session registered now has left. `false` when one is still there at `maxMs`. */
export async function waitForWorkspaceTreeSessions(workspaceId: string, maxMs: number): Promise<boolean> {
  const entries = [...(byWorkspace.get(norm(workspaceId)) ?? [])];
  if (entries.length === 0) return true;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const late = new Promise<false>((r) => (timer = setTimeout(() => r(false), maxMs)));
  try {
    return await Promise.race([Promise.all(entries.map((e) => e.left)).then(() => true as const), late]);
  } finally {
    clearTimeout(timer);
  }
}

export function __resetWorkspaceTreeSessionsForTests(): void {
  byWorkspace.clear();
}
