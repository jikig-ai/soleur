// Integration coverage for the cc-soleur-go path's invocation of the
// shared prefill-guard helper. The helper's semantic contract
// (positive-match polarity, three observability ops, error
// sanitization) is pinned in `agent-prefill-guard.test.ts`. This file
// only verifies the integration: `realSdkQueryFactory` calls the
// helper with the correct args and threads the result into
// `buildAgentQueryOptions({ resumeSessionId })`.

import { describe, it, expect, vi, beforeEach } from "vitest";

process.env.NEXT_PUBLIC_SUPABASE_URL ??= "https://test.supabase.co";
process.env.NEXT_PUBLIC_APP_URL ??= "https://app.soleur.ai";

const {
  mockQuery,
  mockApplyPrefillGuard,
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
  mockApplyPrefillGuard: vi.fn(),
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
  // The factory imports `applyPrefillGuard` directly — this stub is
  // present only because some indirect transient imports may resolve
  // through the SDK module.
  getSessionMessages: vi.fn().mockResolvedValue([]),
  tool: vi.fn(),
  createSdkMcpServer: vi.fn(),
}));

vi.mock("@/server/agent-prefill-guard", async () => {
  const actual = await vi.importActual<
    typeof import("@/server/agent-prefill-guard")
  >("@/server/agent-prefill-guard");
  return {
    ...actual,
    applyPrefillGuard: mockApplyPrefillGuard,
  };
});

vi.mock("@/server/agent-runner", () => ({
  getUserApiKey: mockGetUserApiKey,
  getUserServiceTokens: mockGetUserServiceTokens,
  patchWorkspacePermissions: mockPatchWorkspacePermissions,
}));

// #10455 (a): these suites replace both builders with mocks, so the spawn-time seccomp agreement
// assertion (which reads the posture the REAL buildAgentSandboxConfig records) is a no-op here. The
// real pairing is pinned by test/agent-sandbox-seccomp-selector.test.ts.
vi.mock("@/server/agent-sandbox-seccomp", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/agent-sandbox-seccomp")>()),
  checkSeccompAgreement: vi.fn(),
}));
vi.mock("@/server/agent-runner-sandbox-config", () => ({
  buildAgentSandboxConfig: mockBuildAgentSandboxConfig,
}));

vi.mock("@/server/agent-env", async () => {
  // feat-open-web-egress (#9534): keep the REAL exports —
  // agent-runner-sandbox-config derives the web-egress deny census from
  // ALLOWED_SERVICE_ENV_VARS at module init; a bare stub drops it and
  // crashes every transitive importer.
  const actual =
    await vi.importActual<typeof import("@/server/agent-env")>(
      "@/server/agent-env",
    );
  return { ...actual, buildAgentEnv: mockBuildAgentEnv };
});

vi.mock("@/server/sandbox-hook", () => ({
  createSandboxHook: vi.fn(() => async () => ({})),
}));

// Issue A / Issue B part 2 — these dispatcher deps key off args.userId and are
// resolved in the cold-start Promise.all. Default to no-connected-repo / off so
// the prefill-guard behavior under test is unaffected.
vi.mock("@/server/resolve-installation-id", () => ({
  resolveInstallationId: vi.fn(async () => null),
}));
vi.mock("@/server/github-app", () => ({
  generateInstallationToken: vi.fn(async () => "ghs_test"),
}));
// Plan item 1 — cc-dispatcher imports the in-sandbox askpass writer from
// git-auth. Mock here too (Phase 0.4 sweep: any new cold-path import must be
// mocked in BOTH cc-dispatcher test files or the suite throws on import).
// Default no-repo path never calls it, but the module must resolve.
vi.mock("@/server/git-auth", () => ({
  writeAskpassScriptTo: vi.fn(() => "/tmp/ws/.askpass-test.sh"),
  cleanupAskpassScript: vi.fn(),
}));
vi.mock("@/server/resolve-bash-autonomous", () => ({
  resolveBashAutonomous: vi.fn(async () => false),
}));

