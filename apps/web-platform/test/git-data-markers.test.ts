// Host-only, per-user git-data markers (#13891, CTO V1, CLO L1).
//
// The marker root sits under the raw WORKTREE_ROOT (a sandbox deny root, so no agent can write it), is
// skipped by the orphan sweep, and is erased by the workspace reap. Real file I/O in a temp root.

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.hoisted(() => {
  process.env.SENTRY_USERID_PEPPER = "synthetic-pepper-13891-markers";
});
const report = vi.hoisted(() => vi.fn());
vi.mock("../server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/observability")>()),
  reportSilentFallback: report,
}));
import { existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync, statSync, utimesSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  clearGitDataMarker,
  gitDataMarkerPath,
  gitDataMarkerRoot,
  hasGitDataMarker,
  removeUserGitDataMarkers,
  touchLastSession,
  workspaceErasureTombstoneName,
  writeGitDataMarker,
  writeWorkspaceErasureTombstone,
} from "../server/git-data-markers";
import { workspaceTenantDenyRoots } from "../server/workspace-resolver";
import { runOrphanSweep, newSweepState, type SweepDeps } from "../server/workspace-tree-orphan-sweep";
import { deleteWorkspace, reapWorkspaceTenantArtifacts } from "../server/workspace";

const WS = "11111111-1111-4111-8111-111111111111";
const WS2 = "22222222-2222-4222-8222-222222222222";
const ALICE = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const BOB = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";

let sandbox = "";
beforeEach(() => {
  sandbox = mkdtempSync(join(tmpdir(), "git-data-markers-"));
  mkdirSync(join(sandbox, "ws"));
  mkdirSync(join(sandbox, "wt"));
  vi.stubEnv("WORKSPACES_ROOT", join(sandbox, "ws"));
  vi.stubEnv("WORKTREE_ROOT", join(sandbox, "wt"));
  report.mockClear();
});
afterEach(() => {
  vi.unstubAllEnvs();
  rmSync(sandbox, { recursive: true, force: true });
});

describe("gitDataMarkerPath", () => {
  it("is <raw WORKTREE_ROOT>/.soleur-markers/<workspace id lowercased>/<kind>-<keyed hash>, never a raw user id", () => {
    const p = gitDataMarkerPath("overlay-pending", WS.toUpperCase(), ALICE);
    expect(p.startsWith(join(sandbox, "wt", ".soleur-markers", WS) + "/overlay-pending-")).toBe(true);
    expect(p).not.toContain(ALICE);
    expect(p).toMatch(/overlay-pending-[0-9a-f]{64}$/);
  });

  it("is per user: two members of one workspace get different markers", () => {
    expect(gitDataMarkerPath("backup-pending", WS, ALICE)).not.toBe(gitDataMarkerPath("backup-pending", WS, BOB));
  });

  it("throws when the root is not absolute, and on an unsafe workspace id", () => {
    vi.stubEnv("WORKTREE_ROOT", "relative/worktrees");
    expect(() => gitDataMarkerPath("backup-pending", WS, ALICE)).toThrow(/absolute/);
    vi.stubEnv("WORKTREE_ROOT", join(sandbox, "wt"));
    for (const bad of ["..", "a/b", ""]) expect(() => gitDataMarkerPath("backup-pending", bad, ALICE)).toThrow();
  });

  it("the marker root sits under a workspaceTenantDenyRoots() entry (agents cannot reach it)", () => {
    const root = gitDataMarkerRoot();
    expect(workspaceTenantDenyRoots().some((d) => root.startsWith(`${d}/`))).toBe(true);
  });
});

describe("write / clear / has", () => {
  it("round-trips, and clear reports whether a marker was removed", () => {
    expect(hasGitDataMarker("backup-pending", WS, ALICE)).toBe(false);
    expect(writeGitDataMarker("backup-pending", WS, ALICE)).toBe(true);
    expect(hasGitDataMarker("backup-pending", WS, ALICE)).toBe(true);
    expect(hasGitDataMarker("backup-pending", WS, BOB)).toBe(false); // a teammate's card is not affected
    expect(clearGitDataMarker("backup-pending", WS, ALICE)).toBe(true);
    expect(clearGitDataMarker("backup-pending", WS, ALICE)).toBe(false);
  });
});

