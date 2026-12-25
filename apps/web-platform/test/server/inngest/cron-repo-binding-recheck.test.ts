import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const {
  checkAppAuthSpy,
  createServiceClientSpy,
  checkBindingAuthoritySpy,
  reportSilentFallbackSpy,
  postSentryHeartbeatSpy,
  pinoWarnSpy,
  pinoFactorySpy,
} = vi.hoisted(() => ({
  checkAppAuthSpy: vi.fn(async () => true),
  createServiceClientSpy: vi.fn(),
  checkBindingAuthoritySpy: vi.fn(),
  reportSilentFallbackSpy: vi.fn(),
  postSentryHeartbeatSpy: vi.fn(async (..._args: unknown[]) => {}),
  pinoWarnSpy: vi.fn(),
  pinoFactorySpy: vi.fn(),
}));

vi.mock("pino", async (importOriginal) => {
  const actual = await importOriginal<{ default: typeof import("pino") }>();
  const makeInstance = (opts?: { base?: { fn?: string } }) => {
    const isCronSummary = opts?.base?.fn === "cron-repo-binding-recheck";
    const inst: Record<string, unknown> = {
      warn: isCronSummary ? (...args: unknown[]) => pinoWarnSpy(...args) : vi.fn(),
      info: vi.fn(),
      error: vi.fn(),
      debug: vi.fn(),
      fatal: vi.fn(),
      trace: vi.fn(),
    };
    inst.child = () => inst;
    return inst;
  };
  const mockPino = Object.assign(
    (opts?: { base?: { fn?: string } }) => {
      pinoFactorySpy(opts);
      return makeInstance(opts);
    },
    { levels: actual.default.levels, stdSerializers: actual.default.stdSerializers },
  );
  return { ...actual, default: mockPino };
});

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => createServiceClientSpy(),
}));

vi.mock("@/server/github-app", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/github-app")>();
  return {
    ...actual,
    checkAppAuth: (...args: unknown[]) => checkAppAuthSpy(...(args as [])),
  };
});

vi.mock("@/server/reachable-installations", async (importOriginal) => {
  const actual =
    await importOriginal<typeof import("@/server/reachable-installations")>();
  return {
    ...actual,
    checkBindingAuthority: (...args: unknown[]) =>
      checkBindingAuthoritySpy(...args),
  };
});

vi.mock("@/server/observability", () => ({
  reportSilentFallback: (...args: unknown[]) =>
    reportSilentFallbackSpy(...args),
  warnSilentFallback: vi.fn(),
}));

vi.mock("@/server/inngest/functions/_cron-shared", async (importOriginal) => {
  const actual =
    await importOriginal<typeof import("@/server/inngest/functions/_cron-shared")>();
  return {
    ...actual,
    postSentryHeartbeat: (...args: unknown[]) => postSentryHeartbeatSpy(...args),
  };
});

import pino from "pino";
import { Writable } from "node:stream";
import { parseGithubOwnerRepoStrict } from "@/server/github-repo-parse";
import {
  bindingOwners,
  runRepoBindingRecheck,
  type RecheckServiceClient,
} from "@/server/repo-binding-recheck";

const ORIGINAL_ENV = {
  INNGEST_SIGNING_KEY: process.env.INNGEST_SIGNING_KEY,
  INNGEST_EVENT_KEY: process.env.INNGEST_EVENT_KEY,
  INNGEST_DEV: process.env.INNGEST_DEV,
};

function restoreEnv(key: keyof typeof ORIGINAL_ENV) {
  if (ORIGINAL_ENV[key] === undefined) delete process.env[key];
  else process.env[key] = ORIGINAL_ENV[key];
}

const WS_A = "00000000-0000-4000-8000-00000000000a";
const WS_B = "00000000-0000-4000-8000-00000000000b";
const WS_C = "00000000-0000-4000-8000-00000000000c";

type QueryResult = { data: unknown[] | null; error: unknown };

