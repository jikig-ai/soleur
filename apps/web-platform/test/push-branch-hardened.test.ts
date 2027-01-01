/**
 * #14597 / ADR-309 9b: the approved cc push (`pushBranch` with `approved`), flow level. The credential wrapper is replaced by a
 * recorder that marks the push as started like the real one. The private store is the real one, made from a real repository, unless a
 * test replaces it (`h.prepare`) to end the preparation in a chosen way. The real transport and the content properties are in
 * approved-push-store-real-git.test.ts.
 */
import { afterEach, beforeEach, describe, expect, test, vi, type Mock } from "vitest";
import { execFileSync as realExec } from "node:child_process";
import { randomUUID } from "node:crypto";
import { cpSync, existsSync, mkdirSync, renameSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";
import { HAS_PROC_FD, makeApprovedPushFixture, openDescriptorsUnder, type ApprovedPushFixture } from "./helpers/approved-push-fixture";

type Sealed = { store: { gitDir: string; commitSha: string }; signal: AbortSignal; onStart: () => void };
type AuthCall = { args: string[]; id: number; opts: { sealed?: Sealed; cwd?: string; timeout?: number } };
type Report = [
  unknown,
  { feature: string; op: string; message?: string; tags?: Record<string, string>; extra?: Record<string, unknown>; fingerprint?: string[] },
];
const h = vi.hoisted(() => ({
  execCalls: [] as Array<{ args: string[]; opts: { cwd?: string; env?: NodeJS.ProcessEnv; timeout?: number } }>,
  /** The token-free local git children (`runWorkspaceLocalGit`). */
  localGit: [] as Array<{ args: string[]; opts: { cwd: string; timeout: number } }>,
  authCalls: [] as unknown[],
  /** Runs before the push counts as started (the token request). */
  mintImpl: null as null | ((signal: AbortSignal) => Promise<void>),
  /** Runs after the push has started. */
  authImpl: null as null | (() => Promise<unknown>),
  reports: [] as unknown[],
  prepare: null as null | ((run: unknown) => Promise<unknown>),
  removeFault: null as null | Record<string, unknown>,
  removed: 0,
  logInfo: vi.fn(),
}));

vi.mock("child_process", async () => {
  const actual = await vi.importActual<typeof import("child_process")>("child_process");
  return {
    ...actual,
    execFileSync: (cmd: string, args: string[], opts: (typeof h.execCalls)[number]["opts"]) => {
      h.execCalls.push({ args, opts });
      return actual.execFileSync(cmd, args, { ...opts, env: opts.env ?? gitFixtureEnv(opts.cwd ?? "/") });
    },
  };
});
vi.mock("../server/workspace-local-git", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/workspace-local-git")>();
  return {
    ...actual,
    runWorkspaceLocalGit: (args: string[], opts: { cwd: string; timeout: number }) => {
      h.localGit.push({ args, opts });
      return actual.runWorkspaceLocalGit(args, opts);
    },
  };
});
vi.mock("../server/github-app", () => ({ generateInstallationToken: vi.fn() }));
vi.mock("../server/git-auth", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/git-auth")>()),
  gitWithInstallationAuth: async (args: string[], id: number, opts: AuthCall["opts"]) => {
    h.authCalls.push({ args, id, opts });
    if (opts.sealed) {
      if (h.mintImpl) await h.mintImpl(opts.sealed.signal);
      opts.sealed.onStart();
    }
    return h.authImpl ? h.authImpl() : Buffer.from("");
  },
}));
vi.mock("../server/logger", () => ({ createChildLogger: () => ({ info: h.logInfo, warn: vi.fn(), error: vi.fn() }) }));
vi.mock("../server/observability", () => ({
  reportSilentFallback: (...a: unknown[]) => h.reports.push(a),
  warnSilentFallback: vi.fn(),
}));
vi.mock("../server/approved-push-store", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/approved-push-store")>();
  return {
    ...actual,
    prepareApprovedPushStore: (...a: Parameters<typeof actual.prepareApprovedPushStore>) =>
      h.prepare ? h.prepare(a[0]) : actual.prepareApprovedPushStore(...a),
    removeApprovedPushRunDir: async (run: Parameters<typeof actual.removeApprovedPushRunDir>[0]) => {
      h.removed++;
      await actual.removeApprovedPushRunDir(run);
      if (h.removeFault) throw Object.assign(new Error("cannot remove /secret/path"), h.removeFault);
    },
  };
});

import {
  APPROVED_PUSH_LIMITS,
  ApprovedPushRefusal,
  type ApprovedPushEndedBy,
  type ApprovedPushRefusalReason,
  __resetApprovedPushRunsForTests,
  beginApprovedPushRun,
  beginApprovedPushShutdown,
  endApprovedPushRuns,
  liveApprovedPushRuns,
  type ApprovedPushPhase,
  type ApprovedPushRun,
} from "../server/approved-push-runs";
import type { ConnectedRepoCheck } from "../server/connected-repo-revalidate";
import { PushMintError, type PushMintFailure } from "../server/git-auth";
import { ExecutionGrants, putGrant } from "../server/approval/grants";
import { GITHUB_PUSH_BRANCH_TOOL_FQN, PUSH_AGAIN_ONLY_IF_ASKED, PUSH_NOT_STARTED_APPROVAL_SPENT, buildGithubPushBranchTool } from "../server/github-tools";
import { ApprovedCommitUnavailableError, pushBranch } from "../server/push-branch";

const git = (cwd: string, ...args: string[]): string =>
  realExec("git", args, { cwd, stdio: "pipe", encoding: "utf8", env: gitFixtureEnv(cwd) }).trim();
const authCalls = () => h.authCalls as AuthCall[];
const reports = () => h.reports as Report[];

