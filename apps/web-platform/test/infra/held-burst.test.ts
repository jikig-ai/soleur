/** The load behind the memory rows of the egress chain measurement is really at once, and an unread peak is no pass (#14436). */
import { readFileSync } from "node:fs";
import net from "node:net";
import { join } from "node:path";

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { stripComments } from "../approval/source-scan";
import { MAX_CONCURRENT_EGRESS_CHAINS } from "@/server/egress-chain";

import { freePorts, PORT_END, PORT_MIN } from "./egress-chain/free-ports.mjs";
import { collections, collectorCost } from "./egress-chain/gc-trace.mjs";
import { burstProblems, chainBudgetKb, CHAINS_AT_ONCE, CONTAINER_MIB, createHold, HELD_BODIES, HELD_BODY_BYTES, HOLD_LIMIT_MS, peakProblems } from "./egress-chain/held-burst.mjs";
import { exitCodeOf } from "./egress-chain/verdicts.mjs";

const APP = join(__dirname, "..", "..");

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
    expect(b.result).toEqual({ arrived: 11, smallestBody: HELD_BODY_BYTES, heldAtOnce: 11, released: "all-arrived" });
  });

  it("says when the last body is in, before it reads the memory", () => {
    const seen: string[] = [];
    const hold = createHold({ want: 2, whenFull: () => void seen.push("all in"), whileFull: () => void seen.push("read") });
    hold.arrive(1, () => void seen.push("answered"));
    expect(seen).toEqual([]);
    hold.arrive(1, () => void seen.push("answered"));
    expect(seen).toEqual(["all in"]);
    vi.advanceTimersByTime(HOLD_LIMIT_MS);
    expect(seen).toEqual(["all in", "read", "answered", "answered"]);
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
    const hold = { arrived: 11, smallestBody: HELD_BODY_BYTES, heldAtOnce: 11, released: "all-arrived" as const };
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

  it("follows the container's cap and the app's heap ceiling as the deploy sets them", () => {
    const deploy = readFileSync(join(APP, "infra", "ci-deploy.sh"), "utf8");
    const value = (name: string, unit: string) => Number(new RegExp(`^readonly ${name}="\\$\\{${name}:-(\\d+)${unit}\\}"$`, "m").exec(deploy)?.[1]);
    expect(CONTAINER_MIB).toBe(value("PROD_MEMORY_CAP", "m"));
    expect(chainBudgetKb(1)).toBe((CONTAINER_MIB - value("PROD_NODE_MAX_OLD_SPACE_MB", "")) * 1024);
    const workflow = readFileSync(join(APP, "..", "..", ".github", "workflows", "egress-chain-measure.yml"), "utf8");
    expect([...workflow.matchAll(/^\s*docker run .*--memory (\S+)/gm)].map((m) => m[1])).toEqual([`${CONTAINER_MIB}m`]);
  });

  it("both rows and the container run take it from there, never as a number of their own", () => {
    const read = (f: string) => stripComments(readFileSync(join(__dirname, "egress-chain", f), "utf8"), f);
    expect(read("session-rows.ts")).toMatch(/^const RSS_BUDGET_KB = chainBudgetKb\(MAX_CONCURRENT_EGRESS_CHAINS\);$/m);
    expect(read("premise-probe.mjs")).toMatch(/^ {2}const budgetKb = chainBudgetKb\(CHAINS_AT_ONCE\) \/ 2;$/m);
    const container = read("memory-peak-container.mjs");
    expect(container).toMatch(/^const HARNESS_CAP_BOUND = CHAINS_AT_ONCE;$/m);
    expect(container).toMatch(/^const R16_ALL_CHAINS_SHARE_MIB = chainBudgetKb\(1\) \/ 1024;$/m);
    expect(container).toMatch(/^ {4}const memoryOk = memoryPeakBytes < R16_ALL_CHAINS_SHARE_MIB \* 1024 \* 1024;$/m);
    expect(container).toMatch(/^ {4}const verdict = trafficOk && memoryOk \? "pass" : "fail";$/m);
    expect(container).not.toMatch(/(?<!headroom_)\b4096\b/);
  });
});

