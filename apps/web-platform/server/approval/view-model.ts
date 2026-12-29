/**
 * Verified read model of a stored approval row for the Owner-facing surfaces (#4672): the away-user landing page and the
 * inbox row. The stored `canonical_action` is re-hashed and compared with the row's bound `action_sha256` before it is
 * rendered, so what an Owner reads is provably the object that `consume_approval` will compare (P6). A row whose text was
 * scrubbed (retention) or whose hash does not match yields `{ kind: "removed" }` / `{ kind: "unverifiable" }`: the
 * caller shows no Approve button for either.
 *
 * Server-only (renders with `./render`). Never imports the decide path.
 */

import type { ApprovalWireStatus } from "@/lib/approval-wire";
import { ApprovalCanonicalError, CANONICAL_VERSION, type CanonicalAction, type VendCanonicalAction } from "./canonical";
import { computeActionHash } from "./hash-key";
import { renderApprovalView, type ApprovalView } from "./render";
import { CREDENTIAL_VEND_TOOL, isToolCallApprovalTool } from "./tools";
import { isSupersededWorkflowAction } from "./superseded";
import { isObj } from "./is-obj";

export interface StoredApprovalRow {
  id: string;
  workspace_id: string;
  conversation_id: string;
  tool_name: string;
  action_sha256: string;
  status: ApprovalWireStatus;
  expires_at: string;
  created_at: string;
  decided_at: string | null;
  decided_by: string | null;
  consumed_at: string | null;
  /** Set once when an Owner took an approved, unconsumed request back (status `rejected`). */
  revoked_at: string | null;
  canonical_action: unknown;
}

/**
 * The row as the Owner landing page reads it: it also selects `requested_by_user_id` (#9601). The key is REQUIRED so a
 * `ROW_COLUMNS` that loses the column fails type-check; a runtime row without the key (`undefined`, an older select) gets NO
 * label (the page does not call the labeler), while an explicit `null` (an erased account) gets the labeler's fixed
 * fallback "a workspace member". `inbox-enrich.ts` stays on the base type.
 */
export interface StoredApprovalRowWithRequester extends StoredApprovalRow {
  requested_by_user_id: string | null;
}

/**
 * Why a stored row does not verify (CTO F62): its action is not a card-shaped canonical action (`shape`), names another
 * tool than the row (`tool-mismatch`), re-hashes to another value (`hash-mismatch`), or cannot be hashed at all because the
 * hash key is unset (`key-unavailable`, the same fault the gate reports). `superseded` is no fault: a pending workflow request
 * saved before the approval covered a commit, which no gate can use (#14595). Ids and this token only: never row content.
 */
export type UnverifiableCause = "shape" | "tool-mismatch" | "hash-mismatch" | "key-unavailable" | "superseded";

type NotVerified = { kind: "removed" } | { kind: "unverifiable"; cause: UnverifiableCause };
export type VerifiedApproval = { kind: "ok"; action: CanonicalAction | VendCanonicalAction } | NotVerified;
export type ApprovalRead = { kind: "ok"; action: CanonicalAction | VendCanonicalAction; view: ApprovalView } | NotVerified;

/** A name with a card: the eight tool-call names and the credential vend. */
const hasCard = (t: unknown): boolean => typeof t === "string" && (isToolCallApprovalTool(t) || t === CREDENTIAL_VEND_TOOL);

/** Every check of a stored row, without building its card: for a reader that shows a title only (the inbox, #13946). */
export function verifyStoredApproval(row: StoredApprovalRow): VerifiedApproval {
  if (row.canonical_action === null || row.canonical_action === undefined) return { kind: "removed" };
  const c = row.canonical_action;
  // #11637 PR-3a: a credential-vend row is read like a tool-call row. `computeActionHash` refuses any vend action that is not
  // in exactly the shape `canonicalizeVendAction` builds (Q2), so render only ever sees a builder-shaped action. The stored
  // action's tool must be the row's own tool name (a vend action on a tool-call row, or the reverse, is unverifiable).
  if (!isObj(c) || c.v !== CANONICAL_VERSION || !hasCard(c.tool) || !isObj(c.fields)) return { kind: "unverifiable", cause: "shape" };
  if (c.tool !== row.tool_name) return { kind: "unverifiable", cause: "tool-mismatch" };
  const action = c as unknown as CanonicalAction | VendCanonicalAction;
  try {
    const hash = computeActionHash({
      toolName: row.tool_name,
      workspaceId: row.workspace_id,
      conversationId: row.conversation_id,
      action,
    });
    if (hash !== row.action_sha256) return { kind: "unverifiable", cause: "hash-mismatch" };
    // Pending only: an approved one keeps its page, because the Owner must still be able to revoke it.
    if (row.status === "pending" && isSupersededWorkflowAction(action)) return { kind: "unverifiable", cause: "superseded" };
    return { kind: "ok", action };
  } catch (e) {
    return { kind: "unverifiable", cause: e instanceof ApprovalCanonicalError && e.code === "key_unavailable" ? "key-unavailable" : "shape" };
  }
}

/** The verified row with its card. A card that cannot be built is `shape`, so the page shows no Approve button and never throws. */
export function readStoredApproval(row: StoredApprovalRow): ApprovalRead {
  const read = verifyStoredApproval(row);
  if (read.kind !== "ok") return read;
  try {
    return { ...read, view: renderApprovalView(read.action) };
  } catch {
    return { kind: "unverifiable", cause: "shape" };
  }
}
