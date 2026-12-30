// Server-side PDF text extraction for KB Concierge document context (#3338).
//
// The Concierge can't reliably ask the model to call the SDK Read tool on a
// PDF the user is viewing — even with the gated capability + named-binary
// exclusion directives (PRs #3253/#3263/#3278/#3287/#3288/#3294), the model's
// training prior on `pdftotext` / `pdfplumber` / `pdf-parse` / `apt-get` still
// occasionally wins and pops a Bash modal at the end user (or a `find` modal
// when it tries to discover the file). The durable fix is to extract the PDF's
// text on the server at cold-Query construction so the agent sees an inline
// `<document>...</document>` body and never has to call Read.
//
// Implementation mirrors `kb-preview-metadata.ts`: lazy-import
// `pdfjs-dist/legacy/build/pdf.mjs`, `isEvalSupported: false`,
// `doc.destroy()`-in-finally. The legacy entry ships with a Node fake worker
// so `GlobalWorkerOptions` does not need to be set; metadata-only callers
// (`readPdfMetadata`) prove this works at cold-start. Encrypted PDFs reject
// cleanly because no `onPassword` callback is registered.
//
// Cap shape (2026-05-06 follow-up to #3337/#3338):
//   - Input buffer cap is by default the SHARED constant `MAX_AGENT_READABLE_PDF_SIZE`
//     from `@/lib/attachment-constants` (24 MB). The Concierge passes its own, larger
//     one: `MAX_OPENED_PDF_BYTES` (#14980). Aligning the extractor with
//     the upload validator closes Hypothesis A from
//     `2026-05-06-fix-extract-pdf-text-null-in-production-plan.md`: a PDF in
//     the [15 MB, 24 MB] band would pass upload but trip an unaligned 15 MB
//     extractor cap, returning null → the apt-get cascade.
//   - Output text cap = `capChars` (caller-provided). Page iteration halts
//     once the running length exceeds the cap; the last page is sliced at a
//     code-unit boundary. Reports `truncated: true` when the cap fired, or
//     the page limit or the time limit.
//
// Failure shape: the extractor returns a discriminated union — either a
// successful `PdfTextExtractResult` OR `{ error: <PdfExtractErrorClass> }`.
// The CALLER mirrors the failure to Sentry (per
// `cq-silent-fallback-must-mirror-to-sentry`) and uses `errorClass` to drive
// the user-facing fallback prompt (`buildPdfUnreadableDirective` —
// soleur-go-runner.ts) instead of the apt-get-prone gated Read directive.

import { setImmediate as yieldToEventLoop } from "node:timers/promises";

import { MAX_AGENT_READABLE_PDF_SIZE } from "@/lib/attachment-constants";
import { reportSilentFallback } from "./observability";
import { buildOutline, type ChapterIndex, type OutlineItem, type OutlineList, type OutlineRefusal } from "./pdf-outline";
import { toPdfjsData } from "./pdfjs-input";

export type { ChapterIndex };

/**
 * Hard cap on page iteration count. PDFs declare /Pages /Count independently
 * of byte size — a 1 MB attacker-crafted PDF can claim 1,000,000 empty pages
 * and pin the event loop calling getPage()+getTextContent() in a loop the
 * cap-at-capChars break never escapes (each page produces 0 chars). Bound
 * the loop independently. Real-world books rarely exceed a few hundred
 * pages; KB documents are typically &lt;200.
 */
const MAX_PAGES = 500;

/**
 * Distinguishable failure shapes surfaced to the caller. The caller mirrors
 * to Sentry with `extra.errorClass = <one of these>` so operators can read
 * the failure class directly off the event without parsing breadcrumbs, and
 * the runner picks an appropriate user-facing message in
 * `buildPdfUnreadableDirective`.
 */
export type PdfExtractErrorClass =
  | "oversized_buffer"
  | "lazy_import_failed"
  | "encrypted"
  | "corrupted"
  | "parse_error"
  | "empty_text"
  // 2026-05-06 follow-up to #3353: `readFile` failed in
  // `kb-document-resolver` BEFORE the buffer ever reached the extractor.
  // Surfaced through the same typed-error path so the runner picks
  // `buildPdfUnreadableDirective` instead of falling back to the gated
  // Read directive (which lands the agent in the sandbox-deny path that
  // produced the "outside my workspace boundary" reply in #3376).
  | "read_failed"
  // 2026-05-07 follow-up to #3429, leader path only (#14980): bridge fix
  // for the large-PDF soft-route timeout. When `oversized_buffer`
  // fires (>24MB) AND the resolver's metadata-only pdfjs read reports `numPages >
  // LARGE_PDF_PAGE_THRESHOLD`, surface this HARD class so the runner
  // routes to `buildPdfTooLongDirective` instead of `buildPdfGatedDirective`.
  // Avoids the ~21-call SDK Read fanout that exceeds the 90s idle-reaper
  // window on 400+ page PDFs.
  | "too_many_pages";

