// Cross-host workspace-tree erasure ledger (#13364, migrations 195 + 196 + 197): RPC wrappers.
//
// Account deletion records ONE request row per deleted workspace id (before its own local reap), and
// the per-host reconciler (server/workspace-tree-erasure-reconciler.ts) on every web host reaps the
// requests that lack its own done row, writes that row, and finalizes requests whose every roster key
// is done. All access goes through the service-role-only SECURITY DEFINER RPCs; the tables have no
// client-reachable grant. Mirrors server/git-data-erasure-ledger.ts.
//
// The only identifier is the workspace id. This module never logs or tags it.

import type { SupabaseClient } from "@supabase/supabase-js";
import { isUuid } from "@/lib/is-uuid";
import { hashUserId, reportSilentFallback } from "./observability";
import { WORKSPACE_TREE_ERASURE_OP } from "./workspace-reap-error";

/** The closed `retained_reason` vocabulary (migration 196 CHECK). */
export type WorkspaceTreeRetainedReason = "workspace_has_members";

let pepperUnsetReported = false;

/** Test seam: re-arm the once-per-process pepper-unset report. */
export function __resetIdHashPrefixForTests(): void {
  pepperUnsetReported = false;
}

/**
 * 8-hex prefix of the pepper-keyed HMAC of a workspace id (`hashUserId(id).slice(0, 8)`, CTO D4): the ONLY
 * id-derived value the reconciler, the orphan-sweep count line, the reap logs and the op=workspace-tree-erasure
 * Sentry events may carry (CLO L1 condition; published in the Art. 30 register PA-39 (c)). Never the raw id,
 * and never an unpeppered digest (a plain SHA-256 prefix of a UUID is reversible by enumeration of known ids).
 * An unset pepper fails LOUDLY: the full `pepper_unset` sentinel is returned (never the collapsed 8-char
 * `pepper_u`, which would read as a real prefix) and one Sentry event per process names the misconfiguration.
 */
export function idHashPrefix(id: string, pepper?: string): string {
  const h = pepper === undefined ? hashUserId(id.toLowerCase()) : hashUserId(id.toLowerCase(), pepper);
  if (h !== "pepper_unset") return h.slice(0, 8);
  if (!pepperUnsetReported) {
    pepperUnsetReported = true;
    try {
      reportSilentFallback(null, {
        feature: "workspace-tree-erasure-reconciler",
        op: WORKSPACE_TREE_ERASURE_OP,
        tags: { kind: "pepper-unset" },
        message:
          "workspace tree erasure: pepper-unset: SENTRY_USERID_PEPPER is not set; every workspace id hash prefix collapses to the pepper_unset sentinel",
      });
    } catch {
      // reporting must never break a caller
    }
  }
  return "pepper_unset";
}

/** The minimal client the ledger helpers need. */
export type Rpc = Pick<SupabaseClient, "rpc">;

/** The roster key shape the migration CHECKs on `workspace_tree_erasure_done.host_key`. */
export const WORKSPACE_TREE_ERASURE_HOST_KEY_RE = /^web-[0-9]+$/;

/** A hung ledger RPC must not stall the deletion cascade. */
export const WORKSPACE_TREE_REQUEST_WRITE_TIMEOUT_MS = 5_000;
/** CTO B-10: in-process attempts before account-delete fails closed. */
export const WORKSPACE_TREE_REQUEST_WRITE_ATTEMPTS = 3;

/**
 * The ledger is not there (migration not applied yet, CTO S2): PostgREST reports a missing function as
 * PGRST202, Postgres as 42883 (undefined_function) or 42P01 (undefined_table).
 */
export class WorkspaceTreeLedgerAbsentError extends Error {
  constructor(rpc: string) {
    super(`${rpc}: workspace-tree erasure ledger is absent`);
    this.name = "WorkspaceTreeLedgerAbsentError";
  }
}

/**
 * Any other ledger RPC failure. Carries the RPC name and the SQLSTATE / PostgREST code only: the RPC message
 * can echo an input value (a uuid cast error quotes it), so it is never part of this error.
 */
export class WorkspaceTreeLedgerRpcError extends Error {
  readonly rpc: string;
  readonly code: string | undefined;
  constructor(rpc: string, code: string | undefined) {
    super(`${rpc} failed${code ? ` (${code})` : ""}`);
    this.name = "WorkspaceTreeLedgerRpcError";
    this.rpc = rpc;
    this.code = code;
  }
}

class WriteTimeout extends Error {}

interface RpcError {
  message: string;
  code?: string;
}

function raise(rpc: string, error: RpcError): never {
  if (error.code === "PGRST202" || error.code === "42883" || error.code === "42P01") {
    throw new WorkspaceTreeLedgerAbsentError(rpc);
  }
  throw new WorkspaceTreeLedgerRpcError(rpc, typeof error.code === "string" ? error.code : undefined);
}

