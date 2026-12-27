/**
 * The approval-RPC plumbing the vend decision and the vend create share (#11637 PR-3a, CTO F60): one deadline and one
 * fault-code rule, so a hung database call and an unknown SQLSTATE read the same on both paths.
 */
import { VEND_RPC_CODES } from "./vend-audit-keys";

type RpcCode = (typeof VEND_RPC_CODES)[number];

/** An approval RPC that did not answer within its deadline (AC-A9). */
export class VendDeadlineError extends Error {
  constructor() {
    super("vend rpc deadline");
    this.name = "VendDeadlineError";
  }
}

/** `p`, or a VendDeadlineError after `ms`. The timer is always cleared; a late answer or rejection of `p` is ignored. */
export async function within<T>(p: Promise<T>, ms: number): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      p,
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => reject(new VendDeadlineError()), ms);
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
}

/** The revocation budget's clock (Guard 7): monotonic, so a wall-clock step never stretches a deadline. */
export const budgetNow = (): number => performance.now();

/**
 * `op()` under min(`ms`, the time left before `deadlineAt`), or under `ms` alone with no deadline. With no time left `op` is
 * never called and the call rejects with a VendDeadlineError, so the caller refuses with the same timeout reason as a late
 * answer (Guard 7, CTO 2026-12-11).
 */
export async function withinBudget<T>(op: () => Promise<T>, ms: number, deadlineAt: number | undefined): Promise<T> {
  const left = deadlineAt === undefined ? ms : Math.min(ms, deadlineAt - budgetNow());
  if (!(left > 0)) throw new VendDeadlineError();
  return within(op(), left);
}

const RPC_CODES = new Set<string>(VEND_RPC_CODES);
const isRpcCode = (v: unknown): v is RpcCode => typeof v === "string" && RPC_CODES.has(v);
/** `list-failed` / `rpc_error`, with the fault code when it is one of the closed set (never database text). Typed closed. */
export const withCode = <T extends "list-failed" | "rpc_error">(token: T, code: unknown): T | `${T}:${RpcCode}` =>
  isRpcCode(code) ? `${token}:${code}` : token;
