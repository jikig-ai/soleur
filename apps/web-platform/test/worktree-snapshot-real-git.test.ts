// The reproducible snapshot of one workspace copy (ADR-358, #12870), against real git on synthesized fixtures.
//
// The workspace is a `--depth 1` clone and the store is a bare repository that accepts shallow pushes, like production.
// "Saved" work reaches the store by a real push from the workspace; a snapshot reaches it by a real push from the
// server-owned git directory the snapshot was built in.
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, test } from "vitest";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";
import { snapshotWorkspace, type SnapshotUnit, type WorkspaceSnapshot } from "@/server/worktree-snapshot";
import { buildOriginAndStore, realGit } from "./helpers/git-data-real-git-fixture";

let root = "";
let ws = "";
let store = "";
let scratch = "";
const fx = realGit({ exec: execFileSync, gitFixtureEnv, root: () => root });
const { git, commit } = fx;
/** For commands that are meant to stop half way, such as a merge with a conflict. */
const gitFails = (cwd: string, args: string[]) => expect(() => git(cwd, args)).toThrow();
const at = (...p: string[]) => path.join(ws, ...p);
const write = (rel: string, body: string | Buffer, mode = 0o644) => {
  fs.mkdirSync(path.dirname(at(rel)), { recursive: true });
  fs.writeFileSync(at(rel), body, { mode });
};

const savedTips = (): string[] =>
  git(store, ["for-each-ref", "--format=%(objectname)", "refs/soleur/worktrees/u/heads", "refs/soleur/worktrees/u/tags"]).split("\n").filter(Boolean);
/** The ordinary session-end save: every branch and tag, from the workspace itself. */
const save = () =>
  git(ws, ["push", "-q", "--force", `file://${store}`, "refs/heads/*:refs/soleur/worktrees/u/heads/*", "refs/tags/*:refs/soleur/worktrees/u/tags/*"]);

const snap = (): Promise<WorkspaceSnapshot> => snapshotWorkspace({ treeDir: ws, scratchDir: scratch, savedTips: savedTips() });
/** Snapshots with objects, pushed into the store one ref per working tree. */
const publish = () =>
  snapshotWorkspace({
    treeDir: ws,
    scratchDir: scratch,
    savedTips: savedTips(),
    publish: async (sha, gitDir) => {
      git(gitDir, ["push", "-q", `file://${store}`, `${sha}:refs/soleur/worktrees/test/${sha}`]);
    },
  });
const only = (s: WorkspaceSnapshot, kind: SnapshotUnit["kind"]): SnapshotUnit => {
  const hits = s.units.filter((u) => u.kind === kind);
  expect(hits).toHaveLength(1);
  return hits[0];
};
const shaOf = (u: SnapshotUnit): string => {
  if (u.state !== "unsaved") throw new Error(`expected unsaved, got ${JSON.stringify(u)}`);
  return u.sha;
};
const show = (sha: string, rel: string) => git(store, ["cat-file", "blob", `${sha}:${rel}`]);
const tipOf = (rev: string) => git(ws, ["rev-parse", `${rev}^{commit}`]);
const files = (rev: string) => git(store, ["ls-tree", "-r", "--name-only", rev]).split("\n").filter(Boolean);
const parents = (sha: string) => git(store, ["rev-list", "--parents", "-n", "1", sha]).split(" ").slice(1);
/** Object times are left out: git refreshes the time of an object it would have written again. Production mounts read-only. */
const listing = (dir: string): string[] =>
  fs.readdirSync(dir, { recursive: true, withFileTypes: true }).map((e) => {
    const p = path.join(e.parentPath, e.name);
    const st = fs.lstatSync(p);
    const rel = path.relative(dir, p);
    return `${rel} ${st.mode} ${st.size} ${rel.startsWith(".git/objects/") ? "" : st.mtimeMs}`;
  }).sort();

