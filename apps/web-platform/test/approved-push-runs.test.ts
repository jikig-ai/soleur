/**
 * #14597: the per-process registry of approved pushes: identity, queue, end events, promised bytes, shutdown. No fs, no git.
 */
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import {
  APPROVED_PUSH_LIMITS,
  ApprovedPushEndedError,
  ApprovedPushRefusal,
  __resetApprovedPushRunsForTests,
  beginApprovedPushRun,
  beginApprovedPushShutdown,
  endApprovedPushRuns,
  isApprovedPushRunLive,
  liveApprovedPushRuns,
  promisedApprovedPushBytes,
  waitForApprovedPushRuns,
  type ApprovedPushRun,
} from "../server/approved-push-runs";
import { abortAllSessionsForWorkspace, abortAllUserSessions } from "../server/agent-session-registry";
import { __resetReapGuardForTests, runExclusiveReap } from "../server/workspace-reap-guard";

const W = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const begin = (u: string, c: string, w: string) => beginApprovedPushRun({ userId: u, conversationId: c, workspaceId: w });
const settled = async (p: Promise<unknown>): Promise<"pending" | "ok" | "failed"> => {
  let s: "pending" | "ok" | "failed" = "pending";
  p.then(
    () => (s = "ok"),
    () => (s = "failed"),
  );
  for (let i = 0; i < 5; i++) await Promise.resolve();
  return s;
};

beforeEach(() => {
  __resetApprovedPushRunsForTests();
  __resetReapGuardForTests();
});
afterEach(() => {
  vi.useRealTimers();
});

describe("identity", () => {
  test("two runs with the same user, conversation and workspace are two entries, and one event ends both", () => {
    const a = begin("u", "c", W(1));
    const b = begin("u", "c", W(1));
    expect(a.id).not.toBe(b.id);
    expect(isApprovedPushRunLive(a.id)).toBe(true);
    expect(isApprovedPushRunLive(b.id)).toBe(true);
    expect(endApprovedPushRuns({ userId: "u", conversationId: "c" }, { endedBy: "stop" })).toBe(2);
    expect(a.signal.aborted).toBe(true);
    expect(b.signal.aborted).toBe(true);
  });

  test("the registry is shared by two copies of the module (the server and the Next bundle)", async () => {
    const a = begin("u", "c", W(1));
    vi.resetModules();
    const copy = await import("../server/approved-push-runs");
    expect(copy.beginApprovedPushRun).not.toBe(beginApprovedPushRun);
    expect(copy.isApprovedPushRunLive(a.id)).toBe(true);
    expect(copy.endApprovedPushRuns({ workspaceId: W(1) }, { endedBy: "repo_disconnected" })).toBe(1);
    expect(a.signal.aborted).toBe(true);
    // An ended error that the other copy made is still recognised here.
    expect(a.failure(new Error("x"))).toMatchObject({ name: "ApprovedPushEndedError", endedBy: "repo_disconnected" });
  });

  test("the workspace id is kept in lower case, and matched without regard to case", () => {
    const id = "ABCDEF00-0000-4000-8000-00000000000A";
    const a = begin("u", "c", id);
    expect(a.workspaceId).toBe(id.toLowerCase());
    expect(endApprovedPushRuns({ workspaceId: id }, { endedBy: "workspace_erased" })).toBe(1);
  });
});

