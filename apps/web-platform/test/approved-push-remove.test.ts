/**
 * #14597: how a run, the reaper and a shutdown remove a directory of an approved push. A store can hold a quarter of a million files;
 * removed inside the server process they stall every chat for seconds, so an `rm` child does it. The rejection carries one closed code
 * that tells the causes apart: it is all that the event of a leftover copy says.
 */
import type { SpawnOptions } from "node:child_process";
import { EventEmitter } from "node:events";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { PassThrough } from "node:stream";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { stripComments } from "./approval/source-scan";

type SpawnArgs = [command: string, args: readonly string[], options: SpawnOptions];
const h = vi.hoisted(() => ({
  calls: [] as unknown[][],
  /** One entry per launch, in order; `undefined` or a missing entry is the real `rm`. */
  launches: [] as Array<((...a: [string, readonly string[], object]) => unknown) | undefined>,
  /** In place of the last look at the disk; `undefined` is the real one. */
  rmdir: undefined as undefined | (() => Promise<void>),
}));
const actual = await vi.importActual<typeof import("node:child_process")>("node:child_process");
vi.mock("node:child_process", async (importOriginal) => {
  const real = await importOriginal<typeof import("node:child_process")>();
  const spawn = (...a: SpawnArgs) => {
    h.calls.push(a);
    return (h.launches.shift() ?? real.spawn)(...a);
  };
  return { ...real, spawn, default: { ...real, spawn } };
});
vi.mock("node:fs/promises", async (importOriginal) => {
  const real = await importOriginal<typeof import("node:fs/promises")>();
  const rmdir = (path: string) => (h.rmdir ? h.rmdir() : real.rmdir(path));
  return { ...real, rmdir, default: { ...real, rmdir } };
});

import { removeTree } from "../server/approved-push-remove";

const isRoot = process.getuid?.() === 0;

/** A child that only does what the test says; signals are recorded and have no effect. */
function silentChild() {
  const killed: unknown[] = [];
  const child = Object.assign(new EventEmitter(), {
    stderr: new PassThrough(),
    kill: (s: unknown) => {
      killed.push(s);
      return true;
    },
  });
  return { child, killed };
}
/** Runs another program in place of `rm`, with the options of the module. */
const instead =
  (command: string, ...args: string[]) =>
  (_c: string, _a: readonly string[], o: object) =>
    actual.spawn(command, args, o);

