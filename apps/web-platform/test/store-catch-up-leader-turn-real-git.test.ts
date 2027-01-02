// #15006 (R3, R10, R14; CPO condition 4b): what follows the step in the same turn. Real git and the real end-of-turn commit, save,
// card, agent text and erasure; only the ssh transport, the database answers and the alert sink are replaced. No GitHub: the turn's
// push stops after its commit, because the workspace has no installation. That the leader path skips its pull is pinned in
// test/agent-runner-reprovision.test.ts.
import { execFileSync } from "node:child_process";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { SupabaseClient } from "@supabase/supabase-js";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";
import { runGitDataLocal, type GitDataTransportOpts } from "./helpers/git-data-local-transport";
import { buildOriginAndStore, realGit } from "./helpers/git-data-real-git-fixture";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";

const H = vi.hoisted(() => ({ transport: vi.fn(), report: vi.fn(), prune: vi.fn() }));
vi.mock("@/server/observability", async (original) => ({
  ...(await original<typeof import("@/server/observability")>()),
  reportSilentFallback: H.report,
  infoSilentFallback: vi.fn(),
}));
vi.mock("@/server/logger", async (original) => {
  const quiet = { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn(), child: () => quiet };
  return { ...(await original<typeof import("@/server/logger")>()), default: quiet, createChildLogger: () => quiet };
});
vi.mock("@/lib/supabase/tenant", async (original) => {
  const chain = { eq: () => chain, maybeSingle: async () => ({ data: { id: "u" }, error: null }) };
  return {
    ...(await original<typeof import("@/lib/supabase/tenant")>()),
    getFreshTenantClient: async () => ({ from: () => ({ select: () => chain }), rpc: async () => ({ data: true, error: null }) }),
  };
});
vi.mock("@/server/git-auth", async (original) => ({
  ...(await original<typeof import("@/server/git-auth")>()),
  gitWithPrivateKeyAuth: H.transport,
  sshWithPrivateKeyAuth: async () => Buffer.from(""),
}));
vi.mock("@/server/resolve-installation-id", () => ({ resolveInstallationId: async () => null }));
vi.mock("@/server/kb-semantic-service", () => ({ pruneDeletedKbSemanticDocs: H.prune }));

import { hasGitDataMarker } from "@/server/git-data-markers";
import { replicateToGitData } from "@/server/git-data-replication";
import { RESCUE_BRANCH_PREFIX } from "@/server/git-data-rescue";
import { skipPull, syncPush } from "@/server/session-sync";
import { bringCopyUpToSavedWork } from "@/server/store-catch-up";
import { __resetCatchUpStateForTests } from "@/server/store-catch-up-state";
import { reapWorkspaceTenantArtifacts } from "@/server/workspace";
import {
  resolveWorkspaceStorageNoticeVariant,
  WORKSPACE_LOCAL_CHANGE_DIRECTIVE,
  WORKSPACE_RESCUE_BRANCH_DIRECTIVE,
  WORKSPACE_SET_ASIDE_BRIDGE,
  WORKSPACE_STORAGE_PROMPT_DIRECTIVES,
  workspaceStoragePromptDirective,
} from "@/server/workspace-storage-notice";

const WS = "11111111-1111-4111-8111-111111111111";
const USER = "77777777-7777-4777-8777-777777777777";
const heads = `refs/soleur/worktrees/${USER}/heads`;
const PLAN = "knowledge-base/plan.md";
const OLD = "knowledge-base/old.md";

let root = "";
let copy = "";
let other = "";
let store = "";
const { git, commit } = realGit({ exec: execFileSync, gitFixtureEnv, root: () => root });
const read = (file: string) => readFileSync(join(copy, file), "utf8");
const card = () => resolveWorkspaceStorageNoticeVariant(WS, USER);
const agentText = () => workspaceStoragePromptDirective(USER, WS, copy);
/** The paging alert only: the save also reports, once, that it kept the other version. */
const alerts = () => H.report.mock.calls.map((c) => c[1]).filter((o) => o.op === "git-data-unavailable");
const start = () =>
  bringCopyUpToSavedWork({ userId: USER, workspaceId: WS, workspacePath: copy, installationId: async () => null });
