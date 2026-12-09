import type { ApprovalRpcClient } from "./service";

/**
 * The approval RPC adapter (AC-A16, #11534; ADR-309 addendum 2026-12-09): every non-test call site hands its Supabase
 * client through here before calling an approval service function.
 *
 * The service, tenant and SSR clients already satisfy `ApprovalRpcClient` structurally, so this needs no cast. What it adds
 * is a RUN-time narrowing (CTO H7): the returned object is a fresh object whose only key is `rpc`, so an approval wrapper
 * cannot reach `.from()` or `.auth` through it. `rpc` is called as a method of the client (supabase-js reads `this`), a
 * rejection propagates, and the name, the arguments and the result pass through unchanged. There is deliberately no default
 * client: which client is passed decides whose `auth.uid()` the database sees.
 *
 * What is enforced: test/approval/rpc-client-single-narrowing.test.ts (Guard 1) fails on a cast to `ApprovalRpcClient` or
 * to an alias of it in non-test source, on a cast inside a `toApprovalRpcClient(...)` argument, and on any cast in this
 * file. What is NOT enforced: `ApprovalRpcClient` is structural, so a bare Supabase client passed straight to a service
 * function still type-checks without going through this adapter. That is a documented limit, tracked in #13817 (ADR-309
 * addendum 2026-12-09).
 */
export function toApprovalRpcClient(client: ApprovalRpcClient): ApprovalRpcClient {
  return { rpc: (fn, args) => client.rpc(fn, args) };
}
