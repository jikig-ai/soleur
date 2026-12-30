import { vi, describe, test, expect, beforeEach } from "vitest";

// Env vars needed by serverUrl() guard — set before agent-runner is loaded
process.env.NEXT_PUBLIC_SUPABASE_URL ??= "https://test.supabase.co";

// ---------------------------------------------------------------------------
// Mock all heavy dependencies so agent-runner loads without side effects.
// Use vi.hoisted() for variables referenced inside vi.mock() factories
// (vitest hoists vi.mock to the top of the file before let/const execute).
// ---------------------------------------------------------------------------

const { mockFrom, mockRpc, mockQuery, mockReadFileSync } = vi.hoisted(() => ({
  mockFrom: vi.fn(),
  mockRpc: vi.fn(),
  mockQuery: vi.fn(),
  mockReadFileSync: vi.fn(),
}));

vi.mock("@anthropic-ai/claude-agent-sdk", () => ({
  query: mockQuery,
  tool: vi.fn((_name: string, _desc: string, _schema: unknown, handler: Function) => ({
    name: _name,
    handler,
  })),
  createSdkMcpServer: vi.fn((opts: { name: string; tools: unknown[] }) => ({
    type: "sdk",
    name: opts.name,
    instance: { tools: opts.tools },
  })),
}));

vi.mock("fs", async (importOriginal) => {
  const actual = await importOriginal<typeof import("fs")>();
  return {
    ...actual,
    readFileSync: mockReadFileSync,
  };
});

vi.mock("@supabase/supabase-js", () => ({
  createClient: vi.fn(() => ({ from: mockFrom })),
}));

// PR-B (#3244 §1.5.1): tenant-client factory; route through the same
// mockFrom chain so existing assertions still apply.
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({ from: mockFrom, rpc: mockRpc })),
  mintFounderJwt: vi.fn(),
  RuntimeAuthError: class RuntimeAuthError extends Error {
    cause: string;
    constructor(cause: string, msg: string) {
      super(msg);
      this.name = "RuntimeAuthError";
      this.cause = cause;
    }
  },
}));

vi.mock("@sentry/nextjs", () => ({ captureException: vi.fn() }));
vi.mock("../server/ws-handler", () => ({ sendToClient: vi.fn() }));
vi.mock("../server/logger", () => ({
  createChildLogger: () => ({
    info: vi.fn(),
    warn: vi.fn(),
    error: vi.fn(),
  }),
}));
vi.mock("../server/byok", () => ({
  // PR-B (#3244 §1.4.2): decryptKey* now return Buffer (zeroize-on-finally).
  decryptKey: vi.fn(() => Buffer.from("sk-test-key", "utf8")),
  decryptKeyLegacy: vi.fn(() => Buffer.from("sk-test-key", "utf8")),
  zeroize: vi.fn(),
  encryptKey: vi.fn(),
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
vi.mock("../server/sandbox-hook", () => ({
  createSandboxHook: vi.fn(() => vi.fn()),
}));
vi.mock("../server/review-gate", () => ({
  // Default to "Approve" so gated tools pass through in wiring tests.
  // Tiered gating behavior is tested in canusertool-tiered-gating.test.ts.
  abortableReviewGate: vi.fn().mockResolvedValue("Approve"),
  validateSelection: vi.fn(),
  extractReviewGateInput: vi.fn(),
  buildReviewGateResponse: vi.fn(),
  MAX_SELECTION_LENGTH: 200,
  REVIEW_GATE_TIMEOUT_MS: 300_000,
}));
vi.mock("../server/domain-leaders", () => {
  const leaders = [{ id: "cpo", name: "CPO", title: "Chief Product Officer", description: "Product" }];
  return {
    DOMAIN_LEADERS: leaders,
    ROUTABLE_DOMAIN_LEADERS: leaders,
  };
});
vi.mock("../server/domain-router", () => ({ routeMessage: vi.fn() }));
vi.mock("../server/session-sync", () => ({
  syncPull: vi.fn(async () => ({ heldFiles: 0, onRecovered: 0, pullReason: null, checkedAt: null })),
  syncPush: vi.fn(),
}));
vi.mock("../server/github-api", () => ({
  githubApiGet: vi.fn().mockResolvedValue({ default_branch: "main" }),
  githubApiGetText: vi.fn().mockResolvedValue(""),
  githubApiPost: vi.fn().mockResolvedValue(null),
}));
vi.mock("../server/service-tools", () => ({
  plausibleCreateSite: vi.fn(),
  plausibleAddGoal: vi.fn(),
  plausibleGetStats: vi.fn(),
}));
vi.mock("../server/observability", () => ({
  reportSilentFallback: vi.fn(),
  reportSilentFallbackWarning: vi.fn(),
}));

vi.mock("../server/workspace-binding-gate", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/workspace-binding-gate")>()),
  assertActiveWorkspaceBound: vi.fn(async () => {}),
}));

vi.mock("@/server/github/customer-bindings", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/github/customer-bindings")>()),
  assertCustomerInstallationBound: vi.fn(async () => {}),
}));

