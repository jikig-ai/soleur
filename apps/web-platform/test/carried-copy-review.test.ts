import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  type CarriedCopyReviewDeps,
  defaultCarriedCopyReviewDeps,
  reviewCarriedCopies,
  startCarriedCopyReview,
} from "@/server/carried-copy-review";
import { workspaceErasureTombstoneName } from "@/server/git-data-markers";
import { idHashPrefix, type Rpc } from "@/server/workspace-tree-erasure-ledger";

const A = "aaaaaaaa-0000-4000-8000-00000000000a";
const B = "bbbbbbbb-0000-4000-8000-00000000000b";
const NOW = Date.parse("2026-12-30T00:00:00Z");
const DAY = 24 * 60 * 60_000;

let base = "";
let root = "";
const HOST = "web-3";
let gone: unknown = false;
const report = vi.fn();
const reasons = () => report.mock.calls.map((c) => (c[1] as { tags: { reason: string } }).tags.reason);
const markers = (id: string) => join(root, ".soleur-markers", id);
function carry(id: string, ...names: string[]): void {
  mkdirSync(join(root, id), { recursive: true });
  writeFileSync(join(root, id, "file"), "work\n");
  mkdirSync(markers(id), { recursive: true });
  for (const n of names) writeFileSync(join(markers(id), n), "");
}
const used = (id: string, daysAgo: number) => {
  writeFileSync(join(markers(id), "last-session"), "");
  utimesSync(join(markers(id), "last-session"), (NOW - daysAgo * DAY) / 1000, (NOW - daysAgo * DAY) / 1000);
};
const rpc: Rpc = { rpc: async () => ({ data: gone, error: null }) } as unknown as Rpc;
const deps = (over: Partial<CarriedCopyReviewDeps> = {}): CarriedCopyReviewDeps => ({
  ...defaultCarriedCopyReviewDeps(),
  identity: () => ({ id: HOST, source: "web-host-key" }),
  now: () => NOW,
  service: () => rpc,
  paused: async () => ({ value: false, answered: true }),
  rootProof: () => ({ ok: true }),
  report,
  ...over,
});
const review = (over: Partial<CarriedCopyReviewDeps> = {}, alerted = new Map<string, number>()) =>
  reviewCarriedCopies(deps(over), alerted);

beforeEach(() => {
  report.mockClear();
  gone = false;
  base = mkdtempSync(join(tmpdir(), "carried-review-"));
  root = join(base, "worktrees");
  mkdirSync(join(root, ".soleur-markers"), { recursive: true });
  mkdirSync(join(base, "workspaces"));
  vi.stubEnv("WORKTREE_ROOT", root);
  vi.stubEnv("WORKSPACES_ROOT", join(base, "workspaces"));
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.useRealTimers();
  chmodSync(base, 0o700);
  rmSync(base, { recursive: true, force: true });
});

describe("the 30-day review", () => {
  it.each<[string, string[], number | null, boolean]>([
    ["carried 31 days ago, never used since", ["carried-20261129T000000Z"], null, true],
    ["carried 30 days ago", ["carried-20261130T000000Z"], null, false],
    ["carried long ago, used 29 days ago", ["carried-20260101T000000Z"], 29, false],
    ["carried long ago, used 31 days ago", ["carried-20260101T000000Z"], 31, true],
    ["last used before it was carried", ["carried-20261220T000000Z"], 40, false],
    ["two dates: the first counts", ["carried-20261220T000000Z", "carried-20261101T000000Z"], null, true],
    ["a date that cannot be read", ["carried-yesterday"], 1, true],
    ["a date that does not exist", ["carried-20261399T000000Z"], null, true],
    ["never carried, not used for a year", ["overlay-pending-x"], 365, false],
  ])("%s", async (_name, names, usedDaysAgo, alerts) => {
    carry(A, ...names);
    if (usedDaysAgo !== null) used(A, usedDaysAgo);
    await review();
    expect(reasons()).toEqual(alerts ? ["carried_copy_overdue"] : []);
  });

  it("the last use cannot be read: the first-carried date decides", async () => {
    carry(A, "carried-20261129T000000Z");
    symlinkSync("last-session", join(markers(A), "last-session"));
    await review();
    expect(reasons()).toEqual(["carried_copy_overdue"]);
  });

  it("the copy is gone, or the name is no workspace id: nothing", async () => {
    carry(A, "carried-20260101T000000Z");
    rmSync(join(root, A), { recursive: true });
    carry("notes", "carried-20260101T000000Z");
    await review();
    expect(report).not.toHaveBeenCalled();
  });

  it("a marker folder that cannot be read: not finished, no owner is asked about, and the other copies are still reviewed", async () => {
    writeFileSync(markers(A), "");
    carry(B, "carried-20260101T000000Z");
    const service = vi.fn(() => rpc);
    expect(await review({ service })).toBe(false);
    mkdirSync(join(root, A));
    expect(await review({ service })).toBe(false);
    expect(service).toHaveBeenCalledTimes(2);
    expect(reasons()).toEqual(["carried_copy_overdue", "carried_copy_overdue"]);
  });
});

