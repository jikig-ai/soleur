import { describe, test, expect, vi, beforeEach, afterEach } from "vitest";

// FIX 3 — auto-sync trigger lease/auth resilience (plan Phase 5, AC3).
//
// Drives the extracted `triggerHeadlessSync(userId, repoUrl, seams)` helper.
// The `startAgentSession` SDK call is INJECTED so the bounded retry/backoff is
// unit-testable without pulling in @anthropic-ai/claude-agent-sdk.
//
// Invariants under test:
//   - exactly ONE `conversations` INSERT across all retry attempts (no orphan
//     rows — architecture P0-3); the SAME conversationId is reused each attempt.
//   - `RuntimeAuthError` / `ByokLeaseError("escape")` / the
//     "Authentication unavailable; retry shortly" message are retried with
//     backoff; eventual success resolves cleanly.
//   - exhausted retries → reportSilentFallback(feature=repo-setup,
//     op=auto-sync-trigger), NO rethrow, NO repo_status mutation.
//   - keyless users (userHasEffectiveByokKey=false) → no INSERT, no session.
//
// Mocking strategy mirrors account-delete-sentry-mirror.test.ts: mock
// `@/server/observability` directly and assert on helper input args.

const {
  mockReportSilentFallback,
  mockWarnSilentFallback,
  mockMirrorWithDebounce,
  mockLogInfo,
  mockLogWarn,
  mockReadPausedDetailed,
} = vi.hoisted(() => ({
  mockReportSilentFallback: vi.fn(),
  mockWarnSilentFallback: vi.fn(),
  mockMirrorWithDebounce: vi.fn(),
  mockLogInfo: vi.fn(),
  mockLogWarn: vi.fn(),
  mockReadPausedDetailed: vi.fn<() => Promise<{ status: "authoritative"; paused: boolean } | { status: "unknown"; reason: "no-client" | "fallback" | "stale" | "error" }>>(
    async () => ({ status: "authoritative", paused: false }),
  ),
}));

vi.mock("@/lib/feature-flags/server", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/feature-flags/server")>()),
  readNewAgentSessionsPausedDetailed: mockReadPausedDetailed,
}));

// Override only the three reporters; keep the rest (notably `hashUserId`,
// which `userid-pseudonymize` re-imports for the Sentry user-scope hash).
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: mockReportSilentFallback,
  warnSilentFallback: mockWarnSilentFallback,
  mirrorWithDebounce: mockMirrorWithDebounce,
}));

vi.mock("@/server/logger", () => ({
  default: { info: mockLogInfo, warn: mockLogWarn, error: vi.fn(), debug: vi.fn() },
  createChildLogger: () => ({ info: mockLogInfo, warn: mockLogWarn, error: vi.fn(), debug: vi.fn() }),
}));

// Real by default; one row makes the gate throw something it is not written to throw.
vi.mock("@/server/agent-shim-enforcement", { spy: true });

// The error classes the retry must catch. Import the REAL classes so the
// `instanceof` discrimination in the helper is exercised, not a stub shape.
import { RuntimeAuthError } from "@/lib/supabase/tenant";
import { ByokLeaseError } from "@/server/byok-lease";
import { assertShimEnforced } from "@/server/agent-shim-enforcement";
import { hashUserIdValue } from "@/server/userid-pseudonymize";
import {
  triggerHeadlessSync,
  type TriggerHeadlessSyncSeams,
} from "@/server/auto-sync-trigger";

const USER_ID = "11111111-1111-4111-8111-111111111111";
const REPO_URL = "https://github.com/acme/widget";
const WORKSPACE_ID = "22222222-2222-4222-8222-222222222222";

/**
 * Build a fake service client that records `conversations` INSERTs. Only the
 * surface `triggerHeadlessSync` touches is implemented.
 */
