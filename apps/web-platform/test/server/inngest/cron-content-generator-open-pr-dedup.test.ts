// #13981 — cron-content-generator single-in-flight open-PR dedup gate tests.
//
// Covers:
//   - Unit tests for findOpenContentGeneratorPrs (Scenarios #3-#9):
//     empty list & request contract, numeric oldestPr + pagination-drift dedup,
//     multi-page pagination, trust boundary (fork / deleted-fork / casing /
//     non-main base / wrong prefix / missing dash / closed state / draft PR),
//     degraded non-array & string-iterable payloads, malformed PR items,
//     20-page cap fail-closed, and error scrubbing (createProbeOctokit + Octokit).
//   - Inngest async-replay integration tests via runLikeInngest({ maxAttempts: 2 })
//     (Scenarios #10-#13): open-PR skip (strictly-once telemetry & GREEN heartbeat,
//     zero mint/setup/spawn/commit), same-day unmerged recovery suppressed by open
//     PR, transient error retry recovery, and permanent error fail-closed with
//     reportSilentFallback(null, ...) & RED heartbeat.

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.hoisted(() => {
  process.env.NEXT_PHASE = "phase-production-build";
});

const createProbeOctokitSpy = vi.fn();
const reportSilentFallbackSpy = vi.fn();
const resolveOutputAwareOkSpy = vi.fn();
const ensureAuditIssueSpy = vi.fn();
const mintInstallationTokenSpy = vi.fn();
const spawnClaudeEvalSpy = vi.fn();
const safeCommitAndPrSpy = vi.fn();
const setupWorkspaceSpy = vi.fn();
const teardownSpy = vi.fn();
const emitOpenPrSkipSpy = vi.fn();
const emitDedupSkipSpy = vi.fn();
const emitDigestLivenessSpy = vi.fn();
const emitPersistSkippedSpy = vi.fn();
let fetchSpy: ReturnType<typeof vi.fn>;

interface StoredIssue {
  title: string;
  body: string;
  created_at: string;
}

let issueStore: StoredIssue[];
let committedMessages: string[];
let openPrPages: unknown[][];
let pullsOverride: ((page: number) => Promise<{ data: unknown }>) | null;

const fakeRequest = vi.fn(
  async (
    route: string,
    params: {
      per_page?: number;
      page?: number;
      state?: string;
      base?: string;
      sort?: string;
      direction?: string;
    },
  ) => {
    if (route === "GET /repos/{owner}/{repo}/issues") {
      return { data: issueStore.slice(0, params.per_page ?? 30) };
    }
    if (route === "GET /repos/{owner}/{repo}/commits") {
      return {
        data: committedMessages.map((m) => ({ commit: { message: m } })),
      };
    }
    if (route === "GET /repos/{owner}/{repo}/pulls") {
      const page = params.page ?? 1;
      if (pullsOverride) {
        return pullsOverride(page);
      }
      return { data: openPrPages[page - 1] ?? [] };
    }
    throw new Error(`unexpected octokit route ${route}`);
  },
);

vi.mock("@/server/github/probe-octokit", () => ({
  createProbeOctokit: (...a: unknown[]) => createProbeOctokitSpy(...a),
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: (...a: unknown[]) => reportSilentFallbackSpy(...a),
  warnSilentFallback: vi.fn(),
}));

vi.mock("@/server/inngest/functions/_cron-claude-eval-substrate", () => ({
  setupEphemeralWorkspace: (...a: unknown[]) => setupWorkspaceSpy(...a),
  teardownEphemeralWorkspace: (...a: unknown[]) => teardownSpy(...a),
  spawnClaudeEval: (...a: unknown[]) => spawnClaudeEvalSpy(...a),
  makeThrewSpawnResult: () => ({
    ok: false,
    exitCode: -1,
    signal: null,
    abortedByTimeout: false,
    durationMs: 0,
    stdoutTail: "",
    stderrTail: "",
  }),
  KILL_ESCALATION_MS: 5000,
}));

vi.mock("@/server/inngest/functions/_cron-safe-commit", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/inngest/functions/_cron-safe-commit")>()),
  safeCommitAndPr: (...a: unknown[]) => safeCommitAndPrSpy(...a),
}));

