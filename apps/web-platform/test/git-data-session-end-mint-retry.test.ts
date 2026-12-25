// #14696 — a session-end save must survive a sign-in token that another mint replaced.
//
// The real `replicateToGitData`, `checkGitDataMembership` and `tenant.ts` run here against a fake GoTrue that keeps one
// live token per user (test/helpers/fake-gotrue-one-token.ts). Only the edges are replaced: the Supabase clients, the
// SSH and git transports, and the local git listing. The markers are real files under a temporary WORKTREE_ROOT, and the
// writes are counted, because a save that succeeds clears its marker: the end state alone proves nothing.

import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";

const spies = vi.hoisted(() => ({
  transport: vi.fn(),
  provision: vi.fn(),
  report: vi.fn(),
  warnFallback: vi.fn(),
  page: vi.fn(),
  markerWrite: vi.fn(),
  logWarn: vi.fn(),
}));

vi.mock("@/lib/supabase/service", async (importOriginal) => {
  const { gotrue } = await import("./helpers/fake-gotrue-one-token");
  return {
    ...(await importOriginal<typeof import("@/lib/supabase/service")>()),
    serverUrl: () => "https://test-project.supabase.co",
    getServiceClient: () => gotrue.serviceClient(),
    createServiceClient: () => gotrue.serviceClient(),
  };
});
vi.mock("@supabase/supabase-js", async (importOriginal) => {
  const { gotrue } = await import("./helpers/fake-gotrue-one-token");
  return {
    ...(await importOriginal<typeof import("@supabase/supabase-js")>()),
    createClient: (...args: Parameters<typeof gotrue.createClient>) => gotrue.createClient(...args),
  };
});
vi.mock("@/server/git-auth", () => ({
  gitWithPrivateKeyAuth: (...args: unknown[]) => spies.transport(...args),
  sshWithPrivateKeyAuth: (...args: unknown[]) => spies.provision(...args),
}));
vi.mock("child_process", async (importOriginal) => ({
  ...(await importOriginal<typeof import("child_process")>()),
  execFileSync: () => Buffer.from(""),
}));
vi.mock("@/server/workspace-local-git", () => ({
  runWorkspaceLocalGit: async (args: string[]) =>
    Buffer.from(args.includes("refs/heads") ? `${"a".repeat(40)}  refs/heads/main\n` : ""),
}));
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: spies.report,
  warnSilentFallback: spies.warnFallback,
  mirrorWithDebounce: vi.fn(),
  mirrorWarnWithDebounce: vi.fn(),
}));
vi.mock("@/server/git-data-availability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/git-data-availability")>()),
  reportGitDataUnavailable: spies.page,
}));
vi.mock("@/server/git-data-markers", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/git-data-markers")>();
  return {
    ...actual,
    writeGitDataMarker: (...args: Parameters<typeof actual.writeGitDataMarker>) => {
      spies.markerWrite(...args);
      return actual.writeGitDataMarker(...args);
    },
  };
});
vi.mock("@/server/logger", () => {
  const child = () => ({ info: vi.fn(), warn: spies.logWarn, error: vi.fn(), debug: vi.fn(), child });
  return { createChildLogger: child, default: child() };
});

import { _resetTenantCache, _setVerifyOtpRetryConfigForTest, getFreshTenantClient } from "@/lib/supabase/tenant";
import { getCurrentRepoUrl } from "@/server/current-repo-url";
import { hasGitDataMarker, writeWorkspaceErasureTombstone } from "@/server/git-data-markers";
import {
  __resetSaveShutdownForTest,
  failWaitingSavesForShutdown,
  replicateToGitData,
} from "@/server/git-data-replication";
import { gotrue, intentUserGone, mintRateExceeded, rateLimited, userNotFound } from "./helpers/fake-gotrue-one-token";

const STALE_MS = 151_000;
/** Past both waits of a save (1 s and 4 s, each up to 25% longer). */
const PAST_ALL_WAITS_MS = 10_000;

let seq = 0;
let markerParent = "";

interface Save {
  userId: string;
  workspaceId: string;
}
/** Ids no other test uses: the tenant module's email cache and the replication module's epochs have no reset. */
const newSave = (): Save => {
  const n = String(++seq).padStart(12, "0");
  return { userId: `00000000-0000-4000-a000-${n}`, workspaceId: `00000000-0000-4000-b000-${n}` };
};
const save = ({ userId, workspaceId }: Save) =>
  replicateToGitData({ workspacePath: "/synthetic/workspace", workspaceId, worktreeId: userId, leaseGeneration: 7, userId });