import { startAgentSession } from "../server/agent-runner";
import { CREDENTIALS_PROMPT_DIRECTIVE } from "../server/soleur-go-runner";
import { AGENT_AUTH_ENV_VARS, deriveOpencodeCredentialEnvVars } from "../server/agent-auth-env-vars";
import { OPENCODE_PRODUCTION_ROUTES } from "../server/opencode-route-config";
import {
  DEFAULT_API_KEY_ROW,
  createSupabaseMockImpl,
  createQueryMock,
  registeredPlatformTools,
} from "./helpers/agent-runner-mocks";

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function setupSupabaseMock(
  userData: Record<string, unknown>,
  serviceTokenRows?: Record<string, unknown>[],
) {
  createSupabaseMockImpl(mockFrom, { userData, apiKeyRows: serviceTokenRows, mockRpc });
  // The legacy no-verdict card is Owner-only (#12597); the shared rpc mock answers null for this RPC.
  const base = mockRpc.getMockImplementation()!;
  mockRpc.mockImplementation((fnName: string, ...rest: unknown[]) =>
    fnName === "is_workspace_owner" ? Promise.resolve({ data: true, error: null }) : base(fnName, ...rest),
  );
}

function setupQueryMockImmediate() {
  createQueryMock(mockQuery);
}

// #11303: `allowedTools` now holds only auto-approve tools, so "is this tool registered?" is asked of the server via the
// shared `registeredPlatformTools` helper (helpers/agent-runner-mocks.ts).

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

