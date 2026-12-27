// The entry point of ADR-357's one-shot container (#12870), run as ci-deploy.sh runs it: argv and environment in, one result line
// and an exit code out. Only the mount proof, the database, the store and the tree reader are replaced.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";

const h = vi.hoisted(() => ({
  mounted: vi.fn(() => true),
  rpc: vi.fn(),
  members: vi.fn(),
  listStore: vi.fn(),
  snapshot: vi.fn(),
  report: vi.fn(),
}));
vi.mock("../sentry.server.config", () => ({}));
vi.mock("@/server/crash-handlers", () => ({ installCrashHandlers: () => undefined }));
vi.mock("@/server/workspaces-mount", () => ({ defaultRootProofSys: {}, mountedOnWorkspacesMapper: h.mounted }));
vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({ rpc: h.rpc, from: () => ({ select: () => ({ eq: h.members }) }) }),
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
    reflogOnlyCommits: 0, ignoredEntries: 0, outsideWorktrees: 0, indexLocks: 0, tmpPacks: 0, bytes: 1,
  });
  h.report.mockReset();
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

async function run(verb = "count"): Promise<{ code: number; result: Record<string, unknown> | null }> {
  process.argv = ["node", "worktree-flush.cjs", verb];
  let out = "";
  vi.spyOn(process.stderr, "write").mockReturnValue(true);
  vi.spyOn(process.stdout, "write").mockImplementation(((text: string, cb?: () => void) => ((out += text), cb?.(), true)) as typeof process.stdout.write);
  const code = await new Promise<number>((resolve) => {
    vi.spyOn(process, "exit").mockImplementation(((c: number) => resolve(c)) as unknown as typeof process.exit);
    void import("@/server/worktree-flush");
  });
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

  test("an unknown verb counts nothing", async () => {
    expect(await run("flush")).toEqual({ code: 2, result: null });
  });
});
