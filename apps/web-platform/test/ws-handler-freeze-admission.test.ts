// Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) —
// behavioural tests for ws-handler.ts fail-closed freeze & routing admission:
//   1. `applyInboundSessionRoute` (post-auth placement):
//      - `resolveSessionRoute` throwing -> closes WS with WS_CLOSE_CODES.ROUTING_UNAVAILABLE
//        + WARN log + reportSilentFallback (NEVER falls back to local/cold)
//      - `owner-unresolved` -> closes WS with WS_CLOSE_CODES.ROUTING_UNAVAILABLE + WARN log
//      - `routing-unavailable` (`lease-read-error` / `host-ip-unresolved`) -> closes WS with
//        WS_CLOSE_CODES.ROUTING_UNAVAILABLE + WARN log
//      - `local` -> proceeds (does not close)
//   2. `handleMessage` pending first-message branch:
//      - acquires `trackSessionStart()` strictly BEFORE `newAgentSessionsRefused({ userId })`
//        and releases in `finally` on refusal, dispatch handoff, or error
//      - logs refusal at WARN (never info) with zero raw userId
//   3. `abortActiveSessionUnlessPaused`:
//      - logs skip at WARN (never info)
//      - fails CLOSED (does NOT abort in-flight session) when `newAgentSessionsRefused` throws,
//        logging WARN + `warnSilentFallback`.

import { describe, it, expect, vi, beforeEach } from "vitest";
import { WebSocket } from "ws";
import { WS_CLOSE_CODES } from "@/lib/types";
import type { SessionRouteDecision } from "@/server/session-router";

const {
  mockResolveSessionRoute,
  mockProxyClientToOwner,
  mockNewAgentSessionsRefused,
  mockReportSilentFallback,
  mockWarnSilentFallback,
  mockLogInfo,
  mockLogWarn,
  mockLogError,
  mockAbortSession,
  mockRpc,
  mockInsert,
} = vi.hoisted(() => ({
  mockResolveSessionRoute: vi.fn<() => Promise<SessionRouteDecision>>(),
  mockProxyClientToOwner: vi.fn(),
  mockNewAgentSessionsRefused: vi.fn(),
  mockReportSilentFallback: vi.fn(),
  mockWarnSilentFallback: vi.fn(),
  mockLogInfo: vi.fn(),
  mockLogWarn: vi.fn(),
  mockLogError: vi.fn(),
  mockAbortSession: vi.fn(),
  mockInsert: vi.fn().mockResolvedValue({ error: null }),
  mockRpc: vi.fn(() =>
    Promise.resolve({ data: [{ status: "ok", active_count: 1, effective_cap: 2 }], error: null }),
  ),
}));

vi.mock("@/lib/legal/tc-version", () => ({
  TC_VERSION: "1.0.0",
  TC_DOCUMENT_SHA: "79b2d2c00136cfcd1e61cb7ee9654aeb2b80cf21f2b2d33d1f063f10948d9300",
}));

vi.mock("@/server/session-router", () => ({
  resolveSessionRoute: mockResolveSessionRoute,
}));

vi.mock("@/server/session-proxy", () => ({
  proxyClientToOwner: mockProxyClientToOwner,
}));

vi.mock("@/server/quiet-window", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/quiet-window")>();
  return {
    ...actual,
    newAgentSessionsRefused: mockNewAgentSessionsRefused,
  };
});

vi.mock("@/server/observability", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/observability")>();
  return {
    ...actual,
    reportSilentFallback: mockReportSilentFallback,
    warnSilentFallback: mockWarnSilentFallback,
  };
});