type Settled = { status?: string; error?: { name: string; reason?: string } };
/** Settle into a value, so a rejection is never unhandled while the clock is being advanced. */
const settle = async (p: Promise<{ status: string }>): Promise<Settled> =>
  p.then(
    (o) => ({ status: o.status }),
    (error: Settled["error"]) => ({ error }),
  );
/** Like {@link settle}, and tells whether it has settled yet. */
const track = (p: Promise<{ status: string }>) => {
  const t = { done: false, result: settle(p) };
  void t.result.then(() => {
    t.done = true;
  });
  return t;
};

const hasMarker = (s: Save) => hasGitDataMarker("backup-pending", s.workspaceId, s.userId);
const pushes = () => spies.transport.mock.calls.filter((c) => (c[0] as string[])[0] === "push").length;
const denyReports = () =>
  spies.report.mock.calls.map((c) => c[1] as { op?: string; extra?: object }).filter((o) => o.op === "write-deny");
const warned = (op: string) =>
  spies.logWarn.mock.calls.map((c) => c[0] as Record<string, unknown>).filter((o) => o?.op === op);

/** Advance 1 ms at a time until `reached`. Bounded. */
const stepUntil = async (reached: () => boolean) => {
  for (let i = 0; i < 50 && !reached(); i++) await vi.advanceTimersByTimeAsync(1);
};

beforeEach(() => {
  vi.useFakeTimers();
  markerParent = mkdtempSync(join(tmpdir(), "git-data-mint-retry-"));
  vi.stubEnv("WORKTREE_ROOT", markerParent);
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_ANON_KEY", "synthetic-anon-key");
  vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
  vi.stubEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY", "transport-key");
  vi.stubEnv("GIT_PROVISION_SSH_PRIVATE_KEY", "provision-key");
  vi.stubEnv("GIT_DATA_SSH_HOST_KEY", makeEd25519Pin());
  gotrue.reset();
  _resetTenantCache();
  // Only the save's own wait is measured here; the mint's own retry waits 0 ms.
  _setVerifyOtpRetryConfigForTest({ maxRetries: 3, baseDelayMs: 0 });
  __resetSaveShutdownForTest();
  for (const spy of Object.values(spies)) spy.mockReset();
  spies.transport.mockResolvedValue(Buffer.from(""));
  spies.provision.mockResolvedValue(Buffer.from(""));
});
afterEach(() => {
  __resetSaveShutdownForTest();
  _setVerifyOtpRetryConfigForTest(null);
  vi.restoreAllMocks();
  vi.unstubAllEnvs();
  vi.useRealTimers();
  rmSync(markerParent, { recursive: true, force: true });
});

