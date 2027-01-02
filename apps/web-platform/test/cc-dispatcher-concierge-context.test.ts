/**
 * KB Concierge document-context resolver — exercises
 * `resolveConciergeDocumentContext` against the real filesystem under a
 * temp workspace. Mirrors the legacy `agent-runner.ts:595-631` injection
 * so the cc-soleur-go path stays at parity.
 */
import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { mkdtempSync, rmSync, mkdirSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import path from "path";

const {
  fetchUserWorkspacePathSpy,
  resolveActiveWorkspacePathSpy,
  extractPdfTextSpy,
  extractPdfMetadataSpy,
  reportSilentFallbackSpy,
} = vi.hoisted(() => ({
  fetchUserWorkspacePathSpy: vi.fn(),
  resolveActiveWorkspacePathSpy: vi.fn(),
  extractPdfTextSpy: vi.fn(),
  // 2026-05-07 follow-up to #3429: the resolver now imports
  // `extractPdfMetadata` for the page-count gate on the oversized_buffer
  // soft-route. Default the spy to a fail-closed shape so existing tests
  // (which never set it) fall through to the pre-#3429 routing.
  extractPdfMetadataSpy: vi.fn(async () => ({
    ok: false,
    reason: "parse_error" as const,
  })),
  reportSilentFallbackSpy: vi.fn(),
}));

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({
    from: () => ({
      select: () => ({
        eq: () => ({
          single: async () => fetchUserWorkspacePathSpy(),
        }),
      }),
    }),
  }),
}));

// PR-C §2.7 (#3244).
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: async () => ({
    from: () => ({
      select: () => ({
        eq: () => ({
          single: async () => fetchUserWorkspacePathSpy(),
        }),
      }),
    }),
  }),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));

vi.mock("@/server/workspace-resolver", async () => {
  const actual = await vi.importActual<typeof import("@/server/workspace-resolver")>(
    "@/server/workspace-resolver",
  );
  return {
    ...actual,
    resolveActiveWorkspacePath: resolveActiveWorkspacePathSpy,
    // ADR-044 PR-1: factory resolves this directly before the Promise.all.
    resolveActiveWorkspace: async (userId: string) => ({
      ok: true as const,
      workspaceId: userId,
    }),
  };
});

vi.mock("@/server/observability", () => ({
  hashUserId: (id: string) => `hash-of-${id}`,
  reportSilentFallback: reportSilentFallbackSpy,
  warnSilentFallback: vi.fn(),
  // #3369: mirrorWithDebounce extracted to observability.ts. This test
  // asserts on `reportSilentFallbackSpy` calls — forward debounced
  // mirrors straight through so the existing assertions don't need to
  // know about the new wrapper. (Tests that exercise debounce coalescing
  // live in observability-mirror-debounce.test.ts.)
  mirrorWithDebounce: reportSilentFallbackSpy,
  __resetMirrorDebounceForTests: vi.fn(),
  MIRROR_DEBOUNCE_MS: 5 * 60 * 1000,
}));

vi.mock("@/server/pdf-text-extract", async () => {
  // Spread the real module so threshold constants (LARGE_PDF_PAGE_THRESHOLD
  // etc.) stay in lockstep with the source — hardcoded test-side values
  // silently desync on a production threshold shift. Override only the
  // two functions whose behavior the test drives via spies.
  const actual = await vi.importActual<typeof import("@/server/pdf-text-extract")>(
    "@/server/pdf-text-extract",
  );
  return {
    ...actual,
    extractPdfText: extractPdfTextSpy,
    extractPdfMetadata: extractPdfMetadataSpy,
  };
});

import { resolveConciergeDocumentContext } from "@/server/cc-dispatcher";
import { _resetWorkspacePathCacheForTests } from "@/server/kb-document-resolver";

let tmpRoot: string;