const REFUSED_MESSAGE = "cc-push: the approved push was refused before it ran; nothing was pushed";
/** The exact shape of one refusal report: its own static message, closed facts as tags AND in extra, its own Sentry issue, no Error. */
const refusedReport = (reason: string, more: { stage?: string; detail?: string } = {}): Report => [
  null,
  {
    feature: "cc-push",
    op: "isolated-dir-refused",
    message: REFUSED_MESSAGE,
    tags: { reason, ...(more.stage ? { stage: more.stage } : {}) },
    extra: { reason, ...more },
    fingerprint: ["cc-push", "isolated-dir-refused", reason, more.stage ?? "none"],
  },
];
const failedReport = (cls: string, cause?: string): Report => [
  null,
  {
    feature: "cc-push",
    op: "push-failed-after-consume",
    message:
      cls === "shutdown"
        ? "cc-push: the server stopped during the approved push; its outcome is unknown"
        : "cc-push: the approved push failed after the Owner's approval was consumed",
    tags: { class: cls },
    extra: { class: cls, ...(cause ? { cause } : {}) },
    fingerprint: ["cc-push", "push-failed-after-consume", cls],
  },
];

describe.skipIf(!HAS_PROC_FD)("pushBranch, approved form", () => {
  let fx: ApprovedPushFixture;
  let work: string;
  let sha: string;
  let checkRepo: Mock<() => Promise<ConnectedRepoCheck>>;
  let lines: string[];
  const ids = () => ({ userId: "user-1", conversationId: "conv-1", workspaceId: fx.workspaceId });

  const opts = (extra: Record<string, unknown> = {}) =>
    ({ installationId: 1, owner: "o", repo: "r", workspacePath: work, branch: "feat-x", force: false, ...extra }) as Parameters<
      typeof pushBranch
    >[0];
  const hardenedOpts = (extra: Record<string, unknown> = {}) => opts({ commitSha: sha, approved: { ...ids(), checkRepo }, ...extra });
  const caught = async (extra: Record<string, unknown> = {}): Promise<Error> =>
    pushBranch(hardenedOpts(extra)).then(
      () => {
        throw new Error("the push did not fail");
      },
      (e: unknown) => e as Error,
    );
  /** A store the recorder accepts, for tests that are not about its content. */
  const quickStore = async () => ({ gitDir: "/x/push.git", commitSha: sha });

  beforeEach(() => {
    __resetApprovedPushRunsForTests();
    h.execCalls.length = 0;
    h.authCalls.length = 0;
    h.reports.length = 0;
    h.mintImpl = null;
    h.authImpl = null;
    h.prepare = null;
    h.removeFault = null;
    h.removed = 0;
    h.logInfo.mockClear();
    checkRepo = vi.fn(async () => ({ verdict: "current" }));
    fx = makeApprovedPushFixture();
    work = fx.ws;
    realExec("git", ["init", "-q", "-b", "main", work], { env: gitFixtureEnv(fx.base) });
    git(work, "config", "user.name", "t");
    git(work, "config", "user.email", "t@example.invalid");
    git(work, "config", "commit.gpgsign", "false");
    writeFileSync(join(work, "a.txt"), "a\n");
    git(work, "add", ".");
    git(work, "commit", "-q", "-m", "A");
    sha = git(work, "rev-parse", "HEAD");
    h.localGit.length = 0;
    h.execCalls.length = 0; // the fixture's own git calls go through the same mock
    lines = [];
    vi.spyOn(process.stdout, "write").mockImplementation(((chunk: unknown) => {
      if (String(chunk).startsWith("approved_push")) lines.push(String(chunk));
      return true;
    }) as never);
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.mocked(process.stdout.write).mockRestore();
    expect(liveApprovedPushRuns()).toEqual([]); // every run gave everything back
    fx.cleanup();
  });

  describe("the flow", () => {
    test("pushes the handle's commit from the private store with the run's signal, and reads the connection before the token", async () => {
      const order: string[] = [];
      checkRepo.mockImplementation(async () => {
        order.push("repo");
        return { verdict: "current" };
      });
      h.mintImpl = async () => void order.push("mint");
      await expect(pushBranch(hardenedOpts())).resolves.toEqual({ branch: "feat-x", pushed: true, commit: sha });
      expect(order).toEqual(["repo", "mint"]);
      expect(authCalls()).toHaveLength(1);
      const [call] = authCalls();
      expect(call.args).toEqual(["push", "https://github.com/o/r.git", `${sha}:refs/heads/feat-x`]);
      expect(Object.keys(call.opts).sort()).toEqual(["sealed", "timeout"]);
      expect(call.opts.timeout).toBe(120_000);
      expect(call.opts.sealed?.store.commitSha).toBe(sha);
      expect(call.opts.sealed?.store.gitDir.startsWith(join(fx.worktreeRoot, ".soleur-push", `run-${fx.workspaceId}-`))).toBe(true);
      expect(call.opts.sealed?.store.gitDir.endsWith("/push.git")).toBe(true);
      expect(call.opts.sealed?.signal).toBeInstanceOf(AbortSignal);
      expect(h.execCalls).toEqual([]); // no synchronous git child in the workspace
      expect(h.localGit).toEqual([]);
      expect(h.reports).toEqual([]);
      expect(fx.runDirs()).toEqual([]);
    });

    test("the approved commit is pushed, not whatever HEAD became after the approval", async () => {
      writeFileSync(join(work, "b.txt"), "b\n");
      git(work, "add", ".");
      git(work, "commit", "-q", "-m", "B");
      expect(git(work, "rev-parse", "HEAD")).not.toBe(sha);
      await pushBranch(hardenedOpts());
      expect(authCalls()[0].args[2]).toBe(`${sha}:refs/heads/feat-x`);
    });

    test("the push names the commit of the handle, not the one that was asked for", async () => {
      const checked = "d".repeat(40);
      h.prepare = async () => ({ gitDir: "/x/push.git", commitSha: checked });
      await pushBranch(hardenedOpts());
      expect(authCalls()[0].args[2]).toBe(`${checked}:refs/heads/feat-x`);
    });

    test.each([
      ["force-push", { force: true }, /Force-push/],
      ["a protected branch", { branch: "main" }, /protected/],
      ["a bad branch name", { branch: "a..b" }, /./],
    ])("%s is refused before a run exists, as 'not started'", async (_n, extra, text) => {
      const err = await caught(extra);
      expect(err.name).toBe("ApprovedPushNotStartedError");
      expect(err.message).toMatch(text);
      expect(h.removed).toBe(0);
      expect(authCalls()).toHaveLength(0);
      expect(reports()).toEqual([refusedReport("input_invalid")]);
      expect(lines).toEqual(["approved_push_started {}\n", "approved_push outcome=refused reason=input_invalid {}\n"]);
    });

    test("a present `approved` key without a value is refused, never the legacy push", async () => {
      await expect(pushBranch(opts({ approved: undefined }))).rejects.toThrow(/context is undefined/);
      expect(authCalls()).toHaveLength(0);
      expect(h.execCalls).toEqual([]);
    });

    test("legacy (field unset): three token-free local git calls in the workspace, and no sealed key", async () => {
      await pushBranch(opts({ commitSha: sha }));
      expect(h.localGit).toEqual(
        [
          ["cat-file", "-e", `${sha}^{commit}`],
          ["config", "user.name", "Soleur Agent"],
          ["config", "user.email", "agent@soleur.ai"],
        ].map((args) => ({ args, opts: { cwd: work, timeout: 30_000 } })),
      );
      expect(h.execCalls).toEqual([]);
      expect(authCalls()[0].opts).toStrictEqual({ cwd: work, timeout: 120_000 });
      expect(h.reports).toEqual([]);
      expect(lines).toEqual([]);
    });

    test("the legacy path refuses a .git file too: no push", async () => {
      rmSync(join(work, ".git"), { recursive: true });
      writeFileSync(join(work, ".git"), "gitdir: /nonexistent\n");
      await expect(pushBranch(opts())).rejects.toThrow("The local branch could not be read, so nothing was pushed. Tell the user.");
      expect(authCalls()).toHaveLength(0);
    });
  });

  describe("a workspace that is not usable (nothing pushed, nothing left behind, one report)", () => {
    /** The commit is not there: the terminal refusal. */
    async function expectUnavailable(reason: string, extra: Record<string, unknown> = {}): Promise<void> {
      const err = await expectRefused(reason, extra);
      expect(err).toBeInstanceOf(ApprovedCommitUnavailableError);
      expect(err.message).toBe("The approved commit is not available");
    }
    /** The commit may well be there: a new conversation opens the same workspace, so the text must not send the user to one. */
    async function expectUnusable(reason: string): Promise<void> {
      const err = await expectRefused(reason);
      expect(err.name).toBe("ApprovedPushNotStartedError");
      expect(err.message).toMatch(/git directory of this workspace.*cannot push from.*will not help.*contact support/);
      expect(err.message).not.toMatch(/not available/);
    }
    async function expectRefused(reason: string, extra: Record<string, unknown> = {}): Promise<Error> {
      const err = await caught(extra);
      expect(authCalls()).toHaveLength(0);
      expect(checkRepo).not.toHaveBeenCalled();
      expect(fx.runDirs() ?? []).toEqual([]);
      expect(reports()).toHaveLength(1);
      expect(reports()[0][0]).toBeNull();
      expect(reports()[0][1]).toMatchObject({ tags: { reason }, fingerprint: ["cc-push", "isolated-dir-refused", reason, "none"] });
      expect(JSON.stringify(reports())).not.toContain(fx.base);
      expect(JSON.stringify(reports())).not.toContain(sha);
      expect(lines[1]).toMatch(new RegExp(`^approved_push outcome=refused reason=${reason} `));
      return err;
    }

    test(".git is a file", async () => {
      rmSync(join(work, ".git"), { recursive: true });
      writeFileSync(join(work, ".git"), "gitdir: /elsewhere\n");
      await expectUnusable("git_dir_not_plain");
    });
    test(".git is a link to a real repository that contains the approved commit", async () => {
      const real = join(fx.base, "real-git");
      renameSync(join(work, ".git"), real);
      symlinkSync(real, join(work, ".git"));
      await expectUnusable("git_dir_not_plain");
    });
    test(".git/objects is a link to a complete copy", async () => {
      renameSync(join(work, ".git", "objects"), join(fx.base, "aside"));
      symlinkSync(join(fx.base, "aside"), join(work, ".git", "objects"));
      await expectUnusable("object_store_redirect");
    });
    test(".git/shallow is not a list of commit ids", async () => {
      writeFileSync(join(work, ".git", "shallow"), "not-a-sha\n");
      await expectUnusable("shallow_invalid");
    });
    test("the commit is not in the store", () => expectUnavailable("commit_absent", { commitSha: "e".repeat(40) }));
    test("a tag object is not the approved commit", async () => {
      git(work, "tag", "-a", "-m", "m", "t1");
      await expectUnavailable("commit_absent", { commitSha: git(work, "rev-parse", "refs/tags/t1") });
    });
    test.each([
      ["absent", undefined],
      ["a 64-hex (sha256-shaped) id", "a".repeat(64)],
      ["uppercase hex", "A".repeat(40)],
      ["too short", "abc123"],
      ["not hex", "z".repeat(40)],
    ])("a commit id that is %s is refused as sha_invalid before a run exists", async (_label, bad) => {
      await expectUnavailable("sha_invalid", { commitSha: bad });
      expect(h.removed).toBe(0);
    });

    test("entries that nothing reads do not stop the push", async () => {
      rmSync(join(work, ".git", "config"));
      symlinkSync(join(fx.base, "nowhere"), join(work, ".git", "config"));
      rmSync(join(work, ".git", "hooks"), { recursive: true, force: true });
      mkdirSync(join(fx.base, "hooks"));
      symlinkSync(join(fx.base, "hooks"), join(work, ".git", "hooks"));
      writeFileSync(join(work, ".git", "packed-refs"), `${"a".repeat(40)} refs/heads/evil\n`);
      writeFileSync(join(work, ".git", "commondir"), "/other\n");
      await pushBranch(hardenedOpts());
      expect(authCalls()).toHaveLength(1);
      expect(h.reports).toEqual([]);
    });
  });

  describe("every other failure before the push starts: its own static text, one report, nothing pushed", () => {
    test.each([
      [
        "object_closure_incomplete",
        "push:128",
        // Whole, as a literal: an agent carries it out, and `approved-push-store-real-git.test.ts` runs its two commands.
        "The workspace repository does not hold everything the approved commit refers to, so this commit cannot be pushed. To fix it, run git fetch --refetch --no-filter origin <branch>. Use the branch you are pushing to if it is already on GitHub, otherwise the branch the work is based on. Then run git fsck --no-dangling. If both succeed, leave the commits as they are and ask the user whether to request a new approval. If one of them fails, or if the push is refused again for this reason, do not ask for another approval, and do not commit, switch branches, rebase or reset: a file in the workspace may be the only copy of the missing content. Tell the user what failed, and to contact support.",
      ],
      ["object_store_too_large", undefined, /\(2 GB, 250,000 files or [\d,]+ objects in its git store\).*git gc.*trying again will not help/],
      ["disk_reserve", "ENOSPC", /short of disk space.*try again later/],
      ["object_import_failed", "pack:128", /could not read or store everything.*problem on the server or a damaged file in the workspace.*once more.*contact support/],
      ["setup_failed", "EACCES", /problem on the server.*once more.*contact support/],
      ["env_path_unsafe", undefined, /problem on the server.*once more.*contact support/],
    ] as const)("%s", async (reason, detail, text) => {
      h.prepare = async () => {
        throw new ApprovedPushRefusal(reason, detail);
      };
      const err = await caught();
      expect(err.name).toBe("ApprovedPushNotStartedError");
      if (typeof text === "string") expect(err.message).toBe(text);
      else expect(err.message).toMatch(text);
      expect(err.message).not.toContain(fx.base);
      expect(reports()).toEqual([refusedReport(reason, detail ? { detail } : {})]);
      expect(authCalls()).toHaveLength(0);
      expect(h.removed).toBe(1);
      expect(lines).toHaveLength(2);
      expect(lines[1]).toContain(`outcome=refused reason=${reason}${detail ? ` detail=${detail}` : ""}`);
    });

    test.each([
      ["queue", false, /busy with other pushes.*few minutes/],
      ["copy", true, /too large for it\. Trying again will not help\. Tell the user to contact support\.$/],
      ["import", true, /too large for it\. Trying again will not help\. Tell the user to contact support\.$/],
      ["import", false, /took too long\. .*once more.*contact support/],
      ["repo_check", true, /took too long\. .*once more.*contact support/],
    ] as const)("prepare_timeout in %s (over half of a limit: %s)", async (stage, overHalf, text) => {
      h.prepare = async (run) => {
        (run as ApprovedPushRun).overHalf = overHalf;
        throw new ApprovedPushRefusal("prepare_timeout", undefined, stage);
      };
      expect((await caught()).message).toMatch(text);
      expect(reports()).toEqual([refusedReport("prepare_timeout", { stage })]);
    });

    test("an unexpected error before the start is setup_failed: neither its message nor its cause travels", async () => {
      h.prepare = async () => {
        throw Object.assign(new Error("EPERM at /mnt/secret"), { code: "EPERM" });
      };
      const err = await caught();
      expect(err.message).not.toMatch(/secret|EPERM/);
      expect(err.cause).toBeUndefined();
      expect(reports()).toEqual([refusedReport("setup_failed", { detail: "EPERM" })]);
      h.reports.length = 0;
      h.prepare = async () => {
        throw Object.assign(new Error("x"), { code: "a path /x y" });
      };
      await caught();
      expect(reports()).toEqual([refusedReport("setup_failed", { detail: "unknown" })]);
    });

    test.each([
      // The status does not tell a removed installation from throttling, so the text names both ways out. The user cannot repair the server's own key.
      ["http_403", /GitHub refused.*the workspace Owner can check the repository's name, and the Soleur app's access to it, on GitHub\. If something had to be changed there, they should start a new conversation\. If everything looks right there, they can try again in a few minutes/],
      ["http_404", /GitHub refused.*the workspace Owner can check the repository's name, and the Soleur app's access to it, on GitHub\. If something had to be changed there, they should start a new conversation\. If everything looks right there, they can try again in a few minutes/],
      ["http_422", /would not give the server access to this repository alone.*the workspace Owner.*on GitHub.*start a new conversation/],
      ["http_401", /problem on the server.*once more.*contact support/],
      ["http_5xx", /could not get access to GitHub.*few minutes/],
      ["network", /could not get access to GitHub.*few minutes/],
      ["timeout", /could not get access to GitHub.*few minutes/],
      ["other", /could not get access to GitHub.*few minutes/],
    ] as const)("the token request fails (%s): its closed cause, its own text, and not a push that may have landed", async (cause, text) => {
      h.mintImpl = async () => {
        throw new PushMintError(cause);
      };
      const err = await caught();
      expect(err.name).toBe("ApprovedPushNotStartedError");
      expect(err.message).toMatch(text);
      expect(reports()).toEqual([failedReport("mint_failed", cause)]);
      expect(lines[1]).toContain(`outcome=push_failed class=mint_failed detail=${cause} stage=mint`);
      expect(fx.runDirs()).toEqual([]);
    });
  });

  describe("the whole answer of the tool gives one instruction about another approval", () => {
    /** The real tool on the real `pushBranch`; what the agent reads. */
    const answer = async (input: { branch: string; force: boolean } = { branch: "feat-x", force: false }): Promise<string> => {
      const grants = new ExecutionGrants();
      grants.enforcing = true;
      putGrant(grants, GITHUB_PUSH_BRANCH_TOOL_FQN, input, { workspaceId: fx.workspaceId, headSha: sha });
      const tool = buildGithubPushBranchTool({
        installationId: 1, owner: "o", repo: "r", defaultBranch: "main", workspacePath: work, grants, requireGrant: true, ...ids(), checkRepo,
      }) as unknown as { handler: (a: object) => Promise<{ isError?: true; content: Array<{ text: string }> }> };
      const res = await tool.handler(input);
      expect(res.isError).toBe(true);
      return res.content[0]!.text;
    };
    const refuse = (reason: ApprovedPushRefusalReason, stage?: ApprovedPushPhase, overHalf = false) => () => {
      h.prepare = async (run) => {
        (run as ApprovedPushRun).overHalf = overHalf;
        throw new ApprovedPushRefusal(reason, undefined, stage);
      };
    };
    const refuseMint = (cause: PushMintFailure) => () => {
      h.prepare = quickStore;
      h.mintImpl = async () => {
        throw new PushMintError(cause);
      };
    };
    const end = (endedBy: ApprovedPushEndedBy) => () => {
      h.prepare = async () => {
        endApprovedPushRuns({ userId: "user-1" }, { endedBy });
        throw new Error("the run was ended");
      };
    };
    // `true`: the text has its own instruction, and the general one would contradict it. Every value of each union has a row.
    const REFUSALS: Record<ApprovedPushRefusalReason, boolean> = {
      sha_invalid: true, commit_absent: true, git_dir_not_plain: true, object_store_redirect: true, shallow_invalid: true,
      object_closure_incomplete: true, repo_changed: true, object_store_too_large: false, disk_reserve: false, object_import_failed: false,
      setup_failed: false, env_path_unsafe: false, repo_unverified: false, prepare_timeout: false,
    };
    const MINTS: Record<PushMintFailure, boolean> = {
      http_401: false, http_403: false, http_404: false, http_422: false, http_5xx: false, network: false, timeout: false, other: false,
    };
    const ENDS: Record<ApprovedPushEndedBy, boolean> = {
      stop: false, session_end: false, account_erased: false, member_change: false, repo_disconnected: true, workspace_erased: false,
      lease_lost: false, shutdown: false,
    };
    const rows = [
      ...(Object.entries(REFUSALS) as Array<[ApprovedPushRefusalReason, boolean]>).map(([k, own]) => [k, own, refuse(k, k === "prepare_timeout" ? "import" : undefined)] as const),
      ["prepare_timeout in the queue", false, refuse("prepare_timeout", "queue")] as const,
      ["prepare_timeout over half of a limit", true, refuse("prepare_timeout", "import", true)] as const,
      ...(Object.entries(MINTS) as Array<[PushMintFailure, boolean]>).map(([k, own]) => [`token ${k}`, own, refuseMint(k)] as const),
      ...(Object.entries(ENDS) as Array<[ApprovedPushEndedBy, boolean]>).map(([k, own]) => [`ended by ${k}`, own, end(k)] as const),
    ];
    test.each(rows)("%s (own instruction: %s)", async (_n, own, arrange) => {
      arrange();
      const text = await answer();
      expect(text.split(PUSH_NOT_STARTED_APPROVAL_SPENT)).toHaveLength(2);
      expect(text.includes(PUSH_AGAIN_ONLY_IF_ASKED)).toBe(!own);
      const before = text.split(PUSH_NOT_STARTED_APPROVAL_SPENT)[0];
      if (own) expect(text).toMatch(/Do not retry in this conversation|do not ask for another approval|Trying again will not help\. Tell the user to contact support\./i);
      else expect(before).not.toMatch(/approval/i); // only the general sentence speaks about it
      expect(text).not.toMatch(/may or may not/);
    });
    test.each([
      ["stop", ", because the user pressed Stop."],
      ["session_end", "."],
      ["account_erased", "."],
      ["workspace_erased", "."],
      ["shutdown", "."],
    ] as const)("ended by %s: names a cause only when the user can recognise it", async (endedBy, cause) => {
      end(endedBy)();
      expect(await answer()).toContain(`The push was stopped before it started${cause} ${PUSH_NOT_STARTED_APPROVAL_SPENT}`);
    });
    test.each([
      ["a protected branch", { branch: "main", force: false }, /feature branch instead/],
      ["a forced push", { branch: "feat-x", force: true }, /regular push/],
    ])("%s: what to change in the input, and the general sentence has the last word", async (_n, input, advice) => {
      const text = await answer(input);
      expect(text).toMatch(advice);
      expect(text.trimEnd().endsWith(PUSH_AGAIN_ONLY_IF_ASKED)).toBe(true);
    });
  });

  describe("the repository check before the token", () => {
    beforeEach(() => {
      h.prepare = quickStore;
    });
    test("changed: refused at once, no token", async () => {
      checkRepo.mockResolvedValue({ verdict: "changed" });
      const text = (await caught()).message;
      expect(text).toMatch(/changed after this conversation started or after the approval\. Do not ask for another approval in this conversation/);
      expect(text).toMatch(/check the repository connection in Settings and to start a new conversation/);
      expect(checkRepo).toHaveBeenCalledTimes(1);
      expect(authCalls()).toHaveLength(0);
      expect(reports()).toEqual([refusedReport("repo_changed")]);
    });
    test("unverifiable twice: refused with the closed cause, no token", async () => {
      vi.useFakeTimers();
      checkRepo.mockResolvedValue({ verdict: "unverifiable", cause: "degraded" });
      const p = caught();
      await vi.advanceTimersByTimeAsync(1_999);
      expect(checkRepo).toHaveBeenCalledTimes(1);
      await vi.advanceTimersByTimeAsync(1);
      expect((await p).message).toMatch(/could not be confirmed.*few minutes/);
      expect(checkRepo).toHaveBeenCalledTimes(2);
      expect(authCalls()).toHaveLength(0);
      expect(reports()).toEqual([refusedReport("repo_unverified", { detail: "degraded" })]);
    });
    test("a read that rejects twice: the cause names the class of the error", async () => {
      vi.useFakeTimers();
      checkRepo.mockRejectedValue(new TypeError("fetch failed"));
      const p = caught();
      await vi.advanceTimersByTimeAsync(2_000);
      await p;
      expect(reports()).toEqual([refusedReport("repo_unverified", { detail: "threw:TypeError" })]);
    });
    test("unverifiable once (a read that rejects), then current: pushed", async () => {
      vi.useFakeTimers();
      checkRepo.mockRejectedValueOnce(new Error("db"));
      const p = pushBranch(hardenedOpts());
      await vi.advanceTimersByTimeAsync(2_000);
      await expect(p).resolves.toMatchObject({ pushed: true });
      expect(checkRepo).toHaveBeenCalledTimes(2);
    });
    test("the deadline of the preparation ends with the check: a slow token request is not cut off by it", async () => {
      vi.useFakeTimers();
      h.mintImpl = async (signal) => {
        await vi.advanceTimersByTimeAsync(APPROVED_PUSH_LIMITS.prepareMs + 1_000);
        expect(signal.aborted).toBe(false);
      };
      await expect(pushBranch(hardenedOpts())).resolves.toMatchObject({ pushed: true });
    });
    test("the deadline of the preparation covers the check", async () => {
      vi.useFakeTimers();
      checkRepo.mockReturnValue(new Promise(() => {}));
      const p = caught();
      await vi.advanceTimersByTimeAsync(240_000);
      await p;
      expect(reports()).toEqual([refusedReport("prepare_timeout", { stage: "repo_check" })]);
    });
  });

  describe("an end event", () => {
    const endIt = () => endApprovedPushRuns({ userId: "user-1", conversationId: "conv-1" }, { endedBy: "session_end", closeReason: "idle" });

    test.each([
      [
        "repo_check",
        "during the check",
        () => {
          checkRepo.mockImplementation(async () => {
            endIt();
            return { verdict: "current" };
          });
        },
      ],
      [
        "mint",
        "and it wins over what the token request says",
        () => {
          h.mintImpl = async () => {
            endIt();
            throw new PushMintError("network");
          };
        },
      ],
      [
        "mint",
        "after the token arrived, at the last check before the child",
        () => {
          h.mintImpl = async () => void endIt();
        },
      ],
    ])("in %s, %s: the push does not start, nothing is reported here, and the line names the cause", async (phase, _when, arrange) => {
      h.prepare = quickStore;
      arrange();
      const err = await caught();
      expect(err).toMatchObject({ name: "ApprovedPushEndedError", endedBy: "session_end", closeReason: "idle", phase });
      expect(h.reports).toEqual([]);
      expect(h.removed).toBe(1);
      expect(lines[1]).toMatch(new RegExp(`^approved_push outcome=ended ended_by=session_end close_reason=idle stage=${phase} `));
    });

    test("after the push has started it changes nothing", async () => {
      h.prepare = quickStore;
      h.authImpl = async () => {
        expect(endIt()).toBe(0);
        return Buffer.from("");
      };
      await expect(pushBranch(hardenedOpts())).resolves.toMatchObject({ pushed: true });
    });

    test("while the run directory exists: no directory and no descriptor stays", async () => {
      const { promise, resolve } = Promise.withResolvers<void>();
      const p = caught();
      const poll = setInterval(() => {
        if ((fx.runDirs() ?? []).length === 0) return;
        clearInterval(poll);
        expect(endApprovedPushRuns({ userId: "user-1" }, { endedBy: "stop" })).toBe(1);
        resolve();
      }, 0);
      await promise;
      expect(await p).toMatchObject({ name: "ApprovedPushEndedError", endedBy: "stop" });
      expect(checkRepo).not.toHaveBeenCalled();
      expect(fx.runDirs()).toEqual([]);
      expect(await openDescriptorsUnder(fx.base)).toEqual([]);
    });

    test("while waiting for a place it ends the wait", async () => {
      const holder = beginApprovedPushRun(ids());
      await holder.waitForPlace();
      const p = caught();
      await Promise.resolve();
      expect(endApprovedPushRuns({ conversationId: "conv-1" }, { endedBy: "stop" })).toBe(2);
      expect(await p).toMatchObject({ name: "ApprovedPushEndedError", endedBy: "stop", phase: "queue" });
      holder.finish();
    });
  });

  describe("shutdown", () => {
    test("a preparing push prints its line at once, and no second one", async () => {
      h.prepare = async (run) => {
        beginApprovedPushShutdown();
        expect(lines).toHaveLength(2); // printed synchronously
        throw (run as ApprovedPushRun).signal.reason;
      };
      expect(await caught()).toMatchObject({ name: "ApprovedPushEndedError", endedBy: "shutdown" });
      expect(lines).toHaveLength(2);
      expect(lines[1]).toMatch(/^approved_push outcome=shutdown ended_by=shutdown stage=queue /);
      expect(h.reports).toEqual([]);
    });
    test("a push that was ended before the shutdown keeps its first cause", async () => {
      h.prepare = async (run) => {
        endApprovedPushRuns({ userId: "user-1" }, { endedBy: "session_end", closeReason: "idle" });
        beginApprovedPushShutdown();
        throw (run as ApprovedPushRun).signal.reason;
      };
      expect(await caught()).toMatchObject({ endedBy: "session_end" });
      expect(lines).toHaveLength(2);
      expect(lines[1]).toMatch(/^approved_push outcome=ended ended_by=session_end close_reason=idle stage=queue /);
    });
    test("a started push is reported once as class shutdown, and its own end adds nothing", async () => {
      h.prepare = quickStore;
      h.authImpl = async () => {
        beginApprovedPushShutdown();
        throw Object.assign(new Error("x"), { killed: true });
      };
      expect((await caught()).message).toMatch(/MAY HAVE been pushed/);
      expect(reports()).toEqual([failedReport("shutdown")]);
      expect(lines).toHaveLength(2);
      expect(lines[1]).toMatch(/^approved_push outcome=shutdown ended_by=shutdown stage=push /);
    });
    test("after it, no push starts: one start line, one outcome line", async () => {
      beginApprovedPushShutdown();
      expect(await caught()).toMatchObject({ endedBy: "shutdown" });
      expect(lines).toEqual(["approved_push_started {}\n", "approved_push outcome=shutdown ended_by=shutdown stage=queue {}\n"]);
    });
  });

  describe("the log line", () => {
    test("one start line and one outcome line, plain text, with buckets and times, and without an identifier", async () => {
      await pushBranch(hardenedOpts());
      expect(lines).toHaveLength(2);
      expect(lines[0]).toBe("approved_push_started {}\n");
      expect(lines[1]).toMatch(
        /^approved_push outcome=pushed size=lt_1mb objects=lt_1k queue_ms=\d+ copy_ms=\d+ commit_ms=\d+ import_ms=\d+ closure_ms=\d+ repo_check_ms=\d+ mint_ms=\d+ push_ms=\d+ \{\}\n$/,
      );
      expect(() => JSON.parse(lines[1])).toThrow();
      for (const id of [sha, fx.workspaceId, fx.base, "feat-x", "o/r", "user-1", "conv-1"]) expect(lines.join("")).not.toContain(id);
      expect(h.logInfo).not.toHaveBeenCalled(); // the legacy success log names branch and repository
    });
  });

  describe("the run directory never outlives the call (except process death)", () => {
    test("two pushes of one workspace run one after the other, from different directories", async () => {
      await Promise.all([pushBranch(hardenedOpts()), pushBranch(hardenedOpts({ branch: "feat-y" }))]);
      expect(new Set(authCalls().map((c) => c.opts.sealed?.store.gitDir)).size).toBe(2);
      expect(fx.runDirs()).toEqual([]);
    });

    test("the place is given back when the store is sealed: two pushes in the token request do not hold up a third", async () => {
      const tenants = ["b", "c", "d"].map((user) => {
        const workspaceId = randomUUID();
        const workspacePath = join(fx.workspacesRoot, workspaceId);
        cpSync(work, workspacePath, { recursive: true });
        return hardenedOpts({ workspacePath, approved: { userId: user, conversationId: "c", workspaceId, checkRepo } });
      });
      const gate = Promise.withResolvers<void>();
      let minting = 0;
      h.mintImpl = async () => {
        minting++;
        await gate.promise;
      };
      const all = Promise.all(tenants.map((o) => pushBranch(o)));
      try {
        await vi.waitFor(() => expect(minting).toBe(APPROVED_PUSH_LIMITS.maxPreparing + 1), { timeout: 8_000 });
      } finally {
        gate.resolve();
        await all;
      }
    });

    test("it exists while the push runs, and is gone after a failed push whose text is path-stripped", async () => {
      h.authImpl = async () => {
        const dir = authCalls()[0].opts.sealed?.store.gitDir ?? "";
        expect(existsSync(dir)).toBe(true);
        throw Object.assign(new Error("failed"), { stderr: Buffer.from(`fatal: unable to access '${dir}/config': denied`) });
      };
      const err = await caught();
      expect(err.message).toMatch(/^Git push failed: /);
      expect(err.message).not.toContain(fx.base);
      expect(fx.runDirs()).toEqual([]);
    });

    test("a failed push without stderr does not show the path in Node's own message", async () => {
      h.prepare = quickStore;
      h.authImpl = async () => {
        throw new Error(`Command failed: git --git-dir=${fx.base}/x push`);
      };
      expect((await caught()).message).not.toContain(fx.base);
    });

    test.each([
      ["EBUSY", "EBUSY"],
      ["not an errno /etc/passwd", "unknown"],
    ])("a removal that fails (%s) changes neither result nor place, and is reported by code", async (code, cls) => {
      h.prepare = quickStore;
      h.removeFault = { code };
      await expect(pushBranch(hardenedOpts())).resolves.toEqual({ branch: "feat-x", pushed: true, commit: sha });
      expect(reports()).toEqual([
        [
          null,
          {
            feature: "cc-push",
            op: "isolated-dir-dispose-failed",
            message: "cc-push: the isolated push directory could not be removed",
            tags: { class: cls },
            extra: { class: cls },
          },
        ],
      ]);
      await pushBranch(hardenedOpts()); // the place came back
      expect(authCalls()).toHaveLength(2);
    });
  });

  describe("a push that fails after the approval was consumed", () => {
    beforeEach(() => {
      h.prepare = quickStore;
    });
    const failing = (stderr: string, extra: Record<string, unknown> = {}) => {
      h.authImpl = async () => {
        throw Object.assign(new Error("Command failed"), { stderr: Buffer.from(stderr), ...extra });
      };
    };

    test.each([
      ["unpack", "error: remote unpack failed: eof before pack header"],
      ["unpack", " ! [remote rejected] feat-x -> feat-x (unpacker error)"],
      ["auth", "remote: Invalid username or token. Authentication failed for 'https://github.com/o/r.git/'"],
      ["auth", "fatal: could not read Username for 'https://github.com': terminal prompts disabled"],
      ["non_fast_forward", " ! [rejected]        abc -> feat-x (non-fast-forward)"],
      ["non_fast_forward", " ! [rejected]        abc -> feat-x (fetch first)"],
      ["other", "something unexpected"],
    ])("class %s is reported with the closed enum only", async (cls, stderr) => {
      failing(stderr);
      await expect(pushBranch(hardenedOpts())).rejects.toThrow(/^Git push failed: /);
      const r = reports().filter(([, o]) => o.op === "push-failed-after-consume");
      expect(r).toEqual([failedReport(cls)]);
    });

    test.each([
      ["an exit code", { code: 128, signal: null }, "128"],
      ["an errno", { code: "ENOENT" }, "ENOENT"],
      ["a signal", { code: null, signal: "SIGKILL" }, "SIGKILL"],
      ["anything else", { code: "a path /x y" }, "other"],
    ])("class other carries the child's own ending as its closed cause: %s", async (_n, ending, cause) => {
      failing("something unexpected", ending);
      await expect(pushBranch(hardenedOpts())).rejects.toThrow(/^Git push failed: /);
      expect(reports()).toEqual([failedReport("other", cause)]);
      expect(lines[1]).toContain(`outcome=push_failed class=other detail=${cause} stage=push`);
    });

    test("the REAL GitHub 403 (no contents:write) classifies as auth, not other", async () => {
      failing(
        "remote: Permission to o/r.git denied to soleur-app[bot].\nfatal: unable to access 'https://github.com/o/r.git/': The requested URL returned error: 403\n",
      );
      await expect(pushBranch(hardenedOpts())).rejects.toThrow(/^Git push failed: /);
      expect(reports().filter(([, o]) => o.op === "push-failed-after-consume")).toEqual([failedReport("auth")]);
    });

    test.each([
      "fatal: unable to access 'https://github.com/o/r.git/': Failed to connect to github.com port 443 after 129000 ms: Connection timed out",
      "fatal: unable to access 'https://github.com/o/r.git/': Connection timed out after 30001 milliseconds",
    ])("a connect timeout (nothing landed) is NOT class timeout and does not say the push MAY HAVE been pushed", async (stderr) => {
      failing(stderr);
      const p = pushBranch(hardenedOpts());
      await expect(p).rejects.toThrow(/^Git push failed: /);
      await expect(p).rejects.not.toThrow(/MAY HAVE been pushed/);
      expect(reports().filter(([, o]) => o.op === "push-failed-after-consume")).toEqual([failedReport("other")]);
    });

    test.each([
      ["killed", { killed: true }],
      ["SIGTERM", { signal: "SIGTERM" }],
      ["ETIMEDOUT", { code: "ETIMEDOUT" }],
    ])("class timeout comes from the child (%s), with no stderr at all", async (_label, extra) => {
      failing("", extra);
      await expect(pushBranch(hardenedOpts())).rejects.toThrow(/MAY HAVE been pushed/);
      expect(reports().filter(([, o]) => o.op === "push-failed-after-consume")).toEqual([failedReport("timeout")]);
    });

    test.each([
      "remote: error: File timeout exceeded.bin is 120.00 MB; this exceeds GitHub's file size limit",
      "fatal: unable to access 'https://github.com/o/r.git/': timeout exceeded",
    ])("stderr text that says 'timeout exceeded' cannot forge class timeout (Node puts stderr into the error message): %s", async (stderr) => {
      // Node's execFile error message is `Command failed: <cmd>\n<stderr>`, so the stderr text is in `message` as well. A real
      // timeout carries killed/SIGTERM and no such marker.
      failing(stderr, { message: `Command failed: git push\n${stderr}` });
      const p = pushBranch(hardenedOpts());
      await expect(p).rejects.toThrow(/^Git push failed: /);
      await expect(p).rejects.not.toThrow(/MAY HAVE been pushed/);
      expect(reports().filter(([, o]) => o.op === "push-failed-after-consume")).toEqual([failedReport("other")]);
    });

    test.each(["a", "e", "r", "o"])(
      "a one-letter branch (%s) does not eat letters out of the git-authored words: 'Authentication failed' stays class auth",
      async (branch) => {
        failing("fatal: Authentication failed for 'https://github.com/o/r.git/'");
        await expect(pushBranch(hardenedOpts({ branch }))).rejects.toThrow(/^Git push failed: /);
        expect(reports().filter(([, o]) => o.op === "push-failed-after-consume")).toEqual([failedReport("auth")]);
      },
    );

    test.each([
      ["a one-letter branch against the 'remote:' line prefix", "e", "remote: Permission to o/r.git denied to x."],
      ["the ref spelled refs/heads/<branch> in a host echo", "unpack", "remote: error: GH013: Repository rule violations found for refs/heads/unpack."],
    ])("%s", async (label, branch, stderr) => {
      failing(stderr);
      await expect(pushBranch(hardenedOpts({ branch }))).rejects.toThrow(/^Git push failed: /);
      const cls = label.startsWith("a one-letter") ? "auth" : "other";
      expect(reports().filter(([, o]) => o.op === "push-failed-after-consume")).toEqual([failedReport(cls)]);
    });

    test("a repository named like a class cannot forge it through the remote URL echo (owner/repo is removed as a slug)", async () => {
      failing("fatal: repository 'https://github.com/o/unpack.git/' not found");
      await expect(pushBranch(hardenedOpts({ repo: "unpack" }))).rejects.toThrow(/^Git push failed: /);
      expect(reports().filter(([, o]) => o.op === "push-failed-after-consume")).toEqual([failedReport("other")]);
    });

    test("removing the slug cannot JOIN its neighbours into a class word ('unp' + 'a/r' + 'ack' must not become 'unpack')", async () => {
      failing("error: remote unpa/rack failed");
      await expect(pushBranch(hardenedOpts({ owner: "a", repo: "r" }))).rejects.toThrow(/^Git push failed: /);
      expect(reports().filter(([, o]) => o.op === "push-failed-after-consume")).toEqual([failedReport("other")]);
    });

    test.each([
      ["a branch named like a class in a ref-status line", "unpack-fix", " ! [remote rejected] abcdef0 -> unpack-fix (protected branch hook declined)"],
      ["a branch named non-fast-forward echoed by the host", "non-fast-forward", "remote: error: GH013: Repository rule violations found for refs/heads/non-fast-forward."],
      ["a branch named unpack in the failed-to-push echo and a remote-rejected line", "unpack", "error: failed to push some refs to 'https://github.com/o/r.git'\n ! [remote rejected] abc -> unpack (some other reason)"],
    ])("%s cannot forge the class (agent-chosen names are not matched)", async (_label, branch, stderr) => {
      failing(stderr);
      await expect(pushBranch(hardenedOpts({ branch }))).rejects.toThrow(/^Git push failed: /);
      expect(reports().filter(([, o]) => o.op === "push-failed-after-consume")).toEqual([failedReport("other")]);
    });

    test("a timeout says the push MAY have landed (never reads as 'nothing landed') and is reported as class timeout", async () => {
      failing("", { killed: true, signal: "SIGTERM" });
      const p = pushBranch(hardenedOpts());
      await expect(p).rejects.toThrow(/MAY HAVE been pushed/);
      await expect(p).rejects.toThrow(/Ask the user to check the remote branch before asking for a new approval/);
      await expect(p).rejects.toThrow(/^Git push failed: /);
      expect(reports().filter(([, o]) => o.op === "push-failed-after-consume")).toEqual([failedReport("timeout")]);
    });

    test("the legacy path reports nothing and keeps its error shape", async () => {
      failing("remote: nope");
      await expect(pushBranch(opts({ commitSha: sha }))).rejects.toThrow(/^Git push failed: remote: nope$/);
      expect(h.reports).toEqual([]);
    });
  });
});
