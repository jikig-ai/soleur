// #14806 (PR 1b-1, CTO ruling Q1, Q3, Q4, Q6, Q7, Q9): a session start deletes a working copy that is older than the
// workspace's last repository disconnect or change, and in doubt deletes nothing. Real folders and the real
// deleteWorkspace. A folder's creation time cannot be set, so each case moves the recorded time instead.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { existsSync, lstatSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";

const h = vi.hoisted(() => {
  process.env.SENTRY_USERID_PEPPER = "test-pepper";
  return {
  read: vi.fn(),
  deleteWorkspace: vi.fn(),
  endPushRuns: vi.fn(() => 0),
  report: vi.fn(),
  warn: vi.fn(),
  log: vi.fn(),
  };
});

vi.mock("@/server/logger", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/logger")>();
  return {
    ...actual,
    createChildLogger: (context: string) =>
      context === "stale-workspace-copy" ? { warn: h.log } : actual.createChildLogger(context),
  };
});
const probe = vi.hoisted(() => vi.fn());
vi.mock("@/server/workspace-copy-age", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/workspace-copy-age")>();
  probe.mockImplementation(actual.probeCopyAge);
  return { ...actual, probeCopyAge: probe };
});
const active = vi.hoisted(() => ({ resolve: vi.fn(), refused: vi.fn() }));
vi.mock("@/server/workspace-resolver", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/workspace-resolver")>()),
  resolveActiveWorkspace: active.resolve,
}));
vi.mock("@/server/quiet-window", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/quiet-window")>()),
  newAgentSessionsRefused: active.refused,
}));
vi.mock("@/server/workspace-disconnect-record", () => ({ readRepoDisconnectedAt: h.read }));
vi.mock("@/server/workspace", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/workspace")>();
  h.deleteWorkspace.mockImplementation(actual.deleteWorkspace);
  return { ...actual, deleteWorkspace: h.deleteWorkspace };
});
vi.mock("@/server/approved-push-runs", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/approved-push-runs")>()),
  endApprovedPushRuns: h.endPushRuns,
}));
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: h.report,
  mirrorWarnWithDebounce: h.warn,
}));

import { classifyCopyAge, COPY_CLOCK_MARGIN_MS } from "@/server/workspace-copy-age";
import {
  __resetStaleCopyMemoryForTests,
  replaceStaleCopyBeforeAttachments,
  replaceStaleCopyOnWarmTurn,
  replaceStaleWorkspaceCopy,
  STALE_COPY_STOP_WAIT_MS,
} from "@/server/stale-workspace-copy";
import { withWorkspacePermissionLock } from "@/server/workspace-permission-lock";
import {
  __resetWorkspaceTreeSessionsForTests,
  enterWorkspaceTree,
  leaderTreeSessions,
  workspaceTreeSessions,
} from "@/server/workspace-tree-sessions";
import {
  __resetReapGuardForTests,
  beginReapChild,
  beginWorkspaceProvision,
} from "@/server/workspace-reap-guard";
import { WorkspaceReapError } from "@/server/workspace-reap-error";
import { REPO_CLONING_MSG } from "@/server/repo-readiness";
import { WORKSPACE_OLD_COPY_MSG } from "@/server/workspace-not-ready";

const ID = "abcdef01-2222-4333-8444-5555555555ab";
const MIN = 60_000;
let sandbox: string;
let copy: string;
const saved = { ws: process.env.WORKSPACES_ROOT, wt: process.env.WORKTREE_ROOT };

const seed = (): void => {
  mkdirSync(copy, { recursive: true });
  writeFileSync(join(copy, "old-repo.txt"), "unsaved");
};
const birth = (): number => lstatSync(copy).birthtimeMs;
const recordedAt = (atMs: number | null): void => void h.read.mockResolvedValue({ ok: true, atMs });
/** The leftover case: the copy is eleven minutes older than the recorded disconnect. */
const leftover = (): void => {
  seed();
  recordedAt(birth() + 11 * MIN);
};
const start = (over: Partial<Parameters<typeof replaceStaleWorkspaceCopy>[0]> = {}) =>
  replaceStaleWorkspaceCopy({
    workspaceId: ID,
    workspacePath: copy,
    feature: "agent-runner",
    enter: { key: "new", stop: vi.fn() },
    ...over,
  });