describe("the date of the last session (#14806)", () => {
  const marker = () => join(sandbox, "wt", ".soleur-markers", WS, "last-session");

  it("is the time of an empty file, renewed at each start", () => {
    touchLastSession(WS.toUpperCase(), join(sandbox, "wt", WS), new Date(1_000_000));
    expect([statSync(marker()).size, statSync(marker()).mtimeMs]).toEqual([0, 1_000_000]);
    touchLastSession(WS, join(sandbox, "wt", WS));
    expect(Date.now() - statSync(marker()).mtimeMs).toBeLessThan(60_000);
    expect(readdirSync(join(sandbox, "wt", ".soleur-markers", WS))).toEqual(["last-session"]);
    expect(report).not.toHaveBeenCalled();
  });

  it("is not written for a copy outside WORKTREE_ROOT, which no deploy carries", () => {
    touchLastSession(WS, join(sandbox, "ws", WS));
    expect(existsSync(join(sandbox, "wt", ".soleur-markers"))).toBe(false);
    expect(report).not.toHaveBeenCalled();
  });

  it("a write that fails is reported without a path or an id, and does not throw", () => {
    writeFileSync(join(sandbox, "wt", ".soleur-markers"), "");
    touchLastSession(WS, join(sandbox, "wt", WS));
    expect(report).toHaveBeenCalledTimes(1);
    // The runbook tells the reader to search for this word.
    expect(JSON.stringify(report.mock.calls)).toContain('"last-session-write"');
    expect(JSON.stringify(report.mock.calls)).not.toContain(WS);
  });
});

describe("the orphan sweep skips the marker directory", () => {
  it("a .soleur-markers dir (even one named like a workspace inside) is never scanned or asked about", async () => {
    writeGitDataMarker("backup-pending", WS, ALICE);
    const old = new Date(Date.now() - 24 * 3600_000);
    utimesSync(join(sandbox, "wt", ".soleur-markers"), old, old);
    const asked: unknown[] = [];
    const deps: SweepDeps = {
      service: () => ({ rpc: async (_n: string, a: unknown) => (asked.push(a), { data: true, error: null }) }) as never,
      identity: () => ({ id: "web-2", source: "web-host-key" }),
      roots: () => [{ label: "worktree", root: join(sandbox, "wt") }],
      now: () => Date.now(),
      emitLine: () => {},
      breadcrumb: () => {},
      build: "test",
    };
    const lines = await runOrphanSweep(deps, newSweepState());
    expect(lines).toHaveLength(1);
    expect(lines[0]).toContain("scanned=0");
    expect(asked).toEqual([]);
  });
});

describe("erasure of the markers (CLO L1)", () => {
  it("reapWorkspace (deleteWorkspace) removes .soleur-markers/<workspaceId> and leaves other workspaces' markers", async () => {
    writeGitDataMarker("overlay-pending", WS, ALICE);
    writeGitDataMarker("backup-pending", WS, BOB);
    writeGitDataMarker("backup-pending", WS2, ALICE);
    await deleteWorkspace(WS);
    expect(existsSync(join(gitDataMarkerRoot(), WS))).toBe(false);
    expect(hasGitDataMarker("backup-pending", WS2, ALICE)).toBe(true);
  });

  it("a faulted WORKSPACES_ROOT does not stop the marker removal under a valid WORKTREE_ROOT; only that fault is on record", async () => {
    writeGitDataMarker("backup-pending", WS, ALICE);
    vi.stubEnv("WORKSPACES_ROOT", "rel");
    const err = await deleteWorkspace(WS).then(
      () => null,
      (e: unknown) => e,
    );
    expect((err as { failures: unknown[] }).failures).toEqual([
      { root: "resolver", kind: "error", label: "workspaces" },
    ]);
    expect(existsSync(join(gitDataMarkerRoot(), WS))).toBe(false);
  });

  it("removeUserGitDataMarkers(user) removes that user's markers in EVERY workspace on this host, and only theirs", () => {
    writeGitDataMarker("overlay-pending", WS, ALICE);
    writeGitDataMarker("backup-pending", WS2, ALICE);
    writeGitDataMarker("backup-pending", WS, BOB);
    expect(removeUserGitDataMarkers(ALICE)).toEqual({ failed: 0 });
    expect(hasGitDataMarker("overlay-pending", WS, ALICE)).toBe(false);
    expect(hasGitDataMarker("backup-pending", WS2, ALICE)).toBe(false);
    expect(hasGitDataMarker("backup-pending", WS, BOB)).toBe(true);
  });

  it("removeUserGitDataMarkers(user, workspace) removes them in that workspace only (member removal)", () => {
    writeGitDataMarker("backup-pending", WS, ALICE);
    writeGitDataMarker("backup-pending", WS2, ALICE);
    expect(removeUserGitDataMarkers(ALICE, WS)).toEqual({ failed: 0 });
    expect(hasGitDataMarker("backup-pending", WS, ALICE)).toBe(false);
    expect(hasGitDataMarker("backup-pending", WS2, ALICE)).toBe(true);
  });

  it("no marker root at all is not a failure", () => {
    expect(removeUserGitDataMarkers(ALICE)).toEqual({ failed: 0 });
  });

  it("a removal that fails is counted, never thrown", () => {
    // a DIRECTORY where the marker file would be: unlink fails with EISDIR/EPERM, not ENOENT
    const p = gitDataMarkerPath("backup-pending", WS, ALICE);
    mkdirSync(p, { recursive: true });
    writeFileSync(join(p, "x"), "");
    expect(removeUserGitDataMarkers(ALICE).failed).toBe(1);
    expect(readdirSync(join(gitDataMarkerRoot(), WS))).toHaveLength(1);
  });

  // One reporter for both erasure callers (account deletion, member removal): message path, the 8-hex prefix and the
  // count only, never the id or the path (the path embeds the workspace id).
  const removalReports = () => report.mock.calls.filter((c) => (c[1] as { op?: string }).op === "git-data-marker-removal-incomplete");

  it.each([
    ["account erasure (every workspace)", undefined, "account"],
    ["member removal (one workspace)", WS, "workspace"],
  ] as const)("%s: a failed removal is reported once, prefix and count only", (_n, workspace, scope) => {
    const p = gitDataMarkerPath("backup-pending", WS, ALICE);
    mkdirSync(p, { recursive: true });
    writeFileSync(join(p, "x"), "");
    expect(removeUserGitDataMarkers(ALICE, workspace).failed).toBe(1);
    const calls = removalReports();
    expect(calls).toHaveLength(1);
    expect(calls[0]![0]).toBeNull();
    expect((calls[0]![1] as { extra: unknown }).extra).toEqual({ scope, userIdHashPrefix: expect.stringMatching(/^[0-9a-f]{8}$/), failed: 1 });
    expect(JSON.stringify(calls)).not.toContain(ALICE);
    expect(JSON.stringify(calls)).not.toContain(".soleur-markers");
    expect(JSON.stringify(calls)).not.toContain(WS);
  });

  it("a clean removal reports nothing", () => {
    writeGitDataMarker("backup-pending", WS, ALICE);
    expect(removeUserGitDataMarkers(ALICE)).toEqual({ failed: 0 });
    expect(removalReports()).toEqual([]);
  });

  it("never throws: a bad root (with a workspace id too) or an unsafe user id is one counted, reported failure", () => {
    vi.stubEnv("WORKTREE_ROOT", "relative/worktrees");
    expect(() => removeUserGitDataMarkers(ALICE, WS)).not.toThrow();
    expect(removeUserGitDataMarkers(ALICE, WS).failed).toBe(1);
    vi.stubEnv("WORKTREE_ROOT", join(sandbox, "wt"));
    writeGitDataMarker("backup-pending", WS, ALICE);
    expect(removeUserGitDataMarkers("../escape").failed).toBe(1);
    expect(removalReports().length).toBeGreaterThanOrEqual(2);
  });
});