// feat-open-web-egress (#9534): entitlement read + forwarder spawn default
// off — these factory tests never exercise the egress path.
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
// feat-bash-autonomous-default-on — soft-gate inputs default to un-acked /
// non-owner so the prefill-guard factory-shape tests dispatch unaffected.
vi.mock("@/server/resolve-autonomous-ack", () => ({
  resolveAutonomousAck: vi.fn(async () => null),
}));
vi.mock("@/server/resolve-workspace-owner", () => ({
  resolveIsWorkspaceOwner: vi.fn(async () => false),
}));

// Session-start ensure-repo self-heal (cold-path deps) — default no-op.
vi.mock("@/server/current-repo-url", () => {
  // One shared impl keeps the two views of the same read from diverging
  // (#9556 — the SUT calls the degrade-aware variant).
  const nullRepoUrl = async () => null;
  return {
    getCurrentRepoUrl: vi.fn(nullRepoUrl),
    readCurrentRepoUrlResult: vi.fn(async () => ({
      url: await nullRepoUrl(),
      degraded: false,
    })),
    // #5394 — gate reads repo readiness; default ready so dispatch is not blocked.
    getCurrentRepoStatus: vi.fn(async () => ({
      repoStatus: "ready",
      repoError: null,
    })),
  };
});
vi.mock("@/server/workspace-disconnect-record", () => ({
  readRepoDisconnectedAt: async () => ({ ok: true, atMs: null }),
}));
vi.mock("@/server/ensure-workspace-repo", () => ({
  ensureWorkspaceRepoCloned: vi.fn(async () => undefined),
  ensureWorkspaceDirExists: vi.fn(async () => undefined),
}));

vi.mock("@/server/permission-callback", () => ({
  createCanUseTool: vi.fn(() => async () => ({ behavior: "allow" })),
}));

vi.mock("@/server/observability", () => ({
  hashUserId: (id: string) => `hash-of-${id}`,
  reportSilentFallback: mockReportSilentFallback,
  warnSilentFallback: mockWarnSilentFallback,
  // #12704 obs F7: the stored held-count read warns through the debounced warning mirror.
  mirrorWarnWithDebounce: vi.fn(),
  // #3369: mirrorWithDebounce extracted to observability.
  mirrorWithDebounce: mockMirrorWithDebounce,
  __resetMirrorDebounceForTests: vi.fn(),
  MIRROR_DEBOUNCE_MS: 5 * 60 * 1000,
}));

vi.mock("@supabase/supabase-js", () => ({
  createClient: vi.fn(() => ({ from: mockSupabaseFrom })),
}));

// PR-C §2.4 / §2.10 / §2.11 (#3244): conversation-writer + agent-runner
// + cc-dispatcher (BYOK lease wrap) now import from
// `@/lib/supabase/tenant`. Mock so the test does not pull the real
// `mintFounderJwt` chain.
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({ from: mockSupabaseFrom })),
  mintFounderJwt: vi.fn(),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));

// ADR-044: fetchUserWorkspacePath resolves the ACTIVE workspace via
// resolveActiveWorkspacePath. Override only that export; importActual keeps the
// rest of workspace-resolver real.
vi.mock("@/server/workspace-resolver", async () => {
  const actual = await vi.importActual<typeof import("@/server/workspace-resolver")>(
    "@/server/workspace-resolver",
  );
  return {
    ...actual,
    resolveActiveWorkspacePath: mockResolveActiveWorkspacePath,
    // ADR-044 PR-1: factory resolves this directly before the Promise.all.
    resolveActiveWorkspace: async (userId: string) => ({
      ok: true as const,
      workspaceId: userId,
    }),
  };
});

// PR-C §2.11 (#3244): cc-dispatcher.ts now wraps `realSdkQueryFactory`
// body in `runWithByokLease(args.userId, body)`. Short-circuit the lease
// so the test does not pull the real `fetchAndDecryptIntoSlot` chain
// (which would need a fully-shaped `api_keys.select.eq.eq.eq.limit.single`
// terminal); `body` is invoked with a fake `lease.getAgentCredential()`.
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
          // cc-dispatcher is an Agent-SDK consumer → getAgentCredential.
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
  __resetDispatcherForTests,
} from "@/server/cc-dispatcher";
import {
  CONTEXT_RESET_NOTICE_GENERIC,
  CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN,
} from "@/server/agent-prefill-guard";

