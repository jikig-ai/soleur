/** Each read can hold two copies of a file of 40 MiB and what pdfjs builds from it in a thread of its own. Without memory the server stops for everybody. */
const MAX_PDF_READS = 3;
/** First come, first served. A place is held for up to about 19 s and the time to read the file from the disk. So a longer wait means a crowd, or a place that was not given back. */
const MAX_WAIT_MS = 60_000;

let reading = 0;
const waiting: (() => void)[] = [];

export class PdfReadWaitError extends Error {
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
 * in time: the callers handle that like a file that cannot be read. `onWaited` is for the log: called once, also when the wait failed.
 */
export async function withPdfReadSlot<T>(read: () => Promise<T>, onWaited?: (waitedMs: number) => void): Promise<T> {
  const asked = Date.now();
  try {
    if (reading >= MAX_PDF_READS) await turn();
    else reading++;
  } finally {
    onWaited?.(Date.now() - asked);
  }
  try {
    return await read();
  } finally {
    const next = waiting.shift();
    if (next) next();
    else reading--;
  }
}
