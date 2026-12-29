import { createServiceClient } from "@/lib/supabase/service";
import { mirrorWarnWithDebounce } from "./observability";
import { idHashPrefix } from "./workspace-tree-erasure-ledger";

/** `atMs: null` means that no disconnect was ever recorded. `ok: false` means unknown: the caller must delete nothing. */
export type RepoDisconnectedRead = { ok: true; atMs: number | null } | { ok: false };

/**
 * #14806 — reads `workspaces.repo_disconnected_at` (migration 215), the only reader of that column. Service role, because
 * members cannot select it (register PA-17). `workspaceId` MUST be the membership-verified id of the session being started,
 * never a value from a request. Never throws.
 */
export async function readRepoDisconnectedAt(workspaceId: string): Promise<RepoDisconnectedRead> {
  let code: string | undefined;
  try {
    const { data, error } = await createServiceClient()
      .from("workspaces")
      .select("repo_disconnected_at")
      .eq("id", workspaceId)
      .maybeSingle();
    if (!error) {
      const at = (data as { repo_disconnected_at: string | null } | null)?.repo_disconnected_at ?? null;
      const atMs = at === null ? null : Date.parse(at);
      if (atMs === null || Number.isFinite(atMs)) return { ok: true, atMs };
      code = "unparseable";
    } else {
      code = error.code;
    }
  } catch (err) {
    code = err instanceof Error ? err.name : "unknown";
  }
  // Message path, with the code only: a database or network error's own text can hold the id.
  mirrorWarnWithDebounce(
    null,
    {
      feature: "stale-copy-after-disconnect",
      op: "disconnect-record-read",
      message: "the workspace's disconnect time could not be read; its working copy is kept",
      extra: { workspaceIdHash: idHashPrefix(workspaceId), code },
    },
    workspaceId,
    "stale-copy:disconnect-record-read",
  );
  return { ok: false };
}
