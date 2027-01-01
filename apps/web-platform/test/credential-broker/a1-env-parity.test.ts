
// #11637, CLO A-1 and Q12: with the credential broker code present, the SDK session's proxy variables are what they were
// before it, on the four paths of the broker flag, and no process, CA or certificate is created.
//
// PR-3b2 Phase 6 (R6, F2, AC-L15; CTO fork 4) wired the one caller: an entitled, repo-lifecycle session reads the flag exactly
// ONCE, before the session-env mint, through the B-1 seam's posture, and ZERO times while the SDK options are built (the count
// at the forwarder spawn equals the count at the query). The off / throws / fell-back rows are then byte-equal to the golden,
// and a flag-on session (B-1 refuses every session until PR-3c) mints nothing and keeps today's no-token env.
import { describe, it, expect, vi, beforeEach } from "vitest";

const h = vi.hoisted(() => ({
  entitled: true,
  /** Review R-G: the web-access read fails (an RPC error), so the real fail-closed reader resolves false. */
  webBlip: false,
  brokerFlag: (async () => ({ value: false, fellBack: false })) as () => Promise<{ value: boolean; fellBack: boolean }>,
  brokerReads: 0,
  readsAtSpawn: -1,
  readsAtWebLeg: -1,
  installationId: null as number | null,
  spawnForwarder: vi.fn(),
  processes: [] as string[],
  writes: [] as string[],
}));

// The process starts and file writes listed below are recorded (and still run).
function record<T extends Record<string, unknown>>(actual: T, names: string[], into: () => string[]): T {
  const out: Record<string, unknown> = { ...actual };
  for (const n of names) {
    const fn = actual[n];
    if (typeof fn !== "function") continue;
    out[n] = (...a: unknown[]) => {
      into().push(`${n} ${String(a[0])}`);
      return (fn as (...x: unknown[]) => unknown)(...a);
    };
  }
  return out as T;
}
vi.mock("node:child_process", async (importOriginal) => {
  const actual = await importOriginal<typeof import("node:child_process")>();
  const w = record(actual, ["spawn", "spawnSync", "exec", "execSync", "execFile", "execFileSync", "fork"], () => h.processes);
  return { ...w, default: w };
});
vi.mock("node:fs", async (importOriginal) => {
  const actual = await importOriginal<typeof import("node:fs")>();
  const w = record(actual, ["writeFileSync", "writeFile", "appendFileSync", "createWriteStream", "copyFileSync", "openSync", "mkdirSync", "symlinkSync"], () => h.writes);
  return { ...w, default: w };
});
vi.mock("node:fs/promises", async (importOriginal) => {
  const actual = await importOriginal<typeof import("node:fs/promises")>();
  const w = record(actual, ["writeFile", "appendFile", "copyFile", "open", "mkdir", "symlink"], () => h.writes);
  return { ...w, default: w };
});

// The broker flag: every reader of it is counted, whatever path it takes.
vi.mock("@/lib/feature-flags/server", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/feature-flags/server")>();
  const broker = async () => {
    h.brokerReads += 1;
    return h.brokerFlag();
  };
  return {
    ...actual,
    readCredentialBrokerFlagDetailed: broker,
    readRuntimeFlagDetailed: (name: string, id: never) => (name === "credential-broker" ? broker() : actual.readRuntimeFlagDetailed(name as never, id)),
    getRuntimeFlag: async (name: string, id: never) =>
      name === "credential-broker" ? (await broker()).value : actual.getRuntimeFlag(name as never, id),
  };
});

process.env.NEXT_PUBLIC_SUPABASE_URL ??= "https://test.supabase.co";
process.env.NEXT_PUBLIC_APP_URL ??= "https://app.soleur.ai";