vi.mock("@/server/cron-liveness-marker", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/cron-liveness-marker")>()),
  emitCronOpenPrSkip: (...a: unknown[]) => emitOpenPrSkipSpy(...a),
  emitCronDedupSkip: (...a: unknown[]) => emitDedupSkipSpy(...a),
  emitCronDigestLiveness: (...a: unknown[]) => emitDigestLivenessSpy(...a),
  emitCronPersistSkipped: (...a: unknown[]) => emitPersistSkippedSpy(...a),
}));

vi.mock("@/server/inngest/functions/_cron-shared", async (importOriginal) => {
  const actual =
    await importOriginal<typeof import("@/server/inngest/functions/_cron-shared")>();
  return {
    ...actual,
    resolveOutputAwareOk: (...a: unknown[]) => resolveOutputAwareOkSpy(...a),
    ensureScheduledAuditIssue: (...a: unknown[]) => ensureAuditIssueSpy(...a),
    mintInstallationToken: (...a: unknown[]) => mintInstallationTokenSpy(...a),
  };
});

import {
  cronContentGeneratorHandler,
  findOpenContentGeneratorPrs,
  type OpenPrListOctokit,
} from "@/server/inngest/functions/cron-content-generator";
import {
  fetchAllPages,
  REPO_NAME,
  REPO_OWNER,
} from "@/server/inngest/functions/_cron-shared";
import { runLikeInngest } from "../../helpers/inngest-step-harness";

const FROZEN = new Date("2026-12-11T10:00:00.000Z");
const TODAY = FROZEN.toISOString().slice(0, 10);
const SAME_REPO = `${REPO_OWNER}/${REPO_NAME}`;

function makePr(overrides: {
  number?: unknown;
  headRef?: unknown;
  headRepoFullName?: unknown;
  headRepoNull?: boolean;
  baseRef?: unknown;
  state?: unknown;
  draft?: boolean;
} = {}) {
  const headRepo = overrides.headRepoNull
    ? null
    : { full_name: overrides.headRepoFullName ?? SAME_REPO };
  return {
    number: overrides.number ?? 13725,
    state: overrides.state ?? "open",
    draft: overrides.draft ?? false,
    head: {
      ref: overrides.headRef ?? "ci/content-generator-2026-12-08-100004",
      repo: headRepo,
    },
    base: {
      ref: overrides.baseRef ?? "main",
    },
  };
}

function makeOctokit(
  impl: (
    route: string,
    params: Record<string, unknown>,
  ) => Promise<{ data: unknown }>,
): OpenPrListOctokit {
  return {
    request: vi.fn(impl) as unknown as OpenPrListOctokit["request"],
  };
}

const logger = { info: vi.fn(), warn: vi.fn(), error: vi.fn() };

beforeEach(() => {
  // Fake Date ONLY so AbortSignal.timeout(30_000) keeps real timers.
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(FROZEN);

  issueStore = [];
  committedMessages = [];
  openPrPages = [];
  pullsOverride = null;

  fakeRequest.mockClear();
  createProbeOctokitSpy.mockReset();
  createProbeOctokitSpy.mockResolvedValue({ request: fakeRequest });

  mintInstallationTokenSpy.mockReset();
  mintInstallationTokenSpy.mockResolvedValue(["ghs", "synthetic-test-token"].join("_"));

  setupWorkspaceSpy.mockReset();
  setupWorkspaceSpy.mockResolvedValue({
    ephemeralRoot: "/tmp/x",
    spawnCwd: "/tmp/x/repo",
  });

  spawnClaudeEvalSpy.mockReset();
  spawnClaudeEvalSpy.mockResolvedValue({
    ok: true,
    exitCode: 0,
    signal: null,
    abortedByTimeout: false,
    durationMs: 1000,
    stdoutTail: "",
    stderrTail: "",
  });

  resolveOutputAwareOkSpy.mockReset();
  resolveOutputAwareOkSpy.mockResolvedValue(true);

  safeCommitAndPrSpy.mockReset();
  safeCommitAndPrSpy.mockResolvedValue({
    status: "committed" as const,
    paths: ["plugins/soleur/docs/blog/2026-12-11-example.md"],
    prNumber: 13999,
    branch: "ci/content-generator-2026-12-11-100000",
    fileCount: 1,
    deletionCount: 0,
  });

  teardownSpy.mockReset();
  teardownSpy.mockResolvedValue(undefined);
  ensureAuditIssueSpy.mockReset();
  ensureAuditIssueSpy.mockResolvedValue(undefined);
  reportSilentFallbackSpy.mockReset();
  emitOpenPrSkipSpy.mockReset();
  emitDedupSkipSpy.mockReset();
  emitDigestLivenessSpy.mockReset();
  emitPersistSkippedSpy.mockReset();

  vi.stubEnv("SENTRY_INGEST_DOMAIN", "o4509.ingest.sentry.io");
  vi.stubEnv("SENTRY_PROJECT_ID", "4509999");
  vi.stubEnv("SENTRY_PUBLIC_KEY", "abcdef0123456789abcdef0123456789");
  fetchSpy = vi.fn().mockResolvedValue(new Response(null, { status: 202 }));
  vi.stubGlobal("fetch", fetchSpy);
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  vi.unstubAllEnvs();
  vi.clearAllMocks();
});

