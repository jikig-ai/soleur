import "./no-network.ts";

import { afterAll, describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import {
  chmodSync,
  existsSync,
  linkSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  truncateSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";

import { UTF8_ENCODER } from "../../factory-orchestrator/contract/bytes.ts";
import {
  encodeCommit,
  encodeTree,
  hashObject,
  initGitDir,
  writeBranchRef,
  writeLooseObject,
  type GitTreeEntry,
} from "../src/engine/git-objects.ts";
import { SYNTHETIC_COMMIT_MESSAGE, SYNTHETIC_FILE_NAME, SyntheticEngine, writeSyntheticRepo } from "../src/engine/synthetic.ts";

const gitAvailable = spawnSync("git", ["--version"], { encoding: "utf8" }).status === 0;
const scratch = mkdtempSync(join(tmpdir(), "factory-runner-git-"));
afterAll(() => rmSync(scratch, { recursive: true, force: true }));

/** Runs git with a clean, deterministic environment (no user config, no hooks). */
function git(args: string[], options: { input?: string; env?: Record<string, string>; gitDir?: string } = {}): string {
  const res = spawnSync("git", options.gitDir !== undefined ? [`--git-dir=${options.gitDir}`, ...args] : args, {
    encoding: "utf8",
    input: options.input,
    env: {
      PATH: process.env["PATH"] ?? "/usr/bin:/bin",
      HOME: scratch,
      GIT_CONFIG_NOSYSTEM: "1",
      GIT_CONFIG_GLOBAL: "/dev/null",
      ...(options.env ?? {}),
    },
  });
  if (res.status !== 0) throw new Error(`git ${args.join(" ")} failed: ${res.stderr}`);
  return res.stdout;
}

let seq = 0;
function freshDir(): string {
  seq += 1;
  return join(scratch, `ws-${seq}`);
}

describe("pure-JS git object writer (FR-1, T3)", () => {
  test("encodeTree orders entries the way git does (subtrees compare with a trailing slash)", () => {
    const blob = hashObject("blob", UTF8_ENCODER.encode("x\n"));
    const entries: GitTreeEntry[] = [
      { mode: "100644", name: "a.b", id: blob },
      { mode: "40000", name: "a", id: hashObject("tree", encodeTree([{ mode: "100644", name: "f", id: blob }])) },
      { mode: "100644", name: "a-b", id: blob },
      { mode: "100644", name: "B", id: blob },
    ];
    const order = new TextDecoder("latin1").decode(encodeTree(entries)).match(/(100644|40000) ([^\0]+)\0/g)?.map((m) => m.split(" ")[1]?.slice(0, -1));
    expect(order).toEqual(["B", "a-b", "a.b", "a"]);
  });

  test("synthetic headSha is identical across two runs for one opKey and differs across opKeys", () => {
    const a1 = writeSyntheticRepo(freshDir(), "run-a:implement");
    const a2 = writeSyntheticRepo(freshDir(), "run-a:implement");
    const b = writeSyntheticRepo(freshDir(), "run-b:implement");
    expect(a1).toMatch(/^[0-9a-f]{40}$/);
    expect(a1).toBe(a2);
    expect(b).not.toBe(a1);
  });

  test("the engine refuses to start on an aborted signal and writes nothing", async () => {
    const controller = new AbortController();
    controller.abort("purge");
    await expect(new SyntheticEngine().run({ opKey: "run-a:implement", workspaceDir: freshDir(), signal: controller.signal })).rejects.toThrow();
  });

  describe.skipIf(!gitAvailable)("checked against the git binary", () => {
    test("blob, tree and commit ids equal git hash-object / mktree / commit-tree of the same content", () => {
      const opKey = "run-a:implement";
      const headSha = writeSyntheticRepo(freshDir(), opKey);
      const ref = freshDir();
      git(["init", "--quiet", "--bare", ref]);
      const blob = git(["hash-object", "-w", "--stdin"], { gitDir: ref, input: `${opKey}\n` }).trim();
      expect(blob).toBe(hashObject("blob", UTF8_ENCODER.encode(`${opKey}\n`)));
      const tree = git(["mktree"], { gitDir: ref, input: `100644 blob ${blob}\t${SYNTHETIC_FILE_NAME}\n` }).trim();
      expect(tree).toBe(hashObject("tree", encodeTree([{ mode: "100644", name: SYNTHETIC_FILE_NAME, id: blob }])));
      const commit = git(["commit-tree", tree], {
        gitDir: ref,
        input: SYNTHETIC_COMMIT_MESSAGE,
        env: {
          GIT_AUTHOR_NAME: "Soleur Synthetic",
          GIT_AUTHOR_EMAIL: "synthetic@invalid",
          GIT_AUTHOR_DATE: "@0 +0000",
          GIT_COMMITTER_NAME: "Soleur Synthetic",
          GIT_COMMITTER_EMAIL: "synthetic@invalid",
          GIT_COMMITTER_DATE: "@0 +0000",
        },
      }).trim();
      expect(commit).toBe(headSha);
    });

    test("the written repository passes git fsck --strict; HEAD resolves through refs/heads/main to headSha", () => {
      const ws = freshDir();
      const opKey = "run-c:review";
      const headSha = writeSyntheticRepo(ws, opKey);
      const gitDir = join(ws, "repo", ".git");
      git(["fsck", "--strict", "--no-dangling", "--full"], { gitDir });
      expect(git(["rev-parse", "HEAD"], { gitDir }).trim()).toBe(headSha);
      expect(git(["symbolic-ref", "HEAD"], { gitDir }).trim()).toBe("refs/heads/main");
      expect(git(["cat-file", "-p", `HEAD:${SYNTHETIC_FILE_NAME}`], { gitDir })).toBe(`${opKey}\n`);
      const commitText = git(["cat-file", "-p", "HEAD"], { gitDir });
      expect(commitText).toContain("author Soleur Synthetic <synthetic@invalid> 0 +0000");
      expect(commitText).toContain("committer Soleur Synthetic <synthetic@invalid> 0 +0000");
      expect(git(["cat-file", "-t", headSha], { gitDir }).trim()).toBe("commit");
    });

    test("T10: a truncated object left at the target path is replaced by a retry", () => {
      const ws = freshDir();
      const opKey = "run-d:implement";
      const headSha = writeSyntheticRepo(ws, opKey);
      const gitDir = join(ws, "repo", ".git");
      const blob = hashObject("blob", UTF8_ENCODER.encode(`${opKey}\n`));
      const target = join(gitDir, "objects", blob.slice(0, 2), blob.slice(2));
      chmodSync(target, 0o600);
      truncateSync(target, 5);
      expect(() => git(["fsck", "--strict", "--full"], { gitDir })).toThrow();
      expect(writeSyntheticRepo(ws, opKey)).toBe(headSha);
      git(["fsck", "--strict", "--no-dangling", "--full"], { gitDir });
      expect(statSync(target).mode & 0o777).toBe(0o400);
      expect(statSync(join(gitDir, "refs", "heads", "main")).mode & 0o777).toBe(0o600);
    });

    test.each<[string, string | null]>([
      ["no target", null],
      ["the old target", "old bytes\n"],
    ])("T11: an object write that fails part way leaves %s and no temp file, and a retry succeeds", (_name, old) => {
      const gitDir = join(freshDir(), ".git");
      initGitDir(gitDir);
      const content = randomBytes(64 * 1024);
      const contentPath = join(scratch, "t11-content");
      writeFileSync(contentPath, content);
      const id = hashObject("blob", content);
      const target = join(gitDir, "objects", id.slice(0, 2), id.slice(2));
      if (old !== null) {
        mkdirSync(dirname(target), { recursive: true });
        writeFileSync(target, old);
      }
      const code = `
        import { readFileSync } from "node:fs";
        const { writeLooseObject } = await import(process.env.T11_MODULE);
        try {
          writeLooseObject(process.env.T11_GIT_DIR, "blob", readFileSync(process.env.T11_CONTENT));
          console.log("written");
        } catch (err) {
          console.log(err.code);
        }`;
      // A 4 KiB file size limit with SIGXFSZ ignored: write(2) stores 4 KiB, then fails with EFBIG.
      const res = spawnSync("bash", ["-c", 'trap "" XFSZ; ulimit -f 4; exec "$T11_BUN" -e "$T11_CODE"'], {
        encoding: "utf8",
        timeout: 20_000,
        env: {
          PATH: process.env["PATH"] ?? "/usr/bin:/bin",
          HOME: scratch,
          T11_BUN: process.execPath,
          T11_CODE: code,
          T11_MODULE: join(import.meta.dir, "..", "src", "engine", "git-objects.ts"),
          T11_GIT_DIR: gitDir,
          T11_CONTENT: contentPath,
        },
      });
      expect({ stdout: res.stdout.trim(), status: res.status }).toEqual({ stdout: "EFBIG", status: 0 });
      expect(existsSync(target) ? readFileSync(target, "utf8") : null).toBe(old);
      expect(existsSync(dirname(target)) ? readdirSync(dirname(target)) : []).toEqual(old === null ? [] : [id.slice(2)]);
      expect(readdirSync(gitDir).sort()).toEqual(["HEAD", "config", "objects", "refs"]);
      expect(writeLooseObject(gitDir, "blob", content)).toBe(id);
      git(["fsck", "--strict", "--no-dangling", "--full"], { gitDir });
      expect(git(["cat-file", "-s", id], { gitDir }).trim()).toBe(String(content.byteLength));
    });

    test("encodeTree with a subtree and odd names matches git mktree", () => {
      const ref = freshDir();
      git(["init", "--quiet", "--bare", ref]);
      const blob = git(["hash-object", "-w", "--stdin"], { gitDir: ref, input: "x\n" }).trim();
      const sub = git(["mktree"], { gitDir: ref, input: `100644 blob ${blob}\tf\n` }).trim();
      const listing = [`100644 blob ${blob}\ta.b`, `040000 tree ${sub}\ta`, `100755 blob ${blob}\ta-b`, `100644 blob ${blob}\tB`].join("\n");
      const viaGit = git(["mktree"], { gitDir: ref, input: `${listing}\n` }).trim();
      const viaJs = hashObject(
        "tree",
        encodeTree([
          { mode: "100644", name: "a.b", id: blob },
          { mode: "40000", name: "a", id: sub },
          { mode: "100755", name: "a-b", id: blob },
          { mode: "100644", name: "B", id: blob },
        ]),
      );
      expect(viaJs).toBe(viaGit);
    });
  });

  test.each(["refs/heads/main", "HEAD", "config"])("T12: a rewrite of %s replaces the file and never changes the old bytes in place", (name) => {
    const gitDir = join(freshDir(), ".git");
    initGitDir(gitDir);
    writeBranchRef(gitDir, "main", "1".repeat(40));
    const target = join(gitDir, name);
    const old = `old bytes of ${name}\n`;
    writeFileSync(target, old);
    // A hard link stands in for a reader that opened the old file: it shares its inode. It does not show
    // a moment without the target (an unlink before the rename), which no assertion here would see.
    const oldInode = join(gitDir, "..", "old");
    linkSync(target, oldInode);
    initGitDir(gitDir);
    writeBranchRef(gitDir, "main", "2".repeat(40));
    expect(readFileSync(oldInode, "utf8")).toBe(old);
    expect(readFileSync(target, "utf8")).not.toBe(old);
    expect(statSync(target).mode & 0o777).toBe(0o600);
  });

  test("encodeCommit and encodeTree refuse malformed input", () => {
    expect(() => encodeTree([{ mode: "100644", name: "a/b", id: "0".repeat(40) }])).toThrow(TypeError);
    expect(() => encodeTree([{ mode: "100644", name: "x", id: "XYZ" }])).toThrow(TypeError);
    expect(() =>
      encodeCommit({
        tree: "0".repeat(40),
        parents: [],
        author: { name: "a<b", email: "c", epochSec: 0, tz: "+0000" },
        committer: { name: "a", email: "c", epochSec: 0, tz: "+0000" },
        message: "m\n",
      }),
    ).toThrow(TypeError);
  });

  test("git availability is reported (CI runs the binary checks)", () => {
    if (!gitAvailable && process.env["CI"] === "true") throw new Error("git is required in CI for the FR-1 binary checks");
    expect(typeof gitAvailable).toBe("boolean");
  });
});
