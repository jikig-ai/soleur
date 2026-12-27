import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";

import { countMdFiles } from "../server/session-sync";

describe("countMdFiles", () => {
  let root: string;
  beforeEach(() => {
    root = mkdtempSync(join(tmpdir(), "count-md-"));
  });
  afterEach(() => rmSync(root, { recursive: true, force: true }));

  it("counts .md files in all directories, and 0 for a missing one", () => {
    mkdirSync(join(root, "a", "b"), { recursive: true });
    for (const f of ["x.md", "a/y.md", "a/b/z.md", "a/b/other.txt"]) writeFileSync(join(root, f), "");
    expect(countMdFiles(root)).toBe(3);
    expect(countMdFiles(join(root, "missing"))).toBe(0);
  });

  it("covers 64 levels", () => {
    for (const depth of [64, 65]) {
      const dir = join(root, ...Array<string>(depth).fill("d"));
      mkdirSync(dir, { recursive: true });
      writeFileSync(join(dir, `at-${depth}.md`), "");
    }
    expect(countMdFiles(root)).toBe(1);
  });

  it("has a limit without being given one", () => {
    const dir = join(root, ...Array<string>(64).fill("d"));
    mkdirSync(dir, { recursive: true });
    for (let i = 0; i < 6_200; i++) writeFileSync(join(dir, `${i}.md`), "");
    const count = countMdFiles(root);
    expect(count).toBeGreaterThan(5_000);
    expect(count).toBeLessThan(6_200);
  });

  it("stops when the work is used up, over all directories together", () => {
    for (const d of ["a", "b"]) {
      mkdirSync(join(root, d));
      for (let i = 0; i < 5; i++) writeFileSync(join(root, d, `${i}.md`), "");
    }
    // Two directories and ten files, 5 each.
    expect(countMdFiles(root, 64, { left: 60 })).toBe(10);
    expect(countMdFiles(root, 64, { left: 40 })).toBe(6);
  });
});
