// #13364 (AC-10, CTO T1, CLO L7(c)): reapWorkspaceTenantArtifacts(id) removes, on THIS host, every
// tenant artifact of a deleted workspace id: the tree and its `.orphaned-<ts>` siblings under every
// reap root, the session-transcript entries `<T>/<claudeProjectSlug(root/id)>` and `<slug>-*`, and the
// `.dsar-export-<id>-<uuid>` temp dirs. It never follows a symlink and never touches another tenant.
// deleteWorkspace (repo/disconnect, a LIVE user) stays tree-only. Real filesystem under mkdtemp.
import { describe, test, expect, beforeEach, afterEach, vi } from "vitest";
import { execFileSync } from "node:child_process";
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join, resolve } from "path";
import { __resetApprovedPushRunsForTests } from "../server/approved-push-runs";

const ID = "abcdef01-2222-4333-8444-5555555555ab";
const OTHER = "abcdef01-2222-4333-8444-5555555555ac";
const EXPORT_UUID = "0f0e0d0c-1111-4222-8333-444444444444";

let sandbox: string;
let wsRoot: string;
let wtRoot: string;
let projects: string;
const saved = {
  ws: process.env.WORKSPACES_ROOT,
  wt: process.env.WORKTREE_ROOT,
  home: process.env.HOME,
  cfg: process.env.CLAUDE_CONFIG_DIR,
};

function seedDir(p: string): string {
  mkdirSync(join(p, "sub"), { recursive: true });
  writeFileSync(join(p, "sub", "f.txt"), "x");
  return p;
}
const slug = (p: string) => p.replaceAll("/", "-");

beforeEach(() => {
  sandbox = mkdtempSync(join(tmpdir(), "soleur-tenant-reap-"));
  wsRoot = join(sandbox, "workspaces");
  wtRoot = join(sandbox, "worktrees");
  const home = join(sandbox, "home");
  projects = join(home, ".claude", "projects");
  mkdirSync(wsRoot);
  mkdirSync(wtRoot);
  mkdirSync(projects, { recursive: true });
  process.env.WORKSPACES_ROOT = wsRoot;
  process.env.WORKTREE_ROOT = wtRoot;
  process.env.HOME = home;
  delete process.env.CLAUDE_CONFIG_DIR;
});

afterEach(() => {
  __resetApprovedPushRunsForTests();
  vi.resetModules();
  for (const [k, v] of [
    ["WORKSPACES_ROOT", saved.ws],
    ["WORKTREE_ROOT", saved.wt],
    ["HOME", saved.home],
    ["CLAUDE_CONFIG_DIR", saved.cfg],
  ] as const) {
    if (v === undefined) delete process.env[k];
    else process.env[k] = v;
  }
  rmSync(sandbox, { recursive: true, force: true });
});