it("an alert names the workspace only by the prefix of its keyed hash", async () => {
  carry(A, "carried-20260101T000000Z", "carry-stranded");
  await review();
  expect(reasons()).toEqual(["carry_stranded", "carried_copy_overdue"]);
  for (const [err, event] of report.mock.calls) {
    expect(err).toBeNull();
    expect(event).toMatchObject({ feature: "workspaces-luks", op: "workspaces-luks-drift" });
    expect(Object.keys(event.tags).sort()).toEqual(["host", "reason"]);
    expect(event.extra).toEqual({ reason: event.tags.reason, host: HOST, workspaceIdHashPrefix: idHashPrefix(A) });
  }
  const sent = JSON.stringify(report.mock.calls);
  for (const secret of [A, root, workspaceErasureTombstoneName(A).slice(0, 8)]) expect(sent).not.toContain(secret);
});

it("a copy that could not be moved alerts although this generation holds no copy of it", async () => {
  mkdirSync(markers(A));
  writeFileSync(join(markers(A), "carry-stranded"), "");
  await review();
  expect(reasons()).toEqual(["carry_stranded"]);
});

it("the same alert repeats at most daily; a second copy has its own", async () => {
  carry(A, "carried-20260101T000000Z");
  const alerted = new Map<string, number>();
  await review({}, alerted);
  carry(B, "carried-20260101T000000Z");
  await review({ now: () => NOW + DAY - 1 }, alerted);
  expect(report).toHaveBeenCalledTimes(2);
  await review({ now: () => NOW + DAY }, alerted);
  expect(report).toHaveBeenCalledTimes(3);
});

describe("the owner is gone", () => {
  // Also the property of task 1b.11: a copy that a redeploy moved is where the erasure looks for it.
  it("the carried copy, its markers and nothing else are erased, and the next redeploy is told", async () => {
    carry(A, "carried-20261220T000000Z");
    gone = true;
    await review();
    expect(existsSync(join(root, A))).toBe(false);
    expect(existsSync(markers(A))).toBe(false);
    expect(existsSync(join(root, ".soleur-markers", ".erased", workspaceErasureTombstoneName(A)))).toBe(true);
    expect(report).not.toHaveBeenCalled();
  });

  it("only carried copies are asked about", async () => {
    carry(A);
    gone = true;
    await review();
    expect(existsSync(join(root, A, "file"))).toBe(true);
  });

  it.each<[string, Partial<CarriedCopyReviewDeps>, unknown, boolean]>([
    ["erasures are paused", { paused: async () => ({ value: true, answered: true }) }, true, true],
    ["the owner is there", {}, false, true],
    ["the pause flag does not answer", { paused: async () => ({ value: false, answered: false }) }, true, false],
    ["the volume is not proven", { rootProof: () => ({ ok: false, reason: "workspaces_root_not_dir" }) }, true, false],
    ["there is no database client", { service: () => { throw new Error("x"); } }, true, false],
    ["the database does not answer", { service: () => ({ rpc: async () => { throw new Error("x"); } }) as unknown as Rpc }, true, false],
  ])("nothing is erased when %s", async (_name, over, answer, finished) => {
    carry(A, "carried-20261220T000000Z");
    gone = answer;
    expect(await review(over)).toBe(finished);
    expect(existsSync(join(root, A, "file"))).toBe(true);
    expect(report).not.toHaveBeenCalled();
  });

  it("an erasure that fails alerts", async () => {
    carry(A, "carried-20261220T000000Z");
    gone = true;
    const reap = async () => {
      throw new Error("busy");
    };
    await review({ reapDeps: { ...defaultCarriedCopyReviewDeps().reapDeps, reap } });
    expect(reasons()).toEqual(["carried_copy_not_erased"]);
  });
});

it("does nothing on a process that is not a known web host, such as the deploy's canary", async () => {
  carry(A, "carried-20260101T000000Z", "carry-stranded");
  await review({ identity: () => ({ id: HOST, source: "key-absent" }) });
  await review({ identity: () => ({ id: "laptop", source: "web-host-key" }) });
  expect(report).not.toHaveBeenCalled();
});

