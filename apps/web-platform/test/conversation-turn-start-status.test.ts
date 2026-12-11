/**
 * RED tests — conversation `status` must flip to `active` when a user turn
 * starts on an existing conversation (the rail-live-status bug, PR #9270).
 *
 * Verified inventory: `conversations.status` is written `'active'` only at
 * row INSERT and by permission-callback gate resolution. A follow-up `chat`
 * message on an existing `completed`/`waiting_for_user` conversation flips
 * nothing — the row keeps its terminal value for the whole run, so the
 * conversations rail renders a stale badge until remount.
 *
 * Contract (plan 2026-09-30-fix-conversations-rail-live-status-plan.md):
 *   1. `dispatchSoleurGo` (cc/Concierge path) writes `{ status: "active" }`
 *      via `updateConversationFor` immediately before `runner.dispatch` —
 *      NOT in the earlier ownership write, so a setup throw (tenant mint,
 *      workspace_id read, message INSERT) can never leave a falsely-active
 *      row that the fresh session heartbeat hides from the stuck-active
 *      reaper.
 *   2. A `runner.dispatch` throw lands a guarded revert:
 *      `{ status: "failed" }` + `onlyIfStatusIn: ["active"]` +
 *      `expectMatch: false` — mirrors legacy
 *      `updateConversationStatusIfActive` (#3463); never stomps a row a
 *      concurrent writer already moved on.
 *   3. `sendUserMessage` (legacy path) writes `{ status: "active",
 *      last_active }` via `updateConversationFor` after its ownership probe
 *      and after message/attachment persistence, immediately before session
 *      dispatch — same narrow-window contract as the cc flip.
 *   4. `resume_session` / socket bind writes nothing (viewing is not a turn).
 */
process.env.NEXT_PUBLIC_SUPABASE_URL = "https://test.supabase.co";
process.env.SUPABASE_SERVICE_ROLE_KEY = "test-service-role-key";

import { describe, it, expect, vi, beforeEach } from "vitest";

// ---------------------------------------------------------------------------
// Hoisted mocks
// ---------------------------------------------------------------------------

const {
  mockUpdateConversationFor,
  mockQuery,
  mockFrom,
  mockRpc,
  mockMessagesInsert,
  mockReportSilentFallback,
  mockMirrorP0Deduped,
  mockLogInfo,
  mockSendToClient,
} = vi.hoisted(() => ({
  mockUpdateConversationFor: vi.fn().mockResolvedValue({ ok: true }),
  mockQuery: vi.fn(),
  mockFrom: vi.fn(),
  mockRpc: vi.fn(),
  mockMessagesInsert: vi.fn().mockResolvedValue({ error: null }),
  mockReportSilentFallback: vi.fn(),
  mockMirrorP0Deduped: vi.fn(),
  mockLogInfo: vi.fn(),
  mockSendToClient: vi.fn(() => true),
}));

// --- shared: the sanctioned conversations-write wrapper ---------------------
vi.mock("@/server/conversation-writer", async () => {
  const actual = await vi.importActual<
    typeof import("@/server/conversation-writer")
  >("@/server/conversation-writer");
  return {
    ...actual,
    updateConversationFor: mockUpdateConversationFor,
  };
});

// --- shared: tenant client (serves BOTH agent-runner and cc-dispatcher) -----
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({ from: mockFrom, rpc: mockRpc })),
  mintFounderJwt: vi.fn(),
  getMyRevocationStatus: vi.fn(async () => null),
  RuntimeAuthError: class RuntimeAuthError extends Error {
    public readonly cause: string;
    constructor(cause: string, message: string) {
      super(message);
      this.cause = cause;
      this.name = "RuntimeAuthError";
    }
  },
}));