function fakeService(opts: {
  workspaces?: QueryResult | ((from: number, to: number) => QueryResult);
  members?: QueryResult | ((from: number, to: number) => QueryResult);
}): RecheckServiceClient {
  return {
    auth: {
      admin: {
        getUserById: async () => ({ data: { user: null }, error: null }),
      },
    },
    from(table: string) {
      let rangeFrom = 0;
      let rangeTo = 999;
      const chain: Record<string, unknown> = {};
      for (const m of ["select", "not", "order", "in", "eq", "is"]) {
        chain[m] = () => chain;
      }
      chain.range = (from: number, to: number) => {
        rangeFrom = from;
        rangeTo = to;
        return chain;
      };
      chain.then = (
        onFulfilled: (r: QueryResult) => unknown,
        onRejected?: (e: unknown) => unknown,
      ) => {
        const src =
          table === "workspaces"
            ? opts.workspaces ?? { data: [], error: null }
            : opts.members ?? { data: [], error: null };
        const result = typeof src === "function" ? src(rangeFrom, rangeTo) : src;
        return Promise.resolve(result).then(onFulfilled, onRejected);
      };
      return chain;
    },
  };
}

function makeStep() {
  const results = new Map<string, unknown>();
  return {
    results,
    async run<T>(name: string, cb: () => Promise<T>): Promise<T> {
      const val = await cb();
      results.set(name, val);
      return val;
    },
  };
}

async function importHandler() {
  const mod = await import(
    "@/server/inngest/functions/cron-repo-binding-recheck"
  );
  return mod.cronRepoBindingRecheckHandler;
}