vi.mock("@/server/logger", () => ({
  default: { info: mockLogInfo, warn: mockLogWarn, error: mockLogError, debug: vi.fn() },
  createChildLogger: () => ({
    info: mockLogInfo,
    warn: mockLogWarn,
    error: mockLogError,
    debug: vi.fn(),
  }),
}));

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({
    from: (table: string) => {
      if (table === "users") {
        const chain = {
          select: vi.fn(() => chain),
          eq: vi.fn(() => chain),
          maybeSingle: vi.fn(async () => ({ data: { repo_url: "https://github.com/acme/repo" }, error: null })),
          single: vi.fn(async () => ({ data: { tc_accepted_version: "1.0.0", repo_url: "https://github.com/acme/repo" }, error: null })),
        };
        return chain;
      }
      const eqChain: Record<string, unknown> = {};
      eqChain.eq = vi.fn(() => eqChain);
      eqChain.single = vi.fn(async () => ({ data: { id: "conv-1", status: "active" }, error: null }));
      return {
        insert: mockInsert,
        update: vi.fn(() => ({ eq: vi.fn().mockResolvedValue({ error: null }) })),
        select: vi.fn(() => eqChain),
      };
    },
    auth: { getUser: vi.fn().mockResolvedValue({ data: { user: { id: "user-1" } }, error: null }) },
    rpc: mockRpc,
  }),
}));

vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({
    from: () => {
      const chain: Record<string, unknown> = {
        select: vi.fn(() => chain),
        eq: vi.fn(() => chain),
        insert: mockInsert,
        maybeSingle: vi.fn(async () => ({ data: { id: "user-1", repo_url: "https://github.com/acme/repo" }, error: null })),
        single: vi.fn(async () => ({ data: { id: "conv-1", status: "active" }, error: null })),
      };
      return chain;
    },
    rpc: mockRpc,
  })),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));

vi.mock("@/server/agent-runner", () => ({
  startAgentSession: vi.fn().mockResolvedValue(undefined),
  sendUserMessage: vi.fn().mockResolvedValue(undefined),
  resolveReviewGate: vi.fn().mockResolvedValue(undefined),
  abortSession: mockAbortSession,
}));

vi.mock("@/server/conversation-writer", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/conversation-writer")>();
  return { ...actual, updateConversationFor: vi.fn().mockResolvedValue({ ok: true }) };
});

vi.mock("@sentry/nextjs", () => ({
  captureException: vi.fn(),
  captureMessage: vi.fn(),
  addBreadcrumb: vi.fn(),
}));

vi.mock("@/server/error-sanitizer", () => ({
  sanitizeErrorForClient: (err: Error) => err.message,
}));

vi.mock("@/server/agent-session-registry", async (importOriginal) => {
  const actual = await importOriginal<Record<string, unknown>>();
  return {
    ...actual,
    getUserWorkspace: vi.fn(() => "ws-1"),
    resolveUserWorkspaceBinding: vi.fn(async () => "ws-1"),
    clearUserWorkspace: vi.fn(),
  };
});

import {
  applyInboundSessionRoute,
  handleMessage,
  sessions,
  type ClientSession,
} from "@/server/ws-handler";
import {
  QUIET_WINDOW_MESSAGE,
  inFlightStartCount,
  __resetQuietWindowCountersForTests,
} from "@/server/quiet-window";

function createFakeWs() {
  const sent: unknown[] = [];
  const close = vi.fn();
  const ws = {
    readyState: WebSocket.OPEN,
    send: (data: string) => sent.push(JSON.parse(data)),
    ping: vi.fn(),
    close,
  } as unknown as WebSocket;
  return { ws, sent, close };
}

beforeEach(() => {
  vi.clearAllMocks();
  sessions.clear();
  __resetQuietWindowCountersForTests();
  mockNewAgentSessionsRefused.mockResolvedValue(false);
});

