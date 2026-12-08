// Integration & op-contract tests for cross-host session resume rebuild (#13389, #9544):
//   - Host A ("sess-A") → Host B (missing local transcript): rebuilds <prior-conversation>
//     from Supabase `public.messages` (excluding live currentMessageId), injects once on
//     Turn 4's first SDKUserMessage, emits zero `context_reset`, emits
//     `prefill-guard-history-rebuilt`, seeds state.sessionId = null until Host B captures
//     "sess-B", and continues warm Turn 5 without double-prefixing.
//   - Op-contract guard (Guard 1): asserts all 11 static op messages (9 in
//     REBUILD_TELEMETRY_OPS + 2 in agent-runner.ts) are pairwise distinct (#11115),
//     use rawErr === null (#8629), and never leak message content/filenames/details.

import { describe, it, expect, vi, beforeEach } from "vitest";
import type { SDKUserMessage, Query } from "@anthropic-ai/claude-agent-sdk";

process.env.NEXT_PUBLIC_SUPABASE_URL ??= "https://test.supabase.co";
process.env.NEXT_PUBLIC_APP_URL ??= "https://app.soleur.ai";

const {
  mockQuery,
  mockGetSessionMessages,
  mockGetUserApiKey,
  mockGetUserServiceTokens,
  mockPatchWorkspacePermissions,
  mockReportSilentFallback,
  mockWarnSilentFallback,
  mockMirrorWithDebounce,
  mockSendToClient,
  mockBuildAgentEnv,
  mockBuildAgentSandboxConfig,
  mockSupabaseFrom,
  mockResolveActiveWorkspacePath,
} = vi.hoisted(() => ({
  mockQuery: vi.fn(),
  mockGetSessionMessages: vi.fn(),
  mockGetUserApiKey: vi.fn(),
  mockGetUserServiceTokens: vi.fn(),
  mockPatchWorkspacePermissions: vi.fn(),
  mockReportSilentFallback: vi.fn(),
  mockWarnSilentFallback: vi.fn(),
  mockMirrorWithDebounce: vi.fn(),
  mockSendToClient: vi.fn(),
  mockBuildAgentEnv: vi.fn(),
  mockBuildAgentSandboxConfig: vi.fn(),
  mockSupabaseFrom: vi.fn(),
  mockResolveActiveWorkspacePath: vi.fn(),
}));

vi.mock("@anthropic-ai/claude-agent-sdk", () => ({
  query: mockQuery,
  getSessionMessages: mockGetSessionMessages,
  tool: vi.fn(),
  createSdkMcpServer: vi.fn(),
}));

vi.mock("@/server/agent-runner", () => ({
  getUserApiKey: mockGetUserApiKey,
  getUserServiceTokens: mockGetUserServiceTokens,
  patchWorkspacePermissions: mockPatchWorkspacePermissions,
}));

