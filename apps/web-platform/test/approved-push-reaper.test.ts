/**
 * #14597, Guard 2 (APR1-APR4): what an approved push left behind goes after 30 minutes, a directory that a live run holds stays, and no
 * link is followed. Real file system under a temp root; every "is gone" assertion first shows that the entry existed.
 */
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";

const h = vi.hoisted(() => ({ report: vi.fn(), removals: [] as string[], removal: undefined as undefined | (() => Promise<void>) }));
/** The real removal; a test reads which paths it got, or replaces it. */
vi.mock("../server/approved-push-remove", async (importOriginal) => {
  const { removeTree } = await importOriginal<typeof import("../server/approved-push-remove")>();
  return {
    removeTree: (...a: Parameters<typeof removeTree>) => {
      h.removals.push(a[0]);
      return h.removal ? h.removal() : removeTree(...a);
    },
  };
});
vi.mock("@/server/observability", () => ({ reportSilentFallback: h.report }));

import {
  APPROVED_PUSH_REAPER_INTERVAL_MS,
  finishApprovedPushShutdown,
  runApprovedPushReaperOnce,
  startApprovedPushReaper,
  stopApprovedPushReaper,
} from "../server/approved-push-reaper";
import { APPROVED_PUSH_LIMITS, __resetApprovedPushRunsForTests, beginApprovedPushRun, beginApprovedPushShutdown } from "../server/approved-push-runs";

const WS = "abcdef01-2222-4333-8444-5555555555ab";
const RUN = (n: number) => `0f0e0d0c-1111-4222-8333-${String(n).padStart(12, "0")}`;
const MIN = 60_000;

let base: string;
let root: string;
let saved: string | undefined;
let lines: string[];

/** A directory entry of the push root whose own age is `minutes`. */
function seed(name: string, minutes: number): string {
  const dir = join(root, name);
  mkdirSync(join(dir, "push.git"), { recursive: true });
  writeFileSync(join(dir, "push.git", "HEAD"), "x");
  const at = new Date(Date.now() - minutes * MIN);
  utimesSync(dir, at, at);
  expect(existsSync(dir)).toBe(true);
  return dir;
}

beforeEach(() => {
  base = realpathSync(mkdtempSync(join(tmpdir(), "soleur-push-reaper-")));
  root = join(base, ".soleur-push");
  saved = process.env.WORKTREE_ROOT;
  process.env.WORKTREE_ROOT = base;
  __resetApprovedPushRunsForTests();
  h.report.mockClear();
  h.removals.length = 0;
  h.removal = undefined;
  lines = [];
  vi.spyOn(process.stdout, "write").mockImplementation((chunk) => {
    lines.push(String(chunk));
    return true;
  });
});
afterEach(() => {
  stopApprovedPushReaper();
  vi.useRealTimers();
  vi.restoreAllMocks();
  __resetApprovedPushRunsForTests();
  if (saved === undefined) delete process.env.WORKTREE_ROOT;
  else process.env.WORKTREE_ROOT = saved;
  rmSync(base, { recursive: true, force: true });
});

