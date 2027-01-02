// Tests for the git-data cross-tenant isolation boundary — epic #5274 Phase 3
// Sub-PR 3.C / ADR-068 §6 (AC3). Security invariants asserted at the RPC/argv
// entry (never via an LLM prompt): a non-member session (a) CANNOT read
// tenant-B git-data (fetch authz, GitDataAuthorizationError, no transport call),
// (b) CANNOT write tenant-B git-data (D2 write-boundary sentinel in
// replicateToGitData — TS-1: no push), and (c) a non-member / indeterminate RPC
// fails CLOSED. The whole boundary is inert at flag-off (dark until the 3.D flip).

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";

const TEST_PIN = makeEd25519Pin();

const gitTransport = vi.fn().mockResolvedValue(Buffer.from("")); // push + fetch
const sshProvision = vi.fn().mockResolvedValue(Buffer.from(""));
const execFileSyncMock = vi.fn((..._args: unknown[]) => Buffer.from("")); // local `git remote`
const rpcMock = vi.fn();
const warnSpy = vi.fn();
const reportSpy = vi.fn();

vi.mock("@/server/git-auth", () => ({
  gitWithPrivateKeyAuth: (...args: unknown[]) => gitTransport(...args),
  sshWithPrivateKeyAuth: (...args: unknown[]) => sshProvision(...args),
}));
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({ rpc: rpcMock })),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  warnSilentFallback: (...args: unknown[]) => warnSpy(...args),
  reportSilentFallback: (...args: unknown[]) => reportSpy(...args),
}));
vi.mock("child_process", async (importOriginal) => ({
  ...(await importOriginal<typeof import("child_process")>()),
  execFileSync: (...args: unknown[]) => execFileSyncMock(...args),
}));
// The pre-push check's local listing (#13891 review D6) runs through the shared async runner: one local branch, so the
// replication reaches its push.
const LOCAL_MAIN = "a".repeat(40);
vi.mock("@/server/workspace-local-git", () => ({
  runWorkspaceLocalGit: async (args: string[]) =>
    Buffer.from(args.includes("refs/heads") ? `${"a".repeat(40)}  refs/heads/main\n` : ""),
}));

import {
  authorizeGitDataAccess,
  checkGitDataMembership,
  fetchFromGitData,
  fetchStoreHeads,
  GitDataAuthorizationError,
  listGitDataStore,
} from "@/server/git-data-client";
import { replicateToGitData } from "@/server/git-data-replication";
import { RuntimeAuthError } from "@/lib/supabase/tenant";
import logger from "@/server/logger";

const WS_A = "11111111-1111-1111-1111-111111111111";
const WS_B = "22222222-2222-2222-2222-222222222222";
const USER_A = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
const WT = "33333333-3333-3333-3333-333333333333";

beforeEach(() => {
  gitTransport.mockClear().mockResolvedValue(Buffer.from(""));
  sshProvision.mockClear().mockResolvedValue(Buffer.from(""));
  execFileSyncMock.mockClear().mockReturnValue(Buffer.from(""));
  rpcMock.mockReset();
  warnSpy.mockClear();
  reportSpy.mockClear();
  vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
  vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", "transport-key");
  vi.stubEnv("GIT_PROVISION_SSH_PRIVATE_KEY", "provision-key");
  // #7226: a valid generated pin, so the store-enabled paths resolve one (never a real key).
  vi.stubEnv("GIT_DATA_SSH_HOST_KEY", TEST_PIN);
});

afterEach(() => {
  vi.unstubAllEnvs();
});