const {
  mockQuery,
  mockApplyPrefillGuard,
  mockGetUserApiKey,
  mockGetUserServiceTokens,
  mockPatchWorkspacePermissions,
  mockReportSilentFallback,
  mockSendToClient,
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
  mockSendToClient: vi.fn(),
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

vi.mock("@/server/agent-sandbox-seccomp", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/agent-sandbox-seccomp")>()),
  checkSeccompAgreement: vi.fn(),
}));
vi.mock("@/server/agent-runner-sandbox-config", () => ({
  buildAgentSandboxConfig: mockBuildAgentSandboxConfig,
}));


vi.mock("@/server/sandbox-hook", () => ({
  createSandboxHook: vi.fn(() => async () => ({})),
}));

vi.mock("@/server/resolve-installation-id", () => ({
  resolveInstallationId: vi.fn(async () => h.installationId),
}));
vi.mock("@/server/github-app", () => ({
  generateInstallationToken: vi.fn(async () => "ghs_test"),
  getInstallationAccount: vi.fn(async () => ({ login: "acme", id: 1, type: "Organization" })),
  findRepoOwnerInstallationForUser: vi.fn(async () => ({ installationId: null, outcome: "not-member" })),
  findRepoInstallation: vi.fn(async () => null),
}));
vi.mock("@/server/github/customer-bindings", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/github/customer-bindings")>()),
  assertCustomerInstallationBound: vi.fn(async () => {}),
}));
vi.mock("@/server/git-auth", () => ({
  writeAskpassScriptTo: vi.fn(() => "/tmp/ws/.askpass-test.sh"),
  cleanupAskpassScript: vi.fn(),
}));
vi.mock("@/server/resolve-bash-autonomous", () => ({
  resolveBashAutonomous: vi.fn(async () => false),
}));

vi.mock("@/server/resolve-web-egress", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/resolve-web-egress")>();
  return {
    // CTO R3: one microtask in, every leg of the cold-dispatch Promise.all has been started; record whether the broker read was.
    // Review R-G: a blip row runs the REAL fail-closed reader over a tenant whose RPC answers an error.
    resolveWebEgress: async (...a: Parameters<typeof actual.resolveWebEgress>) => {
      await Promise.resolve();
      h.readsAtWebLeg = h.brokerReads;
      return h.webBlip ? actual.resolveWebEgress(...a) : h.entitled;
    },
    resolveWebEgressStrict: async () => h.entitled,
  };
});
vi.mock("@/server/egress-forwarder", () => ({
  markEgressRevoked: vi.fn(),
  EgressRevokedError: class extends Error {},
  egressRevocationEpoch: () => 0,
  isEgressRevoked: () => false,
  spawnEgressForwarder: h.spawnForwarder,
  armEgressForwarder: vi.fn(),
  teardownEgressForwarder: vi.fn(),
  reapOrphanEgressForwarders: vi.fn(),
  hasEgressForwarder: vi.fn(() => false),
  egressForwarderWorkspaceId: vi.fn(() => undefined),
  isEgressForwarderLive: () => true,
}));
vi.mock("@/server/resolve-autonomous-ack", () => ({
  resolveAutonomousAck: vi.fn(async () => null),
}));
vi.mock("@/server/resolve-workspace-owner", () => ({
  resolveIsWorkspaceOwner: vi.fn(async () => false),
}));

vi.mock("@/server/current-repo-url", () => {
  // One shared impl keeps the two views of the same read from diverging
  // (#9556 — the SUT calls the degrade-aware variant).
  // An installation comes with its repository: since #12668 no token is minted without one, so a "no mint" row would
  // otherwise pass for the wrong reason.
  const repoUrl = async () => (h.installationId === null ? null : "https://github.com/acme/app");
  return {
    getCurrentRepoUrl: vi.fn(repoUrl),
    readCurrentRepoUrlResult: vi.fn(async () => ({
      url: await repoUrl(),
      degraded: false,
    })),
    // #5394 — gate reads repo readiness; default ready so dispatch is not blocked.
    getCurrentRepoStatus: vi.fn(async () => ({
      repoStatus: "ready",
      repoError: null,
    })),
  };
});
vi.mock("@/server/ensure-workspace-repo", () => ({
  ensureWorkspaceRepoCloned: vi.fn(async () => undefined),
  ensureWorkspaceDirExists: vi.fn(async () => undefined),
}));