function makeFakeQuery() {
  return {
    async *[Symbol.asyncIterator]() {},
    close: vi.fn().mockResolvedValue(undefined),
    interrupt: vi.fn().mockResolvedValue(undefined),
    setPermissionMode: vi.fn().mockResolvedValue(undefined),
    setModel: vi.fn().mockResolvedValue(undefined),
    supportedCommands: vi.fn().mockResolvedValue([]),
    supportedModels: vi.fn().mockResolvedValue([]),
    mcpServerStatus: vi.fn().mockResolvedValue([]),
    next: vi.fn(),
    return: vi.fn(),
    throw: vi.fn(),
    // biome-ignore lint/suspicious/noExplicitAny: SDK Query stub
  } as any;
}

const WORKSPACE_PATH = "/tmp/cc-test-workspace";

function setupSupabaseMockReturning(workspacePath: string = WORKSPACE_PATH) {
  // ADR-044: workspace path comes from resolveActiveWorkspacePath now.
  mockResolveActiveWorkspacePath.mockResolvedValue(workspacePath);
  mockSupabaseFrom.mockImplementation((table: string) => {
    if (table === "users") {
      return {
        select: () => ({
          eq: () => ({
            single: () => ({
              data: { workspace_path: workspacePath },
              error: null,
            }),
            maybeSingle: () => ({
              data: { workspace_path: workspacePath },
              error: null,
            }),
          }),
        }),
      };
    }
    if (table === "messages") {
      const c: Record<string, unknown> = {
        select: () => c,
        eq: () => c,
        neq: () => c,
        is: () => c,
        in: () => c,
        order: () => c,
        limit: () => Promise.resolve({ data: [], error: null }),
      };
      return c;
    }
    return {
      select: () => ({
        eq: () => ({ single: () => ({ data: null, error: null }) }),
      }),
      insert: () => ({ error: null }),
      update: () => ({ eq: () => ({ error: null }) }),
    };
  });
}

function makeArgs(
  overrides: Partial<Parameters<typeof realSdkQueryFactory>[0]> = {},
) {
  // biome-ignore lint/suspicious/noExplicitAny: minimal AsyncIterable stub
  const promptStream = {
    async *[Symbol.asyncIterator]() {},
  } as any;
  return {
    prompt: promptStream,
    systemPrompt: "system",
    pluginPath: "/ignored",
    cwd: "/ignored",
    userId: "user-1",
    conversationId: "conv-1",
    persona: "command_center" as const,
    ...overrides,
  };
}