/**
 * Upsert the request row (keeps the first requested_at; migration 196 records the latest attempt's
 * `retained_reason`). Throws on any failure. The uuid column itself rejects a malformed id (an RPC error, so
 * account-delete fails closed); no client-side pre-check. A solo deletion sends ONLY `p_workspace_id`, so it
 * still binds the 195 one-arg signature while code runs ahead of migration 196. The RETAINED arm needs 196 (no
 * 195 signature takes `p_retained_reason`): against a 195-only database it reads as `ledger_absent` and
 * account-delete refuses the deletion (fail closed, nothing deleted).
 */
export async function recordWorkspaceTreeErasureRequest(
  service: Rpc,
  workspaceId: string,
  retainedReason?: WorkspaceTreeRetainedReason,
): Promise<void> {
  const args: Record<string, string> = { p_workspace_id: workspaceId };
  if (retainedReason) args.p_retained_reason = retainedReason;
  const { error } = await service.rpc("record_workspace_tree_erasure_request", args);
  if (error) raise("record_workspace_tree_erasure_request", error);
}

/**
 * Account-delete write: up to {@link WORKSPACE_TREE_REQUEST_WRITE_ATTEMPTS} attempts, each bounded by
 * `timeoutMs`. Never throws. Returns whether the row is recorded, plus the last failure's path-free,
 * id-free cause for the Sentry extra.
 */
export async function recordWorkspaceTreeErasureRequestWithRetry(
  service: Rpc,
  workspaceId: string,
  opts: { attempts?: number; timeoutMs?: number; retainedReason?: WorkspaceTreeRetainedReason } = {},
): Promise<{ recorded: true } | { recorded: false; attempts: number; cause: "timeout" | "ledger_absent" | "rpc_error" }> {
  const attempts = opts.attempts ?? WORKSPACE_TREE_REQUEST_WRITE_ATTEMPTS;
  const timeoutMs = opts.timeoutMs ?? WORKSPACE_TREE_REQUEST_WRITE_TIMEOUT_MS;
  // A closed word, never the RPC message: a uuid cast error echoes the input value.
  let cause: "timeout" | "ledger_absent" | "rpc_error" = "rpc_error";
  for (let i = 0; i < attempts; i++) {
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      await Promise.race([
        recordWorkspaceTreeErasureRequest(service, workspaceId, opts.retainedReason),
        new Promise<never>((_, reject) => {
          timer = setTimeout(() => reject(new WriteTimeout()), timeoutMs);
        }),
      ]);
      return { recorded: true };
    } catch (err) {
      cause = err instanceof WriteTimeout ? "timeout" : err instanceof WorkspaceTreeLedgerAbsentError ? "ledger_absent" : "rpc_error";
    } finally {
      if (timer) clearTimeout(timer);
    }
  }
  return { recorded: false, attempts, cause };
}

export interface OpenRequest {
  workspaceId: string;
  requestedAt: string;
}

/**
 * Non-retained, owner-gone (no user row, and since migration 197 no member row) requests lacking this host's done
 * row, oldest first, strictly after the optional keyset cursor (migration 196, CTO D3). Without a cursor only (host, limit) is
 * sent, which also binds the 195 signature; only the FIRST page does that, so the reconciler drops its cursor
 * on any list error and starts over from the first page.
 */
export async function listWorkspaceTreeErasureOpen(
  service: Rpc,
  hostKey: string,
  limit: number,
  after?: OpenRequest,
): Promise<OpenRequest[]> {
  const args: Record<string, string | number> = { p_host_key: hostKey, p_limit: limit };
  if (after) {
    args.p_after_requested_at = after.requestedAt;
    args.p_after_workspace_id = after.workspaceId;
  }
  const { data, error } = await service.rpc("list_workspace_tree_erasure_open", args);
  if (error) raise("list_workspace_tree_erasure_open", error);
  const rows = Array.isArray(data) ? (data as { workspace_id: unknown; requested_at: unknown }[]) : [];
  return rows
    .filter((r) => typeof r.workspace_id === "string" && isUuid(r.workspace_id))
    .map((r) => ({ workspaceId: r.workspace_id as string, requestedAt: String(r.requested_at) }));
}

/**
 * R3-1 heartbeat: record this host as running ticks in `workspace_tree_erasure_hosts` (migration 197; the row is
 * refreshed at most once an hour SQL-side). The finalize roster guard reads it, so a host that reaped nothing
 * recently still blocks a stale roster's finalize. Throws on failure (WorkspaceTreeLedgerAbsentError when the
 * function is missing); the reconciler turns that into a closed reason word and a throttled tick-failed event.
 */
export async function touchWorkspaceTreeErasureHost(service: Rpc, hostKey: string): Promise<void> {
  const { error } = await service.rpc("touch_workspace_tree_erasure_host", { p_host_key: hostKey });
  if (error) raise("touch_workspace_tree_erasure_host", error);
}