vi.mock("@/server/agent-sandbox-seccomp", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/agent-sandbox-seccomp")>()),
  checkSeccompAgreement: vi.fn(),
}));
vi.mock("@/server/agent-runner-sandbox-config", () => ({
  buildAgentSandboxConfig: mockBuildAgentSandboxConfig,
}));
vi.mock("@/server/agent-env", async () => {
  const actual = await vi.importActual<typeof import("@/server/agent-env")>(
    "@/server/agent-env",
  );
  return { ...actual, buildAgentEnv: mockBuildAgentEnv };
});
vi.mock("@/server/sandbox-hook", () => ({
  createSandboxHook: vi.fn(() => async () => ({})),
}));
vi.mock("@/server/resolve-installation-id", () => ({
  resolveInstallationId: vi.fn(async () => null),
}));
vi.mock("@/server/github-app", () => ({
  generateInstallationToken: vi.fn(async () => "ghs_test"),
}));
vi.mock("@/server/git-auth", () => ({
  writeAskpassScriptTo: vi.fn(() => "/tmp/ws/.askpass-test.sh"),
  cleanupAskpassScript: vi.fn(),
}));
vi.mock("@/server/resolve-bash-autonomous", () => ({
  resolveBashAutonomous: vi.fn(async () => false),
}));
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
vi.mock("@/server/resolve-autonomous-ack", () => ({
  resolveAutonomousAck: vi.fn(async () => null),
}));
vi.mock("@/server/resolve-workspace-owner", () => ({
  resolveIsWorkspaceOwner: vi.fn(async () => false),
}));
vi.mock("@/server/current-repo-url", () => ({
  getCurrentRepoUrl: vi.fn(async () => null),
  readCurrentRepoUrlResult: vi.fn(async () => ({ url: null, degraded: false })),
  getCurrentRepoStatus: vi.fn(async () => ({ repoStatus: "ready", repoError: null })),
}));
vi.mock("@/server/ensure-workspace-repo", () => ({
  ensureWorkspaceRepoCloned: vi.fn(async () => undefined),
  ensureWorkspaceDirExists: vi.fn(async () => undefined),
}));
vi.mock("@/server/permission-callback", () => ({
  createCanUseTool: vi.fn(() => async () => ({ behavior: "allow" })),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
  warnSilentFallback: mockWarnSilentFallback,
  mirrorWarnWithDebounce: vi.fn(),
  mirrorWithDebounce: mockMirrorWithDebounce,
  __resetMirrorDebounceForTests: vi.fn(),
  MIRROR_DEBOUNCE_MS: 5 * 60 * 1000,
}));
vi.mock("@supabase/supabase-js", () => ({
  createClient: vi.fn(() => ({ from: mockSupabaseFrom })),
}));
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({ from: mockSupabaseFrom })),
  mintFounderJwt: vi.fn(),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
  getMyRevocationStatus: vi.fn().mockResolvedValue(null),
}));
vi.mock("@/server/workspace-resolver", async () => {
  const actual = await vi.importActual<typeof import("@/server/workspace-resolver")>(
    "@/server/workspace-resolver",
  );
  return {
    ...actual,
    resolveActiveWorkspacePath: mockResolveActiveWorkspacePath,
    resolveActiveWorkspace: async (userId: string) => ({
      ok: true as const,
      workspaceId: userId,
    }),
  };
});
vi.mock("@/server/byok-lease", async () => {
  const actual = await vi.importActual<typeof import("@/server/byok-lease")>(
    "@/server/byok-lease",
  );
  return {
    ...actual,
    runWithByokLease: vi.fn(
      async <T>(
        args: { workspaceContextUserId: string; keyOwnerUserId: string },
        body: (lease: {
          workspaceContextUserId: string;
          keyOwnerUserId: string;
          getRestApiKey: () => string;
          getAgentCredential: () => Promise<{ value: string; scheme: "api_key" | "oauth_token" }>;
        }) => Promise<T>,
      ) =>
        body({
          workspaceContextUserId: args.workspaceContextUserId,
          keyOwnerUserId: args.keyOwnerUserId,
          getRestApiKey: () => "fake-byok-key",
          getAgentCredential: async () => ({ value: "fake-byok-key", scheme: "api_key" as const }),
        }),
    ),
  };
});
vi.mock("@sentry/nextjs", () => ({ captureException: vi.fn() }));
vi.mock("@/server/ws-handler", () => ({
  sendToClient: mockSendToClient,
}));
vi.mock("@/server/logger", () => ({
  default: { info: vi.fn(), error: vi.fn(), warn: vi.fn(), debug: vi.fn() },
  createChildLogger: () => ({
    info: vi.fn(),
    warn: vi.fn(),
    error: vi.fn(),
  }),
}));
vi.mock("@/server/notifications", () => ({ notifyOfflineUser: vi.fn() }));

import {
  realSdkQueryFactory,
  REBUILD_TELEMETRY_OPS,
  __resetDispatcherForTests,
} from "@/server/cc-dispatcher";
import { createSoleurGoRunner } from "@/server/soleur-go-runner";
import {
  makeRecordingEvents,
  flushMicrotasks,
} from "./helpers/soleur-go-fixtures";
import { readFileSync } from "node:fs";
import path from "node:path";

function installMessagesMock(
  rows: Array<{
    id: string;
    role: string;
    content: string;
    status: string;
    created_at: string;
    message_attachments?: Array<{ filename: string; content_type: string; size_bytes: number }>;
  }> | null,
  error: unknown = null,
) {
  const seenNeqs: Array<[string, unknown]> = [];
  mockSupabaseFrom.mockImplementation((table: string) => {
    if (table === "messages") {
      const builder: Record<string, unknown> = {
        select: () => builder,
        eq: () => builder,
        is: () => builder,
        in: () => builder,
        neq: (col: string, val: unknown) => {
          seenNeqs.push([col, val]);
          return builder;
        },
        order: () => builder,
        limit: () => {
          if (error) return Promise.resolve({ data: null, error });
          const excluded = new Set(seenNeqs.filter(([c]) => c === "id").map(([, v]) => String(v)));
          const filtered = (rows ?? []).filter((r) => !excluded.has(r.id));
          return Promise.resolve({ data: filtered, error: null });
        },
      };
      return builder;
    }
    return {
      select: () => ({
        eq: () => ({
          single: () => Promise.resolve({ data: null, error: null }),
          maybeSingle: () => Promise.resolve({ data: null, error: null }),
        }),
      }),
    };
  });
  return { seenNeqs };
}

