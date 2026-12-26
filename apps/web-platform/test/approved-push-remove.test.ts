/**
 * #14597: the one way a directory of an approved push is removed. A store can hold a quarter of a million files; removed inside the
 * server process they stall every chat for seconds, so an `rm` child does it.
 */
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, test } from "vitest";
import { stripComments } from "./approval/source-scan";
import { removeTree } from "../server/approved-push-remove";

const isRoot = process.getuid?.() === 0;

describe("removeTree", () => {
  let base: string;
  beforeEach(() => {
    base = mkdtempSync(join(tmpdir(), "approved-push-remove-"));
  });
  afterEach(() => rmSync(base, { recursive: true, force: true }));

  const seed = (name: string): string => {
    const dir = join(base, name);
    mkdirSync(join(dir, "objects", "aa"), { recursive: true });
    writeFileSync(join(dir, "objects", "aa", "x"), "x");
    return dir;
  };

  test("a tree, a name that starts with a dash, and a path that is not there", async () => {
    await removeTree(seed("one"));
    await removeTree(seed("-rf"));
    await removeTree(join(base, "never"));
    expect(readdirSync(base)).toEqual([]);
  });

  test("a link is removed as a link", async () => {
    const target = seed("target");
    symlinkSync(target, join(base, "link"));
    await removeTree(join(base, "link"));
    expect(readdirSync(base)).toEqual(["target"]);
    expect(existsSync(join(target, "objects", "aa", "x"))).toBe(true);
  });

  test.skipIf(isRoot)("a tree that cannot be removed rejects with an errno and keeps nothing else back", async () => {
    const dir = seed("stuck");
    chmodSync(join(dir, "objects", "aa"), 0o500);
    try {
      const err = await removeTree(dir).then(
        () => undefined,
        (e: unknown) => e as NodeJS.ErrnoException,
      );
      expect(err?.code).toMatch(/^E[A-Z]+$/);
    } finally {
      chmodSync(join(dir, "objects", "aa"), 0o700);
    }
  });

  test("a signal that is aborted stops it with its own reason", async () => {
    const why = new Error("ended");
    const ac = new AbortController();
    const p = removeTree(seed("one"), ac.signal);
    ac.abort(why);
    await expect(p).rejects.toBe(why);
    await expect(removeTree(join(base, "one"), ac.signal)).rejects.toBe(why);
  });

  test("no module of the approved push removes a tree in the server process", () => {
    const server = join(__dirname, "../server");
    const modules = readdirSync(server).filter((f) => f.startsWith("approved-push-"));
    expect(modules).toContain("approved-push-reaper.ts");
    for (const f of modules) expect(stripComments(readFileSync(join(server, f), "utf8")), f).not.toMatch(/recursive: true/);
  });
});
