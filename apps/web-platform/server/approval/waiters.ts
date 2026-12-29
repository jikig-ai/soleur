/**
 * In-memory waiter registry and the bounded wait loop for the gated branch (#4672).
 *
 * Correctness never depends on the in-memory wake: the loop re-reads the approval row (one indexed read by id, at most
 * `MAX_POLL_READS`), so a decision made on ANOTHER host over HTTP is seen within one poll interval (the constants below). The
 * registry only shortens the latency when the decide lands on this process: the wake is a
 * HINT that triggers one database read, never a verdict (a wake that the row does not confirm is not an allow).
 * The map lives on `globalThis`: the socket server and the decide route are two bundles in one process (#14596).
 *
 * The registry is keyed by approval id and is a separate namespace from `review-gate.ts` waiters: a
 * `review_gate_response` can never resolve an approval waiter (the ws-handler guard relies on this).
 *
 * Loop contract: the signal is checked FIRST (an aborted call performs no read and cannot allow); a transient read
 * error, or a read that takes longer than `POLL_READ_DEADLINE_MS`, continues until the deadline and never allows; an abort
 * ends a hung read at once, and a late answer is ignored (so a wait can pass its deadline by one read at most); only `decided` carries a status, and the CALLER maps
 * `approved` to a consume. A wait that ends `timeout` or `aborted` leaves the row `pending` (the durable request
 * outlives the in-session wait).
 */

import type { ApprovalStatus } from "./service";

/** The row statuses, from their one owner (#11534): a status added there is a compile error in the exhaustive switch of gate-flow.ts. */
export type WaitStatus = ApprovalStatus;

export const DEFAULT_WAIT_MS = 5 * 60 * 1000;
/** Base nap of the first `POLL_FAST_READS` naps, while an Owner who is present is most likely to answer. */
export const POLL_INTERVAL_MS = 5_000;
export const POLL_FAST_READS = 12;
/** Base nap after that. */
export const POLL_SLOW_INTERVAL_MS = 10_000;
/** One status read waits at most this long (real time, independent of the injected clock and sleep). */
export const POLL_READ_DEADLINE_MS = 5_000;
/** A backstop: the default schedule ends at its deadline after about 45 reads at most. */
export const MAX_POLL_READS = 60;
const JITTER = 0.2;

interface Waiter {
  woken: Promise<WaitStatus>;
  wake: (s: WaitStatus) => void;
  settled: boolean;
  /** Concurrent gates for the same approval id (an identical re-ask while the first wait is still open). */
  refs: number;
}

// Anchored on globalThis via Symbol.for, as in `server/agent-session-registry.ts`: the custom server bundle and the Next.js
// bundle each load their own copy of this module, and a decision taken by the route must reach a gate in the other one.
const APPROVAL_WAITERS_KEY = Symbol.for("soleur.approvalWaiters");
const waiterGlobals = globalThis as typeof globalThis & { [APPROVAL_WAITERS_KEY]?: Map<string, Waiter> };
const waiters = (waiterGlobals[APPROVAL_WAITERS_KEY] ??= new Map<string, Waiter>());

export function registerWaiter(approvalId: string): { woken: Promise<WaitStatus> } {
  const existing = waiters.get(approvalId);
  if (existing) {
    existing.refs += 1;
    return { woken: existing.woken };
  }
  let resolve!: (s: WaitStatus) => void;
  const woken = new Promise<WaitStatus>((r) => {
    resolve = r;
  });
  const w: Waiter = { woken, wake: resolve, settled: false, refs: 1 };
  waiters.set(approvalId, w);
  return { woken };
}

/** Wake the waiter registered on THIS host. Returns false when there is none (or it was already woken). */
export function wakeWaiter(approvalId: string, status: WaitStatus): boolean {
  const w = waiters.get(approvalId);
  if (!w || w.settled) return false;
  w.settled = true;
  w.wake(status);
  return true;
}

/** True while an approval waiter is registered under this id (used to refuse a cross-kind `review_gate_response`). */
export function hasWaiter(approvalId: string): boolean {
  return waiters.has(approvalId);
}

/** Release one registration; the waiter is dropped only when the LAST concurrent gate for the id has finished. */
export function unregisterWaiter(approvalId: string): void {
  const w = waiters.get(approvalId);
  if (!w) return;
  w.refs -= 1;
  if (w.refs <= 0) waiters.delete(approvalId);
}