/** The end of a turn on the leader path: the commit of `knowledge-base/`, then the save. */
async function endTurn() {
  await syncPush(USER, copy, {} as SupabaseClient, WS);
  await replicateToGitData({ workspacePath: copy, workspaceId: WS, worktreeId: USER, leaseGeneration: 1, userId: USER });
}
const inStore = (sha: string) => git(store, ["for-each-ref", "--contains", sha, "--format=%(refname)"]) !== "";

beforeEach(() => {
  vi.clearAllMocks();
  __resetCatchUpStateForTests();
  root = mkdtempSync(join(tmpdir(), "store-catch-up-turn-"));
  const origin = join(root, "origin");
  const roots = join(root, "worktrees");
  store = join(root, "stores", `${WS}.git`);
  copy = join(roots, WS);
  other = join(root, "other-host");
  mkdirSync(join(root, "stores"));
  mkdirSync(roots);
  buildOriginAndStore({ git, commit }, { root, origin, store, advertisePushOptions: true });
  mkdirSync(join(origin, "knowledge-base"));
  commit(origin, PLAN, "first\n");
  commit(origin, OLD, "first\n");
  for (const dir of [copy, other]) git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, dir]);
  git(copy, ["config", "user.name", "A User"]);
  git(copy, ["config", "user.email", "user@example.com"]);
  // The erasure looks for transcripts in the home folder (T10).
  vi.stubEnv("HOME", root);
  vi.stubEnv("WORKTREE_ROOT", roots);
  vi.stubEnv("WORKSPACES_ROOT", roots);
  vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
  vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", "transport-key");
  vi.stubEnv("GIT_PROVISION_SSH_PRIVATE_KEY", "provision-key");
  vi.stubEnv("GIT_DATA_SSH_HOST", "10.0.1.20");
  vi.stubEnv("GIT_DATA_SSH_HOST_KEY", makeEd25519Pin());
  // A save reads the result as text and a fetch reads its `stdout`.
  H.transport.mockImplementation(async (args: string[], _key: string, _pin: string, o: GitDataTransportOpts) => {
    const out = runGitDataLocal(args, { exec: execFileSync, transportOpts: o, storesRoot: join(root, "stores"), fixtureRoot: root, gitFixtureEnv });
    return Object.assign(out, { stdout: out });
  });
});
afterEach(() => {
  vi.unstubAllEnvs();
  rmSync(root, { recursive: true, force: true });
});

function otherHostSaves() {
  commit(other, PLAN, "theirs\n");
  const tip = commit(other, OLD, "theirs\n");
  git(other, ["push", "-q", "--force", `file://${store}`, `HEAD:${heads}/main`]);
  return tip;
}

