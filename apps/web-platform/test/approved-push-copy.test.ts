/**
 * #14597: the copy of a workspace's object store through held descriptors. Real files, no git (the bytes are opaque here).
 * Every refusal case plants a target that an earlier check would accept, so the flag under test is what refuses.
 */
import { execFileSync } from "node:child_process";
import {
  cpSync,
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  renameSync,
  rmSync,
  statSync,
  symlinkSync,
  truncateSync,
  writeFileSync,
} from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, test } from "vitest";
import { copyWorkspaceObjects, openWorkspaceStore, type CopyOptions, type CopyUse } from "../server/approved-push-copy";
import { HAS_PROC_FD, makeApprovedPushFixture, openDescriptorsUnder, type ApprovedPushFixture } from "./helpers/approved-push-fixture";

const H = (c: string, n: number) => c.repeat(n);
const LOOSE = H("a", 38);
const PACK = `pack-${H("b", 40)}`;
/** A pack header that announces `n` objects, plus a body. */
const packBytes = (n: number, body = "body"): Buffer => {
  const h = Buffer.alloc(12);
  h.write("PACK", 0, "latin1");
  h.writeUInt32BE(2, 4);
  h.writeUInt32BE(n, 8);
  return Buffer.concat([h, Buffer.from(body)]);
};