describe("queue", () => {
  test("two places in the process; the third run waits and gets the first one that is given back", async () => {
    const [a, b, c] = [begin("u1", "c", W(1)), begin("u2", "c", W(2)), begin("u3", "c", W(3))];
    await a.waitForPlace();
    await b.waitForPlace();
    const pc = c.waitForPlace();
    expect(await settled(pc)).toBe("pending");
    b.releaseProcessPlace();
    await pc;
    expect(isApprovedPushRunLive(b.id)).toBe(true); // b goes on (mint, push) without a process-wide place
  });

  test("one workspace takes one place, and its second run does not block the one behind it", async () => {
    const [a, b, c] = [begin("u1", "c", W(1)), begin("u2", "c", W(1)), begin("u3", "c", W(3))];
    await a.waitForPlace();
    const pb = b.waitForPlace();
    await c.waitForPlace();
    expect(await settled(pb)).toBe("pending");
    // The workspace place is held until the run directory is gone, not only until the store is sealed.
    a.releaseProcessPlace();
    c.finish();
    expect(await settled(pb)).toBe("pending");
    a.finish();
    await pb;
  });

  test("one requesting user takes one place across workspaces", async () => {
    const [a, b] = [begin("u1", "c1", W(1)), begin("u1", "c2", W(2))];
    await a.waitForPlace();
    const pb = b.waitForPlace();
    expect(await settled(pb)).toBe("pending");
    a.finish();
    await pb;
  });

  test("waiting runs are served in order of arrival", async () => {
    const runs = [1, 2, 3, 4].map((n) => begin(`u${n}`, "c", W(n)));
    const order: number[] = [];
    const ps = runs.map((r, i) => r.waitForPlace().then(() => order.push(i)));
    await ps[0];
    await ps[1];
    runs[0].finish();
    await ps[2];
    runs[1].finish();
    await ps[3];
    expect(order).toEqual([0, 1, 2, 3]);
  });

  test("a run that is ended leaves the queue at once, with the cause and the phase", async () => {
    const [a, b, c] = [begin("u1", "c", W(1)), begin("u2", "c", W(2)), begin("u3", "c", W(3))];
    await a.waitForPlace();
    await b.waitForPlace();
    const pc = c.waitForPlace();
    endApprovedPushRuns({ userId: "u3", conversationId: "c" }, { endedBy: "stop" });
    await expect(pc).rejects.toMatchObject({ name: "ApprovedPushEndedError", endedBy: "stop", phase: "queue" });
    c.finish();
    const d = begin("u4", "c", W(4));
    const pd = d.waitForPlace();
    a.finish();
    await pd; // the ended run does not consume the place that came free
  });

  test("a wait of 300 s refuses as prepare_timeout, stage queue, and does not cost a place", async () => {
    vi.useFakeTimers();
    expect(APPROVED_PUSH_LIMITS.queueMs).toBe(300_000);
    const [a, b, c] = [begin("u1", "c", W(1)), begin("u2", "c", W(2)), begin("u3", "c", W(3))];
    await a.waitForPlace();
    await b.waitForPlace();
    const pc = c.waitForPlace();
    const seen = expect(pc).rejects.toMatchObject({ name: "ApprovedPushRefusal", reason: "prepare_timeout", stage: "queue" });
    vi.advanceTimersByTime(299_999);
    expect(await settled(pc)).toBe("pending");
    vi.advanceTimersByTime(1);
    await seen;
    c.finish();
    a.finish();
    const d = begin("u4", "c", W(4));
    await d.waitForPlace();
  });

  test("giving a place back twice does no harm", async () => {
    const [a, b, c, d] = [1, 2, 3, 4].map((n) => begin(`u${n}`, "c", W(n))) as [ApprovedPushRun, ApprovedPushRun, ApprovedPushRun, ApprovedPushRun];
    await a.waitForPlace();
    await b.waitForPlace();
    const [pc, pd] = [c.waitForPlace(), d.waitForPlace()];
    a.releaseProcessPlace();
    a.releaseProcessPlace();
    a.finish();
    a.finish();
    await pc;
    expect(await settled(pd)).toBe("pending");
  });
});

describe("preparation deadline", () => {
  test("it ends the run with the stage it was in, and a stopped deadline does nothing", async () => {
    vi.useFakeTimers();
    const a = begin("u", "c", W(1));
    await a.waitForPlace();
    a.startPreparation();
    a.phase = "import";
    vi.advanceTimersByTime(APPROVED_PUSH_LIMITS.prepareMs);
    expect(a.signal.aborted).toBe(true);
    expect(a.failure(new Error("killed"))).toMatchObject({ reason: "prepare_timeout", stage: "import" });
    const b = begin("u2", "c", W(2));
    b.startPreparation();
    b.stopPreparation();
    vi.advanceTimersByTime(APPROVED_PUSH_LIMITS.prepareMs * 2);
    expect(b.signal.aborted).toBe(false);
  });

  test("an end event wins over the deadline and over any other failure; the first cause stays", () => {
    vi.useFakeTimers();
    const a = begin("u", "c", W(1));
    a.startPreparation();
    vi.advanceTimersByTime(APPROVED_PUSH_LIMITS.prepareMs);
    endApprovedPushRuns({ userId: "u" }, { endedBy: "account_erased" });
    endApprovedPushRuns({ userId: "u" }, { endedBy: "stop" });
    expect(a.failure(new ApprovedPushRefusal("disk_reserve"))).toMatchObject({ endedBy: "account_erased" });
  });
});

describe("the start of the push", () => {
  test("a run that was ended cannot start; a started one is not ended by an event", () => {
    const a = begin("u", "c", W(1));
    endApprovedPushRuns({ userId: "u" }, { endedBy: "stop" });
    expect(() => a.markPushStarted()).toThrow(ApprovedPushEndedError);
    expect(a.pushStarted).toBe(false);
    const b = begin("u2", "c", W(2));
    b.markPushStarted();
    expect(b.pushStarted).toBe(true);
    expect(endApprovedPushRuns({ userId: "u2" }, { endedBy: "stop" })).toBe(0);
    expect(b.signal.aborted).toBe(false);
  });
});