describe("ws-handler applyInboundSessionRoute — fail-closed routing (Ref #14081)", () => {
  it("resolveSessionRoute throwing closes WS with ROUTING_UNAVAILABLE (NEVER falls back to local/cold)", async () => {
    const { ws, close } = createFakeWs();
    mockResolveSessionRoute.mockRejectedValue(new Error("supabase exploded"));
    const onTeardown = vi.fn();

    const outcome = await applyInboundSessionRoute({
      ws,
      userId: "user-1",
      workspaceId: "ws-1",
      myHostId: "web-1",
      onTeardown,
    });

    expect(outcome).toBe("handled");
    expect(close).toHaveBeenCalledWith(
      WS_CLOSE_CODES.ROUTING_UNAVAILABLE,
      "session routing unavailable",
    );
    expect(onTeardown).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockLogWarn).toHaveBeenCalledWith(
      expect.objectContaining({ feature: "ws-handler", op: "resolveSessionRoute.error" }),
      expect.any(String),
    );
    expect(mockProxyClientToOwner).not.toHaveBeenCalled();
  });

  it("owner-unresolved closes WS with ROUTING_UNAVAILABLE and logs WARN", async () => {
    const { ws, close } = createFakeWs();
    mockResolveSessionRoute.mockResolvedValue({
      decision: "owner-unresolved",
      ownerHostId: "web-2",
    });
    const onTeardown = vi.fn();

    const outcome = await applyInboundSessionRoute({
      ws,
      userId: "user-1",
      workspaceId: "ws-1",
      myHostId: "web-1",
      onTeardown,
    });

    expect(outcome).toBe("handled");
    expect(close).toHaveBeenCalledWith(
      WS_CLOSE_CODES.ROUTING_UNAVAILABLE,
      "session owner unreachable",
    );
    expect(onTeardown).toHaveBeenCalledTimes(1);
    expect(mockLogWarn).toHaveBeenCalledWith(
      expect.objectContaining({
        feature: "ws-handler",
        op: "resolveSessionRoute.owner-unresolved",
        ownerHostId: "web-2",
      }),
      expect.any(String),
    );
  });

  it.each([
    { decision: "routing-unavailable" as const, reason: "lease-read-error" as const },
    {
      decision: "routing-unavailable" as const,
      reason: "host-ip-unresolved" as const,
      ownerHostId: "web-2",
    },
  ])(
    "routing-unavailable ($reason) closes WS with ROUTING_UNAVAILABLE and logs WARN",
    async (decision) => {
      const { ws, close } = createFakeWs();
      mockResolveSessionRoute.mockResolvedValue(decision);
      const onTeardown = vi.fn();

      const outcome = await applyInboundSessionRoute({
        ws,
        userId: "user-1",
        workspaceId: "ws-1",
        myHostId: "web-1",
        onTeardown,
      });

      expect(outcome).toBe("handled");
      expect(close).toHaveBeenCalledWith(
        WS_CLOSE_CODES.ROUTING_UNAVAILABLE,
        "session routing unavailable",
      );
      expect(onTeardown).toHaveBeenCalledTimes(1);
      expect(mockLogWarn).toHaveBeenCalledWith(
        expect.objectContaining({
          feature: "ws-handler",
          op: "resolveSessionRoute.routing-unavailable",
          reason: decision.reason,
        }),
        expect.any(String),
      );
    },
  );

  it("owner-unresolved classifies raw unrecognized ownerHostId to 'unrecognized' in WARN log (CLO M6)", async () => {
    const { ws, close } = createFakeWs();
    mockResolveSessionRoute.mockResolvedValue({
      decision: "owner-unresolved",
      ownerHostId: "00000000-0000-4000-8000-000000009999",
    });
    const onTeardown = vi.fn();

    const outcome = await applyInboundSessionRoute({
      ws,
      userId: "user-1",
      workspaceId: "ws-1",
      myHostId: "web-1",
      onTeardown,
    });

    expect(outcome).toBe("handled");
    expect(close).toHaveBeenCalledWith(
      WS_CLOSE_CODES.ROUTING_UNAVAILABLE,
      "session owner unreachable",
    );
    expect(onTeardown).toHaveBeenCalledTimes(1);
    expect(mockLogWarn).toHaveBeenCalledWith(
      expect.objectContaining({
        feature: "ws-handler",
        op: "resolveSessionRoute.owner-unresolved",
        ownerHostId: "unrecognized",
      }),
      expect.any(String),
    );
    expect(JSON.stringify(mockLogWarn.mock.calls)).not.toContain("00000000-0000-4000-8000-000000009999");
  });

  it("proxy decision tears down local state, delegates to proxyClientToOwner without closing ws, and catches proxy rejection fail-closed", async () => {
    const { ws, close } = createFakeWs();
    mockResolveSessionRoute.mockResolvedValue({
      decision: "proxy",
      ownerHostId: "web-2",
      ownerAddress: "10.0.1.11",
    });
    mockProxyClientToOwner.mockRejectedValueOnce(new Error("tls dial failed"));
    const onTeardown = vi.fn();

    const outcome = await applyInboundSessionRoute({
      ws,
      userId: "user-1",
      workspaceId: "ws-1",
      myHostId: "web-1",
      onTeardown,
    });
    await Promise.resolve();
    await Promise.resolve();

    expect(outcome).toBe("handled");
    expect(onTeardown).toHaveBeenCalledTimes(1);
    expect(mockProxyClientToOwner).toHaveBeenCalledWith({
      clientWs: ws,
      ownerAddress: "10.0.1.11",
      userId: "user-1",
      workspaceId: "ws-1",
    });
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.any(Error),
      expect.objectContaining({ feature: "ws-handler", op: "proxyClientToOwner" }),
    );
    expect(close).toHaveBeenCalledWith(
      WS_CLOSE_CODES.ROUTING_UNAVAILABLE,
      "owner connection error",
    );
  });

  it("resolveHostId() throwing without explicit myHostId closes fail-closed with ROUTING_UNAVAILABLE", async () => {
    const origEnv = process.env;
    process.env = { ...origEnv, NODE_ENV: "production" };
    delete process.env.SOLEUR_HOST_KEY;
    delete process.env.SOLEUR_HOST_ID;
    delete process.env.SOLEUR_HOST_ROSTER;
    delete process.env.SOLEUR_HOST_PRIVATE_IP;
    try {
      const { ws, close } = createFakeWs();
      const onTeardown = vi.fn();

      const outcome = await applyInboundSessionRoute({
        ws,
        userId: "user-1",
        workspaceId: "ws-1",
        onTeardown,
      });

      expect(outcome).toBe("handled");
      expect(onTeardown).toHaveBeenCalledTimes(1);
      expect(close).toHaveBeenCalledWith(
        WS_CLOSE_CODES.ROUTING_UNAVAILABLE,
        "session routing unavailable",
      );
      expect(mockResolveSessionRoute).not.toHaveBeenCalled();
    } finally {
      process.env = origEnv;
    }
  });

  it("local decision returns serve-local without closing WS", async () => {
    const { ws, close } = createFakeWs();
    mockResolveSessionRoute.mockResolvedValue({ decision: "local", reason: "cold" });

    const outcome = await applyInboundSessionRoute({
      ws,
      userId: "user-1",
      workspaceId: "ws-1",
      myHostId: "web-1",
      onTeardown: vi.fn(),
    });

    expect(outcome).toBe("serve-local");
    expect(close).not.toHaveBeenCalled();
  });
});

