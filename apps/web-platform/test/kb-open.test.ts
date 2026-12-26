import { mkdirSync, mkdtempSync, realpathSync, renameSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { readdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { validateBinaryFile } from "@/server/kb-binary-response";
import { openInKb, readKbDir } from "@/server/kb-open";
import { buildTree, KbAccessDeniedError, readContentRaw, searchKb, statKnownPaths } from "@/server/kb-reader";
import { tryCreateVision } from "@/server/vision-helpers";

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
afterEach(() => rmSync(base, { recursive: true, force: true }));

/** Puts a link to another directory where the knowledge base was. */
const replaceRoot = () => {
  renameSync(kb, join(base, "old"));
  symlinkSync(elsewhere, kb);
};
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
    const before = (await readdir("/proc/self/fd")).length;
    for (let i = 0; i < 40; i++) await buildTree(kb);
    expect((await readdir("/proc/self/fd")).length - before).toBeLessThan(10);
  });

  it("lists more directories than are open at one time", async () => {
    for (let i = 0; i < 300; i++) {
      mkdirSync(join(kb, `d${i}`));
      writeFileSync(join(kb, `d${i}/n.md`), "x");
    }
    expect((await buildTree(kb)).children).toHaveLength(302);
  });
});

describe("a knowledge base that is a link", () => {
  beforeEach(replaceRoot);

  it("is not read", async () => {
    await expect(readContentRaw(kb, "a.md")).rejects.toBeInstanceOf(KbAccessDeniedError);
    await expect(validateBinaryFile(kb, "sub/b.pdf")).rejects.toBeInstanceOf(KbAccessDeniedError);
    expect(await statKnownPaths(kb, ["a.md"])).toEqual({ "a.md": { exists: false, size: 0 } });
  });

  it("is not listed or searched", async () => {
    expect((await buildTree(kb)).children).toEqual([]);
    expect((await searchKb(kb, "marker")).total).toBe(0);
    expect((await searchKb(kb, "b.pdf")).total).toBe(0);
  });

  it("is not written to", async () => {
    await expect(tryCreateVision(join(base, "ws"), "a vision that is long enough")).rejects.toThrow();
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
});
