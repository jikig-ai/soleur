/**
 * The in-memory RPC fake shared by the gate tests (#4672, #11534): the same consume predicate as the SQL, so a wrong bind
 * in the gate turns into a database-shaped rejection. Synthesized data only.
 */
import { expect } from "vitest";

import type { ApprovalRpcClient, RpcResult } from "@/server/approval/service";

// ---------------------------------------------------------------------------
// An in-memory database with the migration-180 semantics the gate depends on.
// ---------------------------------------------------------------------------

export interface Row {
  id: string;
  workspace_id: string;
  conversation_id: string;
  tool_name: string;
  action_sha256: string;
  status: "pending" | "approved" | "rejected" | "expired" | "consumed";
  expires_at: number;
  requested_by_user_id: string;
}

export class FakeDb {
  rows: Row[] = [];
  seq = 0;
  now = () => Date.now();
  rpcLog: Array<{ fn: string; args: Record<string, unknown> }> = [];
  /** Test switches. */
  failCreate = false;
  failRead = false;
  failConsume: "throw" | "garbage" | null = null;
  /** The pending cap the fake database reports (SQLSTATE AP429 conversation / AP430 workspace / AP432 requester). */
  cap: "AP429" | "AP430" | "AP432" | null = null;
  /** Coalescing verdict returned by create. */
  notify = true;

  private id() {
    this.seq += 1;
    return `00000000-0000-4000-8000-${String(100 + this.seq).padStart(12, "0")}`;
  }

  decide(id: string, status: "approved" | "rejected") {
    const r = this.rows.find((x) => x.id === id)!;
    expect(r.status).toBe("pending");
    r.status = status;
    return r;
  }

  client: ApprovalRpcClient = {
    rpc: async (fn, args = {}): Promise<RpcResult> => {
      this.rpcLog.push({ fn, args });
      if (fn === "create_approval_request") {
        if (this.failCreate) return { data: null, error: { message: "db text that must never surface", code: "XX000" } };
        if (this.cap) return { data: null, error: { message: "approval: too many pending requests", code: this.cap } };
        const conv = args.p_conversation_id as string;
        const hash = args.p_action_sha256 as string;
        let row = this.rows.find((r) => r.conversation_id === conv && r.action_sha256 === hash && ["pending", "approved"].includes(r.status));
        const created = !row;
        if (!row) {
          row = {
            id: this.id(),
            workspace_id: args.p_workspace_id as string,
            conversation_id: conv,
            tool_name: args.p_tool_name as string,
            action_sha256: hash,
            status: "pending",
            expires_at: this.now() + 24 * 3600_000,
            requested_by_user_id: args.p_requested_by as string,
          };
          this.rows.push(row);
        }
        const count = this.rows.filter((r) => r.conversation_id === conv && r.action_sha256 === hash).length;
        return {
          data: { approval: this.view(row), created, request_count: count, notify: created && this.notify, expires_at: new Date(row.expires_at).toISOString() },
          error: null,
        };
      }
      if (fn === "consume_approval") {
        if (this.failConsume === "throw") throw new Error("socket hang up");
        if (this.failConsume === "garbage") return { data: { consumed: "true" }, error: null };
        const row = this.rows.find((r) => r.id === args.p_id);
        if (!row) return { data: { consumed: false, reason: "not_found" }, error: null };
        // The SQL predicate, conjunct by conjunct.
        if (row.status === "consumed") return { data: { consumed: false, reason: "already_consumed" }, error: null };
        if (row.status !== "approved") return { data: { consumed: false, reason: "not_approved" }, error: null };
        if (row.expires_at <= this.now()) return { data: { consumed: false, reason: "expired" }, error: null };
        if (row.action_sha256 !== args.p_hash) return { data: { consumed: false, reason: "hash_mismatch" }, error: null };
        if (row.conversation_id !== args.p_conversation) return { data: { consumed: false, reason: "wrong_conversation" }, error: null };
        row.status = "consumed";
        return { data: { consumed: true }, error: null };
      }
      if (fn === "get_approval_status") {
        if (this.failRead) return { data: null, error: { message: "boom", code: "XX000" } };
        const row = this.rows.find((r) => r.id === args.p_id);
        return { data: row ? this.view(row) : null, error: null };
      }
      throw new Error(`unexpected rpc ${fn}`);
    },
  };

  private view(r: Row) {
    return {
      id: r.id,
      workspace_id: r.workspace_id,
      conversation_id: r.conversation_id,
      requested_by_user_id: r.requested_by_user_id,
      tool_name: r.tool_name,
      action_sha256: r.action_sha256,
      status: r.status,
      expires_at: new Date(r.expires_at).toISOString(),
      decided_at: null,
      decided_by: null,
      consumed_at: null,
      expired_at: null,
      revoked_at: null,
      revoked_by: null,
      unanswered_flagged_at: null,
      created_at: new Date().toISOString(),
      canonical_action: null,
    };
  }
}