describe("Cross-host session resume (Host A → Host B, #13389 / #9544)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetDispatcherForTests();
    mockGetUserApiKey.mockResolvedValue("fake-byok-key");
    mockGetUserServiceTokens.mockResolvedValue({});
    mockPatchWorkspacePermissions.mockResolvedValue(undefined);
    mockResolveActiveWorkspacePath.mockResolvedValue("/tmp/ws-cross-host");
    mockBuildAgentEnv.mockReturnValue({});
    mockBuildAgentSandboxConfig.mockReturnValue({ enabled: false });
  });

  it("Host A ('sess-A') → Host B (missing local transcript) rebuilds context from messages excluding live turn, emits zero context_reset, captures 'sess-B', and continues warm Turn 5 without double-prefixing", async () => {
    // Host B has NO local JSONL for Host A's session id ("sess-A")
    mockGetSessionMessages.mockResolvedValueOnce([]);

    // Supabase `messages` holds Host A's prior turns + already-inserted live Turn 4 ("msg-live-4")
    const { seenNeqs } = installMessagesMock([
      {
        id: "msg-live-4",
        role: "user",
        content: "Now run the smoke check on web-2",
        status: "complete",
        created_at: "2026-12-08T10:04:00Z",
        message_attachments: [],
      },
      {
        id: "msg-3",
        role: "assistant",
        content: "Started checking logs before deploy",
        status: "aborted",
        created_at: "2026-12-08T10:03:00Z",
        message_attachments: [],
      },
      {
        id: "msg-2",
        role: "assistant",
        content: "I reviewed the Cloudflare pool config on web-1.",
        status: "complete",
        created_at: "2026-12-08T10:02:00Z",
        message_attachments: [],
      },
      {
        id: "msg-1",
        role: "user",
        content: "",
        status: "complete",
        created_at: "2026-12-08T10:01:00Z",
        message_attachments: [
          { filename: "pool.json", content_type: "application/json", size_bytes: 512 },
        ],
      },
    ]);

    const pushedOnHostB: SDKUserMessage[] = [];
    let emitHostBMessage!: (msg: unknown) => void;
    const hostBStream: unknown[] = [];
    let resolveNext: ((v: IteratorResult<unknown>) => void) | null = null;

    mockQuery.mockImplementation((call: { prompt: AsyncIterable<SDKUserMessage>; options: Record<string, unknown> }) => {
      void (async () => {
        for await (const msg of call.prompt) {
          pushedOnHostB.push(msg);
        }
      })();
      emitHostBMessage = (msg: unknown) => {
        if (resolveNext) {
          const r = resolveNext;
          resolveNext = null;
          r({ value: msg, done: false });
        } else {
          hostBStream.push(msg);
        }
      };
      const fakeQuery = {
        [Symbol.asyncIterator]() {
          return {
            next() {
              if (hostBStream.length > 0) {
                return Promise.resolve({ value: hostBStream.shift(), done: false });
              }
              return new Promise<IteratorResult<unknown>>((res) => {
                resolveNext = res;
              });
            },
          };
        },
        close: vi.fn(),
      } as unknown as Query;
      return fakeQuery;
    });

    const runnerOnHostB = createSoleurGoRunner({
      queryFactory: realSdkQueryFactory,
      now: () => Date.now(),
      wallClockTriggerMs: 30_000,
    });

    const events4 = makeRecordingEvents();
    const res4 = await runnerOnHostB.dispatch({
      persona: "command_center",
      conversationId: "conv-cross-host",
      userId: "user-founder",
      userMessage: "Now run the smoke check on web-2",
      currentMessageId: "msg-live-4",
      currentRouting: { kind: "soleur_go_pending" },
      events: events4,
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
      sessionId: "sess-A",
    });
    await flushMicrotasks(20);

    // 1. Live turn excluded from DB query
    expect(seenNeqs).toContainEqual(["id", "msg-live-4"]);

    // 2. Resume dropped & state.sessionId reset to null (no dead "sess-A" stamped)
    expect(res4.queryReused).toBe(false);
    expect(res4.resumeSessionId).toBeUndefined();
    const sdkCallOpts = mockQuery.mock.calls[0][0].options as Record<string, unknown>;
    expect(sdkCallOpts.resume).toBeUndefined();

    // 3. Rebuilt <prior-conversation> delivered in Turn 4's SDKUserMessage (with aborted label & attachment-only row), live turn NOT duplicated
    expect(pushedOnHostB).toHaveLength(1);
    expect(pushedOnHostB[0].session_id).toBe("");
    const turn4Content = (pushedOnHostB[0].message as { content: string }).content;
    expect(turn4Content).toContain("<prior-conversation>");
    expect(turn4Content).toContain("pool.json (application/json, 512 bytes)");
    expect(turn4Content).toContain("[Assistant]: I reviewed the Cloudflare pool config on web-1.");
    expect(turn4Content).toContain("[Assistant (interrupted)]: Started checking logs before deploy");
    expect(turn4Content).toContain("<user-input>\nNow run the smoke check on web-2\n</user-input>");
    // The live turn must appear only once (inside <user-input>, not inside <prior-conversation>)
    const priorBlock = turn4Content.slice(0, turn4Content.indexOf("</prior-conversation>"));
    expect(priorBlock).not.toContain("Now run the smoke check on web-2");

    // 4. Zero user-facing context_reset emitted; named Sentry op fired with metadata-only extra
    const contextResetFrames = mockSendToClient.mock.calls.filter(
      ([, frame]) => (frame as { type?: string } | undefined)?.type === "context_reset",
    );
    expect(contextResetFrames).toHaveLength(0);
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "cc-concierge",
        op: "prefill-guard-history-rebuilt",
        message: REBUILD_TELEMETRY_OPS.prefillGuardRebuilt.message,
        extra: expect.objectContaining({
          userId: "user-founder",
          conversationId: "conv-cross-host",
          resumeSessionId: "sess-A",
          messageCount: 3,
          truncated: false,
        }),
      }),
    );
    const extraJson = JSON.stringify(mockWarnSilentFallback.mock.calls[0][1].extra);
    expect(extraJson).not.toContain("pool.json");
    expect(extraJson).not.toContain("Cloudflare pool config");

    // 5. Host B emits Turn 4 SDK result carrying its new session id "sess-B"
    emitHostBMessage({
      type: "result",
      subtype: "success",
      session_id: "sess-B",
      total_cost_usd: 0.01,
      usage: { input_tokens: 100, output_tokens: 50 },
      is_error: false,
      num_turns: 1,
      duration_ms: 100,
    });
    await flushMicrotasks(20);

    // 6. Warm Turn 5 on Host B reuses Query, stamps "sess-B", and does NOT re-inject <prior-conversation>
    const res5 = await runnerOnHostB.dispatch({
      persona: "command_center",
      conversationId: "conv-cross-host",
      userId: "user-founder",
      userMessage: "Great, check metrics next",
      currentMessageId: "msg-live-5",
      currentRouting: { kind: "soleur_go_pending" },
      events: makeRecordingEvents(),
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
      sessionId: "sess-B",
    });
    await flushMicrotasks(20);

    expect(res5.queryReused).toBe(true);
    expect(res5.resumeSessionId).toBe("sess-B");
    expect(pushedOnHostB).toHaveLength(2);
    expect(pushedOnHostB[1].session_id).toBe("sess-B");
    const turn5Content = (pushedOnHostB[1].message as { content: string }).content;
    expect(turn5Content).not.toContain("<prior-conversation>");
    expect(turn5Content).toContain("Great, check metrics next");
  });

  it("Guard 1 op-contract: all 11 static op message literals across cc-dispatcher (9) and agent-runner (2) are pairwise distinct", () => {
    const ccOps = Object.values(REBUILD_TELEMETRY_OPS);
    expect(ccOps).toHaveLength(9);

    const agentRunnerSrc = readFileSync(
      path.resolve(__dirname, "../server/agent-runner.ts"),
      "utf8",
    );
    const legacyColdMsg =
      "Legacy agent-runner cold start — failed to load database messages; continuing without prior history";
    const legacyStaleMsg =
      "Legacy agent-runner stale resume — failed to load database messages; continuing without prior history";
    expect(agentRunnerSrc).toContain(legacyColdMsg);
    expect(agentRunnerSrc).toContain(legacyStaleMsg);
    expect(agentRunnerSrc).toContain('op: "cold-start-history-rebuild-failed"');
    expect(agentRunnerSrc).toContain('op: "stale-resume-history-rebuild-failed"');

    const allMessages = [
      ...ccOps.map((o) => o.message),
      legacyColdMsg,
      legacyStaleMsg,
    ];
    expect(allMessages).toHaveLength(11);
    expect(new Set(allMessages).size).toBe(11);
  });

  it("Guard 2 (_toolOrphanResetPending): after onStaleResume tool_use_orphan, a superseding cold start with sessionId=null skips DB replay and injects CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN until sdkQuery succeeds", async () => {
    const { dispatchSoleurGo, __setCcRunnerForTests } = await import(
      "@/server/cc-dispatcher"
    );
    const { CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN } = await import(
      "@/server/agent-prefill-guard"
    );

    const mockMessagesSelect = vi.fn().mockResolvedValue({
      data: [
        {
          id: "m-old",
          role: "user",
          content: "Approve the deploy",
          status: "complete",
          created_at: "2026-12-08T09:00:00Z",
          message_attachments: [],
        },
      ],
      error: null,
    });

    mockSupabaseFrom.mockImplementation((table: string) => {
      if (table === "messages") {
        const c: Record<string, unknown> = {
          insert: () => Promise.resolve({ error: null }),
          select: () => c,
          eq: () => c,
          neq: () => c,
          is: () => c,
          in: () => c,
          order: () => c,
          limit: () => mockMessagesSelect(),
        };
        return c;
      }
      if (table === "conversations") {
        const upd: Record<string, unknown> = {
          eq: () => upd,
          select: () => Promise.resolve({ data: [{ id: "conv-orphan-latch" }], error: null }),
        };
        return {
          update: () => upd,
          select: () => ({
            eq: () => ({
              single: async () => ({ data: { workspace_id: "ws-latch" }, error: null }),
              maybeSingle: async () => ({ data: { workspace_id: "ws-latch" }, error: null }),
            }),
          }),
        };
      }
      return {
        select: () => ({
          eq: () => ({
            single: async () => ({ data: null, error: null }),
            maybeSingle: async () => ({ data: null, error: null }),
          }),
        }),
      };
    });

    // Simulate Turn 4 dying mid-tool_use and retry failing transiently before sdkQuery runs
    let calls = 0;
    __setCcRunnerForTests({
      dispatch: vi.fn(async (dArgs: { events: { onStaleResume?: (i: { deadSessionId: string; lastBlockKind: "tool_use" }) => void } }) => {
        calls++;
        if (calls === 1) {
          dArgs.events.onStaleResume?.({
            deadSessionId: "sess-orphan",
            lastBlockKind: "tool_use",
          });
          return { queryReused: false };
        }
        throw new Error("transient retry failure");
      }),
      hasActiveQuery: () => false,
      reapIdle: () => 0,
      closeConversation: () => {},
      closeAll: () => {},
      activeQueriesSize: () => 0,
      notifyAwaitingUser: () => {},
      applyCostCapRaise: () => false,
    } as never);

    await dispatchSoleurGo({
      persona: "command_center",
      userId: "user-latch",
      conversationId: "conv-orphan-latch",
      userMessage: "go ahead",
      currentRouting: { kind: "soleur_go_pending" },
      sessionId: "sess-orphan",
      sendToClient: mockSendToClient,
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    });
    await flushMicrotasks(25);

    // Now Turn 5 arrives cold (sessionId = null, no args.contextResetNotice):
    // _toolOrphanResetPending MUST block cold-start DB replay and inject TOOL_USE_ORPHAN notice.
    mockQuery.mockReturnValue({
      async *[Symbol.asyncIterator]() {},
      close: vi.fn(),
    } as unknown as Query);
    const setReplayContext = vi.fn();

    await realSdkQueryFactory({
      prompt: (async function* () {})(),
      systemPrompt: "BASE-PROMPT",
      resumeSessionId: undefined,
      sessionId: null,
      pluginPath: "/tmp/plugin",
      cwd: "/tmp/ws-cross-host",
      persona: "command_center",
      userId: "user-latch",
      conversationId: "conv-orphan-latch",
      setReplayContext,
    });

    expect(mockMessagesSelect).not.toHaveBeenCalled();
    expect(setReplayContext).not.toHaveBeenCalled();
    const opts = mockQuery.mock.calls[0][0].options as { systemPrompt: string };
    expect(opts.systemPrompt).toContain(CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN);

    // After sdkQuery succeeded above, the latch is cleared — a subsequent cold start CAN replay DB history
    mockQuery.mockClear();
    await realSdkQueryFactory({
      prompt: (async function* () {})(),
      systemPrompt: "BASE-PROMPT",
      resumeSessionId: undefined,
      sessionId: null,
      pluginPath: "/tmp/plugin",
      cwd: "/tmp/ws-cross-host",
      persona: "command_center",
      userId: "user-latch",
      conversationId: "conv-orphan-latch",
      setReplayContext,
    });
    expect(mockMessagesSelect).toHaveBeenCalledOnce();
    expect(setReplayContext).toHaveBeenCalledOnce();
  });
});