describe("authorizeGitDataAccess — fail-closed membership gate", () => {
  it("authorizes a confirmed member (RPC → true)", async () => {
    rpcMock.mockResolvedValue({ data: true, error: null });
    const ok = await authorizeGitDataAccess({ userId: USER_A, workspaceId: WS_A, op: "fetch" });
    expect(ok).toBe(true);
    expect(rpcMock).toHaveBeenCalledWith("is_workspace_member", {
      p_workspace_id: WS_A,
      p_user_id: USER_A,
    });
    expect(warnSpy).not.toHaveBeenCalled();
    expect(reportSpy).not.toHaveBeenCalled();
  });

  it("(c) DENIES a confirmed non-member (RPC → false) + security breadcrumb", async () => {
    rpcMock.mockResolvedValue({ data: false, error: null });
    const ok = await authorizeGitDataAccess({ userId: USER_A, workspaceId: WS_B, op: "fetch" });
    expect(ok).toBe(false);
    expect(warnSpy).toHaveBeenCalledTimes(1);
    expect(warnSpy.mock.calls[0][1]).toMatchObject({
      feature: "git-data-authz",
      op: "fetch-deny",
    });
    // The raw workspaceId must NOT appear in telemetry extra (hashed).
    expect(warnSpy.mock.calls[0][1].extra).not.toHaveProperty("workspaceId");
  });

  it("DENIES (fail-closed) on RPC error + error breadcrumb", async () => {
    rpcMock.mockResolvedValue({ data: null, error: { message: "boom", code: "42501" } });
    const ok = await authorizeGitDataAccess({ userId: USER_A, workspaceId: WS_A, op: "write" });
    expect(ok).toBe(false);
    expect(reportSpy).toHaveBeenCalledTimes(1);
    expect(reportSpy.mock.calls[0][1]).toMatchObject({ feature: "git-data-authz", op: "write-deny" });
  });

  it("DENIES (fail-closed) when userId is missing", async () => {
    const ok = await authorizeGitDataAccess({ userId: undefined, workspaceId: WS_A, op: "write" });
    expect(ok).toBe(false);
    expect(rpcMock).not.toHaveBeenCalled();
    expect(reportSpy).toHaveBeenCalledTimes(1);
  });

  it("DENIES (fail-closed) when the tenant client throws RuntimeAuthError", async () => {
    const { getFreshTenantClient } = await import("@/lib/supabase/tenant");
    vi.mocked(getFreshTenantClient).mockRejectedValueOnce(new RuntimeAuthError("jwt_mint", "no jwt"));
    const ok = await authorizeGitDataAccess({ userId: USER_A, workspaceId: WS_A, op: "fetch" });
    expect(ok).toBe(false);
    expect(reportSpy).toHaveBeenCalledTimes(1);
  });
});

// (review A8, CLO F2) The backup-pending marker decides whether a redeploy keeps the only copy of unsaved work, so its
// membership re-check must tell a DEFINITE non-member (skip the marker) from an indeterminate answer (write it).
describe("checkGitDataMembership — three states", () => {
  it.each([
    ["RPC true", "member", { data: true, error: null }],
    ["RPC false", "non-member", { data: false, error: null }],
    ["RPC error", "indeterminate", { data: null, error: { message: "boom", code: "08006" } }],
    ["RPC answers neither true nor false", "indeterminate", { data: null, error: null }],
  ])("%s → %s", async (_n, state, answer) => {
    rpcMock.mockResolvedValue(answer);
    await expect(checkGitDataMembership({ userId: USER_A, workspaceId: WS_A, op: "write" })).resolves.toBe(state);
  });

  it("a throwing tenant client is indeterminate, never a non-member", async () => {
    const { getFreshTenantClient } = await import("@/lib/supabase/tenant");
    vi.mocked(getFreshTenantClient).mockRejectedValueOnce(new RuntimeAuthError("jwt_mint", "no jwt"));
    await expect(checkGitDataMembership({ userId: USER_A, workspaceId: WS_A, op: "write" })).resolves.toBe("indeterminate");
    vi.mocked(getFreshTenantClient).mockRejectedValueOnce(new Error("socket hang up"));
    await expect(checkGitDataMembership({ userId: USER_A, workspaceId: WS_A, op: "write" })).resolves.toBe("indeterminate");
  });

  it("a missing userId is indeterminate (no RPC)", async () => {
    await expect(checkGitDataMembership({ userId: undefined, workspaceId: WS_A, op: "write" })).resolves.toBe("indeterminate");
    expect(rpcMock).not.toHaveBeenCalled();
  });
});

