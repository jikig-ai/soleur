import { queryErrorCode, withRpcDeadline } from "@/lib/supabase/rpc-deadline";
import type { SupabaseLike } from "./current-workspace-id";
import { mirrorWarnWithDebounce } from "./observability";

/** `SupabaseLike` leaves the query untyped. */
type ConversationRead = {
  select: (columns: string) => {
    eq: (column: string, value: string) => {
      maybeSingle: () => PromiseLike<{ data: { created_at: string } | null; error: { code?: string; message?: string } | null }>;
    };
  };
};

/** The session is registered in the copy by now, so a read that hangs would hold up the next deletion too. */
const READ_DEADLINE_MS = 2_000;

/** Fixed text: no id, time or name. "May" also covers a copy that was kept in doubt. */
export const WORKSPACE_FILES_NOTICE =
  "## Workspace files notice\n" +
  "The repository of this workspace was disconnected or changed after this conversation began. The files here may be a " +
  "fresh copy, so files, edits and branches from earlier turns may no longer exist. Check that something exists before you " +
  "refer to it or build on it. Do not say that an earlier change is in place unless you have checked. Do not recreate " +
  "earlier files or changes without asking the user first.";

/**
 * #14806 (cto-ruling-pr-1b-1-review.md D4) — the system-prompt section for a conversation that is older than its workspace's
 * last disconnect, or `null`. It depends on the two recorded times, not on whether this start replaced the copy: another
 * conversation's start may have done that. Appended by both runners. Never throws: without an answer the prompt goes without it.
 */
export async function workspaceFilesNotice(args: {
  /** The caller's tenant client. */
  tenant: SupabaseLike;
  conversationId: string;
  disconnectedAtMs: number | null;
  feature: "agent-runner" | "cc-dispatcher";
}): Promise<string | null> {
  const { tenant, conversationId, disconnectedAtMs, feature } = args;
  if (disconnectedAtMs === null) return null;
  let createdAtMs = Number.NaN;
  let code = "no-row";
  try {
    const conversations = tenant.from("conversations") as ConversationRead;
    const { data, error } = await withRpcDeadline(
      conversations.select("created_at").eq("id", conversationId).maybeSingle(),
      READ_DEADLINE_MS,
    );
    if (error) code = queryErrorCode(error);
    createdAtMs = Date.parse(data?.created_at ?? "");
  } catch (err) {
    // Reported below by name only: the text of a database error can hold the id.
    code = err instanceof Error ? err.name : "unknown";
  }
  if (Number.isNaN(createdAtMs)) {
    mirrorWarnWithDebounce(
      null,
      {
        feature: "stale-copy-after-disconnect",
        op: "conversation-age-unread",
        message: "a conversation's creation time could not be read; the agent was not told that its files may be a fresh copy",
        extra: { surface: feature, code },
      },
      conversationId,
      "stale-copy:conversation-age-unread",
    );
    return null;
  }
  return createdAtMs < disconnectedAtMs ? WORKSPACE_FILES_NOTICE : null;
}
