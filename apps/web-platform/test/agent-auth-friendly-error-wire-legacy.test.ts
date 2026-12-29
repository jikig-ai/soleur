// #11086 wire test for the LEGACY runner (startAgentSession): a REAL createAgentAuthFailureProbe observes the RAW message at the
// loop top, then the friendly copy feeds the stream frame and the persisted row, and the key_invalid recovery frame follows
// stream_end. (The cc runner has its own wire test: agent-auth-friendly-error-wire.test.ts.)
import { describe, test, expect, vi, beforeEach } from "vitest";

process.env.NEXT_PUBLIC_SUPABASE_URL ??= "https://test.supabase.co";
process.env.NEXT_PUBLIC_APP_URL ??= "https://app.soleur.ai";

const {
  mockFrom,
  mockRpc,
  mockQuery,
  mockReadFileSync,
  mockApplyPrefillGuard,
  mockSendToClient,
  mockResolveUnixDeny,
  mockBuildAgentEnv,
  mockMakeAuthModeResolver,
  mockLogWarn,
  mockMessagesInsert,
  mockLogError,
  mockNotifyTaskCompleted,
  mockNotifyTaskStopped,
} = vi.hoisted(() => ({
  mockFrom: vi.fn(),
  mockRpc: vi.fn(),
  mockQuery: vi.fn(),
  mockReadFileSync: vi.fn(),
  mockApplyPrefillGuard: vi.fn(),
  mockSendToClient: vi.fn(),
  mockResolveUnixDeny: vi.fn(),
  mockBuildAgentEnv: vi.fn(),
  mockMakeAuthModeResolver: vi.fn(),
  mockLogWarn: vi.fn(),
  mockMessagesInsert: vi.fn(() => ({ error: null })),
  mockLogError: vi.fn(),
  mockNotifyTaskCompleted: vi.fn(),
  mockNotifyTaskStopped: vi.fn(),
}));

vi.mock("@anthropic-ai/claude-agent-sdk", () => ({
  query: mockQuery,
  tool: vi.fn(
    (_name: string, _desc: string, _schema: unknown, handler: Function) => ({
      name: _name,
      handler,
    }),
  ),
  createSdkMcpServer: vi.fn((opts: { name: string; tools: unknown[] }) => ({
    type: "sdk",
    name: opts.name,
    instance: { tools: opts.tools },
  })),
}));

vi.mock("fs", async (importOriginal) => {
  const actual = await importOriginal<typeof import("fs")>();
  return { ...actual, readFileSync: mockReadFileSync };
});

