/**
 * Enrich `approval_required` inbox rows for GET /api/inbox (#4672, wireframe 06).
 *
 * The stored inbox_item title is static and content-free on purpose (ADR-085: it is also what push and email derive from).
 * The in-product row, behind sign-in, names the action in full, so this reads the approval requests the rows point at on the
 * CALLER's RLS client (Owner-only select) and rebuilds the row text from the stored canonical action, re-verified against
 * the bound hash like the landing page. A failed or empty read, or a title that cannot be built, leaves the row on its static
 * title: never a wrong row. No card is built here, and each load gives way to other work every `ROWS_PER_TURN` rows.
 *
 * Never used for the inbox_list agent tool: the agent reads the static titles only.
 */

import type { InboxItemRowData } from "@/lib/inbox-severity";
import { reportApprovalOp } from "./ops";
import { renderApprovalInboxTitle, type ApprovalInboxState } from "./render";
import { verifyStoredApproval, type StoredApprovalRow } from "./view-model";

interface RlsClient {
  from(table: string): {
    select(cols: string): { in(col: string, vals: string[]): PromiseLike<{ data: unknown; error: unknown }> };
  };
}

const COLUMNS = "id, workspace_id, conversation_id, tool_name, action_sha256, status, expires_at, created_at, decided_at, decided_by, consumed_at, revoked_at, canonical_action";

/** Checking a row hashes a body of up to 65,536 characters, so each load gives way after this many. Per load: loads that run at once add up (#13946, CTO T22). */
const ROWS_PER_TURN = 10;

function stateOf(r: StoredApprovalRow): ApprovalInboxState {
  if (r.status === "expired") return r.decided_at ? "expired_after_approval" : "expired";
  // An approval an Owner took back is stored as `rejected` with `revoked_at` set; it must not read "You denied".
  if (r.status === "rejected" && r.revoked_at) return "revoked";
  return r.status;
}

export async function enrichApprovalInboxRows(client: RlsClient, rows: InboxItemRowData[]): Promise<InboxItemRowData[]> {
  const ids = [
    ...new Set(
      rows
        .filter((r) => r.source === "approval_required")
        .map((r) => r.source_ref?.approvalId)
        .filter((v): v is string => typeof v === "string"),
    ),
  ];
  if (ids.length === 0) return rows;
  let byId = new Map<string, StoredApprovalRow>();
  try {
    const { data, error } = await client.from("approval_request").select(COLUMNS).in("id", ids);
    if (error) throw error;
    byId = new Map((Array.isArray(data) ? (data as StoredApprovalRow[]) : []).map((a) => [a.id, a]));
  } catch (err) {
    reportApprovalOp("inboxEnrichFailed", err, {});
    return rows;
  }
  const out: InboxItemRowData[] = [];
  let checked = 0;
  let titleFault: { err: unknown; rows: number } | null = null;
  for (const r of rows) {
    const a = r.source === "approval_required" && r.source_ref?.approvalId ? byId.get(r.source_ref.approvalId) : undefined;
    if (!a) {
      out.push(r);
      continue;
    }
    if (checked > 0 && checked % ROWS_PER_TURN === 0) await new Promise<void>((resolve) => setImmediate(resolve));
    checked += 1;
    let title = r.title;
    const read = verifyStoredApproval(a);
    if (read.kind === "ok") {
      try {
        title = renderApprovalInboxTitle(read.action, stateOf(a), r.title);
      } catch (err) {
        titleFault ??= { err, rows: 0 };
        titleFault.rows += 1;
      }
    }
    out.push({ ...r, title, approval: { status: a.status, expiresAt: a.expires_at } });
  }
  // Once per load, with the number of rows; a failed read sends the same event without `cause`.
  if (titleFault) reportApprovalOp("inboxEnrichFailed", titleFault.err, { extra: { cause: "title", rows: titleFault.rows } });
  return out;
}