function makeServiceClient(
  rpcResult: { error: { message: string } | null; data?: unknown } = { error: null },
  boundEngine = "claude-code",
) {
  const inserts: Array<Record<string, unknown>> = [];
  const rpcCalls: Array<{ name: string; args: Record<string, unknown> }> = [];
  const serviceClient = {
    // #11591: the sync conversation is bound before dispatch via bind_agent_engine_run.
    rpc(name: string, args: Record<string, unknown>) {
      rpcCalls.push({ name, args });
      // The RPC returns the bound run row (RETURNING *); assertLegacyEngineBinding reads its engine_id.
      return Promise.resolve({ data: rpcResult.error ? null : { engine_id: boundEngine, binding: null }, ...rpcResult });
    },
    from(table: string) {
      if (table !== "conversations") {
        throw new Error(`unexpected table ${table}`);
      }
      return {
        insert(row: Record<string, unknown>) {
          inserts.push(row);
          return Promise.resolve({ error: null });
        },
      };
    },
  };
  return { serviceClient, inserts, rpcCalls };
}

function baseSeams(
  startAgentSession: ReturnType<typeof vi.fn>,
  rpcResult?: { error: { message: string } | null },
  boundEngine?: string,
) {
  const { serviceClient, inserts, rpcCalls } = makeServiceClient(rpcResult, boundEngine);
  const seams: TriggerHeadlessSyncSeams = {
    startAgentSession: startAgentSession as unknown as TriggerHeadlessSyncSeams["startAgentSession"],
    serviceClient: serviceClient as never,
    resolveWorkspaceId: vi.fn().mockResolvedValue(WORKSPACE_ID),
    userHasEffectiveByokKey: vi.fn().mockResolvedValue(true),
    newAgentSessionsRefused: vi.fn().mockResolvedValue(false),
  };
  return { inserts, seams, rpcCalls };
}

beforeEach(() => {
  vi.clearAllMocks();
  vi.useFakeTimers();
});

afterEach(() => {
  vi.useRealTimers();
});