describe("agent-runner MCP tool wiring", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    // Return plugin.json with MCP server entries when readFileSync is called
    mockReadFileSync.mockImplementation((filePath: string) => {
      if (String(filePath).includes("plugin.json")) {
        return JSON.stringify({
          mcpServers: {
            context7: { type: "http", url: "https://mcp.context7.com/mcp" },
            cloudflare: { type: "http", url: "https://mcp.cloudflare.com/mcp" },
            vercel: { type: "http", url: "https://mcp.vercel.com" },
            stripe: { type: "http", url: "https://mcp.stripe.com" },
          },
        });
      }
      throw new Error(`ENOENT: no such file ${filePath}`);
    });
  });

  test("passes mcpServers to query() when user has installationId and repo_url", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    expect(mockQuery).toHaveBeenCalledOnce();
    const options = mockQuery.mock.calls[0][0].options;

    // mcpServers should contain soleur_platform
    expect(options.mcpServers).toBeDefined();
    expect(options.mcpServers.soleur_platform).toBeDefined();

    // The gated GitHub write tools are registered but NOT pre-approved (#11303): the SDK would run a pre-approved
    // tool before consulting canUseTool, so the review card would never appear. Read tools stay pre-approved.
    expect(registeredPlatformTools(options)).toEqual(
      expect.arrayContaining(["create_pull_request", "create_issue", "github_read_ci_status"]),
    );
    expect(options.allowedTools).not.toContain("mcp__soleur_platform__create_pull_request");
    expect(options.allowedTools).not.toContain("mcp__soleur_platform__create_issue");
    expect(options.allowedTools).toContain("mcp__soleur_platform__github_read_ci_status");
  });

  test("omits GitHub platform tools when user has no installationId", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: null,
      github_installation_id: null,
      repo_url: null,
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    expect(mockQuery).toHaveBeenCalledOnce();
    const options = mockQuery.mock.calls[0][0].options;

    // KB share tools register unconditionally (#2309) so mcpServers is
    // defined — but the GitHub-specific tool names must not appear.
    expect(registeredPlatformTools(options)).not.toContain("create_pull_request");
    expect(registeredPlatformTools(options)).not.toContain("github_read_ci_status");
    expect(options.allowedTools).not.toContain("mcp__soleur_platform__github_read_ci_status");
  });

  test("canUseTool allows registered platform MCP tools", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    const canUseTool = options.canUseTool!;

    // Registered platform tool should be allowed
    const result = await canUseTool(
      "mcp__soleur_platform__create_pull_request",
      { head: "feat-branch", base: "main", title: "test" },
      { signal: new AbortController().signal },
    );
    expect(result.behavior).toBe("allow");
  });

  test("canUseTool denies unregistered mcp__ tools", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    const canUseTool = options.canUseTool!;

    // Unregistered MCP tool should be denied (not blanket mcp__ allow)
    const result = await canUseTool(
      "mcp__other_server__dangerous_tool",
      {},
      { signal: new AbortController().signal },
    );
    expect(result.behavior).toBe("deny");
  });

  test("omits GitHub platform tools when repo_url owner contains URL-encoded traversal", async () => {
    // %2F decodes to '/' inside a segment — the regex rejects '%'
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/..%2F..%2Fetc/passwd",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    expect(mockQuery).toHaveBeenCalledOnce();
    const options = mockQuery.mock.calls[0][0].options;
    expect(registeredPlatformTools(options)).not.toContain("create_pull_request");
  });

  test("omits GitHub platform tools when repo_url has missing segments", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/owner-only",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    expect(mockQuery).toHaveBeenCalledOnce();
    const options = mockQuery.mock.calls[0][0].options;
    expect(registeredPlatformTools(options)).not.toContain("create_pull_request");
  });

  test("omits GitHub platform tools when repo_url is not a valid URL", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "not-a-url",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    expect(mockQuery).toHaveBeenCalledOnce();
    const options = mockQuery.mock.calls[0][0].options;
    expect(registeredPlatformTools(options)).not.toContain("create_pull_request");
  });

  test("omits GitHub platform tools when repo_url owner contains special characters", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/owner%2F..%2F/repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    expect(mockQuery).toHaveBeenCalledOnce();
    const options = mockQuery.mock.calls[0][0].options;
    expect(registeredPlatformTools(options)).not.toContain("create_pull_request");
  });

  test("canUseTool allows plugin MCP tools from registered servers", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    const canUseTool = options.canUseTool!;

    // Plugin MCP tool from a server registered in plugin.json should be allowed
    const result = await canUseTool(
      "mcp__plugin_soleur_cloudflare__zones_list",
      {},
      { signal: new AbortController().signal },
    );
    expect(result.behavior).toBe("allow");
  });

  test("canUseTool denies plugin MCP tools from unregistered servers", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    const canUseTool = options.canUseTool!;

    // Plugin MCP tool from an unregistered server should be denied
    const result = await canUseTool(
      "mcp__plugin_soleur_unknown__hack",
      {},
      { signal: new AbortController().signal },
    );
    expect(result.behavior).toBe("deny");
  });

  test("canUseTool denies non-plugin mcp__ tools", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    const canUseTool = options.canUseTool!;

    // Non-plugin MCP tool should still be denied
    const result = await canUseTool(
      "mcp__random_server__dangerous_tool",
      {},
      { signal: new AbortController().signal },
    );
    expect(result.behavior).toBe("deny");
  });

  test("allowedTools includes plugin MCP wildcard patterns", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;

    // allowedTools should include wildcard patterns for plugin MCP servers
    expect(options.allowedTools).toContain("mcp__plugin_soleur_cloudflare__*");
    expect(options.allowedTools).toContain("mcp__plugin_soleur_context7__*");
    expect(options.allowedTools).toContain("mcp__plugin_soleur_vercel__*");
    expect(options.allowedTools).toContain("mcp__plugin_soleur_stripe__*");
  });

  test("canUseTool still denies non-mcp unrecognized tools", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: null,
      github_installation_id: null,
      repo_url: null,
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    const canUseTool = options.canUseTool!;

    // Unknown non-mcp tools should still be denied
    const result = await canUseTool(
      "SomeUnknownTool",
      {},
      { signal: new AbortController().signal },
    );
    expect(result.behavior).toBe("deny");
  });

  test("platformToolNames includes Plausible tools when user has PLAUSIBLE_API_KEY", async () => {
    const plausibleRow = {
      ...DEFAULT_API_KEY_ROW,
      id: "key-plausible",
      provider: "plausible",
    };
    setupSupabaseMock(
      {
        workspace_path: "/tmp/test-workspace",
        repo_status: "ready",
        github_installation_id: 12345,
        repo_url: "https://github.com/alice/my-repo",
      },
      [DEFAULT_API_KEY_ROW, plausibleRow],
    );
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    // Registered, but gated (the user's own account-wide PLAUSIBLE_API_KEY, no per-site scoping) and therefore NOT pre-approved (#11303).
    expect(registeredPlatformTools(options)).toEqual(
      expect.arrayContaining(["plausible_create_site", "plausible_add_goal", "plausible_get_stats"]),
    );
    expect(options.allowedTools).not.toContain("mcp__soleur_platform__plausible_create_site");
    expect(options.allowedTools).not.toContain("mcp__soleur_platform__plausible_add_goal");
    expect(options.allowedTools).not.toContain("mcp__soleur_platform__plausible_get_stats");
  });

  test("Plausible tools registered even without GitHub installation", async () => {
    const plausibleRow = {
      ...DEFAULT_API_KEY_ROW,
      id: "key-plausible",
      provider: "plausible",
    };
    setupSupabaseMock(
      {
        workspace_path: "/tmp/test-workspace",
        repo_status: null,
        github_installation_id: null,
        repo_url: null,
      },
      [DEFAULT_API_KEY_ROW, plausibleRow],
    );
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    expect(registeredPlatformTools(options)).toContain("plausible_create_site");
    // PR tool should NOT be registered (no GitHub installation)
    expect(registeredPlatformTools(options)).not.toContain("create_pull_request");
  });

  test("Plausible tools not registered when user has no PLAUSIBLE_API_KEY", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    expect(registeredPlatformTools(options)).not.toContain("plausible_create_site");
    expect(options.allowedTools ?? []).not.toContain("mcp__soleur_platform__plausible_create_site");
  });

  test("canUseTool allows Plausible MCP tools when registered", async () => {
    const plausibleRow = {
      ...DEFAULT_API_KEY_ROW,
      id: "key-plausible",
      provider: "plausible",
    };
    setupSupabaseMock(
      {
        workspace_path: "/tmp/test-workspace",
        repo_status: "ready",
        github_installation_id: 12345,
        repo_url: "https://github.com/alice/my-repo",
      },
      [DEFAULT_API_KEY_ROW, plausibleRow],
    );
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    const canUseTool = options.canUseTool!;

    const result = await canUseTool(
      "mcp__soleur_platform__plausible_create_site",
      { domain: "example.com" },
      { signal: new AbortController().signal },
    );
    expect(result.behavior).toBe("allow");
  });

  test("system prompt includes Connected Services with Plausible when user has PLAUSIBLE_API_KEY", async () => {
    const plausibleRow = {
      ...DEFAULT_API_KEY_ROW,
      id: "key-plausible",
      provider: "plausible",
    };
    setupSupabaseMock(
      {
        workspace_path: "/tmp/test-workspace",
        repo_status: "ready",
        github_installation_id: 12345,
        repo_url: "https://github.com/alice/my-repo",
      },
      [DEFAULT_API_KEY_ROW, plausibleRow],
    );
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    expect(options.systemPrompt).toContain("## Connected Services");
    expect(options.systemPrompt).toContain("- Plausible: connected");
  });

  test("system prompt does NOT include Connected Services when user has no service tokens", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    // Only anthropic row exists (skipped by getUserServiceTokens) → no Connected Services
    expect(options.systemPrompt).not.toContain("## Connected Services");
  });

  // W1 (#9601): the Anthropic credential is withheld from sandboxed Bash, so an
  // agent that finds it empty must not ask the user to paste it into the chat.
  // The directive rides EVERY hosted session, with or without connected
  // services (the Concierge path carries the same constant: see
  // credentials-prompt-directive.test.ts).
  test("system prompt carries the Credentials directive when no service is connected", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    expect(options.systemPrompt).toContain(CREDENTIALS_PROMPT_DIRECTIVE);
    // Heading collision guard: this block must not masquerade as Connected Services.
    expect(options.systemPrompt).not.toContain("## Connected Services");
  });

  // The call site, not only the builder: what startAgentSession hands query()
  // must carry the credential deny (an override between the two would not be
  // seen by the builder-level tests).
  test("the sandbox startAgentSession hands query() carries the credential deny", async () => {
    setupSupabaseMock({
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    });
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const sandbox = mockQuery.mock.calls[0][0].options.sandbox as {
      credentials?: { envVars: { name: string; mode: string }[] };
    };
    // Builder-derived census (#14177): Anthropic names ∪ opencode derivation.
    expect((sandbox.credentials?.envVars ?? []).map((e) => e.name).sort()).toEqual(
      [...new Set([...AGENT_AUTH_ENV_VARS, ...deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES), "GITHUB_TOKEN"])].sort(),
    );
    for (const e of sandbox.credentials?.envVars ?? []) expect(e.mode).toBe("deny");
  });

  test("system prompt carries the Credentials directive alongside Connected Services", async () => {
    const plausibleRow = { ...DEFAULT_API_KEY_ROW, id: "key-plausible", provider: "plausible" };
    setupSupabaseMock(
      {
        workspace_path: "/tmp/test-workspace",
        repo_status: "ready",
        github_installation_id: 12345,
        repo_url: "https://github.com/alice/my-repo",
      },
      [DEFAULT_API_KEY_ROW, plausibleRow],
    );
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    expect(options.systemPrompt).toContain("## Connected Services");
    expect(options.systemPrompt).toContain(CREDENTIALS_PROMPT_DIRECTIVE);
  });

  test("system prompt omits Plausible from Connected Services when no Plausible token", async () => {
    const cloudflareRow = {
      ...DEFAULT_API_KEY_ROW,
      id: "key-cloudflare",
      provider: "cloudflare",
    };
    setupSupabaseMock(
      {
        workspace_path: "/tmp/test-workspace",
        repo_status: "ready",
        github_installation_id: 12345,
        repo_url: "https://github.com/alice/my-repo",
      },
      [DEFAULT_API_KEY_ROW, cloudflareRow],
    );
    setupQueryMockImmediate();

    await startAgentSession("11111111-1111-4111-8111-111111111111", "conv-1", "cpo");

    const options = mockQuery.mock.calls[0][0].options;
    expect(options.systemPrompt).toContain("## Connected Services");
    expect(options.systemPrompt).toContain("- Cloudflare: connected");
    expect(options.systemPrompt).not.toContain("- Plausible: connected");
  });

  test("#12668: a stored GitHub token is never decrypted, injected or named in the prompt; other tokens still arrive", async () => {
    const { getUserServiceTokens } = await import("../server/agent-runner");
    const { decryptKey } = await import("../server/byok");
    const { buildAgentEnv } = await import("../server/agent-env");
    const row = (provider: string) => ({ ...DEFAULT_API_KEY_ROW, id: `key-${provider}`, provider });
    const user = {
      workspace_path: "/tmp/test-workspace",
      repo_status: "ready",
      github_installation_id: 12345,
      repo_url: "https://github.com/alice/my-repo",
    };
    const id = "00000000-0000-4000-8000-000000000001";

    vi.mocked(decryptKey).mockClear();
    setupSupabaseMock(user, [DEFAULT_API_KEY_ROW, row("github"), row("cloudflare")]);
    expect(await getUserServiceTokens(id)).toEqual({ CLOUDFLARE_API_TOKEN: "sk-test-key" });
    expect(decryptKey).toHaveBeenCalledTimes(1);

    vi.mocked(buildAgentEnv).mockClear();
    setupSupabaseMock(user, [DEFAULT_API_KEY_ROW, row("github"), row("cloudflare")]);
    setupQueryMockImmediate();
    await startAgentSession(id, "conv-1", "cpo");
    expect(vi.mocked(buildAgentEnv).mock.calls[0]?.[1]).toEqual({ CLOUDFLARE_API_TOKEN: "sk-test-key" });
    // Nor does this runner hand its shell an App token, although the workspace has an installation.
    const extras = (vi.mocked(buildAgentEnv).mock.calls[0]?.[2] ?? {}) as Record<string, unknown>;
    expect(extras.ghToken).toBeUndefined();
    expect(extras.gitInstallationToken).toBeUndefined();
    const prompt: string = mockQuery.mock.calls[0][0].options.systemPrompt;
    expect(prompt).toContain("- Cloudflare: connected");
    expect(prompt).not.toContain("- GitHub: connected");
  });

  test("CTO T1 / W02: excludes openrouter from getUserServiceTokens (no decryption), buildAgentEnv args, and legacy prompt while keeping OPENROUTER_API_KEY denied in sandbox", async () => {
    const { getUserServiceTokens } = await import("../server/agent-runner");
    const { decryptKey } = await import("../server/byok");
    const { buildAgentEnv } = await import("../server/agent-env");
    const openrouterRow = {
      ...DEFAULT_API_KEY_ROW,
      id: "key-openrouter",
      provider: "openrouter",
    };
    const cloudflareRow = {
      ...DEFAULT_API_KEY_ROW,
      id: "key-cloudflare",
      provider: "cloudflare",
    };

    // Direct getUserServiceTokens check: mutation-kills deleting LEGACY_EXCLUDED_SERVICE_PROVIDERS
    vi.mocked(decryptKey).mockClear();
    setupSupabaseMock(
      {
        workspace_path: "/tmp/test-workspace",
        repo_status: "ready",
        github_installation_id: 12345,
        repo_url: "https://github.com/alice/my-repo",
      },
      [DEFAULT_API_KEY_ROW, openrouterRow, cloudflareRow],
    );
    const loadedTokens = await getUserServiceTokens("00000000-0000-4000-8000-000000000001");
    expect(loadedTokens).toEqual({ CLOUDFLARE_API_TOKEN: "sk-test-key" });
    expect(loadedTokens).not.toHaveProperty("OPENROUTER_API_KEY");
    expect(decryptKey).toHaveBeenCalledTimes(1);

    // Full startAgentSession check: only openrouter + anthropic -> empty serviceTokens passed to buildAgentEnv & no Connected Services heading
    vi.mocked(buildAgentEnv).mockClear();
    setupSupabaseMock(
      {
        workspace_path: "/tmp/test-workspace",
        repo_status: "ready",
        github_installation_id: 12345,
        repo_url: "https://github.com/alice/my-repo",
      },
      [DEFAULT_API_KEY_ROW, openrouterRow],
    );
    setupQueryMockImmediate();

    await startAgentSession("00000000-0000-4000-8000-000000000001", "conv-1", "cpo");

    const buildEnvCall = vi.mocked(buildAgentEnv).mock.calls[0];
    expect(buildEnvCall?.[1]).toEqual({});
    const options = mockQuery.mock.calls[0][0].options;
    expect(options.systemPrompt).not.toContain("## Connected Services");
    expect(options.systemPrompt).not.toContain("OpenRouter");
    const sandbox = options.sandbox as {
      credentials?: { envVars: { name: string; mode: string }[] };
    };
    expect(sandbox.credentials?.envVars).toContainEqual({
      name: "OPENROUTER_API_KEY",
      mode: "deny",
    });
  });
});