const warnedOps = (): string[] => h.warn.mock.calls.map((c) => (c[1] as { op: string }).op);
const never = async (): Promise<boolean> => false;
const keys = (): string[] => workspaceTreeSessions(ID).map((s) => s.key);

beforeEach(() => {
  sandbox = mkdtempSync(join(tmpdir(), "soleur-stale-copy-"));
  process.env.WORKSPACES_ROOT = join(sandbox, "workspaces");
  process.env.WORKTREE_ROOT = join(sandbox, "worktrees");
  mkdirSync(process.env.WORKSPACES_ROOT);
  mkdirSync(process.env.WORKTREE_ROOT);
  // As in production: sessions work in WORKTREE_ROOT.
  vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
  copy = join(process.env.WORKTREE_ROOT, ID);
  __resetWorkspaceTreeSessionsForTests();
  __resetReapGuardForTests();
  __resetStaleCopyMemoryForTests();
  vi.clearAllMocks();
});
afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  vi.unstubAllEnvs();
  rmSync(sandbox, { recursive: true, force: true });
  for (const [k, v] of [["WORKSPACES_ROOT", saved.ws], ["WORKTREE_ROOT", saved.wt]] as const) {
    if (v === undefined) delete process.env[k];
    else process.env[k] = v;
  }
});

describe("classifyCopyAge (Q1)", () => {
  const stamp = 1_800_000_000_000;
  it.each([
    ["10 min and 1 ms before", -COPY_CLOCK_MARGIN_MS - 1, "stale"],
    ["exactly 10 min before", -COPY_CLOCK_MARGIN_MS, "unsure"],
    ["1 ms less than 10 min before", -COPY_CLOCK_MARGIN_MS + 1, "unsure"],
    ["5 s before (CPO 2)", -5_000, "unsure"],
    ["1 ms before", -1, "unsure"],
    ["the same moment", 0, "current"],
    ["1 s after", 1_000, "current"],
  ])("a copy created %s the disconnect", (_n, delta, want) => {
    expect(classifyCopyAge(stamp + delta, stamp)).toBe(want);
  });
  it("the margin is ten minutes", () => expect(COPY_CLOCK_MARGIN_MS).toBe(600_000));
  it("never recorded is current, also with no creation time", () => {
    expect(classifyCopyAge(1, null)).toBe("current");
    expect(classifyCopyAge(0, null)).toBe("current");
  });
  it.each([0, -1, Number.NaN])("no usable creation time (%s) is unreadable", (b) => {
    expect(classifyCopyAge(b, stamp)).toBe("unreadable");
  });
  it("an unparseable recorded time is unreadable, never stale", () => {
    expect(classifyCopyAge(1, Number.NaN)).toBe("unreadable");
  });
});