describe("erasure tombstones (CLO M2, #13975)", () => {
  const tombDir = () => join(gitDataMarkerRoot(), ".erased");

  it("writeWorkspaceErasureTombstone writes .soleur-markers/.erased/<sha256 hex of the lowercased id>, no raw id", () => {
    expect(writeWorkspaceErasureTombstone(WS.toUpperCase())).toBe(true);
    const want = createHash("sha256").update(WS.toLowerCase()).digest("hex");
    expect(workspaceErasureTombstoneName(WS)).toBe(want);
    expect(readdirSync(tombDir())).toEqual([want]);
    expect(readdirSync(join(sandbox, "wt"), { recursive: true }).join("\n")).not.toContain(WS);
    expect(report).not.toHaveBeenCalled();
  });

  it("a failed write is reported once on the message path (prefix only) and never thrown", () => {
    mkdirSync(gitDataMarkerRoot(), { recursive: true });
    writeFileSync(tombDir(), "not-a-dir"); // mkdir of .erased fails (EEXIST / ENOTDIR)
    expect(() => writeWorkspaceErasureTombstone(WS)).not.toThrow();
    expect(writeWorkspaceErasureTombstone(WS)).toBe(false);
    const calls = report.mock.calls.filter((c) => (c[1] as { op?: string }).op === "workspace-erasure-tombstone-write");
    expect(calls).toHaveLength(2);
    expect(calls[0]![0]).toBeNull();
    expect((calls[0]![1] as { extra: { workspaceIdHashPrefix: string } }).extra.workspaceIdHashPrefix).toMatch(/^[0-9a-f]{8}$/);
    expect(JSON.stringify(calls)).not.toContain(WS);
  });

  it("reapWorkspaceTenantArtifacts (account erasure) writes the tombstone; deleteWorkspace (tree only) does not", async () => {
    vi.stubEnv("HOME", join(sandbox, "home"));
    vi.stubEnv("CLAUDE_CONFIG_DIR", "");
    await deleteWorkspace(WS2);
    expect(existsSync(tombDir())).toBe(false);
    mkdirSync(join(sandbox, "wt", WS));
    await reapWorkspaceTenantArtifacts(WS);
    expect(readdirSync(tombDir())).toEqual([workspaceErasureTombstoneName(WS)]);
  });
});
