// Bundled-server entry for `pdfjs-thread.bundled-server.test.ts`. See sibling extract-entry.ts for protocol details.
//
// Arguments: the reads to do, all at the same time. It does not call `process.exit`: a thread that is left keeps the process alive.

import { Readable } from "node:stream";
import { readPdfMetadata } from "../../server/kb-preview-metadata";
import { extractPdfMetadata, extractPdfOutline, extractPdfText } from "../../server/pdf-text-extract";
import { buildOutlinePdf } from "./outline-pdf";

const pdf = buildOutlinePdf({ pages: 3, outline: [1, 2, 3].map((page) => ({ title: `Chapter ${page}`, page })) });
const reads: Record<string, () => Promise<unknown>> = {
  text: () => extractPdfText(pdf, 1_000, { timeoutMs: 5_000 }),
  outline: () => extractPdfOutline(pdf),
  pages: () => extractPdfMetadata(pdf),
  preview: () => readPdfMetadata(Readable.from([pdf])),
};

async function main(): Promise<void> {
  let longestHold = 0;
  let last = performance.now();
  const beat = setInterval(() => {
    longestHold = Math.max(longestHold, performance.now() - last);
    last = performance.now();
  }, 5);
  const results = await Promise.all(process.argv.slice(2).map(async (name) => [name, await reads[name]()]));
  clearInterval(beat);
  process.stdout.write(`<<<RESULT_BEGIN>>>${JSON.stringify({ longestHold, ...Object.fromEntries(results) })}<<<RESULT_END>>>`);
}

void main();