describe("fetchFromGitData — authorized read", () => {
  it("(a) a non-member CANNOT read tenant-B git-data (throws, no transport)", async () => {
    rpcMock.mockResolvedValue({ data: false, error: null });
    await expect(
      fetchFromGitData({ userId: USER_A, workspaceId: WS_B, worktreeId: WT, workspacePath: "/tmp/ws" }),
    ).rejects.toBeInstanceOf(GitDataAuthorizationError);
    expect(gitTransport).not.toHaveBeenCalled();
  });

  it("a url.* rewrite (or a remote named by the explicit URL) in the workspace config REFUSES the fetch: no transport, no cross-tenant read", async () => {
    rpcMock.mockResolvedValue({ data: true, error: null });
    for (const lines of [
      "url.ssh://git@evil.invalid/.insteadof\0",
      "remote.ssh://git@10.0.1.20/mnt/git-data/repositories/x.git.url\0",
    ]) {
      gitTransport.mockClear();
      execFileSyncMock.mockImplementation((...a: unknown[]) => {
        const args = a[1] as string[];
        if (args.includes("--get-regexp")) return Buffer.from(lines);
        return Buffer.from("");
      });
      await expect(
        fetchFromGitData({ userId: USER_A, workspaceId: WS_A, worktreeId: WT, workspacePath: "/tmp/ws" }),
      ).rejects.toThrow(/refused/);
      expect(gitTransport).not.toHaveBeenCalled();
    }
    execFileSyncMock.mockReset().mockReturnValue(Buffer.from(""));
  });

  it("a confirmed member fetches its own worktree namespace into REMOTE-TRACKING refs (never local heads — 3.D data-loss guard)", async () => {
    rpcMock.mockResolvedValue({ data: true, error: null });
    await fetchFromGitData({ userId: USER_A, workspaceId: WS_A, worktreeId: WT, workspacePath: "/tmp/ws" });
    // the overlay fetch, then the rescue-heads listing (review D3(b)); the empty listing fetches nothing more
    expect(gitTransport).toHaveBeenCalledTimes(2);
    expect((gitTransport.mock.calls[1][0] as string[]).slice(0, 1)).toEqual(["ls-remote"]);
    const argv = gitTransport.mock.calls[0][0] as string[];
    expect(argv).toContain("fetch");
    // CTO ruling (3.D): the fetch lands in refs/remotes/git-data/* — a remote-
    // tracking namespace git can NEVER refuse and that can never discard a
    // checked-out branch. The caller (ensure-workspace-repo fresh-graft) does a
    // guarded `reset --hard refs/remotes/git-data/<primary>` to overlay the tip.
    expect(argv).toContain(`+refs/soleur/worktrees/${WT}/heads/*:refs/remotes/git-data/*`);
    expect(argv).toContain(`+refs/soleur/worktrees/${WT}/tags/*:refs/tags/*`);
    // CTO F13: rescue heads (`soleur-store-tip-<sha12>`, one per distinct skipped store tip) are
    // excluded from the overlay fetch — they are never overlaid, and pulling them all at every
    // graft would grow the 60 s fetch without bound. NEGATIVE refspec, NOT --prune (which would
    // delete store-only branches). Argument position is not asserted: git applies a negative
    // refspec to the whole fetch, whatever its position. That the refspec really excludes the
    // rescue heads is proven against real git in ensure-workspace-repo-ancestry-real-git.test.ts (S5).
    const negative = `^refs/soleur/worktrees/${WT}/heads/soleur-store-tip-*`;
    expect(argv).toContain(negative);
    expect(argv).not.toContain("--prune");
    // NEGATIVE (the data-loss hazard the retarget closes): NO refspec destination
    // may map into a local branch — a `+…:refs/heads/*` force-fetch into a live
    // checked-out branch discards local-only commits.
    expect(argv.some((a) => a.includes(":refs/heads/"))).toBe(false);
    // The transport target MUST be the EXPLICIT URL built from the authorized
    // workspaceId — never a local remote NAME that could point at another tenant.
    expect(argv).toContain(`ssh://git@10.0.1.20/mnt/git-data/repositories/${WS_A}.git`);
    expect(argv).not.toContain("git-data");
  });

  // Review D3(b): the store's rescue heads come back as local branches at a fresh clone, capped at 256.
  const rescueListing = (n: number): Buffer =>
    Buffer.from(
      Array.from({ length: n }, (_, i) => `${"b".repeat(40)}\trefs/soleur/worktrees/${WT}/heads/soleur-store-tip-${i.toString(16).padStart(12, "0")}`).join("\n") + "\n",
    );
  const lsRemoteAnswers = (listing: Buffer) =>
    gitTransport.mockImplementation(async (argv: string[]) => (argv[0] === "ls-remote" ? listing : Buffer.from("")));

  it("D3(b) rescue heads in the store: a second, non-force, no-tags fetch lands them as LOCAL branches", async () => {
    rpcMock.mockResolvedValue({ data: true, error: null });
    lsRemoteAnswers(rescueListing(2));
    await fetchFromGitData({ userId: USER_A, workspaceId: WS_A, worktreeId: WT, workspacePath: "/tmp/ws" });
    expect(gitTransport).toHaveBeenCalledTimes(3);
    const ls = gitTransport.mock.calls[1][0] as string[];
    expect(ls).toEqual(["ls-remote", `ssh://git@10.0.1.20/mnt/git-data/repositories/${WS_A}.git`, `refs/soleur/worktrees/${WT}/heads/soleur-store-tip-*`]);
    const argv = gitTransport.mock.calls[2][0] as string[];
    expect(argv).toEqual([
      "fetch",
      "--update-shallow",
      "--no-tags",
      `ssh://git@10.0.1.20/mnt/git-data/repositories/${WS_A}.git`,
      `refs/soleur/worktrees/${WT}/heads/soleur-store-tip-*:refs/heads/soleur-store-tip-*`,
    ]);
    expect(argv.some((a) => a.startsWith("+"))).toBe(false);
  });

  it("D3(b) more than 256 rescue heads: none is fetched, the operator is paged, and the caller is told (false)", async () => {
    rpcMock.mockResolvedValue({ data: true, error: null });
    lsRemoteAnswers(rescueListing(257));
    const warn = vi.spyOn(logger, "warn");
    try {
      await expect(
        fetchFromGitData({ userId: USER_A, workspaceId: WS_A, worktreeId: WT, workspacePath: "/tmp/ws" }),
      ).resolves.toBe(false);
      expect(gitTransport).toHaveBeenCalledTimes(2);
      const pages = reportSpy.mock.calls.filter((c) => (c[1] as { op?: string }).op === "git-data-unavailable");
      expect(pages).toHaveLength(1);
      expect((pages[0][1] as { tags: Record<string, string> }).tags).toMatchObject({ reason: "other", phase: "session_start" });
      // (review) The companion line names the cause apart from the other `reason=other` pages and carries the page's
      // own user_id_hash tag, so the runbook can tell this tester's page from a storage outage. Counts and hashes only.
      const lines = warn.mock.calls.filter((c) => (c[0] as { op?: string }).op === "git-data-rescue-heads-over-cap");
      expect(lines).toHaveLength(1);
      expect(lines[0][0]).toEqual({
        op: "git-data-rescue-heads-over-cap",
        count: 257,
        max: 256,
        user_id_hash: (pages[0][1] as { tags: Record<string, string> }).tags.user_id_hash,
      });
      expect(String(lines[0][1])).toContain("git-data rescue heads over cap");
      expect(JSON.stringify(lines)).not.toContain(USER_A);
      expect(JSON.stringify(lines)).not.toContain(WT);
    } finally {
      warn.mockRestore();
    }
  });

  it("D3(b) exactly 256 rescue heads are still fetched (the cap is inclusive)", async () => {
    rpcMock.mockResolvedValue({ data: true, error: null });
    lsRemoteAnswers(rescueListing(256));
    await expect(
      fetchFromGitData({ userId: USER_A, workspaceId: WS_A, worktreeId: WT, workspacePath: "/tmp/ws" }),
    ).resolves.toBe(true);
    expect(gitTransport).toHaveBeenCalledTimes(3);
  });

  it("D3(b) no rescue head in the store: nothing to fetch, the caller is told complete (true)", async () => {
    rpcMock.mockResolvedValue({ data: true, error: null });
    lsRemoteAnswers(Buffer.from(""));
    await expect(
      fetchFromGitData({ userId: USER_A, workspaceId: WS_A, worktreeId: WT, workspacePath: "/tmp/ws" }),
    ).resolves.toBe(true);
    expect(gitTransport).toHaveBeenCalledTimes(2);
  });

  // (review, #8629) The transport's error embeds its argv: the store URL names the workspace id (=== auth.users.id) and
  // the refspec names the user's namespace. The report goes on the MESSAGE path with path-free facts only.
  it("D3(b) a failing rescue fetch never fails the overlay fetch; it is reported on the message path with no raw id, and paged", async () => {
    rpcMock.mockResolvedValue({ data: true, error: null });
    const argvText = `ls-remote ssh://git@10.0.1.20/mnt/git-data/repositories/${WS_A}.git refs/soleur/worktrees/${WT}/heads/soleur-store-tip-*`;
    gitTransport.mockImplementation(async (argv: string[]) => {
      if (argv[0] === "ls-remote") {
        throw Object.assign(new Error(`Command failed: git ${argvText} (user ${USER_A})`), {
          code: 128,
          stderr: `fatal: could not read ${WS_A}.git for ${USER_A}`,
        });
      }
      return Buffer.from("");
    });
    await expect(
      fetchFromGitData({ userId: USER_A, workspaceId: WS_A, worktreeId: WT, workspacePath: "/tmp/ws" }),
    ).resolves.toBe(false);
    const reports = reportSpy.mock.calls.filter((c) => (c[1] as { op?: string }).op === "git-data-rescue-heads-fetch");
    expect(reports).toHaveLength(1);
    expect(reports[0][0]).toBeNull();
    expect((reports[0][1] as { extra: Record<string, unknown> }).extra).toMatchObject({ exitStatus: 128 });
    const dump = JSON.stringify(reports, (_k, v: unknown) =>
      v instanceof Error ? { message: v.message, stack: v.stack, ...(v as object) } : v,
    );
    expect(dump).not.toContain(USER_A);
    expect(dump).not.toContain(WS_A);
    expect(dump).not.toContain(WT);
    // the marker the caller keeps is paged, so the card's "We've been alerted" holds
    const pages = reportSpy.mock.calls.filter((c) => (c[1] as { op?: string }).op === "git-data-unavailable");
    expect(pages).toHaveLength(1);
    expect((pages[0][1] as { tags: Record<string, string> }).tags).toMatchObject({ phase: "session_start" });
  });

  it("is a NO-OP at flag-off (no authz, no transport)", async () => {
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "");
    await fetchFromGitData({ userId: USER_A, workspaceId: WS_A, worktreeId: WT, workspacePath: "/tmp/ws" });
    expect(rpcMock).not.toHaveBeenCalled();
    expect(gitTransport).not.toHaveBeenCalled();
  });
});

