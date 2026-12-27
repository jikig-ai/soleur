import { describe, expect, it } from "vitest";
import { toApprovalRpcClient } from "@/server/approval/rpc-client";
import type { RpcResult } from "@/server/approval/service";

// AC-A16 / AC11 (#11534, task 8.1 of #11637): the approval RPC adapter. It narrows a Supabase client to the
// `rpc` slice at run time (CTO H7) without changing how the call is made: the method is called ON the client (supabase-js
// reads `this`), a rejection propagates, and the name, the arguments and the result pass through unchanged.

describe("toApprovalRpcClient", () => {
  it("calls rpc as a method of the client, so an rpc that reads `this` still works", async () => {
    class Fake {
      readonly tag = "bound";
      rpc(_fn: string, _args?: Record<string, unknown>): Promise<RpcResult> {
        return Promise.resolve({ data: this.tag, error: null });
      }
    }
    await expect(toApprovalRpcClient(new Fake()).rpc("decide_approval", {})).resolves.toEqual({ data: "bound", error: null });
  });

  it("a rejecting rpc rejects through the wrapper; it never resolves to an empty result", async () => {
    const boom = new Error("network down");
    const client = toApprovalRpcClient({ rpc: () => Promise.reject(boom) });
    await expect(client.rpc("sweep_approvals")).rejects.toBe(boom);
  });

  it("forwards the name and the arguments exactly and returns the result object itself", async () => {
    const result: RpcResult = { data: { ok: true }, error: { message: "m", code: "AP409", hint: null } };
    const calls: unknown[][] = [];
    const args = { p_id: "00000000-0000-0000-0000-000000000001", p_decision: "approve" };
    const client = toApprovalRpcClient({
      rpc: (fn: string, a?: Record<string, unknown>) => {
        calls.push([fn, a]);
        return Promise.resolve(result);
      },
    });
    expect(await client.rpc("decide_approval", args)).toBe(result);
    expect(calls).toEqual([["decide_approval", args]]);
    expect(calls[0][1]).toBe(args);
  });

  it("returns a fresh object whose only key is rpc, never the client itself (the run-time narrowing)", () => {
    const client = { rpc: () => Promise.resolve<RpcResult>({ data: null, error: null }), from: () => "table", auth: {} };
    const w = toApprovalRpcClient(client);
    expect(w).not.toBe(client);
    expect(Object.keys(w)).toEqual(["rpc"]);
  });

  it("does not reach the client through its prototype or a hidden key: from and auth are not reachable on the result", () => {
    // Each assertion reds a body that keeps Object.keys(w) equal to ["rpc"] yet still exposes the client:
    // Object.setPrototypeOf(w, client) and Object.assign(Object.create(client), { rpc }) (prototype, `in`), and
    // Object.defineProperty(w, "client", { value: client }) (a non-enumerable own key).
    const client = { rpc: () => Promise.resolve<RpcResult>({ data: null, error: null }), from: () => "table", auth: {} };
    const w = toApprovalRpcClient(client);
    expect(Object.getPrototypeOf(w)).toBe(Object.prototype);
    expect(Reflect.ownKeys(w)).toEqual(["rpc"]);
    expect("from" in w).toBe(false);
    expect("auth" in w).toBe(false);
  });
});