const heartbeatUrls = () => fetchSpy.mock.calls.map((c) => String(c[0]));

describe("findOpenContentGeneratorPrs — unit tests (#13981)", () => {
  it("Scenario 3: empty open-PR list returns { count: 0, oldestPr: null } and passes exact request contract", async () => {
    const req = vi.fn().mockResolvedValue({ data: [] });
    const octokit: OpenPrListOctokit = {
      request: req as unknown as OpenPrListOctokit["request"],
    };

    const result = await findOpenContentGeneratorPrs(octokit);

    expect(result).toEqual({ count: 0, oldestPr: null });
    expect(req).toHaveBeenCalledTimes(1);
    const [route, params] = req.mock.calls[0] as [string, Record<string, unknown>];
    expect(route).toBe("GET /repos/{owner}/{repo}/pulls");
    expect(params).toMatchObject({
      owner: REPO_OWNER,
      repo: REPO_NAME,
      state: "open",
      base: "main",
      sort: "created",
      direction: "asc",
      per_page: 100,
      page: 1,
      headers: { "X-GitHub-Api-Version": "2022-11-28" },
    });
    const reqOpt = params.request as { signal?: unknown } | undefined;
    expect(reqOpt?.signal).toBeInstanceOf(AbortSignal);
  });

  it("Scenario 4: deduplicates PR numbers across pages and computes numeric oldestPr (kills lexicographic sort)", async () => {
    const page1 = [
      makePr({ number: 10000, headRef: "ci/content-generator-2026-12-08-100004" }),
      ...Array.from({ length: 98 }, (_, i) =>
        makePr({ number: 20000 + i, headRef: `feat/unrelated-${i}` }),
      ),
      makePr({ number: 9999, headRef: "ci/content-generator-2026-12-01-100004" }),
    ];
    const page2 = [
      // Duplicate of #9999 caused by pagination drift between pages.
      makePr({ number: 9999, headRef: "ci/content-generator-2026-12-01-100004" }),
    ];
    const octokit = makeOctokit(async (_route, params) => ({
      data: params.page === 1 ? page1 : page2,
    }));

    const result = await findOpenContentGeneratorPrs(octokit);

    expect(result).toEqual({ count: 2, oldestPr: 9999 });
  });

  it("Scenario 5: paginates past 100 unrelated PRs to find matching PR on page 2", async () => {
    const page1 = Array.from({ length: 100 }, (_, i) =>
      makePr({ number: 1000 + i, headRef: `feat/unrelated-${i}` }),
    );
    const page2 = [
      makePr({ number: 13725, headRef: "ci/content-generator-2026-12-08-100004" }),
    ];
    const octokit = makeOctokit(async (_route, params) => ({
      data: params.page === 1 ? page1 : page2,
    }));

    const result = await findOpenContentGeneratorPrs(octokit);

    expect(result).toEqual({ count: 1, oldestPr: 13725 });
  });

  describe("Scenario 6: trust boundary & negative filters", () => {
    it("ignores external fork PR spoofing ci/content-generator-*", async () => {
      const octokit = makeOctokit(async () => ({
        data: [
          makePr({
            number: 14001,
            headRepoFullName: "attacker/soleur",
            headRef: "ci/content-generator-2026-12-10-100000",
          }),
        ],
      }));
      expect(await findOpenContentGeneratorPrs(octokit)).toEqual({
        count: 0,
        oldestPr: null,
      });
    });

    it("ignores deleted-fork PR (head.repo === null) without throwing", async () => {
      const octokit = makeOctokit(async () => ({
        data: [
          makePr({
            number: 14002,
            headRepoNull: true,
            headRef: "ci/content-generator-2026-12-10-100000",
          }),
        ],
      }));
      expect(await findOpenContentGeneratorPrs(octokit)).toEqual({
        count: 0,
        oldestPr: null,
      });
    });

    it("matches same-repo PR with different casing in head.repo.full_name", async () => {
      const octokit = makeOctokit(async () => ({
        data: [
          makePr({
            number: 13725,
            headRepoFullName: SAME_REPO.toUpperCase(),
            headRef: "ci/content-generator-2026-12-08-100004",
          }),
        ],
      }));
      expect(await findOpenContentGeneratorPrs(octokit)).toEqual({
        count: 1,
        oldestPr: 13725,
      });
    });

    it("ignores same-repo PR targeting non-main base branch", async () => {
      const octokit = makeOctokit(async () => ({
        data: [
          makePr({
            number: 14003,
            baseRef: "staging",
            headRef: "ci/content-generator-2026-12-10-100000",
          }),
        ],
      }));
      expect(await findOpenContentGeneratorPrs(octokit)).toEqual({
        count: 0,
        oldestPr: null,
      });
    });

    it("ignores non-matching prefix and missing trailing dash", async () => {
      const octokit = makeOctokit(async () => ({
        data: [
          makePr({
            number: 14004,
            headRef: "ci/content-publisher-2026-12-10-100000",
          }),
          makePr({
            number: 14005,
            headRef: "ci/content-generator",
          }),
        ],
      }));
      expect(await findOpenContentGeneratorPrs(octokit)).toEqual({
        count: 0,
        oldestPr: null,
      });
    });

    it("ignores closed PRs as belt-and-suspenders when state field is present", async () => {
      const octokit = makeOctokit(async () => ({
        data: [
          makePr({
            number: 14006,
            state: "closed",
            headRef: "ci/content-generator-2026-12-10-100000",
          }),
        ],
      }));
      expect(await findOpenContentGeneratorPrs(octokit)).toEqual({
        count: 0,
        oldestPr: null,
      });
    });

    it("counts same-repo draft PRs as blocking", async () => {
      const octokit = makeOctokit(async () => ({
        data: [
          makePr({
            number: 14007,
            draft: true,
            headRef: "ci/content-generator-2026-12-10-100000",
          }),
        ],
      }));
      expect(await findOpenContentGeneratorPrs(octokit)).toEqual({
        count: 1,
        oldestPr: 14007,
      });
    });
  });

  describe("Scenario 7: degraded payload & malformed PR fail-closed validation", () => {
    it.each([
      ["empty string (0-char iterable)", ""],
      ["iterable HTML string", "<html>502 Bad Gateway</html>"],
      ["null payload", null],
      ["plain object payload", { message: "unexpected" }],
    ])("throws array-validation error on %s inside fetchPage (kills Guard Contract Row 4)", async (_label, payload) => {
      const octokit = makeOctokit(async () => ({ data: payload }));
      await expect(findOpenContentGeneratorPrs(octokit)).rejects.toThrow(
        /pulls payload was not an array/,
      );
    });

    it.each([
      ["array with null element", [null]],
      ["PR with number 0", [makePr({ number: 0 })]],
      ["PR with NaN number", [makePr({ number: Number.NaN })]],
      ["PR with string number", [makePr({ number: "13725" })]],
      ["PR missing head.ref", [{ number: 13725, head: {}, base: { ref: "main" } }]],
      ["PR missing base.ref", [{ number: 13725, head: { ref: "ci/content-generator-1", repo: null }, base: {} }]],
      ["PR missing head.repo (undefined)", [{ number: 13725, head: { ref: "ci/content-generator-1" }, base: { ref: "main" } }]],
      ["PR with malformed non-null head.repo ({})", [{ number: 13725, head: { ref: "ci/content-generator-1", repo: {} }, base: { ref: "main" } }]],
      ["PR with non-string head.repo.full_name", [{ number: 13725, head: { ref: "ci/content-generator-1", repo: { full_name: 123 } }, base: { ref: "main" } }]],
    ])("throws on malformed PR shape: %s (never fails open)", async (_label, payload) => {
      const octokit = makeOctokit(async () => ({ data: payload }));
      await expect(findOpenContentGeneratorPrs(octokit)).rejects.toThrow();
    });

    it.each([
      ["empty string", ""],
      ["HTML error string", "<html>502</html>"],
    ])("fetchAllPages itself rejects non-array %s for all callers (PAT-1)", async (_label, payload) => {
      await expect(
        fetchAllPages(async () => ({ data: payload as unknown as unknown[] })),
      ).rejects.toThrow(/page payload was not an array/);
    });
  });

  it("Scenario 8: throws on 20-page cap exhaustion (fail-closed)", async () => {
    const octokit = makeOctokit(async (_route, params) => ({
      data: Array.from({ length: 100 }, (_, i) =>
        makePr({
          number: Number(params.page) * 1000 + i,
          headRef: `feat/unrelated-${params.page}-${i}`,
        }),
      ),
    }));

    await expect(findOpenContentGeneratorPrs(octokit)).rejects.toThrow(
      /20-page cap/,
    );
  });

  describe("Scenario 9: token redaction, control-char stripping & HTTP status folding", () => {
    it("scrubs Octokit error message, folds status, strips control chars, and drops cause/request/response", async () => {
      const syntheticToken = ["ghs", "0123456789abcdefghij"].join("_");
      const rawErr = Object.assign(
        new Error(`upstream failure token=${syntheticToken}\nline2\u2028sep\u2029end`),
        {
          name: "RequestError",
          status: 503,
          cause: new Error(`inner ${syntheticToken}`),
          request: { headers: { authorization: `Bearer ${syntheticToken}` } },
          response: { status: 503, data: syntheticToken },
        },
      );
      const octokit = makeOctokit(async () => {
        throw rawErr;
      });

      let caught: unknown;
      try {
        await findOpenContentGeneratorPrs(octokit);
      } catch (err) {
        caught = err;
      }

      expect(caught).toBeInstanceOf(Error);
      const clean = caught as Error & Record<string, unknown>;
      expect(clean.name).toBe("RequestError");
      expect(clean.message).toContain("(status 503)");
      expect(clean.message).not.toContain(syntheticToken);
      expect(clean.message).not.toMatch(/[\p{Cc}\u2028\u2029]/u);
      expect(clean.cause).toBeUndefined();
      expect("request" in clean).toBe(false);
      expect("response" in clean).toBe(false);
    });

    it("also scrubs errors thrown by createProbeOctokit() and passes AbortSignal", async () => {
      const syntheticToken = ["ghs", "9876543210jihgfedcba"].join("_");
      createProbeOctokitSpy.mockRejectedValueOnce(
        Object.assign(
          new Error(`probe mint failed ${syntheticToken}\r\nnext`),
          {
            name: `Bad\nName ${syntheticToken}`,
            status: 500,
            request: { headers: { authorization: "Bearer secret" } },
          },
        ),
      );

      let caught: unknown;
      try {
        await findOpenContentGeneratorPrs();
      } catch (err) {
        caught = err;
      }

      expect(createProbeOctokitSpy).toHaveBeenCalledWith({
        signal: expect.any(AbortSignal),
      });
      expect(caught).toBeInstanceOf(Error);
      const clean = caught as Error & Record<string, unknown>;
      expect(clean.message).toContain("(status 500)");
      expect(clean.message).not.toContain(syntheticToken);
      expect(clean.message).not.toMatch(/[\p{Cc}\u2028\u2029]/u);
      expect(clean.name).not.toContain(syntheticToken);
      expect(clean.name).not.toMatch(/[\p{Cc}\u2028\u2029]/u);
      expect(clean.cause).toBeUndefined();
      expect("request" in clean).toBe(false);
    });

    it("caps overlong error messages before appending (status N) so status fits inside ERROR_SUMMARY_MAX", async () => {
      const huge = "x".repeat(5000);
      const octokit = makeOctokit(async () => {
        throw Object.assign(new Error(huge), { status: 503 });
      });

      let caught: unknown;
      try {
        await findOpenContentGeneratorPrs(octokit);
      } catch (err) {
        caught = err;
      }

      expect(caught).toBeInstanceOf(Error);
      const clean = caught as Error;
      expect(clean.message.length).toBeLessThanOrEqual(460);
      expect(clean.message.endsWith("(status 503)")).toBe(true);
    });

    it("aborts cleanly on pre-aborted or mid-flight AbortSignal without starting work or leaking unhandled rejections", async () => {
      const controller = new AbortController();
      const timeoutSpy = vi
        .spyOn(AbortSignal, "timeout")
        .mockReturnValueOnce(controller.signal);

      let rejectLate!: (err: Error) => void;
      const lateRejectingProbe = new Promise<OpenPrListOctokit>((_res, rej) => {
        rejectLate = rej;
      });
      createProbeOctokitSpy.mockReturnValueOnce(lateRejectingProbe);

      const unhandled: unknown[] = [];
      const onUnhandled = (reason: unknown) => unhandled.push(reason);
      process.on("unhandledRejection", onUnhandled);
      try {
        const pending = findOpenContentGeneratorPrs();
        controller.abort(new Error("deadline exceeded"));
        await expect(pending).rejects.toThrow(/deadline exceeded/);

        // Simulate the losing probe rejecting after the race already aborted.
        rejectLate(new Error("late socket failure"));
        await new Promise((r) => setTimeout(r, 10));
        expect(unhandled).toHaveLength(0);

        // Pre-aborted signal between createProbeOctokit and fetchAllPages never calls octokit.request.
        const preAborted = new AbortController();
        timeoutSpy.mockReturnValueOnce(preAborted.signal);
        const neverCalledReq = vi.fn();
        createProbeOctokitSpy.mockImplementationOnce(async () => {
          preAborted.abort(new Error("expired during mint"));
          return { request: neverCalledReq };
        });
        await expect(findOpenContentGeneratorPrs()).rejects.toThrow(
          /expired during mint/,
        );
        expect(neverCalledReq).not.toHaveBeenCalled();
        expect(unhandled).toHaveLength(0);
      } finally {
        process.off("unhandledRejection", onUnhandled);
        timeoutSpy.mockRestore();
      }
    });
  });
});