beforeEach(() => {
  root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "wt-snapshot-")));
  const origin = path.join(root, "origin");
  store = path.join(root, "store.git");
  ws = path.join(root, "ws");
  scratch = path.join(root, "scratch");
  fs.mkdirSync(scratch);
  buildOriginAndStore(fx, { root, origin, store });
  git(root, ["clone", "-q", "--depth", "1", `file://${origin}`, ws]);
  save();
});
afterEach(() => {
  try {
    expect(fs.readdirSync(scratch)).toEqual([]);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

describe("a clean tree", () => {
  test("with ignored files and a shallow store has nothing to save, and nothing in it is written", async () => {
    write(".gitignore", "node_modules/\n.env\n");
    git(ws, ["add", ".gitignore"]);
    git(ws, ["commit", "-q", "-m", "ignore"]);
    save();
    write("node_modules/x/index.js", "x\n");
    write(".env", "K=v\n");
    expect(fs.existsSync(at(".git/shallow"))).toBe(true);
    const before = listing(ws);
    const s = await snap();
    expect(only(s, "main").state).toBe("clean");
    expect(s.units).toHaveLength(1);
    expect(s.ignoredEntries).toBe(2);
    expect(s.reflogOnlyCommits).toBe(0);
    expect(s.bytes).toBeGreaterThan(0);
    expect(listing(ws)).toEqual(before);
  });

  test("an older copy whose branch the store has moved past is clean", async () => {
    const old = path.join(root, "old");
    fs.cpSync(ws, old, { recursive: true });
    commit(ws, "b.txt", "b\n");
    save();
    git(old, ["fetch", "-q", `file://${store}`, "refs/soleur/worktrees/u/heads/main"]);
    const s = await snapshotWorkspace({ treeDir: old, scratchDir: scratch, savedTips: savedTips() });
    expect(only(s, "main").state).toBe("clean");
  });

  test("an empty directory without a repository is clean, and one with a file is not", async () => {
    const plain = path.join(root, "plain");
    fs.mkdirSync(path.join(plain, "sub"), { recursive: true });
    const read = () => snapshotWorkspace({ treeDir: plain, scratchDir: scratch, savedTips: [] });
    expect(only(await read(), "main").state).toBe("clean");
    fs.writeFileSync(path.join(plain, "sub", "f"), "f\n");
    expect(only(await read(), "main").state).toBe("unsaved");
  });
});

describe("edits", () => {
  /** Nothing is in the store, so the copy counts as unsaved each time. `edits` tells real work from a missing store entry. */
  const state = async () => {
    const s = await snapshotWorkspace({ treeDir: ws, scratchDir: scratch, savedTips: [] });
    return [s.units.every((u) => u.state === "unsaved"), s.edits];
  };
  test.each<[string, () => void, boolean]>([
    ["a clone that was only opened", () => {}, false],
    ["a branch at a commit of origin", () => void git(ws, ["branch", "other"]), false],
    ["a changed file", () => write("a.txt", "edited\n"), true],
    ["a staged change that was undone on disk", () => {
      write("a.txt", "staged\n");
      git(ws, ["add", "a.txt"]);
      git(ws, ["restore", "--worktree", "--source=HEAD", "a.txt"]);
    }, true],
    ["a commit of its own", () => void git(ws, ["commit", "-q", "--allow-empty", "-m", "own"]), true],
    ["a commit of its own on another branch", () => void git(ws, ["update-ref", "refs/heads/own", git(ws, ["commit-tree", "-p", "HEAD", "-m", "x", "HEAD^{tree}"])]), true],
  ])("%s", async (_name, change, edits) => {
    change();
    expect(await state()).toEqual([true, edits]);
  });
});

describe("uncommitted work", () => {
  test("every kind of change is in the snapshot, byte for byte, and the sha is reproducible", async () => {
    write("sub/new.txt", "new\n");
    write("bin.dat", Buffer.from([0, 255, 13, 10, 0]));
    write("run.sh", "#!/bin/sh\n", 0o755);
    write("crlf.txt", "one\r\ntwo\r\n");
    write(".gitattributes", "* text=auto\n");
    write("odd \t\"name\"\n.txt", "odd\n");
    fs.symlinkSync("a.txt", at("link"));
    fs.rmSync(at("a.txt"));
    const first = shaOf(only(await snap(), "main"));
    const second = shaOf(only(await publish(), "main"));
    expect(second).toBe(first);
    expect(git(store, ["ls-tree", first, "run.sh"])).toMatch(/^100755 /);
    expect(git(store, ["ls-tree", first, "link"])).toMatch(/^120000 /);
    expect(show(first, "sub/new.txt")).toBe("new");
    expect(show(first, "odd \t\"name\"\n.txt")).toBe("odd");
    expect(git(store, ["cat-file", "-s", `${first}:crlf.txt`])).toBe("10");
    expect(git(store, ["cat-file", "-s", `${first}:bin.dat`])).toBe("5");
    expect(files(first)).not.toContain("a.txt");
    write("sub/new.txt", "newer\n");
    expect(shaOf(only(await snap(), "main"))).not.toBe(first);
  });

  test("staged content that differs from the file is kept in the second parent", async () => {
    write("a.txt", "staged\n");
    git(ws, ["add", "a.txt"]);
    write("a.txt", "on disk\n");
    const sha = shaOf(only(await publish(), "main"));
    expect(parents(sha)).toHaveLength(2);
    expect(parents(sha)[0]).toBe(git(ws, ["rev-parse", "HEAD"]));
    expect(show(sha, "a.txt")).toBe("on disk");
    expect(show(`${sha}^2`, "a.txt")).toBe("staged");
  });

  test("staged content is work even when the file on disk equals HEAD", async () => {
    const body = fs.readFileSync(at("a.txt"));
    write("a.txt", "staged only\n");
    git(ws, ["add", "a.txt"]);
    write("a.txt", body);
    const sha = shaOf(only(await publish(), "main"));
    expect(show(`${sha}^2`, "a.txt")).toBe("staged only");
  });

  test("a file replaced by a directory, and a directory replaced by a link", async () => {
    write("d/one", "1\n");
    git(ws, ["add", "d/one"]);
    git(ws, ["commit", "-q", "-m", "d"]);
    save();
    fs.rmSync(at("a.txt"));
    write("a.txt/inner", "i\n");
    fs.rmSync(at("d"), { recursive: true });
    fs.symlinkSync("/etc", at("d"));
    const sha = shaOf(only(await publish(), "main"));
    expect(files(sha).sort()).toEqual(["a.txt/inner", "d"]);
  });

  test("the work of a repository without a commit is kept", async () => {
    const fresh = path.join(root, "fresh");
    git(root, ["init", "-q", fresh]);
    fs.writeFileSync(path.join(fresh, "f"), "f\n");
    ws = fresh;
    const sha = shaOf(only(await publish(), "main"));
    expect(files(sha)).toEqual(["f"]);
    expect(files(parents(sha)[0])).toEqual([]);
  });
});

describe("the tree's own settings hide nothing and run nothing", () => {
  test("config, index flags and filters are ignored", async () => {
    const marker = path.join(root, "ran");
    commit(ws, "mode.sh", "#!/bin/sh\n");
    commit(ws, "flag.txt", "flag\n");
    write(".gitattributes", "*.txt filter=evil\n");
    git(ws, ["add", ".gitattributes"]);
    git(ws, ["commit", "-q", "-m", "attrs"]);
    save();
    git(ws, ["update-index", "--assume-unchanged", "flag.txt"]);
    fs.writeFileSync(path.join(root, "hide"), "*\n");
    const evil = `sh -c 'touch ${marker}; cat'`;
    for (const [k, v] of [
      ["core.excludesFile", path.join(root, "hide")],
      ["core.fileMode", "false"],
      ["core.fsmonitor", evil],
      ["filter.evil.clean", evil],
      ["filter.evil.required", "true"],
      ["status.showUntrackedFiles", "no"],
      ["core.worktree", root],
      ["core.hooksPath", root],
    ]) fs.appendFileSync(at(".git/config"), `[${k.slice(0, k.lastIndexOf(".")).replace(/^filter\.(.*)$/, 'filter "$1"')}]\n\t${k.slice(k.lastIndexOf(".") + 1)} = ${JSON.stringify(v)}\n`);
    expect(only(await snap(), "main").state).toBe("clean");
    write("flag.txt", "changed\n");
    fs.chmodSync(at("mode.sh"), 0o755);
    write("untracked.txt", "u\n");
    fs.rmSync(marker, { force: true });
    const sha = shaOf(only(await publish(), "main"));
    expect(show(sha, "flag.txt")).toBe("changed");
    expect(git(store, ["ls-tree", sha, "mode.sh"])).toMatch(/^100755 /);
    expect(files(sha)).toContain("untracked.txt");
    expect(fs.existsSync(marker)).toBe(false);
  });

  test("a sparse checkout's absent files are not deletions, and a present one is read", async () => {
    commit(ws, "far.txt", "far\n");
    save();
    git(ws, ["update-index", "--skip-worktree", "far.txt"]);
    fs.rmSync(at("far.txt"));
    expect(only(await snap(), "main").state).toBe("clean");
    write("far.txt", "edited\n");
    expect(only(await snap(), "main").state).toBe("unsaved");
  });

  test("a file excluded in .git/info/exclude is reported as ignored, not captured", async () => {
    fs.mkdirSync(at(".git/info"), { recursive: true });
    fs.writeFileSync(at(".git/info/exclude"), "secret\n");
    write("secret", "s\n");
    const s = await snap();
    expect(only(s, "main").state).toBe("clean");
    expect(s.ignoredEntries).toBe(1);
  });
});

describe("unsaved commits", () => {
  test("a branch, a tag target, a detached HEAD and every stash entry are parents, sorted and without duplicates", async () => {
    git(ws, ["checkout", "-q", "-b", "side"]);
    const side = commit(ws, "s.txt", "s\n");
    git(ws, ["branch", "twin"]);
    git(ws, ["checkout", "-q", "main"]);
    git(ws, ["checkout", "-q", "--detach"]);
    const tagged = commit(ws, "t.txt", "t\n");
    git(ws, ["tag", "-a", "v1", "-m", "v1"]);
    git(ws, ["checkout", "-q", "--detach", "main"]);
    const detached = commit(ws, "h.txt", "h\n");
    git(ws, ["checkout", "-q", "--detach", "main"]);
    git(ws, ["update-ref", "refs/checkpoints/c1", detached]);
    write("a.txt", "one\n");
    git(ws, ["stash", "push", "-q"]);
    write("a.txt", "two\n");
    git(ws, ["stash", "push", "-q"]);
    const sha = shaOf(only(await publish(), "main"));
    const got = parents(sha);
    expect(got.slice(2)).toEqual([detached, side, tagged, tipOf("stash@{0}"), tipOf("stash@{1}")]);
    expect(git(store, ["show", "-s", "--format=%B", sha])).toContain(`Tip: ${side} refs/heads/twin`);
  });

  test("an unsaved commit on the current branch counts, and saving it settles it", async () => {
    commit(ws, "c.txt", "c\n");
    const s = only(await publish(), "main");
    expect(parents(shaOf(s))).toHaveLength(2);
    save();
    expect(only(await snap(), "main").state).toBe("clean");
  });

  test("a conflicted merge keeps both sides, every index stage and the file with its markers", async () => {
    git(ws, ["checkout", "-q", "-b", "other"]);
    commit(ws, "a.txt", "theirs\n");
    git(ws, ["checkout", "-q", "main"]);
    commit(ws, "a.txt", "ours\n");
    save();
    git(store, ["update-ref", "-d", "refs/soleur/worktrees/u/heads/other"]);
    const other = tipOf("other");
    gitFails(ws, ["merge", "-q", "other"]);
    git(ws, ["update-ref", "-d", "refs/heads/other"]); // only MERGE_HEAD names it now
    const sha = shaOf(only(await publish(), "main"));
    expect(parents(sha)[2]).toBe(other);
    expect(show(sha, "a.txt")).toContain("<<<<<<<");
    expect(show(`${sha}^2`, ".soleur-unmerged/2/a.txt")).toBe("ours");
    expect(show(`${sha}^2`, ".soleur-unmerged/3/a.txt")).toBe("theirs");
  });

  test("a rebase that stopped keeps the original branch head and the autostash", async () => {
    git(ws, ["checkout", "-q", "-b", "other"]);
    commit(ws, "a.txt", "theirs\n");
    git(ws, ["checkout", "-q", "main"]);
    commit(ws, "z.txt", "z\n");
    const orig = commit(ws, "a.txt", "ours\n");
    write("z.txt", "loose edit\n");
    gitFails(ws, ["rebase", "-q", "--autostash", "other"]);
    const autostash = fs.readFileSync(at(".git/rebase-merge/autostash"), "utf8").trim();
    git(ws, ["update-ref", "-d", "refs/heads/main"]); // only orig-head names it now
    const got = parents(shaOf(only(await publish(), "main")));
    expect(got).toContain(orig);
    expect(got).toContain(autostash);
  });

  test("a commit only the reflog holds is counted apart", async () => {
    commit(ws, "gone.txt", "gone\n");
    git(ws, ["reset", "-q", "--hard", "HEAD~1"]);
    const s = await snap();
    expect(only(s, "main").state).toBe("clean");
    expect(s.reflogOnlyCommits).toBe(1);
  });

  test("a tag on something that is not a commit is unsaved until the store holds the tag", async () => {
    const blob = git(ws, ["hash-object", "-w", "a.txt"]);
    git(ws, ["tag", "blobtag", blob]);
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "tag_not_a_commit" });
    save();
    expect(only(await snap(), "main").state).toBe("clean");
  });
});

describe("linked worktrees and nested repositories", () => {
  beforeEach(() => {
    write(".gitignore", ".worktrees/\nvendor/\n");
    git(ws, ["add", ".gitignore"]);
    git(ws, ["commit", "-q", "-m", "ignore"]);
    save();
  });

  test("a linked worktree in an ignored directory has its own snapshot", async () => {
    git(ws, ["worktree", "add", "-q", "-b", "feat", at(".worktrees/feat")]);
    save();
    const clean = await snap();
    expect(clean.units.map((u) => [u.kind, u.state])).toEqual([["main", "clean"], ["linked", "clean"]]);
    expect(clean.ignoredEntries).toBe(0);
    write(".worktrees/feat/n.txt", "n\n");
    const s = await publish();
    expect(only(s, "main").state).toBe("clean");
    expect(files(shaOf(only(s, "linked")))).toContain("n.txt");
  });

  test("a linked worktree is found when its folder was moved with the copy, and kept when its folder is gone", async () => {
    git(ws, ["worktree", "add", "-q", "--detach", at(".worktrees/feat")]);
    const moved = path.join(root, "ws.orphaned-1");
    fs.renameSync(ws, moved);
    ws = moved;
    write(".worktrees/feat/n.txt", "n\n");
    expect(files(shaOf(only(await publish(), "linked")))).toContain("n.txt");
    fs.rmSync(at(".worktrees"), { recursive: true });
    expect(only(await snap(), "linked").state).toBe("clean");
    const head = git(ws, ["commit-tree", "-p", "HEAD", "-m", "x", "HEAD^{tree}"]);
    fs.writeFileSync(at(".git/worktrees/feat/HEAD"), `${head}\n`);
    expect(parents(shaOf(only(await publish(), "linked")))[0]).toBe(head);
  });

  test("a nested repository in an ignored directory is not hidden", async () => {
    git(root, ["init", "-q", "-b", "main", at("vendor/lib")]);
    commit(at("vendor/lib"), "lib.txt", "lib\n");
    const s = await publish();
    expect(only(s, "main").state).toBe("clean");
    const nested = only(s, "nested");
    expect(files(shaOf(nested))).toEqual(["lib.txt"]);
    expect(git(store, ["show", "-s", "--format=%B", shaOf(nested)])).toContain('Path: "vendor/lib"');
  });

  test("a submodule is read through its own git directory, checked out or not", async () => {
    git(ws, ["-c", "protocol.file.allow=always", "submodule", "--quiet", "add", `file://${path.join(root, "origin")}`, "libs/sub"]);
    git(ws, ["commit", "-q", "-m", "sub"]);
    save();
    commit(at("libs/sub"), "inside.txt", "inside\n");
    const s = await publish();
    expect(only(s, "main").state).toBe("clean");
    expect(files(shaOf(only(s, "nested")))).toContain("inside.txt");
    fs.rmSync(at("libs/sub"), { recursive: true });
    expect(files(shaOf(only(await publish(), "nested")))).toContain("inside.txt");
  });

  test("a gitfile that points outside the copy is never followed", async () => {
    write("vendor/x/.git", `gitdir: ${path.join(root, "origin", ".git")}\n`);
    expect(only(await snap(), "nested")).toMatchObject({ state: "unreadable", reason: "gitfile_unresolved" });
  });
});

/** A path below the workspace whose name is given as bytes. */
const rawAt = (...parts: (string | Buffer)[]) => Buffer.concat([Buffer.from(ws), ...parts.flatMap((x) => [Buffer.from("/"), Buffer.from(x as string)])]);
const LATIN1_NAME = Buffer.from("caf\xe9", "latin1");
const dropReflogs = () => fs.rmSync(at(".git/logs"), { recursive: true, force: true });

describe("work in a place git itself stays silent about", () => {
  const addSubmodule = () => {
    git(ws, ["-c", "protocol.file.allow=always", "submodule", "--quiet", "add", `file://${path.join(root, "origin")}`, "libs/sub"]);
    git(ws, ["commit", "-q", "-m", "sub"]);
    save();
  };

  test.each([["no .git at all", () => {}], ["an empty .git folder", () => fs.mkdirSync(at("libs/sub/.git"))], ["an empty .git file", () => write("libs/sub/.git", "")]])(
    "a file in a submodule folder that was never checked out: %s",
    async (_label, prepare) => {
      addSubmodule();
      fs.rmSync(at("libs/sub"), { recursive: true });
      fs.rmSync(at(".git/modules"), { recursive: true });
      fs.mkdirSync(at("libs/sub"));
      expect(only(await snap(), "main").state).toBe("clean"); // every clone without --recurse-submodules looks like this
      prepare();
      write("libs/sub/work.txt", "work\n");
      expect(files(shaOf(only(await publish(), "main")))).toContain("libs/sub/work.txt");
    },
  );

  test("a file in the empty submodule folder of a linked worktree, while the main checkout has the submodule", async () => {
    addSubmodule();
    write(".git/info/exclude", ".worktrees/\n");
    git(ws, ["worktree", "add", "-q", "--detach", at(".worktrees/feat")]);
    expect(only(await snap(), "linked").state).toBe("clean");
    write(".worktrees/feat/libs/sub/work.txt", "work\n");
    expect(files(shaOf(only(await publish(), "linked")))).toContain("libs/sub/work.txt");
  });

  test("a linked worktree without its .git file whose folder became a link", async () => {
    write(".git/info/exclude", ".worktrees/\n");
    git(ws, ["worktree", "add", "-q", "--detach", at(".worktrees/feat")]);
    fs.rmSync(at(".worktrees/feat/.git"));
    fs.renameSync(at(".worktrees/feat"), path.join(root, "feat"));
    fs.symlinkSync(path.join(root, "feat"), at(".worktrees/feat"));
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "gitfile_unresolved" });
  });

  test("a submodule commit of a linked worktree whose folder is gone", async () => {
    addSubmodule();
    write(".git/info/exclude", ".worktrees/\n");
    git(ws, ["worktree", "add", "-q", "--detach", at(".worktrees/feat")]);
    git(at(".worktrees/feat"), ["-c", "protocol.file.allow=always", "submodule", "--quiet", "update", "--init"]);
    fs.rmSync(at("libs/sub"), { recursive: true });
    fs.rmSync(at(".git/modules"), { recursive: true });
    fs.mkdirSync(at("libs/sub"));
    commit(at(".worktrees/feat/libs/sub"), "inside.txt", "inside\n");
    expect(files(shaOf(only(await publish(), "nested")))).toContain("inside.txt");
    fs.rmSync(at(".worktrees"), { recursive: true });
    expect(files(shaOf(only(await publish(), "nested")))).toContain("inside.txt");
  });

  test.each([["empty", () => write(".worktrees/feat/.git", "")], ["gone", () => fs.rmSync(at(".worktrees/feat/.git"))]])(
    "a linked worktree whose .git file is %s is still read",
    async (_label, damage) => {
      write(".git/info/exclude", ".worktrees/\n");
      git(ws, ["worktree", "add", "-q", "--detach", at(".worktrees/feat")]);
      write(".worktrees/feat/a.txt", "edited\n");
      damage();
      expect(show(shaOf(only(await publish(), "linked")), "a.txt")).toBe("edited");
    },
  );

  test("a nested repository in a folder whose name is not UTF-8", async () => {
    const lib = path.join(root, "lib");
    git(root, ["init", "-q", "-b", "main", lib]);
    commit(lib, "lib.txt", "lib\n");
    fs.renameSync(lib, rawAt(LATIN1_NAME));
    expect((await snap()).units).toContainEqual({ kind: "nested", state: "unreadable", reason: "path_not_utf8" });
  });

  test.each([["loose", false], ["packed", true]])("a branch whose name is not UTF-8: %s", async (_label, packed) => {
    const sha = git(ws, ["commit-tree", "-p", "HEAD", "-m", "x", "HEAD^{tree}"]);
    fs.mkdirSync(rawAt(".git", "refs", "heads", LATIN1_NAME));
    fs.writeFileSync(rawAt(".git", "refs", "heads", LATIN1_NAME, "feat"), `${sha}\n`);
    if (packed) git(ws, ["pack-refs", "--all"]);
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "path_not_utf8" });
  });

  test("an unsaved branch that git has packed", async () => {
    git(ws, ["checkout", "-q", "-b", "side"]);
    const side = commit(ws, "s.txt", "s\n");
    git(ws, ["checkout", "-q", "main"]);
    git(ws, ["pack-refs", "--all"]);
    expect(fs.existsSync(at(".git/refs/heads/side"))).toBe(false);
    expect(parents(shaOf(only(await publish(), "main")))).toContain(side);
  });

  test("a stash whose log is gone, and a ref that only one linked worktree has", async () => {
    write("a.txt", "stashed\n");
    git(ws, ["stash", "push", "-q"]);
    const stash = git(ws, ["rev-parse", "refs/stash"]);
    fs.rmSync(at(".git/logs/refs/stash"));
    expect(parents(shaOf(only(await publish(), "main")))).toContain(stash);
    git(ws, ["update-ref", "-d", "refs/stash"]);
    write(".git/info/exclude", ".worktrees/\n");
    git(ws, ["worktree", "add", "-q", "--detach", at(".worktrees/feat")]);
    const own = git(ws, ["commit-tree", "-p", "HEAD", "-m", "x", "HEAD^{tree}"]);
    git(at(".worktrees/feat"), ["update-ref", "refs/worktree/mine", own]);
    expect(parents(shaOf(only(await publish(), "linked")))).toContain(own);
  });

  test("a cherry-pick in progress keeps the commit it takes", async () => {
    const picked = git(ws, ["commit-tree", "-p", "HEAD", "-m", "x", "HEAD^{tree}"]);
    fs.writeFileSync(at(".git/CHERRY_PICK_HEAD"), `${picked}\n`);
    expect(parents(shaOf(only(await publish(), "main")))).toContain(picked);
  });

  test.each(["main", "linked"] as const)("a stopped git am keeps its patches: %s", async (kind) => {
    write(".git/info/exclude", ".worktrees/\n");
    git(ws, ["checkout", "-q", "-b", "other"]);
    commit(ws, "a.txt", "theirs\n");
    git(ws, ["format-patch", "-q", "-1", "-o", path.join(root, "patches")]);
    git(ws, ["checkout", "-q", "main"]);
    commit(ws, "a.txt", "ours\n");
    git(ws, ["branch", "-q", "-D", "other"]);
    save();
    const [patch] = fs.readdirSync(path.join(root, "patches"));
    git(ws, ["worktree", "add", "-q", "--detach", at(".worktrees/feat")]);
    const [work, admin] = kind === "main" ? [ws, at(".git")] : [at(".worktrees/feat"), at(".git/worktrees/feat")];
    gitFails(work, ["am", "-q", path.join(root, "patches", patch)]);
    const sha = shaOf(only(await snap(), kind));
    expect(shaOf(only(await publish(), kind))).toBe(sha);
    expect(show(`${sha}^2`, ".soleur-operation/rebase-apply/0001")).toContain("+theirs");
    fs.symlinkSync("/etc/hostname", path.join(admin, "rebase-apply/link"));
    expect(only(await snap(), kind)).toMatchObject({ state: "unreadable", reason: "operation_unreadable" });
    fs.rmSync(path.join(admin, "rebase-apply/link"));
    // Each is below the limit of 64 MiB, both together are not.
    for (const n of ["big1", "big2"]) {
      fs.writeFileSync(path.join(admin, "rebase-apply", n), "");
      fs.truncateSync(path.join(admin, "rebase-apply", n), 40 * 1024 * 1024);
      expect(only(await snap(), kind).state).toBe(n === "big1" ? "unsaved" : "unreadable");
    }
  });

  test("the text of an annotated tag on a saved commit", async () => {
    git(ws, ["tag", "-a", "v1", "-m", "release notes"]);
    git(ws, ["tag", "-a", "v1-outer", "-m", "outer", "v1"]);
    const sha = shaOf(only(await publish(), "main"));
    const lines = git(store, ["show", "-s", "--format=%B", sha]).split("\n").filter((l) => l.startsWith("Tag: ")).map((l) => l.split(" "));
    expect(lines.map((l) => l[2])).toEqual(["refs/tags/v1", "refs/tags/v1-outer", "refs/tags/v1-outer"]);
    const raw = Buffer.from(lines[0][3], "base64");
    expect(raw.toString("utf8")).toContain("release notes");
    expect(execFileSync("git", ["-C", store, "hash-object", "-t", "tag", "--stdin"], { input: raw, encoding: "utf8", env: gitFixtureEnv(root) }).trim()).toBe(lines[0][1]);
    expect(parents(sha)).toContain(tipOf("v1"));
    save();
    expect(only(await snap(), "main").state).toBe("clean");
    fs.writeFileSync(path.join(root, "big"), "x".repeat(1100 * 1024));
    git(ws, ["tag", "-a", "big", "-F", path.join(root, "big")]);
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "tag_too_large" });
    git(ws, ["tag", "-d", "big"]);
    fs.writeFileSync(path.join(root, "big"), "x".repeat(400 * 1024));
    for (const n of ["b1", "b2"]) git(ws, ["tag", "-a", n, "-F", path.join(root, "big")]);
    expect(only(await snap(), "main").state).toBe("unsaved");
    git(ws, ["tag", "-a", "b3", "-F", path.join(root, "big")]);
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "tag_too_large" });
    // Two refs on one tag repeat its text in the message, so the objects alone do not show the size.
    git(ws, ["tag", "-d", "b2", "b3"]);
    for (const n of ["c1", "c2"]) git(ws, ["update-ref", `refs/tags/${n}`, "refs/tags/b1"]);
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "tag_too_large" });
  });

  test("the newest stash when its own log line was deleted", async () => {
    for (const n of ["one", "two"]) {
      write("a.txt", `${n}\n`);
      git(ws, ["stash", "push", "-q", "-m", n]);
    }
    const newest = tipOf("refs/stash");
    git(ws, ["reflog", "delete", "stash@{0}"]);
    expect(tipOf("refs/stash")).toBe(newest);
    expect(parents(shaOf(only(await publish(), "main")))).toContain(newest);
  });

  test("an unsaved commit that HEAD reaches through a remote's ref", async () => {
    const own = git(ws, ["commit-tree", "-p", "HEAD", "-m", "x", "HEAD^{tree}"]);
    git(ws, ["update-ref", "refs/remotes/origin/x", own]);
    expect(only(await snap(), "main").state).toBe("clean");
    git(ws, ["symbolic-ref", "HEAD", "refs/remotes/origin/x"]);
    expect(parents(shaOf(only(await publish(), "main")))).toContain(own);
  });

  test("an unsaved commit that a branch reaches through another ref", async () => {
    git(ws, ["symbolic-ref", "refs/heads/same", "refs/heads/main"]);
    git(ws, ["symbolic-ref", "refs/heads/dangling", "refs/remotes/origin/gone"]);
    expect(only(await snap(), "main").state).toBe("clean");
    const own = git(ws, ["commit-tree", "-p", "HEAD", "-m", "x", "HEAD^{tree}"]);
    git(ws, ["update-ref", "refs/remotes/origin/x", own]);
    git(ws, ["symbolic-ref", "refs/heads/alias", "refs/remotes/origin/x"]);
    expect(parents(shaOf(only(await publish(), "main")))).toContain(own);
    write(".git/refs/heads/alias", "ref: MY_HEAD\n");
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "refs_unreadable" });
  });

  describe("a change while the copy is being read", () => {
    /** `main` is dirty, so `publish` runs between the two looks. What `change` does there, `clean` and `linked` cannot show. */
    const during = async (change: () => void): Promise<boolean> => {
      write("a.txt", "edited\n");
      let left = 1;
      const s = await snapshotWorkspace({
        treeDir: ws,
        scratchDir: scratch,
        savedTips: savedTips(),
        publish: async () => {
          if (left-- > 0) change();
        },
      });
      expect([left < 1, s.units.filter((u) => u.state === "unreadable")]).toEqual([true, []]);
      return s.changedWhileRead;
    };
    const wt = () => path.join(ws, "wt");
    const inWt = (...args: string[]) => git(wt(), args);
    beforeEach(() => {
      git(ws, ["worktree", "add", "-q", "--detach", wt()]);
      fs.utimesSync(path.join(wt(), "a.txt"), 1e9, 1e9); // a time that can be put back exactly
    });

    test.each<[string, () => void]>([
      ["a commit on the branch that is checked out", () => git(ws, ["commit", "-q", "-a", "-m", "x"])],
      ["a commit on a detached HEAD", () => inWt("commit", "-q", "--allow-empty", "-m", "x")],
      ["a new branch, nothing else", () => git(ws, ["update-ref", "refs/heads/late", "HEAD"])],
      ["a stash that is popped again", () => void [git(ws, ["stash", "push", "-q"]), git(ws, ["stash", "pop", "-q"])]],
      ["an edit that is staged and then undone on disk", () => {
        fs.writeFileSync(path.join(wt(), "a.txt"), "staged\n");
        inWt("add", "a.txt");
        inWt("restore", "--worktree", "--source=HEAD", "a.txt");
      }],
      ["a file that moves to another checkout", () => fs.renameSync(path.join(wt(), "a.txt"), path.join(ws, "moved.txt"))],
      ["an edit that keeps size and modification time", () => {
        const st = fs.statSync(path.join(wt(), "a.txt"));
        fs.writeFileSync(path.join(wt(), "a.txt"), "x".repeat(st.size));
        fs.utimesSync(path.join(wt(), "a.txt"), st.atime, st.mtime);
      }],
    ])("%s", async (_name, change) => {
      expect(await during(change)).toBe(true);
    });

    test.each([["the workspace itself", "."], ["a submodule", "libs/sub"]])("a branch that moves beside one named HEAD, in %s", async (_name, rel) => {
      if (rel !== ".") git(ws, ["-c", "protocol.file.allow=always", "submodule", "--quiet", "add", `file://${path.join(root, "origin")}`, rel]);
      const repo = at(rel);
      // Such a branch folder looks like a git directory: `HEAD` beside `objects`.
      for (const ref of ["refs/heads/HEAD", "refs/heads/objects/x"]) git(repo, ["update-ref", "--create-reflog", ref, "HEAD"]);
      const own = git(repo, ["commit-tree", "-p", "HEAD", "-m", "x", "HEAD^{tree}"]);
      expect(await during(() => void git(repo, ["update-ref", "refs/heads/objects/x", own]))).toBe(true);
    });

    test("none, and an object that no ref names", async () => {
      expect(await during(() => {})).toBe(false);
      expect(await during(() => void git(ws, ["commit-tree", "-m", "loose", "HEAD^{tree}"]))).toBe(false);
    });
  });

  test("refs of a linked worktree that name others", async () => {
    git(ws, ["worktree", "add", "-q", "--detach", path.join(ws, "wt")]);
    const own = git(ws, ["commit-tree", "-p", "HEAD", "-m", "x", "HEAD^{tree}"]);
    git(ws, ["update-ref", "refs/remotes/origin/x", own]);
    expect(only(await snap(), "linked").state).toBe("clean");
    git(path.join(ws, "wt"), ["symbolic-ref", "refs/worktree/a", "refs/remotes/origin/x"]);
    expect(parents(shaOf(only(await publish(), "linked")))).toContain(own);
  });

  test.each([
    ["a circle", { p: "refs/heads/q", q: "refs/heads/p" }],
    ["a second line", { p: "refs/remotes/origin/main\njunk" }],
    ["a way up", { p: "refs/heads/../remotes/origin/main" }],
  ])("symbolic refs that git does not follow: %s", async (_name, refs) => {
    for (const [name, target] of Object.entries(refs)) write(`.git/refs/heads/${name}`, `ref: ${target}\n`);
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "refs_unreadable" });
  });

  test("the time limit holds for the walk over the files too", async () => {
    await expect(snapshotWorkspace({ treeDir: ws, scratchDir: scratch, savedTips: [], timeoutMs: -1 })).rejects.toMatchObject({ reason: "timed_out" });
  });

  test("a graft, which would change what a commit's parents are", async () => {
    write(".git/info/grafts", `${tipOf("HEAD")}\n`);
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "object_store_redirect" });
  });

  test("a linked worktree outside the copy is reported, one that was deleted is not", async () => {
    git(ws, ["worktree", "add", "-q", "--detach", path.join(root, "outside")]);
    fs.writeFileSync(path.join(root, "outside", "a.txt"), "edited\n");
    const s = await snap();
    expect([only(s, "linked").state, s.outsideWorktrees]).toEqual(["clean", 1]);
    git(ws, ["worktree", "remove", "--force", path.join(root, "outside")]);
    // The workspace's name in a path that is not below a root does not make the folder this copy's.
    const namesake = path.join(root, "tmp", path.basename(ws), "wt");
    git(ws, ["worktree", "add", "-q", "--detach", namesake]);
    fs.writeFileSync(path.join(namesake, "a.txt"), "edited\n");
    expect((await snap()).outsideWorktrees).toBe(1);
    git(ws, ["worktree", "remove", "--force", namesake]);
    git(ws, ["worktree", "add", "-q", "--detach", at(".worktrees/feat")]);
    // Recorded before the copy moved from the app's root of that time.
    write(".git/worktrees/feat/gitdir", `/workspaces/${path.basename(ws)}/.worktrees/feat/.git\n`);
    expect((await snap()).outsideWorktrees).toBe(0);
    fs.rmSync(at(".worktrees"), { recursive: true });
    expect((await snap()).outsideWorktrees).toBe(0);
  });

  test("a commit only a linked worktree's reflog holds is counted apart", async () => {
    write(".git/info/exclude", ".worktrees/\n");
    git(ws, ["worktree", "add", "-q", "--detach", at(".worktrees/feat")]);
    commit(at(".worktrees/feat"), "gone.txt", "gone\n");
    git(at(".worktrees/feat"), ["reset", "-q", "--hard", "HEAD~1"]);
    expect((await snap()).reflogOnlyCommits).toBe(1);
  });

  test.each<[string, () => void]>([
    ["a folder git takes for its own", () => write("x/.GIT/notes", "notes\n")],
    ["a .gitmodules that is a link", () => fs.symlinkSync("a.txt", at(".gitmodules"))],
    ["a tracked .gitmodules that became a link", () => {
      write(".gitmodules", "");
      git(ws, ["add", ".gitmodules"]);
      git(ws, ["commit", "-q", "-m", "modules"]);
      save();
      fs.rmSync(at(".gitmodules"));
      fs.symlinkSync("a.txt", at(".gitmodules"));
    }],
  ])("a file git refuses to add: %s", async (_label, prepare) => {
    prepare();
    dropReflogs();
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "files_unreadable" });
  });

  test("an ignored folder that holds an empty .git folder is reported as ignored", async () => {
    write(".git/info/exclude", "data/\n");
    write("data/x", "x\n");
    fs.mkdirSync(at("data/.git"));
    expect((await snap()).ignoredEntries).toBe(1);
  });
});

