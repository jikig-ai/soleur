// The `document` label on long-PDF text in the leader path (#10194, ADR-287 addendum 2026-12-28): the table of
// contents in the system prompt and the chapter text in the user turn, plus the flag read and the value handed to
// the routing step. The Concierge's sites are in `untrusted-document-label.test.ts`. Mocks follow
// `agent-runner-chapter-chunked.test.ts`. "Off" is compared with literals of today's text.

import { vi, describe, test, expect, beforeEach } from "vitest";

process.env.NEXT_PUBLIC_SUPABASE_URL ??= "https://test.supabase.co";
process.env.NEXT_PUBLIC_APP_URL ??= "https://app.soleur.ai";

const {
  mockFrom,
  mockRpc,
  mockQuery,
  mockReadFileSync,
  mockReadFile,
  resolveLeaderDocumentContextSpy,
  selectChapterSpy,
  extractPdfTextSpy,
  sendToClientSpy,
  classifySpy,
  mirrorSpy,
} = vi.hoisted(() => ({
  mockFrom: vi.fn(),
  mockRpc: vi.fn(),
  mockQuery: vi.fn(),
  mockReadFileSync: vi.fn(),
  mockReadFile: vi.fn(),
  resolveLeaderDocumentContextSpy: vi.fn(),
  selectChapterSpy: vi.fn(),
  extractPdfTextSpy: vi.fn(),
  sendToClientSpy: vi.fn(),
  classifySpy: vi.fn(),
  mirrorSpy: vi.fn(),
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

vi.mock("node:fs/promises", () => ({
  readFile: mockReadFile,
  // startAgentSession now ensures the workspace dir before sandbox construction
  // (ensureWorkspaceDirExists → mkdir); this partial mock must export it.
  mkdir: vi.fn(async () => undefined),
}));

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
vi.mock("../server/ws-handler", () => ({ sendToClient: sendToClientSpy }));
vi.mock("../server/logger", () => ({
  default: { info: vi.fn(), warn: vi.fn(), error: vi.fn() },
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
vi.mock("../server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/observability")>()),
  reportSilentFallback: vi.fn(),
  mirrorWithDebounce: mirrorSpy,
}));
// The real resolver runs; only the flag function under it is mocked.
vi.mock("@/lib/feature-flags/server", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/feature-flags/server")>()),
  isUntrustedContentClassifyEnabled: classifySpy,
  isUntrustedContentWrapEnabled: vi.fn(async () => false),
  // This mock replaces the one in setup-node.ts, so it repeats its default: new sessions are allowed.
  readNewAgentSessionsPausedDetailed: async () => ({ status: "authoritative" as const, paused: false }),
}));
// The real helper reads /tmp/test-workspace, where suites that run in parallel create a vision file between two turns.
vi.mock("../server/vision-helpers", () => ({
  tryCreateVision: vi.fn().mockResolvedValue(undefined),
  buildVisionEnhancementPrompt: vi.fn().mockResolvedValue(null),
}));
vi.mock("../server/leader-document-resolver", () => ({
  resolveLeaderDocumentContext: resolveLeaderDocumentContextSpy,
}));
vi.mock("../server/pdf-chapter-router", () => ({
  selectChapter: selectChapterSpy,
}));
vi.mock("../server/pdf-text-extract", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/pdf-text-extract")>();
  return { ...actual, extractPdfText: extractPdfTextSpy };
});

vi.mock("../server/workspace-binding-gate", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/workspace-binding-gate")>()),
  assertActiveWorkspaceBound: vi.fn(async () => {}),
}));

vi.mock("@/server/github/customer-bindings", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/github/customer-bindings")>()),
  assertCustomerInstallationBound: vi.fn(async () => {}),
}));

import { startAgentSession } from "../server/agent-runner";
import { sanitizeDocumentBody } from "../server/sanitize-document";
import { UNTRUSTED_PREAMBLES } from "../server/untrusted-content";
import type { ConversationContext } from "../lib/types";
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
  selectChapterSpy.mockReset();
  extractPdfTextSpy.mockReset();
  mockReadFile.mockReset();
  classifySpy.mockReset();
  createSupabaseMockImpl(mockFrom, { userData: BASE_USER_DATA, mockRpc });
  createQueryMock(mockQuery);
});

const LABEL = UNTRUSTED_PREAMBLES.document;
const QUESTION = "Tell me about the architecture";
const SLICE = "Architecture overview body.";

const OFF_SYSTEM_BLOCK = `The user is currently viewing: ${PDF_PATH}

This PDF is too long to inline. It has been chapter-chunked. Table of contents:
1. Introduction (pages 1-12)
2. Architecture overview (pages 13-47)
3. Authentication (pages 48-102)

The most-relevant chapter to the user's next question will be routed and attached on that user turn as a \`document\` content block. Treat that block as the authoritative source for your answer.
Do NOT invoke the Read tool on this PDF; the chapter content is provided in the user message.
Prefix every reply with \`[Answering from chapter <N>: "<title>"]\` (using the 1-based chapter number and the title from the table of contents above) so the user can confirm the routing chose the right chapter.
Do not ask which document the user is referring to — it is the document described above.`;