/**
 * R3-5 (a), R4-2: ONE call (migration 197) that revokes every pending invitation of the deleted user's own workspace
 * and then reads its members, so a read failure rolls the revoke back. accept_workspace_invitation (mig 090) locks
 * the invitation row and refuses a revoked one, so the revoke closes the invitation-accept path: an accept that
 * committed first is in `memberUserIds`, any later accept of a revoked invitation is refused. A member added
 * directly by an owner, or through an invitation created after this call, is caught by finalize (it marks the
 * request retained). `memberUserIds` includes the deleted user's own row while it exists; the caller compares.
 * The revoke covers EVERY pending invitation of the workspace, whoever sent it, which is correct only for a workspace
 * being erased. account-delete calls this only when no other member remained at its step 1.2 read (R5-1), never on
 * the kept-workspace path, where it would cancel co-owners' invitations (ADR-073, mig 117: a workspace can have
 * several owners). On the erased path it also revokes invitations a co-owner who joined after step 1.2 sent in that
 * window, and a former co-owner's still-pending ones (no migration revokes a removed member's invitations): the
 * workspace is being erased, so none may stay open (R6-10).
 * Throws on any failure, a malformed result included (never read as "no member"): account-delete refuses.
 */
export async function revokeInvitationsAndReadMembers(
  service: Rpc,
  workspaceId: string,
): Promise<{ revoked: number; memberUserIds: string[] }> {
  const { data, error } = await service.rpc("revoke_invitations_and_read_members", { p_workspace_id: workspaceId });
  if (error) raise("revoke_invitations_and_read_members", error);
  const row = (Array.isArray(data) ? data[0] : data) as { revoked?: unknown; member_user_ids?: unknown } | null | undefined;
  const ids = row?.member_user_ids;
  if (!row || typeof row.revoked !== "number" || !Array.isArray(ids) || !ids.every((m) => typeof m === "string")) {
    throw new WorkspaceTreeLedgerRpcError("revoke_invitations_and_read_members", "malformed");
  }
  return { revoked: row.revoked, memberUserIds: ids as string[] };
}

/** Insert this host's done row for an existing request (idempotent). Throws on failure. */
export async function markWorkspaceTreeErasureDone(service: Rpc, workspaceId: string, hostKey: string): Promise<void> {
  const { error } = await service.rpc("mark_workspace_tree_erasure_done", {
    p_workspace_id: workspaceId,
    p_host_key: hostKey,
  });
  if (error) raise("mark_workspace_tree_erasure_done", error);
}

/**
 * Finalize every request whose every roster key is done. An empty roster finalizes nothing (SQL side too).
 * `retained` (migration 197, R4-5): how many requests this call marked retained because a member joined after
 * account-delete's last read (0 against a 196-only database, which has no such column).
 */
export async function finalizeWorkspaceTreeErasure(
  service: Rpc,
  roster: readonly string[],
): Promise<{ finalized: number; mismatchHostKeys: string[]; retained: number }> {
  const { data, error } = await service.rpc("finalize_workspace_tree_erasure", { p_roster: [...roster] });
  if (error) raise("finalize_workspace_tree_erasure", error);
  const row = (Array.isArray(data) ? data[0] : data) as { finalized?: unknown; mismatch_host_keys?: unknown; retained?: unknown } | null;
  return {
    finalized: typeof row?.finalized === "number" ? row.finalized : 0,
    mismatchHostKeys: Array.isArray(row?.mismatch_host_keys)
      ? (row?.mismatch_host_keys as unknown[]).filter((k): k is string => typeof k === "string")
      : [],
    retained: typeof row?.retained === "number" ? row.retained : 0,
  };
}

/**
 * True only when the account is gone: no auth.users / public.users row and, since migration 197, no
 * workspace_members row (a member who joined after account-delete's read keeps the tree). An RPC error throws,
 * and a non-boolean result is NOT true: callers must treat both as "not gone".
 */
export async function workspaceTreeErasureOwnerGone(service: Rpc, workspaceId: string): Promise<boolean> {
  const { data, error } = await service.rpc("workspace_tree_erasure_owner_gone", { p_workspace_id: workspaceId });
  if (error) raise("workspace_tree_erasure_owner_gone", error);
  return data === true;
}

export interface OpenRequestAge {
  ageSeconds: number;
  ownerGone: boolean;
  missingHostKeys: string[];
}

/** Per non-retained open request, owner-gone first then oldest first: age, owner-gone, missing roster keys. No id. */
export async function workspaceTreeErasureOpenAges(
  service: Rpc,
  roster: readonly string[],
  limit: number,
): Promise<OpenRequestAge[]> {
  const { data, error } = await service.rpc("workspace_tree_erasure_open_ages", { p_roster: [...roster], p_limit: limit });
  if (error) raise("workspace_tree_erasure_open_ages", error);
  const rows = Array.isArray(data) ? (data as { age_seconds: unknown; owner_gone: unknown; missing_host_keys: unknown }[]) : [];
  return rows.map((r) => ({
    ageSeconds: Number(r.age_seconds) || 0,
    ownerGone: r.owner_gone === true,
    missingHostKeys: Array.isArray(r.missing_host_keys)
      ? (r.missing_host_keys as unknown[]).filter((k): k is string => typeof k === "string")
      : [],
  }));
}
