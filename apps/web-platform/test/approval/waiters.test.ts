import { afterEach, describe, expect, it, vi } from "vitest";
import {
  DEFAULT_WAIT_MS,
  MAX_POLL_READS,
  POLL_FAST_READS,
  POLL_INTERVAL_MS,
  POLL_READ_DEADLINE_MS,
  POLL_SLOW_INTERVAL_MS,
  clearAllWaiters,
  registerWaiter,
  unregisterWaiter,
  waiterCount,
  wakeWaiter,
  waitForDecision,
  type WaitStatus,
} from "@/server/approval/waiters";
import { APPROVAL_ID } from "./fixtures";

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  clearAllWaiters();
});

type Reader = () => Promise<WaitStatus | null>;
const run = (over: Partial<Parameters<typeof waitForDecision>[0]> & { read: Reader }) => {
  let now = 0;
  const sleeps: number[] = [];
  const p = waitForDecision({
    approvalId: APPROVAL_ID,
    signal: new AbortController().signal,
    now: () => now,
    sleep: async (ms) => {
      sleeps.push(ms);
      now += ms;
    },
    random: () => 0.5,
    ...over,
  });
  return { p, sleeps, advance: (ms: number) => (now += ms) };
};

describe("registry", () => {
  it("registers, wakes once and unregisters a waiter keyed by approval id", async () => {
    const w = registerWaiter(APPROVAL_ID);
    expect(waiterCount()).toBe(1);
    expect(wakeWaiter(APPROVAL_ID, "approved")).toBe(true);
    await expect(w.woken).resolves.toBe("approved");
    expect(wakeWaiter(APPROVAL_ID, "approved")).toBe(false);
    unregisterWaiter(APPROVAL_ID);
    expect(waiterCount()).toBe(0);
  });

  it("is refcounted: two concurrent gates share one waiter and the first to finish does not drop it", async () => {
    const a = registerWaiter(APPROVAL_ID);
    const b = registerWaiter(APPROVAL_ID);
    expect(b.woken).toBe(a.woken);
    expect(waiterCount()).toBe(1);
    unregisterWaiter(APPROVAL_ID);
    expect(waiterCount()).toBe(1); // the second gate is still waiting
    expect(wakeWaiter(APPROVAL_ID, "approved")).toBe(true);
    await expect(b.woken).resolves.toBe("approved");
    unregisterWaiter(APPROVAL_ID);
    expect(waiterCount()).toBe(0);
  });

  // #14596: the decide route and the socket server are two bundles in one process, so each has its own copy of this module.
  it("a second copy of the module shares the registry: it wakes, sees and releases a waiter registered through the first", async () => {
    const w = registerWaiter(APPROVAL_ID);
    vi.resetModules();
    const copy = await import("@/server/approval/waiters");
    expect(copy.wakeWaiter).not.toBe(wakeWaiter);
    expect(copy.hasWaiter(APPROVAL_ID)).toBe(true);
    expect(copy.wakeWaiter(APPROVAL_ID, "approved")).toBe(true);
    await expect(w.woken).resolves.toBe("approved");
    copy.unregisterWaiter(APPROVAL_ID);
    expect(waiterCount()).toBe(0);
  });

  it("an extra unregister is harmless", () => {
    unregisterWaiter(APPROVAL_ID);
    registerWaiter(APPROVAL_ID);
    unregisterWaiter(APPROVAL_ID);
    unregisterWaiter(APPROVAL_ID);
    expect(waiterCount()).toBe(0);
  });

  it("waking an id that has no waiter on this host is a no-op (the poll covers the other host)", () => {
    expect(wakeWaiter("11111111-1111-1111-1111-111111111111", "rejected")).toBe(false);
  });

  it("is a separate namespace: a review-gate id can never wake an approval waiter", () => {
    registerWaiter(APPROVAL_ID);
    expect(wakeWaiter("review-gate-id", "approved")).toBe(false);
    expect(waiterCount()).toBe(1);
  });
});

