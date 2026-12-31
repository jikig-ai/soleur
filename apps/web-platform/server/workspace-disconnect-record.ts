import { queryErrorCode, withRpcDeadline } from "@/lib/supabase/rpc-deadline";
import { getServiceClient } from "@/lib/supabase/service";
import { mirrorWarnWithDebounce } from "./observability";
import { idHashPrefix } from "./workspace-tree-erasure-ledger";

/** `atMs: null` means that no disconnect was ever recorded. `ok: false` means unknown: the caller must delete nothing. */
export type RepoDisconnectedRead = { ok: true; atMs: number | null } | { ok: false };

const ATTEMPT_DEADLINE_MS = 2_000;
const RETRY_AFTER_MS = 250;

/**
 * #14806 — reads `workspaces.repo_disconnected_at` (migration 215). Only this module reads it to act on it; the self-serve
 * data export also includes it, with the whole row. Service role, because members cannot select it (register PA-17).
 * `workspaceId` MUST be an id whose membership was verified when its session started, never a value from a request. Tries twice,
 * because a session that starts without the time works in a copy that may be a leftover. Never throws.
 */
export async function readRepoDisconnectedAt(workspaceId: string): Promise<RepoDisconnectedRead> {
  let last = await attempt(workspaceId);
  if (!last.ok) {
    await new Promise((r) => setTimeout(r, RETRY_AFTER_MS));
    last = await attempt(workspaceId);
  }
  if (last.ok) return last;
  // Message path, with the code only: a database or network error's own text can hold the id.
  mirrorWarnWithDebounce(
    null,
    {
      feature: "stale-copy-after-disconnect",
      op: "disconnect-record-read",
      message: "the workspace's disconnect time could not be read; its working copy is kept",
      extra: { workspaceIdHash: idHashPrefix(workspaceId), code: last.code },
    },
    workspaceId,
    "stale-copy:disconnect-record-read",
  );
  return { ok: false };
}

/**
 * The same time for the deploy's check of older copies (`carry-check`, worktree-flush.ts), which may not report a single workspace
 * anywhere (CLO A9). Throws when it cannot be read; the check then does not treat the copy as a leftover.
 */
export async function readRepoDisconnectedAtForCarry(workspaceId: string): Promise<number | null> {
  const read = await attempt(workspaceId);
  if (!read.ok) throw new Error(`repo_disconnected_at: ${read.code}`);
  return read.atMs;
}

async function attempt(workspaceId: string): Promise<{ ok: true; atMs: number | null } | { ok: false; code: string }> {
  try {
    const { data, error } = await withRpcDeadline(
      getServiceClient().from("workspaces").select("repo_disconnected_at").eq("id", workspaceId).maybeSingle(),
      ATTEMPT_DEADLINE_MS,
    );
    if (error) return { ok: false, code: queryErrorCode(error) };
    const at = (data as { repo_disconnected_at: string | null } | null)?.repo_disconnected_at ?? null;
    const atMs = at === null ? null : Date.parse(at);
    return atMs === null || Number.isFinite(atMs) ? { ok: true, atMs } : { ok: false, code: "unparseable" };
  } catch (err) {
    return { ok: false, code: err instanceof Error ? err.name : "unknown" };
  }
}
