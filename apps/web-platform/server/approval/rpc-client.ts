import type { ApprovalRpcClient, RpcResult } from "./service";

/**
 * The one place a Supabase client becomes an `ApprovalRpcClient` (AC-A16, #11534; ADR-309 addendum 2026-12-09).
 *
 * The service, tenant and SSR clients already satisfy the parameter type structurally, so this needs no cast; it exists
 * to narrow at RUN time (CTO H7): the returned object exposes `rpc` and nothing else, so an approval wrapper cannot reach
 * `.from()` or `.auth` through it. `rpc` is called as a method of the client (supabase-js reads `this`), a rejection
 * propagates, and the name, the arguments and the result pass through unchanged. There is deliberately no default client:
 * which client is passed decides whose `auth.uid()` the database sees.
 *
 * test/approval/rpc-client-single-narrowing.test.ts (Guard 1) fails on any cast to `ApprovalRpcClient` elsewhere, and on
 * any cast in this file.
 */
export function toApprovalRpcClient(client: {
  rpc(fn: string, args?: Record<string, unknown>): PromiseLike<RpcResult>;
}): ApprovalRpcClient {
  return { rpc: (fn, args) => client.rpc(fn, args) };
}