// --- shared: observability (cc-dispatcher mirror + agent-runner fallback) ----
vi.mock("@/server/observability", async () => {
  const { observabilityFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return observabilityFactory({
    mockReportSilentFallback,
    mockMirrorP0Deduped,
    withTtlDedupWrapper: true,
  });
});

vi.mock("@/server/logger", () => ({
  default: { info: mockLogInfo, error: vi.fn(), warn: vi.fn(), debug: vi.fn() },
  createChildLogger: () => ({
    info: mockLogInfo,
    warn: vi.fn(),
    error: vi.fn(),
    debug: vi.fn(),
  }),
}));

vi.mock("@sentry/nextjs", () => ({
  addBreadcrumb: vi.fn(),
  captureMessage: vi.fn(),
  captureException: vi.fn(),
}));

// --- cc-dispatcher's own dep surface (repo-gate harness shape) --------------
vi.mock("@/server/cost-writer", () => ({ persistTurnCost: vi.fn() }));
vi.mock("@/server/kb-document-resolver", async () => {
  const actual = await vi.importActual<
    typeof import("@/server/kb-document-resolver")
  >("@/server/kb-document-resolver");
  return {
    ...actual,
    fetchUserWorkspacePath: vi.fn().mockResolvedValue("/tmp/ws-turn-status"),
  };
});
vi.mock("@/lib/supabase/service", () => ({
  serverUrl: () => "https://test.supabase.co",
  createServiceClient: () => ({
    from: (table: string) => {
      if (table === "messages") return { insert: mockMessagesInsert };
      if (table === "conversations") {
        return {
          select: () => ({
            eq: () => ({
              single: async () => ({ data: { workspace_id: "ws-test" }, error: null }),
            }),
          }),
        };
      }
      throw new Error(`unexpected service table: ${table}`);
    },
    storage: { from: () => ({ download: vi.fn() }) },
  }),
}));
vi.mock("@/server/cc-reprovision", () => ({
  reprovisionWorkspaceOnDispatch: vi.fn().mockResolvedValue("ok"),
}));

// --- agent-runner's dep surface (result-branch harness shape) ---------------
vi.mock("@anthropic-ai/claude-agent-sdk", () => ({
  query: mockQuery,
  getSessionMessages: vi.fn(async () => []),
  tool: vi.fn(),
  createSdkMcpServer: vi.fn(() => ({
    type: "sdk",
    name: "test",
    instance: { tools: [] },
  })),
}));
vi.mock("@supabase/supabase-js", () => ({
  createClient: vi.fn(() => ({ from: mockFrom, rpc: mockRpc })),
}));
vi.mock("../server/ws-handler", () => ({ sendToClient: mockSendToClient }));
vi.mock("../server/byok", () => ({
  decryptKey: vi.fn(() => Buffer.from("sk-test-key")),
  decryptKeyLegacy: vi.fn(() => Buffer.from("sk-test-key")),
  encryptKey: vi.fn(),
  zeroize: vi.fn(),
}));
vi.mock("../server/error-sanitizer", () => ({
  sanitizeErrorForClient: vi.fn(() => "error"),
}));
vi.mock("../server/sandbox", () => ({ isPathInWorkspace: vi.fn(() => true) }));
vi.mock("../server/tool-path-checker", () => ({
  UNVERIFIED_PARAM_TOOLS: [],
  extractToolPath: vi.fn(),
  isFileTool: vi.fn(() => false),
  isSafeTool: vi.fn(() => false),
}));
vi.mock("../server/agent-env", async () => {
  // feat-open-web-egress (#9534): keep the REAL exports —
  // agent-runner-sandbox-config derives the web-egress deny census
  // from ALLOWED_SERVICE_ENV_VARS at module init; a bare stub drops
  // it and crashes every transitive importer.
  const actual =
    await vi.importActual<typeof import("../server/agent-env")>("../server/agent-env");
  return { ...actual, buildAgentEnv: vi.fn(() => ({})) };
});
// feat-open-web-egress (#9534): entitlement read + forwarder lifecycle —
// default off; the factory must resolve the module (mocked) on every
// dispatch even when the grant is false.
vi.mock("@/server/resolve-web-egress", () => ({
  resolveWebEgress: vi.fn(async () => false),
  resolveWebEgressStrict: vi.fn(async () => false),
}));
vi.mock("@/server/egress-forwarder", () => ({
  markEgressRevoked: vi.fn(),
  EgressRevokedError: class extends Error {},
  egressRevocationEpoch: () => 0,
  isEgressRevoked: () => false,
  spawnEgressForwarder: vi.fn(),
  teardownEgressForwarder: vi.fn(),
  reapOrphanEgressForwarders: vi.fn(),
  hasEgressForwarder: vi.fn(() => false),
  egressForwarderWorkspaceId: vi.fn(() => undefined),
}));

vi.mock("../server/sandbox-hook", () => ({
  createSandboxHook: vi.fn(() => vi.fn()),
}));
vi.mock("../server/review-gate", () => ({
  abortableReviewGate: vi.fn(),
  validateSelection: vi.fn(),
  extractReviewGateInput: vi.fn(),
  buildReviewGateResponse: vi.fn(),
  MAX_SELECTION_LENGTH: 200,
  REVIEW_GATE_TIMEOUT_MS: 300_000,
}));
vi.mock("../server/domain-leaders", () => ({
  ROUTABLE_DOMAIN_LEADERS: [
    { id: "cpo", name: "CPO", title: "Chief Product Officer", description: "Product" },
  ],
  DOMAIN_LEADERS: [
    { id: "cpo", name: "CPO", title: "Chief Product Officer", description: "Product" },
  ],
}));
vi.mock("../server/domain-router", () => ({ routeMessage: vi.fn() }));
vi.mock("../server/byok-resolver", () => ({
  resolveKeyOwnerThenLease: vi.fn(
    async (
      _a: unknown,
      _b: unknown,
      cb: (lease: {
        getRestApiKey: () => string;
        getAgentCredential: () => Promise<{ value: string; scheme: "api_key" }>;
      }) => unknown,
    ) =>
      cb({
        getRestApiKey: () => "sk-test",
        getAgentCredential: async () => ({ value: "sk-test", scheme: "api_key" }),
      }),
  ),
}));
vi.mock("../server/session-sync", () => ({
  syncPull: vi.fn(async () => ({ heldFiles: 0, onRecovered: 0, pullReason: null, checkedAt: null })),
  syncPush: vi.fn(),
}));
vi.mock("../server/github-app", () => ({ createPullRequest: vi.fn() }));
vi.mock("../server/vision-helpers", () => ({
  tryCreateVision: vi.fn(),
  buildVisionEnhancementPrompt: vi.fn(),
}));
vi.mock("../server/providers", () => ({
  PROVIDER_CONFIG: {},
  EXCLUDED_FROM_SERVICES_UI: [],
}));
vi.mock("../server/concurrency", () => ({
  SLOT_STALENESS_THRESHOLD_SECONDS: 240,
  SLOT_HEARTBEAT_INTERVAL_MS: 60_000,
  releaseSlot: vi.fn(),
  acquireSlot: vi.fn(),
  touchSlot: vi.fn(),
  emitConcurrencyCapHit: vi.fn(),
}));

import {
  dispatchSoleurGo,
  __setCcRunnerForTests,
  __resetDispatcherForTests,
} from "@/server/cc-dispatcher";
import {
  egressForwarderWorkspaceId,
  teardownEgressForwarder,
} from "@/server/egress-forwarder";
import { resolveWebEgressStrict } from "@/server/resolve-web-egress";
import { sendUserMessage } from "../server/agent-runner";
import { createSupabaseMockImpl } from "./helpers/agent-runner-mocks";

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function stubRunner(opts: { throw?: unknown; activeQuery?: boolean } = {}) {
  return {
    dispatch: vi.fn(async () => {
      if (opts.throw) throw opts.throw;
    }),
    hasActiveQuery: () => opts.activeQuery ?? false,
    activeQueriesSize: () => 0,
    reapIdle: () => 0,
    closeConversation: () => {},
    respondToToolUse: () => false,
    notifyAwaitingUser: () => {},
    // biome-ignore lint/suspicious/noExplicitAny: minimal stub
  } as any;
}

function updateCalls() {
  return mockUpdateConversationFor.mock.calls.map(([userId, convId, patch, options]) => ({
    userId: userId as string,
    convId: convId as string,
    patch: patch as Record<string, unknown>,
    options: (options ?? {}) as Record<string, unknown>,
  }));
}

function callsWithStatus(status: string) {
  return updateCalls().filter((c) => c.patch.status === status);
}

function ccDispatchArgs(overrides: Record<string, unknown> = {}) {
  return {
    persona: "command_center" as const,
    userId: "u-turn-status",
    conversationId: "conv-existing",
    userMessage: "hi",
    currentRouting: { kind: "soleur_go_pending" as const },
    sendToClient: vi.fn().mockReturnValue(true),
    persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    ...overrides,
  };
}

beforeEach(() => {
  vi.clearAllMocks();
  __resetDispatcherForTests();
  mockUpdateConversationFor.mockResolvedValue({ ok: true });
  mockMessagesInsert.mockResolvedValue({ error: null });
  // sendUserMessage's tenant from-chain: conversations select (probe),
  // messages insert, messages select (history) — the shared helper shape.
  createSupabaseMockImpl(mockFrom, { mockMessagesInsert });
  // Detached startAgentSession sees an empty SDK stream — resolves quietly.
  mockQuery.mockReturnValue({
    async *[Symbol.asyncIterator]() {},
    next: vi.fn(),
    return: vi.fn(),
    throw: vi.fn(),
  });
});

// ---------------------------------------------------------------------------
// cc/soleur-go path (the reported Concierge lineage)
// ---------------------------------------------------------------------------

describe("dispatchSoleurGo — turn-start status='active' write", () => {
  it("writes { status: 'active' } via updateConversationFor before runner.dispatch", async () => {
    __setCcRunnerForTests(stubRunner());
    await dispatchSoleurGo(ccDispatchArgs());

    const active = callsWithStatus("active");
    expect(active.length).toBeGreaterThanOrEqual(1);
    expect(active[0].convId).toBe("conv-existing");
    expect(active[0].userId).toBe("u-turn-status");
    // Guard shape pinned asymmetric-to-legacy: expectMatch:false keeps a
    // mid-setup-deleted row silent-success (no Sentry noise).
    expect(active[0].options.feature).toBe("cc-dispatcher");
    expect(active[0].options.op).toBe("turn-start-active");
    expect(active[0].options.expectMatch).toBe(false);
    // Success path: NO revert write (a hoisted-revert mutant fails here).
    expect(callsWithStatus("failed")).toHaveLength(0);
  });

  it("the 'active' write lands AFTER setup — a messages-INSERT failure never produces an 'active' write", async () => {
    // The narrow-window contract: the status flip sits immediately before
    // runner.dispatch so early setup throws (tenant mint, workspace_id read,
    // message INSERT) leave the row at its previous honest value rather than
    // a falsely-'active' one that a fresh session heartbeat hides from the
    // stuck-active reaper.
    mockMessagesInsert.mockResolvedValue({ error: { message: "insert boom" } });
    __setCcRunnerForTests(stubRunner());

    await expect(dispatchSoleurGo(ccDispatchArgs())).rejects.toThrow();

    expect(callsWithStatus("active")).toHaveLength(0);
    // And no revert either — nothing was flipped.
    expect(callsWithStatus("failed")).toHaveLength(0);
  });

  it("a runner.dispatch throw lands the guarded { status: 'failed' } revert", async () => {
    __setCcRunnerForTests(stubRunner({ throw: new Error("router exploded") }));
    await dispatchSoleurGo(ccDispatchArgs());

    expect(callsWithStatus("active")).toHaveLength(1);
    const failed = callsWithStatus("failed");
    expect(failed).toHaveLength(1);
    expect(failed[0].options.onlyIfStatusIn).toEqual(["active"]);
    expect(failed[0].options.expectMatch).toBe(false);
    expect(failed[0].convId).toBe("conv-existing");
  });

  it("skips the revert when a CONCURRENT live cc query owns the row's 'active' (provenance guard)", async () => {
    // ws-handler fires `chat` per frame without serialization — a parallel
    // dispatch can throw while a DIFFERENT turn's Query legitimately holds
    // the row at `active`. `hasActiveQuery` is the authoritative
    // discriminator: a rejected duplicate must not write `failed` onto the
    // running turn (review P-finding — a live slot could then be
    // force-released as orphaned by the ledger recovery).
    __setCcRunnerForTests(
      stubRunner({ throw: new Error("dup dispatch"), activeQuery: true }),
    );
    await dispatchSoleurGo(ccDispatchArgs());

    expect(callsWithStatus("active")).toHaveLength(1);
    expect(callsWithStatus("failed")).toHaveLength(0);
  });

  it("ownership/auth gate unchanged: the early write still carries last_active + expectMatch", async () => {
    __setCcRunnerForTests(stubRunner());
    await dispatchSoleurGo(ccDispatchArgs());

    const ownership = updateCalls().find(
      (c) => c.options.op === "verify-conversation-ownership",
    );
    expect(ownership).toBeDefined();
    expect(ownership!.patch.last_active).toBeDefined();
    expect(ownership!.options.expectMatch).toBe(true);
  });
});

// ---------------------------------------------------------------------------
// legacy path (sendUserMessage / startAgentSession lineage)
// ---------------------------------------------------------------------------

describe("dispatchSoleurGo — warm-path web-egress re-resolution (#9534)", () => {
  // The strict resolver distinguishes off-grant (teardown) from read-fault
  // (preserve): a Supabase blip must not kill a legitimately-entitled
  // session's forwarder — there is no mid-session re-spawn path.
  it("a definitive false tears the live forwarder down", async () => {
    __setCcRunnerForTests(stubRunner());
    vi.mocked(egressForwarderWorkspaceId).mockReturnValue("ws-entitled");
    vi.mocked(resolveWebEgressStrict).mockResolvedValue(false);
    await dispatchSoleurGo(ccDispatchArgs());
    await vi.waitFor(() =>
      expect(teardownEgressForwarder).toHaveBeenCalledWith("conv-existing", "web-off"),
    );
    // keyed on the FORWARDER's workspace, not the active one
    expect(resolveWebEgressStrict).toHaveBeenCalledWith(
      "u-turn-status",
      "ws-entitled",
    );
  });

  it("a resolver fault preserves the live forwarder (blip ≠ revocation)", async () => {
    __setCcRunnerForTests(stubRunner());
    vi.mocked(egressForwarderWorkspaceId).mockReturnValue("ws-entitled");
    vi.mocked(resolveWebEgressStrict).mockRejectedValue(
      new Error("PostgREST blip"),
    );
    await dispatchSoleurGo(ccDispatchArgs());
    // give the fire-and-forget chain a tick to settle
    await new Promise((r) => setTimeout(r, 50));
    // Any cause: the call now carries one (#11637 PR-3b2), so match on the conversation id alone.
    expect(vi.mocked(teardownEgressForwarder).mock.calls.filter(([c]) => c === "conv-existing")).toEqual([]);
  });

  it("no registered forwarder → no resolve call at all", async () => {
    __setCcRunnerForTests(stubRunner());
    vi.mocked(egressForwarderWorkspaceId).mockReturnValue(undefined);
    await dispatchSoleurGo(ccDispatchArgs());
    expect(resolveWebEgressStrict).not.toHaveBeenCalled();
  });
});

describe("sendUserMessage — turn-start status='active' write", () => {
  it("writes { status: 'active', last_active } via updateConversationFor on the turn-start path", async () => {
    await sendUserMessage("u-turn-status", "conv-existing", "hello");

    const active = callsWithStatus("active");
    expect(active.length).toBeGreaterThanOrEqual(1);
    const write = active[0];
    expect(write.convId).toBe("conv-existing");
    expect(write.userId).toBe("u-turn-status");
    expect(write.patch.last_active).toBeDefined();
    expect(write.options.feature).toBe("agent-runner");
    expect(write.options.op).toBe("turn-start-active");
    expect(write.options.expectMatch).toBe(true);
    // Success path: no 'failed' write leaks from the session result branch.
    expect(callsWithStatus("failed")).toHaveLength(0);
  });

  it("covers the tag-and-route branch (domain_leader: null) — the flip fires before the router early-return", async () => {
    // Without a null-leader case a mutant scoping the flip below the
    // `!conv.domain_leader` early `return` (~agent-runner.ts:3117) would
    // silently drop it for tag-and-route conversations and stay green.
    mockFrom.mockImplementation((table: string) => {
      if (table === "conversations") {
        const selectChain: Record<string, unknown> = {
          eq: vi.fn(),
          single: vi.fn(() => ({
            data: { domain_leader: null, session_id: null, workspace_id: "ws-test" },
            error: null,
          })),
        };
        (selectChain.eq as ReturnType<typeof vi.fn>).mockReturnValue(selectChain);
        return {
          select: vi.fn(() => selectChain),
          update: vi.fn(() => {
            const chain: Record<string, unknown> = {
              error: null,
              eq: vi.fn(),
              select: vi.fn(() => Promise.resolve({ data: [{ id: "mock" }], error: null })),
            };
            (chain.eq as ReturnType<typeof vi.fn>).mockReturnValue(chain);
            return chain;
          }),
        };
      }
      if (table === "messages") {
        return {
          insert: mockMessagesInsert,
          select: () => {
            const chain: Record<string, unknown> = {
              eq: () => chain,
              neq: () => chain,
              is: () => chain,
              in: () => chain,
              order: () => chain,
              limit: () => Promise.resolve({ data: [], error: null }),
              then: (resolve: (v: unknown) => void) =>
                resolve({ data: [], error: null }),
            };
            return chain;
          },
        };
      }
      return {
        select: () => ({
          eq: () => ({
            single: () => ({ data: null, error: null }),
            maybeSingle: () => ({ data: null, error: null }),
          }),
        }),
        update: () => ({ eq: () => ({ error: null }) }),
        insert: () => ({ error: null }),
      };
    });
    const { routeMessage } = await import("../server/domain-router");
    (routeMessage as ReturnType<typeof vi.fn>).mockResolvedValue({
      leaders: ["cpo"],
      source: "router",
    });

    await sendUserMessage("u-turn-status", "conv-existing", "hello");

    const active = callsWithStatus("active");
    expect(active.length).toBeGreaterThanOrEqual(1);
    expect(active[0].options.op).toBe("turn-start-active");
  });

  it("a user-message INSERT failure produces no 'active' write (narrow-window parity with the cc path)", async () => {
    // The flip sits after the messages INSERT + attachments, immediately
    // before session dispatch — an early persistence failure leaves the row
    // at its previous honest value, not a falsely-'active' one.
    mockMessagesInsert.mockResolvedValue({
      error: { message: "insert boom" },
    });

    await expect(
      sendUserMessage("u-turn-status", "conv-existing", "hello"),
    ).rejects.toThrow("Failed to save message");

    expect(callsWithStatus("active")).toHaveLength(0);
  });

  it("legacy agent-runner cold start excludes current messageId and mirrors cold-start-history-rebuild-failed with rawErr: null on DB error (#13389)", async () => {
    const seenNeq: Array<[string, unknown]> = [];
    mockFrom.mockImplementation((table: string) => {
      if (table === "conversations") {
        const selectChain: Record<string, unknown> = {
          eq: vi.fn(),
          single: vi.fn(() => ({
            data: { domain_leader: "cpo", session_id: null, workspace_id: "ws-test" },
            error: null,
          })),
        };
        (selectChain.eq as ReturnType<typeof vi.fn>).mockReturnValue(selectChain);
        return {
          select: vi.fn(() => selectChain),
          update: vi.fn(() => {
            const chain: Record<string, unknown> = {
              error: null,
              eq: vi.fn(),
              select: vi.fn(() => Promise.resolve({ data: [{ id: "mock" }], error: null })),
            };
            (chain.eq as ReturnType<typeof vi.fn>).mockReturnValue(chain);
            return chain;
          }),
        };
      }
      if (table === "messages") {
        return {
          insert: mockMessagesInsert,
          select: () => {
            const chain: Record<string, unknown> = {
              eq: () => chain,
              neq: (col: string, val: unknown) => {
                seenNeq.push([col, val]);
                return chain;
              },
              is: () => chain,
              in: () => chain,
              order: () => chain,
              limit: () =>
                Promise.resolve({
                  data: null,
                  error: { code: "57014", message: "query canceled" },
                }),
            };
            return chain;
          },
        };
      }
      return {
        select: () => ({
          eq: () => ({
            single: () => ({ data: null, error: null }),
            maybeSingle: () => ({ data: null, error: null }),
          }),
        }),
        update: () => ({ eq: () => ({ error: null }) }),
        insert: () => ({ error: null }),
      };
    });

    await sendUserMessage("u-turn-status", "conv-existing", "hello legacy");

    expect(seenNeq).toHaveLength(1);
    expect(seenNeq[0][0]).toBe("id");
    expect(typeof seenNeq[0][1]).toBe("string");
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "agent-runner",
        op: "cold-start-history-rebuild-failed",
        tags: { pg_code: "57014" },
      }),
    );
  });

  it("legacy agent-runner stale-resume fallback passes CAS onlyIfSessionId and mirrors stale-resume-history-rebuild-failed with rawErr: null (#13389)", async () => {
    const { resolveKeyOwnerThenLease } = await import("../server/byok-resolver");
    vi.mocked(resolveKeyOwnerThenLease).mockRejectedValueOnce(
      new Error("No conversation found with session ID: sess-legacy-dead"),
    );
    const baseFrom = vi.fn();
    createSupabaseMockImpl(baseFrom, { mockMessagesInsert });
    mockFrom.mockImplementation((table: string) => {
      if (table === "conversations") {
        const selectChain: Record<string, unknown> = {
          eq: vi.fn(),
          single: vi.fn(() => ({
            data: { domain_leader: "cpo", session_id: "sess-legacy-dead", workspace_id: "ws-test" },
            error: null,
          })),
        };
        (selectChain.eq as ReturnType<typeof vi.fn>).mockReturnValue(selectChain);
        return {
          select: vi.fn(() => selectChain),
          update: vi.fn(() => {
            const chain: Record<string, unknown> = {
              error: null,
              eq: vi.fn(),
              select: vi.fn(() => Promise.resolve({ data: [{ id: "mock" }], error: null })),
            };
            (chain.eq as ReturnType<typeof vi.fn>).mockReturnValue(chain);
            return chain;
          }),
        };
      }
      if (table === "messages") {
        return {
          insert: mockMessagesInsert,
          select: () => {
            const chain: Record<string, unknown> = {
              eq: () => chain,
              neq: () => chain,
              is: () => chain,
              in: () => chain,
              order: () => chain,
              limit: () =>
                Promise.resolve({
                  data: null,
                  error: { code: "42501", message: "rls denied" },
                }),
            };
            return chain;
          },
        };
      }
      return baseFrom(table);
    });

    await sendUserMessage("u-turn-status", "conv-existing", "retry legacy");
    await vi.waitFor(() =>
      expect(mockReportSilentFallback).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "agent-runner",
          op: "stale-resume-history-rebuild-failed",
          tags: { pg_code: "42501" },
        }),
      ),
    );
    expect(mockUpdateConversationFor).toHaveBeenCalledWith(
      "u-turn-status",
      "conv-existing",
      { session_id: null },
      expect.objectContaining({
        feature: "agent-runner",
        op: "clear-stale-session-id",
        onlyIfSessionId: "sess-legacy-dead",
      }),
    );
  });
});
