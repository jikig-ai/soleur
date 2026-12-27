import { execFileSync } from "node:child_process";
import fs, { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, renameSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { readdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { validateBinaryFile } from "@/server/kb-binary-response";
import { openInKb, readKbDir, readKbFile } from "@/server/kb-open";
import { buildTree, KbAccessDeniedError, readContentRaw, searchKb, statKnownPaths } from "@/server/kb-reader";
import { hashUserId } from "@/server/observability";
import { tryCreateVision } from "@/server/vision-helpers";

const { report } = vi.hoisted(() => ({ report: vi.fn() }));
vi.mock("@/server/observability", async () => ({
  ...(await vi.importActual<typeof import("@/server/observability")>("@/server/observability")),
  reportSilentFallback: report,
}));

let base: string;
let kb: string;
let elsewhere: string;

beforeEach(() => {
  base = realpathSync(mkdtempSync(join(tmpdir(), "kb-open-")));
  kb = join(base, "ws/knowledge-base");
  elsewhere = join(base, "elsewhere");
  for (const dir of [kb, elsewhere]) {
    mkdirSync(join(dir, "sub"), { recursive: true });
    writeFileSync(join(dir, "a.md"), "marker");
    writeFileSync(join(dir, "sub/b.pdf"), "marker");
  }
});
afterEach(() => {
  vi.restoreAllMocks();
  report.mockClear();
  rmSync(base, { recursive: true, force: true });
});

/** Puts a link to another directory where the knowledge base was. */
const replaceRoot = () => {
  renameSync(kb, join(base, "old"));
  symlinkSync(elsewhere, kb);
};
const openFiles = async () => (await readdir("/proc/self/fd")).length;
const VISION = "a vision that is long enough";
const codeOf = (p: Promise<unknown>) => p.then(() => "opened", (e: NodeJS.ErrnoException) => e.code);

describe("a knowledge base that is a directory of its workspace", () => {
  it("is read, listed and searched", async () => {
    expect((await readContentRaw(kb, "a.md")).raw).toBe("marker");
    expect((await validateBinaryFile(kb, "sub/b.pdf")).size).toBe(6);
    expect((await buildTree(kb)).children?.map((c) => c.name)).toEqual(["sub", "a.md"]);
    expect((await searchKb(kb, "marker")).results.map((r) => r.path)).toEqual(["a.md"]);
    expect(await statKnownPaths(kb, ["a.md"])).toEqual({ "a.md": { exists: true, size: 6 } });
  });

  it("may be reached through a link above the workspace", async () => {
    symlinkSync(base, join(base, "alias"));
    expect((await readContentRaw(join(base, "alias/ws/knowledge-base"), "a.md")).raw).toBe("marker");
  });

  it("closes what it opens", async () => {
    symlinkSync(join(elsewhere, "sub"), join(kb, "out"));
    const before = await openFiles();
    for (let i = 0; i < 40; i++) {
      await buildTree(kb);
      expect(await codeOf(openInKb(kb, "out/b.pdf"))).toBe("ELOOP");
    }
    expect((await openFiles()) - before).toBeLessThan(10);
  });

  it("gets its first vision note, once", async () => {
    await tryCreateVision(join(base, "ws"), VISION);
    await tryCreateVision(join(base, "ws"), "another vision, also long enough");
    expect(readFileSync(join(kb, "overview/vision.md"), "utf8")).toContain(VISION);
  });

  it("may hold links to its own directories and files", async () => {
    symlinkSync("sub", join(kb, "alias"));
    expect((await validateBinaryFile(kb, "alias/b.pdf")).size).toBe(6);
    symlinkSync("sub", join(kb, "overview"));
    await tryCreateVision(join(base, "ws"), VISION);
    expect(existsSync(join(kb, "sub/vision.md"))).toBe(true);
    rmSync(join(kb, "sub/vision.md"));
    symlinkSync("../a.md", join(kb, "sub/vision.md"));
    await tryCreateVision(join(base, "ws"), VISION);
    expect(readFileSync(join(kb, "a.md"), "utf8")).toBe("marker");
  });

  it("does not wait for a pipe", async () => {
    execFileSync("mkfifo", [join(kb, "pipe")]);
    const handle = await openInKb(kb, "pipe");
    expect((await handle.stat()).isFile()).toBe(false);
    await handle.close();
  }, 5_000);

  it("lists more directories than are open at one time", async () => {
    for (let i = 0; i < 300; i++) {
      mkdirSync(join(kb, `d${i}`));
      writeFileSync(join(kb, `d${i}/n.md`), "x");
    }
    let open = 0;
    let most = 0;
    const realOpen = fs.promises.open;
    vi.spyOn(fs.promises, "open").mockImplementation(async (...args) => {
      const handle = await realOpen(...args);
      most = Math.max(most, ++open);
      const close = handle.close.bind(handle);
      handle.close = () => (open--, close());
      return handle;
    });
    expect((await buildTree(kb)).children).toHaveLength(302);
    expect(most).toBeGreaterThan(5);
    expect(most).toBeLessThanOrEqual(50);
  });

  it("still lists after many listings that failed", async () => {
    await Promise.all(Array.from({ length: 120 }, (_, i) => codeOf(readKbDir(kb, `gone${i}`))));
    expect(await readKbDir(kb, "sub")).toHaveLength(1);
  }, 5_000);
});

describe("a knowledge base that is a link", () => {
  beforeEach(replaceRoot);

  it("is not read", async () => {
    await expect(readContentRaw(kb, "a.md")).rejects.toBeInstanceOf(KbAccessDeniedError);
    await expect(validateBinaryFile(kb, "sub/b.pdf")).rejects.toBeInstanceOf(KbAccessDeniedError);
    expect(await codeOf(readKbFile(kb, "a.md"))).toBe("ELOOP");
    expect(await statKnownPaths(kb, ["a.md"])).toEqual({ "a.md": { exists: false, size: 0 } });
  });

  it("is reported once, because its founder sees an empty knowledge base", async () => {
    await buildTree(kb);
    await buildTree(kb);
    await searchKb(kb, "marker");
    expect(report).toHaveBeenCalledTimes(1);
    const [err, options] = report.mock.calls[0]!;
    expect(options).toMatchObject({ feature: "kb-open", op: "root-refused", extra: { workspaceIdHash: hashUserId("ws") } });
    expect(String(err)).not.toContain(base);
  });

  it("is reported by a search too", async () => {
    await searchKb(kb, "marker");
    expect(report).toHaveBeenCalledTimes(1);
  });

  it("is not reported when it is only missing", async () => {
    rmSync(kb);
    expect((await buildTree(kb)).children).toEqual([]);
    expect(report).not.toHaveBeenCalled();
  });

  it("is not listed or searched", async () => {
    expect((await buildTree(kb)).children).toEqual([]);
    expect((await searchKb(kb, "marker")).total).toBe(0);
    expect((await searchKb(kb, "b.pdf")).total).toBe(0);
  });

  it("is not written to", async () => {
    await expect(tryCreateVision(join(base, "ws"), VISION)).rejects.toThrow();
    expect((await readdir(elsewhere)).sort()).toEqual(["a.md", "sub"]);
  });
});

describe("a directory below the knowledge base that is a link", () => {
  it("is refused for files and for listings", async () => {
    renameSync(join(kb, "sub"), join(base, "old-sub"));
    symlinkSync(join(elsewhere, "sub"), join(kb, "sub"));
    expect(await codeOf(openInKb(kb, "sub/b.pdf"))).toBe("ELOOP");
    expect(await codeOf(readKbDir(kb, "sub"))).not.toBe("opened");
  });

  it("is refused when it leads to a neighbour whose name starts the same", async () => {
    mkdirSync(`${kb}-old`);
    writeFileSync(`${kb}-old/a.md`, "marker");
    symlinkSync(`${kb}-old`, join(kb, "old"));
    expect(await codeOf(openInKb(kb, "old/a.md"))).toBe("ELOOP");
    symlinkSync(`${kb}-old`, join(kb, "overview"));
    await expect(tryCreateVision(join(base, "ws"), VISION)).rejects.toThrow();
    expect(await readdir(`${kb}-old`)).toEqual(["a.md"]);
  });
});
