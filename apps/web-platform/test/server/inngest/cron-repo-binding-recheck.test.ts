import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { checkAppAuth } from "@/server/github-app";
import type { checkBindingAuthority } from "@/server/reachable-installations";
import type { HandlerArgs } from "@/server/inngest/functions/_cron-shared";

const {
  checkAppAuthSpy,
  createServiceClientSpy,
  checkBindingAuthoritySpy,
  reportSilentFallbackSpy,
  postSentryHeartbeatSpy,
  pinoLines,
  pinoThrowOnSummary,
} = vi.hoisted(() => ({
  checkAppAuthSpy: vi.fn<typeof checkAppAuth>(async () => true),
  createServiceClientSpy: vi.fn(),
  checkBindingAuthoritySpy: vi.fn<typeof checkBindingAuthority>(),
  reportSilentFallbackSpy: vi.fn(),
  postSentryHeartbeatSpy: vi.fn(async (..._args: unknown[]) => {}),
  pinoLines: [] as string[],
  pinoThrowOnSummary: { value: false },
}));

vi.mock("pino", async (importOriginal) => {
  const actual = await importOriginal<{ default: typeof import("pino") }>();
  const realPino = actual.default;
  const mockPino = Object.assign(
    (opts?: Parameters<typeof realPino>[0]) => {
      const base = (opts as { base?: { fn?: string } } | undefined)?.base;
      const isSummary = base?.fn === "cron-repo-binding-recheck";
      const sink = {
        write: (line: string) => {
          if (isSummary && pinoThrowOnSummary.value) {
            throw new Error("pino sink write boom");
          }
          pinoLines.push(line);
        },
      };
      const { transport: _dropTransport, ...restOpts } = (opts ?? {}) as Record<string, unknown>;
      return realPino({ ...restOpts, level: "trace" }, sink);
    },
    { levels: realPino.levels, stdSerializers: realPino.stdSerializers },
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
    checkAppAuth: (...args: Parameters<typeof checkAppAuth>) => checkAppAuthSpy(...args),
  };
});