describe("the exit code of a row", () => {
  it.each([
    ["pass", true, 0], ["pass", false, 0], ["fail", false, 1], ["error", false, 2],
    ["skipped", false, 0], ["skipped", true, 1], ["inconclusive", true, 1],
    ["recorded", false, 1], ["failed", false, 1], [undefined, false, 1],
  ] as const)("%s, every row required: %s -> %i", (verdict, requireReal, code) => {
    expect(exitCodeOf(verdict, requireReal)).toBe(code);
  });

  it.each([
    // In two parts, so that the lint for environment gates does not take this text for a gate of this test.
    ["premise-probe.mjs", "process.env" + '.EGRESS_MEASURE_REQUIRE_REAL === "1"'],
    ["session-rows.ts", "requireReal()"],
  ])("%s returns the worst of them", (file, required) => {
    const source = stripComments(readFileSync(join(__dirname, "egress-chain", file), "utf8"), file);
    // Set to 0, raised once per row, returned: nothing else touches it.
    expect(source.match(/\bworst\b.*$/gm)).toEqual(["worst = 0;", `worst = Math.max(worst, exitCodeOf(r.verdict, ${required}));`, "worst;"]);
  });
});

describe("the collector's log", () => {
  const line = (n: number, cpu: string, live: number) => `gc ${n} @1.25s 3%: 0.10+2.3+0.04 ms clock, ${cpu} ms cpu, 40->44->${live} MB, 66 MB goal, 0 MB stacks, 0 MB globals, 16 P`;
  it("reads the live heap and the processor time of each collection, idle work apart, and nothing else in the log", () => {
    const seen = collections(["listening", line(1, "0.5+1.0/2.0/3.0+0.5", 30), "level=INFO msg=x", line(2, "1.0+0/4.0/0+1.0", 47)].join("\n"));
    expect(seen).toEqual([{ liveMb: 30, cpuMs: 4, idleMs: 3 }, { liveMb: 47, cpuMs: 6, idleMs: 0 }]);
    expect(collectorCost(seen, 1999.6)).toEqual({ collections: 2, cpuMs: 10, idleMs: 3, wallMs: 2000 });
  });
});

describe("the ports of the scripts", () => {
  it("come from production's range, each once", async () => {
    vi.useRealTimers();
    const chain = readFileSync(join(APP, "server", "egress-chain.ts"), "utf8");
    expect(chain).toMatch(/^const INJECTOR_PORT_MIN = 20_000;$/m);
    expect(chain).toMatch(/^const INJECTOR_PORT_END = 32_768;$/m);
    expect([PORT_MIN, PORT_END]).toEqual([20_000, 32_768]);
    const ports = [...(await freePorts(4)), ...(await freePorts(4))];
    expect(new Set(ports).size).toBe(8);
    for (const port of ports) expect(port >= PORT_MIN && port < PORT_END).toBe(true);
  });

  it("are not shared by two callers at the same time", async () => {
    // Outside the range, so that no other test in this process can have drawn them.
    const [same, own] = [PORT_END, PORT_END + 1];
    const caller = (...draws: number[]) => freePorts(1, () => draws.shift() ?? own, () => Promise.resolve(true));
    expect(await Promise.all([caller(same), caller(same, own)])).toEqual([[same], [own]]);
  });

  it("are never one that was handed out before, nor one that is taken", async () => {
    vi.useRealTimers();
    const [first, second] = await freePorts(2);
    const holder = net.createServer();
    const taken = await new Promise<number>((resolve) => holder.listen(0, "127.0.0.1", () => resolve((holder.address() as net.AddressInfo).port)));
    try {
      const draws = [first, taken, second, taken];
      const fresh = await freePorts(1, () => draws.shift() ?? 20_000 + Math.floor(Math.random() * 12_768));
      expect(draws).toEqual([]);
      expect([first, second, taken]).not.toContain(fresh[0]);
    } finally {
      await new Promise((resolve) => holder.close(resolve));
    }
  });
});
