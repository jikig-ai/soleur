// Metadata-only first-page preview helpers for kb_share_preview (#2322).
//
// pdfjs and sharp are lazy-imported so the cost is paid only on the preview
// branch — not on every KB request. pdfjs uses the legacy entry
// (pdfjs-dist/legacy/build/pdf.mjs), in a thread of its own (`openPdf`);
// all operations here are parser-only (numPages + page 1 viewport), so no
// `canvas` / `node-canvas` dependency is required. sharp(buffer).metadata()
// is synchronously-by-promise; no worker needed.
//
// Errors are silent-fallbacks: a corrupted PDF or unknown image format
// returns null, logged + mirrored to Sentry, while the outer tool call
// still returns the core metadata ({ contentType, size, filename }).

import type { Readable } from "node:stream";
import { warnSilentFallback } from "@/server/observability";
import { METADATA_READ_TIMEOUT_MS } from "./pdf-text-extract";
import { openPdf } from "./pdfjs-thread";

/**
 * Preview input cap. Smaller than MAX_BINARY_SIZE (50 MB) because pdfjs and
 * sharp parse the full buffer into an object graph before surfacing
 * metadata — a 50 MB PDF can peak at 200-300 MB RSS. For metadata-only
 * reads (numPages, dimensions), 15 MB is ample for any PDF a user actually
 * shares. Files above the cap return firstPagePreview: undefined so the
 * outer tool call still ships { contentType, size, filename }.
 */
export const PREVIEW_MAX_BYTES = 15 * 1024 * 1024;

export interface PdfPreview {
  kind: "pdf";
  width: number;
  height: number;
  numPages: number;
}

export interface ImagePreview {
  kind: "image";
  width: number;
  height: number;
  format: string;
}

/**
 * Drain up to PREVIEW_MAX_BYTES from the stream into a single Buffer.
 * Returns null if the stream exceeds the cap (DoS guard). Destroys the
 * stream on overflow so the underlying fd closes promptly.
 */
async function streamToBoundedBuffer(stream: Readable): Promise<Buffer | null> {
  const chunks: Buffer[] = [];
  let total = 0;
  for await (const chunk of stream) {
    const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    total += buf.length;
    if (total > PREVIEW_MAX_BYTES) {
      stream.destroy();
      return null;
    }
    chunks.push(buf);
  }
  return Buffer.concat(chunks, total);
}

export async function readPdfMetadata(
  stream: Readable,
): Promise<PdfPreview | null> {
  let buffer: Buffer | null;
  try {
    buffer = await streamToBoundedBuffer(stream);
  } catch (err) {
    warnSilentFallback(err, {
      feature: "kb-share",
      op: "preview-pdf-drain",
    });
    return null;
  }
  if (buffer === null) {
    // Over cap — skip preview rather than risk 200-300 MB RSS on a single
    // agent call. Outer tool still returns core metadata; agent sees a
    // missing firstPagePreview field and can ask the user for page count
    // if needed.
    return null;
  }

  try {
    // If you add or rename a bare-specifier `await import()` here, mirror it
    // in the build-time `require.resolve` assertion in apps/web-platform/Dockerfile
    // (see #3422) — otherwise a missing dep silently routes through the catch
    // below and surfaces only as a WARN Sentry breadcrumb.
    const pdfjs = await import("pdfjs-dist/legacy/build/pdf.mjs");
    const pdf = openPdf(pdfjs, buffer, METADATA_READ_TIMEOUT_MS, { feature: "kb-share", extra: { read: "preview" } });
    try {
      const doc = await pdf.inTime(pdf.document);
      const page = doc && (await pdf.inTime(doc.getPage(1)));
      if (!page) throw new Error("the PDF took too long to read");
      const viewport = page.getViewport({ scale: 1 });
      return {
        kind: "pdf",
        width: viewport.width,
        height: viewport.height,
        numPages: doc.numPages,
      };
    } finally {
      await pdf.close();
    }
  } catch (err) {
    warnSilentFallback(err, {
      feature: "kb-share",
      op: "preview-pdf-parse",
    });
    return null;
  }
}

export async function readImageMetadata(
  stream: Readable,
): Promise<ImagePreview | null> {
  let buffer: Buffer | null;
  try {
    buffer = await streamToBoundedBuffer(stream);
  } catch (err) {
    warnSilentFallback(err, {
      feature: "kb-share",
      op: "preview-image-drain",
    });
    return null;
  }
  if (buffer === null) {
    return null;
  }

  try {
    // Mirrored in apps/web-platform/Dockerfile build-time `require.resolve`
    // assertion (see #3422). `sharp` resolves transitively via Next.js today
    // — if Next.js ever drops it, the Dockerfile assertion fires loudly
    // instead of letting this catch silently null out kb-share previews.
    const sharp = (await import("sharp")).default;
    const meta = await sharp(buffer).metadata();
    if (!meta.width || !meta.height || !meta.format) return null;
    return {
      kind: "image",
      width: meta.width,
      height: meta.height,
      format: meta.format,
    };
  } catch (err) {
    warnSilentFallback(err, {
      feature: "kb-share",
      op: "preview-image-parse",
    });
    return null;
  }
}