describe("a review that cannot finish", () => {
  const HOURS = 60 * 60_000;
  const unfinished = () => reasons().filter((reason) => reason === "carry_review_unfinished").length;

  it("looks again after 10 minutes, alerts at the second pass in a row and then daily, without a workspace", async () => {
    vi.useFakeTimers();
    rmSync(join(root, ".soleur-markers"), { recursive: true });
    writeFileSync(join(root, ".soleur-markers"), "");
    const { stop } = startCarriedCopyReview(deps());
    await vi.advanceTimersByTimeAsync(9 * 60_000);
    expect(unfinished()).toBe(0);
    await vi.advanceTimersByTimeAsync(60_000);
    expect(unfinished()).toBe(1);
    expect(report.mock.calls[0]?.[1]).toMatchObject({ extra: { reason: "carry_review_unfinished", host: HOST } });
    expect(Object.keys((report.mock.calls[0]?.[1] as { extra: object }).extra).sort()).toEqual(["host", "reason"]);
    await vi.advanceTimersByTimeAsync(23 * HOURS);
    expect(unfinished()).toBe(1);
    await vi.advanceTimersByTimeAsync(HOURS);
    expect(unfinished()).toBe(2);
    stop();
  });

  it("alerts although the host's identity throws", async () => {
    vi.useFakeTimers();
    const identity = () => {
      throw new Error("x");
    };
    const { stop } = startCarriedCopyReview(deps({ identity }));
    await vi.advanceTimersByTimeAsync(10 * 60_000);
    expect(report.mock.calls[0]?.[1]).toMatchObject({ extra: { reason: "carry_review_unfinished", host: "unknown" } });
    stop();
  });

  it("does not look again once it is stopped", async () => {
    vi.useFakeTimers();
    const identity = vi.fn(() => {
      throw new Error("x");
    });
    const { stop } = startCarriedCopyReview(deps({ identity }));
    await vi.advanceTimersByTimeAsync(0);
    stop();
    await vi.advanceTimersByTimeAsync(12 * HOURS);
    expect(identity).toHaveBeenCalledTimes(1);
  });

  it("a pass that still runs is not joined by a second one, and does not look again once it is stopped", async () => {
    vi.useFakeTimers();
    carry(A, "carried-20261220T000000Z");
    let answer: (read: { value: boolean; answered: boolean }) => void = () => {};
    const paused = vi.fn(() => new Promise<{ value: boolean; answered: boolean }>((resolve) => { answer = resolve; }));
    const { stop } = startCarriedCopyReview(deps({ paused }));
    await vi.advanceTimersByTimeAsync(12 * HOURS);
    expect(paused).toHaveBeenCalledTimes(1);
    stop();
    answer({ value: false, answered: false });
    await vi.advanceTimersByTimeAsync(12 * HOURS);
    expect(paused).toHaveBeenCalledTimes(1);
  });

  it("a pass that finishes in between starts the count again", async () => {
    vi.useFakeTimers();
    carry(A, "carried-20261220T000000Z");
    const answers = [false, true, false, true];
    const paused = async () => ({ value: false, answered: answers.shift() ?? true });
    const { stop } = startCarriedCopyReview(deps({ paused }));
    await vi.advanceTimersByTimeAsync(18 * HOURS);
    expect(answers).toEqual([]);
    expect(unfinished()).toBe(0);
    stop();
  });

  it("one copy that fails does not end the review of the others", async () => {
    carry(A, "carried-20260101T000000Z");
    carry(B, "carried-20260101T000000Z");
    let calls = 0;
    const now = () => {
      calls += 1;
      if (calls === 1) throw new Error("x");
      return NOW;
    };
    expect(await review({ now })).toBe(false);
    expect(reasons()).toEqual(["carried_copy_overdue"]);
  });
});

it("runs at startup, then every 6 hours, until it is stopped", async () => {
  vi.useFakeTimers();
  const identity = vi.fn(() => ({ id: "x", source: "none" }));
  const { stop } = startCarriedCopyReview(deps({ identity }));
  expect(identity).toHaveBeenCalledTimes(1);
  await vi.advanceTimersByTimeAsync(6 * 60 * 60_000);
  expect(identity).toHaveBeenCalledTimes(2);
  stop();
  await vi.advanceTimersByTimeAsync(12 * 60 * 60_000);
  expect(identity).toHaveBeenCalledTimes(2);
});

it("the server starts it with its other per-host loops, and stops it", () => {
  const src = readFileSync(join(__dirname, "..", "server", "index.ts"), "utf8");
  const start = src.indexOf("  const carriedCopyReview = startCarriedCopyReview();\n");
  expect(start).toBeGreaterThan(src.indexOf("  const workspaceTreeOrphanSweep = startWorkspaceTreeOrphanSweep();\n"));
  expect(src.indexOf("\n    carriedCopyReview.stop();\n")).toBeGreaterThan(start);
});
