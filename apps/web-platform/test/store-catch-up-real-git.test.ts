// #14806: a session starts in a working copy that already exists. Real git on real shallow repositories; only the ssh transport
// (test/helpers/git-data-local-transport.ts), the membership answer and the deepen over GitHub are replaced.
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";
import { runGitDataLocal } from "./helpers/git-data-local-transport";
import { buildOriginAndStore, realGit } from "./helpers/git-data-real-git-fixture";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";

const H = vi.hoisted(() => ({
  store: true,
  member: true,
  transport: vi.fn(),
  logWarn: vi.fn(),
  report: vi.fn(),
}));
vi.mock("@/server/observability", async (original) => ({
  ...(await original<typeof import("@/server/observability")>()),
  reportSilentFallback: H.report,
}));
vi.mock("@/server/logger", async (original) => ({
  ...(await original<typeof import("@/server/logger")>()),
  createChildLogger: () => ({ info: vi.fn(), warn: H.logWarn, error: vi.fn(), debug: vi.fn() }),
}));
vi.mock("@/server/workspace-resolver", () => ({ isGitDataStoreEnabled: () => H.store }));
vi.mock("@/lib/supabase/tenant", async (original) => ({
  ...(await original<typeof import("@/lib/supabase/tenant")>()),
  getFreshTenantClient: async () => ({ rpc: async () => ({ data: H.member, error: null }) }),
}));
vi.mock("@/server/git-auth", async (original) => ({
  ...(await original<typeof import("@/server/git-auth")>()),
  gitWithPrivateKeyAuth: H.transport,
}));

import { __setOverlayDeepenForTests } from "@/server/ensure-workspace-repo";
import { hasGitDataMarker, writeGitDataMarker } from "@/server/git-data-markers";
import { openExistingCopy } from "@/server/store-catch-up";
import { withWorkspacePermissionLock } from "@/server/workspace-permission-lock";

const WS = "11111111-1111-4111-8111-111111111111";
const USER = "77777777-7777-4777-8777-777777777777";
const NS = `refs/soleur/worktrees/${USER}/heads`;

let root = "";
let copy = "";
let other = "";
let store = "";
const fx = realGit({ exec: execFileSync, gitFixtureEnv, root: () => root });
const { git, commit } = fx;
const head = () => git(copy, ["rev-parse", "HEAD"]);
const read = (f: string) => readFileSync(join(copy, f), "utf8");
const card = () => hasGitDataMarker("overlay-pending", WS, USER);
const pages = () =>
  H.report.mock.calls
    .map((c) => c[1] as { feature: string; op: string; tags: Record<string, string>; extra: Record<string, unknown> })
    .filter((e) => e.feature === "git-data-availability");
const lastSession = () => join(root, "worktrees", ".soleur-markers", WS, "last-session");
const installationId = vi.fn(async (): Promise<number | null> => 1);
const start = () => openExistingCopy({ userId: USER, workspaceId: WS, workspacePath: copy, installationId });
/** The other host saves its `main`. */
const save = (from = other) => git(from, ["push", "-q", "--force", `file://${store}`, `HEAD:${NS}/main`]);

beforeEach(() => {
  vi.clearAllMocks();
  H.store = true;
  H.member = true;
  installationId.mockResolvedValue(1);
  root = mkdtempSync(join(tmpdir(), "store-catch-up-"));
  const origin = join(root, "origin");
  store = join(root, "stores", `${WS}.git`);
  copy = join(root, "worktrees", WS);
  other = join(root, "other-host");
  mkdirSync(join(root, "stores"));
  mkdirSync(join(root, "worktrees"));
  buildOriginAndStore(fx, { root, origin, store });
  for (const dir of [copy, other]) git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, dir]);
  vi.stubEnv("WORKTREE_ROOT", join(root, "worktrees"));
  vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", "transport-key");
  vi.stubEnv("GIT_DATA_SSH_HOST", "10.0.1.20");
  vi.stubEnv("GIT_DATA_SSH_HOST_KEY", makeEd25519Pin());
  H.transport.mockImplementation(async (args: string[], _key: string, _pin: string, o: { cwd: string }) => ({
    stdout: runGitDataLocal(args, { exec: execFileSync, cwd: o.cwd, storesRoot: join(root, "stores"), fixtureRoot: root, gitFixtureEnv }),
  }));
  __setOverlayDeepenForTests(async (dir, _id, n) => {
    git(dir, ["fetch", "-q", `--deepen=${n}`, "--no-tags", "origin"]);
  });
});
afterEach(() => {
  __setOverlayDeepenForTests(null);
  vi.unstubAllEnvs();
  rmSync(root, { recursive: true, force: true });
});