describe("waitForDecision", () => {
  it("returns the decided status as soon as a read shows it", async () => {
    const reads = ["pending", "pending", "approved"] as WaitStatus[];
    const { p } = run({ read: async () => reads.shift() ?? "approved" });
    expect(await p).toEqual({ kind: "decided", status: "approved", readErrors: 0 });
  });

  it("a rejected row is returned as rejected, never as approved", async () => {
    const { p } = run({ read: async () => "rejected" });
    expect(await p).toEqual({ kind: "decided", status: "rejected", readErrors: 0 });
  });

  it("an expired or consumed row ends the wait without an allow", async () => {
    for (const s of ["expired", "consumed"] as WaitStatus[]) {
      const { p } = run({ read: async () => s });
      expect(await p).toEqual({ kind: "decided", status: s, readErrors: 0 });
    }
  });

  it("times out undecided after the deadline and leaves the verdict to the caller (row stays pending)", async () => {
    const { p, sleeps } = run({ read: async () => "pending" });
    expect(await p).toEqual({ kind: "timeout", readErrors: 0 });
    const total = sleeps.reduce((a, b) => a + b, 0);
    expect(total).toBeGreaterThanOrEqual(DEFAULT_WAIT_MS - POLL_INTERVAL_MS);
  });

  it("reads at most MAX_POLL_READS times", async () => {
    const read = vi.fn<Reader>(async () => "pending");
    const { p } = run({ read });
    await p;
    expect(read.mock.calls.length).toBeLessThanOrEqual(MAX_POLL_READS);
    expect(read.mock.calls.length).toBeGreaterThan(1);
  });

  it("a transient read error continues until the deadline and never allows", async () => {
    const read = vi.fn<Reader>(async () => {
      throw new Error("db down");
    });
    const { p } = run({ read });
    const outcome = await p;
    expect(outcome.kind).toBe("timeout");
    expect(read.mock.calls.length).toBeGreaterThan(1);
    // Every failed poll is counted and handed to the caller, which reports ONE op per wait with the count.
    expect(outcome).toMatchObject({ kind: "timeout", readErrors: read.mock.calls.length });
  });

  it("the last read error is kept on the outcome so the one per-wait report can carry its code", async () => {
    const boom = Object.assign(new Error("db down"), { code: "57014" });
    const { p } = run({
      read: async () => {
        throw boom;
      },
    });
    const outcome = await p;
    expect(outcome.kind).toBe("timeout");
    expect((outcome as { lastReadError?: unknown }).lastReadError).toBe(boom);
  });

  it("read errors are also counted on an abort, and a clean wait counts none", async () => {
    const ac = new AbortController();
    let n = 0;
    const { p } = run({
      read: async () => {
        n += 1;
        throw new Error("db down");
      },
      signal: ac.signal,
      sleep: async () => {
        if (n >= 2) ac.abort();
      },
    });
    expect(await p).toMatchObject({ kind: "aborted", readErrors: 2 });
    const clean = run({ read: async () => "pending" });
    expect(await clean.p).toMatchObject({ kind: "timeout", readErrors: 0 });
  });

  it("a read error followed by a decision still returns the decision", async () => {
    let n = 0;
    const { p } = run({
      read: async () => {
        if (n++ === 0) throw new Error("blip");
        return "approved";
      },
    });
    expect(await p).toEqual({ kind: "decided", status: "approved", readErrors: 1, lastReadError: new Error("blip") });
  });

  it("checks the signal first: an already aborted signal does not read at all", async () => {
    const ac = new AbortController();
    ac.abort();
    const read = vi.fn<Reader>(async () => "approved");
    const { p } = run({ read, signal: ac.signal });
    expect(await p).toEqual({ kind: "aborted", readErrors: 0 });
    expect(read).not.toHaveBeenCalled();
  });

  it("an abort during the sleep ends the wait as aborted, not as a decision", async () => {
    const ac = new AbortController();
    const { p } = run({
      read: async () => "pending",
      signal: ac.signal,
      sleep: async () => {
        ac.abort();
      },
    });
    expect(await p).toEqual({ kind: "aborted", readErrors: 0 });
  });

  it("an in-memory wake on this host short-circuits the sleep and is confirmed by one database read", async () => {
    const reads: WaitStatus[] = ["pending", "approved"];
    const read = vi.fn<Reader>(async () => reads.shift() ?? "approved");
    const w = registerWaiter(APPROVAL_ID);
    const { p } = run({
      read,
      woken: w.woken,
      sleep: (ms) => new Promise((r) => setTimeout(r, ms)),
    });
    setTimeout(() => wakeWaiter(APPROVAL_ID, "approved"), 5);
    expect(await p).toEqual({ kind: "decided", status: "approved", readErrors: 0 });
    expect(read).toHaveBeenCalledTimes(2);
  });

  it("the wake is a hint only: a woken 'approved' with a database row still pending is not an allow", async () => {
    const w = registerWaiter(APPROVAL_ID);
    wakeWaiter(APPROVAL_ID, "approved");
    const { p } = run({ read: async () => "pending", woken: w.woken });
    expect(await p).toEqual({ kind: "timeout", readErrors: 0 });
  });

  it("jitters each of the two poll intervals within +-20% of its base", async () => {
    for (const [rnd, factor] of [[0, 0.8], [1, 1.2]] as const) {
      const { p, sleeps } = run({ read: async () => "pending", random: () => rnd });
      await p;
      const whole = sleeps.slice(0, -1); // the last nap is cut to the deadline
      expect(whole.length).toBeGreaterThan(POLL_FAST_READS);
      expect(new Set(whole.slice(0, POLL_FAST_READS))).toEqual(new Set([POLL_INTERVAL_MS * factor]));
      expect(new Set(whole.slice(POLL_FAST_READS))).toEqual(new Set([POLL_SLOW_INTERVAL_MS * factor]));
    }
  });

  it("naps 1 to 12 use the 5 s base and nap 13 onwards the 10 s base", async () => {
    const { p, sleeps } = run({ read: async () => "pending" });
    await p;
    expect(sleeps.slice(0, 14)).toEqual([...Array(12).fill(5_000), 10_000, 10_000]);
  });

  it("the production defaults (no injected clock, sleep or jitter): a full wait at minimum jitter ends at the deadline with 45 reads", async () => {
    vi.useFakeTimers();
    vi.spyOn(Math, "random").mockReturnValue(0);
    const read = vi.fn<Reader>(async () => "pending");
    let outcome: unknown;
    void waitForDecision({ approvalId: APPROVAL_ID, signal: new AbortController().signal, read }).then((o) => (outcome = o));
    await vi.advanceTimersByTimeAsync(DEFAULT_WAIT_MS - 1);
    expect(outcome).toBeUndefined();
    await vi.advanceTimersByTimeAsync(1);
    expect(outcome).toMatchObject({ kind: "timeout", readErrors: 0 });
    expect(read).toHaveBeenCalledTimes(45);
    expect(45).toBeLessThan(MAX_POLL_READS);
    expect(vi.getTimerCount()).toBe(0); // every per-read timer was cleared
  });

  it("a read that never settles ends as aborted as soon as the signal aborts", async () => {
    const ac = new AbortController();
    const { p } = run({ read: () => new Promise(() => {}), signal: ac.signal });
    setTimeout(() => ac.abort(), 5);
    expect(await p).toEqual({ kind: "aborted", readErrors: 0 });
  }, 2_000);

  it("a read that never settles counts as a read error after 5 s and the wait still ends at the deadline", async () => {
    vi.useFakeTimers();
    let outcome: unknown;
    void waitForDecision({ approvalId: APPROVAL_ID, signal: new AbortController().signal, read: () => new Promise(() => {}) }).then((o) => (outcome = o));
    await vi.advanceTimersByTimeAsync(DEFAULT_WAIT_MS + POLL_READ_DEADLINE_MS);
    expect(POLL_READ_DEADLINE_MS).toBe(5_000);
    expect(outcome).toMatchObject({ kind: "timeout", lastReadError: { code: "read_timeout" } });
    expect((outcome as { readErrors: number }).readErrors).toBeGreaterThan(0);
  });

  it("an 'approved' that arrives after its read was given up releases nothing", async () => {
    vi.useFakeTimers();
    let n = 0;
    const read: Reader = () => (n++ === 0 ? new Promise((r) => setTimeout(() => r("approved"), POLL_READ_DEADLINE_MS + 1)) : Promise.resolve("pending"));
    let outcome: unknown;
    void waitForDecision({ approvalId: APPROVAL_ID, signal: new AbortController().signal, read }).then((o) => (outcome = o));
    await vi.advanceTimersByTimeAsync(DEFAULT_WAIT_MS + POLL_READ_DEADLINE_MS);
    expect(outcome).toMatchObject({ kind: "timeout", readErrors: 1 });
  });
});