it("a knowledge-base file in the way: both versions kept, the agent offers the merge, and after it the card goes (4b)", async () => {
  const before = git(copy, ["rev-parse", "HEAD"]);
  const theirs = otherHostSaves();
  writeFileSync(join(copy, PLAN), "mine\n");
  rmSync(join(copy, OLD));

  // The turn starts: nothing is loaded and nothing is committed.
  expect(await start()).toEqual({ outcome: "copy_behind", cause: "local_change" });
  await skipPull(copy, WS);
  expect(H.prune).toHaveBeenCalledExactlyOnceWith(copy, WS);
  expect(git(copy, ["rev-parse", "HEAD"])).toBe(before);
  expect(git(copy, ["status", "--porcelain"]).split("\n").map((l) => l.trim()).sort()).toEqual([`D ${OLD}`, `M ${PLAN}`]);
  expect([card(), agentText()]).toEqual(["stale_workspace", WORKSPACE_LOCAL_CHANGE_DIRECTIVE]);
  expect(alerts()).toHaveLength(1);

  // It ends: the user's change is committed and saved, and the other version stays, here and in the store.
  await endTurn();
  const mine = git(copy, ["rev-parse", "HEAD"]);
  expect(git(copy, ["show", `HEAD:${PLAN}`])).toBe("mine");
  expect([inStore(mine), inStore(theirs)]).toEqual([true, true]);
  const rescue = git(copy, ["branch", "--list", `${RESCUE_BRANCH_PREFIX}*`, "--format=%(refname:short)"]);
  expect(git(copy, ["rev-parse", rescue])).toBe(theirs);

  // The next chats: the card is still there, the agent names the branch, and nobody is alerted again.
  for (let i = 0; i < 2; i++) {
    await start();
    expect([card(), agentText()]).toEqual([
      "stale_workspace",
      `${WORKSPACE_STORAGE_PROMPT_DIRECTIVES.stale_workspace} ${WORKSPACE_SET_ASIDE_BRIDGE} ${WORKSPACE_RESCUE_BRANCH_DIRECTIVE}`,
    ]);
  }
  expect(alerts()).toHaveLength(1);

  // The user agreed to the merge and chose from both versions.
  expect(() => git(copy, ["merge", "-q", rescue])).toThrow();
  writeFileSync(join(copy, PLAN), "mine and theirs\n");
  git(copy, ["add", "--", PLAN, OLD]);
  git(copy, ["commit", "-q", "-m", "both"]);
  git(copy, ["branch", "-q", "-D", rescue]);
  await endTurn();
  await start();
  expect([card(), agentText()]).toEqual([null, null]);
  expect([read(PLAN), read(OLD)]).toEqual(["mine and theirs\n", "theirs\n"]);
  expect(git(store, ["rev-parse", `${heads}/main`])).toBe(git(copy, ["rev-parse", "HEAD"]));
  expect(git(copy, ["merge-base", "--is-ancestor", theirs, "HEAD"])).toBe("");
});

it("a clean-up of the search index that fails does not stop the turn", async () => {
  H.prune.mockRejectedValueOnce(new Error("disk"));
  expect(await skipPull(copy, WS)).toEqual({ heldFiles: null, onRecovered: null, pullReason: null, checkedAt: null });
});

it("the workspace is erased while the merge runs: one second later no project file is there (R10)", async () => {
  otherHostSaves();
  const real = execFileSync("sh", ["-c", "command -v git"]).toString().trim();
  const bin = join(root, "bin");
  const merging = join(root, "merging");
  mkdirSync(bin);
  writeFileSync(
    join(bin, "git"),
    `#!/bin/bash\nfor a in "$@"; do if [ "$a" = merge ]; then touch '${merging}'; sleep 1; fi; done\nexec '${real}' "$@"\n`,
  );
  chmodSync(join(bin, "git"), 0o755);
  vi.stubEnv("PATH", `${bin}:${process.env.PATH}`);

  const step = start();
  await vi.waitFor(() => expect(existsSync(merging)).toBe(true), { timeout: 10_000, interval: 20 });
  const [stepped, erased] = await Promise.allSettled([step, reapWorkspaceTenantArtifacts(WS)]);
  await new Promise((r) => setTimeout(r, 1_000));
  expect(stepped.status).toBe("fulfilled");
  const projectFiles = () =>
    readdirSync(join(root, "worktrees"), { recursive: true })
      .map(String)
      .filter((f) => /plan\.md|old\.md|a\.txt/.test(f));
  // An erasure that could not finish says so, and is tried again.
  if (erased.status === "rejected") await reapWorkspaceTenantArtifacts(WS);
  expect(projectFiles()).toEqual([]);
  expect(hasGitDataMarker("overlay-pending", WS, USER)).toBe(false);
});