// Threshold derivation (#3429): floor(90s reaper / ~10s per Read call) *
// 20 pages-per-call - safety margin = 160 pages → 150 for headroom.
// Single exported constant — trivially adjustable downward if real-world
// per-Read latency proves higher (post-merge calibration via Sentry
// breadcrumbs). Reversible via one-line edit; no architectural commitment.
export const LARGE_PDF_PAGE_THRESHOLD = 150;

// Largest PDF that is opened at all. The hosted chat reads text, outline and
// chapters up to here (#14980); other callers of `extractPdfText` keep the
// 24 MB default. It bounds the memory for a malformed PDF: pdfjs can use 3 to
// 5 times the file size while it builds the xref (2026-04-18 learning), so
// about 200 MB. Above it the caller gets `oversized_buffer`.
//
// Written `40 << 20` because the `kb-pdf-cap-alignment` guard forbids
// `<n> * 1024 * 1024` in this file: the limit for uploads must not get a
// second value here by accident. This one is a second limit on purpose.
export const MAX_OPENED_PDF_BYTES = 40 << 20;

/**
 * Sentry feature-tag dictionary for both PDF resolvers. The Concierge
 * resolver passes the implicit default (or the explicit `CONCIERGE` tag);
 * the leader resolver passes the `LEADER` tag. Hoisted to a single shared
 * record so a future rename is one edit, not five.
 */
export const PDF_FEATURE_TAGS = {
  CONCIERGE: "kb-concierge-context",
  LEADER: "leader-context",
} as const;

// `Promise.race` timeout on the pdfjs metadata-only `getDocument` call
// (#3429). 3s caps the wall-clock cost in the resolver's hot path. On
// timeout we call `loadingTask.destroy()` (per pdfjs-dist@5.4.296
// `types/src/display/api.d.ts:872`: "Abort all network requests and
// destroy the worker") and return the timeout shape; the resolver
// fail-closes to existing soft-route behavior.
export const METADATA_READ_TIMEOUT_MS = 3000;

/** For the reads of the Concierge: a message waits for its text, and the messages after it wait too. */
export const CONCIERGE_TEXT_TIMEOUT_MS = 10_000;

export type PdfMetadataReadResult =
  | { ok: true; numPages: number }
  | { ok: false; reason: "oversized" | "timeout" | "parse_error" };

// Walk-cost ceiling for `pdfjs.getDocument` + `getOutline` + per-entry
// `getDestination`/`getPage`. 5s is loose enough for 500+ entries on
// real-world publisher TOCs (Manning/O'Reilly) while still bounding the
// resolver's hot-path cost.
export const OUTLINE_READ_TIMEOUT_MS = 5000;

export type PdfOutlineReadResult =
  | Extract<OutlineList, { ok: true }>
  | {
      ok: false;
      reason: OutlineRefusal | "parse_error";
      dropped?: number;
      entries?: number;
      /** With `parse_error`: the text of the same bytes was read, so it is nearly always a fault of ours. Else: a lookup that threw. */
      errorName?: string;
    };

export interface PdfTextExtractResult {
  text: string;
  truncated: boolean;
  pageCount: number;
  /** The last page (1-based) that has text in `text`. */
  lastPage: number;
  /** The text stops inside `lastPage`. */
  lastPagePartial: boolean;
  /** The pages (1-based) that have text in `text`. A scanned or blank page has none. */
  pagesWithText: number[];
  /** `truncated` because of `timeoutMs`: another try can give more. */
  timedOut: boolean;
}

export interface PdfTextExtractError {
  error: PdfExtractErrorClass;
  /** Optional hint — populated for `empty_text` so operators see how many
   *  pages the parser saw before producing zero text (scanned PDF signal). */
  pageCount?: number;
  /** `read_failed` because of `timeoutMs`, and not because the file cannot be read. */
  timedOut?: true;
}

/** pdfjs waits for the page that it is reading before it closes a document, and a page that hangs never ends. */
const CLOSE_TIMEOUT_MS = 2_000;