describe("cronContentGeneratorHandler — Inngest async-replay integration (#13981)", () => {
  it("Scenario 10: skips spawn on open ci/content-generator-* PR, emits marker & GREEN heartbeat strictly once", async () => {
    openPrPages = [
      [
        makePr({
          number: 13725,
          headRef: "ci/content-generator-2026-12-08-100004",
        }),
      ],
    ];

    const res = await runLikeInngest(
      ({ step, attempt, maxAttempts }) =>
        cronContentGeneratorHandler({
          step: step as unknown as Parameters<typeof cronContentGeneratorHandler>[0]["step"],
          logger: logger as unknown as Parameters<typeof cronContentGeneratorHandler>[0]["logger"],
          attempt,
          maxAttempts,
          runId: "run-open-pr-skip",
        }),
      { maxAttempts: 2 },
    );

    expect(res.outcome).toBe("returned");
    expect(res.value).toEqual({ ok: true });
    expect(emitOpenPrSkipSpy).toHaveBeenCalledTimes(1);
    expect(emitOpenPrSkipSpy).toHaveBeenCalledWith({
      cron: "cron-content-generator",
      date: TODAY,
      open_pr_count: 1,
      oldest_pr: 13725,
    });
    expect(heartbeatUrls()).toHaveLength(1);
    expect(heartbeatUrls()[0]).toContain("status=ok");
    expect(mintInstallationTokenSpy).not.toHaveBeenCalled();
    expect(setupWorkspaceSpy).not.toHaveBeenCalled();
    expect(spawnClaudeEvalSpy).not.toHaveBeenCalled();
    expect(safeCommitAndPrSpy).not.toHaveBeenCalled();
    expect(ensureAuditIssueSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("Scenario 11: same-day unmerged digest recovery is suppressed by open PR without spawning", async () => {
    issueStore = [
      {
        title: `[Scheduled] Content Generator - ${TODAY}`,
        body: "## Digest\nreal digest body",
        created_at: FROZEN.toISOString(),
      },
    ];
    committedMessages = [];
    openPrPages = [
      [
        makePr({
          number: 13725,
          headRef: "ci/content-generator-2026-12-11-080000",
        }),
      ],
    ];

    const res = await runLikeInngest(
      ({ step, attempt, maxAttempts }) =>
        cronContentGeneratorHandler({
          step: step as unknown as Parameters<typeof cronContentGeneratorHandler>[0]["step"],
          logger: logger as unknown as Parameters<typeof cronContentGeneratorHandler>[0]["logger"],
          attempt,
          maxAttempts,
          runId: "run-same-day-recovery-suppressed",
        }),
      { maxAttempts: 2 },
    );

    expect(res.outcome).toBe("returned");
    expect(res.value).toEqual({ ok: true });
    expect(emitDedupSkipSpy).toHaveBeenCalledWith({
      cron: "cron-content-generator",
      date: TODAY,
      digest_committed: 0,
    });
    expect(emitOpenPrSkipSpy).toHaveBeenCalledTimes(1);
    expect(emitOpenPrSkipSpy).toHaveBeenCalledWith({
      cron: "cron-content-generator",
      date: TODAY,
      open_pr_count: 1,
      oldest_pr: 13725,
    });
    expect(heartbeatUrls()).toHaveLength(1);
    expect(heartbeatUrls()[0]).toContain("status=ok");
    expect(mintInstallationTokenSpy).not.toHaveBeenCalled();
    expect(spawnClaudeEvalSpy).not.toHaveBeenCalled();
  });

  it("Scenario 12: transient pulls API error recovers on Inngest retry and proceeds to normal spawn", async () => {
    let pullsCalls = 0;
    pullsOverride = async () => {
      pullsCalls += 1;
      if (pullsCalls === 1) {
        throw Object.assign(new Error("Bad Gateway"), { status: 502 });
      }
      return { data: [] };
    };

    const res = await runLikeInngest(
      ({ step, attempt, maxAttempts }) =>
        cronContentGeneratorHandler({
          step: step as unknown as Parameters<typeof cronContentGeneratorHandler>[0]["step"],
          logger: logger as unknown as Parameters<typeof cronContentGeneratorHandler>[0]["logger"],
          attempt,
          maxAttempts,
          runId: "run-transient-retry",
        }),
      { maxAttempts: 2 },
    );

    expect(res.outcome).toBe("returned");
    expect(res.value).toEqual({ ok: true });
    expect(pullsCalls).toBe(2);
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(emitOpenPrSkipSpy).not.toHaveBeenCalled();
    expect(mintInstallationTokenSpy).toHaveBeenCalledTimes(1);
    expect(spawnClaudeEvalSpy).toHaveBeenCalledTimes(1);
  });

  it("Scenario 13: permanent pulls API error fails closed after retry, reports once with null rawErr, posts RED heartbeat", async () => {
    let pullsCalls = 0;
    pullsOverride = async () => {
      pullsCalls += 1;
      throw Object.assign(new Error("Service Unavailable"), { status: 503 });
    };

    const res = await runLikeInngest(
      ({ step, attempt, maxAttempts }) =>
        cronContentGeneratorHandler({
          step: step as unknown as Parameters<typeof cronContentGeneratorHandler>[0]["step"],
          logger: logger as unknown as Parameters<typeof cronContentGeneratorHandler>[0]["logger"],
          attempt,
          maxAttempts,
          runId: "run-permanent-fail-closed",
        }),
      { maxAttempts: 2 },
    );

    expect(res.outcome).toBe("returned");
    expect(res.value).toEqual({
      ok: false,
      errorSummary: expect.stringContaining("(status 503)"),
    });
    expect(pullsCalls).toBe(2);
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "cron-content-generator",
        op: "open-pr-dedup-read-failed",
        extra: expect.objectContaining({
          fn: "cron-content-generator",
          errorMessage: expect.stringContaining("(status 503)"),
        }),
      }),
    );
    expect(heartbeatUrls()).toHaveLength(1);
    expect(heartbeatUrls()[0]).toContain("status=error");
    expect(mintInstallationTokenSpy).not.toHaveBeenCalled();
    expect(setupWorkspaceSpy).not.toHaveBeenCalled();
    expect(spawnClaudeEvalSpy).not.toHaveBeenCalled();
    expect(safeCommitAndPrSpy).not.toHaveBeenCalled();
    expect(emitOpenPrSkipSpy).not.toHaveBeenCalled();
  });
});
