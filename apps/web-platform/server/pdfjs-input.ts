import { createHash } from "node:crypto";

// Shared input helpers for pdfjs-dist@5+.
//
// Two things about pdfjs-dist@5.4.296:
//   - It rejects a Node Buffer ("Please provide binary data as Uint8Array, rather than Buffer."), even though Buffer extends
//     Uint8Array.
//   - It transfers the array it is given to its worker, also to the fake one in Node. After that the caller's bytes are gone:
//     a second read of the same buffer fails with "detached ArrayBuffer" (#14980). So it always gets a copy.
//
// Single source of truth for `pdf-text-extract.ts` and `kb-preview-metadata.ts`.

export function toPdfjsData(buffer: Buffer | Uint8Array): Uint8Array {
  return new Uint8Array(buffer);
}

/** The same file or another one? The resolver keeps it next to the table of contents, and the runner compares it at each read. */
export const pdfDigest = (buffer: Buffer | Uint8Array): string => createHash("sha256").update(buffer).digest("hex");