describe("reapWorkspaceTenantArtifacts", () => {
  test("removes trees, orphans, transcripts (+ `-*` siblings) and export temp dirs; leaves other tenants", async () => {
    const tree1 = seedDir(join(wsRoot, ID));
    const tree2 = seedDir(join(wtRoot, ID));
    const orphan = seedDir(join(wtRoot, `${ID}.orphaned-1764633600000`));
    const t1 = seedDir(join(projects, slug(join(wsRoot, ID))));
    const t2 = seedDir(join(projects, slug(join(wtRoot, ID)) + "-knowledge-base"));
    const exp = seedDir(join(wtRoot, `.dsar-export-${ID}-${EXPORT_UUID}`));
    // must survive
    const otherTree = seedDir(join(wsRoot, OTHER));
    const otherT = seedDir(join(projects, slug(join(wsRoot, OTHER))));
    const otherExp = seedDir(join(wtRoot, `.dsar-export-${OTHER}-${EXPORT_UUID}`));
    const lookalike = seedDir(join(projects, `${slug(join(wsRoot, ID))}x`)); // not `-`: not a sibling
    const badExp = seedDir(join(wtRoot, `.dsar-export-${ID}-notauuid`));

    const { reapWorkspaceTenantArtifacts } = await import("../server/workspace");
    await reapWorkspaceTenantArtifacts(ID.toUpperCase());

    for (const p of [tree1, tree2, orphan, t1, t2, exp]) expect(existsSync(p), p).toBe(false);
    for (const p of [otherTree, otherT, otherExp, lookalike, badExp, projects]) expect(existsSync(p), p).toBe(true);
  });

  test("a symlinked transcript entry is unlinked, never followed (its target survives)", async () => {
    const outside = seedDir(join(sandbox, "outside"));
    const link = join(projects, slug(join(wsRoot, ID)));
    symlinkSync(outside, link);
    const { reapWorkspaceTenantArtifacts } = await import("../server/workspace");
    await reapWorkspaceTenantArtifacts(ID);
    expect(() => lstatSync(link)).toThrow();
    expect(readFileSync(join(outside, "sub", "f.txt"), "utf8")).toBe("x");
  });

  test("nothing present anywhere resolves (a missing entry counts as success), even with no transcripts dir", async () => {
    rmSync(join(sandbox, "home", ".claude"), { recursive: true, force: true });
    const { reapWorkspaceTenantArtifacts } = await import("../server/workspace");
    await expect(reapWorkspaceTenantArtifacts(ID)).resolves.toBeUndefined();
  });

  test("refuses a non-UUID id before touching anything", async () => {
    const { reapWorkspaceTenantArtifacts } = await import("../server/workspace");
    await expect(reapWorkspaceTenantArtifacts("../etc")).rejects.toThrow(/Invalid workspaceId/);
  });

  // E6 (PR #13387 review): a transcript entry moved aside by a failed earlier reap (`<slug>.orphaned-<ms>`), or
  // a session cwd under a moved-aside tree, must be reaped too, in EVERY transcripts dir, for the raw AND the
  // canonical spelling of a symlinked reap root. A lookalike suffix is never matched.
  test("`<slug>.orphaned-<digits>` siblings are reaped in two transcript dirs, through a symlinked reap root", async () => {
    const realWs = join(sandbox, "real-workspaces");
    rmSync(wsRoot, { recursive: true, force: true });
    mkdirSync(realWs);
    symlinkSync(realWs, wsRoot);
    const cfg = join(sandbox, "cfg");
    const projects2 = join(cfg, "projects");
    mkdirSync(projects2, { recursive: true });
    process.env.CLAUDE_CONFIG_DIR = cfg;

    const rawSlug = slug(join(wsRoot, ID));
    const canonSlug = slug(join(realWs, ID));
    const gone = [
      seedDir(join(projects, `${rawSlug}.orphaned-1764633600000`)),
      seedDir(join(projects2, `${canonSlug}.orphaned-1764633600123`)),
      seedDir(join(projects2, `${rawSlug}-sub.orphaned-1764633600999`)),
      seedDir(join(projects, rawSlug)),
      seedDir(join(projects2, canonSlug)),
    ];
    const kept = [
      seedDir(join(projects, `${rawSlug}.orphaned-abc`)),
      seedDir(join(projects2, `${canonSlug}.orphaned-`)),
      seedDir(join(projects, `${slug(join(wsRoot, OTHER))}.orphaned-1764633600000`)),
      seedDir(join(projects2, `${canonSlug}x.orphaned-1764633600000`)),
    ];

    const { reapWorkspaceTenantArtifacts } = await import("../server/workspace");
    await reapWorkspaceTenantArtifacts(ID);

    for (const p of gone) expect(existsSync(p), p).toBe(false);
    for (const p of kept) expect(existsSync(p), p).toBe(true);
  });

  describe("private copies of approved pushes (#14597)", () => {
    const RUN2 = "0f0e0d0c-1111-4222-8333-555555555555";
    const seedRun = (name: string) => seedDir(join(wtRoot, ".soleur-push", name));

    test("removes every `run-<id>-*` of this workspace, also one that was set aside; leaves another workspace's and a lookalike", async () => {
      const gone = [seedRun(`run-${ID}-${EXPORT_UUID}`), seedRun(`run-${ID}-${RUN2}`), seedRun(`run-${ID}-${RUN2}.orphaned-1764633600000`), seedRun(`run-${ID}-${RUN2}.orphaned-1764633600000.orphaned-1764633600999`)];
      const kept = [seedRun(`run-${OTHER}-${EXPORT_UUID}`), seedRun(`run-${ID}-notauuid`)];
      const { reapWorkspaceTenantArtifacts } = await import("../server/workspace");
      await reapWorkspaceTenantArtifacts(ID);
      for (const p of gone) expect(existsSync(p), p).toBe(false);
      for (const p of kept) expect(existsSync(p), p).toBe(true);
    });

    test("ends a preparing run and waits for a started one before its directory goes; another workspace's run goes on", async () => {
      const { reapWorkspaceTenantArtifacts } = await import("../server/workspace");
      const { beginApprovedPushRun } = await import("../server/approved-push-runs");
      const run = (userId: string, workspaceId: string) => beginApprovedPushRun({ userId, conversationId: "c", workspaceId });
      const [preparing, started, other] = [run("u1", ID), run("u2", ID), run("u3", OTHER)];
      started.markPushStarted();
      const dirs = [preparing, started].map((r) => seedRun(`run-${ID}-${r.id}`));
      let stillThere: boolean[] = [];
      preparing.signal.addEventListener("abort", () => preparing.finish());
      setTimeout(() => {
        stillThere = dirs.map((d) => existsSync(d));
        started.finish();
      }, 150);
      await reapWorkspaceTenantArtifacts(ID);
      expect(preparing.ended?.endedBy).toBe("workspace_erased");
      expect(started.ended).toBeUndefined();
      expect(stillThere).toEqual([true, true]);
      for (const d of dirs) expect(existsSync(d), d).toBe(false);
      expect(other.ended).toBeUndefined();
      other.finish();
    });

    test("a run that does not settle before the deadline makes the erasure fail under the approved-push label, so it is tried again", async () => {
      const { reapWorkspaceTenantArtifacts, WorkspaceReapError, REAP_DEADLINE_MS } = await import("../server/workspace");
      const { beginApprovedPushRun } = await import("../server/approved-push-runs");
      const stuck = beginApprovedPushRun({ userId: "u1", conversationId: "c", workspaceId: ID });
      stuck.markPushStarted();
      const realNow = Date.now;
      let calls = 0;
      // Every read of the clock is one whole deadline later than the one before.
      const now = vi.spyOn(Date, "now").mockImplementation(() => realNow() + calls++ * (REAP_DEADLINE_MS + 1));
      try {
        const err = await reapWorkspaceTenantArtifacts(ID).catch((e: unknown) => e);
        expect(err).toBeInstanceOf(WorkspaceReapError);
        expect((err as InstanceType<typeof WorkspaceReapError>).failures).toContainEqual({ root: "approved-push", kind: "timeout" });
      } finally {
        now.mockRestore();
        stuck.finish();
      }
    });

    test("a linked push root is unlinked and nothing behind it is touched", async () => {
      const outside = seedDir(join(sandbox, "outside", `run-${ID}-${EXPORT_UUID}`));
      symlinkSync(join(sandbox, "outside"), join(wtRoot, ".soleur-push"));
      const { reapWorkspaceTenantArtifacts } = await import("../server/workspace");
      await reapWorkspaceTenantArtifacts(ID);
      expect(() => lstatSync(join(wtRoot, ".soleur-push"))).toThrow();
      expect(existsSync(outside)).toBe(true);
    });
  });

  test("deleteWorkspace (repo/disconnect, a live user) stays tree-only: transcripts and export temp dirs survive", async () => {
    const tree = seedDir(join(wsRoot, ID));
    const t1 = seedDir(join(projects, slug(join(wsRoot, ID))));
    const exp = seedDir(join(wtRoot, `.dsar-export-${ID}-${EXPORT_UUID}`));
    const { deleteWorkspace } = await import("../server/workspace");
    await deleteWorkspace(ID);
    expect(existsSync(tree)).toBe(false);
    expect(existsSync(t1)).toBe(true);
    expect(existsSync(exp)).toBe(true);
  });
});

describe("claudeProjectSlug is defined exactly once (imported, never duplicated)", () => {
  test("one definition repo-wide, exported from server/agent-outer-wrap.ts", () => {
    const appRoot = resolve(__dirname, "..");
    let out = "";
    try {
      out = execFileSync(
        "grep",
        ["-rlE", "function claudeProjectSlug|const claudeProjectSlug|claudeProjectSlug *=", "server", "lib", "app"],
        { cwd: appRoot, encoding: "utf8" },
      );
    } catch (e) {
      out = (e as { stdout?: string }).stdout ?? "";
    }
    expect(out.trim().split("\n").filter(Boolean)).toEqual(["server/agent-outer-wrap.ts"]);
    expect(readFileSync(join(appRoot, "server/agent-outer-wrap.ts"), "utf8")).toMatch(/^export function claudeProjectSlug\(/m);
  });
});