describe("realSdkQueryFactory — prefill-guard integration (#3250)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetDispatcherForTests();
    mockGetUserApiKey.mockResolvedValue("sk-test");
    mockGetUserServiceTokens.mockResolvedValue({});
    mockBuildAgentEnv.mockReturnValue({ ANTHROPIC_API_KEY: "sk-test" });
    mockBuildAgentSandboxConfig.mockReturnValue({
      enabled: true,
      failIfUnavailable: true,
      autoAllowBashIfSandboxed: false,
      allowUnsandboxedCommands: false,
      enableWeakerNestedSandbox: true,
      network: { allowedDomains: [], allowManagedDomainsOnly: true },
      filesystem: {
        allowWrite: [WORKSPACE_PATH],
        denyRead: ["/workspaces", "/proc"],
      },
    });
    mockQuery.mockReturnValue(makeFakeQuery());
    setupSupabaseMockReturning(WORKSPACE_PATH);
    // Default: helper passes resume through unchanged.
    mockApplyPrefillGuard.mockImplementation(async ({ resumeSessionId }) => ({
      safeResumeSessionId: resumeSessionId,
    }));
  });

  it("invokes applyPrefillGuard with the cc-concierge feature tag and CC_ROUTER_LEADER_ID", async () => {
    await realSdkQueryFactory(makeArgs({ resumeSessionId: "s" }));

    expect(mockApplyPrefillGuard).toHaveBeenCalledOnce();
    const call = mockApplyPrefillGuard.mock.calls[0][0];
    expect(call).toMatchObject({
      resumeSessionId: "s",
      workspacePath: WORKSPACE_PATH,
      userId: "user-1",
      conversationId: "conv-1",
      feature: "cc-concierge",
      leaderId: "cc_router",
    });
  });

  it("threads the helper's safeResumeSessionId into options.resume (drop case)", async () => {
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: undefined,
    });

    await realSdkQueryFactory(makeArgs({ resumeSessionId: "s" }));

    const opts = mockQuery.mock.calls[0][0].options;
    expect(opts.resume).toBeUndefined();
  });

  it("threads the helper's safeResumeSessionId into options.resume (preserve case)", async () => {
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: "s",
    });

    await realSdkQueryFactory(makeArgs({ resumeSessionId: "s" }));

    const opts = mockQuery.mock.calls[0][0].options;
    expect(opts.resume).toBe("s");
  });

  // #13389 / #9544 — the cc caller opts into `emptyHistoryMode: "caller-rebuild"`
  // so missing/empty local transcripts hand off to DB-backed context rebuild
  // without premature notice or double-warning.
  it("passes emptyHistoryMode: 'caller-rebuild' on the cc call site", async () => {
    await realSdkQueryFactory(makeArgs({ resumeSessionId: "s" }));

    expect(mockApplyPrefillGuard).toHaveBeenCalledOnce();
    expect(
      mockApplyPrefillGuard.mock.calls[0][0].emptyHistoryMode,
    ).toBe("caller-rebuild");
  });

  it("invokes the helper even when resumeSessionId is undefined (helper short-circuits)", async () => {
    await realSdkQueryFactory(makeArgs());

    expect(mockApplyPrefillGuard).toHaveBeenCalledOnce();
    expect(mockApplyPrefillGuard.mock.calls[0][0].resumeSessionId).toBeUndefined();
    const opts = mockQuery.mock.calls[0][0].options;
    expect(opts.resume).toBeUndefined();
  });
});

// -------------------------------------------------------------------------
// #3269 — context-reset notice + WS event integration. The helper's
// semantic contract is pinned in `agent-prefill-guard.test.ts`. This block
// verifies the dispatcher wiring: notice appended to systemPrompt iff
// guard fires; WS `context_reset` emitted exactly once per fire; both
// reason variants thread through; non-firing branches do not emit/mutate.
// -------------------------------------------------------------------------