describe("fetchStoreHeads: the fetch into a copy that is in use (#15006)", () => {
  const params = { userId: USER_A, workspaceId: WS_A, worktreeId: WT, workspacePath: "/tmp/ws" };

  it("one fetch, with the caller's signal", async () => {
    rpcMock.mockResolvedValue({ data: true, error: null });
    const { signal } = new AbortController();
    await fetchStoreHeads(params, signal);
    expect(gitTransport).toHaveBeenCalledTimes(1);
    expect(gitTransport.mock.calls[0][0]).toEqual([
      "fetch",
      "--update-shallow",
      "--prune",
      "--no-tags",
      "--no-recurse-submodules",
      "--no-auto-maintenance",
      "--no-write-fetch-head",
      `ssh://git@10.0.1.20/mnt/git-data/repositories/${WS_A}.git`,
      `+refs/soleur/worktrees/${WT}/heads/*:refs/remotes/git-data/*`,
      `^refs/soleur/worktrees/${WT}/heads/soleur-store-tip-*`,
    ]);
    expect(gitTransport.mock.calls[0][3]).toEqual({ cwd: "/tmp/ws", timeout: 25_000, signal, noLazyFetch: true });
  });

  it("a non-member, a membership check that does not answer and a call that was given up send nothing, and each says why", async () => {
    rpcMock.mockResolvedValue({ data: false, error: null });
    await expect(fetchStoreHeads(params)).rejects.toMatchObject({ name: "GitDataAuthorizationError", reason: "not-member" });
    rpcMock.mockResolvedValue({ data: null, error: { message: "boom", code: "08006" } });
    await expect(fetchStoreHeads(params)).rejects.toMatchObject({ name: "GitDataAuthorizationError", reason: "indeterminate" });
    rpcMock.mockResolvedValue({ data: true, error: null });
    await expect(fetchStoreHeads(params, AbortSignal.abort())).rejects.toThrow(/abort/i);
    expect(gitTransport).not.toHaveBeenCalled();
  });
});