describe("a copy behind the saved work", () => {
  it("is fast-forwarded; unrelated edited, untracked and ignored files stay; no card, no alert", async () => {
    commit(other, "b.txt", "from the other host\n");
    save();
    writeFileSync(join(copy, "a.txt"), "edited\n");
    writeFileSync(join(copy, "notes"), "untracked\n");
    writeFileSync(join(copy, ".git", "info", "exclude"), "secret.env\n");
    writeFileSync(join(copy, "secret.env"), "K=1\n");
    await start();
    expect(head()).toBe(git(other, ["rev-parse", "HEAD"]));
    expect([read("a.txt"), read("b.txt"), read("notes"), read("secret.env")]).toEqual([
      "edited\n",
      "from the other host\n",
      "untracked\n",
      "K=1\n",
    ]);
    expect(card()).toBe(false);
    expect(pages()).toEqual([]);
  });

  // CPO condition 6. Each file is one that the saved work changes too.
  it.each<[string, () => void]>([
    ["edited", () => writeFileSync(join(copy, "a.txt"), "mine\n")],
    [
      "edited, and the repository's config asks for an autostash",
      () => {
        git(copy, ["config", "merge.autostash", "true"]);
        writeFileSync(join(copy, "a.txt"), "mine\n");
      },
    ],
    [
      "staged",
      () => {
        writeFileSync(join(copy, "a.txt"), "mine\n");
        git(copy, ["add", "a.txt"]);
      },
    ],
    ["untracked", () => writeFileSync(join(copy, "b.txt"), "mine\n")],
    [
      "ignored",
      () => {
        writeFileSync(join(copy, ".git", "info", "exclude"), "b.txt\n");
        writeFileSync(join(copy, "b.txt"), "mine\n");
      },
    ],
    [
      "in an ignored folder that the saved work replaces with a file",
      () => {
        writeFileSync(join(copy, ".git", "info", "exclude"), "b.txt/\n");
        mkdirSync(join(copy, "b.txt"));
        writeFileSync(join(copy, "b.txt", "x"), "mine\n");
      },
    ],
  ])("is left as it is when a file is %s: card and one alert", async (_name, change) => {
    commit(other, "a.txt", "theirs\n");
    commit(other, "b.txt", "theirs\n");
    save();
    change();
    const files = () =>
      readdirSync(copy, { recursive: true, withFileTypes: true })
        .filter((e) => e.isFile() && !join(e.parentPath, e.name).includes("/.git/"))
        .map((e) => [join(e.parentPath, e.name), readFileSync(join(e.parentPath, e.name), "utf8")])
        .sort();
    const before = [head(), git(copy, ["status", "--porcelain", "--ignored"]), files()];
    await start();
    expect([head(), git(copy, ["status", "--porcelain", "--ignored"]), files()]).toEqual(before);
    expect(card()).toBe(true);
    expect(pages()).toHaveLength(1);
    expect(pages()[0]).toMatchObject({ op: "git-data-unavailable", tags: { reason: "copy_behind", phase: "session_start" } });
    expect(Object.keys(pages()[0].tags).sort()).toEqual(["phase", "reason", "user_id_hash"]);
    expect(Object.keys(pages()[0].extra).sort()).toEqual(["phase", "reason", "user_id_hash"]);
  });

  it("whose link to the saved work was cut off by a shallow clone is compared again after fetching more history", async () => {
    const origin = join(root, "origin");
    commit(origin, "c.txt", "on GitHub\n");
    rmSync(other, { recursive: true });
    git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, other]);
    const tip = commit(other, "b.txt", "from the other host\n");
    save();
    await start();
    expect(installationId).toHaveBeenCalledOnce();
    expect(head()).toBe(tip);
    expect(card()).toBe(false);
    expect(pages()).toEqual([]);
  });
});

describe("a copy that is not behind shows nothing (CPO condition 7)", () => {
  it.each<[string, () => void]>([
    ["level", () => save()],
    [
      "ahead",
      () => {
        save();
        commit(copy, "mine.txt", "mine\n");
      },
    ],
    ["nothing is stored for its branch", () => git(other, ["push", "-q", `file://${store}`, `HEAD:${NS}/elsewhere`])],
    ["nothing is stored at all", () => {}],
    [
      "on no branch",
      () => {
        commit(other, "b.txt", "x\n");
        save();
        git(copy, ["checkout", "-q", "--detach"]);
      },
    ],
  ])("%s", async (_name, change) => {
    change();
    const before = head();
    await start();
    expect(head()).toBe(before);
    expect(card()).toBe(false);
    expect(pages()).toEqual([]);
    expect(installationId).not.toHaveBeenCalled();
  });

  it("the store does not have the workspace yet", async () => {
    H.transport.mockRejectedValue(
      Object.assign(new Error("x"), { code: 128, stderr: "remote: git-data transport: repo does not exist (provision it first): 'x'" }),
    );
    await start();
    expect(card()).toBe(false);
    expect(pages()).toEqual([]);
  });

  it("a card from an earlier session goes, unless a rescue branch is waiting", async () => {
    save();
    writeGitDataMarker("overlay-pending", WS, USER);
    git(copy, ["branch", `soleur-store-tip-${head().slice(0, 12)}`]);
    await start();
    expect(card()).toBe(true);
    git(copy, ["branch", "-D", `soleur-store-tip-${head().slice(0, 12)}`]);
    await start();
    expect(card()).toBe(false);
  });
});