describe("promised bytes", () => {
  test("they add up over runs and are given back by the run", () => {
    const [a, b] = [begin("u1", "c", W(1)), begin("u2", "c", W(2))];
    a.promise(100);
    b.promise(7);
    a.promise(120);
    expect(promisedApprovedPushBytes()).toBe(127);
    a.releaseProcessPlace();
    expect(promisedApprovedPushBytes()).toBe(7);
    b.finish();
    expect(promisedApprovedPushBytes()).toBe(0);
  });
});

describe("end events", () => {
  test("account erasure ends every run of the user, through the session registry", () => {
    const [a, b] = [begin("u1", "c", W(1)), begin("u2", "c", W(2))];
    abortAllUserSessions("u1");
    expect(a.ended).toMatchObject({ endedBy: "account_erased" });
    expect(b.ended).toBeUndefined();
  });

  test("a repository disconnect ends every run of the workspace, whoever asked for it", () => {
    const [a, b, c] = [begin("u1", "c", W(1)), begin("u2", "c", W(1)), begin("u1", "c", W(2))];
    abortAllSessionsForWorkspace(W(1), "repo_disconnected");
    expect(a.ended).toMatchObject({ endedBy: "repo_disconnected" });
    expect(b.ended).toMatchObject({ endedBy: "repo_disconnected" });
    expect(c.ended).toBeUndefined();
  });

  test("an empty match ends nothing", () => {
    const a = begin("u1", "c", W(1));
    expect(endApprovedPushRuns({}, { endedBy: "stop" })).toBe(0);
    expect(endApprovedPushRuns({ userId: undefined, workspaceId: undefined }, { endedBy: "stop" })).toBe(0);
    expect(a.ended).toBeUndefined();
  });
});

describe("erasure and shutdown", () => {
  test("no run starts for a workspace that is being erased", async () => {
    let done!: () => void;
    const reap = runExclusiveReap(W(1), () => new Promise<void>((r) => (done = r)));
    expect(() => begin("u", "c", W(1))).toThrow(ApprovedPushEndedError);
    begin("u", "c", W(2));
    done();
    await reap;
    begin("u", "c", W(1));
  });

  test("erasure waits for the run to settle, and says so when it does not", async () => {
    vi.useFakeTimers();
    const a = begin("u", "c", W(1));
    begin("u2", "c", W(2));
    const late = waitForApprovedPushRuns({ workspaceId: W(1) }, 1_000);
    await vi.advanceTimersByTimeAsync(1_000);
    expect(await late).toBe(false);
    const ok = waitForApprovedPushRuns({ workspaceId: W(1) }, 1_000);
    a.finish();
    expect(await ok).toBe(true);
    expect(await waitForApprovedPushRuns({ workspaceId: W(3) }, 1_000)).toBe(true);
  });

  test("shutdown is one synchronous step: preparing runs end, every run reports once, and no run starts after it", () => {
    const [a, b] = [begin("u1", "c", W(1)), begin("u2", "c", W(2))];
    b.markPushStarted();
    const seen: string[] = [];
    a.onShutdown = () => seen.push(`a:${a.ended?.endedBy}`);
    b.onShutdown = () => seen.push(`b:${b.pushStarted}`);
    beginApprovedPushShutdown();
    expect(seen).toEqual(["a:shutdown", "b:true"]);
    beginApprovedPushShutdown();
    expect(seen).toHaveLength(2);
    expect(b.ended).toBeUndefined();
    expect(() => begin("u3", "c", W(3))).toThrow(ApprovedPushEndedError);
  });

  test("a report that throws does not stop the others", () => {
    const [a, b] = [begin("u1", "c", W(1)), begin("u2", "c", W(2))];
    const seen: string[] = [];
    a.onShutdown = () => {
      throw new Error("x");
    };
    b.onShutdown = () => seen.push("b");
    beginApprovedPushShutdown();
    expect(seen).toEqual(["b"]);
  });
});

test("the reaper sees each run with its start time", () => {
  vi.useFakeTimers({ now: 1_000 });
  const a = begin("u", "c", W(1));
  expect(liveApprovedPushRuns().map(({ id, startedAt }) => ({ id, startedAt }))).toEqual([{ id: a.id, startedAt: 1_000 }]);
  a.finish();
  expect(liveApprovedPushRuns()).toEqual([]);
});

test("the time of each stage is kept for the log line; a stage that was not reached is absent", () => {
  vi.useFakeTimers();
  const a = begin("u", "c", W(1));
  vi.advanceTimersByTime(40);
  a.phase = "copy";
  vi.advanceTimersByTime(300);
  a.phase = "import";
  vi.advanceTimersByTime(5);
  expect(a.stageTimes()).toEqual({ queue: 40, copy: 300, import: 5 });
  vi.advanceTimersByTime(5);
  expect(a.stageTimes()).toEqual({ queue: 40, copy: 300, import: 10 });
});
