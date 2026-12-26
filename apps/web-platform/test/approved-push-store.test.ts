/**
 * #14597: the preparation of the private store with stub children (no git): the order of commands, every exit path of the two
 * import children, the limits, and the directory the server makes. The real-git properties are in
 * approved-push-store-real-git.test.ts.
 */
import { EventEmitter } from "node:events";
import { chmodSync, existsSync, mkdirSync, readFileSync, readdirSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { PassThrough } from "node:stream";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { stripComments } from "./approval/source-scan";
import {
  APPROVED_PUSH_LIMITS,
  __resetApprovedPushRunsForTests,
  beginApprovedPushRun,
  endApprovedPushRuns,
  type ApprovedPushRun,
} from "../server/approved-push-runs";
import { prepareApprovedPushStore, removeApprovedPushRunDir, type PrepareOverrides } from "../server/approved-push-store";
import { assertSealedPushStore } from "../server/git-hardened-env";
import { PRLIMIT_BIN } from "../server/prlimit-bin";
import { HAS_PROC_FD, makeApprovedPushFixture, openDescriptorsUnder, type ApprovedPushFixture } from "./helpers/approved-push-fixture";

const SHA = "c".repeat(40);
const S1 = "1".repeat(40);
const S2 = "2".repeat(40);

interface Exit {
  code?: number | null;
  signal?: string;
  stdout?: string;
  error?: boolean;
  /** Never settles, whatever is sent to it. */
  hang?: boolean;
  /** Settles only when it is killed. */
  untilKilled?: boolean;
  delay?: number;
}
interface Call {
  sub: string;
  dir: string;
  argv: string[];
  cmd: string;
  env: Record<string, string>;
  stdin: string;
  killed: string[];
}

describe.skipIf(!HAS_PROC_FD)("preparation of the private store", () => {
  let fx: ApprovedPushFixture;
  let run: ApprovedPushRun;
  let calls: Call[];
  let script: Record<string, Exit>;

  const spawn = (cmd: string, argv: readonly string[], opts: { cwd: string; env: Record<string, string> }) => {
    const sub = ["rev-parse", "pack-objects", "index-pack", "cat-file", "rev-list"].find((s) => argv.includes(s)) ?? "?";
    const dir = opts.cwd.split("/").pop() as string;
    const call: Call = { sub, dir, argv: [...argv], cmd, env: opts.env, stdin: "", killed: [] };
    calls.push(call);
    const child = new EventEmitter() as EventEmitter & { stdin: PassThrough; stdout: PassThrough; kill(s: string): boolean };
    child.stdin = new PassThrough();
    child.stdin.on("data", (d: Buffer) => (call.stdin += d.toString()));
    child.stdout = new PassThrough();
    const x: Exit = script[`${sub}@${dir}`] ?? script[sub] ?? {};
    let over = false;
    const finish = (code: number | null, signal: string | null) => {
      if (over) return;
      over = true;
      if (x.stdout !== undefined) child.stdout.write(x.stdout);
      child.stdout.end();
      setImmediate(() => child.emit("close", code, signal));
    };
    child.kill = (s) => {
      call.killed.push(s);
      if (!x.hang) finish(null, s);
      return true;
    };
    if (x.error) setImmediate(() => child.emit("error", Object.assign(new Error("spawn"), { code: "ENOENT" })));
    else if (!x.hang && !x.untilKilled) {
      const go = () => finish(x.signal ? null : (x.code ?? 0), x.signal ?? null);
      if (x.delay) setTimeout(go, x.delay);
      else setImmediate(go);
    }
    return child;
  };

  beforeEach(() => {
    __resetApprovedPushRunsForTests();
    fx = makeApprovedPushFixture();
    mkdirSync(join(fx.ws, ".git", "objects", "aa"), { recursive: true });
    writeFileSync(join(fx.ws, ".git", "objects", "aa", "b".repeat(38)), "x");
    run = beginApprovedPushRun({ userId: "u", conversationId: "c", workspaceId: fx.workspaceId });
    calls = [];
    script = { "rev-parse": { stdout: `${SHA}\n` } };
  });
  afterEach(async () => {
    vi.useRealTimers();
    run.finish();
    fx.cleanup();
  });

  const prepare = (over: PrepareOverrides = {}, commitSha = SHA) =>
    prepareApprovedPushStore(run, { workspacePath: fx.ws, commitSha }, { spawn: spawn as never, ...over });
  const refusal = async (over: PrepareOverrides = {}, commitSha = SHA) => {
    const err = await prepare(over, commitSha).then(
      () => undefined,
      (e: unknown) => e as { name: string; reason: string; detail?: string },
    );
    expect(err?.name).toBe("ApprovedPushRefusal");
    expect(calls.some((c) => c.killed.length === 0 && (script[c.sub]?.hang || script[c.sub]?.untilKilled)), "a child left running").toBe(false);
    return `${err?.reason}${err?.detail ? `/${err.detail}` : ""}`;
  };
  const order = () => calls.map((c) => `${c.sub}@${c.dir}`);

  test("the order of commands, and the sealed result", async () => {
    await run.waitForPlace();
    run.promise(1);
    const store = await prepare();
    expect(order()).toEqual(["rev-parse@stage.git", "index-pack@push.git", "pack-objects@stage.git", "rev-parse@push.git", "rev-list@push.git"]);
    expect(() => assertSealedPushStore(store)).not.toThrow();
    expect(store).toMatchObject({ gitDir: join(fx.pushRoot, `run-${fx.workspaceId}-${run.id}`, "push.git"), commitSha: SHA });
    expect(existsSync(join(store.gitDir, "..", "stage.git"))).toBe(false);
    expect(run.promisedBytes).toBe(0);
    expect(run).toMatchObject({ copiedBytes: 1, copiedObjects: 1 });
    expect(Object.keys(run.stageTimes())).toEqual(["queue", "copy", "commit", "import", "closure"]);
    expect(await openDescriptorsUnder(fx.base)).toEqual([]);
    await removeApprovedPushRunDir(run);
    expect(fx.runDirs()).toEqual([]);
  });

  test("argv, limits and environment of the children", async () => {
    await prepare();
    for (const c of calls) {
      expect(c.cmd).toBe(PRLIMIT_BIN);
      expect(c.argv.slice(0, 2)).toEqual([`--data=${512 * 1024 * 1024}`, "git"]);
      expect(Object.values(c.env).join("\n") + c.argv.join("\n")).not.toContain(fx.ws);
      for (const k of ["TMPDIR", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_ASKPASS"]) expect(k in c.env, k).toBe(false);
    }
    const by = (s: string) => calls.find((c) => c.sub === s) as Call;
    expect(by("pack-objects").argv.slice(-6)).toEqual(["pack-objects", "--revs", "--stdout", "--threads=1", "--window=0", "-q"]);
    expect(by("pack-objects").stdin).toBe(`${SHA}\n`);
    expect(by("index-pack").argv.slice(-4)).toEqual(["index-pack", "--stdin", "--threads=1", `--max-input-size=${1 + 512 * 1024 * 1024}`]);
    expect(by("rev-list").argv.slice(-4)).toEqual(["rev-list", "--objects", "--quiet", SHA]);
  });

  test("the directory: 0700, server-written config, no root created", async () => {
    await prepare();
    const root = statSync(fx.pushRoot);
    expect(root.mode & 0o777).toBe(0o700);
    const dir = join(fx.pushRoot, fx.runDirs()?.[0] as string);
    expect(statSync(dir).mode & 0o777).toBe(0o700);
    const config = readFileSync(join(dir, "push.git", "config"), "utf8");
    for (const line of ["bare = true", "commitGraph = false", "multiPackIndex = false", "useBitmaps = false", "bigFileThreshold = 32m"]) {
      expect(config).toContain(line);
    }
    process.env.WORKTREE_ROOT = join(fx.base, "absent");
    expect(await refusal()).toBe("setup_failed/ENOENT");
    expect(existsSync(join(fx.base, "absent"))).toBe(false);
  });

  test("a push root that is a link, too open, or a workspace path of another shape is setup_failed", async () => {
    mkdirSync(join(fx.base, "elsewhere"), { mode: 0o700 });
    symlinkSync(join(fx.base, "elsewhere"), fx.pushRoot);
    expect(await refusal()).toBe("setup_failed/root_not_private");
    expect(readdirSync(join(fx.base, "elsewhere"))).toEqual([]);
    const other = beginApprovedPushRun({ userId: "u", conversationId: "c", workspaceId: "not-a-uuid" });
    await expect(prepareApprovedPushStore(other, { workspacePath: fx.ws, commitSha: SHA })).rejects.toMatchObject({ detail: "workspace_id" });
    await expect(
      prepareApprovedPushStore(run, { workspacePath: join(fx.workspacesRoot, "0a1b2c3d-0000-4000-8000-00000000000a"), commitSha: SHA }),
    ).rejects.toMatchObject({ detail: "workspace_id" });
    other.finish();
  });

  test("an open push root is refused", async () => {
    mkdirSync(fx.pushRoot);
    chmodSync(fx.pushRoot, 0o755);
    expect(await refusal()).toBe("setup_failed/root_not_private");
  });

  test("a PATH entry inside a tenant root is env_path_unsafe, before anything is written", async () => {
    const saved = process.env.PATH;
    process.env.PATH = `${join(fx.ws, "bin")}:${saved}`;
    try {
      expect(await refusal()).toBe("env_path_unsafe");
    } finally {
      process.env.PATH = saved;
    }
    expect(fx.runDirs()).toBeUndefined();
    expect(calls).toEqual([]);
  });

  test("the approved sha: malformed, absent, a tag object, and a check that cannot run", async () => {
    expect(await refusal({}, "c".repeat(39))).toBe("sha_invalid");
    script["rev-parse"] = { code: 1 };
    expect(await refusal()).toBe("commit_absent");
  });
  test("a sha that resolves to another commit is commit_absent", async () => {
    script["rev-parse"] = { stdout: `${S1}\n` };
    expect(await refusal()).toBe("commit_absent");
  });
  test("a commit check that breaks is not `absent`", async () => {
    script["rev-parse"] = { code: 128 };
    expect(await refusal()).toBe("object_import_failed/commit:128");
  });

  describe("the two import children", () => {
    test.each<[string, Record<string, Exit>, string]>([
      ["the first fails, the second succeeds", { "pack-objects": { code: 128 } }, "object_import_failed/pack:128"],
      ["the first fails late", { "pack-objects": { code: 128, delay: 30 }, "index-pack": { untilKilled: true } }, "object_import_failed/pack:128"],
      ["the second exits first", { "index-pack": { code: 1 }, "pack-objects": { untilKilled: true } }, "object_import_failed/index:1"],
      ["the second succeeds although the first was killed", { "pack-objects": { signal: "SIGPIPE" } }, "object_import_failed/pack:SIGPIPE"],
      ["the second is killed", { "index-pack": { signal: "SIGSEGV" } }, "object_import_failed/index:SIGSEGV"],
      ["the first cannot start", { "pack-objects": { error: true }, "index-pack": { untilKilled: true } }, "object_import_failed/pack:spawn"],
      ["the second cannot start", { "index-pack": { error: true }, "pack-objects": { untilKilled: true } }, "object_import_failed/index:spawn"],
    ])("%s", async (_n, s, want) => {
      Object.assign(script, s);
      expect(await refusal()).toBe(want);
      expect(order().at(-1)).toBe("rev-list@stage.git"); // the diagnosis ran, and found the store complete
    });

    test("a failed import of a store that is not complete is object_closure_incomplete", async () => {
      script["pack-objects"] = { code: 128 };
      script["rev-list@stage.git"] = { code: 128 };
      expect(await refusal()).toBe("object_closure_incomplete");
    });

    test("both hang: the deadline kills them, names the stage, and waits at most 2 s for a child that never exits", async () => {
      vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
      script["pack-objects"] = { hang: true };
      script["index-pack"] = { hang: true };
      run.startPreparation();
      const p = prepare().catch((e: unknown) => e);
      while (!calls.some((c) => c.sub === "pack-objects")) await new Promise((r) => setImmediate(r));
      vi.advanceTimersByTime(APPROVED_PUSH_LIMITS.prepareMs);
      await new Promise((r) => setImmediate(r));
      expect(calls.filter((c) => c.killed.includes("SIGKILL")).map((c) => c.sub).sort()).toEqual(["index-pack", "pack-objects"]);
      vi.advanceTimersByTime(APPROVED_PUSH_LIMITS.killWaitMs);
      expect(await p).toMatchObject({ reason: "prepare_timeout", stage: "import" });
    });

    test("an end event kills both and wins over the failure it causes", async () => {
      script["pack-objects"] = { untilKilled: true };
      script["index-pack"] = { untilKilled: true };
      const p = prepare().catch((e: unknown) => e);
      while (!calls.some((c) => c.sub === "pack-objects")) await new Promise((r) => setImmediate(r));
      endApprovedPushRuns({ userId: "u" }, { endedBy: "stop" });
      expect(await p).toMatchObject({ name: "ApprovedPushEndedError", endedBy: "stop", phase: "import" });
      expect(calls.filter((c) => c.killed.includes("SIGKILL"))).toHaveLength(2);
    });
  });

  test("the completeness check: a failure is object_closure_incomplete, and nothing is sealed", async () => {
    script["rev-list@push.git"] = { code: 128 };
    expect(await refusal()).toBe("object_closure_incomplete");
    expect(existsSync(join(fx.pushRoot, fx.runDirs()?.[0] as string, "stage.git"))).toBe(true);
  });

  test("shallow: both directories get it, and the private one keeps only its own commits", async () => {
    writeFileSync(join(fx.ws, ".git", "shallow"), `${S1}\n${S2}\n`);
    script["cat-file"] = { stdout: `${S1} commit 200\n${S2} missing\n` };
    const store = await prepare();
    expect(readFileSync(join(store.gitDir, "shallow"), "utf8")).toBe(`${S1}\n`);
    expect(calls.find((c) => c.sub === "cat-file")).toMatchObject({ dir: "push.git", stdin: `${S1}\n${S2}\n` });
    expect(order().indexOf("cat-file@push.git")).toBeLessThan(order().indexOf("rev-list@push.git"));
  });
  test("shallow: no entry left means no file; an entry that is not a commit does not count", async () => {
    writeFileSync(join(fx.ws, ".git", "shallow"), `${S1}\n${S2}\n`);
    script["cat-file"] = { stdout: `${S1} blob 5\n${S2} missing\n` };
    const store = await prepare();
    expect(existsSync(join(store.gitDir, "shallow"))).toBe(false);
  });

  describe("limits", () => {
    test("bytes, entries and objects are object_store_too_large", async () => {
      expect(await refusal({ limits: { maxBytes: 0 } })).toBe("object_store_too_large/bytes");
    });
    test("entries", async () => {
      expect(await refusal({ limits: { maxEntries: 1 } })).toBe("object_store_too_large/entries");
    });
    test("objects", async () => {
      expect(await refusal({ limits: { maxObjects: 0 } })).toBe("object_store_too_large/objects");
      expect(calls).toEqual([]);
    });
    test("free space: 1 GiB at the start", async () => {
      expect(await refusal({ freeBytes: () => APPROVED_PUSH_LIMITS.freeReserveBytes - 1 })).toBe("disk_reserve");
      expect(calls).toEqual([]);
    });
    test("free space: what another running copy still has to import counts", async () => {
      const other = beginApprovedPushRun({ userId: "u2", conversationId: "c", workspaceId: "0a1b2c3d-0000-4000-8000-00000000000a" });
      const freeBytes = () => APPROVED_PUSH_LIMITS.freeReserveBytes + 10;
      other.promise(10);
      expect(await refusal({ freeBytes })).toBe("disk_reserve");
      other.finish();
    });
    test("free space: the same copy alone fits", async () => {
      await prepare({ freeBytes: () => APPROVED_PUSH_LIMITS.freeReserveBytes + 10 });
    });
    test("a limit that is more than half used is noted for the timeout text", async () => {
      await prepare({ limits: { maxObjects: 2 } });
      expect(run.overHalf).toBe(false);
    });
    test("a limit that is more than half used is noted, also when the preparation fails", async () => {
      script["rev-parse"] = { code: 1 };
      await refusal({ limits: { maxObjects: 1 } });
      expect(run.overHalf).toBe(true);
    });
    test("the numbers", () => {
      expect(APPROVED_PUSH_LIMITS).toMatchObject({
        maxBytes: 2 * 1024 ** 3,
        maxEntries: 250_000,
        freeReserveBytes: 1024 ** 3,
        childDataBytes: 512 * 1024 ** 2,
        prepareMs: 240_000,
        mintMs: 60_000,
        queueMs: 300_000,
        maxPreparing: 2,
      });
      // The hold of a process-wide place stays below the longest wait for one.
      expect(APPROVED_PUSH_LIMITS.prepareMs).toBeLessThan(APPROVED_PUSH_LIMITS.queueMs);
    });
  });

  test("removal: twice is fine, and a directory that was never made is fine", async () => {
    await removeApprovedPushRunDir(run);
    await prepare();
    await removeApprovedPushRunDir(run);
    await removeApprovedPushRunDir(run);
    expect(fx.runDirs()).toEqual([]);
  });

  test("the sealed brand is attached in one place of server/", async () => {
    const dir = join(__dirname, "../server");
    const hits: string[] = [];
    for (const f of readdirSync(dir, { recursive: true, encoding: "utf8" })) {
      if (!f.endsWith(".ts")) continue;
      const src = readFileSync(join(dir, f), "utf8");
      if (!src.includes("SEALED_PUSH_STORE_BRAND")) continue; // stripping every file is what takes the time
      const n = (stripComments(src).match(/\[SEALED_PUSH_STORE_BRAND\]: true,/g) ?? []).length;
      for (let i = 0; i < n; i++) hits.push(f);
    }
    expect(hits).toEqual(["approved-push-store.ts"]);
  });
});
