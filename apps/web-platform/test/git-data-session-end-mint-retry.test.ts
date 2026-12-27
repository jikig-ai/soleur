// #14696 — a session-end save must survive a sign-in token that another mint replaced.
//
// The real `replicateToGitData`, `checkGitDataMembership` and `tenant.ts` run here against a fake GoTrue that keeps one
// live token per user (test/helpers/fake-gotrue-one-token.ts). Only the edges are replaced: the Supabase clients, the
// SSH and git transports, and the local git listing. The markers are real files under a temporary WORKTREE_ROOT, and the
// writes are counted, because a save that succeeds clears its marker: the end state alone proves nothing.

import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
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
import {
  GIT_DATA_ERASURE_TOMBSTONE_DIRNAME,
  gitDataMarkerRoot,
  hasGitDataMarker,
  writeWorkspaceErasureTombstone,
} from "@/server/git-data-markers";
import {
  __gitDataInFlightForTest,
  __resetSaveShutdownForTest,
  failWaitingSavesForShutdown,
  replicateToGitData,
} from "@/server/git-data-replication";
import { fakeAbortTimeout, gotrue, intentUserGone, mintRateExceeded, rateLimited, userNotFound } from "./helpers/fake-gotrue-one-token";

const STALE_MS = 151_000;
/** Past both waits of a save (1 s and 4 s, each up to 25% longer). */
const PAST_ALL_WAITS_MS = 10_000;

let seq = 0;
let markerParent = "";

interface Save {
  userId: string;
  workspaceId: string;
}
/** Ids no other test uses: the replication module's epochs have no reset. */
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

