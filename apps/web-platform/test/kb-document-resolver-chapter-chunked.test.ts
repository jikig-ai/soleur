// What the Concierge resolver does with the results of the PDF extractor (#3436, #14980). The extractor is replaced here, to get
// results that a made-up PDF cannot give. `concierge-long-pdf-real-resolver.test.ts` runs the real one.

import { createHash } from "crypto";
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import path from "path";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const { workspace, extractPdfText, extractPdfMetadata, extractPdfOutline, logWarn, report } = vi.hoisted(() => ({
  workspace: { path: "" },
  extractPdfText: vi.fn(),
  extractPdfMetadata: vi.fn(),
  extractPdfOutline: vi.fn(),
  logWarn: vi.fn(),
  report: vi.fn(),
}));

vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: async () => ({}),
  RuntimeAuthError: class RuntimeAuthError extends Error {},
}));
vi.mock("@/server/workspace-resolver", async (original) => ({
  ...(await original<typeof import("@/server/workspace-resolver")>()),
  resolveActiveWorkspacePath: async () => workspace.path,
}));
vi.mock("@/server/observability", () => ({ reportSilentFallback: report, warnSilentFallback: vi.fn(), mirrorWithDebounce: report }));
vi.mock("@/server/logger", () => ({
  createChildLogger: () => ({ debug: vi.fn(), info: vi.fn(), warn: logWarn, error: vi.fn() }),
}));
vi.mock("@/server/pdf-text-extract", async (original) => ({
  ...(await original<typeof import("@/server/pdf-text-extract")>()),
  extractPdfText,
  extractPdfMetadata,
  extractPdfOutline,
}));

import { resolveConciergeDocumentContext } from "@/server/kb-document-resolver";

const BYTES = Buffer.from("%PDF-1.4\nfake");
const CONTEXT_PATH = "knowledge-base/a-private-name.pdf";
const CHAPTERS = [
  { title: "A private title", startPage: 1, endPage: 33, depth: 0 },
  { title: "Chapter 2", startPage: 34, endPage: 66, depth: 0 },
  { title: "Chapter 3", startPage: 67, endPage: 100, depth: 0 },
];
const CUT = { text: "the opening pages", truncated: true, pageCount: 403, lastPage: 21, lastPagePartial: true };
const resolve = () => resolveConciergeDocumentContext({ userId: "u1", contextPath: CONTEXT_PATH });
const longPdfLines = () => logWarn.mock.calls.filter(([, message]) => message === "long-pdf").map(([fields]) => fields);

beforeAll(() => {
  workspace.path = realpathSync(mkdtempSync(path.join(tmpdir(), "kb-document-resolver-chapters-")));
  mkdirSync(path.join(workspace.path, "knowledge-base"));
  writeFileSync(path.join(workspace.path, CONTEXT_PATH), BYTES);
});
afterAll(() => rmSync(workspace.path, { recursive: true, force: true }));
beforeEach(() => {
  for (const spy of [extractPdfText, extractPdfMetadata, extractPdfOutline, logWarn, report]) spy.mockReset();
});

describe("a PDF whose text was cut", () => {
  it("has its chapters, the hash of the bytes and the pages of the opening text; the text is read once, up to 40 MB", async () => {
    extractPdfText.mockResolvedValueOnce(CUT);
    extractPdfOutline.mockResolvedValueOnce({ ok: true, outline: CHAPTERS, dropped: 2, full: false });
    expect(await resolve()).toEqual({
      artifactPath: CONTEXT_PATH,
      documentKind: "pdf",
      documentContent: "the opening pages",
      documentExtractMeta: {
        numPages: 403,
        openingPages: { last: 21, partial: true },
        chapters: CHAPTERS,
        sha256: createHash("sha256").update(BYTES).digest("hex"),
      },
    });
    expect(extractPdfText.mock.calls).toEqual([[expect.any(Buffer), 50_000, { maxBytes: 40 * 2 ** 20 }]]);
    expect(longPdfLines()).toEqual([{ pages: 403, megabytes: 0, outcome: "chapters", entries: 3, dropped: 2, full: false }]);
    expect(JSON.stringify(logWarn.mock.calls)).not.toMatch(/private|opening/);
  });

  it.each(["no_outline", "outline_too_shallow", "outline_out_of_order", "outline_too_long", "timeout", "parse_error"])(
    "keeps its opening text when the table of contents is refused: %s",
    async (reason) => {
      extractPdfText.mockResolvedValueOnce(CUT);
      extractPdfOutline.mockResolvedValueOnce({ ok: false, reason });
      const result = await resolve();
      expect(result.documentContent).toBe("the opening pages");
      expect(result.documentExtractError).toBeUndefined();
      expect(result.documentExtractMeta).toEqual({ numPages: 403, openingPages: { last: 21, partial: true } });
      expect(longPdfLines()).toEqual([expect.objectContaining({ outcome: reason, entries: 0 })]);
    },
  );
});

describe("other results", () => {
  it("a PDF that fits: the table of contents is not read", async () => {
    extractPdfText.mockResolvedValueOnce({ text: "all of it", truncated: false, pageCount: 200, lastPage: 200, lastPagePartial: false });
    expect(await resolve()).toEqual({ artifactPath: CONTEXT_PATH, documentKind: "pdf", documentContent: "all of it" });
    expect(extractPdfOutline).not.toHaveBeenCalled();
    expect(longPdfLines()).toEqual([]);
  });

  // The number of pages decides nothing in the Concierge any more. The leader still has that rule: `leader-document-resolver.test.ts`.
  it.each(["oversized_buffer", "encrypted", "parse_error"])("%s is given on as it is, without another read", async (error) => {
    extractPdfText.mockResolvedValueOnce({ error });
    expect(await resolve()).toEqual({ artifactPath: CONTEXT_PATH, documentKind: "pdf", documentExtractError: error });
    expect(extractPdfMetadata).not.toHaveBeenCalled();
    expect(extractPdfOutline).not.toHaveBeenCalled();
  });
});
