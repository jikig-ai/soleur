// Bundled-server entry for `pdfjs-thread.bundled-server.test.ts`. See sibling extract-entry.ts for protocol details.
//
// Arguments: the reads to do, one after the other; "a,b" are done at the same time. It does not call `process.exit`: a thread that is left keeps the process alive.

import { Readable } from "node:stream";
import { readPdfMetadata } from "../../server/kb-preview-metadata";
import { extractPdfMetadata, extractPdfOutline, extractPdfText } from "../../server/pdf-text-extract";
import { openPdf } from "../../server/pdfjs-thread";
import { buildOutlinePdf } from "./outline-pdf";

const pdf = buildOutlinePdf({ pages: 3, outline: [1, 2, 3].map((page) => ({ title: `Chapter ${page}`, page })) });
const reads: Record<string, () => Promise<unknown>> = {
  text: () => extractPdfText(pdf, 1_000, { timeoutMs: 5_000 }),
  outline: () => extractPdfOutline(pdf),
  pages: () => extractPdfMetadata(pdf),
  preview: () => readPdfMetadata(Readable.from([pdf])),
  // An ordinary file and a limit of 1 MB: the step would never end by itself.
  littleMemory: async () => {
    const opened = openPdf(await import("pdfjs-dist/legacy/build/pdf.mjs"), pdf, 20_000, { feature: "test" }, 1);
    const code = await opened.inTime(new Promise<string>(() => {})).catch((err) => err.code);
    await opened.close();
    return code;
  },
};

async function main(): Promise<void> {
  let longestHold = 0;
  let last = performance.now();
  const beat = setInterval(() => {
    longestHold = Math.max(longestHold, performance.now() - last);
    last = performance.now();
  }, 5);
  const results: [string, unknown][] = [];
  for (const together of process.argv.slice(2)) {
    results.push(...(await Promise.all(together.split(",").map(async (name): Promise<[string, unknown]> => [name, await reads[name]()]))));
  }
  clearInterval(beat);
  process.stdout.write(`<<<RESULT_BEGIN>>>${JSON.stringify({ longestHold, ...Object.fromEntries(results) })}<<<RESULT_END>>>`);
}

void main();
