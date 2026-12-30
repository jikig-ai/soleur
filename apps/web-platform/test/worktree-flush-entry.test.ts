// The entry point of ADR-358's one-shot container (#12870), run as ci-deploy.sh runs it: argv and environment in, one result line
// and an exit code out. The mount proof, the database, the store, the tree reader and the reporting to Sentry are replaced.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import * as Sentry from "@sentry/nextjs";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";

const h = vi.hoisted(() => ({
  mounted: vi.fn(() => true),
  rpc: vi.fn(),
  members: vi.fn(),
  table: vi.fn(),
  listStore: vi.fn(),
  snapshot: vi.fn(),
  report: vi.fn(),
  disconnected: vi.fn(),
}));
vi.mock("../sentry.server.config", () => ({}));
vi.mock("@/server/crash-handlers", () => ({ installCrashHandlers: () => undefined }));
vi.mock("@/server/workspaces-mount", () => ({ defaultRootProofSys: {}, mountedOnWorkspacesMapper: h.mounted }));
vi.mock("@/lib/supabase/service", () => ({
  getServiceClient: () => ({ from: () => ({ select: () => ({ eq: () => ({ maybeSingle: h.disconnected }) }) }) }),
  createServiceClient: () => ({ rpc: h.rpc, from: (t: string) => (h.table(t), { select: () => ({ eq: h.members }) }) }),
}));
vi.mock("@/server/git-data-client", () => ({ listGitDataStore: h.listStore }));
vi.mock("@/server/worktree-snapshot", async (orig) => ({ ...(await orig<object>()), snapshotWorkspace: h.snapshot }));
vi.mock("@/server/observability", async (orig) => ({ ...(await orig<object>()), reportSilentFallback: h.report }));

const GEN = "prod-20261201T000000Z-1";
const TREE = "00000000-0000-4000-8000-000000000001";
const argv = process.argv;
let dir = "";

beforeEach(() => {
  dir = fs.mkdtempSync(path.join(os.tmpdir(), "flush-entry-"));
  fs.mkdirSync(path.join(dir, "root", TREE), { recursive: true });
  vi.resetModules();
  h.mounted.mockReset().mockReturnValue(true);
  h.rpc.mockReset().mockResolvedValue({ data: false, error: null });
  h.members.mockReset().mockResolvedValue({ count: 1, error: null });
  h.listStore.mockReset().mockResolvedValue({ kind: "listed", refs: [] });
  h.snapshot.mockReset().mockResolvedValue({
    units: [{ kind: "main", state: "clean" }],
    reflogOnlyCommits: 0, ignoredEntries: 0, outsideWorktrees: 0, indexLocks: 0, tmpPacks: 0, bytes: 1, changedWhileRead: false, edits: false, mark: "c".repeat(64),
  });
  h.report.mockReset();
  h.disconnected.mockReset().mockResolvedValue({ data: { repo_disconnected_at: null }, error: null });
  for (const [k, v] of Object.entries({
    SOLEUR_HOST_KEY: "web-3", SOLEUR_HOST_PRIVATE_IP: "10.0.1.12", SOLEUR_HOST_ROSTER: JSON.stringify({ "web-2": "10.0.1.11", "web-3": "10.0.1.12" }),
    SOLEUR_FLUSH_HOST: "web-3", SOLEUR_FLUSH_GENERATION: GEN, SOLEUR_FLUSH_SCRATCH: dir, WORKTREE_ROOT: path.join(dir, "root"),
    GIT_DATA_STORE_ENABLED: "true", GIT_DATA_SSH_HOST_KEY: makeEd25519Pin(), GIT_TRANSPORT_SSH_PRIVATE_KEY: "synthetic",
  })) vi.stubEnv(k, v);
});
afterEach(() => {
  process.argv = argv;
  vi.unstubAllEnvs();
  vi.restoreAllMocks();
  fs.rmSync(dir, { recursive: true, force: true });
});

let printed = "";
async function run(verb = "count"): Promise<{ code: number; result: Record<string, unknown> | null }> {
  process.argv = ["node", "worktree-flush.cjs", verb];
  let out = "";
  vi.spyOn(process.stderr, "write").mockReturnValue(true);
  vi.spyOn(process.stdout, "write").mockImplementation(((text: string, cb?: () => void) => ((out += text), cb?.(), true)) as typeof process.stdout.write);
  const code = await new Promise<number>((resolve) => {
    vi.spyOn(process, "exit").mockImplementation(((c: number) => resolve(c)) as unknown as typeof process.exit);
    void import("@/server/worktree-flush");
  });
  printed = out;
  const lines = out.split("\n").filter((l) => l.startsWith("WORKTREE_FLUSH_RESULT "));
  expect(lines.length).toBeLessThanOrEqual(1);
  return { code, result: lines.length === 0 ? null : JSON.parse(lines[0].slice("WORKTREE_FLUSH_RESULT ".length)) };
}