describe.skipIf(!HAS_PROC_FD)("copy of the workspace object store", () => {
  let fx: ApprovedPushFixture;
  let objects: string;
  let dest: string;

  beforeEach(() => {
    fx = makeApprovedPushFixture();
    objects = join(fx.ws, ".git", "objects");
    dest = join(fx.base, "dest");
    mkdirSync(join(objects, "pack"), { recursive: true });
    mkdirSync(join(objects, "aa"));
    mkdirSync(join(dest, "pack"), { recursive: true });
    writeFileSync(join(objects, "aa", LOOSE), "loose-one");
    writeFileSync(join(objects, "pack", `${PACK}.pack`), packBytes(3));
    writeFileSync(join(objects, "pack", `${PACK}.idx`), "idx");
  });
  afterEach(() => fx.cleanup());

  const run = async (over: Partial<CopyOptions> = {}) => {
    const store = openWorkspaceStore(fx.ws, over.beforeOpen);
    try {
      return {
        shallow: store.shallow,
        ...(await copyWorkspaceObjects(store, dest, {
          signal: new AbortController().signal,
          maxBytes: 1 << 30,
          maxEntries: 1000,
          ...over,
        })),
      };
    } finally {
      store.close();
    }
  };
  const refusal = async (over: Partial<CopyOptions> = {}) => {
    const err = await run(over).then(
      () => undefined,
      (e: unknown) => e as { name: string; reason: string; detail?: string },
    );
    expect(err?.name).toBe("ApprovedPushRefusal");
    return err as { reason: string; detail?: string };
  };

  test("copies packs and loose objects by name, mode 0600, and counts bytes, entries and objects", async () => {
    const r = await run();
    expect(readFileSync(join(dest, "aa", LOOSE), "utf8")).toBe("loose-one");
    expect(readFileSync(join(dest, "pack", `${PACK}.pack`))).toEqual(packBytes(3));
    expect(readFileSync(join(dest, "pack", `${PACK}.idx`), "utf8")).toBe("idx");
    expect(statSync(join(dest, "aa", LOOSE)).mode & 0o777).toBe(0o600);
    expect(r).toMatchObject({ bytes: 9 + 16 + 3, objects: 3 + 1 });
    expect(r.entries).toBeGreaterThanOrEqual(5);
  });

  test("nothing but object names is copied", async () => {
    mkdirSync(join(objects, "info"));
    writeFileSync(join(objects, "info", "alternates"), "/somewhere\n");
    writeFileSync(join(objects, "info", "commit-graph"), "x");
    writeFileSync(join(objects, "pack", `${PACK}.rev`), "x");
    writeFileSync(join(objects, "pack", "multi-pack-index"), "x");
    writeFileSync(join(objects, "pack", `${PACK}.pack.tmp`), "x");
    writeFileSync(join(objects, "aa", "tmp_obj_x"), "x");
    writeFileSync(join(objects, "stray"), "x");
    mkdirSync(join(objects, "zz"));
    writeFileSync(join(objects, "zz", LOOSE), "x");
    await run();
    expect(readdirSync(dest).sort()).toEqual(["aa", "pack"]);
    expect(readdirSync(join(dest, "aa"))).toEqual([LOOSE]);
    expect(readdirSync(join(dest, "pack")).sort()).toEqual([`${PACK}.idx`, `${PACK}.pack`]);
  });

  test("a `.git` that is a file, a link or absent is git_dir_not_plain", async () => {
    const git = join(fx.ws, ".git");
    renameSync(git, join(fx.base, "moved"));
    expect((await refusal()).reason).toBe("git_dir_not_plain");
    symlinkSync(join(fx.base, "moved"), git); // a complete repository: only the no-follow flag refuses it
    expect((await refusal()).reason).toBe("git_dir_not_plain");
    rmSync(git);
    writeFileSync(git, `gitdir: ${join(fx.base, "moved")}\n`);
    expect((await refusal()).reason).toBe("git_dir_not_plain");
  });

  test.each(["objects", "objects/aa", "objects/pack"])("a link in place of %s is object_store_redirect", async (rel) => {
    const at = join(fx.ws, ".git", rel);
    renameSync(at, join(fx.ws, "moved")); // inside the workspace, with the same content
    symlinkSync(join(fx.ws, "moved"), at);
    expect((await refusal()).reason).toBe("object_store_redirect");
  });

  test.each([
    ["loose object", (o: string) => join(o, "aa", LOOSE)],
    ["pack", (o: string) => join(o, "pack", `${PACK}.pack`)],
  ])("a link in place of a %s is object_store_redirect", async (_n, path) => {
    const at = path(objects);
    renameSync(at, join(fx.ws, "moved"));
    symlinkSync(join(fx.ws, "moved"), at);
    expect((await refusal()).reason).toBe("object_store_redirect");
  });

  test("a pipe at an object path does not block and is object_store_redirect", async () => {
    const at = join(objects, "pack", `${PACK}.pack`);
    rmSync(at);
    execFileSync("mkfifo", [at], { env: { PATH: process.env.PATH ?? "" } as unknown as NodeJS.ProcessEnv });
    expect((await refusal()).reason).toBe("object_store_redirect");
  });

  test("a directory at an object path is object_store_redirect", async () => {
    rmSync(join(objects, "aa", LOOSE));
    mkdirSync(join(objects, "aa", LOOSE));
    expect((await refusal()).reason).toBe("object_store_redirect");
  });

  test.each(["objects", "objects/aa"])("`.git` replaced just before %s is opened: the copy still comes from the original", async (point) => {
    let swapped = false;
    await run({
      beforeOpen: (what) => {
        if (what !== point || swapped) return;
        swapped = true;
        renameSync(join(fx.ws, ".git"), join(fx.ws, ".git-old"));
        cpSync(join(fx.ws, ".git-old"), join(fx.ws, ".git"), { recursive: true });
        writeFileSync(join(fx.ws, ".git", "objects", "aa", LOOSE), "replaced!");
      },
    });
    expect(swapped).toBe(true);
    expect(readFileSync(join(dest, "aa", LOOSE), "utf8")).toBe("loose-one");
  });

  test("the workspace directory replaced just before `.git` is opened: the copy still comes from the original", async () => {
    let swapped = false;
    await run({
      beforeOpen: (what) => {
        if (what !== ".git" || swapped) return;
        swapped = true;
        renameSync(fx.ws, `${fx.ws}-old`);
        cpSync(`${fx.ws}-old`, fx.ws, { recursive: true });
        writeFileSync(join(fx.ws, ".git", "objects", "aa", LOOSE), "replaced!");
      },
    });
    expect(swapped).toBe(true);
    expect(readFileSync(join(dest, "aa", LOOSE), "utf8")).toBe("loose-one");
  });

  test("a directory replaced by a link between the listing and the open is refused", async () => {
    let swapped = false;
    const r = await refusal({
      beforeOpen: (what) => {
        if (what !== "objects/aa" || swapped) return;
        swapped = true;
        renameSync(join(objects, "aa"), join(fx.ws, "moved"));
        symlinkSync(join(fx.ws, "moved"), join(objects, "aa"));
      },
    });
    expect(swapped).toBe(true);
    expect(r.reason).toBe("object_store_redirect");
  });

  test("an entry that vanished between the listing and the open is skipped", async () => {
    await run({ beforeOpen: (what) => void (what === `objects/aa/${LOOSE}` && rmSync(join(objects, "aa", LOOSE))) });
    expect(readdirSync(join(dest, "aa"))).toEqual([]);
    expect(existsSync(join(dest, "pack", `${PACK}.pack`))).toBe(true);
  });

  test("a repack between the loose pass and the end: the new pack is copied by the second listing", async () => {
    const NEW = `pack-${H("c", 40)}`;
    await run({
      beforeOpen: (what) => {
        if (what !== "objects/aa") return;
        rmSync(join(objects, "aa"), { recursive: true });
        writeFileSync(join(objects, "pack", `${NEW}.pack`), packBytes(1));
        writeFileSync(join(objects, "pack", `${NEW}.idx`), "idx2");
      },
    });
    expect(readdirSync(join(dest, "pack"))).toEqual(expect.arrayContaining([`${NEW}.pack`, `${NEW}.idx`]));
  });

  test("a store without a pack directory copies its loose objects", async () => {
    rmSync(join(objects, "pack"), { recursive: true });
    expect(await run()).toMatchObject({ bytes: 9, objects: 1 });
  });

  test("the byte limit and the entry limit are object_store_too_large", async () => {
    expect((await refusal({ maxBytes: 27 })).reason).toBe("object_store_too_large");
    rmSync(dest, { recursive: true });
    mkdirSync(join(dest, "pack"), { recursive: true });
    await run({ maxBytes: 28 });
    rmSync(dest, { recursive: true });
    mkdirSync(join(dest, "pack"), { recursive: true });
    expect((await refusal({ maxEntries: 4 })).reason).toBe("object_store_too_large");
  });

  test("the checkpoint sees the running total, before the first byte, every step and at the end", async () => {
    writeFileSync(join(objects, "aa", H("d", 38)), Buffer.alloc(3 << 20));
    const seen: CopyUse[] = [];
    let spaceChecks = 0;
    const r = await run({
      checkpointBytes: 1 << 20,
      onUse: (u) => void seen.push(u),
      checkSpace: () => void expect(seen).toHaveLength(++spaceChecks), // after the totals were noted
    });
    expect(seen[0]).toEqual({ bytes: 0, entries: 0, objects: 0 });
    expect(seen.at(-1)).toEqual({ bytes: r.bytes, entries: r.entries, objects: r.objects });
    expect(seen.length).toBeGreaterThanOrEqual(4);
    expect(spaceChecks).toBe(seen.length);
  });

  test("many tiny files reach the checkpoint too: each counts as the blocks it takes, but not towards the byte limit", async () => {
    for (let i = 0; i < 40; i++) writeFileSync(join(objects, "aa", i.toString(16).padStart(38, "0")), "x");
    let spaceChecks = 0;
    const r = await run({ checkpointBytes: 10 * 4096, checkSpace: () => void spaceChecks++ });
    expect(spaceChecks).toBeGreaterThanOrEqual(2 + 4);
    expect(r.bytes).toBe(9 + 16 + 3 + 40);
  });

  test("a store over a limit: what was found is noted, not what was copied, and the space is not asked about", async () => {
    const pack = join(objects, "pack", `${PACK}.pack`);
    truncateSync(pack, 5 * 1024 ** 3); // sparse
    const seen: CopyUse[] = [];
    let spaceChecks = 0;
    const over = { onUse: (u: CopyUse) => void seen.push(u), checkSpace: () => void spaceChecks++ };
    expect((await refusal(over)).detail).toBe("bytes");
    expect(seen.at(-1)?.bytes).toBeGreaterThanOrEqual(5 * 1024 ** 3);
    expect(spaceChecks).toBe(1);
    rmSync(dest, { recursive: true });
    mkdirSync(join(dest, "pack"), { recursive: true });
    expect((await refusal({ ...over, maxEntries: 1 })).detail).toBe("entries");
    expect(seen.at(-1)?.entries).toBe(2);
  });

  test("an aborted signal stops the copy with its own reason", async () => {
    const ac = new AbortController();
    const why = new Error("ended");
    const seen: CopyUse[] = [];
    const onUse = (u: CopyUse) => void seen.push(u);
    const p = run({ signal: ac.signal, sliceMs: 0, onUse, beforeOpen: (w) => void (w === "objects/aa" && ac.abort(why)) });
    await expect(p).rejects.toBe(why);
    expect(seen.at(-1)?.objects).toBe(3); // the pack it had copied by then
    expect(seen.at(-1)?.entries).toBeGreaterThanOrEqual(4);
    expect(await openDescriptorsUnder(fx.base)).toEqual([]);
  });

  test("it yields to the event loop between slices", async () => {
    for (let i = 0; i < 30; i++) writeFileSync(join(objects, "aa", i.toString(16).padStart(38, "0")), "x");
    let ticks = 0;
    const t = setInterval(() => ticks++, 0);
    await run({ sliceMs: 0 });
    clearInterval(t);
    expect(ticks).toBeGreaterThan(0);
  });

  test("shallow: carried over when valid, absent when missing or empty, refused otherwise", async () => {
    const at = join(fx.ws, ".git", "shallow");
    expect((await run()).shallow).toBeUndefined();
    const again = () => {
      rmSync(dest, { recursive: true });
      mkdirSync(join(dest, "pack"), { recursive: true });
    };
    for (const [body, want] of [
      [`${H("1", 40)}\n${H("2", 40)}\n`, [H("1", 40), H("2", 40)]],
      ["", undefined],
    ] as const) {
      again();
      writeFileSync(at, body);
      expect((await run()).shallow).toEqual(want);
    }
    for (const bad of ["nope\n", `${H("A", 40)}\n`, `${H("1", 40)}\n`.repeat(2000)]) {
      writeFileSync(at, bad);
      expect((await refusal()).reason).toBe("shallow_invalid");
    }
    rmSync(at);
    writeFileSync(join(fx.ws, "s"), `${H("1", 40)}\n`);
    symlinkSync(join(fx.ws, "s"), at);
    expect((await refusal()).reason).toBe("shallow_invalid");
  });

  test("a workspace directory that does not exist is the server's problem: setup_failed with the errno", async () => {
    rmSync(fx.ws, { recursive: true });
    expect(await refusal()).toMatchObject({ reason: "setup_failed", detail: "ENOENT" });
  });

  test("no descriptor stays open after success or a refusal, and no message holds a path", async () => {
    await run();
    const err = await refusal({ maxBytes: 1 });
    expect(await openDescriptorsUnder(fx.base)).toEqual([]);
    expect(JSON.stringify(err) + String(err)).not.toContain(fx.base);
  });
});