/** Frees the document, also while it is being opened. Never throws and never waits for long: the caller holds up messages. */
async function closeDocument(
  loadingTask: { destroy: () => Promise<void> },
  featureTag: string,
  extra: Record<string, unknown> | undefined,
): Promise<void> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const limit = new Promise<"late">((resolve) => {
    timer = setTimeout(() => resolve("late"), CLOSE_TIMEOUT_MS);
  });
  const outcome = await Promise.race([loadingTask.destroy().catch(() => {}), limit]);
  clearTimeout(timer);
  if (outcome === "late") {
    reportSilentFallback(null, {
      feature: featureTag,
      op: "pdfjs.close",
      message: "a PDF was not closed in time: its memory may still be held",
      extra,
    });
  }
}

/**
 * Extract text from a PDF buffer using the in-process `pdfjs-dist` parser.
 * On parse failure (corrupted, encrypted, oversized input, lazy-import
 * failure), returns `{ error: <class> }` instead of null — the caller drives
 * a content-grounded fallback prompt off the class so the model never falls
 * back to the apt-get / find Bash cascade.
 */
export async function extractPdfText(
  buffer: Buffer | Uint8Array,
  capChars: number,
  options?: {
    featureTag?: string;
    startPage?: number;
    endPage?: number;
    /** The largest file to open. Default: the limit for uploads that an agent reads. */
    maxBytes?: number;
    /**
     * Stop after this time. The text so far then counts as cut, and without any the result is `read_failed`: `empty_text` would say
     * that the pages are scanned. `timedOut` is set in both cases. It cannot interrupt one step of pdfjs, which runs on this thread
     * and can take many seconds for one page. Default: no limit.
     */
    timeoutMs?: number;
    /** Ids for our reports about this read. */
    reportExtra?: Record<string, unknown>;
  },
): Promise<PdfTextExtractResult | PdfTextExtractError> {
  // featureTag disambiguates Sentry mirrors between callers (Concierge vs
  // leader). Default preserves the legacy behavior so existing call sites
  // remain wire-compatible. The leader-document resolver passes
  // `featureTag: "leader-context"` so operators can filter leader-side
  // lazy-import failures from Concierge fires.
  const featureTag = options?.featureTag ?? PDF_FEATURE_TAGS.CONCIERGE;
  if (buffer.length > (options?.maxBytes ?? MAX_AGENT_READABLE_PDF_SIZE)) {
    return { error: "oversized_buffer" };
  }
  // Validate page-range request shape BEFORE invoking pdfjs (#3436 §Phase 2).
  // `endPage <= numPages` is checked after pdfjs returns numPages; here we
  // only validate intra-arg consistency.
  const startPage = options?.startPage;
  const endPage = options?.endPage;
  if (startPage !== undefined || endPage !== undefined) {
    if (
      startPage === undefined ||
      endPage === undefined ||
      !Number.isInteger(startPage) ||
      !Number.isInteger(endPage) ||
      startPage < 1 ||
      endPage < startPage
    ) {
      return { error: "parse_error" };
    }
  }

  // Lazy import — paid once per process (shared with `readPdfMetadata`).
  // Mirror to Sentry so a future runtime regression diagnoses itself
  // (e.g., a base-image refresh that drops Node below the engines.node
  // floor). `process.getBuiltinModule` was added in Node 22.3 / 20.16;
  // pdfjs-dist@5 calls it during module init.
  let pdfjs: typeof import("pdfjs-dist/legacy/build/pdf.mjs");
  try {
    // If you add or rename a bare-specifier `await import()` here, mirror it
    // in the build-time `require.resolve` assertion in apps/web-platform/Dockerfile
    // (see #3422) — otherwise a missing dep silently routes through the catch
    // below and surfaces only as a WARN Sentry breadcrumb.
    pdfjs = await import("pdfjs-dist/legacy/build/pdf.mjs");
  } catch (importErr) {
    reportSilentFallback(importErr, {
      feature: featureTag,
      op: "extractPdfText.import",
      extra: {
        nodeVersion: process.versions.node,
        message: (importErr as Error)?.message ?? "",
      },
    });
    return { error: "lazy_import_failed" };
  }

  // pdfjs-dist@5+ rejects Buffer, and takes the bytes away from the caller: the
  // shared helper makes a copy.
  const data = toPdfjsData(buffer);

  const timeoutMs = options?.timeoutMs;
  let late = false;
  let timer: ReturnType<typeof setTimeout> | undefined;
  /** The result of one step, or null when the time is up. Asked after the step too: a step that never yields holds the timer back. */
  const deadline = timeoutMs === undefined ? undefined : Date.now() + timeoutMs;
  const timeIsUp = new Promise<null>((resolve) => {
    if (timeoutMs !== undefined) timer = setTimeout(() => resolve(null), timeoutMs);
  });
  async function inTime<T>(step: Promise<T>): Promise<T | null> {
    // A step that loses the race can still fail, when the document is closed under it.
    step.catch(() => {});
    const result = await Promise.race([step, timeIsUp]);
    late = result === null || (deadline !== undefined && Date.now() > deadline);
    return result;
  }

  const loadingTask = pdfjs.getDocument({
    data,
    isEvalSupported: false,
    // No `onPassword` callback — encrypted PDFs reject with PasswordException
    // and we surface the class. The runner translates "encrypted" into a
    // content-grounded fallback prompt; the agent does NOT attempt to Read
    // the file (which would also fail for the same reason).
  });
  try {
    const doc = await inTime(loadingTask.promise);
    if (doc === null || late) return { error: "read_failed", timedOut: true };

    const pageCount = doc.numPages;
    // Validate page-range against the actual page count (#3436 §Phase 2).
    // `endPage > numPages` is treated as caller-side bug → parse_error
    // (existing class — no new union member per plan).
    if (endPage !== undefined && endPage > pageCount) {
      return { error: "parse_error" };
    }
    // Resolve the iteration window. Range-mode iterates [startPage, endPage]
    // (1-based, inclusive). Whole-doc mode preserves the legacy contract.
    const rangeStart = startPage ?? 1;
    const rangeEnd = endPage ?? pageCount;
    // Independent cap: even if total text stays under capChars (e.g., empty
    // pages), the page-iteration loop has a cost per page (getPage +
    // getTextContent + cleanup). Bound it so attacker-declared numPages
    // can't pin the cold-Query event loop. Range-mode applies the cap to
    // the slice width — a single-chapter request still gets MAX_PAGES of
    // headroom so a 500-page chapter (improbable but valid) is iterable.
    const requestedSpan = rangeEnd - rangeStart + 1;
    const effectiveSpan = Math.min(requestedSpan, MAX_PAGES);
    const effectivePageLimit = rangeStart + effectiveSpan - 1;
    let text = "";
    let truncated = false;
    let lastPage = rangeStart;
    let lastPagePartial = false;
    let timedOut = false;
    const pagesWithText: number[] = [];

    const readPage = async (pageNum: number): Promise<string> => {
      const page = await doc.getPage(pageNum);
      try {
        const content = await page.getTextContent();
        const items = content.items as Array<{ str?: string }>;
        let pageText = "";
        for (const item of items) {
          if (typeof item.str === "string" && item.str.length > 0) {
            pageText += item.str + " ";
          }
        }
        return pageText;
      } finally {
        // Free per-page resources promptly on big PDFs.
        page.cleanup();
      }
    };

    for (let pageNum = rangeStart; pageNum <= effectivePageLimit; pageNum++) {
      const pageText = await inTime(readPage(pageNum));
      if (pageText !== null) {
        // One line break between pages. The model is not told to count them.
        const piece = pageNum === rangeStart ? pageText : "\n" + pageText;
        if (text.length + piece.length > capChars) {
          // Halt — slice the partial page at the cap and stop iterating.
          const fits = piece.slice(0, capChars - text.length);
          if (fits.trim() !== "") {
            lastPage = pageNum;
            lastPagePartial = true;
            pagesWithText.push(pageNum);
          }
          text += fits;
          truncated = true;
          break;
        }
        text += piece;
        if (pageText.trim() !== "") {
          lastPage = pageNum;
          pagesWithText.push(pageNum);
        }
      }
      if (late && (pageText === null || pageNum < rangeEnd)) {
        truncated = true;
        timedOut = true;
        break;
      }
      // pdfjs runs on this thread and its awaits do not return to the event loop, so without this every other conversation in
      // the process waits for the whole page range (#14871).
      await yieldToEventLoop();
    }

    // Surface the page-cap as a truncation signal so observability can
    // distinguish "huge book, body fit" from "page-cap kicked in".
    if (rangeEnd > effectivePageLimit) {
      truncated = true;
    }

    // Hypothesis B fold-in: a parsed-but-text-empty PDF (scanned image-only
    // document) is its own failure class. Returning success with
    // `text: ""` would let the resolver mirror nothing to Sentry and fall
    // through to a directive the agent can't satisfy. Promote to a typed
    // error so the caller picks the scanned-PDF user-facing message.
    // Blank pages still bring a line break each.
    if (text.trim() === "") {
      return timedOut ? { error: "read_failed", pageCount, timedOut } : { error: "empty_text", pageCount };
    }

    return { text, truncated, pageCount, lastPage, lastPagePartial, pagesWithText, timedOut };
  } catch (err) {
    // pdfjs's PasswordException / InvalidPDFException are NOT both re-exported
    // from the legacy entry (`pdfjs-dist/legacy/build/pdf.mjs`). InvalidPDFException
    // is in the export block; PasswordException is not. Both inherit from
    // BaseException which sets `this.name = "PasswordException"` /
    // `"InvalidPDFException"` in the constructor — so name-based dispatch is
    // the most portable check. instanceof `pdfjs.InvalidPDFException` would
    // also work for one of them; using `.name` for both keeps the branch
    // symmetric and survives any future re-export reshuffle.
    const name = (err as { name?: unknown } | null)?.name;
    if (name === "PasswordException") return { error: "encrypted" };
    if (name === "InvalidPDFException") return { error: "corrupted" };
    return { error: "parse_error" };
  } finally {
    clearTimeout(timer);
    await closeDocument(loadingTask, featureTag, { ...options?.reportExtra, read: "text" });
  }
}