describe("ws-handler handleMessage — first-message tracking & WARN refusal + supersede fail-closed", () => {
  it("pending first message registers trackSessionStart BEFORE gate, releases in finally, and logs WARN with hashed userId on refusal", async () => {
    let seenDuringGate = -1;
    mockNewAgentSessionsRefused.mockImplementation(async () => {
      seenDuringGate = inFlightStartCount();
      return true;
    });
    const { ws, sent } = createFakeWs();
    const session: ClientSession = {
      ws,
      lastActivity: Date.now(),
      pending: {
        id: "00000000-0000-4000-8000-0000000000c1",
        leaderId: "cto",
        routing: { kind: "legacy" },
      } as ClientSession["pending"],
    };
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({ type: "chat", content: "hello" }));

    expect(seenDuringGate).toBeGreaterThanOrEqual(1);
    expect(inFlightStartCount()).toBe(0);
    expect(sent).toContainEqual({ type: "error", message: QUIET_WINDOW_MESSAGE });
    expect(mockLogWarn).toHaveBeenCalledWith(
      expect.objectContaining({
        feature: "quiet-window",
        op: "refuse-first-message",
        userIdHash: expect.any(String),
      }),
      expect.any(String),
    );
    expect(JSON.stringify(mockLogWarn.mock.calls)).not.toContain('"user-1"');
    expect(
      mockLogInfo.mock.calls.filter(
        ([obj]) => (obj as { feature?: string } | null)?.feature === "quiet-window",
      ),
    ).toHaveLength(0);
    expect(mockInsert).not.toHaveBeenCalled();
  });

  it("pending first message tracks inFlightStartCount across createConversation error and releases in finally", async () => {
    let seenDuringInsert = -1;
    mockInsert.mockImplementationOnce(async () => {
      seenDuringInsert = inFlightStartCount();
      return { error: { message: "db error" } };
    });
    const { ws } = createFakeWs();
    const session: ClientSession = {
      ws,
      lastActivity: Date.now(),
      pending: {
        id: "00000000-0000-4000-8000-0000000000c2",
        leaderId: "cto",
        routing: { kind: "legacy" },
      } as ClientSession["pending"],
    };
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({ type: "chat", content: "hello" }));

    expect(seenDuringInsert).toBeGreaterThanOrEqual(1);
    expect(inFlightStartCount()).toBe(0);
  });

  it("abortActiveSessionUnlessPaused: paused=true preserves live session, sends QUIET_WINDOW_MESSAGE without acquireSlot, and logs WARN", async () => {
    mockNewAgentSessionsRefused.mockResolvedValue(true);
    const { ws, sent } = createFakeWs();
    const session: ClientSession = {
      ws,
      lastActivity: Date.now(),
      conversationId: "conv-live",
    };
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({ type: "start_session", leaderId: "cto" }));

    expect(mockAbortSession).not.toHaveBeenCalled();
    expect(sent).toContainEqual({ type: "error", message: QUIET_WINDOW_MESSAGE });
    expect(mockLogWarn).toHaveBeenCalledWith(
      expect.objectContaining({
        feature: "quiet-window",
        op: "skip-supersede-abort",
        userIdHash: expect.any(String),
      }),
      expect.any(String),
    );
    expect(
      mockLogInfo.mock.calls.filter(
        ([obj]) => (obj as { feature?: string } | null)?.feature === "quiet-window",
      ),
    ).toHaveLength(0);
  });

  it("abortActiveSessionUnlessPaused: paused=false aborts prior live session as normal", async () => {
    mockNewAgentSessionsRefused.mockResolvedValue(false);
    const { ws } = createFakeWs();
    const session: ClientSession = {
      ws,
      lastActivity: Date.now(),
      conversationId: "conv-live",
    };
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({ type: "start_session", leaderId: "cto" }));

    expect(mockAbortSession).toHaveBeenCalledWith("user-1", "conv-live", "superseded");
  });

  it("abortActiveSessionUnlessPaused: throwing gate fails CLOSED (does NOT abort live session) and logs WARN", async () => {
    mockNewAgentSessionsRefused.mockRejectedValue(new Error("gate boom"));
    const { ws, sent } = createFakeWs();
    const session: ClientSession = {
      ws,
      lastActivity: Date.now(),
      conversationId: "conv-live",
    };
    sessions.set("user-1", session);

    await handleMessage("user-1", JSON.stringify({ type: "start_session", leaderId: "cto" }));

    expect(mockAbortSession).not.toHaveBeenCalled();
    expect(sent).toContainEqual({ type: "error", message: QUIET_WINDOW_MESSAGE });
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(
      expect.any(Error),
      expect.objectContaining({ feature: "quiet-window", op: "skip-supersede-abort-error" }),
    );
    expect(mockLogWarn).toHaveBeenCalledWith(
      expect.objectContaining({ feature: "quiet-window", op: "skip-supersede-abort-error" }),
      expect.any(String),
    );
  });
});