describe("one pass", () => {
  test("every stale entry goes (two of them), one that is 29 minutes old and one that is not ours stay; a removal is no event", async () => {
    const stale = [seed(`run-${WS}-${RUN(1)}`, 31), seed(`run-${WS}-${RUN(2)}`, 500)];
    const setAside = seed(`run-${WS}-${RUN(3)}.orphaned-1764633600000`, 31);
    const kept = [seed(`run-${WS}-${RUN(4)}`, 29), seed("other", 500)];
    await runApprovedPushReaperOnce();
    for (const p of [...stale, setAside]) expect(existsSync(p), p).toBe(false);
    for (const p of kept) expect(existsSync(p), p).toBe(true);
    expect(lines).toEqual(["approved_push_reaper removed=3 errors=0 held_stale=0 skipped=0 {}\n"]);
    expect(h.report).not.toHaveBeenCalled();
  });

  test("a directory whose run is registered stays however old it is, is counted, and raises the event without an id", async () => {
    const run = beginApprovedPushRun({ userId: "u", conversationId: "c", workspaceId: WS });
    const dir = seed(`run-${WS}-${run.id}`, 45);
    await runApprovedPushReaperOnce();
    expect(existsSync(dir)).toBe(true);
    expect(lines).toEqual(["approved_push_reaper removed=0 errors=0 held_stale=1 skipped=0 {}\n"]);
    expect(h.report).toHaveBeenCalledTimes(1);
    const [err, opts] = h.report.mock.calls[0]!;
    expect(err).toBeNull();
    expect(opts).toMatchObject({ feature: "approved-push-reaper", op: "approved-push-reaper-pass", extra: { removed: 0, errors: 0, held_stale: 1, skipped: 0 } });
    expect(JSON.stringify([opts, lines])).not.toMatch(new RegExp(`${WS}|${run.id}|${base}`));
    run.finish();
    await runApprovedPushReaperOnce();
    expect(existsSync(dir)).toBe(false);
  });

  test("a link is removed as a link: a run entry, a link inside a run, and the root itself", async () => {
    const outside = join(base, "outside");
    mkdirSync(join(outside, `run-${WS}-${RUN(9)}`), { recursive: true });
    writeFileSync(join(outside, "keep.txt"), "keep");
    const old = new Date(Date.now() - 45 * MIN);
    utimesSync(join(outside, `run-${WS}-${RUN(9)}`), old, old);

    const dir = seed(`run-${WS}-${RUN(1)}`, 31);
    symlinkSync(outside, join(dir, "inside"));
    utimesSync(dir, old, old);
    const link = join(root, `run-${WS}-${RUN(2)}`);
    symlinkSync(outside, link);
    const { lutimesSync } = await import("node:fs");
    lutimesSync(link, old, old);
    await runApprovedPushReaperOnce();
    expect(existsSync(dir)).toBe(false);
    expect(() => lstatSync(link)).toThrow(/ENOENT/);
    expect(readFileSync(join(outside, "keep.txt"), "utf8")).toBe("keep");

    rmSync(root, { recursive: true });
    symlinkSync(outside, root);
    await runApprovedPushReaperOnce();
    expect(() => lstatSync(root)).toThrow(/ENOENT/);
    expect(existsSync(join(outside, `run-${WS}-${RUN(9)}`))).toBe(true);
    expect(readFileSync(join(outside, "keep.txt"), "utf8")).toBe("keep");
  });

  test("no root yet is a clean pass; a root that is not a directory is an error with its errno in the event", async () => {
    await runApprovedPushReaperOnce();
    expect(lines.pop()).toBe("approved_push_reaper removed=0 errors=0 held_stale=0 skipped=0 {}\n");
    expect(h.report).not.toHaveBeenCalled();
    writeFileSync(root, "x");
    await runApprovedPushReaperOnce();
    expect(lines.pop()).toBe("approved_push_reaper removed=0 errors=1 held_stale=0 skipped=0 {}\n");
    expect(h.report.mock.calls[0]![1]).toMatchObject({ extra: { errors: 1, code: "ENOTDIR" } });
  });
});

describe("a removal that fails", () => {
  test.each(["EACCES", "ETIMEDOUT", "ENOENT"])("%s is counted and named in the event; ENOENT means that `rm` is missing", async (code) => {
    seed(`run-${WS}-${RUN(1)}`, 31);
    h.removal = async () => {
      throw Object.assign(new Error("x"), { code });
    };
    await runApprovedPushReaperOnce();
    expect(h.report.mock.calls[0]![1]).toMatchObject({ extra: { removed: 0, errors: 1, code } });
  });
});