/** The first push hangs until the returned function runs; everything else answers at once. */
const holdFirstPush = (): (() => void) => {
  let release!: () => void;
  const held = new Promise<void>((resolve) => {
    release = resolve;
  });
  spies.transport.mockImplementation(async (args: string[]) => {
    if (args[0] === "push" && pushes() === 1) await held;
    return Buffer.from("");
  });
  return release;
};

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

  it("10. the second wait is 4 s", async () => {
    const s = newSave();
    vi.spyOn(Math, "random").mockReturnValue(0);
    gotrue.replaceTokenBefore(1, 2, 3, 4);
    let waitStartedAt = Number.NaN;
    spies.logWarn.mockImplementation((o: { op?: string }) => {
      if (o.op === "git-data-mint-retry") waitStartedAt = Date.now();
    });

    const run = settle(save(s));
    await vi.advanceTimersByTimeAsync(800);
    expect(gotrue.links).toBe(4);
    await vi.advanceTimersByTimeAsync(waitStartedAt + 2_999 - Date.now());
    expect(gotrue.links).toBe(4);
    await vi.advanceTimersByTimeAsync(1);
    expect(gotrue.links).toBe(5);
    await vi.advanceTimersByTimeAsync(10);
    expect(await run).toEqual({ status: "replicated" });
  });

  it("10. a mint that never answers costs one check, not the save", async () => {
    const s = newSave();
    gotrue.holdVerify(1);

    const run = settle(save(s));
    await vi.advanceTimersByTimeAsync(20_000 + PAST_ALL_WAITS_MS);

    expect(await run).toEqual({ status: "replicated" });
    expect(gotrue.links).toBe(2);
    expect(spies.markerWrite).not.toHaveBeenCalled();
    expect(spies.page).not.toHaveBeenCalled();
  });

  it("11. a membership lookup that never answers: refused after 10 s, with one check, the marker and one page", async () => {
    const s = newSave();
    vi.spyOn(AbortSignal, "timeout").mockImplementation(fakeAbortTimeout);
    gotrue.hung.add("is_workspace_member");

    const run = track(save(s));
    await vi.advanceTimersByTimeAsync(9_990);
    expect(run.done).toBe(false);
    await vi.advanceTimersByTimeAsync(20);

    expect(run.done).toBe(true);
    expect((await run.result).error).toMatchObject({ reason: "indeterminate" });
    expect(gotrue.membershipChecks).toBe(1);
    expect(hasMarker(s)).toBe(true);
    expect(spies.page).toHaveBeenCalledTimes(1);
    expect(denyReports()).toHaveLength(1);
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
    ["over_request_rate_limit on generateLink", () => void (gotrue.linkError = rateLimited()), 1],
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

describe("session-end save — the process goes down before the save is pushed (#14696)", () => {
  it.each([
    ["during its first mint", async () => {
      gotrue.holdVerify(1);
      return () => gotrue.verifies === 1;
    }],
    ["during the mint's own retry wait", async () => {
      _setVerifyOtpRetryConfigForTest({ maxRetries: 3, baseDelayMs: 500 });
      gotrue.replaceTokenBefore(1);
      return () => gotrue.expired === 1;
    }],
    ["during the save's wait", async () => {
      gotrue.replaceTokenBefore(1, 2);
      return () => warned("git-data-mint-retry").length === 1;
    }],
  ])("13. %s: marked and paged once", async (_name, script) => {
    const s = newSave();
    const reached = await script();
    void settle(save(s));
    await stepUntil(reached);
    expect(reached()).toBe(true);

    expect(failWaitingSavesForShutdown()).toBe(1);
    expect(hasMarker(s)).toBe(true);
    expect(spies.page).toHaveBeenCalledTimes(1);
    expect(spies.page).toHaveBeenCalledWith({ reason: "other", phase: "session_end", userId: s.userId });
    expect(failWaitingSavesForShutdown()).toBe(0);
    expect(spies.page).toHaveBeenCalledTimes(1);
  });

  it("13. a marked save whose next mint fails too: straight to the final failure, and no second page", async () => {
    const s = newSave();
    gotrue.replaceBeforeEveryVerify = true;
    const run = track(save(s));
    await stepUntil(() => warned("git-data-mint-retry").length === 1);
    failWaitingSavesForShutdown();

    await vi.advanceTimersByTimeAsync(1_300);
    expect(run.done).toBe(true);
    expect((await run.result).error).toMatchObject({ reason: "indeterminate" });
    expect(gotrue.links).toBe(4); // 2 checks, not 3
    expect(spies.page).toHaveBeenCalledTimes(1);
  });

  it("13. a save that is already pushing is left alone, also after a recovered mint", async () => {
    const s = newSave();
    gotrue.replaceTokenBefore(1, 2);
    const releasePush = holdFirstPush();
    const run = settle(save(s));
    await vi.advanceTimersByTimeAsync(1_300);
    expect(pushes()).toBe(1);

    expect(failWaitingSavesForShutdown()).toBe(0);
    expect(spies.markerWrite).not.toHaveBeenCalled();
    expect(spies.page).not.toHaveBeenCalled();

    releasePush();
    await vi.advanceTimersByTimeAsync(10);
    expect(await run).toEqual({ status: "replicated" });
  });

  it("13. a save queued behind a sibling's push: marked and paged once, and its own push clears the marker", async () => {
    const s = newSave();
    const releasePush = holdFirstPush();
    const first = track(save(s));
    await vi.advanceTimersByTimeAsync(10);
    let markedWhenSecondDialled: boolean | undefined;
    spies.provision.mockImplementationOnce(async () => {
      markedWhenSecondDialled = hasMarker(s);
      return Buffer.from("");
    });
    const queued = settle(save(s));
    await vi.advanceTimersByTimeAsync(10);
    expect(spies.provision).toHaveBeenCalledTimes(1);

    expect(failWaitingSavesForShutdown()).toBe(1);
    expect(hasMarker(s)).toBe(true);
    expect(spies.page).toHaveBeenCalledTimes(1);

    releasePush();
    await vi.advanceTimersByTimeAsync(10);
    expect(await first.result).toEqual({ status: "replicated" });
    expect(markedWhenSecondDialled).toBe(true); // the sibling's success does not cover the queued save
    expect(await queued).toEqual({ status: "replicated" });
    expect(hasMarker(s)).toBe(false);
    expect(spies.page).toHaveBeenCalledTimes(1);
  });

  it("13. a save waiting for a replication slot: marked and paged once", async () => {
    let releaseBusy!: () => void;
    const busy = new Promise<void>((resolve) => {
      releaseBusy = resolve;
    });
    spies.provision.mockImplementation(async () => {
      await busy;
      return Buffer.from("");
    });
    const holders = [newSave(), newSave()];
    const running = holders.map((h) => settle(save(h)));
    const s = newSave();
    try {
      await vi.advanceTimersByTimeAsync(10);
      expect(__gitDataInFlightForTest()).toBe(2);
      running.push(settle(save(s)));
      await vi.advanceTimersByTimeAsync(10);
      expect(spies.provision).toHaveBeenCalledTimes(2);

      // The two that hold a slot have not pushed either.
      expect(failWaitingSavesForShutdown()).toBe(3);
      expect([...holders, s].map(hasMarker)).toEqual([true, true, true]);
      expect(spies.page.mock.calls.filter(([p]) => p.userId === s.userId)).toHaveLength(1);
    } finally {
      // Also after a failed assertion: a slot that stays taken fails the tests that follow.
      releaseBusy();
      await vi.advanceTimersByTimeAsync(10);
    }

    expect(await Promise.all(running)).toEqual(Array(3).fill({ status: "replicated" }));
    // The two were marked while they provisioned, so their epoch must be read after that.
    expect([...holders, s].map(hasMarker)).toEqual([false, false, false]);
  });

  it("13. a failed push whose membership re-check has not answered: marked and paged once", async () => {
    const s = newSave();
    vi.spyOn(AbortSignal, "timeout").mockImplementation(fakeAbortTimeout);
    spies.transport.mockImplementation(async (args: string[]) => {
      if (args[0] !== "push") return Buffer.from("");
      gotrue.hung.add("is_workspace_member");
      throw new Error("synthetic push failure");
    });
    const run = track(save(s));
    await vi.advanceTimersByTimeAsync(10);
    expect(gotrue.membershipChecks).toBe(2);
    expect(hasMarker(s)).toBe(false);

    expect(failWaitingSavesForShutdown()).toBe(1);
    expect(hasMarker(s)).toBe(true);
    expect(spies.page).toHaveBeenCalledTimes(1);

    await vi.advanceTimersByTimeAsync(10_000);
    expect(run.done).toBe(true);
    expect(hasMarker(s)).toBe(true);
    expect(spies.page).toHaveBeenCalledTimes(1);
  });

  it("13. a re-check that answers non-member is final: a later shutdown marks nothing", async () => {
    const s = newSave();
    gotrue.membership = [{ data: true, error: null }, { data: false, error: null }];
    spies.transport.mockImplementation(async (args: string[]) => {
      if (args[0] === "push") throw new Error("synthetic push failure");
      return Buffer.from("");
    });
    const run = settle(save(s));
    await vi.advanceTimersByTimeAsync(10);
    expect((await run).error).toBeDefined();
    expect(gotrue.membershipChecks).toBe(2);
    expect(failWaitingSavesForShutdown()).toBe(0);
    expect(spies.markerWrite).not.toHaveBeenCalled();
  });

  it("13. a save refused to a non-member is forgotten: a later shutdown marks nothing", async () => {
    gotrue.membership = [{ data: false, error: null }];
    const run = settle(save(newSave()));
    await vi.advanceTimersByTimeAsync(10);
    expect((await run).error).toMatchObject({ reason: "not-member" });

    expect(failWaitingSavesForShutdown()).toBe(0);
    expect(spies.markerWrite).not.toHaveBeenCalled();
    expect(spies.page).not.toHaveBeenCalled();
  });

  it("13. a save that is listing the store is left alone", async () => {
    const s = newSave();
    let releaseList!: () => void;
    const held = new Promise<void>((resolve) => {
      releaseList = resolve;
    });
    spies.transport.mockImplementation(async (args: string[]) => {
      if (args[0] === "ls-remote") await held;
      return Buffer.from("");
    });
    const run = settle(save(s));
    await vi.advanceTimersByTimeAsync(10);
    expect(spies.transport.mock.calls.map(([args]) => args[0])).toEqual(["ls-remote"]);

    expect(failWaitingSavesForShutdown()).toBe(0);
    releaseList();
    await vi.advanceTimersByTimeAsync(10);
    expect(await run).toEqual({ status: "replicated" });
    expect(spies.markerWrite).not.toHaveBeenCalled();
    expect(spies.page).not.toHaveBeenCalled();
  });

  it("13. a settled save is forgotten", async () => {
    const s = newSave();
    gotrue.replaceTokenBefore(1, 2);
    const run = settle(save(s));
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);
    await run;
    expect(failWaitingSavesForShutdown()).toBe(0);
    expect(spies.page).not.toHaveBeenCalled();
  });

  it("13. an erased workspace is not marked, paged or counted", async () => {
    const s = newSave();
    gotrue.holdVerify(1);
    void settle(save(s));
    await stepUntil(() => gotrue.verifies === 1);
    writeWorkspaceErasureTombstone(s.workspaceId);

    expect(failWaitingSavesForShutdown()).toBe(0);
    expect(spies.markerWrite).not.toHaveBeenCalled();
    expect(spies.page).not.toHaveBeenCalled();
  });

  it("13. the marker survives a sibling save that finishes its push afterwards", async () => {
    const s = newSave();
    const releasePush = holdFirstPush();
    const pushing = settle(save(s));
    await vi.advanceTimersByTimeAsync(10);
    vi.advanceTimersByTime(STALE_MS);
    gotrue.replaceTokenBefore(2, 3);
    const waiting = settle(save(s));
    await stepUntil(() => warned("git-data-mint-retry").length === 1);
    expect(failWaitingSavesForShutdown()).toBe(1);

    releasePush();
    await vi.advanceTimersByTimeAsync(10);
    expect(await pushing).toEqual({ status: "replicated" });
    expect(hasMarker(s)).toBe(true);

    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);
    expect(await waiting).toEqual({ status: "replicated" });
    expect(hasMarker(s)).toBe(false);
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

  it("16b. a tombstone that appears during the wait: a good mint does not bring the store repository back", async () => {
    const s = newSave();
    gotrue.replaceTokenBefore(1, 2);

    const run = settle(save(s));
    await stepUntil(() => gotrue.expired === 2);
    writeWorkspaceErasureTombstone(s.workspaceId);
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);

    expect((await run).error).toMatchObject({ name: "GitDataAuthorizationError", reason: "not-member" });
    expect(spies.provision).not.toHaveBeenCalled();
    expect(pushes()).toBe(0);
  });

  // An unreadable tombstone directory (here: a file in its place) must never cost a live user a save (CLO ruling L2).
  const breakTombstoneReads = () => {
    const path = join(gitDataMarkerRoot(), GIT_DATA_ERASURE_TOMBSTONE_DIRNAME);
    mkdirSync(gitDataMarkerRoot(), { recursive: true });
    writeFileSync(path, "");
    return () => rmSync(path);
  };

  it("16d. a tombstone read that fails at the start counts as an old tombstone: the save goes on, and it is reported", async () => {
    const s = newSave();
    const repair = breakTombstoneReads();
    gotrue.replaceTokenBefore(1, 2);

    const run = settle(save(s));
    await stepUntil(() => gotrue.expired === 2);
    repair();
    writeWorkspaceErasureTombstone(s.workspaceId);
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);

    expect(await run).toEqual({ status: "replicated" });
    expect(spies.report.mock.calls.map((c) => (c[1] as { op: string }).op)).toEqual(["workspace-erasure-tombstone-read"]);
  });

  it("16d. a tombstone read that fails later does not stop the save", async () => {
    const s = newSave();
    gotrue.replaceTokenBefore(1, 2);

    const run = settle(save(s));
    await stepUntil(() => gotrue.expired === 2);
    breakTombstoneReads();
    await vi.advanceTimersByTimeAsync(PAST_ALL_WAITS_MS);

    expect(await run).toEqual({ status: "replicated" });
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

// The first sync after a repo setup saves in the Next.js bundle's copy of this module; chats and SIGTERM run in the
// custom server's copy.
describe("session-end save — two copies of the module in one process (#14696)", () => {
  const secondCopy = async () => {
    vi.resetModules();
    const copy = await import("@/server/git-data-replication");
    expect(copy.replicateToGitData).not.toBe(replicateToGitData);
    return copy;
  };

  it("22. a shutdown in one copy marks the other copy's save and stops its next wait", async () => {
    const other = await secondCopy();
    const s = newSave();
    gotrue.replaceBeforeEveryVerify = true;
    const run = track(save(s));
    await stepUntil(() => warned("git-data-mint-retry").length === 1);

    expect(other.failWaitingSavesForShutdown()).toBe(1);
    expect(hasMarker(s)).toBe(true);
    await vi.advanceTimersByTimeAsync(1_300);
    expect(run.done).toBe(true);
    expect(gotrue.links).toBe(4);
    expect(spies.page).toHaveBeenCalledTimes(1);
  });

  it("22. a marker written by one copy survives a push that finishes in the other", async () => {
    const other = await secondCopy();
    const s = newSave();
    await getFreshTenantClient(s.userId);
    const releasePush = holdFirstPush();
    const pushing = settle(
      other.replicateToGitData({
        workspacePath: "/synthetic/workspace",
        workspaceId: s.workspaceId,
        worktreeId: s.userId,
        leaseGeneration: 7,
        userId: s.userId,
      }),
    );
    await vi.advanceTimersByTimeAsync(10);
    expect(pushes()).toBe(1);
    vi.advanceTimersByTime(STALE_MS);
    gotrue.replaceTokenBefore(2, 3);
    void settle(save(s));
    await stepUntil(() => warned("git-data-mint-retry").length === 1);
    expect(failWaitingSavesForShutdown()).toBe(1);

    releasePush();
    await vi.advanceTimersByTimeAsync(10);
    expect(await pushing).toEqual({ status: "replicated" });
    expect(hasMarker(s)).toBe(true);
  });

  it("22. a save in one copy waits for the other copy's push of the same worktree", async () => {
    const other = await secondCopy();
    const s = newSave();
    const releasePush = holdFirstPush();
    const first = settle(
      other.replicateToGitData({
        workspacePath: "/synthetic/workspace",
        workspaceId: s.workspaceId,
        worktreeId: s.userId,
        leaseGeneration: 7,
        userId: s.userId,
      }),
    );
    await vi.advanceTimersByTimeAsync(10);
    const second = settle(save(s));
    await vi.advanceTimersByTimeAsync(10);
    expect(spies.provision).toHaveBeenCalledTimes(1);

    releasePush();
    await vi.advanceTimersByTimeAsync(10);
    expect([await first, await second]).toEqual([{ status: "replicated" }, { status: "replicated" }]);
    expect(spies.provision).toHaveBeenCalledTimes(2);
  });
});