describe("replicateToGitData — D2 write-boundary sentinel (TS-1)", () => {
  it("(b) a non-member CANNOT write tenant-B git-data (rejects, NO push)", async () => {
    rpcMock.mockResolvedValue({ data: false, error: null });
    await expect(
      replicateToGitData({
        workspacePath: "/tmp/ws",
        workspaceId: WS_B,
        worktreeId: WT,
        leaseGeneration: 4,
        userId: USER_A,
      }),
    ).rejects.toBeInstanceOf(GitDataAuthorizationError);
    // TS-1: the transport push MUST NOT fire on a denied write.
    expect(gitTransport).not.toHaveBeenCalled();
    expect(warnSpy).toHaveBeenCalledTimes(1);
    expect(warnSpy.mock.calls[0][1]).toMatchObject({ feature: "git-data-authz", op: "write-deny" });
  });

  it("a confirmed member's write proceeds to the fenced push", async () => {
    rpcMock.mockResolvedValue({ data: true, error: null });
    await replicateToGitData({
      workspacePath: "/tmp/ws",
      workspaceId: WS_A,
      worktreeId: WT,
      leaseGeneration: 4,
      userId: USER_A,
    });
    // the pre-push store check's ls-remote (#13891, CTO V2), then exactly one push
    expect(gitTransport.mock.calls.map((c) => (c[0] as string[])[0])).toEqual(["ls-remote", "push"]);
    const argv = gitTransport.mock.calls[1][0] as string[];
    expect(argv).toContain("push");
    // (review D2) an explicit sha per ref under its own lease, into this user's namespace
    expect(argv).toContain(`${LOCAL_MAIN}:refs/soleur/worktrees/${WT}/heads/main`);
    expect(argv).toContain(`--force-with-lease=refs/soleur/worktrees/${WT}/heads/main:`);
  });

  it("DENIES (fail-closed) and does NOT push on an indeterminate RPC error", async () => {
    rpcMock.mockResolvedValue({ data: null, error: { message: "db down" } });
    await expect(
      replicateToGitData({
        workspacePath: "/tmp/ws",
        workspaceId: WS_A,
        worktreeId: WT,
        leaseGeneration: 4,
        userId: USER_A,
      }),
    ).rejects.toBeInstanceOf(GitDataAuthorizationError);
    expect(gitTransport).not.toHaveBeenCalled();
  });
});