export function waiterCount(): number {
  return waiters.size;
}

export function clearAllWaiters(): void {
  waiters.clear();
}

/**
 * `readErrors` = status reads that failed during the wait, however it ended (each one kept waiting; never an allow).
 * `lastReadError` is the most recent failure, so the one per-wait report can carry its code (the caller never reads its message).
 */
export type WaitOutcome = { readErrors: number; lastReadError?: unknown } & (
  | { kind: "decided"; status: Exclude<WaitStatus, "pending"> }
  | { kind: "timeout" }
  | { kind: "aborted" }
);

export interface WaitDeps {
  approvalId: string;
  /** One indexed read of the row status; null (row not found) is treated as still pending. */
  read: () => Promise<WaitStatus | null>;
  signal: AbortSignal;
  /** Resolves when an in-process decide woke this waiter (a hint, confirmed by a read). */
  woken?: Promise<WaitStatus>;
  deadlineMs?: number;
  now?: () => number;
  sleep?: (ms: number) => Promise<void>;
  random?: () => number;
}

const realSleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

function jittered(baseMs: number, random: () => number): number {
  return Math.round(baseMs * (1 - JITTER + 2 * JITTER * random()));
}

/** One status read, given up on an abort ("aborted") or after `POLL_READ_DEADLINE_MS` (a throw with code `read_timeout`). */
async function boundedRead(read: WaitDeps["read"], aborted: Promise<"aborted">): Promise<WaitStatus | null | "aborted"> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const limit = new Promise<never>((_resolve, reject) => {
    timer = setTimeout(
      () => reject(Object.assign(new Error("approval status read timed out"), { code: "read_timeout" })),
      POLL_READ_DEADLINE_MS,
    );
  });
  try {
    return await Promise.race([read(), aborted, limit]);
  } finally {
    clearTimeout(timer);
  }
}

export async function waitForDecision(deps: WaitDeps): Promise<WaitOutcome> {
  const now = deps.now ?? Date.now;
  const sleep = deps.sleep ?? realSleep;
  const random = deps.random ?? Math.random;
  const deadline = now() + (deps.deadlineMs ?? DEFAULT_WAIT_MS);
  let wake = deps.woken;
  let reads = 0;
  let readErrors = 0;
  let lastReadError: unknown;

  // One abort listener for the whole wait (a listener per poll would pile up on the signal).
  const onAbort: { resolve: () => void } = { resolve: () => {} };
  const aborted = new Promise<"aborted">((resolve) => {
    onAbort.resolve = () => resolve("aborted");
  });
  deps.signal.addEventListener("abort", onAbort.resolve, { once: true });

  try {
    while (true) {
      if (deps.signal.aborted) return { kind: "aborted", readErrors, lastReadError };

      if (reads < MAX_POLL_READS) {
        reads += 1;
        try {
          const s = await boundedRead(deps.read, aborted);
          if (s === "aborted") return { kind: "aborted", readErrors, lastReadError };
          if (s && s !== "pending") return { kind: "decided", status: s, readErrors, lastReadError };
        } catch (err) {
          // Transient read error: keep waiting until the deadline. Never an allow. Counted, and reported once per wait
          // (with the last error, so its code is not lost).
          readErrors += 1;
          lastReadError = err;
        }
      }

      const remaining = deadline - now();
      if (remaining <= 0 || reads >= MAX_POLL_READS) return { kind: "timeout", readErrors, lastReadError };

      const nap = Math.min(jittered(reads <= POLL_FAST_READS ? POLL_INTERVAL_MS : POLL_SLOW_INTERVAL_MS, random), remaining);
      const racers: Array<Promise<"slept" | "woken" | "aborted">> = [sleep(nap).then(() => "slept" as const), aborted];
      if (wake) racers.push(wake.then(() => "woken" as const));
      const r = await Promise.race(racers);
      if (r === "aborted" || deps.signal.aborted) return { kind: "aborted", readErrors, lastReadError };
      // The hint is consumed once: a resolved promise must not turn the loop into a hot database poll.
      if (r === "woken") wake = undefined;
    }
  } finally {
    deps.signal.removeEventListener("abort", onAbort.resolve);
  }
}
