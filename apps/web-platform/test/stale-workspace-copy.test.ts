// #14806 (PR 1b-1, CTO ruling Q1, Q3, Q4, Q6, Q7, Q9): a session start deletes a working copy that is older than the
// workspace's last repository disconnect or change, and in doubt deletes nothing. Real folders and the real
// deleteWorkspace. A folder's creation time cannot be set, so each case moves the recorded time instead.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { existsSync, lstatSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const h = vi.hoisted(() => {
  process.env.SENTRY_USERID_PEPPER = "test-pepper";
  return {
  read: vi.fn(),
  deleteWorkspace: vi.fn(),
  endPushRuns: vi.fn(() => 0),
  report: vi.fn(),
  warn: vi.fn(),
  };
});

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
import { replaceStaleWorkspaceCopy, STALE_COPY_STOP_WAIT_MS } from "@/server/stale-workspace-copy";
import {
  __resetWorkspaceTreeSessionsForTests,
  enterWorkspaceTree,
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
const keys = (): string[] => workspaceTreeSessions(ID).map((s) => s.key);

beforeEach(() => {
  sandbox = mkdtempSync(join(tmpdir(), "soleur-stale-copy-"));
  process.env.WORKSPACES_ROOT = join(sandbox, "workspaces");
  process.env.WORKTREE_ROOT = join(sandbox, "worktrees");
  mkdirSync(process.env.WORKSPACES_ROOT);
  mkdirSync(process.env.WORKTREE_ROOT);
  copy = join(process.env.WORKTREE_ROOT, ID);
  __resetWorkspaceTreeSessionsForTests();
  __resetReapGuardForTests();
  vi.clearAllMocks();
});
afterEach(() => {
  vi.useRealTimers();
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
    const r = await start({ enter: undefined, ownKey: "mine" });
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
    leave();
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
    const r = await start({ enter: undefined, ownKey: "mine", refuse: async () => true });
    expect(r.outcome).toBe("refused");
    expect(stop).not.toHaveBeenCalled();
    expect(existsSync(copy)).toBe(true);
  });

  it("the pause is not read for a copy that stays", async () => {
    seed();
    recordedAt(null);
    const refuse = vi.fn(async () => true);
    expect((await start({ refuse })).outcome).toBe("kept");
    expect(refuse).not.toHaveBeenCalled();
  });

  describe("the deletion fails (Q9)", () => {
    const failed = (kind: "survived" | "moved-aside") =>
      new WorkspaceReapError([{ root: "worktree", kind }] as never, [new Error("reap worktree")], 1);

    it("the copy is still there: the session stops and it pages, without id or path", async () => {
      leftover();
      h.deleteWorkspace.mockRejectedValueOnce(failed("survived"));
      await expect(start()).rejects.toMatchObject({ name: "WorkspaceNotReadyError", message: WORKSPACE_OLD_COPY_MSG });
      expect(h.report).toHaveBeenCalledTimes(1);
      const [, opts] = h.report.mock.calls[0];
      expect(opts).toMatchObject({ feature: "stale-copy-after-disconnect", op: "workspace-tree-erasure" });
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
