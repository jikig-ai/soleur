import { MessageChannel, Worker } from "node:worker_threads";

import { reportSilentFallback } from "./observability";
import { toPdfjsData } from "./pdfjs-input";

// Opens a PDF in a thread of its own (#14980).
//
// In Node pdfjs-dist runs its parser on the thread that calls it. A file can keep the parser busy for seconds or without an end, and
// in that time neither a timer nor another founder's message runs. Here the parser has its own thread. It can be ended from outside at
// any moment, and its memory comes back with it. pdfjs supports this itself: a `PDFWorker` that is given a port.

type Pdfjs = typeof import("pdfjs-dist/legacy/build/pdf.mjs");
type PdfDocument = Awaited<ReturnType<Pdfjs["getDocument"]>["promise"]>;

/**
 * Text and not a file, so that no build step has to know it. The bare name is looked up from the working directory: the app's folder in
 * production, in development and in the tests. A browser goes on after a rejection that nobody handles; Node would end the thread.
 */
const START_PARSER = `
  process.on("unhandledRejection", () => {});
  const { port } = require("node:worker_threads").workerData;
  import("pdfjs-dist/legacy/build/pdf.worker.mjs").then(
    ({ WorkerMessageHandler }) => WorkerMessageHandler.initializeFromPort(port),
    (err) => setImmediate(() => { throw err; }),
  );
`;

/** Eleven real books, up to 2,026 pages and 32 MB, needed at most 90 MB. It does not count the file and what is unpacked from it. */
const MAX_HEAP_MB = 256;
/** For short-lived objects. Node's own choice needed 20 to 70 MB more at the peak, and was not faster (2026-12-31). */
const MAX_YOUNG_HEAP_MB = 4;
/**
 * A coarse limit on all that the thread holds: the heap, the file and what is unpacked from it. The server looks every now and then, so
 * the thread can go past it between two looks. The eleven books needed at most 66 MB.
 */
const MAX_THREAD_MB = 512;
const LOOK_EVERY_MS = 100;
/** A thread ends within milliseconds. The caller holds up messages, so it does not wait for one that does not. */
const CLOSE_TIMEOUT_MS = 2_000;

/** The parser's thread ended before we were done: it took too much memory, failed or did not start. pdfjs did not refuse the file. */
export class PdfThreadError extends Error {
  override name = "PdfThreadError";
  readonly code: string;
  constructor(cause: unknown) {
    super("the thread that reads the PDF ended", { cause });
    const err = cause as NodeJS.ErrnoException | null;
    this.code = err?.code ?? err?.name ?? "exit";
  }
}

export interface OpenedPdf {
  document: Promise<PdfDocument>;
  /** The result of one step, or null when the time is up. Each step goes through this: one that never ends has no other way out. */
  inTime<T>(step: Promise<T>): Promise<T | null>;
  /** Asks the clock too: a busy server can be late with its timers. */
  isLate(): boolean;
  /** Always call it. Ends the thread, whatever it is doing. */
  close(): Promise<void>;
}

/** Never throws: what goes wrong comes out of a step. The time starts here. `report` is for our reports about the thread. */
export function openPdf(
  pdfjs: Pdfjs,
  bytes: Uint8Array,
  timeoutMs: number,
  report: { feature: string; extra?: Record<string, unknown> },
  maxThreadMb = MAX_THREAD_MB,
): OpenedPdf {
  const { port1, port2 } = new MessageChannel();
  let thread: Worker | undefined;
  let closing = false;
  let nextLook: ReturnType<typeof setTimeout> | undefined;
  const died = new Promise<never>((_, reject) => {
    const onDeath = (cause: unknown) => {
      if (closing) return;
      closing = true;
      const err = new PdfThreadError(cause);
      reject(err);
      // Without the error itself: our logger would send it to Sentry first, without the op, the code and the ids.
      reportSilentFallback(null, {
        feature: report.feature,
        op: "pdfjs.thread",
        message: "a PDF was not read to the end: its thread ended",
        tags: { code: err.code },
        extra: { ...report.extra, code: err.code },
      });
    };
    const look = async () => {
      // It is refused while the thread starts.
      const memory = await thread?.getHeapStatistics().catch(() => undefined);
      if (closing) return;
      if (memory && memory.external_memory + memory.used_heap_size > maxThreadMb * 2 ** 20) {
        onDeath({ code: "PDF_THREAD_OVER_LIMIT" });
        thread?.terminate().catch(() => {});
        return;
      }
      nextLook = setTimeout(look, LOOK_EVERY_MS);
    };
    try {
      thread = new Worker(START_PARSER, {
        eval: true,
        // Nothing of the server's: the file comes from outside.
        env: {},
        execArgv: [],
        workerData: { port: port2 },
        transferList: [port2],
        resourceLimits: { maxOldGenerationSizeMb: MAX_HEAP_MB, maxYoungGenerationSizeMb: MAX_YOUNG_HEAP_MB },
      });
      // Without this listener a thread that dies takes the server with it.
      thread.on("error", onDeath);
      thread.once("exit", () => onDeath(null));
      nextLook = setTimeout(look, LOOK_EVERY_MS);
    } catch (cause) {
      onDeath(cause);
    }
  });
  died.catch(() => {});

  const deadline = Date.now() + timeoutMs;
  let late = false;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeIsUp = new Promise<null>((resolve) => {
    timer = setTimeout(() => {
      late = true;
      resolve(null);
    }, timeoutMs);
  });

  const open = async () =>
    pdfjs.getDocument({
      data: toPdfjsData(bytes),
      // pdfjs needs the methods of a browser's `MessagePort`, and Node's has them. The type knows only `null`.
      worker: new pdfjs.PDFWorker({ port: port1 as unknown as null }),
      isEvalSupported: false,
      // Errors only: its warnings quote names from the file, and go past our logger.
      verbosity: 0,
    }).promise;

  return {
    document: open(),
    inTime(step) {
      // A step that loses the race can still fail.
      step.catch(() => {});
      return Promise.race([step, died, timeIsUp]);
    },
    isLate: () => late || Date.now() > deadline,
    async close() {
      closing = true;
      clearTimeout(timer);
      clearTimeout(nextLook);
      let limit: ReturnType<typeof setTimeout> | undefined;
      const stuck = new Promise<"stuck">((resolve) => {
        limit = setTimeout(() => resolve("stuck"), CLOSE_TIMEOUT_MS);
      });
      const outcome = await Promise.race([thread?.terminate(), stuck]);
      clearTimeout(limit);
      port1.close();
      if (outcome === "stuck") {
        reportSilentFallback(null, {
          feature: report.feature,
          op: "pdfjs.close",
          message: "the thread that read a PDF did not end in time: its memory may still be held",
          extra: report.extra,
        });
      }
    },
  };
}