vi.mock("@supabase/supabase-js", () => ({
  createClient: vi.fn(() => ({ from: mockFrom, rpc: mockRpc })),
}));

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
vi.mock("../server/ws-handler", () => ({ sendToClient: mockSendToClient }));
// The "finished" nudge must be skipped for a terminal sign-in failure and still fire for an ordinary turn (control).
vi.mock("../server/notifications", () => ({
  notifyOfflineUser: vi.fn(),
  notifyTaskCompleted: mockNotifyTaskCompleted,
  notifyTaskStopped: mockNotifyTaskStopped,
}));
vi.mock("../server/logger", () => ({
  createChildLogger: () => ({
    info: vi.fn(),
    warn: mockLogWarn,
    error: mockLogError,
  }),
}));
vi.mock("../server/byok", () => ({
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
vi.mock("../server/agent-env", () => ({ buildAgentEnv: mockBuildAgentEnv, ALLOWED_SERVICE_ENV_VARS: new Set(["GITHUB_TOKEN", "STRIPE_SECRET_KEY"]) }));
vi.mock("../server/resolve-sandbox-unix-deny", () => ({ resolveSandboxUnixDeny: mockResolveUnixDeny }));
vi.mock("../server/sandbox-hook", () => ({
  createSandboxHook: vi.fn(() => vi.fn()),
}));
vi.mock("../server/review-gate", () => ({
  abortableReviewGate: vi.fn().mockResolvedValue("Approve"),
  validateSelection: vi.fn(),
  extractReviewGateInput: vi.fn(),
  buildReviewGateResponse: vi.fn(),
  MAX_SELECTION_LENGTH: 200,
  REVIEW_GATE_TIMEOUT_MS: 300_000,
}));
vi.mock("../server/domain-leaders", () => {
  const leaders = [
    {
      id: "cpo",
      name: "CPO",
      title: "Chief Product Officer",
      description: "Product",
    },
    { id: "cto", name: "CTO", title: "Chief Technology Officer", description: "Engineering" },
  ];
  return { DOMAIN_LEADERS: leaders, ROUTABLE_DOMAIN_LEADERS: leaders };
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
  hashUserId: vi.fn(() => "hashed"),
  reportSilentFallbackWarning: vi.fn(),
  warnSilentFallback: vi.fn(),
  mirrorWarnWithDebounce: vi.fn(),
  mirrorWithDebounce: vi.fn(),
}));
vi.mock("../server/agent-prefill-guard", () => ({
  applyPrefillGuard: mockApplyPrefillGuard,
}));
// Real; one row lets it pass in production to reach the relay check behind it.
vi.mock("../server/agent-shim-enforcement", { spy: true });
// The diagnostic's authMode resolver pulls the Supabase graph; stub it (the real resolver has its own test).
vi.mock("../server/agent-auth-mode", () => ({ makeAuthModeResolver: mockMakeAuthModeResolver }));
// #11591: these cases pin the subscription (oauth_token) copy and scheme, so the lease's mode resolver is
// pinned to the managed path here; the selection itself is driven through the REAL lease and the REAL binding
// resolver in byok-lease-auth-mode-binding.test.ts, not here.
const mockMakeConversationAuthModeResolver = vi.hoisted(() => vi.fn((..._args: unknown[]) => async () => "managed"));
vi.mock("../server/engine-binding-auth-mode", () => ({
  makeConversationAuthModeResolver: mockMakeConversationAuthModeResolver,
  readConversationBindingAuthMode: async () => null,
}));

vi.mock("../server/leader-document-resolver", { spy: true });
vi.mock("../server/pdf-chapter-router", { spy: true });
vi.mock("../server/quiet-window", { spy: true });
vi.mock("../server/current-repo-url", { spy: true });

import { sendUserMessage, startAgentSession } from "../server/agent-runner";
import { routeMessage } from "../server/domain-router";
import { resolveLeaderDocumentContext } from "../server/leader-document-resolver";
import { selectChapter } from "../server/pdf-chapter-router";
import { newAgentSessionsRefused } from "../server/quiet-window";
import { getCurrentRepoStatus } from "../server/current-repo-url";
import { abortSession } from "../server/agent-session-registry";
import { reportSilentFallback } from "../server/observability";
import * as Sentry from "@sentry/nextjs";
import { ByokLeaseError } from "../server/byok-lease";
import { AgentSessionsPausedError, assertShimEnforced } from "../server/agent-shim-enforcement";
import { authFailureCopy, authModeUnresolvedFrame } from "../server/agent-auth-user-message";
import {
  PROBE_UNAVAILABLE_WARNING,
  __resetAgentAuthDedupeForTests,
  __resetAgentAuthMatcherWarnForTests,
} from "../server/agent-auth-failure";
import {
  createSupabaseMockImpl,
  createQueryMock,
} from "./helpers/agent-runner-mocks";
import { AGENT_DEFAULT_MODEL } from "../server/agent-model-defaults";
import { CHAT_TURN_STOP_OP, createChatTurnTracker, stoppedTurnCopy } from "../server/chat-turn-stop";
import * as costMarker from "../server/claude-cost-marker";
import { warnSilentFallback } from "../server/observability";
import * as f from "./helpers/chat-turn-frames";

const BASE_USER_DATA = {
  workspace_path: "/tmp/test-workspace",
  repo_status: null,
  github_installation_id: null,
  repo_url: null,
};

const SEP = "\u00B7";
const USER = "44444444-4444-4444-8444-444444444444";
const CLI_TEXT = `Not logged in ${SEP} Please run /login`;

const authEmits = () =>
  vi.mocked(reportSilentFallback).mock.calls.filter((c) => (c[1] as { feature?: string })?.feature === "agent-auth");

const streamOf = (messages: unknown[]) =>
  mockQuery.mockReturnValue({
    async *[Symbol.asyncIterator]() {
      for (const m of messages) yield m;
    },
    next: vi.fn(),
    return: vi.fn(),
    throw: vi.fn(),
  } as never);

const cliAssistant = (text: string) => ({
  type: "assistant",
  message: { model: "<synthetic>", content: [{ type: "text", text }] },
  error: "authentication_failed",
  is_api_error_message: true,
  session_id: "sess-1",
});

const stream = (text: string) => [
  { type: "system", subtype: "init", apiKeySource: "none", session_id: "sess-1" },
  cliAssistant(text),
  { type: "result", session_id: "sess-1" },
];

type ConversationWrite = { payload: unknown; onlyIf: unknown };

/** The status that the row holds after these writes: one with a guard lands only when the guard allows the status before it. */
const rowStatus = (writes: ConversationWrite[], before = "active") =>
  writes.reduce((status, { payload, onlyIf }) => {
    const next = (payload as { status?: string }).status;
    const allowed = onlyIf === undefined || (onlyIf as [string, string[]])[1].includes(status);
    return next !== undefined && allowed ? next : status;
  }, before);

/** Payloads of every `conversations` update from here on. */
function recordConversationUpdates(): ConversationWrite[] {
  const writes: ConversationWrite[] = [];
  const base = mockFrom.getMockImplementation()!;
  mockFrom.mockImplementation((table: string) => {
    const chain = base(table);
    if (table !== "conversations") return chain;
    const update = (payload: unknown) => {
      const write = { payload, onlyIf: undefined as unknown };
      writes.push(write);
      const query = chain.update(payload);
      const guard = query.in.getMockImplementation() ?? (() => query);
      query.in.mockImplementation((column: string, values: unknown) => ((write.onlyIf = [column, values]), guard(column, values)));
      return query;
    };
    return { ...chain, update };
  });
  return writes;
}

const sent = () => mockSendToClient.mock.calls.map((c) => c[1] as { type: string; [k: string]: unknown });

describe("legacy runner — friendly CLI auth-failure reply (#11086)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetAgentAuthDedupeForTests();
    __resetAgentAuthMatcherWarnForTests();
    mockReadFileSync.mockImplementation((filePath: string) => {
      if (String(filePath).includes("plugin.json")) return JSON.stringify({ mcpServers: {} });
      throw new Error(`ENOENT: no such file ${filePath}`);
    });
    mockApplyPrefillGuard.mockImplementation(async ({ resumeSessionId }) => ({ safeResumeSessionId: resumeSessionId }));
    mockBuildAgentEnv.mockReturnValue({ ANTHROPIC_API_KEY: "sk-test-key" });
    mockResolveUnixDeny.mockResolvedValue(false);
    mockMakeAuthModeResolver.mockImplementation(() => async () => "api-key");
    createSupabaseMockImpl(mockFrom, { userData: BASE_USER_DATA, mockRpc, mockMessagesInsert });
  });

  test("streams and persists the friendly text, observes the RAW message, and sends key_invalid after stream_end", async () => {
    streamOf(stream(CLI_TEXT));
    await startAgentSession(USER, "conv-friendly", "cpo", "session-s");

    const friendly = authFailureCopy("not_logged_in", "api_key");
    const frames = sent();
    const textFrames = frames.filter((f) => f.type === "stream");
    expect(textFrames).toHaveLength(1);
    expect(textFrames[0].content).toBe(friendly);
    expect(JSON.stringify(frames)).not.toContain("Please run /login");

    // Order: stream_start, stream, stream_end, then the recovery frame.
    const kinds = frames.map((f) => f.type);
    const iEnd = kinds.indexOf("stream_end");
    const iErr = kinds.indexOf("error");
    expect(iEnd).toBeGreaterThan(kinds.indexOf("stream"));
    expect(iErr).toBeGreaterThan(iEnd);
    expect(frames[iErr]).toEqual({
      type: "error",
      message: friendly,
      errorCode: "key_invalid",
      credentialScheme: "api_key",
    });
    expect(kinds.filter((k) => k === "error")).toHaveLength(1);

    // The persisted assistant row carries the friendly text, never the raw line.
    const rows = (mockMessagesInsert.mock.calls as unknown as Array<[Record<string, unknown>]>).map((c) => c[0]);
    const assistantRows = rows.filter((r) => r?.role === "assistant");
    expect(assistantRows).toHaveLength(1);
    expect(assistantRows[0].content).toBe(friendly);

    // The REAL probe saw the original message: exactly one event, classified from the raw text.
    await vi.waitFor(() => expect(authEmits()).toHaveLength(1));
    expect((authEmits()[0][1] as unknown as { tags: { match_kind: string } }).tags.match_kind).toBe("not_logged_in");
  });

  test("an oauth_token lease gets the operator copy and scheme on the card, not the API-key copy", async () => {
    vi.stubEnv("CC_OAUTH_ENABLED", "1");
    try {
      mockBuildAgentEnv.mockReturnValue({ CLAUDE_CODE_OAUTH_TOKEN: "sk-test-oauth" });
      streamOf(stream(CLI_TEXT));
      await startAgentSession(USER, "conv-oauth-copy", "cpo", "session-s");
      // The lease is handed the resolver for THIS user and THIS conversation, in that order (both are strings).
      expect(mockMakeConversationAuthModeResolver).toHaveBeenCalledWith(USER, "conv-oauth-copy");
      const frames = sent();
      expect(frames.filter((f) => f.type === "stream")[0].content).toBe(authFailureCopy("not_logged_in", "oauth_token"));
      const err = frames.find((f) => f.type === "error");
      expect(err?.credentialScheme).toBe("oauth_token");
    } finally {
      vi.unstubAllEnvs();
    }
  });

  test("session_expired is bubble-only: friendly text, no recovery frame", async () => {
    streamOf(stream("Session expired. Please run /login to sign in again."));
    await startAgentSession(USER, "conv-expired", "cpo", "session-s");
    const frames = sent();
    expect(frames.filter((f) => f.type === "stream")[0].content).toBe(authFailureCopy("session_expired", "api_key"));
    expect(frames.some((f) => f.type === "error")).toBe(false);
  });

  test("a forged reply (non-synthetic model, no flag) is neither rewritten nor observed", async () => {
    streamOf([
      { type: "system", subtype: "init", apiKeySource: "ANTHROPIC_API_KEY", session_id: "sess-1" },
      { type: "assistant", message: { model: "claude-sonnet-4", content: [{ type: "text", text: CLI_TEXT }] }, session_id: "sess-1" },
      { type: "result", session_id: "sess-1" },
    ]);
    await startAgentSession(USER, "conv-forged", "cpo", "session-s");
    const frames = sent();
    expect(frames.filter((f) => f.type === "stream")[0].content).toBe(CLI_TEXT);
    expect(frames.some((f) => f.type === "error")).toBe(false);
    await vi.waitFor(() => expect(mockSendToClient.mock.calls.some((c) => (c[1] as { type: string }).type === "stream_end")).toBe(true));
    await new Promise((r) => setTimeout(r, 50));
    expect(authEmits()).toHaveLength(0);
  });

  test("a lease refusal for an unusable stored credential sends the oauth recovery frame, not the generic text", async () => {
    mockQuery.mockImplementation(() => {
      throw new ByokLeaseError("oauth_unusable", "refused");
    });
    await startAgentSession(USER, "conv-lease", "cpo", "session-s");
    const errors = sent().filter((f) => f.type === "error");
    expect(errors).toEqual([
      {
        type: "error",
        message: authFailureCopy("oauth_unusable", "oauth_token"),
        errorCode: "key_invalid",
        credentialScheme: "oauth_token",
      },
    ]);
    // One failed turn, one Sentry event: the lease already reported it, so the catch adds no raw capture.
    expect(vi.mocked(Sentry.captureException)).not.toHaveBeenCalled();
    // Layer 2 would capture a `log.error({ err })` independently of the Sentry call above, so pin that too.
    expect(mockLogError).not.toHaveBeenCalled();
  });

  // #11599 — an unresolvable authentication mode gets its own typed frame (not the key_invalid "Update key" card), and the
  // lease's own event is the only one: the call-site mirror and the ERROR log are skipped.
  test.each(["auth_mode_unresolved", "auth_mode_unavailable"] as const)(
    "a %s lease refusal sends the typed frame, adds no Sentry capture and no ERROR log",
    async (cause) => {
      mockQuery.mockImplementation(() => {
        throw new ByokLeaseError(cause, "Authentication unavailable; retry shortly", cause === "auth_mode_unresolved" ? "unbound" : "read_failed");
      });
      await startAgentSession(USER, `conv-${cause}`, "cpo", "session-s");
      expect(sent().filter((f) => f.type === "error")).toEqual([authModeUnresolvedFrame(cause)]);
      expect(vi.mocked(Sentry.captureException)).not.toHaveBeenCalled();
      expect(mockLogError).not.toHaveBeenCalled();
    },
  );

  test("a paused-sessions refusal sends one plain error frame, adds no Sentry capture and no ERROR log", async () => {
    mockQuery.mockImplementation(() => {
      throw new AgentSessionsPausedError("owner");
    });
    const statusWrites = recordConversationUpdates();
    await startAgentSession(USER, "conv-paused", "cpo", "session-s");
    // "error" is this harness's mocked sanitizer; the real copy is pinned in agent-shim-enforcement.test.ts.
    expect(sent().filter((f) => f.type === "error")).toEqual([
      { type: "error", message: "error", errorCode: "agent_sessions_paused" },
    ]);
    // The user can send again: the conversation is closed as failed and its concurrency slot is free.
    // Only if no other writer has moved it on.
    expect(statusWrites.at(-1)).toMatchObject({ payload: { status: "failed" }, onlyIf: ["status", ["active"]] });
    expect(rowStatus(statusWrites)).toBe("failed");
    expect(mockRpc.mock.calls.filter(([name]) => name === "release_conversation_slot")).toEqual([
      ["release_conversation_slot", { p_user_id: USER, p_conversation_id: "conv-paused" }],
    ]);
    expect(vi.mocked(Sentry.captureException)).not.toHaveBeenCalled();
    expect(mockLogError).not.toHaveBeenCalled();
    expect(mockLogWarn).toHaveBeenCalledWith(
      expect.objectContaining({ op: "agent-sessions-paused-gate", check: "owner" }),
      expect.any(String),
    );
  });

  test("in production the gate refuses before the key lease and the session setup", async () => {
    vi.stubEnv("NODE_ENV", "production");
    try {
      await startAgentSession(USER, "conv-early", "cpo", "session-s");
    } finally {
      vi.unstubAllEnvs();
    }
    expect(sent().filter((f) => f.type === "error")).toEqual([
      { type: "error", message: "error", errorCode: "agent_sessions_paused" },
    ]);
    expect(mockMakeConversationAuthModeResolver).not.toHaveBeenCalled();
    expect(mockQuery).not.toHaveBeenCalled();
    // Control: the same call outside production does reach both.
    streamOf(stream(CLI_TEXT));
    await startAgentSession(USER, "conv-early-control", "cpo", "session-s");
    expect(mockMakeConversationAuthModeResolver).toHaveBeenCalled();
    expect(mockQuery).toHaveBeenCalled();
  });

  test("in production a relay that is down refuses at the same point", async () => {
    vi.stubEnv("NODE_ENV", "production");
    vi.mocked(assertShimEnforced).mockImplementationOnce(() => {});
    try {
      await startAgentSession(USER, "conv-relay", "cpo", "session-s");
    } finally {
      vi.unstubAllEnvs();
    }
    expect(mockLogWarn).toHaveBeenCalledWith(
      expect.objectContaining({ op: "agent-sessions-paused-gate", check: "model_relay" }),
      expect.any(String),
    );
    expect(mockMakeConversationAuthModeResolver).not.toHaveBeenCalled();
    expect(mockQuery).not.toHaveBeenCalled();
  });

  test("positive control for the skip: a non-lease error in the same harness IS captured and logged", async () => {
    mockQuery.mockImplementation(() => {
      throw new Error("boom");
    });
    await startAgentSession(USER, "conv-liveness", "cpo", "session-s");
    expect(vi.mocked(Sentry.captureException)).toHaveBeenCalledTimes(1);
    expect(mockLogError).toHaveBeenCalledTimes(1);
  });

  test("any other error keeps the generic path (sanitized text, mapped code, no scheme)", async () => {
    mockQuery.mockImplementation(() => {
      throw new ByokLeaseError("fetch_failed", "boom");
    });
    await startAgentSession(USER, "conv-other", "cpo", "session-s");
    const errors = sent().filter((f) => f.type === "error");
    expect(errors).toHaveLength(1);
    expect(errors[0].message).toBe("error"); // the mocked sanitizer
    expect(errors[0].errorCode).toBe("key_invalid");
    expect("credentialScheme" in errors[0]).toBe(false);
    // Positive control for the skip above: any other lease cause IS captured.
    expect(vi.mocked(Sentry.captureException)).toHaveBeenCalledTimes(1);
    expect(mockLogError).toHaveBeenCalledTimes(1);
  });

  test("a terminal sign-in failure is not announced as a finished task; an ordinary turn still is", async () => {
    streamOf(stream(CLI_TEXT));
    await startAgentSession(USER, "conv-no-nudge", "cpo", "session-s");
    await vi.waitFor(() => expect(sent().some((f) => f.type === "stream_end")).toBe(true));
    expect(mockNotifyTaskCompleted).not.toHaveBeenCalled();

    // Positive control: the same harness DOES announce an ordinary completed turn, so the zero above is the guard, not a
    // harness that can never reach the call.
    mockSendToClient.mockClear();
    streamOf([
      { type: "system", subtype: "init", apiKeySource: "ANTHROPIC_API_KEY", session_id: "sess-2" },
      { type: "assistant", message: { model: "claude-sonnet-4", content: [{ type: "text", text: "all done" }] }, session_id: "sess-2" },
      { type: "result", session_id: "sess-2" },
    ]);
    await startAgentSession(USER, "conv-nudge-control", "cpo", "session-s");
    await vi.waitFor(() => expect(mockNotifyTaskCompleted).toHaveBeenCalledTimes(1));
  });

  test("a session_expired reply after a terminal one keeps the recovery frame (first terminal frame wins)", async () => {
    streamOf([
      { type: "system", subtype: "init", apiKeySource: "none", session_id: "sess-1" },
      cliAssistant(CLI_TEXT),
      cliAssistant("Session expired. Please run /login to sign in again."),
      { type: "result", session_id: "sess-1" },
    ]);
    await startAgentSession(USER, "conv-mixed", "cpo", "session-s");
    expect(sent().filter((f) => f.type === "error")).toHaveLength(1);
  });
});