describe("cron-repo-binding-recheck (#14378 Part 1)", () => {
  const ctxLogger = { warn: vi.fn(), info: vi.fn(), error: vi.fn() };

  beforeEach(() => {
    process.env.INNGEST_SIGNING_KEY = "signkey-test-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    process.env.INNGEST_EVENT_KEY = "evtkey-test-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
    process.env.INNGEST_DEV = "1";
    vi.clearAllMocks();
    checkAppAuthSpy.mockResolvedValue(true);
    postSentryHeartbeatSpy.mockResolvedValue(undefined);
  });

  afterEach(() => {
    restoreEnv("INNGEST_SIGNING_KEY");
    restoreEnv("INNGEST_EVENT_KEY");
    restoreEnv("INNGEST_DEV");
  });

  it("emits counts-only step return, module pino WARN with trigger+event_id (ctx.logger unused), fingerprinted Sentry summaries, and ok:true heartbeat", async () => {
    createServiceClientSpy.mockReturnValue(
      fakeService({
        workspaces: {
          data: [
            { id: WS_A, repo_url: "https://github.com/secret-org-a/private-repo-a", github_installation_id: 101 },
            { id: WS_B, repo_url: "https://github.com/secret-org-b/private-repo-b", github_installation_id: 102 },
            { id: WS_C, repo_url: "https://github.com/secret-org-c/private-repo-c", github_installation_id: 103 },
          ],
          error: null,
        },
        members: {
          data: [
            { workspace_id: WS_A, user_id: WS_A, role: "owner" },
            { workspace_id: WS_B, user_id: WS_B, role: "owner" },
            { workspace_id: WS_C, user_id: WS_C, role: "owner" },
          ],
          error: null,
        },
      }),
    );

    checkBindingAuthoritySpy.mockImplementation(
      async (_kind: string, args: { userId: string; quiet?: boolean }) => {
        expect(args.quiet).toBe(true);
        if (args.userId === WS_A) return { outcome: "owned", installId: 101 };
        if (args.userId === WS_B) return { outcome: "no-write" };
        return { outcome: "indeterminate", stage: "lookup" };
      },
    );

    const handler = await importHandler();
    const step = makeStep();
    const res = await handler({
      event: {
        name: "cron/repo-binding-recheck.manual-trigger",
        id: "evt-123",
      } as never,
      step: step as never,
      logger: ctxLogger as never,
      runId: "run-999",
    });

    // Step 1 return and handler return are strictly counts-only (no IDs/URLs/logins).
    expect(step.results.get("recheck-repo-bindings")).toEqual({
      status: "ok",
      total: 3,
      pass: 1,
      fail: 1,
      indeterminate: 1,
    });
    expect(res).toEqual({
      ok: true,
      status: "ok",
      total: 3,
      pass: 1,
      fail: 1,
      indeterminate: 1,
    });
    expect(JSON.stringify(res)).not.toMatch(/secret-org|private-repo|00000000/);

    // Module-scope pino WARN emitted once; ctx.logger never touched for summary.
    expect(pinoWarnSpy).toHaveBeenCalledTimes(1);
    expect(pinoWarnSpy).toHaveBeenCalledWith(
      {
        fn: "cron-repo-binding-recheck",
        status: "ok",
        total: 3,
        pass: 1,
        fail: 1,
        indeterminate: 1,
        trigger: "cron/repo-binding-recheck.manual-trigger",
        event_id: "evt-123",
      },
      "repo_binding_recheck_summary status=ok total=3 pass=1 fail=1 indeterminate=1 trigger=cron/repo-binding-recheck.manual-trigger event_id=evt-123",
    );
    expect(JSON.stringify(pinoWarnSpy.mock.calls)).not.toMatch(/secret-org|private-repo|00000000/);
    expect(ctxLogger.warn).not.toHaveBeenCalled();
    expect(ctxLogger.info).not.toHaveBeenCalled();

    // Fingerprinted counts-only Sentry events on fail > 0 and indeterminate > 0.
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(2);
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "repo-binding-recheck",
        op: "bindings-failed",
        fingerprint: ["repo-binding-recheck", "bindings-failed"],
        extra: { total: 3, pass: 1, fail: 1, indeterminate: 1 },
        message: "Periodic repo-binding re-verification found failing bindings",
      }),
    );
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "repo-binding-recheck",
        op: "bindings-indeterminate",
        fingerprint: ["repo-binding-recheck", "bindings-indeterminate"],
        extra: { total: 3, pass: 1, fail: 1, indeterminate: 1 },
        message: "Periodic repo-binding re-verification had indeterminate bindings",
      }),
    );
    expect(JSON.stringify(reportSilentFallbackSpy.mock.calls)).not.toMatch(/secret-org|private-repo|00000000/);

    // Heartbeat checks in ok:true when status === "ok" even when fail > 0.
    expect(postSentryHeartbeatSpy).toHaveBeenCalledWith({
      ok: true,
      sentryMonitorSlug: "cron-repo-binding-recheck",
      cronName: "cron-repo-binding-recheck",
      logger: ctxLogger,
    });
  });

  it("carrier test: real pino WARN emits level 40 JSON with msg and no top-level message field", async () => {
    const actualPino = (
      await vi.importActual<{ default: typeof import("pino") }>("pino")
    ).default;
    const lines: string[] = [];
    const sink = new Writable({
      write(chunk, _enc, cb) {
        lines.push(chunk.toString("utf8"));
        cb();
      },
    });
    const log = actualPino({ base: { fn: "cron-repo-binding-recheck" } }, sink);
    log.warn(
      {
        fn: "cron-repo-binding-recheck",
        status: "ok",
        total: 1,
        pass: 1,
        fail: 0,
        indeterminate: 0,
        trigger: "inngest/scheduled.timer",
        event_id: "evt-carrier",
      },
      "repo_binding_recheck_summary status=ok total=1 pass=1 fail=0 indeterminate=0 trigger=inngest/scheduled.timer event_id=evt-carrier",
    );
    expect(lines).toHaveLength(1);
    const parsed = JSON.parse(lines[0]) as Record<string, unknown>;
    expect(parsed.level).toBe(40);
    expect(parsed.msg).toContain("repo_binding_recheck_summary status=ok");
    expect(parsed).not.toHaveProperty("message");
    expect(typeof pino).toBe("function");
  });

  it.each([
    ["app-auth returns false", () => checkAppAuthSpy.mockResolvedValue(false), "app-auth-failed"],
    ["app-auth throws", () => checkAppAuthSpy.mockRejectedValue(new Error("pem missing")), "app-auth-failed"],
    [
      "selectBindings returns error",
      () =>
        createServiceClientSpy.mockReturnValue(
          fakeService({ workspaces: { data: null, error: { message: "db error" } } }),
        ),
      "select-failed",
    ],
    [
      "createServiceClient throws",
      () =>
        createServiceClientSpy.mockImplementation(() => {
          throw new Error("env missing");
        }),
      "select-failed",
    ],
    [
      "empty selection (total === 0)",
      () => createServiceClientSpy.mockReturnValue(fakeService({ workspaces: { data: [], error: null } })),
      "empty-selection",
    ],
  ] as const)(
    "non-ok status (%s): catches cleanly in Step 1, emits recheck-failed, posts ok:false heartbeat, returns ok:false",
    async (_label, setup, expectedStatus) => {
      setup();
      const handler = await importHandler();
      const res = await handler({
        event: { name: "inngest/scheduled.timer" },
        step: makeStep() as never,
        logger: ctxLogger as never,
        runId: "run-fail",
      });

      expect(res.ok).toBe(false);
      expect(res.status).toBe(expectedStatus);
      expect(res.errorSummary).toBe(expectedStatus);
      expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "repo-binding-recheck",
          op: "recheck-failed",
          tags: { reason: expectedStatus },
          fingerprint: ["repo-binding-recheck", "recheck-failed", expectedStatus],
        }),
      );
      expect(postSentryHeartbeatSpy).toHaveBeenCalledWith(
        expect.objectContaining({
          ok: false,
          sentryMonitorSlug: "cron-repo-binding-recheck",
        }),
      );
    },
  );

  it("budget exhaustion marks remaining bindings INDETERMINATE budget, preserves pass+fail+indeterminate===total, and returns budget-exceeded", async () => {
    let clock = 1_000;
    const service = fakeService({
      workspaces: {
        data: [
          { id: WS_A, repo_url: "https://github.com/org/a", github_installation_id: 1 },
          { id: WS_B, repo_url: "https://github.com/org/b", github_installation_id: 2 },
          { id: WS_C, repo_url: "https://github.com/org/c", github_installation_id: 3 },
        ],
        error: null,
      },
      members: {
        data: [
          { workspace_id: WS_A, user_id: WS_A, role: "owner" },
          { workspace_id: WS_B, user_id: WS_B, role: "owner" },
          { workspace_id: WS_C, user_id: WS_C, role: "owner" },
        ],
        error: null,
      },
    });
    const authority = vi.fn(async () => {
      clock += 500;
      return { outcome: "owned" as const, installId: 1 };
    });

    const result = await runRepoBindingRecheck(
      {
        service,
        checkBindingAuthority: authority as never,
        parseGithubOwnerRepoStrict,
        now: () => clock,
      },
      { budgetMs: 400, concurrency: 1, quiet: true },
    );

    expect(result.status).toBe("budget-exceeded");
    expect(result.total).toBe(3);
    expect(result.pass + result.fail + result.indeterminate).toBe(3);
    expect(result.pass).toBe(1);
    expect(result.indeterminate).toBe(2);
    expect(authority).toHaveBeenCalledTimes(1);
  });

  it("per-binding exception containing synthetic URL/login is redacted to INDETERMINATE exception", async () => {
    createServiceClientSpy.mockReturnValue(
      fakeService({
        workspaces: {
          data: [{ id: WS_A, repo_url: "https://github.com/secret-org/secret-repo", github_installation_id: 1 }],
          error: null,
        },
        members: {
          data: [{ workspace_id: WS_A, user_id: WS_A, role: "owner" }],
          error: null,
        },
      }),
    );
    checkBindingAuthoritySpy.mockRejectedValue(
      new Error("boom https://github.com/secret-org/secret-repo login=alice-secret"),
    );

    const handler = await importHandler();
    const res = await handler({
      event: { name: "inngest/scheduled.timer" },
      step: makeStep() as never,
      logger: ctxLogger as never,
    });

    expect(res).toEqual({
      ok: true,
      status: "ok",
      total: 1,
      pass: 0,
      fail: 0,
      indeterminate: 1,
    });
    const serialized = JSON.stringify([res, pinoWarnSpy.mock.calls, reportSilentFallbackSpy.mock.calls]);
    expect(serialized).not.toMatch(/secret-org|secret-repo|alice-secret/);
  });

  it("selectMembers paginates past 1000 rows per chunk and bindingOwners rejects a non-owner single row", async () => {
    expect(
      bindingOwners(WS_A, [{ workspace_id: WS_A, user_id: WS_A, role: "member" }]),
    ).toEqual([]);
    expect(
      bindingOwners(WS_A, [{ workspace_id: WS_A, user_id: WS_A, role: "owner" }]),
    ).toEqual([WS_A]);

    const page1 = Array.from({ length: 1000 }, (_, i) => ({
      workspace_id: WS_A,
      user_id: `member-${String(i).padStart(4, "0")}`,
      role: "member",
    }));
    const page2 = [{ workspace_id: WS_A, user_id: WS_A, role: "owner" }];
    const memberRanges: [number, number][] = [];
    const service = fakeService({
      workspaces: {
        data: [{ id: WS_A, repo_url: "https://github.com/org/repo", github_installation_id: 9 }],
        error: null,
      },
      members: (from, to) => {
        memberRanges.push([from, to]);
        return { data: from === 0 ? page1 : page2, error: null };
      },
    });
    const authority = vi.fn(async () => ({ outcome: "owned" as const, installId: 9 }));

    const result = await runRepoBindingRecheck(
      {
        service,
        checkBindingAuthority: authority as never,
        parseGithubOwnerRepoStrict,
      },
      { concurrency: 1, quiet: true },
    );

    expect(memberRanges).toEqual([
      [0, 999],
      [1000, 1999],
    ]);
    expect(result).toEqual({
      status: "ok",
      total: 1,
      pass: 1,
      fail: 0,
      indeterminate: 0,
    });
  });

  it("real checkBindingAuthority with quiet:true emits zero per-binding reportSilentFallback on DB/GoTrue faults", async () => {
    const actualReachable = await vi.importActual<
      typeof import("@/server/reachable-installations")
    >("@/server/reachable-installations");

    const brokenService = {
      auth: {
        admin: {
          getUserById: async () => ({
            data: null,
            error: { message: "gotrue down" },
          }),
        },
      },
      from(table: string) {
        if (table === "users") {
          return {
            select: () => ({
              eq: () => ({
                single: async () => ({ data: null, error: { message: "users down" } }),
              }),
            }),
          };
        }
        return {
          select: () => ({
            eq: async () => ({ data: null, error: { message: "members down" } }),
          }),
        };
      },
    };

    const outcome = await actualReachable.checkBindingAuthority("customer", {
      service: brokenService,
      userId: WS_A,
      owner: "org",
      repo: "repo",
      feature: "repo-binding-recheck",
      quiet: true,
    });

    expect(outcome).toEqual({ outcome: "identity-unavailable" });
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();

    // Also test membership-degraded with pre-resolved identity + quiet:true.
    const outcome2 = await actualReachable.checkBindingAuthority("customer", {
      service: brokenService,
      userId: WS_A,
      owner: "org",
      repo: "repo",
      feature: "repo-binding-recheck",
      identity: { ok: true, login: "synthetic-owner" },
      quiet: true,
    });
    expect(outcome2).toEqual({
      outcome: "indeterminate",
      stage: "membership-degraded",
    });
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });
});