describe("listGitDataStore: a failed read is never an empty listing (#12870)", () => {
  const REF = `refs/soleur/worktrees/${WT}/heads/main`;
  const LINE = Buffer.from(`${"a".repeat(40)}\t${REF}\n`);
  const failure = (over: object) => Object.assign(new Error("git failed"), { code: 128, stderr: "fatal: the remote end hung up", ...over });

  it("lists what the store answers", async () => {
    gitTransport.mockResolvedValueOnce(LINE);
    expect(await listGitDataStore(WS_A)).toEqual({ kind: "listed", refs: [{ sha: "a".repeat(40), name: REF }] });
    expect(gitTransport.mock.calls[0][0]).toEqual(["ls-remote", expect.stringContaining(WS_A), "refs/soleur/worktrees/*"]);
    expect(reportSpy).not.toHaveBeenCalled();
  });

  it("the store's own 'no such repository' is absent, and is not retried", async () => {
    gitTransport.mockRejectedValueOnce(failure({ stderr: "remote: git-data transport: repo does not exist (provision it first)" }));
    expect(await listGitDataStore(WS_A)).toEqual({ kind: "absent" });
    expect(gitTransport).toHaveBeenCalledTimes(1);
  });

  it("one failure is retried", async () => {
    gitTransport.mockRejectedValueOnce(failure({})).mockResolvedValueOnce(LINE);
    expect(await listGitDataStore(WS_A)).toMatchObject({ kind: "listed" });
  });

  it.each([
    ["two failures", () => gitTransport.mockRejectedValueOnce(failure({})).mockRejectedValueOnce(failure({}))],
    ["output it does not understand", () => gitTransport.mockResolvedValue(Buffer.from("warning: x\n"))],
  ])("%s: unreadable, reported once without the workspace id", async (_label, arrange) => {
    arrange();
    expect(await listGitDataStore(WS_A)).toEqual({ kind: "failed", reason: "store_unreadable" });
    expect(gitTransport).toHaveBeenCalledTimes(2);
    expect(reportSpy).toHaveBeenCalledTimes(1);
    expect(reportSpy.mock.calls[0][0]).toBeNull();
    expect(JSON.stringify(reportSpy.mock.calls[0])).not.toContain(WS_A);
  });

  it("a pin fault has its own reason, is not retried and does not page", async () => {
    vi.stubEnv("GIT_DATA_SSH_HOST_KEY", "not a key");
    expect(await listGitDataStore(WS_A)).toEqual({ kind: "failed", reason: "store_pin_fault" });
    expect(gitTransport).not.toHaveBeenCalled();
    expect(reportSpy.mock.calls.at(-1)?.[1]).not.toHaveProperty("tags");
  });

  it.each([["GIT_DATA_STORE_ENABLED", "false"], ["GIT_TRANSPORT_SSH_PRIVATE_KEY", ""]])("%s=%s: failed without a dial", async (name, value) => {
    vi.stubEnv(name, value);
    expect(await listGitDataStore(WS_A)).toMatchObject({ kind: "failed" });
    expect(gitTransport).not.toHaveBeenCalled();
  });
});