describe("removeTree", () => {
  let base: string;
  beforeEach(() => {
    base = mkdtempSync(join(tmpdir(), "approved-push-remove-"));
    h.calls.length = 0;
    h.launches.length = 0;
    h.rmdir = undefined;
  });
  afterEach(() => {
    vi.useRealTimers();
    rmSync(base, { recursive: true, force: true });
  });

  const seed = (name: string): string => {
    const dir = join(base, name);
    for (const sub of ["aa", "bb"]) {
      mkdirSync(join(dir, "objects", sub), { recursive: true });
      writeFileSync(join(dir, "objects", sub, "x"), "x");
    }
    return dir;
  };
  const code = (p: Promise<void>): Promise<unknown> =>
    p.then(
      () => "removed",
      (e: unknown) => (e as NodeJS.ErrnoException).code,
    );

  test("a tree, and a path that is not there; the options of `rm` end before the path, and it gets no environment of the server", async () => {
    const one = seed("one");
    await removeTree(one);
    await removeTree(join(base, "never"));
    expect(readdirSync(base)).toEqual([]);
    expect(h.calls[0]?.slice(0, 2)).toEqual(["/bin/rm", ["-rf", "--", one]]);
    expect(h.calls[0]?.[2]).toMatchObject({ env: { LC_ALL: "C" }, killSignal: "SIGKILL" });
    expect(Object.keys((h.calls[0]?.[2] as SpawnOptions).env ?? {})).toEqual(["LC_ALL"]);
  });

  test("a link is removed as a link", async () => {
    const target = seed("target");
    symlinkSync(target, join(base, "link"));
    await removeTree(join(base, "link"));
    expect(readdirSync(base)).toEqual(["target"]);
    expect(existsSync(join(target, "objects", "aa", "x"))).toBe(true);
  });

  test.skipIf(isRoot)("what cannot be removed stays and rejects as EACCES after two tries; everything else is gone", async () => {
    const dir = seed("stuck");
    chmodSync(join(dir, "objects", "aa"), 0o500);
    try {
      expect(await code(removeTree(dir))).toBe("EACCES");
      expect(h.calls).toHaveLength(2);
      expect(readdirSync(join(dir, "objects"))).toEqual(["aa"]);
      expect(existsSync(join(dir, "objects", "aa", "x"))).toBe(true);
    } finally {
      chmodSync(join(dir, "objects", "aa"), 0o700);
    }
  });

  test("a second try removes what the first one left", async () => {
    const dir = seed("one");
    h.launches.push(instead("/bin/sh", "-c", "exit 1"));
    await removeTree(dir);
    expect(h.calls).toHaveLength(2);
    expect(existsSync(dir)).toBe(false);
  });

  const failing = (stderr: string) => instead("/bin/sh", "-c", 'printf "%s\\n" "$1" >&2; exit 1', "sh", stderr);
  test.each([
    ["rm: cannot remove 'x': Operation not permitted", "EPERM"],
    ["rm: cannot remove 'x': Read-only file system", "EROFS"],
    ["rm: cannot remove 'x': Input/output error", "EIO"],
    ["rm: cannot remove 'x': Device or resource busy", "EBUSY"],
    ["rm: cannot remove 'Permission denied/x': Read-only file system", "EROFS"], // the reason stands at the end of the line, not in a name
    ["something else", "ENOTEMPTY"],
  ])("%s is %s, and no word of it leaves the function", async (stderr, want) => {
    h.launches.push(failing(stderr), failing(stderr));
    const dir = seed("one");
    const err = await removeTree(dir).catch((e: unknown) => e as NodeJS.ErrnoException);
    expect(err?.code).toBe(want);
    expect(JSON.stringify([err?.message, err?.path])).not.toContain(dir);
    expect(err?.message).not.toMatch(/cannot remove|something else/);
  });

  test("an `rm` that has very much to say is not cut off by it", async () => {
    const loud = instead("/bin/sh", "-c", "head -c 3000000 /dev/zero >&2; echo done > \"$1\"; exit 1", "sh", join(base, "ran-to-its-end"));
    h.launches.push(loud, loud);
    expect(await code(removeTree(seed("one")))).toBe("ENOTEMPTY");
    expect(existsSync(join(base, "ran-to-its-end"))).toBe(true);
  });

  test("only the first 4096 characters are kept: a reason that comes later is not read", async () => {
    const late = instead("/bin/sh", "-c", "head -c 4096 /dev/zero | tr '\\0' x >&2; printf ': Permission denied\\n' >&2; exit 1");
    h.launches.push(late, late);
    expect(await code(removeTree(seed("one")))).toBe("ENOTEMPTY");
  });

  test("an `rm` that cannot be started keeps the errno of the start, whether it is thrown or reported", async () => {
    const dir = seed("one");
    h.launches.push(instead(join(base, "no-such-program")), instead(join(base, "no-such-program")));
    expect(await code(removeTree(dir))).toBe("ENOENT");
    const throws = () => {
      throw Object.assign(new Error("spawn"), { code: "ENOMEM" });
    };
    h.launches.push(throws, throws);
    expect(await code(removeTree(dir))).toBe("ENOMEM");
    expect(h.calls).toHaveLength(4);
    h.launches.push(throws); // and the second try still counts
    await removeTree(dir);
    expect(existsSync(dir)).toBe(false);
  });

  test("without a signal it is killed after 60 seconds: ETIMEDOUT, no second try", async () => {
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    h.launches.push(instead("/bin/sleep", "600"));
    const p = code(removeTree(seed("one")));
    vi.advanceTimersByTime(60_000);
    expect(await p).toBe("ETIMEDOUT");
    expect(h.calls).toHaveLength(1);
  });

  test("a killed `rm` that does not exit is waited for 2 seconds more, not for ever", async () => {
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    const { child, killed } = silentChild();
    h.launches.push(() => child);
    let settled = false;
    const dir = seed("one");
    const p = code(removeTree(dir)).finally(() => (settled = true));
    rmSync(dir, { recursive: true }); // a look at the disk would now say "removed"; there is none, it may be what hangs
    await vi.advanceTimersByTimeAsync(59_999);
    expect(killed).toEqual([]);
    await vi.advanceTimersByTimeAsync(2_000);
    expect(killed).toEqual(["SIGKILL"]);
    expect(settled).toBe(false);
    await vi.advanceTimersByTimeAsync(1);
    expect(await p).toBe("ETIMEDOUT");
    expect(vi.getTimerCount()).toBe(0);
  });

  test("an `rm` that ends well at the very moment of the limit has removed the tree", async () => {
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    const { child } = silentChild();
    h.launches.push(() => child);
    const p = code(removeTree(seed("one")));
    await vi.advanceTimersByTimeAsync(60_000);
    child.emit("close", 0, null);
    expect(await p).toBe("removed");
  });

  describe("the last look at the disk does not answer", () => {
    const why = new Error("ended");
    /** Two starts fail, and then the look hangs. */
    const hang = (signal?: AbortSignal) => {
      const missing = () => {
        throw new Error("spawn"); // no errno: the look decides the code
      };
      h.launches.push(missing, missing);
      const looked = new Promise<void>((seen) => {
        h.rmdir = () => {
          seen();
          return new Promise(() => {});
        };
      });
      const p = removeTree(seed("one"), signal).catch((e: unknown) => e);
      return { p, looked };
    };
    test("it is waited for 2 seconds: ETIMEDOUT", async () => {
      vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
      const { p, looked } = hang();
      await vi.advanceTimersByTimeAsync(200);
      await looked;
      await vi.advanceTimersByTimeAsync(2_000);
      expect(await p).toMatchObject({ code: "ETIMEDOUT" });
      expect(vi.getTimerCount()).toBe(0);
    });
    test("an abort ends the wait at once, with the signal's reason", async () => {
      vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
      const ac = new AbortController();
      const { p, looked } = hang(ac.signal);
      await vi.advanceTimersByTimeAsync(200);
      await looked;
      expect(vi.getTimerCount()).toBe(1);
      ac.abort(why);
      expect(await p).toBe(why); // the clock does not move any more
      expect(vi.getTimerCount()).toBe(0);
    });
  });

  test("with a signal there is no time limit of its own; an abort kills it and rejects at once with the signal's reason", async () => {
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    const why = new Error("ended");
    const ac = new AbortController();
    let child: ReturnType<typeof actual.spawn> | undefined;
    h.launches.push((_c, _a, o) => (child = actual.spawn("/bin/sleep", ["600"], o)));
    const p = removeTree(seed("one"), ac.signal);
    expect(vi.getTimerCount()).toBe(0);
    ac.abort(why);
    await expect(p).rejects.toBe(why);
    expect(child?.killed).toBe(true);
    await expect(removeTree(join(base, "one"), ac.signal)).rejects.toBe(why);
    expect(h.calls).toHaveLength(1);
  });

  test("no module of the approved push removes a tree in the server process", () => {
    const server = join(__dirname, "../server");
    const modules = [...readdirSync(server).filter((f) => f.startsWith("approved-push-")), "push-branch.ts"];
    expect(modules).toContain("approved-push-reaper.ts");
    for (const f of modules) expect(stripComments(readFileSync(join(server, f), "utf8")), f).not.toMatch(/recursive: true/);
  });
});
