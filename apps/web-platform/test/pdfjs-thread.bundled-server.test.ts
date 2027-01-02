// The parser of pdfjs runs in a thread of its own (#14980): whatever a file does to it, the server goes on and the read ends.
//
// A child process runs the production bundle, because a fault here can hold the process for ever. The parser is a stand-in that misbehaves:
// the thread loads it from the folder that the process runs in.

import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

import { afterEach, describe, expect, it } from "vitest";

import { bundleAndExec, VITEST_TIMEOUT_MS } from "./helpers/bundled-server";
import { BELOW_PDFJS_ENGINES_FLOOR, emitPdfjsEngineFloorDiagnostic } from "./helpers/engines-floor";

emitPdfjsEngineFloorDiagnostic("pdfjs-thread.bundled-server.test");

const ENTRY = join(__dirname, "fixtures", "pdf-thread-entry.ts");
const ALL = ["text", "outline", "pages", "preview"];
const REAL_PARSER = pathToFileURL(join(__dirname, "..", "node_modules", "pdfjs-dist", "legacy", "build", "pdf.worker.mjs"));
let folder: string | undefined;
afterEach(() => folder && rmSync(folder, { recursive: true, force: true }));

/** `starts` is what the parser does when it gets its port. */
async function readWith(starts: string, args: string[]) {
  folder = mkdtempSync(join(tmpdir(), "pdfjs-thread-"));
  const build = join(folder, "node_modules", "pdfjs-dist", "legacy", "build");
  mkdirSync(build, { recursive: true });
  writeFileSync(join(build, "pdf.worker.mjs"), `export const WorkerMessageHandler = { initializeFromPort(port) { ${starts} } };`);
  return run({ cwd: folder, args });
}
async function run(options: { cwd?: string; args: string[] }) {
  const { status, parsed, stderr, stdout } = await bundleAndExec(ENTRY, "pdf-thread", options);
  // Null when it was killed: a thread was left, or the server was held.
  expect(status, stderr + stdout).toBe(0);
  return { ...(parsed as { longestHold: number } & Record<string, unknown>), stdout };
}

describe.skipIf(BELOW_PDFJS_ENGINES_FLOOR)("the thread that reads a PDF (production CJS path)", () => {
  it("reads with the real parser, and no thread is left", async () => {
    expect(await run({ args: ALL })).toMatchObject({
      text: { pageCount: 3, timedOut: false },
      outline: { ok: true, outline: [{ startPage: 1 }, { startPage: 2 }, { startPage: 3 }] },
      pages: { ok: true, numPages: 3 },
      preview: { kind: "pdf", numPages: 3 },
    });
  }, VITEST_TIMEOUT_MS);

  it("a parser that never comes back is ended at each limit, and the server goes on meanwhile", async () => {
    const result = await readWith("for (;;);", [ALL.join()]);
    expect(result).toMatchObject({
      text: { error: "read_failed", timedOut: true },
      outline: { ok: false, reason: "timeout" },
      pages: { ok: false, reason: "timeout" },
      preview: null,
    });
    expect(result.longestHold).toBeLessThan(5_000);
  }, VITEST_TIMEOUT_MS);

  it.each([
    ["needs too much memory", "const all = []; for (;;) all.push(new Array(1e5).fill(0.5));", "ERR_WORKER_OUT_OF_MEMORY"],
    ["throws", "setImmediate(() => { throw new RangeError('boom'); });", "RangeError"],
    ["ends early", "process.exit(0);", "exit"],
  ])("a parser that %s is an error of that read only, and is reported", async (_name, starts, code) => {
    const result = await readWith(starts, ["text"]);
    expect(result).toMatchObject({ text: { error: "parse_error" } });
    expect(result.stdout).toContain('"pdfjs.thread"');
    expect(result.stdout).toContain(`"${code}"`);
  }, VITEST_TIMEOUT_MS);

  // As in a browser, for which pdfjs is written. Node would end the thread.
  it("a rejection in the parser that nobody handles does not end the read", async () => {
    const starts = `Promise.reject(new Error("nobody")); setTimeout(async () => (await import("${REAL_PARSER}")).WorkerMessageHandler.initializeFromPort(port), 20);`;
    expect(await readWith(starts, ["text"])).toMatchObject({ text: { pageCount: 3 } });
  }, VITEST_TIMEOUT_MS);

  it("a read that takes more memory than the limit is ended, and is reported", async () => {
    const result = await run({ args: ["littleMemory", "text"] });
    expect(result).toMatchObject({ littleMemory: "PDF_THREAD_OVER_LIMIT", text: { pageCount: 3 } });
    expect(result.stdout).toContain('"PDF_THREAD_OVER_LIMIT"');
  }, VITEST_TIMEOUT_MS);

  it("the parser gets nothing from the server's environment, and has a limit on its heap", async () => {
    const starts = `
      const { resourceLimits } = process.getBuiltinModule("node:worker_threads");
      if (Object.keys(process.env).length > 0 || resourceLimits.maxOldGenerationSizeMb !== 256) process.exit(0);
      import("${REAL_PARSER}").then(({ WorkerMessageHandler }) => WorkerMessageHandler.initializeFromPort(port));`;
    expect(await readWith(starts, ["text"])).toMatchObject({ text: { pageCount: 3 } });
  }, VITEST_TIMEOUT_MS);

  it("a parser that cannot be loaded is an error of that read only, and is reported", async () => {
    folder = mkdtempSync(join(tmpdir(), "pdfjs-thread-"));
    const result = await run({ cwd: folder, args: ["text"] });
    expect(result).toMatchObject({ text: { error: "parse_error" } });
    expect(result.stdout).toContain('"ERR_MODULE_NOT_FOUND"');
  }, VITEST_TIMEOUT_MS);
});
