// Leader-path system-prompt coverage for the chapter-chunked branch
// (#3436 Phase 3.B — bundle PR feat-pdf-chapter-chunking-bundle).
// Symmetric to `soleur-go-runner-chapter-chunked-prompt.test.ts`.
//
// Phase 3.B revives the chapter-chunked directive in lockstep with
// the dispatch-time content-block attachment (TR4 → AC #18). When the
// leader resolver populates `documentExtractMeta.chapters`, the
// runner system prompt MUST carry the Table-of-contents preamble,
// content-block contract, leader-specific NO-ASK-on-Read clause, and
// chapter-prefix instruction.

import { vi, describe, test, expect, beforeEach } from "vitest";

process.env.NEXT_PUBLIC_SUPABASE_URL ??= "https://test.supabase.co";
process.env.NEXT_PUBLIC_APP_URL ??= "https://app.soleur.ai";

const { mockFrom, mockRpc, mockQuery, mockReadFileSync, resolveLeaderDocumentContextSpy } = vi.hoisted(
  () => ({
    mockFrom: vi.fn(),
    mockRpc: vi.fn(),
    mockQuery: vi.fn(),
    mockReadFileSync: vi.fn(),
    resolveLeaderDocumentContextSpy: vi.fn(),
  }),
);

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
  createClient: vi.fn(() => ({ from: mockFrom })),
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
vi.mock("../server/ws-handler", () => ({ sendToClient: vi.fn() }));
vi.mock("../server/logger", () => ({
  createChildLogger: () => ({ info: vi.fn(), warn: vi.fn(), error: vi.fn() }),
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
  abortableReviewGate: vi.fn().mockResolvedValue("Approve"),
  validateSelection: vi.fn(),
  extractReviewGateInput: vi.fn(),
  buildReviewGateResponse: vi.fn(),
  MAX_SELECTION_LENGTH: 200,
  REVIEW_GATE_TIMEOUT_MS: 300_000,
}));
vi.mock("../server/domain-leaders", () => {
  const leaders = [
    { id: "cpo", name: "CPO", title: "Chief Product Officer", description: "Product" },
  ];
  return { DOMAIN_LEADERS: leaders, ROUTABLE_DOMAIN_LEADERS: leaders };
});
vi.mock("../server/domain-router", () => ({ routeMessage: vi.fn() }));
vi.mock("../server/session-sync", () => ({ syncPull: vi.fn(async () => ({ heldFiles: 0, onRecovered: 0, pullReason: null, checkedAt: null })), syncPush: vi.fn() }));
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

// The document label (#10194) has its own suite; here its flag is off.
vi.mock("../server/resolve-untrusted-content-flags", () => ({
  resolveUntrustedContentFlags: vi.fn(async () => ({ classify: false, wrap: false })),
}));
vi.mock("../server/leader-document-resolver", () => ({
  resolveLeaderDocumentContext: resolveLeaderDocumentContextSpy,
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
import type { ConversationContext } from "../lib/types";
import {
  PDF_GATED_DIRECTIVE_LEAD,
  PDF_UNREADABLE_DIRECTIVE_LEAD,
  PDF_TOO_LONG_DIRECTIVE_LEAD,
} from "../server/soleur-go-runner";
import type { ChapterIndex } from "../server/pdf-text-extract";
import {
  createSupabaseMockImpl,
  createQueryMock,
} from "./helpers/agent-runner-mocks";

const BASE_USER_DATA = {
  workspace_path: "/tmp/test-workspace",
  repo_status: "ready",
  github_installation_id: 12345,
  repo_url: "https://github.com/alice/my-repo",
};

const PDF_PATH = "knowledge-base/test-fixtures/big-book.pdf";
const PDF_CONTEXT: ConversationContext = { path: PDF_PATH, type: "kb-viewer" };

const SAMPLE_CHAPTERS: ChapterIndex[] = [
  { title: "Introduction", startPage: 1, endPage: 12, depth: 0 },
  { title: "Architecture overview", startPage: 13, endPage: 47, depth: 0 },
  { title: "Authentication", startPage: 48, endPage: 102, depth: 0 },
];

beforeEach(() => {
  vi.clearAllMocks();
  mockReadFileSync.mockImplementation((filePath: string) => {
    if (String(filePath).includes("plugin.json")) {
      return JSON.stringify({ mcpServers: {} });
    }
    throw new Error(`ENOENT: no such file ${filePath}`);
  });
  resolveLeaderDocumentContextSpy.mockReset();
  createSupabaseMockImpl(mockFrom, { userData: BASE_USER_DATA, mockRpc });
  createQueryMock(mockQuery);
});

describe("agent-runner leader chapter-chunked branch (#3436 Phase 3.B PRESENT)", () => {
  test("emits chapter-chunked directive when resolver returns chapters", async () => {
    resolveLeaderDocumentContextSpy.mockResolvedValueOnce({
      artifactPath: PDF_PATH,
      documentKind: "pdf",
      documentExtractMeta: {
        numPages: 403,
        chapters: SAMPLE_CHAPTERS,
        fullExtractedText: "(extracted body)",
      },
    });

    await startAgentSession(
      "11111111-1111-4111-8111-111111111111",
      "conv-1",
      "cpo",
      undefined,
      undefined,
      PDF_CONTEXT,
    );

    const prompt: string = mockQuery.mock.calls[0][0].options.systemPrompt;

    // Chapter-chunked directive lands at the artifact frame.
    expect(prompt).toContain("Table of contents:");
    expect(prompt).toContain("1. Introduction (pages 1-12)");
    expect(prompt).toContain("`document` content block");
    expect(prompt).toMatch(/Prefix every reply with `\[Answering from chapter/);
    // Leader-specific NO-ASK on Read tool (Concierge omits — has no Read).
    expect(prompt).toContain("Do NOT invoke the Read tool on this PDF");
    // Does NOT regress to the bridge directive page-count copy.
    expect(prompt).not.toContain(PDF_TOO_LONG_DIRECTIVE_LEAD);
    expect(prompt).not.toContain(PDF_GATED_DIRECTIVE_LEAD);
    expect(prompt).not.toContain(PDF_UNREADABLE_DIRECTIVE_LEAD);
  });

  test("falls through to too_many_pages directive when chapters is unset (existing behavior)", async () => {
    resolveLeaderDocumentContextSpy.mockResolvedValueOnce({
      artifactPath: PDF_PATH,
      documentKind: "pdf",
      documentExtractError: "too_many_pages",
      documentExtractMeta: { numPages: 403 },
    });

    await startAgentSession(
      "11111111-1111-4111-8111-111111111111",
      "conv-2",
      "cpo",
      undefined,
      undefined,
      PDF_CONTEXT,
    );

    const prompt: string = mockQuery.mock.calls[0][0].options.systemPrompt;
    expect(prompt).not.toContain("Table of contents:");
    expect(prompt).toContain(PDF_TOO_LONG_DIRECTIVE_LEAD);
    expect(prompt).toContain("403");
  });
});