describe("realSdkQueryFactory — context_reset signal (#3269)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetDispatcherForTests();
    mockGetUserApiKey.mockResolvedValue("sk-test");
    mockGetUserServiceTokens.mockResolvedValue({});
    mockBuildAgentEnv.mockReturnValue({ ANTHROPIC_API_KEY: "sk-test" });
    mockBuildAgentSandboxConfig.mockReturnValue({
      enabled: true,
      failIfUnavailable: true,
      autoAllowBashIfSandboxed: false,
      allowUnsandboxedCommands: false,
      enableWeakerNestedSandbox: true,
      network: { allowedDomains: [], allowManagedDomainsOnly: true },
      filesystem: {
        allowWrite: [WORKSPACE_PATH],
        denyRead: ["/workspaces", "/proc"],
      },
    });
    mockQuery.mockReturnValue(makeFakeQuery());
    setupSupabaseMockReturning(WORKSPACE_PATH);
    mockApplyPrefillGuard.mockImplementation(async ({ resumeSessionId }) => ({
      safeResumeSessionId: resumeSessionId,
    }));
  });

  it("appends contextResetNotice to systemPrompt exactly when guard fires", async () => {
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: undefined,
      contextResetNotice: "RESET-NOTICE-MARKER",
      reason: "prefill-guard",
    });

    await realSdkQueryFactory(
      makeArgs({ resumeSessionId: "s", systemPrompt: "BASE" }),
    );

    const opts = mockQuery.mock.calls[0][0].options;
    expect(opts.systemPrompt).toContain("BASE");
    expect(opts.systemPrompt).toContain("RESET-NOTICE-MARKER");
  });

  it("does NOT mutate systemPrompt when guard does not fire", async () => {
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: "s",
    });

    await realSdkQueryFactory(
      makeArgs({ resumeSessionId: "s", systemPrompt: "BASE" }),
    );

    const opts = mockQuery.mock.calls[0][0].options;
    // The context-reset NOTICE must not be added when the guard does not fire.
    // (The static gh-403 honesty directive is appended unconditionally — see
    // feat-one-shot-concierge-gh-403 — so assert BASE is preserved and the
    // reset notice is absent, rather than exact equality.)
    expect(opts.systemPrompt).toContain("BASE");
    expect(opts.systemPrompt).not.toContain("RESET-NOTICE-MARKER");
    // AC5 (behavioral): the gh-403 honesty directive IS present in the
    // assembled prompt — not just the source text. Forbids scope speculation
    // and re-consent advice on a `gh` 403.
    expect(opts.systemPrompt).toMatch(/Do NOT\s+speculate/i);
    expect(opts.systemPrompt).toMatch(/re-consent/i);
  });

  it("emits one context_reset WS event per guard fire with reason 'prefill-guard'", async () => {
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: undefined,
      contextResetNotice: "notice text",
      reason: "prefill-guard",
    });

    await realSdkQueryFactory(makeArgs({ resumeSessionId: "s" }));

    const contextResetCalls = mockSendToClient.mock.calls.filter(
      (call) => call[1]?.type === "context_reset",
    );
    expect(contextResetCalls).toHaveLength(1);
    expect(contextResetCalls[0][0]).toBe("user-1");
    expect(contextResetCalls[0][1]).toEqual({
      type: "context_reset",
      reason: "prefill-guard",
      conversationId: "conv-1",
    });
  });

  it("emits reason 'tool_use_orphan' when trailing message had a tool_use content block", async () => {
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: undefined,
      contextResetNotice: "tool-aware",
      reason: "tool_use_orphan",
    });

    await realSdkQueryFactory(makeArgs({ resumeSessionId: "s" }));

    const contextResetCalls = mockSendToClient.mock.calls.filter(
      (call) => call[1]?.type === "context_reset",
    );
    expect(contextResetCalls).toHaveLength(1);
    expect(contextResetCalls[0][1].reason).toBe("tool_use_orphan");
  });

  it("does NOT emit context_reset when guard returns no notice (probe failure / empty history / user-final)", async () => {
    // probe-failed pass-through (helper returns safeResumeSessionId unchanged
    // and does not populate notice fields)
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: "s",
    });
    await realSdkQueryFactory(makeArgs({ resumeSessionId: "s" }));

    const contextResetCalls = mockSendToClient.mock.calls.filter(
      (call) => call[1]?.type === "context_reset",
    );
    expect(contextResetCalls).toHaveLength(0);
  });

  // #9538 — the stale-resume retry's own notice channel: the guard's
  // `contextResetNotice` field only covers the guard-fired case; the
  // dispatcher-driven re-dispatch carries its notice via
  // `QueryFactoryArgs.contextResetNotice`, appended at the same site.
  it("appends args.contextResetNotice to systemPrompt (stale-resume retry notice hop)", async () => {
    await realSdkQueryFactory(
      makeArgs({
        systemPrompt: "BASE",
        // biome-ignore lint/suspicious/noExplicitAny: QueryFactoryArgs field under test
        contextResetNotice: "RETRY-RESET-NOTICE",
      } as any),
    );

    const opts = mockQuery.mock.calls[0][0].options;
    expect(opts.systemPrompt).toContain("BASE");
    expect(opts.systemPrompt).toContain("RETRY-RESET-NOTICE");
  });

  it("does NOT carry the notice forward across calls when the guard does not fire on the second call (multi-turn non-accumulation, AC6b)", async () => {
    // First call: guard fires
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: undefined,
      contextResetNotice: "FIRST-CALL-NOTICE",
      reason: "prefill-guard",
    });
    await realSdkQueryFactory(
      makeArgs({ resumeSessionId: "s", systemPrompt: "BASE" }),
    );

    const firstOpts = mockQuery.mock.calls[0][0].options;
    expect(firstOpts.systemPrompt).toContain("FIRST-CALL-NOTICE");

    // Second call: guard does not fire (e.g., user-final history)
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: "s",
    });
    await realSdkQueryFactory(
      makeArgs({ resumeSessionId: "s", systemPrompt: "BASE" }),
    );

    const secondOpts = mockQuery.mock.calls[1][0].options;
    // The first call's reset notice must not carry forward (multi-turn
    // non-accumulation). BASE is preserved; the static gh-403 directive is
    // appended every call but never accumulates across calls.
    expect(secondOpts.systemPrompt).toContain("BASE");
    expect(secondOpts.systemPrompt).not.toContain("FIRST-CALL-NOTICE");
  });

  it("rebuilds context from DB on emptyHistory: true, suppresses context_reset, calls onResumeDropped, and emits prefill-guard-history-rebuilt", async () => {
    mockSupabaseFrom.mockImplementation((table: string) => {
      if (table === "messages") {
        const c: Record<string, unknown> = {
          select: () => c,
          eq: () => c,
          neq: () => c,
          is: () => c,
          in: () => c,
          order: () => c,
          limit: () =>
            Promise.resolve({
              data: [
                {
                  id: "m-1",
                  role: "user",
                  content: "Previous turn on host A",
                  status: "complete",
                  created_at: "2026-12-08T10:00:00Z",
                  message_attachments: [],
                },
              ],
              error: null,
            }),
        };
        return c;
      }
      return {
        select: () => ({
          eq: () => ({
            single: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
            maybeSingle: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
          }),
        }),
      };
    });
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: undefined,
      emptyHistory: true,
    });
    const setReplayContext = vi.fn();
    const onResumeDropped = vi.fn();

    await realSdkQueryFactory(
      makeArgs({
        resumeSessionId: "sess-A",
        systemPrompt: "BASE",
        setReplayContext,
        onResumeDropped,
      }),
    );

    expect(onResumeDropped).toHaveBeenCalledOnce();
    expect(setReplayContext).toHaveBeenCalledOnce();
    expect(setReplayContext.mock.calls[0][0]).toContain("Previous turn on host A");
    const opts = mockQuery.mock.calls[0][0].options as { systemPrompt: string; resume?: string };
    expect(opts.resume).toBeUndefined();
    expect(opts.systemPrompt).not.toContain("previous conversation context could not be restored");
    expect(opts.systemPrompt).toContain("<prior-conversation>...</prior-conversation>");
    const contextResetCalls = mockSendToClient.mock.calls.filter(
      (call) => call[1]?.type === "context_reset",
    );
    expect(contextResetCalls).toHaveLength(0);
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "cc-concierge",
        op: "prefill-guard-history-rebuilt",
      }),
    );
  });

  it("falls back to CONTEXT_RESET_NOTICE_GENERIC + context_reset on emptyHistory when DB has 0 rows", async () => {
    mockSupabaseFrom.mockImplementation((table: string) => {
      if (table === "messages") {
        const c: Record<string, unknown> = {
          select: () => c,
          eq: () => c,
          neq: () => c,
          is: () => c,
          in: () => c,
          order: () => c,
          limit: () => Promise.resolve({ data: [], error: null }),
        };
        return c;
      }
      return {
        select: () => ({
          eq: () => ({
            single: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
            maybeSingle: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
          }),
        }),
      };
    });
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: undefined,
      emptyHistory: true,
    });

    await realSdkQueryFactory(
      makeArgs({
        resumeSessionId: "sess-empty",
        systemPrompt: "BASE",
        setReplayContext: vi.fn(),
      }),
    );
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ op: "prefill-guard-history-rebuild-empty" }),
    );
    const opts = mockQuery.mock.calls[0][0].options as { systemPrompt: string; resume?: string };
    expect(opts.resume).toBeUndefined();
    expect(opts.systemPrompt).toContain(CONTEXT_RESET_NOTICE_GENERIC);
    expect(
      mockSendToClient.mock.calls.filter((c) => c[1]?.type === "context_reset"),
    ).toEqual([
      ["user-1", { type: "context_reset", reason: "prefill-guard", conversationId: "conv-1" }],
    ]);
  });

  it("falls back to CONTEXT_RESET_NOTICE_GENERIC + context_reset + mirrorWithDebounce on emptyHistory when DB errors", async () => {
    mockSupabaseFrom.mockImplementation((table: string) => {
      if (table === "messages") {
        const c: Record<string, unknown> = {
          select: () => c,
          eq: () => c,
          neq: () => c,
          is: () => c,
          in: () => c,
          order: () => c,
          limit: () => Promise.resolve({ data: null, error: { code: "42501", message: "denied" } }),
        };
        return c;
      }
      return {
        select: () => ({
          eq: () => ({
            single: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
            maybeSingle: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
          }),
        }),
      };
    });
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: undefined,
      emptyHistory: true,
    });

    await realSdkQueryFactory(
      makeArgs({
        resumeSessionId: "sess-err",
        systemPrompt: "BASE",
        setReplayContext: vi.fn(),
      }),
    );
    expect(mockMirrorWithDebounce).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "cc-concierge",
        op: "prefill-guard-history-rebuild-failed",
        tags: { pg_code: "42501" },
      }),
      "user-1",
      "cc-concierge:prefill-guard-history-rebuild-failed",
    );
    const opts = mockQuery.mock.calls[0][0].options as { systemPrompt: string; resume?: string };
    expect(opts.resume).toBeUndefined();
    expect(opts.systemPrompt).toContain(CONTEXT_RESET_NOTICE_GENERIC);
    expect(
      mockSendToClient.mock.calls.filter((c) => c[1]?.type === "context_reset"),
    ).toEqual([
      ["user-1", { type: "context_reset", reason: "prefill-guard", conversationId: "conv-1" }],
    ]);
  });

  it("cold-start with session_id = null and 0 DB rows is a clean no-op (no replay, no warning, no context_reset)", async () => {
    const setReplayContext = vi.fn();
    await realSdkQueryFactory(
      makeArgs({ resumeSessionId: undefined, setReplayContext }),
    );
    expect(setReplayContext).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).not.toHaveBeenCalled();
    expect(mockMirrorWithDebounce).not.toHaveBeenCalled();
    expect(
      mockSendToClient.mock.calls.filter((c) => c[1]?.type === "context_reset"),
    ).toHaveLength(0);
  });

  it("cold-start with session_id = null and DB error mirrors cold-start-history-rebuild-failed non-blockingly without context_reset", async () => {
    mockSupabaseFrom.mockImplementation((table: string) => {
      if (table === "messages") {
        const c: Record<string, unknown> = {
          select: () => c,
          eq: () => c,
          neq: () => c,
          is: () => c,
          in: () => c,
          order: () => c,
          limit: () => Promise.resolve({ data: null, error: { code: "57014", message: "timeout" } }),
        };
        return c;
      }
      return {
        select: () => ({
          eq: () => ({
            single: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
            maybeSingle: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
          }),
        }),
      };
    });
    const setReplayContext = vi.fn();
    await realSdkQueryFactory(
      makeArgs({ resumeSessionId: undefined, setReplayContext }),
    );
    expect(setReplayContext).not.toHaveBeenCalled();
    expect(mockMirrorWithDebounce).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "cc-concierge",
        op: "cold-start-history-rebuild-failed",
        tags: { pg_code: "57014" },
      }),
      "user-1",
      "cc-concierge:cold-start-history-rebuild-failed",
    );
    expect(
      mockSendToClient.mock.calls.filter((c) => c[1]?.type === "context_reset"),
    ).toHaveLength(0);
  });

  it("Security P0-1: applyPrefillGuard tool_use_orphan arms _toolOrphanResetPending so a subsequent cold start (or stale resumeSessionId tab) skips DB replay", async () => {
    const mockMessagesLimit = vi.fn().mockResolvedValue({
      data: [
        {
          id: "m-old",
          role: "user",
          content: "Yes, deploy it",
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
          select: () => c,
          eq: () => c,
          neq: () => c,
          is: () => c,
          in: () => c,
          order: () => c,
          limit: () => mockMessagesLimit(),
        };
        return c;
      }
      return {
        select: () => ({
          eq: () => ({
            single: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
            maybeSingle: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
          }),
        }),
      };
    });

    // Turn 4: applyPrefillGuard detects local tool_use_orphan, then sdkQuery throws before turn runs
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: undefined,
      contextResetNotice: CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN,
      reason: "tool_use_orphan",
    });
    mockQuery.mockImplementationOnce(() => {
      throw new Error("transient sdk startup error");
    });
    await expect(
      realSdkQueryFactory(makeArgs({ resumeSessionId: "sess-orphan", conversationId: "conv-pg-orphan" })),
    ).rejects.toThrow("transient sdk startup error");

    // Turn 5 (Tab 2 still holding stale resumeSessionId): latch MUST force drop, skip DB replay, emit tool_use_orphan
    mockQuery.mockReturnValue(makeFakeQuery());
    const setReplayContext = vi.fn();
    const onResumeDropped = vi.fn();
    await realSdkQueryFactory(
      makeArgs({
        resumeSessionId: "sess-orphan",
        conversationId: "conv-pg-orphan",
        setReplayContext,
        onResumeDropped,
      }),
    );
    expect(mockMessagesLimit).not.toHaveBeenCalled();
    expect(setReplayContext).not.toHaveBeenCalled();
    expect(onResumeDropped).toHaveBeenCalledOnce();
    const opts = mockQuery.mock.calls[mockQuery.mock.calls.length - 1][0].options as {
      systemPrompt: string;
      resume?: string;
    };
    expect(opts.resume).toBeUndefined();
    expect(opts.systemPrompt).toContain(CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN);
  });

  it("rebuilds context on session_id = null cold starts when prior DB rows exist, and suppresses WS context_reset on persona='support'", async () => {
    mockSupabaseFrom.mockImplementation((table: string) => {
      if (table === "messages") {
        const c: Record<string, unknown> = {
          select: () => c,
          eq: () => c,
          neq: () => c,
          is: () => c,
          in: () => c,
          order: () => c,
          limit: () =>
            Promise.resolve({
              data: [
                {
                  id: "m-prior",
                  role: "user",
                  content: "Earlier support question",
                  status: "complete",
                  created_at: "2026-12-08T09:00:00Z",
                  message_attachments: [],
                },
              ],
              error: null,
            }),
        };
        return c;
      }
      return {
        select: () => ({
          eq: () => ({
            single: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
            maybeSingle: async () => ({ data: { workspace_path: WORKSPACE_PATH }, error: null }),
          }),
        }),
      };
    });

    const setReplayContext = vi.fn();
    await realSdkQueryFactory(
      makeArgs({
        persona: "support",
        resumeSessionId: undefined,
        setReplayContext,
      }),
    );

    expect(setReplayContext).toHaveBeenCalledOnce();
    expect(setReplayContext.mock.calls[0][0]).toContain("Earlier support question");
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ op: "cold-start-history-rebuilt" }),
    );

    // Even when prefill-guard fires on persona='support', WS defaultSendToClient must NOT emit context_reset
    mockSendToClient.mockClear();
    mockApplyPrefillGuard.mockResolvedValueOnce({
      safeResumeSessionId: undefined,
      contextResetNotice: "RESET-SUPPORT",
      reason: "prefill-guard",
    });
    await realSdkQueryFactory(
      makeArgs({ persona: "support", resumeSessionId: "s" }),
    );
    expect(
      mockSendToClient.mock.calls.filter((c) => c[1]?.type === "context_reset"),
    ).toHaveLength(0);
  });
});
