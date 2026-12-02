// Cross-host workspace-tree erasure ledger (#13364, migration 195): RPC wrappers.
//
// Account deletion records ONE request row per deleted workspace id (before its own local reap), and
// the per-host reconciler (server/workspace-tree-erasure-reconciler.ts) on every web host reaps the
// requests that lack its own done row, writes that row, and finalizes requests whose every roster key
// is done. All access goes through the service-role-only SECURITY DEFINER RPCs; the tables have no
// client-reachable grant. Mirrors server/git-data-erasure-ledger.ts.
//
// The only identifier is the workspace id. This module never logs or tags it.

import { createHash } from "node:crypto";
import type { SupabaseClient } from "@supabase/supabase-js";
import { isUuid } from "@/lib/is-uuid";

/**
 * 8-hex hash prefix of a workspace id: the ONLY id-derived value the reconciler tick line, the orphan-sweep
 * count line and the op=workspace-tree-erasure Sentry events may carry (CLO L1 condition; published in the
 * Art. 30 register PA-39 (c)). Never the raw id.
 */
export function idHashPrefix(id: string): string {
  return createHash("sha256").update(id.toLowerCase()).digest("hex").slice(0, 8);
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

class WriteTimeout extends Error {}

interface RpcError {
  message: string;
  code?: string;
}

function raise(rpc: string, error: RpcError): never {
  if (error.code === "PGRST202" || error.code === "42883" || error.code === "42P01") {
    throw new WorkspaceTreeLedgerAbsentError(rpc);
  }
  throw new Error(`${rpc} failed: ${error.message}`);
}

/**
 * Insert the request row (keeps the first requested_at). Throws on any failure. The uuid column itself
 * rejects a malformed id (an RPC error, so account-delete fails closed); no client-side pre-check.
 */
export async function recordWorkspaceTreeErasureRequest(service: Rpc, workspaceId: string): Promise<void> {
  const { error } = await service.rpc("record_workspace_tree_erasure_request", { p_workspace_id: workspaceId });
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
  opts: { attempts?: number; timeoutMs?: number } = {},
): Promise<{ recorded: true } | { recorded: false; attempts: number; cause: "timeout" | "ledger_absent" | "rpc_error" }> {
  const attempts = opts.attempts ?? WORKSPACE_TREE_REQUEST_WRITE_ATTEMPTS;
  const timeoutMs = opts.timeoutMs ?? WORKSPACE_TREE_REQUEST_WRITE_TIMEOUT_MS;
  // A closed word, never the RPC message: a uuid cast error echoes the input value.
  let cause: "timeout" | "ledger_absent" | "rpc_error" = "rpc_error";
  for (let i = 0; i < attempts; i++) {
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      await Promise.race([
        recordWorkspaceTreeErasureRequest(service, workspaceId),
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

/** Requests lacking this host's done row, oldest first. */
export async function listWorkspaceTreeErasureOpen(service: Rpc, hostKey: string, limit: number): Promise<OpenRequest[]> {
  const { data, error } = await service.rpc("list_workspace_tree_erasure_open", { p_host_key: hostKey, p_limit: limit });
  if (error) raise("list_workspace_tree_erasure_open", error);
  const rows = Array.isArray(data) ? (data as { workspace_id: unknown; requested_at: unknown }[]) : [];
  return rows
    .filter((r) => typeof r.workspace_id === "string" && isUuid(r.workspace_id))
    .map((r) => ({ workspaceId: r.workspace_id as string, requestedAt: String(r.requested_at) }));
}

/** Insert this host's done row for an existing request (idempotent). Throws on failure. */
export async function markWorkspaceTreeErasureDone(service: Rpc, workspaceId: string, hostKey: string): Promise<void> {
  const { error } = await service.rpc("mark_workspace_tree_erasure_done", {
    p_workspace_id: workspaceId,
    p_host_key: hostKey,
  });
  if (error) raise("mark_workspace_tree_erasure_done", error);
}

/** Finalize every request whose every roster key is done. An empty roster finalizes nothing (SQL side too). */
export async function finalizeWorkspaceTreeErasure(
  service: Rpc,
  roster: readonly string[],
): Promise<{ finalized: number; mismatchHostKeys: string[] }> {
  const { data, error } = await service.rpc("finalize_workspace_tree_erasure", { p_roster: [...roster] });
  if (error) raise("finalize_workspace_tree_erasure", error);
  const row = (Array.isArray(data) ? data[0] : data) as { finalized?: unknown; mismatch_host_keys?: unknown } | null;
  return {
    finalized: typeof row?.finalized === "number" ? row.finalized : 0,
    mismatchHostKeys: Array.isArray(row?.mismatch_host_keys)
      ? (row?.mismatch_host_keys as unknown[]).filter((k): k is string => typeof k === "string")
      : [],
  };
}

/**
 * True only when the account is gone (migration 195 header). An RPC error throws, and a non-boolean
 * result is NOT true: callers must treat both as "not gone".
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

/** Per open request, oldest first: age, owner-gone, roster keys still lacking a done row. No id. */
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