describe("a copy that cannot be brought up to date", () => {
  it("has diverged: untouched, card and one alert", async () => {
    commit(other, "b.txt", "theirs\n");
    save();
    const mine = commit(copy, "mine.txt", "mine\n");
    await start();
    expect(head()).toBe(mine);
    expect(existsSync(join(copy, "b.txt"))).toBe(false);
    expect(card()).toBe(true);
    expect(pages().map((p) => p.tags.reason)).toEqual(["copy_diverged"]);
  });

  it("without a GitHub connection, or when more history cannot be fetched: the same", async () => {
    commit(other, "b.txt", "theirs\n");
    save();
    commit(copy, "mine.txt", "mine\n");
    installationId.mockResolvedValue(null);
    await start();
    installationId.mockResolvedValue(1);
    __setOverlayDeepenForTests(async () => {
      throw new Error("offline");
    });
    await start();
    expect(pages().map((p) => p.tags.reason)).toEqual(["copy_diverged", "copy_diverged"]);
  });

  it("the store does not answer: card and one alert, and no log line names the workspace or the user", async () => {
    H.transport.mockRejectedValue(Object.assign(new Error(`git fetch ssh://x/${WS}.git ${NS}`), { code: 128, stderr: "" }));
    await start();
    expect(card()).toBe(true);
    expect(pages().map((p) => p.tags.reason)).toEqual(["other"]);
    const written = JSON.stringify([H.logWarn.mock.calls, H.report.mock.calls]);
    expect(written).not.toContain(WS);
    expect(written).not.toContain(USER);
  });

  it("the user is not a member: nothing is fetched, and the refusal is not reported twice", async () => {
    H.member = false;
    await start();
    expect(H.transport).not.toHaveBeenCalled();
    expect(card()).toBe(true);
    expect(pages()).toEqual([]);
  });
});

it("fetches the user's own heads only: no tag and no rescue branch reaches the copy", async () => {
  git(other, ["tag", "v1"]);
  save();
  git(other, ["push", "-q", `file://${store}`, `HEAD:${NS}/soleur-store-tip-aaaaaaaaaaaa`]);
  git(other, ["push", "-q", `file://${store}`, `v1:refs/soleur/worktrees/${USER}/tags/v1`]);
  git(other, ["push", "-q", `file://${store}`, "HEAD:refs/soleur/worktrees/99999999-9999-4999-8999-999999999999/heads/theirs"]);
  const before = git(copy, ["for-each-ref", "--format=%(refname)"]);
  await start();
  expect(git(copy, ["for-each-ref", "--format=%(refname)"]).split("\n").sort()).toEqual(
    [...before.split("\n"), "refs/remotes/git-data/main"].sort(),
  );
});

it("waits for the workspace lock", async () => {
  commit(other, "b.txt", "x\n");
  save();
  let release = () => {};
  const held = withWorkspacePermissionLock(copy, () => new Promise<void>((r) => (release = r)));
  const running = start();
  await new Promise((r) => setTimeout(r, 50));
  expect(H.transport).not.toHaveBeenCalled();
  release();
  await Promise.all([held, running]);
  expect(existsSync(join(copy, "b.txt"))).toBe(true);
});

describe("last-session", () => {
  it("is written at every start, also while the store is off; an empty file whose time is the date", async () => {
    H.store = false;
    await start();
    expect(statSync(lastSession()).size).toBe(0);
    expect(H.transport).not.toHaveBeenCalled();
    const { utimesSync } = await import("node:fs");
    utimesSync(lastSession(), 1, 1);
    await start();
    expect(Date.now() - statSync(lastSession()).mtimeMs).toBeLessThan(60_000);
    expect(H.report).not.toHaveBeenCalled();
  });

  it("is not written for a workspace without a copy, or for one outside WORKTREE_ROOT", async () => {
    rmSync(copy, { recursive: true });
    await start();
    vi.stubEnv("WORKTREE_ROOT", join(root, "elsewhere"));
    git(root, ["clone", "-q", `file://${join(root, "origin")}`, copy]);
    H.store = false;
    await start();
    expect(existsSync(lastSession())).toBe(false);
    expect(existsSync(join(root, "elsewhere"))).toBe(false);
  });
});