// #14551 — the same harness, for a turn that the model refused or cut, or that a limit ended.
describe("legacy runner — a turn that did not end normally (#14551)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockReadFileSync.mockImplementation((filePath: string) => {
      if (String(filePath).includes("plugin.json")) return JSON.stringify({ mcpServers: {} });
      throw new Error(`ENOENT: no such file ${filePath}`);
    });
    mockApplyPrefillGuard.mockImplementation(async ({ resumeSessionId }) => ({ safeResumeSessionId: resumeSessionId }));
    mockBuildAgentEnv.mockReturnValue({ ANTHROPIC_API_KEY: "sk-test-key" });
    mockResolveUnixDeny.mockResolvedValue(false);
    mockMakeAuthModeResolver.mockImplementation(() => async () => "api-key");
    createSupabaseMockImpl(mockFrom, { userData: BASE_USER_DATA, mockRpc, mockMessagesInsert });
  });

  /** The measured order: the frames, then the SDK throws the vendor's text again when the result was an error. */
  const run = async (frames: unknown[], echo?: string) => {
    mockQuery.mockReturnValue({
      async *[Symbol.asyncIterator]() {
        yield* frames;
        if (echo !== undefined) throw f.errorResultEcho(echo);
      },
    } as never);
    await startAgentSession(USER, "conv-stop", "cpo", "session-s");
  };
  const stopEvents = () =>
    [...vi.mocked(reportSilentFallback).mock.calls, ...vi.mocked(warnSilentFallback).mock.calls]
      .map((c) => c[1])
      .filter((o) => o.op === CHAT_TURN_STOP_OP)
      .map((o) => o.tags);
  const assistantRows = () =>
    (mockMessagesInsert.mock.calls as unknown as Array<[Record<string, unknown>]>)
      .map((c) => c[0])
      .filter((r) => r?.role === "assistant")
      .map((r) => r.content);
  const tags = (outcome: string, stop_reason: string, more = {}) => ({
    outcome,
    stop_reason,
    model: AGENT_DEFAULT_MODEL,
    runner: "agent-runner",
    ...more,
  });

  const stoppedCalls = () => mockNotifyTaskStopped.mock.calls.map((c) => c[0] as Record<string, unknown>);
  const assistantIds = () =>
    (mockMessagesInsert.mock.calls as unknown as Array<[Record<string, unknown>]>)
      .map((c) => c[0])
      .filter((r) => r?.role === "assistant")
      .map((r) => r.id);

  test.each([
    ["refused", [f.fallbackNotice(), f.refusalNotice(), f.refusedResult()], f.VENDOR_REFUSAL_TEXT, "refusal", { category: "cyber" }, "waiting_for_user"],
    ["cut", [f.cutNotice(), f.cutResult()], f.VENDOR_CUT_TEXT, "max_tokens", {}, "waiting_for_user"],
    ["cut", [f.budgetResult("max_tokens")], "Reached maximum budget ($5)", "max_tokens", {}, "waiting_for_user"],
    ["cut", [f.cutNotice("context_window"), f.cutResult()], f.VENDOR_CONTEXT_TEXT, "model_context_window_exceeded", {}, "waiting_for_user"],
    ["capped", [f.budgetResult()], "Reached maximum budget ($5)", "end_turn", {}, "waiting_for_user"],
    ["rejected", f.apiError(400), f.VENDOR_400_TEXT, "unknown", {}, "failed"],
    ["errored", f.apiError(403), f.API_ERRORS[403].text, "unknown", { api_status: "403" }, "failed"],
    ["errored", f.apiError(529), f.API_ERRORS[529].text, "unknown", { api_status: "5xx" }, "failed"],
  ] as const)("%s: our copy follows the partial answer, live and stored, with no error card", async (outcome, ending, echo, stop, more, status) => {
    const statusWrites = recordConversationUpdates();
    await run([f.init(), f.answer("partial answer"), ...ending], echo);

    const full = `partial answer\n\n${stoppedTurnCopy(outcome, stop)}`;
    const frames = sent();
    // The client replaces the bubble with each frame, so the last one holds both.
    expect(frames.filter((x) => x.type === "stream").at(-1)?.content).toBe(full);
    expect(assistantRows()).toEqual([full]);
    const kinds = frames.map((x) => x.type);
    expect(kinds.indexOf("stream_end")).toBeGreaterThan(kinds.lastIndexOf("stream"));
    expect(kinds).toContain("session_ended");
    expect(kinds).not.toContain("error");
    expect(JSON.stringify(frames)).not.toContain("API Error");

    expect(mockNotifyTaskCompleted).not.toHaveBeenCalled();
    expect(stopEvents()).toEqual([tags(outcome, stop, more)]);
    // One event per turn: the echo is neither captured nor logged as an error (the logger mirrors errors to Sentry).
    expect(vi.mocked(Sentry.captureException)).not.toHaveBeenCalled();
    expect(mockLogError).not.toHaveBeenCalled();
    expect(rowStatus(statusWrites)).toBe(status);
    // A failed conversation gives its slot back; one that waits for the founder keeps it.
    expect(mockRpc.mock.calls.filter(([name]) => name === "release_conversation_slot")).toHaveLength(status === "failed" ? 1 : 0);
    expect(stoppedCalls()).toEqual([
      { userId: USER, conversationId: "conv-stop", workspaceId: expect.any(String), turnId: assistantIds()[0] },
    ]);
  });

  test.each([
    ["billing", f.outOfCredit(), f.CREDIT_TEXT, 1],
    ["usage limit", f.usageLimit(), f.USAGE_LIMIT_TEXT, 0],
    ["subscription", f.accountRefused(), f.ORG_TEXT, 1],
  ] as const)("%s: the message is kept, under the partial answer; the conversation failed", async (_name, ending, text, captures) => {
    const statusWrites = recordConversationUpdates();
    await run([f.init(), f.answer("partial answer"), ...ending], text);
    const full = `partial answer\n\n${text}`;
    expect(sent().filter((x) => x.type === "stream").at(-1)?.content).toBe(full);
    expect(assistantRows()).toEqual([full]);
    // No card saying "something went wrong" beside a message that says what did.
    expect(sent().filter((x) => x.type === "error")).toEqual([]);
    expect(rowStatus(statusWrites)).toBe("failed");
    expect(slotReleases()).toHaveLength(1);
    expect(stopEvents()).toEqual([]);
    expect(mockNotifyTaskCompleted).not.toHaveBeenCalled();
    expect(stoppedCalls().map((c) => c.turnId)).toEqual(assistantIds());
    // The founder's own limit is not our incident, and its text stays out of Sentry.
    expect(vi.mocked(Sentry.captureException)).toHaveBeenCalledTimes(captures);
    expect(mockLogError).toHaveBeenCalledTimes(captures);
    expectNoVendorText(text);
  });

  const expectNoVendorText = (text: string) => {
    const calls = [...vi.mocked(Sentry.captureException).mock.calls, ...mockLogError.mock.calls].flat();
    expect(calls.map((c) => String((c as { err?: unknown })?.err ?? c)).join("\n")).not.toContain(text);
  };

  test("a sign-in failure keeps its text, under the partial answer; the conversation failed, and no inbox item is made", async () => {
    const statusWrites = recordConversationUpdates();
    await run([f.init(), f.answer("partial answer"), ...f.signInFailure()], f.SIGN_IN_TEXT);
    const copy = authFailureCopy("structured", "api_key");
    expect(assistantRows()).toEqual([`partial answer\n\n${copy}`]);
    expect(rowStatus(statusWrites)).toBe("failed");
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
    expect(mockNotifyTaskCompleted).not.toHaveBeenCalled();
    expect(stopEvents()).toEqual([]);
    expectNoVendorText(f.SIGN_IN_TEXT);
  });

  test("after a capped turn the next message runs with the same limit and ends as usual", async () => {
    await run([f.init(), f.answer("full answer"), f.budgetResult()], "Reached maximum budget ($5)");
    const statusWrites = recordConversationUpdates();
    await run([f.init(), f.answer("the rest"), f.result()]);
    expect(mockQuery.mock.calls.map((c) => (c[0] as { options: { maxBudgetUsd?: number } }).options.maxBudgetUsd)).toEqual([5, 5]);
    expect(assistantRows().at(-1)).toBe("the rest");
    expect(rowStatus(statusWrites, "waiting_for_user")).toBe("waiting_for_user");
    expect(mockNotifyTaskCompleted).toHaveBeenCalledTimes(1);
    expect(mockNotifyTaskStopped).toHaveBeenCalledTimes(1);
  });

  test("a stop does not overwrite a status that is no longer active", async () => {
    const statusWrites = recordConversationUpdates();
    await run([f.init(), f.refusalNotice(), f.refusedResult()], f.VENDOR_REFUSAL_TEXT);
    expect(rowStatus(statusWrites, "completed")).toBe("completed");
  });

  const slotReleases = () => mockRpc.mock.calls.filter(([name]) => name === "release_conversation_slot");
  /** The session is aborted while its answer is being saved. */
  const abortedWhileFinishing = async (kind: "superseded" | "user_requested_stop", [notice, result]: readonly unknown[], echo: string) => {
    mockQuery.mockReturnValue({
      async *[Symbol.asyncIterator]() {
        yield* [f.init(), notice];
        mockMessagesInsert.mockImplementationOnce(() => {
          abortSession(USER, "conv-stop", kind);
          return { error: null };
        });
        yield result;
        throw f.errorResultEcho(echo);
      },
    } as never);
    await startAgentSession(USER, "conv-stop", "cpo", "session-s");
  };

  test.each([
    ["refused", [f.refusalNotice(), f.refusedResult()], f.VENDOR_REFUSAL_TEXT],
    ["errored", f.apiError(529), f.API_ERRORS[529].text],
  ] as const)("%s: a turn that a newer one replaced writes no status, frees no slot and makes no inbox item", async (outcome, ending, echo) => {
    const statusWrites = recordConversationUpdates();
    await abortedWhileFinishing("superseded", ending, echo);
    expect(assistantRows()).toEqual([stoppedTurnCopy(outcome)]);
    expect(rowStatus(statusWrites)).toBe("active");
    expect(slotReleases()).toEqual([]);
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
  });

  test.each([
    ["stopped", f.apiError(529), f.errorResultEcho(f.API_ERRORS[529].text)],
    ["crashed", [], new Error("spawn EPIPE")],
  ] as const)("a turn that %s and is replaced during its status write leaves the slot to the newer one", async (_name, frames, error) => {
    const base = mockFrom.getMockImplementation()!;
    mockFrom.mockImplementation((table: string) => {
      const chain = base(table);
      if (table !== "conversations") return chain;
      const update = (payload: { status?: string }) => {
        if (payload.status === "failed") abortSession(USER, "conv-stop", "superseded");
        return chain.update(payload);
      };
      return { ...chain, update };
    });
    mockQuery.mockReturnValue({
      async *[Symbol.asyncIterator]() {
        yield* [f.init(), ...frames];
        throw error;
      },
    } as never);
    await startAgentSession(USER, "conv-stop", "cpo", "session-s");
    expect(slotReleases()).toEqual([]);
  });

  test("a turn whose answer could not be saved, replaced during its status write, leaves the slot to the newer one", async () => {
    const base = mockFrom.getMockImplementation()!;
    mockFrom.mockImplementation((table: string) => {
      const chain = base(table);
      if (table !== "conversations") return chain;
      const update = (payload: { status?: string }) => {
        if (payload.status === "failed") abortSession(USER, "conv-stop", "superseded");
        return chain.update(payload);
      };
      return { ...chain, update };
    });
    mockMessagesInsert.mockImplementationOnce(() => ({ error: { message: "insert failed" } }) as never);
    await run([f.init(), f.answer("the answer"), f.result()]);
    expect(slotReleases()).toEqual([]);
  });

  test("a founder who presses Stop while the turn is being finished gets no inbox item about it", async () => {
    await abortedWhileFinishing("user_requested_stop", f.apiError(529), f.API_ERRORS[529].text);
    expect(assistantRows()).toEqual([stoppedTurnCopy("errored")]);
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
  });

  describe("messages that Soleur sends to its leaders", () => {
    /** Per leader, in the order they start: the frames, and what ends the stream. */
    type Play = { frames: readonly unknown[]; hold?: Promise<void>; error?: Error };
    const plays = (...list: Play[]) => {
      for (const { frames, hold, error } of list) {
        mockQuery.mockReturnValueOnce({
          async *[Symbol.asyncIterator]() {
            yield f.init();
            await hold;
            yield* frames;
            if (error) throw error;
          },
        } as never);
      }
    };
    // A conversation of its own per test: a turn that a test leaves running is only the newest one of that conversation.
    let team = "";
    let teams = 0;
    beforeEach(() => void (team = `conv-team-${++teams}`));
    const send = async (leaders: string[], routed: Promise<void> = Promise.resolve()) => {
      vi.mocked(routeMessage).mockImplementationOnce((async () => (await routed, { leaders, source: "auto" })) as never);
      await sendUserMessage(USER, team, "hello");
    };
    /** Every write and release of a finished session comes before this frame. */
    const sessionEnded = () => vi.waitFor(() => expect(sent().filter((x) => x.type === "session_ended")).toHaveLength(1));
    const founderIds = () =>
      (mockMessagesInsert.mock.calls as unknown as Array<[Record<string, unknown>]>)
        .map((c) => c[0])
        .filter((r) => r?.role === "user")
        .map((r) => r.id);
    beforeEach(() => {
      const base = mockFrom.getMockImplementation()!;
      mockFrom.mockImplementation((table: string) => {
        const chain = base(table);
        if (table !== "conversations") return chain;
        const row = { data: { domain_leader: null, session_id: null, workspace_id: "ws-test" }, error: null };
        const query: Record<string, unknown> = { single: () => row };
        query.eq = () => query;
        return { ...chain, select: () => query };
      });
    });
    const overloaded = { frames: f.apiError(529), error: f.errorResultEcho(f.API_ERRORS[529].text) };

    test("one request to several leaders that stop is one inbox item: they share the id of the founder's message", async () => {
      plays(overloaded, overloaded);
      await send(["cpo", "cto"]);
      await vi.waitFor(() => expect(stoppedCalls()).toHaveLength(2));
      expect(founderIds()).toHaveLength(1);
      expect(stoppedCalls().map((c) => [c.userId, c.turnId])).toEqual([[USER, founderIds()[0]], [USER, founderIds()[0]]]);
    });

    test.each([
      ["errored", overloaded],
      ["out of credit", { frames: f.outOfCredit(), error: f.errorResultEcho(f.CREDIT_TEXT) }],
      ["crashed", { frames: [], error: new Error("spawn EPIPE") }],
    ] as const)("%s: a turn does not end the newer turn that another leader answers", async (_name, ending) => {
      const statusWrites = recordConversationUpdates();
      let go!: () => void;
      const hold = new Promise<void>((r) => (go = r));
      plays({ ...ending, hold }, { frames: [], hold: new Promise(() => {}) });
      await send(["cpo"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      await send(["cto"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(2));
      go();
      // A crash writes its status and frees its slot between these two frames.
      if (_name === "crashed") {
        await vi.waitFor(() => expect(sent().filter((x) => x.type === "error")).toHaveLength(1));
        await vi.waitFor(() => expect(sent().filter((x) => x.type === "stream_end")).toHaveLength(1));
      } else await sessionEnded();
      expect(rowStatus(statusWrites, "waiting_for_user")).toBe("active");
      expect(slotReleases()).toEqual([]);
      expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
      abortSession(USER, team, "superseded");
    });

    test("a turn that aborts the turn of a later message, because its own routing took longer, does end the conversation", async () => {
      const statusWrites = recordConversationUpdates();
      let go!: () => void;
      plays({ frames: [], hold: new Promise(() => {}) }, overloaded);
      const slow = send(["cpo"], new Promise<void>((r) => (go = r)));
      await vi.waitFor(() => expect(routeMessage).toHaveBeenCalledTimes(1));
      await send(["cpo"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      go();
      await slow;
      await vi.waitFor(() => expect(slotReleases()).toHaveLength(1));
      expect(rowStatus(statusWrites)).toBe("failed");
      expect(stoppedCalls().map((c) => c.turnId)).toEqual([founderIds()[0]]);
    });

    test("a late start for another leader aborts nothing, so the turn of the later message is still the newest", async () => {
      let go!: () => void;
      let stop!: () => void;
      plays({ ...overloaded, hold: new Promise<void>((r) => (stop = r)) }, { frames: [], hold: new Promise(() => {}) });
      const slow = send(["cpo"], new Promise<void>((r) => (go = r)));
      await vi.waitFor(() => expect(routeMessage).toHaveBeenCalledTimes(1));
      await send(["cto"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      go();
      await slow;
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(2));
      stop();
      await vi.waitFor(() => expect(stoppedCalls().map((c) => c.turnId)).toEqual([founderIds()[1]]));
      abortSession(USER, team, "superseded");
    });

    test.each([
      // Paused after the message was accepted: the first check is the message's own, the second is the session's.
      ["sessions are paused", () => void vi.mocked(newAgentSessionsRefused).mockResolvedValueOnce(false).mockResolvedValueOnce(true)],
      ["the repository is not ready", () => void vi.mocked(getCurrentRepoStatus).mockResolvedValueOnce({ repoStatus: "cloning", repoError: null } as never)],
      ["its routing fails", () => void vi.mocked(routeMessage).mockRejectedValueOnce(new Error("router down"))],
      ["its agent may not start", () => void vi.mocked(assertShimEnforced).mockImplementationOnce(() => {
        throw new AgentSessionsPausedError("shim-missing" as never);
      })],
    ])("a later message that never starts a turn does not replace the running one: %s", async (_name, refuse) => {
      const statusWrites = recordConversationUpdates();
      let go!: () => void;
      plays({ ...overloaded, hold: new Promise<void>((r) => (go = r)) });
      await send(["cpo"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      refuse();
      if (_name === "its routing fails") await sendUserMessage(USER, team, "hello");
      else await send(["cto"]);
      await vi.waitFor(() => expect(sent().filter((x) => x.type === "error")).toHaveLength(1));
      go();
      // The inbox item comes after the status and the slot.
      await vi.waitFor(() => expect(stoppedCalls().map((c) => c.turnId)).toEqual([founderIds()[0]]));
      expect(slotReleases().length).toBeGreaterThan(0);
      expect(rowStatus(statusWrites)).toBe("failed");
    });

    test("a message whose routing takes longer than the whole turn of the next one does end the conversation", async () => {
      const statusWrites = recordConversationUpdates();
      let go!: () => void;
      plays({ frames: [f.answer("two"), f.result()] }, overloaded);
      const slow = send(["cpo"], new Promise<void>((r) => (go = r)));
      await vi.waitFor(() => expect(routeMessage).toHaveBeenCalledTimes(1));
      await send(["cto"]);
      await sessionEnded();
      const from = statusWrites.length;
      go();
      await slow;
      await vi.waitFor(() => expect(slotReleases()).toHaveLength(1));
      expect(rowStatus(statusWrites.slice(from))).toBe("failed");
      expect(stoppedCalls().map((c) => c.turnId)).toEqual([founderIds()[0]]);
    });

    test("a turn that aborts an older one is not the newest while a later message is being answered", async () => {
      const statusWrites = recordConversationUpdates();
      const forever = new Promise<void>(() => {});
      let go!: () => void;
      plays({ frames: [], hold: forever }, { frames: [], hold: forever }, overloaded);
      await send(["cpo"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      const slow = send(["cpo"], new Promise<void>((r) => (go = r)));
      await vi.waitFor(() => expect(routeMessage).toHaveBeenCalledTimes(2));
      await send(["cto"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(2));
      go();
      await slow;
      await sessionEnded();
      expect(mockQuery).toHaveBeenCalledTimes(3);
      expect(rowStatus(statusWrites)).toBe("active");
      expect(slotReleases()).toEqual([]);
      expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
      abortSession(USER, team, "superseded");
    });

    test("a session without a message that aborts a running turn does end the conversation", async () => {
      const statusWrites = recordConversationUpdates();
      plays({ frames: [], hold: new Promise(() => {}) }, overloaded);
      await send(["cpo"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      await startAgentSession(USER, team, "cpo");
      expect(rowStatus(statusWrites)).toBe("failed");
      expect(slotReleases()).toHaveLength(1);
    });

    test("a stopped older turn leaves the row and the slot to the newer one", async () => {
      const statusWrites = recordConversationUpdates();
      let go!: () => void;
      plays({ frames: [], hold: new Promise<void>((r) => (go = r)), error: new Error("aborted by user") }, { frames: [], hold: new Promise(() => {}) });
      await send(["cpo"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      await send(["cto"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(2));
      abortSession(USER, team, "user_requested_stop", "cpo");
      go();
      await vi.waitFor(() => expect(sent().filter((x) => x.type === "stream_end")).toHaveLength(1));
      await sessionEnded();
      expect(rowStatus(statusWrites)).toBe("active");
      expect(slotReleases()).toEqual([]);
      abortSession(USER, team, "superseded");
    });

    test("an older turn whose answer could not be saved leaves the row and the slot to the newer one", async () => {
      const statusWrites = recordConversationUpdates();
      let go!: () => void;
      plays({ frames: [f.answer("the answer"), f.result()], hold: new Promise<void>((r) => (go = r)) }, { frames: [], hold: new Promise(() => {}) });
      await send(["cpo"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      await send(["cto"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(2));
      mockMessagesInsert.mockImplementationOnce(() => ({ error: { message: "insert failed" } }) as never);
      go();
      await vi.waitFor(() => expect(sent().filter((x) => x.type === "error")).toHaveLength(1));
      await vi.waitFor(() => expect(sent().filter((x) => x.type === "stream_end")).toHaveLength(1));
      expect(rowStatus(statusWrites)).toBe("active");
      expect(slotReleases()).toEqual([]);
      abortSession(USER, team, "superseded");
    });

    test("the newest turn does end the conversation", async () => {
      const statusWrites = recordConversationUpdates();
      plays({ frames: [f.answer("one"), f.result()] }, overloaded);
      await send(["cpo"]);
      await vi.waitFor(() => expect(rowStatus(statusWrites)).toBe("waiting_for_user"));
      await send(["cto"]);
      await vi.waitFor(() => expect(rowStatus(statusWrites)).toBe("failed"));
      await vi.waitFor(() => expect(slotReleases()).toHaveLength(1));
    });

    test("a session without a message of its own, after an earlier turn, does end the conversation", async () => {
      const statusWrites = recordConversationUpdates();
      plays({ frames: [f.answer("one"), f.result()] }, overloaded);
      await send(["cpo"]);
      await vi.waitFor(() => expect(rowStatus(statusWrites)).toBe("waiting_for_user"));
      const from = statusWrites.length;
      await startAgentSession(USER, team, "cpo");
      expect(rowStatus(statusWrites.slice(from))).toBe("failed");
      // The id of the earlier message would hide this notice behind one for that message.
      expect(stoppedCalls().map((c) => c.turnId)).toEqual([assistantIds().at(-1)]);
    });

    test("a session that started without a message is replaced by the first one", async () => {
      const statusWrites = recordConversationUpdates();
      let go!: () => void;
      plays({ ...overloaded, hold: new Promise<void>((r) => (go = r)) }, { frames: [], hold: new Promise(() => {}) });
      const boot = startAgentSession(USER, team, "cpo");
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      await send(["cto"]);
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(2));
      go();
      await boot;
      expect(rowStatus(statusWrites)).toBe("active");
      expect(slotReleases()).toEqual([]);
      abortSession(USER, team, "superseded");
    });
  });

  test("a text that a retry withdrew is not kept: refused again without a new text", async () => {
    await run([f.init(), f.namedAnswer("Partial A.", "1"), f.retryInstruction("msg-1"), f.refusalNotice(), f.refusedResult()], f.VENDOR_REFUSAL_TEXT);
    expect(sent().filter((x) => x.type === "stream").at(-1)?.content).toBe(stoppedTurnCopy("refused"));
    expect(assistantRows()).toEqual([stoppedTurnCopy("refused")]);
  });

  test("a text that a retry withdrew is not kept when the user presses Stop after it", async () => {
    mockQuery.mockReturnValue({
      async *[Symbol.asyncIterator]() {
        yield* [f.init(), f.namedAnswer("Kept.", "0"), f.namedAnswer("Partial A.", "1"), f.retryInstruction("msg-1")];
        abortSession(USER, "conv-stop", "user_requested_stop");
        throw new Error("aborted by user");
      },
    } as never);
    await startAgentSession(USER, "conv-stop", "cpo", "session-s");
    expect(sent().filter((x) => x.type === "stream").at(-1)?.content).toBe("Kept.");
    expect(assistantRows()).toEqual(["Kept."]);
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
  });

  test("the copy follows the last text live, as the bubble showed it, and all the text in the row", async () => {
    await run([f.init(), f.answer("First. "), f.answer("Second."), f.cutNotice(), f.cutResult()], f.VENDOR_CUT_TEXT);
    expect(sent().filter((x) => x.type === "stream").at(-1)?.content).toBe(`Second.\n\n${stoppedTurnCopy("cut")}`);
    expect(assistantRows()).toEqual([`First. Second.\n\n${stoppedTurnCopy("cut")}`]);
  });

  test("a second result in the same session does not change the row of the first", async () => {
    await run([f.init(), f.answer("one"), f.result(), f.answer("two"), f.result()]);
    expect(assistantRows()).toEqual(["one"]);
  });

  test("a stop after a fallback carries it on the one event", async () => {
    const extras = () =>
      [...vi.mocked(reportSilentFallback).mock.calls, ...vi.mocked(warnSilentFallback).mock.calls]
        .map((c) => c[1])
        .filter((o) => o.op === CHAT_TURN_STOP_OP)
        .map((o) => [o.tags?.outcome, o.extra]);
    await run([f.init(), f.fallbackNotice(), f.answer("part", f.CLI_FALLBACK_MODEL), f.budgetResult()], "Reached maximum budget ($5)");
    await run([f.init(), f.fallbackNotice(), f.refusalNotice(), f.refusedResult()], f.VENDOR_REFUSAL_TEXT);
    expect(extras()).toEqual([
      ["refused", { conversationId: "conv-stop", fellBack: true }],
      ["capped", { conversationId: "conv-stop", fellBack: true }],
    ]);
  });

  test.each([
    ["cut once, then completed", [f.answer("first half,"), f.resumeInstruction(), f.answer(" second half.")], [f.result()], undefined, "first half, second half."],
    ["refused twice, then answered by the fallback model", f.refusedTwice("Answer B."), [f.result()], undefined, "Answer B."],
    ["refused by both models", f.refusedTwice("Partial B."), [f.refusalNotice(), f.refusedResult()], f.VENDOR_REFUSAL_TEXT, `Partial B.\n\n${stoppedTurnCopy("refused")}`],
  ] as const)("%s: the last live frame and the stored row are the answer, without the CLI's instruction", async (_n, parts, ending, echo, want) => {
    await run([f.init(), ...parts, ...ending], echo);
    const streams = sent().filter((x) => x.type === "stream");
    expect(streams.at(-1)).toMatchObject({ content: want, partial: false });
    expect(assistantRows()).toEqual([want]);
    expect(JSON.stringify(streams)).not.toMatch(/Output token limit hit|safety classifier/);
  });

  test("the copy is sent live even when partial frames were streamed", async () => {
    const partial = { type: "user", session_id: "sess-1", message: { content: [{ type: "text", text: "streamed" }] } };
    await run([f.init(), partial, f.answer("streamed"), f.refusalNotice(), f.refusedResult()], f.VENDOR_REFUSAL_TEXT);
    expect(sent().filter((x) => x.type === "stream").at(-1)).toMatchObject({
      content: `streamed\n\n${stoppedTurnCopy("refused")}`,
      partial: false,
    });
  });

  test("a routing turn that the model refused is one event without the vendor's text, and the answer turn runs", async () => {
    vi.mocked(resolveLeaderDocumentContext).mockResolvedValueOnce({
      artifactPath: "knowledge-base/book.pdf",
      documentKind: "pdf",
      documentExtractMeta: { numPages: 9, chapters: [{ title: "One", startPage: 1, endPage: 9, depth: 0 }] },
    } as never);
    const tracker = createChatTurnTracker();
    for (const m of [f.init(), f.refusalNotice()]) tracker.observe(m);
    vi.mocked(selectChapter).mockResolvedValueOnce({
      kind: "router-error",
      reason: f.VENDOR_REFUSAL_TEXT,
      routingCostUsd: 0.001,
      stopped: { ...tracker.settle(f.refusedResult()), outcome: "refused" },
    });
    streamOf([f.init(), f.answer("the answer"), f.result()]);
    await startAgentSession(USER, "conv-stop", "cpo", undefined, "Which chapter?", { path: "knowledge-base/book.pdf", type: "kb-viewer" });
    expect(stopEvents()).toEqual([tags("refused", "refusal", { category: "cyber", routing: "true" })]);
    expect(JSON.stringify(vi.mocked(reportSilentFallback).mock.calls)).not.toContain("safeguards flagged");
    expect(assistantRows()).toEqual(["the answer"]);
  });

  test.each([
    ["usage_limit", f.usageLimit(), f.USAGE_LIMIT_TEXT],
    ["billing", f.outOfCredit(), f.CREDIT_TEXT],
    ["sign_in", f.signInFailure(), f.SIGN_IN_TEXT],
  ] as const)("%s of Soleur's own account in the routing turn: one event without the vendor's text, and the answer turn runs", async (ownAccount, frames, text) => {
    vi.mocked(resolveLeaderDocumentContext).mockResolvedValueOnce({
      artifactPath: "knowledge-base/book.pdf",
      documentKind: "pdf",
      documentExtractMeta: { numPages: 9, chapters: [{ title: "One", startPage: 1, endPage: 9, depth: 0 }] },
    } as never);
    mockQuery.mockReturnValueOnce({
      async *[Symbol.asyncIterator]() {
        yield* [f.init(), ...frames];
        throw f.errorResultEcho(text);
      },
    } as never);
    mockQuery.mockReturnValueOnce({
      async *[Symbol.asyncIterator]() {
        yield* [f.init(), f.answer("the answer"), f.result()];
      },
    } as never);
    await startAgentSession(USER, "conv-stop", "cpo", undefined, "Which chapter?", { path: "knowledge-base/book.pdf", type: "kb-viewer" });
    expect(assistantRows()).toEqual(["the answer"]);
    const routerReports = vi.mocked(reportSilentFallback).mock.calls.filter((c) => c[1].op === "chapter-router-error" || c[1].op === "selectChapter");
    expect(routerReports).toEqual([]);
    expect(stopEvents()).toEqual([expect.objectContaining({ outcome: "errored", api_status: "other", routing: "true" })]);
    expect(vi.mocked(warnSilentFallback).mock.calls.map((c) => c[1].extra)).toContainEqual({ conversationId: "conv-stop", ownAccount });
    const everything = [...vi.mocked(reportSilentFallback).mock.calls, ...vi.mocked(warnSilentFallback).mock.calls].map((c) => [(c[0] as Error | null)?.message, c[1]]);
    expect(JSON.stringify(everything)).not.toContain(text);
    expect(vi.mocked(Sentry.captureException)).not.toHaveBeenCalled();
  });

  test("a session that is gone is not a stopped turn: nothing is saved or reported, and the caller retries", async () => {
    const statusWrites = recordConversationUpdates();
    mockQuery.mockReturnValue({
      async *[Symbol.asyncIterator]() {
        yield f.staleResumeResult();
        throw f.errorResultEcho("No conversation found with session ID: 0");
      },
    } as never);
    await expect(startAgentSession(USER, "conv-stop", "cpo", "session-s")).rejects.toThrow(/No conversation found/);
    expect(stopEvents()).toEqual([]);
    expect(assistantRows()).toEqual([]);
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
    expect(rowStatus(statusWrites)).not.toBe("failed");
  });

  test("an error after a refused turn that is not the echo is still captured", async () => {
    mockQuery.mockReturnValue({
      async *[Symbol.asyncIterator]() {
        yield* [f.init(), f.refusalNotice(), f.refusedResult()];
        throw new Error("spawn EPIPE");
      },
    } as never);
    await startAgentSession(USER, "conv-stop", "cpo", "session-s");
    expect(vi.mocked(Sentry.captureException)).toHaveBeenCalledTimes(1);
  });

  test("a turn the fallback model completed is finished as usual, reported, and marked with the model that refused", async () => {
    const marker = vi.spyOn(costMarker, "emitClaudeCostMarker");
    await run([
      f.init(),
      f.fallbackNotice(),
      f.answer("ok", f.CLI_FALLBACK_MODEL),
      f.result({ modelUsage: { "claude-helper": {}, [f.CLI_FALLBACK_MODEL]: {} } }),
    ]);
    expect(assistantRows()).toEqual(["ok"]);
    await vi.waitFor(() => expect(mockNotifyTaskCompleted).toHaveBeenCalledTimes(1));
    expect(mockNotifyTaskStopped).not.toHaveBeenCalled();
    expect(stopEvents()).toEqual([tags("fallback", "refusal", { category: "cyber" })]);
    expect(marker.mock.calls.map(([m]) => [m.source, m.model])).toEqual([["agent-runner", AGENT_DEFAULT_MODEL]]);
  });
});