describe("the timer", () => {
  test("one pass at start, one every 15 minutes; a second start is a no-op; stop ends it", async () => {
    vi.useFakeTimers({ toFake: ["setInterval", "clearInterval"] });
    const pass = vi.fn(async () => {});
    startApprovedPushReaper(pass);
    startApprovedPushReaper(pass);
    expect(pass).toHaveBeenCalledTimes(1);
    await Promise.resolve();
    await Promise.resolve();
    expect(APPROVED_PUSH_REAPER_INTERVAL_MS).toBe(15 * MIN);
    vi.advanceTimersByTime(APPROVED_PUSH_REAPER_INTERVAL_MS);
    expect(pass).toHaveBeenCalledTimes(2);
    stopApprovedPushReaper();
    vi.advanceTimersByTime(3 * APPROVED_PUSH_REAPER_INTERVAL_MS);
    expect(pass).toHaveBeenCalledTimes(2);
  });

  test("a tick during a pass is skipped and printed; the second skip in a row raises the event, the first does not", async () => {
    vi.useFakeTimers({ toFake: ["setInterval", "clearInterval"] });
    let done!: () => void;
    const pass = vi.fn(() => new Promise<void>((r) => (done = r)));
    startApprovedPushReaper(pass);
    vi.advanceTimersByTime(APPROVED_PUSH_REAPER_INTERVAL_MS);
    expect(pass).toHaveBeenCalledTimes(1);
    expect(lines).toEqual(["approved_push_reaper removed=0 errors=0 held_stale=0 skipped=1 {}\n"]);
    expect(h.report).not.toHaveBeenCalled();
    vi.advanceTimersByTime(APPROVED_PUSH_REAPER_INTERVAL_MS);
    expect(h.report).toHaveBeenCalledTimes(1);
    expect(h.report.mock.calls[0]![1]).toMatchObject({ extra: { skipped: 2 } });
    done();
    await new Promise((r) => setImmediate(r));
    vi.advanceTimersByTime(APPROVED_PUSH_REAPER_INTERVAL_MS);
    expect(pass).toHaveBeenCalledTimes(2);
  });

  test("the longest possible run is shorter than the age limit", () => {
    // Queue, preparation, token, push and the waits for killed children.
    const { queueMs, prepareMs, mintMs, pushMs, killWaitMs } = APPROVED_PUSH_LIMITS;
    expect(queueMs + prepareMs + mintMs + pushMs + 2 * killWaitMs).toBeLessThan(30 * MIN);
    expect(prepareMs + mintMs + pushMs).toBe(7 * MIN); // the longest life of a copy, as the Article 30 register states it
  });
});

test("a directory that its run removed after the listing is no failure", async () => {
  const all = [seed(`run-${WS}-${RUN(1)}`, 31), seed(`run-${WS}-${RUN(2)}`, 31)];
  h.removal = async () => {
    for (const dir of all) rmSync(dir, { recursive: true, force: true });
  };
  await runApprovedPushReaperOnce();
  expect(h.removals).toHaveLength(1);
  expect(lines.join("")).toContain("removed=1 errors=0 ");
  expect(h.report).not.toHaveBeenCalled();
});

describe("shutdown", () => {
  test("waits for a run that is ending, and removes the directory of one that does not settle in time", async () => {
    const ending = beginApprovedPushRun({ userId: "u1", conversationId: "c1", workspaceId: WS });
    const stuck = beginApprovedPushRun({ userId: "u2", conversationId: "c2", workspaceId: WS.replace("ab", "ac") });
    stuck.markPushStarted();
    const dir = seed(`run-${stuck.workspaceId}-${stuck.id}`, 0);
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    ending.signal.addEventListener("abort", () => setTimeout(() => ending.finish(), 20));
    beginApprovedPushShutdown();
    const done = finishApprovedPushShutdown(400);
    await vi.advanceTimersByTimeAsync(399);
    expect(h.removals).toEqual([]); // one run has ended, and it still waits for the other
    await vi.advanceTimersByTimeAsync(1);
    expect(h.removals).toEqual([dir]);
    vi.useRealTimers();
    await done;
    expect(existsSync(dir)).toBe(false);
  });

  test("a removal that hangs holds the shutdown for one more limit, and no longer", async () => {
    const stuck = beginApprovedPushRun({ userId: "u1", conversationId: "c1", workspaceId: WS });
    stuck.markPushStarted();
    seed(`run-${WS}-${stuck.id}`, 0);
    h.removal = () => new Promise(() => {});
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    beginApprovedPushShutdown();
    let done = false;
    const p = finishApprovedPushShutdown(400).then(() => (done = true));
    await vi.advanceTimersByTimeAsync(799);
    expect([h.removals.length, done]).toEqual([1, false]);
    await vi.advanceTimersByTimeAsync(1);
    expect(done).toBe(true);
    await p;
  });

  test("returns as soon as the last run has ended", async () => {
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    const run = beginApprovedPushRun({ userId: "u1", conversationId: "c1", workspaceId: WS });
    run.signal.addEventListener("abort", () => setTimeout(() => run.finish(), 20));
    beginApprovedPushShutdown();
    let done = false;
    const p = finishApprovedPushShutdown(400).then(() => (done = true));
    await vi.advanceTimersByTimeAsync(19);
    expect(done).toBe(false);
    await vi.advanceTimersByTimeAsync(1);
    expect(done).toBe(true);
    await p;
  });

  test("returns at once without a run", async () => {
    vi.useFakeTimers(); // nothing moves the clock: a wait would never end
    await finishApprovedPushShutdown(5_000);
    expect(vi.getTimerCount()).toBe(0);
  });
});