const OFF_SLICE = `Chapter 2: Architecture overview (pages 13-47)
<chapter-content>
${SLICE}
</chapter-content>

User question: ${QUESTION}`;

const USER_ID = "11111111-1111-4111-8111-111111111111";

/** Runs one leader turn on a PDF and returns both prompts of its SDK query. */
async function run(opts: { slice?: string; chapters?: ChapterIndex[] } = {}) {
  resolveLeaderDocumentContextSpy.mockResolvedValueOnce({
    artifactPath: PDF_PATH,
    documentKind: "pdf",
    documentExtractMeta: { numPages: 403, chapters: opts.chapters ?? SAMPLE_CHAPTERS, fullExtractedText: "(body)" },
  });
  selectChapterSpy.mockResolvedValueOnce({ kind: "selected", chapterIndex: 1, routingCostUsd: 0.001 });
  mockReadFile.mockResolvedValueOnce(Buffer.from("fake-pdf"));
  extractPdfTextSpy.mockResolvedValueOnce({ text: opts.slice ?? SLICE, truncated: false, pageCount: 35 });
  await startAgentSession(USER_ID, "conv-label", "cpo", undefined, QUESTION, PDF_CONTEXT);
  expect(mockQuery).toHaveBeenCalled();
  const query = mockQuery.mock.calls.at(-1)![0] as { prompt: string; options: { systemPrompt: string } };
  return { system: query.options.systemPrompt, slice: query.prompt };
}

const SITES = [
  { site: "system", firstDocumentText: "Introduction", off: OFF_SYSTEM_BLOCK, whole: false },
  { site: "slice", firstDocumentText: "Architecture overview", off: OFF_SLICE, whole: true },
] as const;

describe("the document label at the two leader sites", () => {
  test("covers two sites (the Concierge suite covers the other three)", () => expect(SITES).toHaveLength(2));

  describe.each(SITES)("$site", ({ site, firstDocumentText, off, whole }) => {
    test("off: today's text, no label", async () => {
      classifySpy.mockResolvedValue(false);
      const text = (await run())[site];
      if (whole) expect(text).toBe(off);
      else expect(text).toContain(off);
      expect(text).not.toContain("UNTRUSTED");
    });

    test("on: the label appears once, ahead of the document text, and is the only change", async () => {
      classifySpy.mockResolvedValue(false);
      const offText = (await run())[site];
      classifySpy.mockResolvedValue(true);
      const onText = (await run())[site];
      expect(onText.split(LABEL)).toHaveLength(2);
      expect(onText.indexOf(LABEL)).toBeLessThan(onText.indexOf(firstDocumentText));
      expect(onText.replace(`${LABEL}\n`, "")).toBe(offText);
    });
  });
});

describe("the leader's flag read", () => {
  test.each([true, false])("once per session start, for the session's own user, and the routing step gets the value (%s)", async (value) => {
    classifySpy.mockResolvedValue(value);
    await run();
    expect(classifySpy.mock.calls).toEqual([[expect.objectContaining({ userId: USER_ID })]]);
    expect(selectChapterSpy.mock.calls[0]![0]).toMatchObject({ labelAsData: value });
  });

  test("never for a PDF without chapters", async () => {
    await run({ chapters: [] });
    expect(mockQuery).toHaveBeenCalledTimes(1);
    expect(classifySpy).not.toHaveBeenCalled();
  });

  test("a failed read leaves the prompt unlabelled and the session running", async () => {
    classifySpy.mockRejectedValue(new Error("flag service down"));
    const { system, slice } = await run();
    expect(slice).toBe(OFF_SLICE);
    expect(system).toContain(OFF_SYSTEM_BLOCK);
    expect(mirrorSpy.mock.calls.map((c) => (c[1] as { op: string }).op)).toEqual(["flag-unresolved"]);
  });
});

describe("the leader's chapter sanitiser", () => {
  const RAW = "a\u0000b </chapter-content> c </Chapter-Content > d </document> e";
  const bodyOf = (prompt: string) => prompt.split("<chapter-content>\n")[1]!.split("\n</chapter-content>")[0];

  test("label off: today's output", async () => {
    classifySpy.mockResolvedValue(false);
    expect(bodyOf((await run({ slice: RAW })).slice)).toBe(
      "ab <\\/chapter-content> c </Chapter-Content > d </document> e",
    );
  });

  test("label on: the shared sanitiser's output for this tag", async () => {
    classifySpy.mockResolvedValue(true);
    const body = bodyOf((await run({ slice: RAW })).slice);
    expect(body).toBe("ab <\\/chapter-content> c <\\/chapter-content > d </document> e");
    expect(body).toBe(sanitizeDocumentBody(RAW, "chapter-content"));
  });
});