describe("triggerHeadlessSync — lease/auth retry resilience (AC3)", () => {
  test("the headless sync session is started NON-INTERACTIVE (#11303): gated platform tools are denied at once", async () => {
    const startAgentSession = vi.fn().mockResolvedValue(undefined);
    const { seams } = baseSeams(startAgentSession);

    await triggerHeadlessSync(USER_ID, REPO_URL, seams);

    expect(startAgentSession).toHaveBeenCalledTimes(1);
    const args = startAgentSession.mock.calls[0];
    expect(args[4]).toBe("/soleur:sync --headless");
    expect(args[7]).toBe(false); // skipSessionEnded
    expect(args[8]).toBe(true); // nonInteractive: explicit, never inferred from the prompt
  });

  test("retries once on RuntimeAuthError then succeeds; exactly ONE conversation INSERT", async () => {
    const startAgentSession = vi
      .fn()
      .mockRejectedValueOnce(new RuntimeAuthError("jwt_mint", "Authentication unavailable; retry shortly"))
      .mockResolvedValueOnce(undefined);
    const { inserts, seams } = baseSeams(startAgentSession);

    const p = triggerHeadlessSync(USER_ID, REPO_URL, seams);
    await vi.runAllTimersAsync();
    await p;

    expect(startAgentSession).toHaveBeenCalledTimes(2);
    expect(inserts).toHaveLength(1);
    // Same conversationId reused on every attempt.
    const conversationIds = startAgentSession.mock.calls.map((c) => c[1]);
    expect(new Set(conversationIds).size).toBe(1);
    expect(conversationIds[0]).toBe(inserts[0].id);
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  test("retries on ByokLeaseError('escape') then succeeds", async () => {
    const startAgentSession = vi
      .fn()
      .mockRejectedValueOnce(new ByokLeaseError("escape", "Authentication unavailable; retry shortly"))
      .mockResolvedValueOnce(undefined);
    const { inserts, seams } = baseSeams(startAgentSession);

    const p = triggerHeadlessSync(USER_ID, REPO_URL, seams);
    await vi.runAllTimersAsync();
    await p;

    expect(startAgentSession).toHaveBeenCalledTimes(2);
    expect(inserts).toHaveLength(1);
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  test("exhausted retries → reportSilentFallback(op=auto-sync-trigger), no rethrow, ONE INSERT", async () => {
    const startAgentSession = vi
      .fn()
      .mockRejectedValue(new RuntimeAuthError("jwt_mint", "Authentication unavailable; retry shortly"));
    const { inserts, seams } = baseSeams(startAgentSession);

    // Must NOT reject into the setup `.then()` — resolves cleanly.
    const p = triggerHeadlessSync(USER_ID, REPO_URL, seams);
    await vi.runAllTimersAsync();
    await expect(p).resolves.toBe("failed");

    // 1 initial + 3 retries = 4 attempts (bounded).
    expect(startAgentSession).toHaveBeenCalledTimes(4);
    expect(inserts).toHaveLength(1);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    const [, opts] = mockReportSilentFallback.mock.calls[0];
    expect(opts.feature).toBe("repo-setup");
    expect(opts.op).toBe("auto-sync-trigger");
  });

  test("non-lease error does NOT retry (single attempt) and still falls loud", async () => {
    const startAgentSession = vi.fn().mockRejectedValue(new Error("boom unrelated"));
    const { inserts, seams } = baseSeams(startAgentSession);

    const p = triggerHeadlessSync(USER_ID, REPO_URL, seams);
    await vi.runAllTimersAsync();
    await expect(p).resolves.toBe("failed");

    expect(startAgentSession).toHaveBeenCalledTimes(1);
    expect(inserts).toHaveLength(1);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
  });

  test('"Authentication unavailable; retry shortly" plain Error is retried (defensive substring)', async () => {
    const startAgentSession = vi
      .fn()
      .mockRejectedValueOnce(new Error("Authentication unavailable; retry shortly"))
      .mockResolvedValueOnce(undefined);
    const { seams } = baseSeams(startAgentSession);

    const p = triggerHeadlessSync(USER_ID, REPO_URL, seams);
    await vi.runAllTimersAsync();
    await p;

    expect(startAgentSession).toHaveBeenCalledTimes(2);
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });
});

describe("triggerHeadlessSync — gating", () => {
  test("keyless user → no INSERT, no session, no error", async () => {
    const startAgentSession = vi.fn();
    const { inserts, seams } = baseSeams(startAgentSession);
    seams.userHasEffectiveByokKey = vi.fn().mockResolvedValue(false);

    await triggerHeadlessSync(USER_ID, REPO_URL, seams);

    expect(startAgentSession).not.toHaveBeenCalled();
    expect(inserts).toHaveLength(0);
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  test("conversation INSERT failure → reportSilentFallback, no session fired", async () => {
    const startAgentSession = vi.fn();
    const seams: TriggerHeadlessSyncSeams = {
      startAgentSession:
        startAgentSession as unknown as TriggerHeadlessSyncSeams["startAgentSession"],
      serviceClient: {
        from() {
          return {
            insert: () => Promise.resolve({ error: { message: "insert failed", code: "23502" } }),
          };
        },
      } as never,
      resolveWorkspaceId: vi.fn().mockResolvedValue(WORKSPACE_ID),
      userHasEffectiveByokKey: vi.fn().mockResolvedValue(true),
    };

    await triggerHeadlessSync(USER_ID, REPO_URL, seams);

    expect(startAgentSession).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
  });

  test("happy path: first attempt succeeds, one INSERT, no retry, headless prompt passed", async () => {
    const startAgentSession = vi.fn().mockResolvedValue(undefined);
    const { inserts, seams } = baseSeams(startAgentSession);

    await triggerHeadlessSync(USER_ID, REPO_URL, seams);

    expect(startAgentSession).toHaveBeenCalledTimes(1);
    expect(inserts).toHaveLength(1);
    // The conversation is stamped with the repo url + workspace.
    expect(inserts[0].repo_url).toBe(REPO_URL);
    expect(inserts[0].workspace_id).toBe(WORKSPACE_ID);
    // The injected session is invoked with the headless sync prompt.
    const promptArg = startAgentSession.mock.calls[0][4];
    expect(promptArg).toContain("/soleur:sync");
    expect(promptArg).toContain("--headless");
  });
});

describe("triggerHeadlessSync — quiet-window kill-switch (#8211, Vehicle #3 Ref #14081)", () => {
  test("refused: returns skipped-quiet-window, logs WARN (never info), tracks & releases in-flight start, no BYOK/INSERT/session", async () => {
    const { inFlightStartCount, __resetQuietWindowCountersForTests } = await import(
      "@/server/quiet-window"
    );
    __resetQuietWindowCountersForTests();
    let seenDuringGate = -1;
    const startAgentSession = vi.fn().mockResolvedValue(undefined);
    const { inserts, seams } = baseSeams(startAgentSession);
    seams.newAgentSessionsRefused = vi.fn().mockImplementation(async () => {
      seenDuringGate = inFlightStartCount();
      return true;
    });

    const outcome = await triggerHeadlessSync(USER_ID, REPO_URL, seams);

    expect(seenDuringGate).toBeGreaterThanOrEqual(1);
    expect(inFlightStartCount()).toBe(0);
    expect(outcome).toBe("skipped-quiet-window");
    expect(seams.userHasEffectiveByokKey).not.toHaveBeenCalled();
    expect(seams.resolveWorkspaceId).not.toHaveBeenCalled();
    expect(inserts).toHaveLength(0);
    expect(startAgentSession).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
    expect(mockLogInfo).not.toHaveBeenCalled();
    expect(mockLogWarn).toHaveBeenCalledWith(
      expect.objectContaining({ feature: "quiet-window", op: "auto-sync-skipped" }),
      expect.any(String),
    );
  });

  test("DEFAULT binding (no seam, production shape): exercises the real quiet-window gate on both paused/unknown and unpaused", async () => {
    const { inFlightStartCount, __resetQuietWindowCountersForTests } = await import(
      "@/server/quiet-window"
    );
    __resetQuietWindowCountersForTests();

    // Paused (authoritative true) via default binding -> skipped-quiet-window, zero DB inserts
    mockReadPausedDetailed.mockResolvedValueOnce({ status: "authoritative", paused: true });
    const startOn = vi.fn().mockResolvedValue(undefined);
    const on = baseSeams(startOn);
    delete (on.seams as { newAgentSessionsRefused?: unknown }).newAgentSessionsRefused;
    expect(await triggerHeadlessSync(USER_ID, REPO_URL, on.seams)).toBe("skipped-quiet-window");
    expect(on.inserts).toHaveLength(0);
    expect(startOn).not.toHaveBeenCalled();
    expect(inFlightStartCount()).toBe(0);

    // Unknown (no-client) via default binding -> fail-closed skipped-quiet-window
    mockReadPausedDetailed.mockResolvedValueOnce({ status: "unknown", reason: "no-client" });
    const startUnk = vi.fn().mockResolvedValue(undefined);
    const unk = baseSeams(startUnk);
    delete (unk.seams as { newAgentSessionsRefused?: unknown }).newAgentSessionsRefused;
    expect(await triggerHeadlessSync(USER_ID, REPO_URL, unk.seams)).toBe("skipped-quiet-window");
    expect(unk.inserts).toHaveLength(0);
    expect(startUnk).not.toHaveBeenCalled();
    expect(inFlightStartCount()).toBe(0);

    // Authoritative paused:false via default binding -> started
    mockReadPausedDetailed.mockResolvedValueOnce({ status: "authoritative", paused: false });
    const startOff = vi.fn().mockResolvedValue(undefined);
    const off = baseSeams(startOff);
    delete (off.seams as { newAgentSessionsRefused?: unknown }).newAgentSessionsRefused;
    const outcomeOff = await triggerHeadlessSync(USER_ID, REPO_URL, off.seams);
    expect(outcomeOff).toBe("started");
    expect(off.inserts).toHaveLength(1);
    expect(inFlightStartCount()).toBe(0);
  });

  test("a throwing flag read fails CLOSED: returns skipped-quiet-window, zero INSERT/session, logs WARN and warnSilentFallback, releases start", async () => {
    const { inFlightStartCount, __resetQuietWindowCountersForTests } = await import(
      "@/server/quiet-window"
    );
    __resetQuietWindowCountersForTests();
    const startAgentSession = vi.fn().mockResolvedValue(undefined);
    const { inserts, seams } = baseSeams(startAgentSession);
    seams.newAgentSessionsRefused = vi.fn().mockRejectedValue(new Error("dynamic import failed"));

    const outcome = await triggerHeadlessSync(USER_ID, REPO_URL, seams);

    expect(outcome).toBe("skipped-quiet-window");
    expect(inFlightStartCount()).toBe(0);
    expect(inserts).toHaveLength(0);
    expect(startAgentSession).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockWarnSilentFallback.mock.calls[0][1]).toMatchObject({
      feature: "quiet-window",
      op: "auto-sync-gate-error",
    });
    expect(mockLogWarn).toHaveBeenCalledWith(
      expect.objectContaining({ feature: "quiet-window", op: "auto-sync-gate-error" }),
      expect.any(String),
    );
  });

  test("not refused: unchanged, returns started after exactly one INSERT and one session start", async () => {
    const startAgentSession = vi.fn().mockResolvedValue(undefined);
    const { inserts, seams } = baseSeams(startAgentSession);

    const outcome = await triggerHeadlessSync(USER_ID, REPO_URL, seams);

    expect(outcome).toBe("started");
    expect(inserts).toHaveLength(1);
    expect(startAgentSession).toHaveBeenCalledTimes(1);
  });

  test("model relay down: refused in production even when the shim gate passes, with no INSERT and no session", async () => {
    const start = vi.fn().mockResolvedValue(undefined);
    vi.mocked(assertShimEnforced).mockClear().mockImplementationOnce(() => {});
    vi.stubEnv("NODE_ENV", "production");
    try {
      const { inserts, seams } = baseSeams(start);
      expect(await triggerHeadlessSync(USER_ID, REPO_URL, seams)).toBe("skipped-sessions-paused");
      expect(assertShimEnforced).toHaveBeenCalledTimes(1);
      expect(inserts).toHaveLength(0);
      expect(start).not.toHaveBeenCalled();
      expect(mockMirrorWithDebounce).toHaveBeenCalledTimes(1); // the relay's own event, and no second one
      expect(mockMirrorWithDebounce.mock.calls[0][1]).toMatchObject({ tags: { check: "model_relay" } });
      expect(mockReportSilentFallback).not.toHaveBeenCalled();
    } finally {
      vi.unstubAllEnvs();
    }
  });

  test("shim not enforced: refused in production without the image's settings file, with no key read, no INSERT and no session", async () => {
    const start = vi.fn().mockResolvedValue(undefined);
    const outside = baseSeams(start);
    expect(await triggerHeadlessSync(USER_ID, REPO_URL, outside.seams)).toBe("started");
    vi.stubEnv("NODE_ENV", "production");
    try {
      const inside = baseSeams(start);
      expect(await triggerHeadlessSync(USER_ID, REPO_URL, inside.seams)).toBe("skipped-sessions-paused");
      expect(inside.inserts).toHaveLength(0);
      expect(inside.seams.userHasEffectiveByokKey).not.toHaveBeenCalled();
      expect(start).toHaveBeenCalledTimes(1); // the control above
      // The only per-user trace of a skipped sync (the setup route ignores the outcome); no raw user id in it.
      const rows = mockLogWarn.mock.calls.filter(([o]) => (o as { op?: string })?.op === "agent-sessions-paused-gate");
      expect(rows).toHaveLength(1);
      expect(rows[0][0]).toMatchObject({ feature: "repo-setup", userIdHash: hashUserIdValue(USER_ID) });
      // "unreadable" where no such file exists; another fault on a machine that has the real-SDK suites' own file (CI).
      expect(["unreadable", "content", "owner", "mode"]).toContain((rows[0][0] as { check?: string }).check);
      expect(mockReportSilentFallback.mock.calls.filter(([, o]) => o.feature === "repo-setup")).toEqual([]); // the gate already alerts
      expect(JSON.stringify(rows[0])).not.toContain(USER_ID);
    } finally {
      vi.unstubAllEnvs();
    }
  });

  test("an unexpected error from the shim gate: reported, failed, no INSERT and no session, never rethrown", async () => {
    const start = vi.fn().mockResolvedValue(undefined);
    const { inserts, seams } = baseSeams(start);
    const boom = new TypeError("boom");
    vi.mocked(assertShimEnforced).mockImplementationOnce(() => {
      throw boom;
    });
    expect(await triggerHeadlessSync(USER_ID, REPO_URL, seams)).toBe("failed");
    expect(inserts).toHaveLength(0);
    expect(start).not.toHaveBeenCalled();
    expect(mockReportSilentFallback.mock.calls).toEqual([
      [boom, expect.objectContaining({ feature: "repo-setup", op: "auto-sync-shim-gate" })],
    ]);
  });

  test("keyless user stays distinct from quiet-window: skipped-keyless", async () => {
    const startAgentSession = vi.fn();
    const { seams } = baseSeams(startAgentSession);
    seams.userHasEffectiveByokKey = vi.fn().mockResolvedValue(false);

    expect(await triggerHeadlessSync(USER_ID, REPO_URL, seams)).toBe("skipped-keyless");
  });

  test("exhausted retries return failed", async () => {
    vi.useRealTimers();
    const startAgentSession = vi.fn().mockRejectedValue(new Error("boom"));
    const { seams } = baseSeams(startAgentSession);

    expect(await triggerHeadlessSync(USER_ID, REPO_URL, seams)).toBe("failed");
  });
});

describe("triggerHeadlessSync — engine binding before dispatch (#11591)", () => {
  test("binds the just-inserted conversation (service client) BEFORE the session starts", async () => {
    const order: string[] = [];
    const startAgentSession = vi.fn().mockImplementation(async () => {
      order.push("start");
    });
    const { inserts, seams, rpcCalls } = baseSeams(startAgentSession);
    const origRpc = (seams.serviceClient as unknown as { rpc: (n: string, a: Record<string, unknown>) => Promise<unknown> }).rpc;
    (seams.serviceClient as unknown as { rpc: unknown }).rpc = (n: string, a: Record<string, unknown>) => {
      order.push("bind");
      return origRpc(n, a);
    };

    await triggerHeadlessSync(USER_ID, REPO_URL, seams);

    expect(rpcCalls).toHaveLength(1);
    expect(rpcCalls[0].name).toBe("bind_agent_engine_run");
    expect(rpcCalls[0].args).toMatchObject({
      p_workspace_id: WORKSPACE_ID,
      p_execution_kind: "conversation",
      p_conversation_id: inserts[0].id,
      p_created_by: USER_ID,
    });
    expect(order).toEqual(["bind", "start"]);
  });

  test("a failed bind is Sentry-mirrored (op=auto-sync-bind) and does NOT abort the session", async () => {
    const startAgentSession = vi.fn().mockResolvedValue(undefined);
    const { seams } = baseSeams(startAgentSession, { error: { message: "bind denied SECRETROW" } });

    await expect(triggerHeadlessSync(USER_ID, REPO_URL, seams)).resolves.toBe("started");

    expect(startAgentSession).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback.mock.calls[0][1]).toMatchObject({ feature: "repo-setup", op: "auto-sync-bind" });
    // Neither the options nor the error argument carries the user id.
    expect(JSON.stringify(mockReportSilentFallback.mock.calls[0])).not.toContain(USER_ID);
  });

  test("no bind when the conversation INSERT failed", async () => {
    const startAgentSession = vi.fn();
    const { seams, rpcCalls } = baseSeams(startAgentSession);
    (seams.serviceClient as unknown as { from: unknown }).from = () => ({
      insert: () => Promise.resolve({ error: { message: "insert failed" } }),
    });

    await triggerHeadlessSync(USER_ID, REPO_URL, seams);

    expect(rpcCalls).toHaveLength(0);
    expect(startAgentSession).not.toHaveBeenCalled();
  });
});

describe("triggerHeadlessSync — engine and retry rules from the auth-mode lease (#11591)", () => {
  test("a bind that lands on a non-Claude engine stops the sync before any session starts", async () => {
    const startAgentSession = vi.fn();
    const { seams } = baseSeams(startAgentSession, undefined, "codex");

    await expect(triggerHeadlessSync(USER_ID, REPO_URL, seams)).resolves.toBe("failed");

    expect(startAgentSession).not.toHaveBeenCalled();
    expect(mockReportSilentFallback.mock.calls[0][1]).toMatchObject({ feature: "repo-setup", op: "auto-sync-bind-engine" });
  });

  test.each(["unbound", "invalid_value", "no_resolver", "workspace_mismatch"] as const)(
    "a deterministic unresolved-mode reason (%s) fails on the FIRST attempt: retrying cannot change it",
    async (reason) => {
      const startAgentSession = vi
        .fn()
        .mockRejectedValue(new ByokLeaseError("auth_mode_unresolved", "Authentication unavailable; retry shortly", reason));
      const { seams } = baseSeams(startAgentSession);

      const p = triggerHeadlessSync(USER_ID, REPO_URL, seams);
      await vi.runAllTimersAsync();
      await expect(p).resolves.toBe("failed");

      expect(startAgentSession).toHaveBeenCalledTimes(1);
    },
  );

  test("an auth_mode_unresolved refusal is not retried even when its message matches the lease retry message", async () => {
    const startAgentSession = vi
      .fn()
      .mockRejectedValue(new ByokLeaseError("auth_mode_unresolved", "Authentication unavailable; retry shortly"));
    const { seams } = baseSeams(startAgentSession);

    const p = triggerHeadlessSync(USER_ID, REPO_URL, seams);
    await vi.runAllTimersAsync();
    await expect(p).resolves.toBe("failed");

    expect(startAgentSession).toHaveBeenCalledTimes(1);
  });

  test("the deterministic rule keys on the ByokLeaseError name: a look-alike error carrying reason=unbound is still retried", async () => {
    const lookAlike = Object.assign(new Error("Authentication unavailable; retry shortly"), { reason: "unbound" });
    const startAgentSession = vi.fn().mockRejectedValueOnce(lookAlike).mockResolvedValueOnce(undefined);
    const { seams } = baseSeams(startAgentSession);

    const p = triggerHeadlessSync(USER_ID, REPO_URL, seams);
    await vi.runAllTimersAsync();
    await expect(p).resolves.toBe("started");

    expect(startAgentSession).toHaveBeenCalledTimes(2);
  });

  test.each(["read_failed", "resolver_failed"] as const)(
    "a transient unresolved-mode reason (%s) is still retried with backoff, keyed on the cause and not on the message",
    async (reason) => {
      // A message that differs from the lease retry message: only the explicit cause check can make this retryable.
      const startAgentSession = vi
        .fn()
        .mockRejectedValueOnce(new ByokLeaseError("auth_mode_unavailable", "something else entirely", reason))
        .mockResolvedValueOnce(undefined);
      const { seams } = baseSeams(startAgentSession);

      const p = triggerHeadlessSync(USER_ID, REPO_URL, seams);
      await vi.runAllTimersAsync();
      await expect(p).resolves.toBe("started");

      expect(startAgentSession).toHaveBeenCalledTimes(2);
    },
  );
});