vi.mock("@/server/reachable-installations", async (importOriginal) => {
  const actual =
    await importOriginal<typeof import("@/server/reachable-installations")>();
  return {
    ...actual,
    checkBindingAuthority: (...args: Parameters<typeof checkBindingAuthority>) =>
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

import { parseGithubOwnerRepoStrict } from "@/server/github-repo-parse";
import {
  bindingOwners,
  runRepoBindingRecheck,
  selectWorkspaceMembers,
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

const WS_A = "00000000-0000-4000-8000-000000000001";
const WS_B = "00000000-0000-4000-8000-000000000002";
const WS_C = "00000000-0000-4000-8000-000000000003";

function makeStep(): {
  step: HandlerArgs["step"];
  steps: string[];
  results: Record<string, unknown>;
} {
  const steps: string[] = [];
  const results: Record<string, unknown> = {};
  const step: HandlerArgs["step"] = {
    async run<T>(name: string, cb: () => Promise<T>): Promise<T> {
      steps.push(name);
      const val = await cb();
      results[name] = val;
      return val;
    },
  };
  return { step, steps, results };
}

const ctxLogger: HandlerArgs["logger"] = {
  info: vi.fn(),
  warn: vi.fn(),
  error: vi.fn(),
};

type FakeResponse = { data: unknown[] | null; error: unknown };

function fakeService(cfg: {
  workspaces: FakeResponse | ((from: number, to: number) => FakeResponse);
  members?: FakeResponse | ((from: number, to: number) => FakeResponse);
}): RecheckServiceClient {
  return {
    auth: {
      admin: {
        getUserById: async () => ({ data: null, error: null }),
      },
    },
    from(table: string) {
      if (table === "workspaces") {
        return {
          select: () => ({
            not: () => ({
              not: () => ({
                order: () => ({
                  range: async (from: number, to: number) =>
                    typeof cfg.workspaces === "function"
                      ? cfg.workspaces(from, to)
                      : cfg.workspaces,
                }),
              }),
            }),
          }),
        };
      }
      if (table === "workspace_members") {
        return {
          select: () => ({
            in: () => ({
              order: () => ({
                order: () => ({
                  range: async (from: number, to: number) =>
                    typeof cfg.members === "function"
                      ? cfg.members(from, to)
                      : (cfg.members ?? { data: [], error: null }),
                }),
              }),
            }),
          }),
        };
      }
      throw new Error(`unexpected table ${table}`);
    },
  };
}

async function importHandler() {
  const mod = await import(
    "@/server/inngest/functions/cron-repo-binding-recheck"
  );
  return mod.cronRepoBindingRecheckHandler;
}

function parsedSummaryLines(): Array<Record<string, unknown>> {
  return pinoLines
    .map((line) => JSON.parse(line) as Record<string, unknown>)
    .filter((row) => row.fn === "cron-repo-binding-recheck");
}

describe("cron-repo-binding-recheck (#14378 Part 1)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    pinoLines.length = 0;
    pinoThrowOnSummary.value = false;
    process.env.INNGEST_SIGNING_KEY = "signkey-test-synthetic-0000000000";
    process.env.INNGEST_EVENT_KEY = "eventkey-test-synthetic-0000000000";
    delete process.env.INNGEST_DEV;
    checkAppAuthSpy.mockResolvedValue(true);
  });

  afterEach(() => {
    restoreEnv("INNGEST_SIGNING_KEY");
    restoreEnv("INNGEST_EVENT_KEY");
    restoreEnv("INNGEST_DEV");
    vi.unstubAllGlobals();
  });

  it("all-PASS run: emits real pino WARN carrier line, zero Sentry events, and ok:true heartbeat", async () => {
    createServiceClientSpy.mockReturnValue(
      fakeService({
        workspaces: {
          data: [
            { id: WS_A, repo_url: "https://github.com/org-a/repo-a", github_installation_id: 10 },
          ],
          error: null,
        },
        members: {
          data: [{ workspace_id: WS_A, user_id: WS_A, role: "owner" }],
          error: null,
        },
      }),
    );
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "owned", installId: 10 });

    const { step, steps } = makeStep();
    const handler = await importHandler();
    const res = await handler({
      event: { name: "inngest/scheduled.timer", id: "evt-pass" },
      step,
      logger: ctxLogger,
      runId: "run-pass",
    });

    expect(steps).toEqual([
      "recheck-repo-bindings",
      "report-recheck-summary",
      "sentry-heartbeat",
    ]);
    expect(res).toEqual({
      ok: true,
      status: "ok",
      total: 1,
      pass: 1,
      fail: 0,
      indeterminate: 0,
    });
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();

    // Real pino carrier assertion driven through the handler (not a standalone pino call).
    const rows = parsedSummaryLines();
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      level: 40,
      fn: "cron-repo-binding-recheck",
      status: "ok",
      total: 1,
      pass: 1,
      fail: 0,
      indeterminate: 0,
      trigger: "inngest/scheduled.timer",
      event_id: "evt-pass",
    });
    expect(rows[0].msg).toBe(
      "repo_binding_recheck_summary status=ok total=1 pass=1 fail=0 indeterminate=0 trigger=inngest/scheduled.timer event_id=evt-pass",
    );
    expect(rows[0]).not.toHaveProperty("message");

    expect(postSentryHeartbeatSpy).toHaveBeenCalledTimes(1);
    expect(postSentryHeartbeatSpy).toHaveBeenCalledWith({
      ok: true,
      sentryMonitorSlug: "cron-repo-binding-recheck",
      cronName: "cron-repo-binding-recheck",
      logger: ctxLogger,
    });
  });

  it("mixed verdicts: emits counts-only step output, real pino WARN, fingerprinted Sentry signals, and ok:true heartbeat", async () => {
    createServiceClientSpy.mockReturnValue(
      fakeService({
        workspaces: {
          data: [
            { id: WS_A, repo_url: "https://github.com/secret-org/private-a", github_installation_id: 10 },
            { id: WS_B, repo_url: "https://github.com/secret-org/private-b", github_installation_id: 20 },
            { id: WS_C, repo_url: "https://github.com/secret-org/private-c", github_installation_id: 30 },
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
    checkBindingAuthoritySpy
      .mockResolvedValueOnce({ outcome: "owned", installId: 10 })
      .mockResolvedValueOnce({ outcome: "no-write" })
      .mockResolvedValueOnce({ outcome: "indeterminate", stage: "lookup" });

    const { step, steps, results } = makeStep();
    const handler = await importHandler();
    const res = await handler({
      event: { name: "cron/repo-binding-recheck.manual-trigger", id: "evt-123" },
      step,
      logger: ctxLogger,
      runId: "run-abc",
    });

    expect(steps).toEqual([
      "recheck-repo-bindings",
      "report-recheck-summary",
      "sentry-heartbeat",
    ]);
    expect(res).toEqual({
      ok: true,
      status: "ok",
      total: 3,
      pass: 1,
      fail: 1,
      indeterminate: 1,
    });

    // Step 1 memoized state is counts-only — zero IDs or URLs.
    expect(results["recheck-repo-bindings"]).toEqual({
      status: "ok",
      total: 3,
      pass: 1,
      fail: 1,
      indeterminate: 1,
    });
    expect(JSON.stringify(results)).not.toMatch(/secret-org|private-|00000000/);

    // Helpers were called with quiet: true.
    for (const call of checkBindingAuthoritySpy.mock.calls) {
      expect(call[1].quiet).toBe(true);
    }

    // Real pino WARN line carries aggregate counts + trigger + event_id and no IDs/URLs.
    const rows = parsedSummaryLines();
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      level: 40,
      fn: "cron-repo-binding-recheck",
      status: "ok",
      total: 3,
      pass: 1,
      fail: 1,
      indeterminate: 1,
      trigger: "cron/repo-binding-recheck.manual-trigger",
      event_id: "evt-123",
    });
    expect(rows[0].msg).toBe(
      "repo_binding_recheck_summary status=ok total=3 pass=1 fail=1 indeterminate=1 trigger=cron/repo-binding-recheck.manual-trigger event_id=evt-123",
    );
    expect(rows[0]).not.toHaveProperty("message");
    expect(JSON.stringify(rows)).not.toMatch(/secret-org|private-|00000000/);

    // Fingerprinted counts-only Sentry signals: bindings-failed + bindings-indeterminate (no recheck-failed).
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
    expect(JSON.stringify(reportSilentFallbackSpy.mock.calls)).not.toMatch(/secret-org|private-|00000000/);

    expect(postSentryHeartbeatSpy).toHaveBeenCalledWith({
      ok: true,
      sentryMonitorSlug: "cron-repo-binding-recheck",
      cronName: "cron-repo-binding-recheck",
      logger: ctxLogger,
    });
  });

  it("summaryLog.warn failure is fail-open (Sentry and heartbeat still fire) and event_id falls back from event.id -> runId -> unknown", async () => {
    createServiceClientSpy.mockReturnValue(
      fakeService({
        workspaces: {
          data: [{ id: WS_A, repo_url: "https://github.com/org/a", github_installation_id: 1 }],
          error: null,
        },
        members: {
          data: [{ workspace_id: WS_A, user_id: WS_A, role: "owner" }],
          error: null,
        },
      }),
    );
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "no-write" });
    pinoThrowOnSummary.value = true;

    const handler = await importHandler();
    const res = await handler({
      event: { name: "inngest/scheduled.timer" },
      step: makeStep().step,
      logger: ctxLogger,
      runId: "run-fallback",
    });

    expect(res.ok).toBe(true);
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(postSentryHeartbeatSpy).toHaveBeenCalledTimes(1);

    // Fallback order: runId when event.id is absent, "unknown" when both are absent.
    pinoThrowOnSummary.value = false;
    await handler({
      event: { name: "inngest/scheduled.timer" },
      step: makeStep().step,
      logger: ctxLogger,
      runId: "run-only-id",
    });
    await handler({
      event: undefined,
      step: makeStep().step,
      logger: ctxLogger,
      runId: undefined,
    });
    const rows = parsedSummaryLines();
    expect(rows[0].event_id).toBe("run-only-id");
    expect(rows[1].event_id).toBe("unknown");
    expect(rows[1].trigger).toBe("unknown");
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
      "selectBindings returns non-array null data with null error",
      () =>
        createServiceClientSpy.mockReturnValue(
          fakeService({ workspaces: { data: null, error: null } }),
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
    "non-ok status (%s): catches cleanly in Step 1, emits exactly one recheck-failed, posts ok:false heartbeat, returns ok:false",
    async (_label, setup, expectedStatus) => {
      setup();
      const handler = await importHandler();
      const res = await handler({
        event: { name: "inngest/scheduled.timer" },
        step: makeStep().step,
        logger: ctxLogger,
        runId: "run-fail",
      });

      expect(res.ok).toBe(false);
      expect(res.status).toBe(expectedStatus);
      expect(res.errorSummary).toBe(expectedStatus);
      expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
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

  it("budget exhaustion marks remaining bindings INDETERMINATE budget, preserves pass+fail+indeterminate===total, and passes clamped AbortSignal", async () => {
    let clock = 1_000;
    const seenSignals: Array<AbortSignal | undefined> = [];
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
    const authority = vi.fn<typeof checkBindingAuthority>(async (_kind, args) => {
      seenSignals.push(args.signal);
      clock += 500;
      return { outcome: "owned", installId: 1 };
    });

    const result = await runRepoBindingRecheck(
      {
        service,
        checkBindingAuthority: authority,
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
    expect(seenSignals[0]).toBeInstanceOf(AbortSignal);
  });

  it("budget-clamped AbortSignal abort on the final in-flight binding reports budget-exceeded (never status: ok)", async () => {
    let clock = 1_000;
    const service = fakeService({
      workspaces: {
        data: [
          { id: WS_A, repo_url: "https://github.com/org/a", github_installation_id: 1 },
        ],
        error: null,
      },
      members: {
        data: [{ workspace_id: WS_A, user_id: WS_A, role: "owner" }],
        error: null,
      },
    });
    const authority = vi.fn<typeof checkBindingAuthority>(async () => {
      clock += 200;
      return { outcome: "indeterminate", stage: "deadline" };
    });

    const result = await runRepoBindingRecheck(
      {
        service,
        checkBindingAuthority: authority,
        parseGithubOwnerRepoStrict,
        now: () => clock,
      },
      { budgetMs: 100, concurrency: 4, quiet: true },
    );

    expect(result).toEqual({
      status: "budget-exceeded",
      total: 1,
      pass: 0,
      fail: 0,
      indeterminate: 1,
    });
  });

  it("handler reports recheck-failed + bindings-indeterminate + ok:false heartbeat when Step 1 returns budget-exceeded", async () => {
    vi.useFakeTimers();
    try {
      createServiceClientSpy.mockReturnValue(
        fakeService({
          workspaces: {
            data: [{ id: WS_A, repo_url: "https://github.com/org/a", github_installation_id: 1 }],
            error: null,
          },
          members: {
            data: [{ workspace_id: WS_A, user_id: WS_A, role: "owner" }],
            error: null,
          },
        }),
      );
      checkBindingAuthoritySpy.mockImplementation(async () => {
        vi.advanceTimersByTime(125_000);
        return { outcome: "indeterminate", stage: "deadline" };
      });

      const handler = await importHandler();
      const res = await handler({
        event: { name: "inngest/scheduled.timer", id: "evt-budget" },
        step: makeStep().step,
        logger: ctxLogger,
      });

      expect(res).toEqual({
        ok: false,
        status: "budget-exceeded",
        errorSummary: "budget-exceeded",
        total: 1,
        pass: 0,
        fail: 0,
        indeterminate: 1,
      });
      expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(2);
      expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "repo-binding-recheck",
          op: "recheck-failed",
          tags: { reason: "budget-exceeded" },
        }),
      );
      expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "repo-binding-recheck",
          op: "bindings-indeterminate",
        }),
      );
      expect(postSentryHeartbeatSpy).toHaveBeenCalledWith(
        expect.objectContaining({ ok: false }),
      );
    } finally {
      vi.useRealTimers();
    }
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
      step: makeStep().step,
      logger: ctxLogger,
    });

    expect(res).toEqual({
      ok: true,
      status: "ok",
      total: 1,
      pass: 0,
      fail: 0,
      indeterminate: 1,
    });
    const serialized = JSON.stringify([res, pinoLines, reportSilentFallbackSpy.mock.calls]);
    expect(serialized).not.toMatch(/secret-org|secret-repo|alice-secret/);
  });

  it("selectWorkspaceMembers paginates past 1000 rows, deduplicates cross-page rows, and fails closed on null data", async () => {
    expect(
      bindingOwners([{ workspace_id: WS_A, user_id: WS_A, role: "member" }]),
    ).toEqual([]);
    expect(
      bindingOwners([
        { workspace_id: WS_A, user_id: WS_A, role: "owner" },
        { workspace_id: WS_A, user_id: WS_A, role: "owner" },
      ]),
    ).toEqual([WS_A]);

    const page1 = Array.from({ length: 1000 }, (_, i) => ({
      workspace_id: WS_A,
      user_id: `member-${String(i).padStart(4, "0")}`,
      role: "member",
    }));
    // Simulate a concurrent insert shifting member-0999 onto page 2 alongside the owner.
    const page2 = [
      { workspace_id: WS_A, user_id: "member-0999", role: "member" },
      { workspace_id: WS_A, user_id: WS_A, role: "owner" },
    ];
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

    const memRes = await selectWorkspaceMembers(service, [WS_A]);
    expect(memRes.ok).toBe(true);
    if (memRes.ok) {
      // 1000 distinct members + 1 owner (duplicate member-0999 deduplicated).
      expect(memRes.byWorkspace.get(WS_A)).toHaveLength(1001);
    }
    expect(memberRanges).toEqual([
      [0, 999],
      [1000, 1999],
    ]);

    // Non-array null data with null error fails closed.
    const nullRes = await selectWorkspaceMembers(
      fakeService({
        workspaces: { data: [], error: null },
        members: { data: null, error: null },
      }),
      [WS_A],
    );
    expect(nullRes.ok).toBe(false);
    if (!nullRes.ok) expect(nullRes.reason).toBe("error");
  });

  it("registration pins dedicated account lane and 10m finish timeout (never shared cron-platform)", async () => {
    const { readFileSync } = await import("node:fs");
    const { resolve } = await import("node:path");
    const src = readFileSync(
      resolve(__dirname, "../../../server/inngest/functions/cron-repo-binding-recheck.ts"),
      "utf8",
    );
    expect(src).toContain(`key: '"cron-repo-binding-recheck"'`);
    expect(src).not.toMatch(/key:\s*'"cron-platform"'/);
    expect(src).toMatch(/timeouts:\s*\{\s*finish:\s*"10m"\s*\}/);
  });

  it("quiet:false positive control emits Sentry/logs on DB/GoTrue/membership/token-mint faults, while quiet:true suppresses all per-binding emits", async () => {
    const actualReachable = await vi.importActual<
      typeof import("@/server/reachable-installations")
    >("@/server/reachable-installations");
    const actualGithubApp = await vi.importActual<
      typeof import("@/server/github-app")
    >("@/server/github-app");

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

    const gotrueBrokenService = {
      auth: {
        admin: {
          getUserById: async () => ({
            data: null,
            error: { message: "gotrue 503" },
          }),
        },
      },
      from() {
        return {
          select: () => ({
            eq: () => ({
              single: async () => ({ data: { github_username: null }, error: null }),
            }),
          }),
        };
      },
    };

    // 1. Positive controls (quiet: false): users DB, membership DB, and GoTrue faults DO emit Sentry/logs.
    pinoLines.length = 0;
    reportSilentFallbackSpy.mockClear();
    const loudOutcome = await actualReachable.checkBindingAuthority("customer", {
      service: brokenService,
      userId: WS_A,
      owner: "org",
      repo: "repo",
      feature: "repo-binding-recheck",
      quiet: false,
    });
    expect(loudOutcome).toEqual({ outcome: "identity-unavailable" });
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);

    reportSilentFallbackSpy.mockClear();
    const loudMembership = await actualReachable.checkBindingAuthority("customer", {
      service: brokenService,
      userId: WS_A,
      owner: "org",
      repo: "repo",
      feature: "repo-binding-recheck",
      identity: { ok: true, login: "synthetic-owner" },
      quiet: false,
    });
    expect(loudMembership).toEqual({ outcome: "indeterminate", stage: "membership-degraded" });
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);

    pinoLines.length = 0;
    reportSilentFallbackSpy.mockClear();
    const loudGotrue = await actualReachable.checkBindingAuthority("customer", {
      service: gotrueBrokenService,
      userId: WS_A,
      owner: "org",
      repo: "repo",
      feature: "repo-binding-recheck",
      quiet: false,
    });
    expect(loudGotrue).toEqual({ outcome: "identity-unavailable" });
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(pinoLines.length).toBeGreaterThan(0);

    // 2. quiet: true on users error + membership error + GoTrue error: zero Sentry emits AND zero pino lines.
    pinoLines.length = 0;
    reportSilentFallbackSpy.mockClear();
    const quietIdentity = await actualReachable.checkBindingAuthority("customer", {
      service: brokenService,
      userId: WS_A,
      owner: "org",
      repo: "repo",
      feature: "repo-binding-recheck",
      quiet: true,
    });
    expect(quietIdentity).toEqual({ outcome: "identity-unavailable" });
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(pinoLines).toEqual([]);

    const quietMembership = await actualReachable.checkBindingAuthority("customer", {
      service: brokenService,
      userId: WS_A,
      owner: "org",
      repo: "repo",
      feature: "repo-binding-recheck",
      identity: { ok: true, login: "synthetic-owner" },
      quiet: true,
    });
    expect(quietMembership).toEqual({
      outcome: "indeterminate",
      stage: "membership-degraded",
    });
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(pinoLines).toEqual([]);

    // 3. quiet: true on GoTrue fallback error (users returns null github_username, GoTrue fails).
    const quietGotrue = await actualReachable.checkBindingAuthority("customer", {
      service: gotrueBrokenService,
      userId: WS_A,
      owner: "org",
      repo: "repo",
      feature: "repo-binding-recheck",
      quiet: true,
    });
    expect(quietGotrue).toEqual({ outcome: "identity-unavailable" });
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(pinoLines).toEqual([]);

    // 4. generateInstallationToken: quiet:false positive control emits log.error + reportSilentFallback,
    //    while quiet:true suppresses both on HTTP 500 mint failure.
    const { generateKeyPairSync } = await import("node:crypto");
    const {
      DOGFOOD_ACCOUNT_IDS,
      _resetCustomerBindingStateForTesting,
    } = await import("@/server/github/customer-bindings");
    const { privateKey } = generateKeyPairSync("rsa", {
      modulusLength: 2048,
      privateKeyEncoding: { type: "pkcs8", format: "pem" },
      publicKeyEncoding: { type: "spki", format: "pem" },
    });
    const prevAppId = process.env.CUSTOMER_GITHUB_APP_ID;
    const prevKey = process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY;
    const prevBindings = process.env.CUSTOMER_GITHUB_APP_BINDINGS;
    process.env.CUSTOMER_GITHUB_APP_ID = "999999";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = privateKey;
    delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;
    actualGithubApp._resetTokenCacheForTesting();
    _resetCustomerBindingStateForTesting();
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: RequestInfo | URL) => {
        const url = String(input);
        if (!url.endsWith("/access_tokens")) {
          return new Response(
            JSON.stringify({
              id: 777001,
              account: { id: DOGFOOD_ACCOUNT_IDS[0], login: "synthetic", type: "Organization" },
              suspended_at: null,
            }),
            { status: 200, headers: { "Content-Type": "application/json" } },
          );
        }
        return new Response("internal error", { status: 500 });
      }),
    );
    try {
      // Positive control: quiet:false emits Sentry + ERROR log.
      pinoLines.length = 0;
      reportSilentFallbackSpy.mockClear();
      await expect(
        actualGithubApp.generateInstallationToken("customer", 777001, { quiet: false }),
      ).rejects.toThrow(/500/);
      expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
      const loudErrLines = pinoLines
        .map((l) => JSON.parse(l) as { level?: number })
        .filter((l) => (l.level ?? 0) >= 40);
      expect(loudErrLines.length).toBeGreaterThan(0);

      // quiet:true suppresses both Sentry and WARN/ERROR logs.
      pinoLines.length = 0;
      reportSilentFallbackSpy.mockClear();
      await expect(
        actualGithubApp.generateInstallationToken("customer", 777001, { quiet: true }),
      ).rejects.toThrow(/500/);
      expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
      const quietNonInfoLines = pinoLines
        .map((l) => JSON.parse(l) as { level?: number })
        .filter((l) => (l.level ?? 0) >= 40);
      expect(quietNonInfoLines).toEqual([]);
    } finally {
      actualGithubApp._resetTokenCacheForTesting();
      _resetCustomerBindingStateForTesting();
      if (prevAppId === undefined) delete process.env.CUSTOMER_GITHUB_APP_ID;
      else process.env.CUSTOMER_GITHUB_APP_ID = prevAppId;
      if (prevKey === undefined) delete process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY;
      else process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = prevKey;
      if (prevBindings === undefined) delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;
      else process.env.CUSTOMER_GITHUB_APP_BINDINGS = prevBindings;
    }
  });
});
