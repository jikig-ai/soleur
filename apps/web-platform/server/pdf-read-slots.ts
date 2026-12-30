/** Each read can hold two copies of a file of 40 MiB and what pdfjs builds from it. Without memory the server stops for everybody. */
const MAX_PDF_READS = 3;

let reading = 0;
const waiting: (() => void)[] = [];

/**
 * Runs `read` when fewer than `MAX_PDF_READS` others run in this process (#14980). It must read the file itself, so that nothing is held
 * while it waits, and it must not wait for another message: that one can be waiting for a place here. `waitedMs` is for the log.
 */
export async function withPdfReadSlot<T>(read: (waitedMs: number) => Promise<T>): Promise<T> {
  const asked = Date.now();
  if (reading >= MAX_PDF_READS) await new Promise<void>((resolve) => waiting.push(resolve));
  else reading++;
  try {
    return await read(Date.now() - asked);
  } finally {
    const next = waiting.shift();
    if (next) next();
    else reading--;
  }
}