// The fixture path has no `.git`; the readiness gate is not under test here.
vi.mock("@/server/git-worktree-validity", async (orig) => ({
  ...(await orig<typeof import("@/server/git-worktree-validity")>()),
  probeGitWorktreeShape: () => ({ kind: "dir-valid" }),
  isReadyGitWorkTree: () => true,
  isValidGitWorkTree: () => true,
  evaluateAgentReadiness: async () => "ready",
}));

vi.mock("@/server/permission-callback", () => ({
  createCanUseTool: vi.fn(() => async () => ({ behavior: "allow" })),
}));

// #14806: no disconnect is recorded, so the leftover step finds nothing to do.
vi.mock("@/server/workspace-disconnect-record", () => ({
  readRepoDisconnectedAt: vi.fn(async () => ({ ok: true, atMs: null })),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
  hashUserId: (id: string) => `hash-${id}`,
  warnSilentFallback: vi.fn(),
  // #12704 obs F7: the stored held-count read warns through the debounced warning mirror.
  mirrorWarnWithDebounce: vi.fn(),
  // #3369: mirrorWithDebounce extracted to observability.
  // These dispatcher tests do not exercise the debounce TTL, so
  // the stub forwards every call straight through to the spy.
  mirrorWithDebounce: mockReportSilentFallback,
  __resetMirrorDebounceForTests: vi.fn(),
  MIRROR_DEBOUNCE_MS: 5 * 60 * 1000,
}));

vi.mock("@supabase/supabase-js", () => ({
  createClient: vi.fn(() => ({ from: mockSupabaseFrom })),
}));

vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () =>
    h.webBlip ? { from: mockSupabaseFrom, rpc: async () => ({ data: null, error: { message: "synthetic rpc blip" } }) } : { from: mockSupabaseFrom },
  ),
  mintFounderJwt: vi.fn(),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));