/**
 * Metadata-only pdfjs read for the page-count gate (#3429).
 *
 * The leader resolver invokes this when `extractPdfText` raised
 * `oversized_buffer` (>24MB) to obtain `numPages` cheaply WITHOUT paying the per-page text
 * iteration cost. Wrapped in three independent safety bounds:
 *
 *   1. Byte ceiling: refuse buffers >40 MB BEFORE invoking pdfjs (bounds RSS).
 *   2. Timeout: `Promise.race` against `METADATA_READ_TIMEOUT_MS` (3s).
 *   3. Cancel-on-timeout: `loadingTask.destroy()` aborts the in-flight
 *      worker per pdfjs-dist@5.4.296 `types/src/display/api.d.ts:872`.
 *
 * The function never throws — every error path returns the typed
 * `PdfMetadataReadResult` failure shape so the resolver can drive
 * fail-closed routing without a try/catch at the call site.
 */
export async function extractPdfMetadata(
  buffer: Buffer | Uint8Array,
): Promise<PdfMetadataReadResult> {
  // 1. Pre-pdfjs byte ceiling. Bounds RSS without invoking the parser.
  if (buffer.length > MAX_OPENED_PDF_BYTES) {
    return { ok: false, reason: "oversized" };
  }

  // 2. Lazy import — paid once per process (shared with `extractPdfText`).
  let pdfjs: typeof import("pdfjs-dist/legacy/build/pdf.mjs");
  try {
    pdfjs = await import("pdfjs-dist/legacy/build/pdf.mjs");
  } catch {
    // Lazy_import_failed is dominated by Node-engine drift and bounded
    // by the repo's three-layer enforcement (engines + .nvmrc + CI). We
    // surface as `parse_error` here because the gate's behavior is
    // identical (fail-closed to existing soft-route routing) and there
    // is no caller-actionable distinction.
    return { ok: false, reason: "parse_error" };
  }

  // 3. Buffer → Uint8Array copy — shared helper from `pdfjs-input.ts`
  //    keeps `extractPdfText` and `extractPdfMetadata` byte-equivalent on the
  //    pdfjs-dist@5+ "Buffer is not Uint8Array" rejection.
  const data = toPdfjsData(buffer);

  // 4. Race the loadingTask.promise against a timeout. On timeout we call
  //    `loadingTask.destroy()` (the synchronous handle owns the cancel API
  //    — `doc` may not have resolved yet).
  const loadingTask = pdfjs.getDocument({ data, isEvalSupported: false });

  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<"__timeout__">((resolve) => {
    timer = setTimeout(() => resolve("__timeout__"), METADATA_READ_TIMEOUT_MS);
  });

  try {
    const winner = await Promise.race([loadingTask.promise, timeout]);
    if (winner === "__timeout__") {
      // Cancel the in-flight task — releases the worker + xref allocation.
      // Fire-and-forget; the resolver has already decided to fail-closed.
      void loadingTask.destroy().catch(() => {});
      return { ok: false, reason: "timeout" };
    }
    // winner is the resolved doc. numPages is synchronous on the doc.
    const doc = winner;
    const numPages = doc.numPages;
    void doc.destroy().catch(() => {});
    return { ok: true, numPages };
  } catch {
    // getDocument rejection (corrupted, encrypted, malformed). The doc
    // never resolved so loadingTask.destroy() is the cleanup path.
    void loadingTask.destroy().catch(() => {});
    return { ok: false, reason: "parse_error" };
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

const errorName = (err: unknown): string => (err instanceof Error ? err.name : "unknown");

/**
 * Reads the table of contents of a long PDF as a list of parts (#3436, #14980). The rules are in `pdf-outline.ts`.
 *
 * The time limit is a deadline taken before the file is opened. The timer covers the opening only: after that pdfjs answers
 * from this thread without going back to the event loop, so a timer could not fire. `timeIsUp` is asked after every lookup.
 * Contents that are too slow below the top level are still used, with that entry divided by pages. Never throws.
 */
export async function extractPdfOutline(
  buffer: Buffer | Uint8Array,
  /** Ids for our reports about this read. */
  reportExtra?: Record<string, unknown>,
): Promise<PdfOutlineReadResult> {
  // The Concierge has read the text of the same bytes under this limit. Checked again for a later caller (#14979).
  if (buffer.length > MAX_OPENED_PDF_BYTES) {
    return { ok: false, reason: "parse_error", errorName: "over the size limit" };
  }

  let pdfjs: typeof import("pdfjs-dist/legacy/build/pdf.mjs");
  try {
    pdfjs = await import("pdfjs-dist/legacy/build/pdf.mjs");
  } catch (err) {
    return { ok: false, reason: "parse_error", errorName: errorName(err) };
  }

  const deadline = Date.now() + OUTLINE_READ_TIMEOUT_MS;
  const timeIsUp = async () => {
    await yieldToEventLoop();
    return Date.now() > deadline;
  };
  const loadingTask = pdfjs.getDocument({ data: toPdfjsData(buffer), isEvalSupported: false });
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<null>((resolve) => {
    timer = setTimeout(() => resolve(null), OUTLINE_READ_TIMEOUT_MS);
  });

  try {
    const doc = await Promise.race([loadingTask.promise, timeout]);
    clearTimeout(timer);
    if (doc === null || (await timeIsUp())) return { ok: false, reason: "timeout" };
    const items = ((await doc.getOutline()) ?? []) as OutlineItem[];
    if (await timeIsUp()) return { ok: false, reason: "timeout" };

    /** The first one that threw: a broken entry of the file, or a fault of ours. */
    let failedLookup: string | undefined;
    let pagesRead = 0;
    /**
     * Not `getPageIndex`: it goes up the page tree without a check for a circle, and with one in the file this thread would never be free
     * again, for nobody. The way down, to each page, has that check. pdfjs then knows the page for each reference. It asks before each
     * page: entries usually go up, and pdfjs would keep the last place of a page that stands twice in the tree.
     */
    const pageOfRef = async (ref: Parameters<typeof doc.cachedPageNumber>[0]): Promise<number | null> => {
      for (;;) {
        const page = doc.cachedPageNumber(ref);
        if (page !== null) return page - 1;
        // The caller asks for the time as well, and then stops.
        if (pagesRead === doc.numPages || (await timeIsUp())) return null;
        // A page that is broken is not the one that an entry can point to.
        await doc.getPage(++pagesRead).catch(() => {});
      }
    };
    // `dest` is a name, or an explicit destination whose first element is the page: a reference or a page number.
    const pageOf = async (dest: unknown): Promise<number | null> => {
      try {
        const explicit = typeof dest === "string" ? await doc.getDestination(dest) : dest;
        const target: unknown = Array.isArray(explicit) ? explicit[0] : null;
        if (target === null || target === undefined) return null;
        const page: unknown = typeof target === "number" ? target : await pageOfRef(target as Parameters<typeof pageOfRef>[0]);
        return typeof page === "number" && Number.isInteger(page) && page >= 0 && page < doc.numPages ? page : null;
      } catch (err) {
        failedLookup ??= errorName(err);
        return null;
      }
    };
    const outline = await buildOutline(items, { numPages: doc.numPages, pageOf, timeIsUp });
    return !outline.ok && failedLookup !== undefined ? { ...outline, errorName: failedLookup } : outline;
  } catch (err) {
    return { ok: false, reason: "parse_error", errorName: errorName(err) };
  } finally {
    clearTimeout(timer);
    await closeDocument(loadingTask, PDF_FEATURE_TAGS.CONCIERGE, { ...reportExtra, read: "outline" });
  }
}