describe("session-end save — a replaced sign-in token (#14696)", () => {
  it("8. a cold cache and one replaced token: the save completes, with one membership check and no page", async () => {
    const s = newSave();
    gotrue.replaceTokenBefore(1);

    const run = settle(save(s));
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);

    expect(await run).toEqual({ status: "replicated" });
    expect(gotrue.expired).toBe(1);
    expect(gotrue.links).toBe(2);
    expect(gotrue.membershipChecks).toBe(1);
    expect(pushes()).toBe(1);
    expect(spies.markerWrite).not.toHaveBeenCalled();
    expect(spies.page).not.toHaveBeenCalled();
    expect(denyReports()).toEqual([]);
  });

  it("9. a stale cache and a concurrent repo lookup share one link; both succeed", async () => {
    const s = newSave();
    await getFreshTenantClient(s.userId);
    vi.advanceTimersByTime(STALE_MS);
    gotrue.links = 0;

    const url = getCurrentRepoUrl(s.userId, s.workspaceId);
    const run = settle(save(s));
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);

    expect(gotrue.links).toBe(1);
    expect(await url).toBe(gotrue.repoUrl);
    expect(await run).toEqual({ status: "replicated" });
    expect(pushes()).toBe(1);
  });

  it("10. a mint that fails twice: the save waits, checks again and completes, and never writes a marker", async () => {
    const s = newSave();
    vi.spyOn(Math, "random").mockReturnValue(0);
    gotrue.replaceTokenBefore(1, 2);
    // The wait is measured from the moment it is announced, not from the end of the step that reached it.
    let waitStartedAt = Number.NaN;
    spies.logWarn.mockImplementation((o: { op?: string }) => {
      if (o.op === "git-data-mint-retry") waitStartedAt = Date.now();
    });

    const run = settle(save(s));
    await stepUntil(() => gotrue.expired === 2);
    expect(gotrue.links).toBe(2);
    await vi.advanceTimersByTimeAsync(waitStartedAt + 749 - Date.now());
    expect(gotrue.links).toBe(2);
    await vi.advanceTimersByTimeAsync(1);
    expect(gotrue.links).toBe(3);
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);

    expect(await run).toEqual({ status: "replicated" });
    expect(pushes()).toBe(1);
    expect(spies.markerWrite).not.toHaveBeenCalled();
    expect(spies.page).not.toHaveBeenCalled();
    expect(denyReports()).toEqual([]);
    expect(warned("git-data-mint-retry")).toEqual([
      expect.objectContaining({ check: 1, cause: "jwt_mint", mintFailure: "otp_expired", userIdHash: expect.any(String) }),
    ]);
    expect(JSON.stringify(spies.logWarn.mock.calls)).not.toContain(s.userId);
  });

  it("11. a mint that always fails: 3 checks, then the marker, one page and one report", async () => {
    const s = newSave();
    gotrue.replaceBeforeEveryVerify = true;

    const run = settle(save(s));
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);

    expect(gotrue.links).toBe(6); // 3 checks, 2 links each
    expect((await run).error).toMatchObject({ name: "GitDataAuthorizationError", reason: "indeterminate" });
    expect(hasMarker(s)).toBe(true);
    expect(spies.page).toHaveBeenCalledTimes(1);
    expect(denyReports()).toHaveLength(1);
    expect(denyReports()[0]!.extra).toMatchObject({ cause: "jwt_mint", mintFailure: "otp_expired", check: 3 });
    expect(pushes()).toBe(0);
  });

  it.each([
    ["rotation", () => gotrue.failEveryVerify(mintRateExceeded()), 1],
    ["denied_jti", () => void (gotrue.denyIssued = true), 1],
    ["over_request_rate_limit", () => gotrue.failEveryVerify(rateLimited()), 1],
  ])("12. control: %s gets one check and no wait", async (_name, script, links) => {
    const s = newSave();
    script();

    const run = track(save(s));
    await vi.advanceTimersByTimeAsync(100);

    expect(run.done).toBe(true);
    expect((await run.result).error).toMatchObject({ reason: "indeterminate" });
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);
    expect(gotrue.links).toBe(links);
    expect(hasMarker(s)).toBe(true);
    expect(spies.page).toHaveBeenCalledTimes(1);
    expect(denyReports()).toHaveLength(1);
  });

  it("12. control: a failed mint and then a failed membership lookup: no further wait, one page, one report", async () => {
    const s = newSave();
    gotrue.replaceTokenBefore(1, 2);
    gotrue.membership = [{ data: null, error: { message: "synthetic rpc outage" } }];

    const run = track(save(s));
    await vi.advanceTimersByTimeAsync(1_300);

    expect(run.done).toBe(true);
    expect((await run.result).error).toMatchObject({ reason: "indeterminate" });
    expect(spies.page).toHaveBeenCalledTimes(1);
    expect(denyReports()).toHaveLength(1);
  });

  it.each([
    ["the intent row is refused (23503)", async (s: Save) => {
      await getFreshTenantClient(s.userId);
      vi.advanceTimersByTime(STALE_MS);
      gotrue.failIntent(2, intentUserGone());
    }],
    ["the email lookup answers user_not_found", async () => {
      gotrue.getUserError = userNotFound();
    }],
  ])("15. a user who is gone (%s): refused as a non-member, no retry, marker or page", async (_name, script) => {
    const s = newSave();
    await script(s);

    const run = track(save(s));
    await vi.advanceTimersByTimeAsync(100);

    expect(run.done).toBe(true);
    expect((await run.result).error).toMatchObject({ name: "GitDataAuthorizationError", reason: "not-member" });
    expect(spies.markerWrite).not.toHaveBeenCalled();
    expect(spies.page).not.toHaveBeenCalled();
    expect(denyReports()).toEqual([]);
    expect(spies.provision).not.toHaveBeenCalled();
    // Not silent either: one log line, with no raw id.
    expect(warned("git-data-user-gone")).toHaveLength(1);
    expect(JSON.stringify(spies.logWarn.mock.calls)).not.toContain(s.userId);
  });
});