beforeEach(() => {
  tmpRoot = mkdtempSync(path.join(tmpdir(), "concierge-ctx-"));
  fetchUserWorkspacePathSpy.mockResolvedValue({
    data: { workspace_path: tmpRoot },
    error: null,
  });
  // Per-test isolation comes from re-seeding this spy each case; the resolver
  // resolves the active-workspace path via `resolveActiveWorkspacePath` (no
  // value cache to leak across tests).
  resolveActiveWorkspacePathSpy.mockResolvedValue(tmpRoot);
  extractPdfTextSpy.mockReset();
  reportSilentFallbackSpy.mockReset();
  // Retained no-op (the workspace-path value cache was removed in the ADR-044
  // cutover); harmless.
  _resetWorkspacePathCacheForTests();
});

afterEach(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
  vi.clearAllMocks();
});

describe("resolveConciergeDocumentContext", () => {
  it("returns {} for empty contextPath", async () => {
    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "",
    });
    expect(out).toEqual({});
  });

  it("returns {} for null contextPath", async () => {
    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: null,
    });
    expect(out).toEqual({});
  });

  it("returns documentKind=pdf with documentContent when extractor succeeds", async () => {
    // #3338 — server-side PDF text extraction at cold-Query construction.
    // When a PDF is present in the workspace AND the extractor returns a
    // non-empty body within the inline cap, the resolver inlines it via
    // documentContent. The agent never has to call Read.
    mkdirSync(path.join(tmpRoot, "knowledge-base"), { recursive: true });
    writeFileSync(
      path.join(tmpRoot, "knowledge-base", "book.pdf"),
      Buffer.from("%PDF-1.4\nfake-bytes"),
    );
    extractPdfTextSpy.mockResolvedValueOnce({
      text: "Chapter 1\nIntroduction to Platform Engineering",
      truncated: false,
      pageCount: 12,
    });

    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/book.pdf",
    });
    expect(out.artifactPath).toBe("knowledge-base/book.pdf");
    expect(out.documentKind).toBe("pdf");
    expect(out.documentContent).toContain("Chapter 1");
    expect(extractPdfTextSpy).toHaveBeenCalledOnce();
  });

  it("falls through to documentKind=pdf without content when extractor errors (with errorClass)", async () => {
    // Corrupted, encrypted, or oversized PDFs surface a typed
    // `{ error: <class> }` from the extractor; the resolver falls through
    // to the runner with `documentExtractError` set and mirrors a Sentry
    // event tagged with the same class so operators see WHICH failure
    // shape fired without parsing breadcrumbs.
    mkdirSync(path.join(tmpRoot, "knowledge-base"), { recursive: true });
    writeFileSync(
      path.join(tmpRoot, "knowledge-base", "scanned.pdf"),
      Buffer.from("%PDF-1.4\ncorrupted"),
    );
    extractPdfTextSpy.mockResolvedValueOnce({ error: "corrupted" });

    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/scanned.pdf",
    });
    expect(out).toEqual({
      artifactPath: "knowledge-base/scanned.pdf",
      documentKind: "pdf",
      documentExtractError: "corrupted",
    });
    // Sentry mirror MUST fire so a degraded extractor path is observable
    // (per cq-silent-fallback-must-mirror-to-sentry).
    const sentryCalls = reportSilentFallbackSpy.mock.calls.filter(
      ([, opts]) => (opts as { op?: string })?.op === "extractPdfText",
    );
    expect(sentryCalls.length).toBe(1);
    // The errorClass MUST be on extra so operators read it directly off the
    // event without breadcrumb parsing.
    const [[, opts]] = sentryCalls as Array<
      [unknown, { extra?: { errorClass?: unknown } }]
    >;
    expect(opts.extra?.errorClass).toBe("corrupted");
  });

  it("mirrors empty_text distinctly via op: extractPdfText.empty_text", async () => {
    // Hypothesis B fold-in: a parsed-but-empty PDF (scanned image-only) is
    // its own failure class. Pre-fix, the resolver swallowed
    // text.length === 0 silently — no Sentry mirror — and the agent ran
    // into the apt-get cascade with no observability hook. Post-fix, the
    // extractor returns { error: "empty_text" } and the resolver mirrors
    // distinctly so Hypothesis B is distinguishable from Hypothesis A.
    mkdirSync(path.join(tmpRoot, "knowledge-base"), { recursive: true });
    writeFileSync(
      path.join(tmpRoot, "knowledge-base", "image-only.pdf"),
      Buffer.from("%PDF-1.4\nfake"),
    );
    extractPdfTextSpy.mockResolvedValueOnce({
      error: "empty_text",
      pageCount: 12,
    });

    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/image-only.pdf",
    });
    expect(out).toEqual({
      artifactPath: "knowledge-base/image-only.pdf",
      documentKind: "pdf",
      documentExtractError: "empty_text",
    });
    const sentryCalls = reportSilentFallbackSpy.mock.calls.filter(
      ([, opts]) =>
        (opts as { op?: string })?.op === "extractPdfText.empty_text",
    );
    expect(sentryCalls.length).toBe(1);
    const [[, opts]] = sentryCalls as Array<
      [unknown, { extra?: { errorClass?: unknown; pageCount?: unknown } }]
    >;
    expect(opts.extra?.errorClass).toBe("empty_text");
    expect(opts.extra?.pageCount).toBe(12);
  });

  it("encrypted PDFs surface documentExtractError=encrypted with a Sentry mirror", async () => {
    // Pinned in plan §Hypothesis C. The extractor's outer catch maps
    // pdfjs's PasswordException via `err.name === "PasswordException"`;
    // synthesizing spec-correct AES-128 in pure JS is disproportionate, so
    // the extractor-level test relies on this resolver-level mock to pin
    // the contract (`{ error: "encrypted" }` → documentExtractError +
    // Sentry op: extractPdfText).
    mkdirSync(path.join(tmpRoot, "knowledge-base"), { recursive: true });
    writeFileSync(
      path.join(tmpRoot, "knowledge-base", "locked.pdf"),
      Buffer.from("%PDF-1.4\nfake"),
    );
    extractPdfTextSpy.mockResolvedValueOnce({ error: "encrypted" });

    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/locked.pdf",
    });
    expect(out.documentExtractError).toBe("encrypted");
    expect(out.documentContent).toBeUndefined();
    const sentryCalls = reportSilentFallbackSpy.mock.calls.filter(
      ([, opts]) => (opts as { op?: string })?.op === "extractPdfText",
    );
    expect(sentryCalls.length).toBe(1);
    const [[, opts]] = sentryCalls as Array<
      [unknown, { extra?: { errorClass?: unknown } }]
    >;
    expect(opts.extra?.errorClass).toBe("encrypted");
  });

  it("lazy_import_failed (broken runner image) surfaces documentExtractError + Sentry mirror", async () => {
    // Production runner images can fail to lazy-load `pdfjs-dist` (broken
    // native dep, missing libstdc++). The extractor catches and returns
    // `{ error: "lazy_import_failed" }`. Pinned via mock — the actual
    // import failure is environment-specific and not reproducible in the
    // test runner.
    mkdirSync(path.join(tmpRoot, "knowledge-base"), { recursive: true });
    writeFileSync(
      path.join(tmpRoot, "knowledge-base", "any.pdf"),
      Buffer.from("%PDF-1.4\nfake"),
    );
    extractPdfTextSpy.mockResolvedValueOnce({ error: "lazy_import_failed" });

    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/any.pdf",
    });
    expect(out.documentExtractError).toBe("lazy_import_failed");
    const sentryCalls = reportSilentFallbackSpy.mock.calls.filter(
      ([, opts]) => (opts as { op?: string })?.op === "extractPdfText",
    );
    expect(sentryCalls.length).toBe(1);
    const [[, opts]] = sentryCalls as Array<
      [unknown, { extra?: { errorClass?: unknown } }]
    >;
    expect(opts.extra?.errorClass).toBe("lazy_import_failed");
  });

  it("oversized_buffer surfaces documentExtractError so the runner can pick the user-facing message", async () => {
    // Hypothesis A regression: the failure class flows through the resolver
    // so the runner emits a content-grounded "this PDF is too large" reply
    // instead of the apt-get cascade. Pre-fix, oversized was indistinguishable
    // from corrupted from the runner's perspective.
    mkdirSync(path.join(tmpRoot, "knowledge-base"), { recursive: true });
    writeFileSync(
      path.join(tmpRoot, "knowledge-base", "huge.pdf"),
      Buffer.from("%PDF-1.4\nfake"),
    );
    extractPdfTextSpy.mockResolvedValueOnce({ error: "oversized_buffer" });

    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/huge.pdf",
    });
    expect(out.documentExtractError).toBe("oversized_buffer");
    expect(out.documentContent).toBeUndefined();
  });

  it("missing PDF file (ENOENT) surfaces documentExtractError=read_failed without Sentry alarm (Bug B fix)", async () => {
    // Pre-fix (#3376 reproduction): readFile-ENOENT silently fell through to
    // bare `{ artifactPath, documentKind: "pdf" }` — no `documentExtractError` —
    // so the runner picked `buildPdfGatedDirective` and the agent's Read attempt
    // tripped Bug A's sandbox denial. Post-fix: surface `read_failed` so the
    // runner picks `buildPdfUnreadableDirective` instead.
    //
    // ENOENT is the expected "user deleted/renamed the file while sidebar was
    // open" case — it produces a graceful `read_failed` reply, not a
    // production incident. Per perf review #3384 P2-1 + the
    // `cq-silent-fallback-must-mirror-to-sentry` "first-time 404" exemption,
    // ENOENT skips the Sentry event (breadcrumb stays). The companion test
    // below verifies non-ENOENT errors DO still mirror.
    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/missing.pdf",
    });
    expect(out.artifactPath).toBe("knowledge-base/missing.pdf");
    expect(out.documentKind).toBe("pdf");
    expect(out.documentExtractError).toBe("read_failed");
    expect(extractPdfTextSpy).not.toHaveBeenCalled();
    const calls = reportSilentFallbackSpy.mock.calls.filter(
      ([, opts]) =>
        (opts as { op?: string })?.op === "extractPdfText.readFile",
    );
    expect(calls.length).toBe(0);
  });

  it("non-ENOENT readFile failure (EISDIR) DOES mirror to Sentry", async () => {
    // Companion to the ENOENT-exemption test above: when the PDF "path" is
    // actually a directory on disk (EISDIR — alarming), the resolver MUST
    // mirror to Sentry so operators see truly degraded states. Validates the
    // errno-conditional branch in the readFile catch.
    mkdirSync(path.join(tmpRoot, "knowledge-base", "book.pdf"), {
      recursive: true,
    });

    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/book.pdf",
    });
    expect(out.documentExtractError).toBe("read_failed");
    const calls = reportSilentFallbackSpy.mock.calls.filter(
      ([, opts]) =>
        (opts as { op?: string })?.op === "extractPdfText.readFile",
    );
    expect(calls.length).toBe(1);
    expect(
      (calls[0]?.[1] as { extra?: { errno?: string | null } })?.extra?.errno,
    ).toBe("EISDIR");
  });

  it("inlines the extractor's body when truncated=true is reported", async () => {
    // The resolver passes the extractor's body through verbatim — even when
    // truncated=true. Better than the Read-directive path (no body at all).
    // Test pins the contract (resolver inlines what extractor returned),
    // not the cap constant.
    mkdirSync(path.join(tmpRoot, "knowledge-base"), { recursive: true });
    writeFileSync(
      path.join(tmpRoot, "knowledge-base", "big.pdf"),
      Buffer.from("%PDF-1.4\nfake"),
    );
    const cappedBody = "x".repeat(50_000);
    extractPdfTextSpy.mockResolvedValueOnce({
      text: cappedBody,
      truncated: true,
      pageCount: 400,
      lastPage: 20,
      lastPagePartial: true,
      pagesWithText: [20],
      timedOut: false,
    });

    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/big.pdf",
    });
    expect(out.artifactPath).toBe("knowledge-base/big.pdf");
    expect(out.documentKind).toBe("pdf");
    expect(out.documentContent?.length).toBe(cappedBody.length);
  });

  it("inlines text body for small files within the workspace", async () => {
    mkdirSync(path.join(tmpRoot, "knowledge-base"), { recursive: true });
    writeFileSync(
      path.join(tmpRoot, "knowledge-base", "vision.md"),
      "# Vision\nWe build for users.",
    );

    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/vision.md",
    });
    expect(out.artifactPath).toBe("knowledge-base/vision.md");
    expect(out.documentKind).toBe("text");
    expect(out.documentContent).toContain("We build for users.");
  });

  it("rejects path-traversal attempts (returns {})", async () => {
    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "../../../etc/passwd",
    });
    expect(out).toEqual({});
  });

  it("rejects paths outside the knowledge-base/ subtree (returns {})", async () => {
    // Defense-in-depth: the resolver scopes every read to knowledge-base/.
    // A UI bug (or malicious client) requesting attachments/, .git/, etc.
    // gets dropped entirely — no path leakage into the LLM prompt.
    for (const path of [
      "attachments/other-conv/secret.txt",
      ".git/config",
      ".claude/settings.json",
      "knowledge_base/typo.md", // underscore, not dash
      "etc/passwd",
    ]) {
      const out = await resolveConciergeDocumentContext({
        userId: "u1",
        contextPath: path,
      });
      expect(out).toEqual({});
    }
  });

  it("missing text file drops to no-context (Bug A defense-in-depth)", async () => {
    // Bug B Phase 2.4: text-file readFile-ENOENT used to fall through to a
    // text Read directive — same Bug A vulnerability as the PDF gated path.
    // Post-fix: drop to no-context (`{}`) and mirror to Sentry. The runner
    // emits the bare router prompt; no relative-path Read is suggested.
    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/missing.md",
    });
    expect(out).toEqual({});
    const calls = reportSilentFallbackSpy.mock.calls.filter(
      ([, opts]) => (opts as { op?: string })?.op === "readFile",
    );
    expect(calls.length).toBe(1);
  });

  it("drops oversized text files to instruction-only (no content inlined)", async () => {
    mkdirSync(path.join(tmpRoot, "knowledge-base"), { recursive: true });
    writeFileSync(
      path.join(tmpRoot, "knowledge-base", "big.md"),
      "a".repeat(60_000),
    );
    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/big.md",
    });
    expect(out.artifactPath).toBe("knowledge-base/big.md");
    expect(out.documentKind).toBe("text");
    expect(out.documentContent).toBeUndefined();
  });

  it("uses provided content (skips read) when caller passes providedContent", async () => {
    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/anywhere.md",
      providedContent: "client-side body",
    });
    expect(out.artifactPath).toBe("knowledge-base/anywhere.md");
    expect(out.documentKind).toBe("text");
    expect(out.documentContent).toBe("client-side body");
  });

  it("provided content for a PDF still resolves as kind=pdf (no inlining)", async () => {
    const out = await resolveConciergeDocumentContext({
      userId: "u1",
      contextPath: "knowledge-base/foo.pdf",
      providedContent: "ignored-binary-bytes",
    });
    expect(out.artifactPath).toBe("knowledge-base/foo.pdf");
    expect(out.documentKind).toBe("pdf");
    expect(out.documentContent).toBeUndefined();
  });
});