describe("worktree-flush count", () => {
  test("a clean root: exit 0 and one complete result for this copy", async () => {
    expect(await run()).toMatchObject({
      code: 0,
      result: { status: "complete", copy: { host: "web-3", generation: GEN }, totals: { listed: 1, clean: 1, unflushed: 0 } },
    });
    const root = path.join(dir, "root");
    expect(h.mounted).toHaveBeenCalledWith(root, expect.anything());
    expect(JSON.stringify(h.rpc.mock.calls)).toContain(TREE);
    expect(h.table).toHaveBeenCalledWith("workspace_members");
    expect(h.members).toHaveBeenCalledWith("workspace_id", TREE);
    expect(h.listStore).toHaveBeenCalledWith(TREE);
    expect(h.snapshot).toHaveBeenCalledWith(expect.objectContaining({ treeDir: path.join(root, TREE), scratchDir: dir, savedTips: [] }));
  });

  test("the pre-flip trees are read from their own root", async () => {
    const root = path.join(dir, "before");
    fs.mkdirSync(path.join(root, TREE), { recursive: true });
    vi.stubEnv("SOLEUR_FLUSH_GENERATION", "workspaces");
    vi.stubEnv("WORKSPACES_ROOT", root);
    expect(await run()).toMatchObject({ code: 0, result: { copy: { generation: "workspaces" }, totals: { listed: 1 } } });
    expect(h.mounted).toHaveBeenCalledWith(root, expect.anything());
    expect(h.snapshot).toHaveBeenCalledWith(expect.objectContaining({ treeDir: path.join(root, TREE) }));
  });

  test("a store that is down is asked three times, not once per tree", async () => {
    for (let i = 2; i <= 6; i++) fs.mkdirSync(path.join(dir, "root", TREE.replace(/1$/, String(i))));
    h.listStore.mockResolvedValue({ kind: "failed", reason: "store_unreadable" });
    expect(await run()).toMatchObject({ code: 0, result: { totals: { listed: 6, clean: 0, unflushed: 6 } } });
    expect(h.listStore).toHaveBeenCalledTimes(3);
  });

  test("a listing that works again starts the three over", async () => {
    for (let i = 2; i <= 6; i++) fs.mkdirSync(path.join(dir, "root", TREE.replace(/1$/, String(i))));
    const works = await h.listStore("x");
    h.listStore.mockReset().mockResolvedValue({ kind: "failed", reason: "store_unreadable" });
    for (const v of [0, 0, 1]) v === 0 ? h.listStore.mockResolvedValueOnce({ kind: "failed", reason: "store_unreadable" }) : h.listStore.mockResolvedValueOnce(works);
    await run();
    expect(h.listStore).toHaveBeenCalledTimes(6);
  });

  test("a failure that nothing foresaw exits 1 without a result", async () => {
    h.members.mockImplementation(() => { throw new Error("x"); });
    h.rpc.mockResolvedValue({ data: true, error: null });
    vi.doMock("@/server/git-data-markers", async (orig) => ({ ...(await orig<object>()), hasWorkspaceErasureTombstone: () => { throw new Error("x"); } }));
    try {
      expect(await run()).toEqual({ code: 1, result: null });
      expect(h.report).toHaveBeenCalledTimes(1);
    } finally {
      vi.doUnmock("@/server/git-data-markers");
    }
  });

  test.each<[string, () => void, string]>([
    ["a root that is not on the encrypted volume", () => h.mounted.mockReturnValue(false), "root_not_mounted"],
    ["another host's name", () => vi.stubEnv("SOLEUR_FLUSH_HOST", "web-2"), "host_unverified"],
    ["the store switched off", () => vi.stubEnv("GIT_DATA_STORE_ENABLED", "false"), "store_disabled"],
    ["no transport key", () => vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", ""), "config_missing"],
    ["a malformed host key pin", () => vi.stubEnv("GIT_DATA_SSH_HOST_KEY", "x"), "config_missing"],
    ["a generation outside the grammar", () => vi.stubEnv("SOLEUR_FLUSH_GENERATION", "latest"), "config_missing"],
  ])("%s: exit 3 and no totals", async (_label, arrange, reason) => {
    arrange();
    const { code, result } = await run();
    expect(code).toBe(3);
    expect(result).toMatchObject({ status: "unknown", reason });
    expect(result).not.toHaveProperty("totals");
    expect(h.report).toHaveBeenCalledTimes(1);
    expect(h.snapshot).not.toHaveBeenCalled();
  });

  test.each<[string, () => void]>([
    ["the members", () => h.members.mockResolvedValue({ count: null, error: { message: "x" } })],
    ["the owner", () => h.rpc.mockResolvedValue({ data: null, error: { message: "x", code: "x" } })],
  ])("a failed database read of %s leaves the tree unflushed", async (_label, arrange) => {
    arrange();
    expect(await run()).toMatchObject({ code: 0, result: { totals: { clean: 0, unflushed: 1 } } });
    expect(h.snapshot).not.toHaveBeenCalled();
  });

  test("an event of this process carries no breadcrumb: the owner read has the workspace id in its URL", async () => {
    const sent: Sentry.ErrorEvent[] = [];
    Sentry.init({ dsn: "https://key@sentry.invalid/1", defaultIntegrations: false, beforeSend: (event) => (sent.push(event), null) });
    Sentry.addBreadcrumb({ category: "http", data: { "http.query": `?workspace_id=eq.${TREE}` } });
    expect(JSON.stringify(Sentry.getIsolationScope().getScopeData().breadcrumbs)).toContain(TREE);
    h.mounted.mockReturnValue(false);
    h.report.mockImplementation(() => void Sentry.captureMessage("during"));
    await run();
    expect(sent.map((event) => event.message)).toEqual(["during"]);
    expect(JSON.stringify(sent[0])).not.toContain(TREE);
  });

  test("an unknown verb counts nothing", async () => {
    expect(await run("flush")).toEqual({ code: 2, result: null });
  });
});

describe("the carry step's two looks (#14806)", () => {
  const verdicts = () => path.join(dir, "verdicts");
  const file = (name = GEN) => fs.readFileSync(path.join(verdicts(), name), "utf8");
  beforeEach(() => {
    fs.mkdirSync(verdicts());
    vi.stubEnv("SOLEUR_CARRY_DIR", verdicts());
    vi.stubEnv("SOLEUR_CARRY_SECONDS", "30");
  });

  test("the check writes one line per copy to this generation's file, and no id to its output", async () => {
    expect(await run("carry-check")).toEqual({ code: 0, result: null });
    expect(file()).toBe(`${TREE} saved ${"c".repeat(64)}\n`);
    expect(fs.statSync(path.join(verdicts(), GEN)).mode & 0o777).toBe(0o600);
    expect(printed).toContain("WORKTREE_CARRY_CHECK complete\n");
    expect(printed).not.toContain(TREE);
  });

  test("a disconnect recorded after the copy was made", async () => {
    h.disconnected.mockResolvedValue({ data: { repo_disconnected_at: new Date(Date.now() + 3_600_000).toISOString() }, error: null });
    await run("carry-check");
    expect(file()).toMatch(new RegExp(`^${TREE} disconnected [0-9]+\\.[0-9]+\n$`));
    expect(h.snapshot).not.toHaveBeenCalled();
  });

  test("a disconnect time that cannot be read is reported nowhere: such a report would name one copy", async () => {
    h.disconnected.mockResolvedValue({ data: null, error: { code: "42703", message: TREE } });
    h.snapshot.mockRejectedValue(new Error(TREE));
    expect((await run("carry-check")).code).toBe(0);
    expect(file()).toBe(`${TREE} move live unread\n`);
    expect(h.report).not.toHaveBeenCalled();
    expect(printed).not.toContain(TREE);
  });

  test("nothing this process captures reaches Sentry", async () => {
    const sent: Sentry.ErrorEvent[] = [];
    Sentry.init({ dsn: "https://key@sentry.invalid/1", defaultIntegrations: false, beforeSend: (event) => (sent.push(event), null) });
    h.snapshot.mockImplementation(async () => {
      Sentry.captureMessage(TREE);
      throw new Error("x");
    });
    await run("carry-check");
    await Sentry.flush(1_000);
    expect(sent).toEqual([]);
  });

  test.each<[string, () => void, string]>([
    ["the store switched off", () => vi.stubEnv("GIT_DATA_STORE_ENABLED", "false"), "store_disabled"],
    ["a root that is not on the encrypted volume", () => h.mounted.mockReturnValue(false), "root_not_mounted"],
    ["a generation outside the grammar", () => vi.stubEnv("SOLEUR_FLUSH_GENERATION", "../x"), "config_missing"],
    ["no time", () => vi.stubEnv("SOLEUR_CARRY_SECONDS", ""), "config_missing"],
  ])("%s: exit 3, the reason, and no line", async (_name, arrange, reason) => {
    arrange();
    expect(await run("carry-check")).toEqual({ code: 3, result: null });
    expect(printed).toContain(`WORKTREE_CARRY_CHECK ${reason}\n`);
    expect(fs.readdirSync(verdicts()).map((n) => file(n)).join("")).toBe("");
  });

  test("the recheck names the saved copies that did not change, without the database or the store", async () => {
    const other = TREE.replace(/1$/, "2");
    fs.mkdirSync(path.join(dir, "root", other));
    const { copyMark } = await import("@/server/worktree-snapshot");
    const line = (id: string) => `${id} saved ${copyMark(path.join(dir, "root", id), Date.now() + 10_000)}\n`;
    fs.writeFileSync(path.join(verdicts(), GEN), line(TREE) + line(other));
    fs.writeFileSync(path.join(dir, "root", other, "late"), "x");
    for (const name of ["GIT_DATA_STORE_ENABLED", "GIT_DATA_SSH_HOST_KEY", "SOLEUR_HOST_ROSTER"]) vi.stubEnv(name, "");
    expect((await run("carry-recheck")).code).toBe(0);
    expect(file(`${GEN}.same`)).toBe(`${TREE}\n`);
    expect([h.rpc, h.members, h.disconnected, h.listStore].map((f) => f.mock.calls.length)).toEqual([0, 0, 0, 0]);
    expect(printed).not.toContain(TREE);
  });
});
