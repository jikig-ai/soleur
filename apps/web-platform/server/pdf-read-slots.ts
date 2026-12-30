/** Each read can hold two copies of a file of 40 MiB and what pdfjs builds from it. Without memory the server stops for everybody. */
const MAX_PDF_READS = 3;
/** First come, first served. A place is held for up to about 19 s, so a longer wait means a crowd, or a place that was not given back. */
const MAX_WAIT_MS = 60_000;

let reading = 0;
const waiting: (() => void)[] = [];

class PdfReadWaitError extends Error {
  override name = "PdfReadWaitError";
}

function turn(): Promise<void> {
  return new Promise((resolve, reject) => {
    const next = () => {
      clearTimeout(timer);
      resolve();
    };
    const timer = setTimeout(() => {
      waiting.splice(waiting.indexOf(next), 1);
      reject(new PdfReadWaitError("no place to read a PDF became free in time"));
    }, MAX_WAIT_MS);
    waiting.push(next);
  });
}

/**
 * Runs `read` when fewer than `MAX_PDF_READS` others run in this process (#14980). It must read the file itself, so that nothing is held
 * while it waits, and it must not wait for another message: that one can be waiting for a place here. Throws when no place becomes free
 * in time: the callers handle that like a file that cannot be read. `waitedMs` is for the log.
 */
export async function withPdfReadSlot<T>(read: (waitedMs: number) => Promise<T>): Promise<T> {
  const asked = Date.now();
  if (reading >= MAX_PDF_READS) await turn();
  else reading++;
  try {
    return await read(Date.now() - asked);
  } finally {
    const next = waiting.shift();
    if (next) next();
    else reading--;
  }
}