describe("session-end save — shutdown while saves wait (#14696)", () => {
  it("13. marks and pages only the save whose mint had already failed, once", async () => {
    const waiting = newSave();
    const firstMint = newSave();
    gotrue.replaceTokenBefore(1, 2);
    const waitingRun = track(save(waiting));
    await stepUntil(() => gotrue.expired === 2);
    const releaseFirstMint = gotrue.holdVerify(3);
    const firstMintRun = track(save(firstMint));
    await stepUntil(() => gotrue.verifies === 3);

    expect(failWaitingSavesForShutdown()).toBe(1);
    expect(hasMarker(waiting)).toBe(true);
    expect(hasMarker(firstMint)).toBe(false);
    expect(spies.page).toHaveBeenCalledTimes(1);
    expect(spies.page).toHaveBeenCalledWith({ reason: "other", phase: "session_end", userId: waiting.userId });
    expect(failWaitingSavesForShutdown()).toBe(0);

    // The marked save's next mint fails too: straight to the final failure, and no second page.
    gotrue.replaceTokenBefore(4, 5);
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);
    expect((await waitingRun.result).error).toMatchObject({ reason: "indeterminate" });
    expect(gotrue.verifies).toBe(5);
    expect(spies.page).toHaveBeenCalledTimes(1);

    releaseFirstMint();
    await vi.advanceTimersByTimeAsync(10);
    expect(await firstMintRun.result).toEqual({ status: "replicated" });
    expect(hasMarker(firstMint)).toBe(false);
  });

  it("13. a marked save that still completes clears its marker", async () => {
    const s = newSave();
    gotrue.replaceTokenBefore(1, 2);
    const run = settle(save(s));
    await stepUntil(() => gotrue.expired === 2);
    expect(failWaitingSavesForShutdown()).toBe(1);
    expect(hasMarker(s)).toBe(true);

    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);
    expect(await run).toEqual({ status: "replicated" });
    expect(hasMarker(s)).toBe(false);
  });

  it("14. control: a mint that fails after shutdown began: one check, the marker and one page, no wait", async () => {
    const s = newSave();
    failWaitingSavesForShutdown();
    gotrue.replaceBeforeEveryVerify = true;

    const run = track(save(s));
    await vi.advanceTimersByTimeAsync(100);

    expect(run.done).toBe(true);
    expect((await run.result).error).toMatchObject({ reason: "indeterminate" });
    expect(hasMarker(s)).toBe(true);
    expect(spies.page).toHaveBeenCalledTimes(1);
    expect(warned("git-data-mint-retry")).toEqual([]);
  });
});

describe("session-end save — workspace erased meanwhile (#14696)", () => {
  it("16a. a tombstone that appears while the save is queued stops it before the store repository is created", async () => {
    const s = newSave();
    let releaseFirst!: () => void;
    spies.provision.mockImplementationOnce(
      () =>
        new Promise((resolve) => {
          releaseFirst = () => resolve(Buffer.from(""));
        }),
    );
    const first = settle(save(s));
    await vi.advanceTimersByTimeAsync(10);
    const queued = settle(save(s));
    await vi.advanceTimersByTimeAsync(10);
    expect(spies.provision).toHaveBeenCalledTimes(1);

    writeWorkspaceErasureTombstone(s.workspaceId);
    releaseFirst();
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);

    expect(await first).toEqual({ status: "replicated" });
    expect(spies.provision).toHaveBeenCalledTimes(1);
    expect((await queued).error).toMatchObject({ name: "GitDataAuthorizationError", reason: "not-member" });
    expect(spies.markerWrite).not.toHaveBeenCalled();
    expect(spies.page).not.toHaveBeenCalled();
    const stops = warned("git-data-save-erased-workspace");
    expect(stops).toEqual([expect.objectContaining({ workspaceIdHash: expect.any(String), at: "provision" })]);
    expect(JSON.stringify(stops)).not.toContain(s.workspaceId);
  });

  it("16b. a tombstone that appears during the wait: the save fails without writing a marker", async () => {
    const s = newSave();
    gotrue.replaceBeforeEveryVerify = true;

    const run = settle(save(s));
    await stepUntil(() => gotrue.expired >= 1);
    writeWorkspaceErasureTombstone(s.workspaceId);
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);

    expect((await run).error).toMatchObject({ name: "GitDataAuthorizationError" });
    expect(spies.markerWrite).not.toHaveBeenCalled();
    expect(spies.page).not.toHaveBeenCalled();
    expect(warned("git-data-save-erased-workspace")).toEqual([expect.objectContaining({ at: "marker" })]);
  });

  it("16c. control: a tombstone from before the save started does not stop it", async () => {
    const s = newSave();
    writeWorkspaceErasureTombstone(s.workspaceId);

    const run = settle(save(s));
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);

    expect(await run).toEqual({ status: "replicated" });
    expect(pushes()).toBe(1);
  });
});