describe("replaceStaleWorkspaceCopy", () => {
  it("deletes a leftover and enters the new session", async () => {
    leftover();
    const r = await start();
    expect(r.outcome).toBe("replaced");
    expect(existsSync(copy)).toBe(false);
    expect(keys()).toEqual(["new"]);
    r.leave();
    expect(keys()).toEqual([]);
    expect(h.report).not.toHaveBeenCalled();
    expect(h.warn).not.toHaveBeenCalled();
  });

  it("a deletion leaves one WARN line off the host, without id or path", async () => {
    leftover();
    const leave = enterWorkspaceTree(ID, { key: "old", stop: () => leave() });
    await start();
    expect(h.log).toHaveBeenCalledTimes(1);
    const [fields, text] = h.log.mock.calls[0];
    expect(fields).toMatchObject({
      feature: "stale-copy-after-disconnect",
      op: "leftover-deleted",
      surface: "agent-runner",
      workspaceIdHash: expect.stringMatching(/^[0-9a-f]{8}$/),
      olderByMs: 11 * MIN,
      sessionsStopped: 1,
      durationMs: expect.any(Number),
    });
    // An `err` would make it a Sentry event.
    expect(fields).not.toHaveProperty("err");
    expect(JSON.stringify([fields, text])).not.toContain(ID);
    expect(JSON.stringify([fields, text])).not.toContain(sandbox);
  });

  it("goes by the folder's creation time, not by its last change", async () => {
    leftover();
    const at = birth();
    utimesSync(copy, new Date(at + 20 * MIN), new Date(at + 20 * MIN));
    expect((await start()).outcome).toBe("replaced");
    expect(existsSync(copy)).toBe(false);

    seed();
    recordedAt(birth() - 1_000);
    utimesSync(copy, new Date(birth() - 60 * MIN), new Date(birth() - 60 * MIN));
    expect((await start()).outcome).toBe("kept");
    expect(existsSync(join(copy, "old-repo.txt"))).toBe(true);
  });

  it("returns the recorded time, and null when it is not known", async () => {
    recordedAt(1_000);
    expect((await start()).disconnectedAtMs).toBe(1_000);
    h.read.mockResolvedValue({ ok: false });
    expect((await start()).disconnectedAtMs).toBeNull();
  });

  it.each([
    ["never recorded", (): number | null => null, 0],
    ["created after the disconnect", (): number => birth() - 1_000, 0],
    ["created 5 s before by a slow clock (CPO 2)", () => birth() + 5_000, 1],
    ["created 9 min before", () => birth() + 9 * MIN, 1],
  ] as const)("keeps a copy: %s", async (_n, at, reports) => {
    seed();
    recordedAt(at());
    const r = await start();
    expect(r.outcome).toBe("kept");
    expect(existsSync(join(copy, "old-repo.txt"))).toBe(true);
    expect(h.deleteWorkspace).not.toHaveBeenCalled();
    expect(h.warn).toHaveBeenCalledTimes(reports);
    expect(keys()).toEqual(["new"]);
  });

  it("a missing folder is neither deleted nor reported", async () => {
    recordedAt(Date.now());
    expect((await start()).outcome).toBe("kept");
    expect(h.deleteWorkspace).not.toHaveBeenCalled();
    expect(h.warn).not.toHaveBeenCalled();
  });

  it("a symlink in place of the folder is not followed or deleted, and is reported (S3)", async () => {
    const target = join(sandbox, "elsewhere");
    mkdirSync(target);
    symlinkSync(target, copy);
    recordedAt(Date.now() + 60 * MIN);
    expect((await start()).outcome).toBe("kept");
    expect(lstatSync(copy).isSymbolicLink()).toBe(true);
    expect(h.warn).toHaveBeenCalledTimes(1);
    expect(h.warn.mock.calls[0][1]).toMatchObject({ op: "copy-unreadable", extra: { reason: "not-a-folder" } });
  });

  it("a failed read of the record deletes nothing and the session continues", async () => {
    seed();
    h.read.mockResolvedValue({ ok: false });
    expect((await start()).outcome).toBe("kept");
    expect(existsSync(copy)).toBe(true);
    expect(keys()).toEqual(["new"]);
  });

  it("reports carry neither the id nor the path", async () => {
    seed();
    recordedAt(birth() + 5_000);
    await start();
    const { key: _drop, ...sent } = { key: h.warn.mock.calls[0][2], payload: h.warn.mock.calls[0].slice(0, 2) };
    expect(JSON.stringify(sent)).not.toContain(ID);
    expect(JSON.stringify(sent)).not.toContain(sandbox);
  });

  it("stops the sessions in the leftover before deleting it, never the caller", async () => {
    leftover();
    const order: string[] = [];
    const leaveOld = enterWorkspaceTree(ID, {
      key: "old",
      stop: () => {
        order.push(`stop:${existsSync(copy)}`);
        setTimeout(() => { order.push(`left:${existsSync(copy)}`); leaveOld(); }, 20);
      },
    });
    const callerStop = vi.fn();
    await start({ enter: { key: "new", stop: callerStop } });
    expect(order).toEqual(["stop:true", "left:true"]);
    expect(callerStop).not.toHaveBeenCalled();
    expect(h.endPushRuns).toHaveBeenCalledWith({ workspaceId: ID }, { endedBy: "repo_disconnected" });
    expect(keys()).toEqual(["new"]);
  });

  it("tells a session's stop whether it is the caller's own", async () => {
    leftover();
    const seen: Array<[string, boolean]> = [];
    for (const key of ["mine", "other"]) {
      const leave = enterWorkspaceTree(ID, { key, stop: (own) => { seen.push([key, own]); leave(); } });
    }
    const r = await start({ enter: undefined, isOwn: (key: string) => key === "mine", warm: { refuse: never } });
    expect(r.outcome).toBe("replaced");
    expect(seen).toEqual([["mine", true], ["other", false]]);
    expect(keys()).toEqual([]);
  });

  it("a session that does not stop in time: nothing is deleted and the new session stops", async () => {
    leftover();
    const leave = enterWorkspaceTree(ID, { key: "stuck", stop: vi.fn() });
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    const p = start();
    const settled = expect(p).rejects.toMatchObject({ name: "WorkspaceNotReadyError", message: WORKSPACE_OLD_COPY_MSG });
    await vi.advanceTimersByTimeAsync(STALE_COPY_STOP_WAIT_MS);
    await settled;
    expect(STALE_COPY_STOP_WAIT_MS).toBe(5_000);
    expect(existsSync(join(copy, "old-repo.txt"))).toBe(true);
    expect(h.deleteWorkspace).not.toHaveBeenCalled();
    expect(keys()).toEqual(["stuck"]);
    expect(h.warn.mock.calls[0][1]).toMatchObject({ op: "session-did-not-stop", extra: { sessionsStopped: 1 } });
    leave();
  });

  it("a session that enters just before the delete keeps its copy", async () => {
    leftover();
    let release: () => void = () => {};
    const held = withWorkspacePermissionLock(copy, () => new Promise<void>((r) => (release = r)));
    const p = start();
    const settled = expect(p).rejects.toMatchObject({ message: WORKSPACE_OLD_COPY_MSG });
    await new Promise((r) => setTimeout(r, 10));
    enterWorkspaceTree(ID, { key: "late", stop: vi.fn() });
    release();
    await held;
    await settled;
    expect(h.deleteWorkspace).not.toHaveBeenCalled();
    expect(existsSync(join(copy, "old-repo.txt"))).toBe(true);
    expect(warnedOps()).toEqual(["session-entered-leftover"]);
    expect(h.warn.mock.calls[0][1].extra).toMatchObject({ sessionsStopped: 0 });
  });

  it("three leaders starting together all survive, and the first one's new clone is not deleted", async () => {
    seed();
    // Only just past the margin, so that a folder made from now on does not count as a leftover.
    recordedAt(birth() + COPY_CLOCK_MARGIN_MS + 5);
    await new Promise((r) => setTimeout(r, 30));
    const stops = [vi.fn(), vi.fn(), vi.fn()];
    const results = await Promise.all(
      stops.map(async (stop, i) => {
        const r = await start({ enter: { key: `leader-${i}`, stop } });
        // What each dispatcher does next: make the folder and clone.
        mkdirSync(copy, { recursive: true });
        writeFileSync(join(copy, `clone-${i}.txt`), "new repo");
        return r;
      }),
    );
    expect(results).toHaveLength(3);
    for (const s of stops) expect(s).not.toHaveBeenCalled();
    expect(h.deleteWorkspace).toHaveBeenCalledTimes(1);
    expect(existsSync(join(copy, "old-repo.txt"))).toBe(false);
    for (const i of [0, 1, 2]) expect(existsSync(join(copy, `clone-${i}.txt`))).toBe(true);
    expect(keys().sort()).toEqual(["leader-0", "leader-1", "leader-2"]);
  });

  it("a repository setup running on this host: nothing is deleted or stopped", async () => {
    leftover();
    const stop = vi.fn();
    enterWorkspaceTree(ID, { key: "old", stop });
    const release = beginWorkspaceProvision(ID);
    await expect(start()).rejects.toMatchObject({ name: "RepoNotReadyError", message: REPO_CLONING_MSG });
    expect(existsSync(copy)).toBe(true);
    expect(stop).not.toHaveBeenCalled();
    release();
  });

  it("a setup that begins while the old sessions stop is seen right before the delete", async () => {
    leftover();
    const leave = enterWorkspaceTree(ID, { key: "old", stop: () => { beginWorkspaceProvision(ID); leave(); } });
    await expect(start()).rejects.toMatchObject({ name: "RepoNotReadyError" });
    expect(h.deleteWorkspace).not.toHaveBeenCalled();
    expect(existsSync(copy)).toBe(true);
  });

  it("a paused start stops nothing and deletes nothing", async () => {
    leftover();
    const stop = vi.fn();
    enterWorkspaceTree(ID, { key: "mine", stop });
    const r = await start({ enter: undefined, isOwn: (key: string) => key === "mine", warm: { refuse: async () => true } });
    expect(r.outcome).toBe("refused");
    expect(stop).not.toHaveBeenCalled();
    expect(existsSync(copy)).toBe(true);
  });

  it("the pause is not read for a copy that stays", async () => {
    seed();
    recordedAt(null);
    const refuse = vi.fn(async () => true);
    expect((await start({ enter: undefined, isOwn: (key: string) => key === "mine", warm: { refuse } })).outcome).toBe("kept");
    expect(refuse).not.toHaveBeenCalled();
  });

  it("a session is registered before the lock is free: the next one finds it", async () => {
    seed();
    let free: () => void = () => {};
    const held = withWorkspacePermissionLock(copy, () => new Promise<void>((r) => (free = r)));
    recordedAt(null);
    const a = start({ enter: { key: "a", stop: vi.fn() } });
    await vi.waitFor(() => expect(h.read).toHaveBeenCalledTimes(1));
    await new Promise((r) => setImmediate(r));
    recordedAt(birth() + 11 * MIN);
    // It has read "stale" and no session is registered yet, so only the check under the lock can protect A's copy.
    const b = start({ enter: { key: "b", stop: vi.fn() } });
    await vi.waitFor(() => expect(h.read).toHaveBeenCalledTimes(2));
    await new Promise((r) => setImmediate(r));
    free();
    await held;
    await a;
    await expect(b).rejects.toMatchObject({ state: { kind: "old-copy" } });
    expect(existsSync(join(copy, "old-repo.txt"))).toBe(true);
  });

  it("the copy was replaced while the pause was read: the session in the new one is not stopped", async () => {
    leftover();
    const at = birth() + 11 * MIN;
    const stop = vi.fn();
    const refuse = async () => {
      rmSync(copy, { recursive: true });
      recordedAt(null);
      await start({ enter: { key: "new-session", stop } });
      return false;
    };
    recordedAt(at);
    expect((await start({ enter: undefined, isOwn: (key: string) => key === "k", warm: { refuse } })).outcome).toBe("kept");
    expect(stop).not.toHaveBeenCalled();
  });

  it("only the session copy decides: an old folder in the setup's root is not looked at", async () => {
    const setupClone = join(process.env.WORKSPACES_ROOT as string, ID);
    mkdirSync(setupClone);
    await new Promise((r) => setTimeout(r, 20));
    seed();
    expect(lstatSync(setupClone).birthtimeMs).toBeLessThan(birth());
    recordedAt(birth()); // the session copy is current, the setup clone is older than the disconnect
    probe.mockClear();
    expect((await start()).outcome).toBe("kept");
    // Its age is not even read: a creation time cannot be set, so no clone here is old enough to count as a leftover.
    expect([...new Set(probe.mock.calls.map((c) => c[0]))]).toEqual([copy]);
    expect(h.warn).not.toHaveBeenCalled();
    expect([existsSync(copy), existsSync(setupClone)]).toEqual([true, true]);
  });

  describe("a warm Concierge turn (review D12)", () => {
    const OTHER = "99999999-9999-4999-8999-999999999999";
    const other = () => join(dirname(copy), OTHER);
    const turn = (sessionWorkspaceId?: string, conversationWorkspaceId = sessionWorkspaceId ?? OTHER) =>
      replaceStaleCopyOnWarmTurn("u-1", OTHER, { conversationId: "c-1", sessionWorkspaceId, conversationWorkspaceId });
    beforeEach(() => {
      active.refused.mockResolvedValue(false);
      mkdirSync(other());
    });

    it("checks the workspace its session was started for, not the active one, and does not start cold in that one", async () => {
      leftover();
      const stop = vi.fn((_own: boolean) => leave());
      const leave = enterWorkspaceTree(ID, { key: "cc:u-1:c-1", stop });
      const stopOther = vi.fn((_own: boolean) => leaveOther());
      const leaveOther = enterWorkspaceTree(ID, { key: "cc:u-1:c-2", stop: stopOther });
      await expect(turn(ID)).rejects.toMatchObject({ state: { kind: "changed-elsewhere", workspaceId: ID } });
      expect([stop.mock.calls, stopOther.mock.calls]).toEqual([[[true]], [[false]]]);
      expect(h.read.mock.calls).toEqual([[ID]]);
      expect(existsSync(copy)).toBe(false);
      expect(existsSync(other())).toBe(true);
    });

    // #14952: the session was started in the wrong workspace, and the user is back in the conversation's own.
    it("the active workspace is the conversation's own: the turn starts cold there", async () => {
      leftover();
      expect(await turn(ID, OTHER)).toBe("replaced");
      expect(existsSync(copy)).toBe(false);
    });

    it("the active one is the session's, but not the conversation's: the user is sent to the conversation's", async () => {
      recordedAt(lstatSync(other()).birthtimeMs + 11 * MIN);
      await expect(turn(OTHER, ID)).rejects.toMatchObject({ state: { kind: "changed-elsewhere", workspaceId: ID } });
      expect(existsSync(other())).toBe(false);
    });

    it("kept after all once its own session was stopped: it does not go on in another workspace", async () => {
      leftover();
      const old = birth();
      const leave = enterWorkspaceTree(ID, {
        key: "cc:u-1:c-1",
        stop: () => {
          // Another session opens the copy unverified while this one waits for the stop, and leaves again.
          h.read.mockResolvedValue({ ok: false });
          const clock = vi.spyOn(Date, "now").mockReturnValue(old + 12 * MIN);
          void start({ enter: { key: "second", stop: vi.fn() } }).then((r) => {
            r.leave();
            leave();
          });
          setImmediate(() => clock.mockRestore());
        },
      });
      await expect(turn(ID)).rejects.toMatchObject({ state: { kind: "changed-elsewhere", workspaceId: ID } });
      expect(existsSync(copy)).toBe(true);
      expect(h.warn.mock.calls.at(-1)?.[1]).toMatchObject({ op: "copy-opened-unverified", extra: { sessionsStopped: 1 } });
    });

    it("its own copy is current: it goes on, whatever the active workspace holds", async () => {
      seed();
      recordedAt(birth() - MIN);
      expect(await turn(ID)).toBe("kept");
      expect(h.read.mock.calls).toEqual([[ID]]);
    });

    it.each([["the same workspace", OTHER], ["an unknown one", undefined]])("%s: replaced, and the turn starts cold", async (_n, id) => {
      recordedAt(lstatSync(other()).birthtimeMs + 11 * MIN);
      expect(await turn(id)).toBe("replaced");
      expect(existsSync(other())).toBe(false);
    });

    it("new sessions are paused: nothing is touched", async () => {
      leftover();
      active.refused.mockResolvedValue(true);
      expect(await turn(ID)).toBe("refused");
      expect(active.refused).toHaveBeenCalledWith({ userId: "u-1" });
      expect(existsSync(copy)).toBe(true);
    });
  });

  it("the server and the Next.js bundle share the sessions: a leader entered in one is found in the other", async () => {
    const stop = vi.fn();
    const leave = enterWorkspaceTree(ID, { key: "leader:u-1:c-1:cpo", stop });
    vi.resetModules();
    const other = await import("@/server/workspace-tree-sessions");
    expect(other.leaderTreeSessions).not.toBe(leaderTreeSessions);
    expect(other.leaderTreeSessions(ID).map((s) => s.key)).toEqual(["leader:u-1:c-1:cpo"]);
    leave();
    expect(other.leaderTreeSessions(ID)).toEqual([]);
  });

  describe("before attachments are downloaded (review D2)", () => {
    const before = (warm?: Parameters<typeof replaceStaleCopyBeforeAttachments>[0]["warm"]) =>
      replaceStaleCopyBeforeAttachments({ userId: "u-1", tenant: { from: vi.fn() }, feature: "agent-runner", warm });

    it("replaces a leftover and registers nothing", async () => {
      leftover();
      active.resolve.mockResolvedValue({ ok: true, workspaceId: ID });
      expect(await before()).toBe("replaced");
      expect(existsSync(copy)).toBe(false);
      expect(keys()).toEqual([]);
      // The files that arrive now stay: the session's own step finds the new folder.
      mkdirSync(join(copy, "attachments"), { recursive: true });
      expect((await start()).outcome).toBe("kept");
      expect(existsSync(join(copy, "attachments"))).toBe(true);
    });

    it("a warm turn asks first whether it may start again", async () => {
      leftover();
      active.resolve.mockResolvedValue({ ok: true, workspaceId: ID });
      active.refused.mockResolvedValue(true);
      expect(await before({ conversationId: "c-1", conversationWorkspaceId: ID })).toBe("refused");
      expect(existsSync(copy)).toBe(true);
    });

    it("a warm turn checks its session's workspace here too: refused before anything is downloaded", async () => {
      leftover();
      const active2 = "99999999-9999-4999-8999-999999999999";
      active.resolve.mockResolvedValue({ ok: true, workspaceId: active2 });
      active.refused.mockResolvedValue(false);
      await expect(before({ conversationId: "c-1", sessionWorkspaceId: ID, conversationWorkspaceId: ID })).rejects.toMatchObject({
        state: { kind: "changed-elsewhere", workspaceId: ID },
      });
      expect(h.read.mock.calls).toEqual([[ID]]);
    });

    it.each([
      ["a start", undefined],
      ["a warm turn", { conversationId: "c-1", sessionWorkspaceId: ID, conversationWorkspaceId: ID }],
    ])("the workspace cannot be resolved, %s: refused before the download, nothing is read or touched", async (_n, warm) => {
      leftover();
      active.resolve.mockResolvedValue({ ok: false, reason: "db-error" });
      await expect(before(warm)).rejects.toMatchObject({ state: { kind: "db-error" } });
      expect(h.read).not.toHaveBeenCalled();
      expect(existsSync(copy)).toBe(true);
    });
  });

  describe("a copy opened while the disconnect time could not be read (review D1)", () => {
    /** Opened at `openedAt`, with work done in it afterwards; the disconnect was recorded at `disconnectedAt`. */
    const openUnverified = async (openedAt: number, disconnectedAt: number) => {
      h.read.mockResolvedValue({ ok: false });
      const clock = vi.spyOn(Date, "now").mockReturnValue(openedAt);
      const first = await start({ enter: { key: "first", stop: firstStop } });
      clock.mockRestore();
      writeFileSync(join(copy, "written-since.txt"), "unsaved");
      recordedAt(disconnectedAt);
      return first;
    };
    const firstStop = vi.fn();

    it("is kept with the work done in it, and reported; the session in it goes on", async () => {
      seed();
      await openUnverified(birth() + 12 * MIN, birth() + 11 * MIN);
      expect((await start({ enter: { key: "second", stop: vi.fn() } })).outcome).toBe("kept");
      expect(existsSync(join(copy, "written-since.txt"))).toBe(true);
      expect(firstStop).not.toHaveBeenCalled();
      expect(keys()).toEqual(["first", "second"]);
      expect(warnedOps()).toEqual(["copy-opened-unverified"]);
    });

    it.each([[9, true], [11, false]])("a disconnect %i min after it was opened: kept = %s", async (minutes, kept) => {
      seed();
      const { leave } = await openUnverified(birth() + 12 * MIN, birth() + (12 + minutes) * MIN);
      leave();
      await start();
      expect(existsSync(join(copy, "written-since.txt"))).toBe(kept);
    });

    it("a warm turn that goes on in it marks it too", async () => {
      seed();
      h.read.mockResolvedValue({ ok: false });
      const clock = vi.spyOn(Date, "now").mockReturnValue(birth() + 12 * MIN);
      await start({ enter: undefined, isOwn: (key: string) => key === "k", warm: { refuse: never } });
      clock.mockRestore();
      recordedAt(birth() + 11 * MIN);
      expect((await start()).outcome).toBe("kept");
      expect(existsSync(copy)).toBe(true);
    });

    it("opened in one bundle, started in the other: the second module copy knows the mark", async () => {
      seed();
      (await openUnverified(birth() + 12 * MIN, birth() + 11 * MIN)).leave();
      vi.resetModules();
      const other = await import("@/server/stale-workspace-copy");
      expect(other.replaceStaleWorkspaceCopy).not.toBe(replaceStaleWorkspaceCopy);
      const step = { workspaceId: ID, workspacePath: copy, feature: "agent-runner", enter: { key: "new", stop: vi.fn() } } as const;
      expect((await other.replaceStaleWorkspaceCopy(step)).outcome).toBe("kept");
      expect(existsSync(join(copy, "written-since.txt"))).toBe(true);
    });

    it("a later unverified opening moves the mark: work done after a second disconnect is kept", async () => {
      seed();
      (await openUnverified(birth() + 12 * MIN, birth() + 11 * MIN)).leave();
      (await openUnverified(birth() + 60 * MIN, birth() + 40 * MIN)).leave();
      await start();
      expect(existsSync(join(copy, "written-since.txt"))).toBe(true);
    });

    it("opened while another session waits to delete it: nothing is deleted", async () => {
      leftover();
      const old = birth();
      const opened = new Promise<void>((done) => {
        const leave = enterWorkspaceTree(ID, {
          key: "old",
          stop: () => {
            void openUnverified(old + 12 * MIN, old + 11 * MIN).then((r) => {
              r.leave();
              leave();
              done();
            });
          },
        });
      });
      expect((await start()).outcome).toBe("kept");
      await opened;
      expect(h.deleteWorkspace).not.toHaveBeenCalled();
      expect(existsSync(join(copy, "written-since.txt"))).toBe(true);
    });
  });

  describe("a host with a slow clock (review D6)", () => {
    it("a folder made after its check is not judged by the same disconnect again, only by a newer one", async () => {
      const at = Date.now() + 30 * MIN;
      recordedAt(at);
      (await start()).leave();
      seed();
      (await start()).leave();
      expect(existsSync(join(copy, "old-repo.txt"))).toBe(true);
      recordedAt(at + MIN);
      await start();
      expect(existsSync(copy)).toBe(false);
    });

    it("a copy that was only kept in doubt is judged again", async () => {
      seed();
      recordedAt(birth() + 5 * MIN);
      (await start()).leave();
      (await start()).leave();
      expect(warnedOps()).toEqual(["copy-unsure", "copy-unsure"]);
    });
  });

  describe("the deletion fails (Q9)", () => {
    const failed = (kind: "survived" | "moved-aside") =>
      new WorkspaceReapError([{ root: "worktree", kind }] as never, [new Error("reap worktree")], 1);

    it("the copy is still there: the session stops and it pages, without id or path", async () => {
      leftover();
      h.deleteWorkspace.mockRejectedValueOnce(failed("survived"));
      await expect(start()).rejects.toMatchObject({ name: "WorkspaceNotReadyError", message: WORKSPACE_OLD_COPY_MSG });
      expect(h.report).toHaveBeenCalledTimes(1);
      const [err, opts] = h.report.mock.calls[0];
      // An Error would reach Sentry first through the logger, without the tags that the alert filters on (#8629).
      expect(err).toBeNull();
      expect(opts).toMatchObject({
        feature: "stale-copy-after-disconnect",
        op: "workspace-tree-erasure",
        tags: { kind: "leftover-not-deleted" },
        extra: { sessionsStopped: 0, errName: "WorkspaceReapError", failures: [{ root: "worktree", kind: "survived" }] },
      });
      expect(h.log).not.toHaveBeenCalled();
      expect(JSON.stringify(h.report.mock.calls)).not.toContain(ID);
      expect(JSON.stringify(h.report.mock.calls)).not.toContain(sandbox);
      expect(keys()).toEqual([]);
    });

    it("moved aside: reported, and the session continues", async () => {
      leftover();
      h.deleteWorkspace.mockImplementationOnce(async () => {
        rmSync(copy, { recursive: true });
        throw failed("moved-aside");
      });
      expect((await start()).outcome).toBe("replaced");
      expect(h.report).toHaveBeenCalledTimes(1);
      expect(keys()).toEqual(["new"]);
    });

    it("moved aside while a removal still runs: the session stops", async () => {
      leftover();
      let done: () => void = () => {};
      h.deleteWorkspace.mockImplementationOnce(async () => {
        rmSync(copy, { recursive: true });
        done = beginReapChild(ID);
        throw failed("moved-aside");
      });
      await expect(start()).rejects.toMatchObject({ message: WORKSPACE_OLD_COPY_MSG });
      done();
    });

    it("a deletion that reports success but leaves the old copy also stops the session", async () => {
      leftover();
      h.deleteWorkspace.mockResolvedValueOnce(undefined);
      await expect(start()).rejects.toMatchObject({ message: WORKSPACE_OLD_COPY_MSG });
      expect(h.report).toHaveBeenCalledTimes(1);
    });
  });
});