describe("what cannot be read is never clean", () => {
  test.each<[string, () => void, string]>([
    ["a damaged index", () => fs.writeFileSync(at(".git/index"), "DIRC damaged"), "index_unreadable"],
    ["a ref with no sha", () => fs.writeFileSync(at(".git/refs/heads/bad"), "nonsense\n"), "refs_unreadable"],
    ["a branch whose commit is missing", () => fs.writeFileSync(at(".git/refs/heads/bad"), `${"1".repeat(40)}\n`), "object_missing"],
    ["a borrowed object store", () => fs.writeFileSync(at(".git/objects/info/alternates"), "/tmp\n"), "object_store_redirect"],
    ["a reftable repository", () => fs.mkdirSync(at(".git/reftable")), "refs_unreadable"],
    ["a linked ref", () => fs.symlinkSync("/etc/hostname", at(".git/refs/heads/link")), "refs_unreadable"],
  ])("%s", async (_label, damage, reason) => {
    damage();
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason });
  });

  // Root opens every folder, so there the row would pass or fail for the wrong reason.
  test.skipIf(process.getuid?.() === 0)("a folder that cannot be opened", async () => {
    write("closed/f", "f\n");
    fs.chmodSync(at("closed"), 0o000);
    try {
      await expect(snap()).rejects.toMatchObject({ reason: "files_unreadable" });
    } finally {
      fs.chmodSync(at("closed"), 0o755);
    }
  });

  // git would open the pipe and wait for a writer until its time limit.
  test.each([".gitignore", ".gitattributes", ".git/HEAD.lock"])("a pipe named %s is refused at once", async (name) => {
    execFileSync("mkfifo", [at(name)], { env: gitFixtureEnv(root) });
    await expect(snap()).rejects.toMatchObject({ reason: "special_file" });
  });

  test("a pipe that git reaches through a .git file costs this copy one time limit, however many repositories have one", async () => {
    for (const dir of ["", "n1/", "n2/", "n3/"]) {
      if (dir !== "") git(root, ["clone", "-q", `file://${path.join(root, "origin")}`, at(dir)]);
      fs.mkdirSync(at(dir, "x"));
      execFileSync("mkfifo", [at(dir, "x/HEAD")], { env: gitFixtureEnv(root) });
      write(`${dir}sub/.git`, "gitdir: ../x\n");
    }
    const started = Date.now();
    const s = await snapshotWorkspace({ treeDir: ws, scratchDir: scratch, savedTips: savedTips(), timeoutMs: 4000 });
    expect(s.units.filter((u) => u.state === "unreadable" && u.reason === "timed_out").length).toBeGreaterThanOrEqual(4);
    expect(s.units.some((u) => u.state === "clean")).toBe(false);
    expect(Date.now() - started).toBeLessThan(12_000);
  });

  test.each(["info", "logs", "modules", "rebase-apply", "rebase-merge", "refs", "sequencer", "worktrees"])("a link in place of .git/%s is not followed", async (name) => {
    fs.rmSync(at(".git", name), { recursive: true, force: true });
    fs.mkdirSync(path.join(root, "other"));
    fs.symlinkSync(path.join(root, "other"), at(".git", name));
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "git_dir_not_plain" });
  });

  test("a nested .git that is a link costs only that repository", async () => {
    fs.mkdirSync(at("vendor"));
    fs.symlinkSync(path.join(root, "origin", ".git"), at("vendor/.git"));
    expect(only(await snap(), "nested")).toMatchObject({ state: "unreadable", reason: "gitfile_unresolved" });
  });

  test("a .git that is a link", async () => {
    fs.renameSync(at(".git"), path.join(root, "elsewhere"));
    fs.symlinkSync(path.join(root, "elsewhere"), at(".git"));
    expect(only(await snap(), "main")).toMatchObject({ state: "unreadable", reason: "git_dir_not_plain" });
  });

  test("a stale index lock is counted and does not stop the read", async () => {
    fs.writeFileSync(at(".git/index.lock"), "");
    fs.writeFileSync(at(".git/objects/pack/tmp_pack_abc"), "");
    const s = await snap();
    expect(only(s, "main").state).toBe("clean");
    expect([s.indexLocks, s.tmpPacks]).toEqual([1, 1]);
  });
});
