/** The load behind the memory rows of the egress chain measurement is really at once, and an unread peak is no pass (#14436). */
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { MAX_CONCURRENT_EGRESS_CHAINS } from "@/server/egress-chain";

import { burstProblems, chainBudgetKb, CHAINS_AT_ONCE, createHold, HELD_BODIES, HELD_BODY_BYTES, HOLD_LIMIT_MS, peakProblems } from "./egress-chain/held-burst.mjs";

beforeEach(() => void vi.useFakeTimers());
afterEach(() => void vi.useRealTimers());

/** Sends `count` bodies, waiting `gapMs` after each, and gives the row's verdict on them. */
function burst({ count = HELD_BODIES, bytes = HELD_BODY_BYTES, gapMs = 0, want = HELD_BODIES } = {}) {
  const answered: number[] = [];
  const whileFull = vi.fn(() => expect(answered).toEqual([]));
  const hold = createHold({ want, whileFull });
  for (let i = 0; i < count; i++) {
    hold.arrive(bytes, () => void answered.push(i));
    vi.advanceTimersByTime(gapMs);
  }
  vi.advanceTimersByTime(HOLD_LIMIT_MS + 1_000);
  const result = hold.result();
  return { answered, whileFull, result, problems: burstProblems({ sent: count, statuses: answered.map(() => 200), hold: result }) };
}

describe("a burst of held bodies", () => {
  it("fills the 32 MiB of kept copies with eleven bodies, the last one included", () => {
    expect(HELD_BODIES).toBe(11);
    expect(HELD_BODY_BYTES).toBe(3_050_402);
    expect(HELD_BODIES * HELD_BODY_BYTES).toBeLessThanOrEqual(32 * 1024 * 1024);
  });

  it("answers nobody until the last body is in, and reads the memory before it answers", () => {
    const b = burst();
    expect(b.problems).toEqual([]);
    expect(b.whileFull).toHaveBeenCalledTimes(1);
    expect(b.answered).toHaveLength(11);
    expect(b.result).toEqual({ arrived: 11, smallestBody: HELD_BODY_BYTES, heldAtOnce: 11, released: "all-arrived", notHeld: 0 });
  });

  it("accepts twelve bodies", () => {
    expect(burst({ count: 12, want: 12 }).problems).toEqual([]);
    expect(burst({ count: 12 }).problems).toEqual([]);
  });

  it.each([
    ["ten bodies", { count: 10 }, "held 10 of 11"],
    ["ten bodies and an upstream that waits for ten", { count: 10, want: 10 }, "sent 10 bodies, fewer than 11"],
    ["one after the other", { gapMs: HOLD_LIMIT_MS + 1 }, "held 1 of 11"],
    ["an upstream that answers before the last one is in", { want: 5, gapMs: 1_000 }, "held 5 of 11"],
    ["bodies of 1 MiB", { bytes: 1024 * 1024 }, "a body of 1048576 bytes, not 3050402"],
  ])("refuses %s", (_name, o, problem) => {
    expect(burst(o).problems).toContain(problem);
  });

  it("refuses a body that never arrived and one that got another answer", () => {
    const hold = { arrived: 11, smallestBody: HELD_BODY_BYTES, heldAtOnce: 11, released: "all-arrived" as const, notHeld: 0 };
    expect(burstProblems({ sent: 12, statuses: Array(12).fill(200), hold })).toEqual(["11 of 12 bodies arrived"]);
    expect(burstProblems({ sent: 11, statuses: [...Array(10).fill(200), 502], hold })).toHaveLength(1);
    expect(burstProblems({ sent: 11, statuses: Array(10).fill(200), hold })).toHaveLength(1);
  });
});

describe("the peaks against the budget", () => {
  it("adds them up", () => {
    expect(peakProblems({ hook: 100, injector: 156 }, 256)).toEqual([]);
    expect(peakProblems({ hook: 100, injector: 157 }, 256)).toEqual(["257 kB is over the budget of 256 kB"]);
  });
  it("does not read a missing peak as zero", () => {
    expect(peakProblems({ hook: 0, injector: 1 }, 256)).toEqual(["no peak read for hook"]);
    expect(peakProblems({ hook: 1, injector: Number.NaN }, 256)).toEqual(["no peak read for injector"]);
  });
});

describe("one chain's memory budget (R16, #14436)", () => {
  it("is the container's rest divided by the number of chains the server allows, and the scripts use the same number", () => {
    expect(CHAINS_AT_ONCE).toBe(MAX_CONCURRENT_EGRESS_CHAINS);
    expect(chainBudgetKb(MAX_CONCURRENT_EGRESS_CHAINS)).toBe(512 * 1024);
    expect(chainBudgetKb(4)).toBe(256 * 1024);
  });

  it("both rows and the container run take it from there, never as a number of their own", () => {
    const read = (f: string) => readFileSync(join(__dirname, "egress-chain", f), "utf8");
    expect(read("session-rows.ts")).toMatch(/^const RSS_BUDGET_KB = chainBudgetKb\(MAX_CONCURRENT_EGRESS_CHAINS\);$/m);
    expect(read("premise-probe.mjs")).toMatch(/^ {2}const budgetKb = chainBudgetKb\(CHAINS_AT_ONCE\) \/ 2;$/m);
    expect(read("memory-peak-container.mjs")).toMatch(/^const HARNESS_CAP_BOUND = CHAINS_AT_ONCE;$/m);
  });
});