vi.mock("@/server/workspace-resolver", async () => {
  const actual = await vi.importActual<typeof import("@/server/workspace-resolver")>(
    "@/server/workspace-resolver",
  );
  return {
    ...actual,
    resolveActiveWorkspacePath: mockResolveActiveWorkspacePath,
    // ADR-044 PR-1: factory resolves this directly before the Promise.all.
    resolveActiveWorkspace: async (_userId: string) => ({
      ok: true as const,
      workspaceId: "22222222-2222-4222-8222-222222222222",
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

import { readFileSync } from "node:fs";
import { realSdkQueryFactory } from "@/server/cc-dispatcher";
import { AGENT_ENV_ALLOWLIST } from "@/server/agent-env";
import { WEB_EGRESS_NO_PROXY } from "@/server/sandbox-network-access";
import { generateInstallationToken } from "@/server/github-app";
import { egressChainStatus } from "@/server/egress-chain";
import { writeAskpassScriptTo } from "@/server/git-auth";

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

const WORKSPACE_ID = "22222222-2222-4222-8222-222222222222";
const TOKEN = "synthetic-forwarder-token";
const PORT = 43210;
const SIX = ["HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy"] as const;

/** The golden, spelled out: an edit to the production list must be made here too, by hand. */
const PROXY_URL = `http://${WORKSPACE_ID}:${TOKEN}@127.0.0.1:${PORT}`;
const NO_PROXY =
  "localhost,127.0.0.1,::1,api.anthropic.com,mcp-proxy.anthropic.com,statsig.anthropic.com,*.sentry.io,*.datadoghq.com,*.supabase.co,*.supabase.in,api.stripe.com,github.com,*.github.com";
const GOLDEN = {
  HTTP_PROXY: PROXY_URL,
  HTTPS_PROXY: PROXY_URL,
  NO_PROXY,
  http_proxy: PROXY_URL,
  https_proxy: PROXY_URL,
  no_proxy: NO_PROXY,
};
/** Every variable the session env carries beyond the ambient allowlist: a new TLS, CA or git-config variable is an edit here. */
const SESSION_KEYS = [
  "ANTHROPIC_API_KEY", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS", "CLAUDE_CODE_TMPDIR", "CLAUDE_PLUGIN_ROOT", "DISABLE_AUTOUPDATER",
  "DISABLE_TELEMETRY", "GH_TELEMETRY", "GIT_CONFIG_COUNT", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_KEY_0", "GIT_CONFIG_NOSYSTEM", "GIT_CONFIG_VALUE_0",
  "LAUNCH_CHECK_HEADLESS", "SOLEUR_DISABLE_DESTRUCTIVE_GUARD", "SOLEUR_DISABLE_OPERATOR_STAGE_APPROVAL_HOOK",
  "SOLEUR_DISABLE_REVIEW_SEAT_GUARD", "SOLEUR_DISABLE_UNKEPT_PROMISE_HOOK",
];
/** The ambient allowlist, spelled out (plan Guard 4 row 4): never imported, so a name added to production is an edit here too. */
const AMBIENT = ["HOME", "PATH", "NODE_ENV", "LANG", "LC_ALL", "TERM", "USER", "SHELL", "TMPDIR", "SOLEUR_BWRAP_SECCOMP_BPF"] as const;
const ambient = new Set<string>(AMBIENT);
/** The exact key set, and the one git-config override (whose name could otherwise be swapped for an `http.ssl*` one). */
function expectSessionKeys(env: Record<string, string>, entitled: boolean) {
  expect(Object.keys(env).filter((k) => !ambient.has(k)).sort()).toEqual([...SESSION_KEYS, ...(entitled ? SIX : [])].sort());
  expect([env.GIT_CONFIG_COUNT, env.GIT_CONFIG_KEY_0]).toEqual(["1", "safe.bareRepository"]);
}
const CERT = /\.(pem|crt|cer|key|p12|pfx|csr|srl)\b|openssl|keytool|mkcert|iron-?proxy|\bca[-_.]/i;

const FLAG = {
  off: async () => ({ value: false, fellBack: false }),
  "read throws": async () => {
    throw new Error("flag service down");
  },
  "fell back, mirror 0": async () => ({ value: false, fellBack: true }),
  "fell back, mirror 1": async () => ({ value: true, fellBack: true }),
  on: async () => ({ value: true, fellBack: false }),
};
/** The env mirror the posture consults after an unreadable read (CTO R1); the "mirror 1" rows set it. */
const setMirror = (on: boolean) => {
  if (on) process.env.FLAG_CREDENTIAL_BROKER = "1";
  else delete process.env.FLAG_CREDENTIAL_BROKER;
};

function queryOptions(): { hooks: Record<string, unknown>; systemPrompt: string } {
  return mockQuery.mock.calls[0]?.[0].options as { hooks: Record<string, unknown>; systemPrompt: string };
}

async function sessionEnv(): Promise<Record<string, string>> {
  await realSdkQueryFactory(makeArgs());
  expect(mockQuery).toHaveBeenCalledTimes(1);
  const options = mockQuery.mock.calls[0]?.[0].options as { env: Record<string, string>; pathToClaudeCodeExecutable?: string };
  expect(options.env.ANTHROPIC_API_KEY).toBe("fake-byok-key");
  return options.env;
}

beforeEach(() => {
  vi.clearAllMocks();
  h.entitled = true;
  h.webBlip = false;
  h.brokerReads = 0;
  h.readsAtSpawn = -1;
  h.readsAtWebLeg = -1;
  setMirror(false);
  h.installationId = null;
  h.processes.length = 0;
  h.writes.length = 0;
  h.spawnForwarder.mockImplementation(async () => {
    h.readsAtSpawn = h.brokerReads;
    return { token: TOKEN, port: PORT, pid: 1 };
  });
  for (const k of SIX) delete process.env[k];
  mockGetUserApiKey.mockResolvedValue("sk-test");
  mockGetUserServiceTokens.mockResolvedValue({});
  mockBuildAgentSandboxConfig.mockReturnValue({
    enabled: true,
    failIfUnavailable: true,
    autoAllowBashIfSandboxed: false,
    allowUnsandboxedCommands: false,
    enableWeakerNestedSandbox: true,
    network: { allowedDomains: [], allowManagedDomainsOnly: true },
    filesystem: { allowWrite: [WORKSPACE_PATH], denyRead: ["/workspaces", "/proc"] },
  });
  mockQuery.mockReturnValue(makeFakeQuery());
  setupSupabaseMockReturning(WORKSPACE_PATH);
  mockApplyPrefillGuard.mockImplementation(async ({ resumeSessionId }) => ({ safeResumeSessionId: resumeSessionId }));
});

// A-1 restated (CTO R1): zero env difference at flag 0, not zero reads. Every repo-lifecycle session now reads the flag once,
// in the cold-dispatch Promise.all; at flag 0 (and on an unreadable read with the mirror at 0) the env is byte-identical.
/** The mints whose token goes into the session's shell. The server's own reads of the repository mint too, without a scope. */
const shellMints = () => vi.mocked(generateInstallationToken).mock.calls.filter(([, , o]) => o?.expectRepository !== undefined);

describe("A-1: the SDK proxy variables with the broker code present", () => {
  it.each(["off", "read throws", "fell back, mirror 0"] as const)("entitled, broker flag %s (mirror 0): zero env difference", async (path) => {
    h.brokerFlag = FLAG[path];
    const env = await sessionEnv();
    expect(Object.fromEntries(SIX.map((k) => [k, env[k]]))).toEqual(GOLDEN);
    expectSessionKeys(env, true);
    expect(h.spawnForwarder).toHaveBeenCalledTimes(1);
    // One read, before the mint and the forwarder; none while the options are built.
    expect(h.brokerReads).toBe(1);
    expect(h.readsAtSpawn).toBe(1);
    // Flag off: no notice hook, so the failure event carries only the worktree hint (#14551) of every session.
    const hooks = queryOptions().hooks as Record<string, Array<{ hooks: unknown[] }>>;
    expect(hooks.PostToolUseFailure.map((e) => e.hooks.length)).toEqual([1]);
  });

  // CTO R1 (D1): an unreadable read while the env mirror is 1 never falls back to the unscoped mint, unless the store says that the workspace is not listed (P-1).
  it.each(["fell back, mirror 1", "read throws"] as const)("entitled, broker flag %s with the mirror at 1: refused flag-unreadable, no mint, the notice hook rides", async (path) => {
    h.brokerFlag = FLAG[path];
    h.installationId = 4242;
    setMirror(true);
    const env = await sessionEnv();
    expect(Object.fromEntries(SIX.map((k) => [k, env[k]]))).toEqual(GOLDEN);
    expect(shellMints()).toEqual([]);
    expect(env.GH_TOKEN).toBeUndefined();
    expect(env.GIT_INSTALLATION_TOKEN).toBeUndefined();
    expect(vi.mocked(writeAskpassScriptTo)).not.toHaveBeenCalled();
    expect(h.brokerReads).toBe(1);
    const hooks = queryOptions().hooks as Record<string, Array<{ matcher: string; hooks: unknown[] }>>;
    expect(hooks.PostToolUseFailure.map((e) => [e.matcher, e.hooks.length])).toEqual([["Bash", 2]]);
  });

  // AC-B1 rows (CTO R1): flag on and web access off, or its read blipped to false, mints nothing. Review TD-N1: each row also
  // pins the refusal STAGE on the tombstone, so the rows go red when the dispatcher passes the posture a wrong web-access value
  // (B-1 refuses every session today, so "no mint" alone would still hold through `b1-refused`). Review R-G: the blip row
  // reaches false through the real fail-closed reader on a failed RPC, a different input path from a definitive off.
  const webRow = { "web access off": () => void (h.entitled = false), "web read blipped false": () => void (h.webBlip = true) };
  it.each(["web access off", "web read blipped false"] as const)("broker flag on, %s: no generateInstallationToken call, one read, no forwarder, refused web-off", async (path) => {
    webRow[path]();
    h.brokerFlag = FLAG.on;
    h.installationId = 4242;
    const env = await sessionEnv();
    expect(shellMints()).toEqual([]);
    expect(env.GH_TOKEN).toBeUndefined();
    expect(h.spawnForwarder).not.toHaveBeenCalled();
    expect(h.brokerReads).toBe(1);
    for (const k of SIX) expect(Object.hasOwn(env, k)).toBe(false);
    expect(egressChainStatus("conv-1")).toMatchObject({ cause: "refused", stage: "web-off" });
    const webReadReports = mockReportSilentFallback.mock.calls.filter(([, o]) => o?.feature === "resolve-web-egress" && o?.op === "rpc-read");
    expect(webReadReports).toHaveLength(path === "web read blipped false" ? 1 : 0);
    // A new conversation is refused too while web access is off; the web-access section says what helps (#11637).
    expect(queryOptions().systemPrompt).toContain("## GitHub access unavailable in this session");
    expect(queryOptions().systemPrompt).not.toContain("a new conversation may restore access");
  });

  it("AC-B1: read-failed with the mirror at 0 mints as today", async () => {
    h.brokerFlag = FLAG["read throws"];
    h.installationId = 4242;
    await sessionEnv();
    expect(shellMints()).toHaveLength(1);
  });

  // CTO R3: the broker read is a leg of the cold-dispatch Promise.all, not a serial read after it. A deferred read that
  // settles only after every other leg has: it had already started while those legs ran, and the dispatch still completes.
  it("the broker read starts inside the Promise.all (a deferred read settling after the other legs)", async () => {
    h.brokerFlag = () => new Promise((resolve) => setTimeout(() => resolve({ value: false, fellBack: false }), 30));
    h.installationId = 4242;
    const env = await sessionEnv();
    expect(h.readsAtWebLeg).toBe(1);
    expect(h.brokerReads).toBe(1);
    expect(Object.fromEntries(SIX.map((k) => [k, env[k]]))).toEqual(GOLDEN);
    expect(shellMints()).toHaveLength(1);
  });

  it("entitled, broker flag on (F2; the seam refuses every session): the six equal the golden, no mint, one read, the notice hook rides", async () => {
    h.brokerFlag = FLAG.on;
    h.installationId = 4242;
    const env = await sessionEnv();
    expect(Object.fromEntries(SIX.map((k) => [k, env[k]]))).toEqual(GOLDEN);
    expectSessionKeys(env, true);
    expect(env.GH_TOKEN).toBeUndefined();
    expect(env.GIT_INSTALLATION_TOKEN).toBeUndefined();
    expect(shellMints()).toEqual([]);
    expect(vi.mocked(writeAskpassScriptTo)).not.toHaveBeenCalled();
    expect(h.brokerReads).toBe(1);
    expect(h.readsAtSpawn).toBe(1);
    expect(h.processes).toEqual([]);
    expect(h.writes.filter((w) => CERT.test(w))).toEqual([]);
    const hooks = queryOptions().hooks as Record<string, Array<{ matcher: string; hooks: unknown[] }>>;
    expect(hooks.PostToolUseFailure.map((e) => [e.matcher, e.hooks.length])).toEqual([["Bash", 2]]);
    // Review TD-N1: an entitled session passes the posture web access ON, so it reaches the seam (b1-refused), never web-off.
    expect(egressChainStatus("conv-1")).toMatchObject({ cause: "refused", stage: "b1-refused" });
    // The chain root is denied to the session's sandboxed reads whenever the flag read on (CTO fork 9).
    expect(mockBuildAgentSandboxConfig.mock.calls[0]?.[1]).toMatchObject({ brokerChainRoot: "/dev/shm/soleur-egress-chain" });
    expect(mockBuildAgentSandboxConfig.mock.calls[0]?.[1]).not.toHaveProperty("brokerLiveHosts");
  });

  it("control: entitled, broker flag off, with an installation: today's mint runs (so the row above proves the skip)", async () => {
    h.brokerFlag = FLAG.off;
    h.installationId = 4242;
    const env = await sessionEnv();
    expect(shellMints()).toHaveLength(1);
    expect(env.GH_TOKEN).toBe("ghs_test");
    expect(h.brokerReads).toBe(1);
    expect(mockBuildAgentSandboxConfig.mock.calls[0]?.[1]).not.toHaveProperty("brokerChainRoot");
  });

  it("unentitled, broker flag on: one read, the golden unentitled env (the six keys absent), nothing forwarded", async () => {
    h.entitled = false;
    h.brokerFlag = FLAG.on;
    const env = await sessionEnv();
    for (const k of SIX) expect(Object.hasOwn(env, k)).toBe(false);
    expectSessionKeys(env, false);
    expect(h.spawnForwarder).not.toHaveBeenCalled();
    expect(h.brokerReads).toBe(1);
    expect(egressChainStatus("conv-1")).toMatchObject({ cause: "refused", stage: "web-off" });
  });

  it("the literal ambient list is the production allowlist, and the key check is built from the literal, never the import", () => {
    expect([...AGENT_ENV_ALLOWLIST].sort()).toEqual([...AMBIENT].sort());
    expect(readFileSync(__filename, "utf8")).toMatch(/^const ambient = new Set<string>\(AMBIENT\);$/m);
  });

  it("the golden's NO_PROXY is the production list, GitHub hosts included", () => {
    expect(WEB_EGRESS_NO_PROXY).toBe(NO_PROXY);
  });

  it.each([
    ["entitled, off", true, "off"],
    ["entitled, read throws", true, "read throws"],
    ["entitled, fell back", true, "fell back, mirror 0"],
    ["unentitled, on", false, "on"],
  ] as const)("%s: no process, no CA or certificate file", async (_n, entitled, path) => {
    h.entitled = entitled;
    h.brokerFlag = FLAG[path];
    const env = await sessionEnv();
    expect(h.processes).toEqual([]);
    expect(h.writes.filter((w) => CERT.test(w))).toEqual([]);
    // No CA is handed to the session either.
    expect(Object.keys(env).filter((k) => /CERT|_CA_|CA_BUNDLE|CAINFO|EXTRA_CA/i.test(k))).toEqual([]);
  });
});

describe("the recorders see what they claim to see", () => {
  it("a process start and a certificate write are recorded, through either module name", async () => {
    const cp = await import("node:child_process");
    const bare = await import("child_process");
    const fsMod = await import("node:fs");
    cp.spawnSync("true");
    bare.execFileSync("true");
    fsMod.writeFileSync("/dev/null", "");
    expect(h.processes).toEqual(["spawnSync true", "execFileSync true"]);
    expect(h.writes).toContain("writeFileSync /dev/null");
    expect(CERT.test("writeFileSync /run/session/ca.pem")).toBe(true);
  });
  it("a broker flag read is counted", async () => {
    h.brokerFlag = FLAG.on;
    const { resolveCredentialBrokerFlag } = await import("@/server/credential-broker/flag");
    await expect(resolveCredentialBrokerFlag({ workspaceId: WORKSPACE_ID })).resolves.toEqual({ on: true });
    expect(h.brokerReads).toBe(1);
  });
});
