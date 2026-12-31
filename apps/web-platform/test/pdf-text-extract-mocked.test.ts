// pdfjs-mocked tests for `pdf-text-extract.ts` (#3429).
//
// Lives in its own file so vitest's per-file module isolation prevents the
// `vi.mock("pdfjs-dist/legacy/build/pdf.mjs", …)` factory from leaking into
// the real-pdfjs tests in `pdf-text-extract.test.ts`. `vi.mock` calls are
// hoisted to the top of THIS file only.
//
// Covers:
//   - extractPdfMetadata > timeout (#3429) — when `getDocument` exceeds
//     METADATA_READ_TIMEOUT_MS, the function returns the timeout shape
//     and ends the thread.
//
// Note: `lazy_import_failed` direct coverage (#3438) lives in
// `pdf-text-extract.test.ts` using the `vi.doMock` + `vi.resetModules`
// pattern at test scope, which is the only shape that can induce a true
// import REJECTION (vitest's per-file `vi.mock` cannot — the factory IS
// the import).

import { Worker } from "node:worker_threads";

import { describe, it, expect, vi } from "vitest";

const { getDocumentSpy } = vi.hoisted(() => ({ getDocumentSpy: vi.fn() }));

vi.mock("pdfjs-dist/legacy/build/pdf.mjs", () => ({
  getDocument: getDocumentSpy,
  PDFWorker: class {},
}));

import {
  extractPdfMetadata,
  METADATA_READ_TIMEOUT_MS,
} from "@/server/pdf-text-extract";

describe("extractPdfMetadata timeout (#3429)", () => {
  it(
    "returns { ok: false, reason: 'timeout' } when getDocument exceeds METADATA_READ_TIMEOUT_MS, and ends the thread",
    { timeout: METADATA_READ_TIMEOUT_MS + 2000 },
    async () => {
      // Mock pdfjs to return a never-resolving loadingTask. The race
      // against METADATA_READ_TIMEOUT_MS (3s real time) must win, the
      // function must return the timeout shape, and the thread must end.
      //
      // Real timers — vitest fake-timer + dynamic-import interaction is
      // unreliable here (the lazy `await import("pdfjs-dist/...")` in
      // `extractPdfMetadata` defers the setTimeout queue past the
      // advanceTimersByTimeAsync trigger window). Paying 3s once is the
      // cheaper/more-reliable shape than fighting the fake-timer/Promise
      // ordering. Test-level timeout cap above prevents indefinite hang.
      getDocumentSpy.mockImplementation(() => ({
        promise: new Promise(() => {}),
      }));
      const ended = vi.spyOn(Worker.prototype, "terminate");
      const buf = Buffer.from("%PDF-1.4\nfake-but-pdfjs-mocked");
      const result = await extractPdfMetadata(buf);
      expect(result.ok).toBe(false);
      if (result.ok) return;
      expect(result.reason).toBe("timeout");
      expect(ended).toHaveBeenCalledTimes(1);
    },
  );
});
