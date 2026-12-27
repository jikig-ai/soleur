// The reproducible snapshot of one workspace copy (ADR-357, #12870), against real git on synthesized fixtures.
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
  expect(fs.readdirSync(scratch)).toEqual([]);
  fs.rmSync(root, { recursive: true, force: true });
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
  const tipOf = (rev: string) => git(ws, ["rev-parse", `${rev}^{commit}`]);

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
    gitFails(ws, ["merge", "-q", "other"]);
    const sha = shaOf(only(await publish(), "main"));
    expect(parents(sha)[2]).toBe(tipOf("other"));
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
