/**
 * The reproducible snapshot of one workspace copy (ADR-358, #12870): what it holds that the git-data store may lack, as one
 * commit per working tree. Reading the same copy twice gives the same sha, so the unflushed count can recompute a snapshot and
 * look for it in the store.
 *
 * Shape of the commit: the files on disk as its tree; parent 1 is HEAD (a constant empty commit when there is none); parent 2
 * is a commit of the index, always, so staged content that differs from the file is kept; then every unsaved tip, sorted by ref
 * name and sha, without duplicates.
 *
 * The user controls everything in the copy, so git never runs against its `.git`. Refs, HEAD and reflogs are parsed here; git
 * runs in a throwaway directory under `scratchDir` with the server's own config and attributes, and borrows only the objects of
 * the copy. Three consequences:
 *  - the user's config, filters, hooks and index flags neither hide a file nor run a program;
 *  - attributes are switched off, so files are captured byte for byte (`text=auto` or an LFS filter would rewrite them);
 *  - no file of the copy is written. git may refresh the time stamp of an object it would have written again, so a caller that
 *    must leave the copy untouched mounts it read-only, as the count does.
 * `.gitignore` files and `.git/info/exclude` do count: what they hide is reported as ignored, never as saved.
 *
 * What cannot be read is `unreadable` with a closed reason, never clean. That holds for what git passes over in silence too: a
 * repository, a submodule folder or a file that was seen has to end up in a unit, or the unit is unreadable. ADR-358 lists what is
 * left out on purpose. Paths are handled as latin1 strings: git paths are
 * bytes, and latin1 keeps every byte.
 */
import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import {
  closeSync,
  constants,
  copyFileSync,
  fstatSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  opendirSync,
  openSync,
  readdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
  type Dirent,
  type Stats,
} from "node:fs";
import { basename, dirname, isAbsolute, join, resolve } from "node:path";

import { HEX40, readSmallRegularFile, SmallFileError } from "./approval/workspace-head";
import { buildSnapshotGitEnv, HARDENED_GIT_ARGS } from "./git-hardened-env";
import { gitObjectId } from "./git-isolated-local";
import { assertObjectStorePlain, IsolatedPushDirRefusal, OBJECT_WALK_ENTRY_CAP, readShallow } from "./git-isolated-push-dir";
import { WORKTREE_ROOT_DEFAULT } from "./worktree-root-default";

export type UnreadableReason =
  | "git_dir_not_plain"
  | "gitfile_unresolved"
  | "object_store_redirect"
  | "object_store_too_large"
  | "refs_unreadable"
  | "object_missing"
  | "index_unreadable"
  | "files_unreadable"
  | "tag_not_a_commit"
  | "tag_too_large"
  | "operation_unreadable"
  | "path_not_utf8"
  | "special_file"
  | "too_many_entries"
  | "timed_out"
  | "git_failed"
  | "scratch_failed";

export class WorktreeUnreadableError extends Error {
  constructor(readonly reason: UnreadableReason) {
    super(`worktree snapshot: ${reason}`);
    this.name = "WorktreeUnreadableError";
  }
}

/** `linked`: a `git worktree add` checkout. `nested`: another repository inside the copy, submodules included. */
export type SnapshotUnitKind = "main" | "linked" | "nested";
export type SnapshotUnit = { readonly kind: SnapshotUnitKind } & (
  | { readonly state: "clean" }
  | { readonly state: "unsaved"; readonly sha: string }
  | { readonly state: "unreadable"; readonly reason: UnreadableReason }
);

export interface WorkspaceSnapshot {
  readonly units: readonly SnapshotUnit[];
  /** Commits that only a reflog still holds. Never part of a snapshot. */
  readonly reflogOnlyCommits: number;
  /** Git-ignored files and folders (a folder counts once). Never part of a snapshot. */
  readonly ignoredEntries: number;
  /** Linked worktrees recorded at a path that does not belong to this copy, so this read did not cover their files. */
  readonly outsideWorktrees: number;
  readonly indexLocks: number;
  readonly tmpPacks: number;
  /** Disk use of the whole copy, ignored files and `.git` included. */
  readonly bytes: number;
  /**
   * Something in the copy changed between the first look and the last, so `clean` proves nothing: work can have moved past the read.
   * Not looked at when a unit is unreadable.
   */
  readonly changedWhileRead: boolean;
  /**
   * Files differ from the last commit, or a commit is on no `origin/*` ref and not in the store. A user can move those refs, so
   * this is for a count only: `false` never means that there is nothing to save.
   */
  readonly edits: boolean;
  /** {@link copyMark} of the copy as it was read. */
  readonly mark: string;
}

export interface SnapshotOptions {
  readonly treeDir: string;
  /** A directory only the server can write, on the encrypted volume. Left empty. */
  readonly scratchDir: string;
  /** Every sha under `heads/` and `tags/` of this workspace's store repository. */
  readonly savedTips: readonly string[];
  /** Called per unsaved working tree while `gitDir` holds every object of the commit. Without it no file content is copied. */
  readonly publish?: (sha: string, gitDir: string) => Promise<void>;
  /** From the start of this read, for all repositories together. No git call runs past it: what is left is unreadable, `timed_out`. */
  readonly timeoutMs?: number;
}

const WALK_ENTRY_CAP = 5_000_000;
const INDEX_MAX_BYTES = 512 * 1024 * 1024;
const PACKED_REFS_MAX_BYTES = 64 * 1024 * 1024;
const REFLOG_MAX_BYTES = 64 * 1024 * 1024;
const SMALL_MAX_BYTES = 64 * 1024;
const TAGS_MAX_BYTES = 1024 * 1024;
const OPERATION_MAX_BYTES = 64 * 1024 * 1024;
/** A copy can stall git, with a pipe where git follows a `.git` file for example. Every git call and both walks end at this limit. */
const WORKSPACE_TIMEOUT_MS = 300_000;
/** Where the app has the workspaces: before the generations, and since. */
const APP_ROOTS = ["/workspaces", WORKTREE_ROOT_DEFAULT];
const GIT_MAX_BUFFER = 256 * 1024 * 1024;
const GITLINK = "160000";
const EMPTY_TREE = "4b825dc642cb6eb9a060e54bf8d69288fbee4904";
/** Where the index commit keeps every stage of an unmerged path. */
export const UNMERGED_DIR = ".soleur-unmerged";
/** Where the index commit keeps the files of a stopped `git am`: its patches exist nowhere else. */
export const OPERATION_DIR = ".soleur-operation";
const IDENTITY = "Soleur Snapshot <snapshot@soleur.invalid> 0 +0000";

const CONFIG = [
  "[core]",
  "\trepositoryformatversion = 0",
  "\tbare = false",
  "\tfileMode = true",
  "\tsymlinks = true",
  "\tignoreCase = false",
  "\tprotectNTFS = false",
  "\tprotectHFS = false",
  "\tcommitGraph = false",
  "\tmultiPackIndex = false",
  "\tuntrackedCache = false",
  "\tcompression = 0",
  "[index]",
  "\tthreads = 1",
  "[pack]",
  "\tuseBitmaps = false",
  "\treadReverseIndex = false",
  "\tthreads = 1",
  "[gc]",
  "\tauto = 0",
  "",
].join("\n");
/** `info/attributes` beats every `.gitattributes`, so no conversion applies. */
const ATTRIBUTES = "* -text -ident -filter -working-tree-encoding\n";

const fail = (reason: UnreadableReason): never => {
  throw new WorktreeUnreadableError(reason);
};
const errno = (err: unknown): string | undefined => (err as NodeJS.ErrnoException | null)?.code;
const isAbsent = (err: unknown): boolean => errno(err) === "ENOENT" || errno(err) === "ENOTDIR";
const latin = (s: string): string => Buffer.from(s, "utf8").toString("latin1");
const bytesOf = (s: string): Buffer => Buffer.from(s, "latin1");
const utf8Of = (rel: string): string => bytesOf(rel).toString("utf8");
/** Node and git's environment take paths as text, so a name that does not survive the round trip names another path. */
const isUtf8 = (rel: string): boolean => latin(utf8Of(rel)) === rel;
/** What a byte that is not UTF-8 decodes to. */
const REPLACEMENT = "\uFFFD";

/** `lstat` of a latin1 path below a normal one; `null` when it is absent. */
function lstatAt(dir: string, rel: string): Stats | null {
  try {
    return lstatSync(rel === "" ? dir : bytesOf(`${latin(dir)}/${rel}`));
  } catch (err) {
    if (isAbsent(err)) return null;
    throw err;
  }
}

/** A small file of the copy, or `null` when it is absent. Anything but a plain file is refused. */
function readFileOf(path: string, reason: UnreadableReason, max = SMALL_MAX_BYTES): string | null {
  try {
    return readSmallRegularFile(path, max);
  } catch (err) {
    if (err instanceof SmallFileError && (err.code === "ENOENT" || err.code === "ENOTDIR")) return null;
    return fail(reason);
  }
}

/**
 * The bytes of a plain file. The user can swap it for a link after it was listed, and the last part of the path is not followed then.
 * A folder above it still would be, which matters once the bytes are stored (PR 2) and not in a count, which only hashes them.
 */
function readPlainFile(path: string, max: number, reason: UnreadableReason): Buffer {
  let fd: number | undefined;
  try {
    fd = openSync(path, constants.O_RDONLY | constants.O_NONBLOCK | constants.O_NOFOLLOW);
    const st = fstatSync(fd);
    if (st.isFile() && st.size <= max) return readFileSync(fd);
  } catch {
    /* unreadable below */
  } finally {
    if (fd !== undefined) closeSync(fd);
  }
  return fail(reason);
}

function entriesOf(path: string, reason: UnreadableReason): Dirent[] {
  let entries: Dirent[];
  try {
    entries = readdirSync(path, { withFileTypes: true });
  } catch (err) {
    return isAbsent(err) ? [] : fail(reason);
  }
  // Read on, such a name would look absent, and absent means empty.
  return entries.some((e) => e.name.includes(REPLACEMENT)) ? fail("path_not_utf8") : entries;
}

// --- What is in the copy --------------------------------------------------------------------------------------------

interface CopyWalk {
  /** Folders, relative to the copy, that hold a `.git` entry. The copy itself is not listed. */
  readonly gitEntries: { readonly rel: string; readonly isDir: boolean }[];
  /** Git directories of submodules, relative to the copy. */
  readonly modules: string[];
  indexLocks: number;
  tmpPacks: number;
  bytes: number;
  /** One value for name, inode, change time and size of every entry. A user can set none of the times it uses. */
  mark: string;
}

/** Submodules keep their git directory in `.git/modules`; those of a linked worktree in `.git/worktrees/<name>/modules`. */
const MODULE_DIR_RE = /(?:^|\/)(\.git\/(?:worktrees\/[^/]+\/)?modules\/.*)$/;

/** One pass over every entry, ignored folders included, because that is where linked worktrees usually live. */
function walkCopy(treeDir: string, deadline: number): CopyWalk {
  const out: CopyWalk = { gitEntries: [], modules: [], indexLocks: 0, tmpPacks: 0, bytes: 0, mark: "" };
  const base = latin(treeDir);
  const mark = createHash("sha256");
  const see = (rel: string, st: Stats): void => void mark.update(`${rel}\0${st.ino} ${st.ctimeMs} ${st.size}\n`, "latin1");
  see("", lstatAt(treeDir, "") ?? fail("files_unreadable"));
  let budget = WALK_ENTRY_CAP;
  /** `named`: below the `refs` or `logs` of a git directory, where the user's branch names make the folders. */
  const queue: { rel: string; inGit: boolean; objects: boolean; named: boolean }[] = [{ rel: "", inGit: false, objects: false, named: false }];
  for (let next = queue.pop(); next !== undefined; next = queue.pop()) {
    const { rel, inGit, objects, named } = next;
    if (Date.now() > deadline) fail("timed_out");
    // Branches named `HEAD` and `objects/x` give their folder the look of a git directory.
    const isModule = inGit && !objects && !named && MODULE_DIR_RE.test(rel);
    const isGitDir = (isModule || rel === ".git" || (inGit && rel.endsWith("/.git"))) && lstatAt(treeDir, `${rel}/HEAD`) !== null && lstatAt(treeDir, `${rel}/objects`)?.isDirectory() === true;
    if (isGitDir && isModule) out.modules.push(rel);
    let dir: ReturnType<typeof opendirSync>;
    try {
      dir = opendirSync(bytesOf(rel === "" ? base : `${base}/${rel}`), { encoding: "latin1" });
    } catch (err) {
      if (rel !== "" && isAbsent(err)) continue;
      return fail("files_unreadable");
    }
    try {
      for (let e = dir.readSync(); e !== null; e = dir.readSync()) {
        if (--budget < 0) fail("too_many_entries");
        const child = rel === "" ? e.name : `${rel}/${e.name}`;
        const st = lstatAt(treeDir, child);
        if (st === null) continue;
        out.bytes += st.blocks * 512;
        // Objects are only ever added, and git refreshes their times when it would write one again. What makes one count is a ref.
        const isObjects = objects || (isGitDir && e.name === "objects");
        if (!isObjects) see(child, st);
        // git opens these by name and would wait for a writer. Not every such case: the time limit ends the others.
        if (st.isFIFO() && (inGit || e.name === ".gitignore" || e.name === ".gitattributes")) fail("special_file");
        if (inGit) {
          if (e.name === "index.lock") out.indexLocks += 1;
          if (e.name.startsWith("tmp_pack_")) out.tmpPacks += 1;
        } else if (e.name === ".git" && rel !== "" && !(st.isFile() && st.size === 0)) {
          // An empty `.git` file is a leftover mount point; git treats the folder as an ordinary one, and so does this.
          out.gitEntries.push({ rel, isDir: st.isDirectory() });
        }
        if (st.isDirectory()) queue.push({ rel: child, inGit: inGit || e.name === ".git", objects: isObjects, named: named || (isGitDir && (e.name === "refs" || e.name === "logs")) });
      }
    } catch (err) {
      if (err instanceof WorktreeUnreadableError) throw err;
      return fail("files_unreadable");
    } finally {
      dir.closeSync();
    }
  }
  out.gitEntries.sort((a, b) => (a.rel < b.rel ? -1 : 1));
  out.modules.sort();
  out.mark = mark.digest("hex");
  return out;
}

/**
 * One value for name, inode, change time and size of every entry but git's objects: two equal ones mean that nothing in the copy
 * changed in between. Reads no file, runs no git, and throws when the copy cannot be walked by `deadline`.
 */
export const copyMark = (treeDir: string, deadline: number): string => walkCopy(treeDir, deadline).mark;

interface Checkout {
  readonly kind: SnapshotUnitKind;
  /** Relative to the copy; `null` when the folder is gone. */
  readonly work: string | null;
  /** Where this checkout keeps HEAD, its index and the state of an operation in progress. `null`: not a repository. */
  readonly adminDir: string | null;
}
interface Repo {
  readonly gitDir: string | null;
  readonly checkouts: Checkout[];
}
type Found = Repo | { readonly unreadable: UnreadableReason };
interface Discovery {
  readonly found: Found[];
  /** Folders, relative to the copy, that `found` answers for. */
  readonly answered: ReadonlySet<string>;
  readonly outsideWorktrees: number;
}

/** What git follows inside a git directory. A link there could lead into another workspace. */
const GIT_SUBDIRS = ["info", "logs", "modules", "rebase-apply", "rebase-merge", "refs", "sequencer", "worktrees"];
function assertPlainGitDir(dir: string): void {
  for (const n of GIT_SUBDIRS) if (lstatAt(dir, n)?.isSymbolicLink()) fail("git_dir_not_plain");
}

/** Whether `rel` is a folder of the copy, reached without a link, that holds anything. */
function isFilledFolder(treeDir: string, rel: string): boolean {
  let at = "";
  for (const part of rel.split("/")) {
    at = at === "" ? part : `${at}/${part}`;
    const st = lstatAt(treeDir, at);
    if (st === null) return false;
    if (part === ".." || part === "." || !st.isDirectory()) return fail("gitfile_unresolved");
  }
  return readdirSync(bytesOf(`${latin(treeDir)}/${rel}`)).length > 0;
}

/**
 * The repositories of a copy. A `.git` file is matched to a git directory inside this copy by the end of its path and by the
 * back-reference that git keeps there, never followed: the path is absolute, it is stale once a copy was moved, and it could
 * name another workspace.
 *
 * A linked worktree without such a file is looked up by the folder git recorded for it: read when the copy still has that folder,
 * its HEAD and index alone when the folder is gone, and counted in `outsideWorktrees` when the path is not one of this copy.
 */
function findRepos(treeDir: string, walk: CopyWalk): Discovery {
  const abs = (rel: string): string => (rel === "" ? treeDir : join(treeDir, utf8Of(rel)));
  const answered = new Set<string>();
  const found: Found[] = [];
  const gitfiles = new Map<string, string>();
  const nestedDirs: string[] = [];
  let outsideWorktrees = 0;

  const unreadable: Found[] = [];
  for (const e of walk.gitEntries) {
    if (!isUtf8(e.rel)) unreadable.push({ unreadable: "path_not_utf8" });
    else if (e.isDir) {
      let empty = false;
      try {
        empty = readdirSync(join(abs(e.rel), ".git")).length === 0;
      } catch {
        /* opened again below, where it fails with its reason */
      }
      if (empty) continue; // git takes the folder for an ordinary one
      nestedDirs.push(e.rel);
    } else {
      let body = ""; // a link, or anything else that is not a small plain file, matches nothing
      try {
        body = (readFileOf(join(abs(e.rel), ".git"), "gitfile_unresolved") ?? "").trim();
      } catch {
        /* unmatched below */
      }
      gitfiles.set(e.rel, body);
    }
    answered.add(e.rel);
  }

  const unmatched = new Set(gitfiles.keys());
  const claim = (pointerEnd: string, folderEnd?: string): string | null => {
    for (const rel of unmatched) {
      if (!gitfiles.get(rel)?.endsWith(pointerEnd)) continue;
      if (folderEnd !== undefined && !folderEnd.endsWith(`/${utf8Of(rel)}/.git`)) continue;
      unmatched.delete(rel);
      return rel;
    }
    return null;
  };
  /** Where this copy is, or was before it moved to another root or was set aside: only below a root does the id name the copy. */
  const id = basename(treeDir).split(".")[0];
  const homes = [treeDir, join(dirname(treeDir), id), ...APP_ROOTS.map((r) => join(r, id))];
  /** The recorded folder, relative to the copy; `null` when it lies elsewhere. */
  const recordedFolder = (adminDir: string, back: string): string | null => {
    if (back.includes(REPLACEMENT)) return fail("path_not_utf8");
    const folder = (isAbsolute(back) ? back : resolve(adminDir, back)).replace(/\/\.git$/, "");
    const home = homes.find((h) => folder.startsWith(`${h}/`));
    return home === undefined ? null : latin(folder.slice(home.length + 1));
  };
  const linkedFolder = (adminDir: string, name: string): string | null => {
    const back = (readFileOf(join(adminDir, "gitdir"), "git_dir_not_plain") ?? "").trim();
    const claimed = claim(`/worktrees/${name}`, back);
    if (claimed !== null) return claimed;
    const rel = recordedFolder(adminDir, back);
    if (rel === null) outsideWorktrees += 1;
    // A folder with its own `.git` entry now belongs to that one.
    if (rel === null || rel === "" || answered.has(rel) || !isFilledFolder(treeDir, rel)) return null;
    answered.add(rel);
    return rel;
  };
  const open = (kind: SnapshotUnitKind, work: string | null, gitDir: string): Found => {
    const st = lstatSync(gitDir);
    // `commondir` would send git to another repository; only a linked worktree's directory has one.
    if (!st.isDirectory() || lstatAt(gitDir, "commondir") !== null) return { unreadable: "git_dir_not_plain" };
    assertPlainGitDir(gitDir);
    const checkouts: Checkout[] = [{ kind, work, adminDir: gitDir }];
    for (const w of entriesOf(join(gitDir, "worktrees"), "git_dir_not_plain")) {
      if (!w.isDirectory()) return { unreadable: "git_dir_not_plain" };
      const adminDir = join(gitDir, "worktrees", w.name);
      assertPlainGitDir(adminDir);
      checkouts.push({ kind: "linked", work: linkedFolder(adminDir, w.name), adminDir });
    }
    return { gitDir, checkouts };
  };
  const guarded = (fn: () => Found): Found => {
    try {
      return fn();
    } catch (err) {
      return { unreadable: err instanceof WorktreeUnreadableError ? err.reason : "git_dir_not_plain" };
    }
  };

  if (lstatAt(treeDir, ".git") === null) found.push({ gitDir: null, checkouts: [{ kind: "main", work: "", adminDir: null }] });
  else found.push(guarded(() => open("main", "", join(treeDir, ".git"))));
  for (const rel of nestedDirs) found.push(guarded(() => open("nested", rel, join(abs(rel), ".git"))));
  for (const m of walk.modules) {
    if (isUtf8(m)) found.push(guarded(() => open("nested", claim(`/${utf8Of(MODULE_DIR_RE.exec(m)?.[1] ?? m)}`), abs(m))));
    else unreadable.push({ unreadable: "path_not_utf8" });
  }
  found.push(...unreadable);
  for (let i = 0; i < unmatched.size; i++) found.push({ unreadable: "gitfile_unresolved" });
  return { found, answered, outsideWorktrees };
}

// --- Refs, HEAD, operations in progress and reflogs, read without git ------------------------------------------------

interface Tip {
  readonly name: string;
  readonly sha: string;
  /** The tag objects between the ref and its commit, outermost first, when the store does not hold the tag. */
  readonly tags?: readonly { readonly sha: string; readonly raw: Buffer }[];
}

function walkFiles(dir: string, visit: (rel: string, path: string) => void, reason: UnreadableReason): void {
  let budget = OBJECT_WALK_ENTRY_CAP;
  const queue = [""];
  for (let rel = queue.pop(); rel !== undefined; rel = queue.pop()) {
    for (const e of entriesOf(join(dir, rel), reason)) {
      if (--budget < 0) fail("too_many_entries");
      const child = rel === "" ? e.name : `${rel}/${e.name}`;
      if (e.isDirectory()) queue.push(child);
      else if (e.isFile()) visit(child, join(dir, child));
      else fail(reason);
    }
  }
}

/**
 * Every ref under `<dir>/refs`, and in `packed-refs`. A symbolic one has the commit of its target, which may be in `shared`, the refs
 * of the main checkout by name: `refs/remotes/x` alone does not count as the user's work, a branch that points there does. A loose ref beats a
 * packed one, and is read first: `git pack-refs` in a live workspace moves refs from loose to packed, so the other order could miss one
 * in both places.
 */
function readRefs(dir: string, shared: ReadonlyMap<string, string> = new Map()): Tip[] {
  if (lstatAt(dir, "reftable") !== null) fail("refs_unreadable");
  const refs = new Map<string, string>();
  const aliases = new Map<string, string>();
  walkFiles(
    join(dir, "refs"),
    (rel, path) => {
      if (rel.endsWith(".lock")) return;
      const text = readFileOf(path, "refs_unreadable");
      if (text === null) return; // packed or deleted since the folder was listed
      const body = text.trim();
      if (body.startsWith("ref: ")) aliases.set(`refs/${rel}`, body.slice(5).trim());
      else if (HEX40.test(body)) refs.set(`refs/${rel}`, body);
      else fail("refs_unreadable");
    },
    "refs_unreadable",
  );
  for (const line of (readFileOf(join(dir, "packed-refs"), "refs_unreadable", PACKED_REFS_MAX_BYTES) ?? "").split("\n")) {
    if (line === "" || line.startsWith("#") || line.startsWith("^")) continue;
    if (line.includes(REPLACEMENT)) fail("path_not_utf8");
    const m = /^([0-9a-f]{40}) (refs\/.+)$/.exec(line);
    if (m === null) return fail("refs_unreadable");
    if (!refs.has(m[2]) && !aliases.has(m[2])) refs.set(m[2], m[1]);
  }
  for (const name of aliases.keys()) {
    let target = name;
    for (let hops = 0, next = aliases.get(name); next !== undefined && hops < 5; hops++, next = aliases.get(next)) target = next;
    const sha = refs.get(target) ?? shared.get(target);
    // A target that does not exist holds nothing. One outside `refs/`, a circle, or what is no ref name, is not read here.
    if (sha !== undefined) refs.set(name, sha);
    else if (!target.startsWith("refs/") || aliases.has(target) || /\s|\.\.|\/\/|\/$/.test(target)) fail("refs_unreadable");
  }
  return [...refs].map(([name, sha]) => ({ name, sha }));
}

type Head = { readonly sha: string | null; readonly branch: string | null };

function readHead(adminDir: string, refs: ReadonlyMap<string, string>): Head {
  const body = (readFileOf(join(adminDir, "HEAD"), "refs_unreadable") ?? "").trim();
  if (HEX40.test(body)) return { sha: body, branch: null };
  const m = /^ref: (refs\/.+)$/.exec(body);
  if (m === null) return fail("refs_unreadable");
  return { sha: refs.get(m[1]) ?? null, branch: m[1] };
}

const OPERATION_FILES = [
  "MERGE_HEAD",
  "MERGE_AUTOSTASH",
  "CHERRY_PICK_HEAD",
  "REVERT_HEAD",
  "REBASE_HEAD",
  "sequencer/head",
  "rebase-merge/orig-head",
  "rebase-merge/onto",
  "rebase-merge/autostash",
  "rebase-apply/orig-head",
  "rebase-apply/onto",
  "rebase-apply/autostash",
];

function readOperationTips(adminDir: string): Tip[] {
  const tips: Tip[] = [];
  for (const name of OPERATION_FILES) {
    for (const line of (readFileOf(join(adminDir, name), "refs_unreadable") ?? "").split("\n")) {
      const sha = line.trim();
      if (sha === "") continue;
      if (!HEX40.test(sha)) return fail("refs_unreadable");
      tips.push({ name, sha });
    }
  }
  return tips;
}

function reflogShas(path: string): string[] {
  const shas: string[] = [];
  for (const line of (readFileOf(path, "refs_unreadable", REFLOG_MAX_BYTES) ?? "").split("\n")) {
    const m = /^([0-9a-f]{40}) ([0-9a-f]{40}) /.exec(line);
    if (m) shas.push(m[1], m[2]);
    else if (line !== "") fail("refs_unreadable");
  }
  return shas;
}

/** `refs/stash` names only the newest entry; the older ones live in its reflog, newest last. */
function readStashTips(gitDir: string): Tip[] {
  const entries = reflogShas(join(gitDir, "logs/refs/stash")).filter((_, i) => i % 2 === 1);
  return entries.reverse().map((sha, i) => ({ name: `stash@{${i}}`, sha }));
}

// --- The server-owned git directory ----------------------------------------------------------------------------------

/** Runs git in a throwaway directory that borrows the objects of one repository of the copy. */
class SnapshotRepo {
  private indexes = 0;
  private constructor(
    readonly gitDir: string,
    private readonly deadline: number,
  ) {}

  static create(scratchDir: string, source: string | null, deadline: number): SnapshotRepo {
    let shallow: string | undefined;
    if (source !== null) {
      try {
        if (source.includes("\n")) fail("object_store_redirect");
        const objects = lstatSync(join(source, "objects"));
        if (!objects.isDirectory()) fail("object_store_redirect");
        assertObjectStorePlain(join(source, "objects"), OBJECT_WALK_ENTRY_CAP);
        if (lstatAt(source, "info/grafts") !== null) fail("object_store_redirect");
        shallow = readShallow(source);
      } catch (err) {
        if (err instanceof WorktreeUnreadableError) throw err;
        if (err instanceof IsolatedPushDirRefusal && err.reason === "object_store_too_large") fail("object_store_too_large");
        fail("object_store_redirect");
      }
    }
    const exclude = source === null ? null : readFileOf(join(source, "info/exclude"), "files_unreadable");
    let dir: string | undefined;
    try {
      dir = mkdtempSync(join(scratchDir, "snapshot-"));
      for (const d of ["objects/info", "objects/pack", "refs/heads", "info"]) mkdirSync(join(dir, d), { recursive: true });
      const files: [string, string | null | undefined][] = [
        ["HEAD", "ref: refs/heads/none\n"],
        ["config", CONFIG],
        ["info/attributes", ATTRIBUTES],
        ["info/exclude", exclude],
        ["shallow", shallow],
        ["objects/info/alternates", source === null ? null : `${join(source, "objects")}\n`],
      ];
      for (const [name, body] of files) if (body !== null && body !== undefined) writeFileSync(join(dir, name), body, { mode: 0o600 });
      return new SnapshotRepo(dir, deadline);
    } catch {
      if (dir !== undefined) rmSync(dir, { recursive: true, force: true });
      return fail("scratch_failed");
    }
  }

  dispose(): void {
    rmSync(this.gitDir, { recursive: true, force: true });
  }

  newIndexPath(): string {
    return join(this.gitDir, `index-${this.indexes++}`);
  }

  async git(
    args: readonly string[],
    opts: { input?: Buffer | string; workTree?: string; indexFile?: string; reason?: UnreadableReason } = {},
  ): Promise<Buffer> {
    const env = buildSnapshotGitEnv({ gitDir: this.gitDir, workTree: opts.workTree, indexFile: opts.indexFile });
    const timeout = this.deadline - Date.now();
    if (timeout <= 0) fail("timed_out");
    return await new Promise<Buffer>((resolve, reject) => {
      const child = execFile(
        "git",
        [...HARDENED_GIT_ARGS, ...args],
        { cwd: this.gitDir, env, timeout, killSignal: "SIGKILL", encoding: "buffer", maxBuffer: GIT_MAX_BUFFER },
        // git's own text can name a file, so only the closed reason leaves this function.
        (err, stdout) => {
          if (err) reject(new WorktreeUnreadableError(Date.now() >= this.deadline ? "timed_out" : (opts.reason ?? "git_failed")));
          else resolve(stdout);
        },
      );
      child.stdin?.on("error", () => {}); // a child that exits early closes the pipe; its exit status is what counts
      child.stdin?.end(opts.input ?? "");
    });
  }

  /** The commit each sha leads to; `null` when the object is absent or is not a commit. */
  async commitsOf(shas: readonly string[]): Promise<Map<string, string | null>> {
    const list = [...new Set(shas)];
    const out = new Map<string, string | null>();
    if (list.length === 0) return out;
    const text = (await this.git(["cat-file", "--batch-check=%(objectname)"], { input: list.map((s) => `${s}^{commit}\n`).join("") })).toString("latin1");
    const lines = text.split("\n").filter(Boolean);
    if (lines.length !== list.length) return fail("git_failed");
    list.forEach((s, i) => out.set(s, HEX40.test(lines[i]) ? lines[i] : null));
    return out;
  }

  /**
   * Each tag object with every tag it points to, before the commit. Read level by level, sizes first. `shas` has one entry per ref: the
   * snapshot's message repeats a tag for each ref that leads to it, so the limit is for that sum and not for the objects alone.
   */
  async tagChains(shas: readonly string[]): Promise<Map<string, NonNullable<Tip["tags"]>>> {
    const objects = new Map<string, { sha: string; raw: Buffer; inner: string | null }>();
    let bytes = 0;
    for (let level = [...new Set(shas)]; level.length > 0; ) {
      const input = level.map((s) => `${s}\n`).join("");
      const sizes = (await this.git(["cat-file", "--batch-check=%(objecttype) %(objectsize)"], { input })).toString("latin1").split("\n");
      for (let i = 0; i < level.length; i++) {
        const size = /^tag ([0-9]+)$/.exec(sizes[i])?.[1];
        if (size === undefined) return fail("object_missing");
        if ((bytes += Number(size)) > TAGS_MAX_BYTES) fail("tag_too_large");
      }
      const out = await this.git(["cat-file", "--batch"], { input });
      let at = 0;
      for (const sha of level) {
        const line = out.subarray(at, out.indexOf(10, at)).toString("latin1");
        const size = /^[0-9a-f]{40} tag ([0-9]+)$/.exec(line)?.[1];
        if (size === undefined) return fail("object_missing");
        const start = at + line.length + 1;
        const raw = out.subarray(start, start + Number(size));
        const m = /^object ([0-9a-f]{40})\ntype ([a-z]+)\n/.exec(raw.toString("latin1"));
        if (m === null) return fail("object_missing");
        objects.set(sha, { sha, raw, inner: m[2] === "tag" ? m[1] : null });
        at = start + raw.length + 1;
      }
      level = [...new Set([...objects.values()].flatMap((o) => (o.inner !== null && !objects.has(o.inner) ? [o.inner] : [])))];
    }
    const chains = new Map<string, { sha: string; raw: Buffer }[]>();
    let repeated = 0;
    for (const sha of shas) {
      const chain: { sha: string; raw: Buffer }[] = [];
      for (let o = objects.get(sha); o !== undefined; o = o.inner === null ? undefined : objects.get(o.inner)) {
        if ((repeated += o.raw.length) > TAGS_MAX_BYTES) fail("tag_too_large");
        chain.push(o);
      }
      chains.set(sha, chain);
    }
    return chains;
  }

  /** The commits reachable from `from` and not from `not`. */
  async commitsBeyond(from: readonly string[], not: readonly string[]): Promise<Set<string>> {
    if (from.length === 0) return new Set();
    const input = [...from, ...not.map((s) => `^${s}`), ""].join("\n");
    return new Set((await this.git(["rev-list", "--stdin"], { input })).toString("latin1").split("\n").filter(Boolean));
  }

  async writeCommit(tree: string, parents: readonly string[], message: string, store: boolean): Promise<string> {
    const body = Buffer.from(
      [`tree ${tree}`, ...parents.map((p) => `parent ${p}`), `author ${IDENTITY}`, `committer ${IDENTITY}`, "", message].join("\n"),
      "utf8",
    );
    if (store) await this.git(["hash-object", "-w", "-t", "commit", "--stdin"], { input: body });
    return gitObjectId("commit", body);
  }
}

// --- One checkout ----------------------------------------------------------------------------------------------------

interface IndexEntry {
  readonly mode: string;
  readonly sha: string;
  readonly stage: number;
  readonly path: string;
  readonly skipWorktree: boolean;
}
const nulList = (b: Buffer): string[] => b.toString("latin1").split("\0").filter((p) => p !== "");
const nulInput = (items: readonly string[]): Buffer => bytesOf(items.map((i) => `${i}\0`).join(""));

async function readIndex(repo: SnapshotRepo, adminDir: string): Promise<{ file: string; entries: IndexEntry[] }> {
  const file = repo.newIndexPath();
  const source = join(adminDir, "index");
  const st = lstatAt(adminDir, "index");
  if (st === null) await repo.git(["read-tree", "--empty"], { indexFile: file });
  else {
    if (!st.isFile() || st.size > INDEX_MAX_BYTES) fail("index_unreadable");
    try {
      copyFileSync(source, file, constants.COPYFILE_EXCL);
    } catch {
      fail("index_unreadable");
    }
  }
  const entries = nulList(await repo.git(["ls-files", "-t", "--stage", "-z"], { indexFile: file, reason: "index_unreadable" })).map((line) => {
    const m = /^(\S) ([0-7]{6}) ([0-9a-f]{40}) ([0-3])\t([\s\S]+)$/.exec(line);
    if (m === null) return fail("index_unreadable");
    return { skipWorktree: m[1] === "S", mode: m[2], sha: m[3], stage: Number(m[4]), path: m[5] };
  });
  return { file, entries };
}

/** The files of `rebase-apply` as index rows, or none. Unlike a rebase's, the patches of a stopped `git am` are in no commit. */
async function operationRows(repo: SnapshotRepo, adminDir: string, store: boolean): Promise<string[]> {
  const files: { rel: string; body: Buffer }[] = [];
  let bytes = 0;
  walkFiles(
    join(adminDir, "rebase-apply"),
    (rel, path) => {
      const body = readPlainFile(path, OPERATION_MAX_BYTES - bytes, "operation_unreadable");
      bytes += body.length;
      files.push({ rel, body });
    },
    "operation_unreadable",
  );
  const rows: string[] = [];
  for (const { rel, body } of files) {
    if (store) await repo.git(["hash-object", "-w", "-t", "blob", "--no-filters", "--stdin"], { input: body });
    rows.push(`100644 ${gitObjectId("blob", body)}\t${OPERATION_DIR}/rebase-apply/${latin(rel)}`);
  }
  return rows;
}

/** The index as a tree. git cannot write one with unmerged paths, so every stage of those is kept under its own name. */
async function writeIndexTree(repo: SnapshotRepo, index: { file: string; entries: IndexEntry[] }, adminDir: string, store: boolean): Promise<string> {
  let file = index.file;
  if (index.entries.some((e) => e.stage > 0)) {
    file = repo.newIndexPath();
    const rows: string[] = [];
    const chosen = new Map<string, IndexEntry>();
    for (const e of index.entries) {
      if (e.stage > 0) rows.push(`${e.mode} ${e.sha}\t${UNMERGED_DIR}/${e.stage}/${e.path}`);
      const best = chosen.get(e.path);
      if (best === undefined || best.stage === 1 || (best.stage === 3 && e.stage === 2)) chosen.set(e.path, e);
    }
    for (const e of chosen.values()) rows.push(`${e.mode} ${e.sha}\t${e.path}`);
    await repo.git(["update-index", "-z", "--index-info"], { indexFile: file, input: nulInput(rows), reason: "index_unreadable" });
  }
  const writeTree = async (...args: string[]): Promise<string> =>
    (await repo.git(["write-tree", ...args], { indexFile: file, reason: "index_unreadable" })).toString("latin1").trim();
  const tree = await writeTree(); // fails when a staged object is missing
  const operation = await operationRows(repo, adminDir, store);
  if (operation.length === 0) return tree;
  await repo.git(["update-index", "-z", "--index-info"], { indexFile: file, input: nulInput(operation), reason: "operation_unreadable" });
  return await writeTree(...(store ? [] : ["--missing-ok"]));
}

/** The files on disk as a tree, read against HEAD and the index but trusting neither's idea of what changed. */
async function writeDiskTree(
  repo: SnapshotRepo,
  workTree: string,
  headTree: string,
  entries: readonly IndexEntry[],
  store: boolean,
  answers: (rel: string) => boolean,
): Promise<string> {
  const indexFile = repo.newIndexPath();
  const onDisk = { workTree, indexFile, reason: "files_unreadable" } as const;
  await repo.git(["read-tree", headTree], { indexFile, reason: "object_missing" });
  const staged = new Map(entries.map((e) => [e.path, e]));
  const tracked = new Map<string, string>();
  for (const line of nulList(await repo.git(["ls-files", "--stage", "-z"], { indexFile }))) {
    tracked.set(line.slice(line.indexOf("\t") + 1), line.slice(0, 6));
  }
  for (const e of entries) tracked.set(e.path, e.mode);

  const parents = new Map<string, boolean>();
  /** False when a parent folder is gone or became a link: whatever is behind it is not this tree's file. */
  const parentIsDir = (path: string): boolean => {
    const slash = path.lastIndexOf("/");
    if (slash === -1) return true;
    const dir = path.slice(0, slash);
    let ok = parents.get(dir);
    if (ok === undefined) {
      ok = parentIsDir(dir) && lstatAt(workTree, dir)?.isDirectory() === true;
      parents.set(dir, ok);
    }
    return ok;
  };
  /** git never looks inside a submodule folder. With no repository of its own to read, its files belong to this tree. */
  const keepsGitlink = (path: string): boolean =>
    answers(path) || readdirSync(bytesOf(`${latin(workTree)}/${path}`), { encoding: "latin1" }).every((n) => n === ".git");
  const kept: string[] = [];
  const add: string[] = [];
  try {
    for (const [path, mode] of tracked) {
      const st = parentIsDir(path) ? lstatAt(workTree, path) : null;
      const e = staged.get(path);
      if (st !== null && (st.isFile() || st.isSymbolicLink())) add.push(path);
      else if (e !== undefined && ((st === null && e.skipWorktree) || (mode === GITLINK && st?.isDirectory() && keepsGitlink(path)))) kept.push(`${e.mode} ${e.sha}\t${path}`);
    }
  } catch {
    fail("files_unreadable");
  }
  const update = ["update-index", "--add", "--replace", "--remove", ...(store ? [] : ["--info-only"]), "-z", "--stdin"];
  // No row of HEAD stays: git passes over a file it finds unsafe, and the old row would then stand for it.
  await repo.git(["read-tree", "--empty"], { indexFile });
  await repo.git(["update-index", "-z", "--index-info"], { ...onDisk, input: nulInput(kept) });
  await repo.git(update, { ...onDisk, input: nulInput(add) });
  const others: string[] = [];
  for (const p of nulList(await repo.git(["ls-files", "-z", "--others", "--exclude-standard"], onDisk))) {
    // A name that ends in a slash is another repository, which has its own snapshot.
    if (!p.endsWith("/")) others.push(p);
    else if (!answers(p.slice(0, -1))) fail("files_unreadable");
  }
  await repo.git(update, { ...onDisk, input: nulInput(others) });
  // git skips a path it finds unsafe, such as `.GIT/x`, and still exits 0.
  const added = new Set(nulList(await repo.git(["ls-files", "-z"], onDisk)));
  for (const p of [...add, ...others]) {
    if (added.has(p)) continue;
    const st = lstatAt(workTree, p);
    if (st?.isFile() || st?.isSymbolicLink()) fail("files_unreadable");
  }
  return (await repo.git(["write-tree", ...(store ? [] : ["--missing-ok"])], onDisk)).toString("latin1").trim();
}

async function snapshotCheckout(
  repo: SnapshotRepo,
  c: Checkout,
  workTree: string | null,
  head: Head,
  unsavedTips: readonly Tip[],
  answered: ReadonlySet<string>,
  publish: SnapshotOptions["publish"],
): Promise<SnapshotUnit & { readonly changedFiles?: boolean }> {
  const store = publish !== undefined;
  let headSha = head.sha;
  if (headSha === null) {
    if (store) await repo.git(["hash-object", "-w", "-t", "tree", "--stdin"]);
    headSha = await repo.writeCommit(EMPTY_TREE, [], "soleur: no commit yet\n", store);
  }
  const headTree =
    head.sha === null ? EMPTY_TREE : (await repo.git(["rev-parse", "--verify", `${head.sha}^{tree}`], { reason: "object_missing" })).toString("latin1").trim();
  const index = c.adminDir === null ? { file: "", entries: [] } : await readIndex(repo, c.adminDir);
  const indexTree = c.adminDir === null ? EMPTY_TREE : await writeIndexTree(repo, index, c.adminDir, store);
  const answers = (rel: string): boolean => answered.has(c.work ? `${c.work}/${rel}` : rel);
  const diskTree = workTree === null ? indexTree : await writeDiskTree(repo, workTree, headTree, index.entries, store, answers);
  if (diskTree === headTree && indexTree === headTree && unsavedTips.length === 0) return { kind: c.kind, state: "clean" };

  const indexCommit = await repo.writeCommit(indexTree, [headSha], "soleur: index\n", store);
  const parents = [...new Set([headSha, indexCommit, ...unsavedTips.map((t) => t.sha)])];
  const message = [
    "soleur: unsaved work",
    "",
    "Format: 1",
    `Kind: ${c.kind}`,
    `Path: ${JSON.stringify(utf8Of(c.work ?? ""))}`,
    `Head: ${head.branch ?? "detached"}`,
    ...unsavedTips.map((t) => `Tip: ${t.sha} ${t.name}`),
    ...unsavedTips.flatMap((t) => (t.tags ?? []).map((g) => `Tag: ${g.sha} ${t.name} ${g.raw.toString("base64")}`)),
    "",
  ].join("\n");
  const sha = await repo.writeCommit(diskTree, parents, message, store);
  if (publish) await publish(sha, repo.gitDir);
  return { kind: c.kind, state: "unsaved", sha, changedFiles: diskTree !== headTree || indexTree !== headTree };
}

// --- The whole copy --------------------------------------------------------------------------------------------------

const byNameAndSha = (a: Tip, b: Tip): number =>
  a.name < b.name ? -1 : a.name > b.name ? 1 : a.sha < b.sha ? -1 : a.sha > b.sha ? 1 : 0;

/** Ignored files and folders, less the folders that hold nothing but other checkouts. */
async function countIgnored(repo: SnapshotRepo, treeDir: string, workTree: string, work: string, checkouts: ReadonlySet<string>): Promise<number> {
  const indexFile = repo.newIndexPath();
  await repo.git(["read-tree", "--empty"], { indexFile });
  const list = nulList(
    await repo.git(["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory"], { workTree, indexFile, reason: "files_unreadable" }),
  );
  return list.filter((p) => {
    if (!p.endsWith("/")) return true;
    const rel = `${work === "" ? "" : `${work}/`}${p.slice(0, -1)}`;
    if (checkouts.has(rel)) return false;
    const children = readdirSync(bytesOf(`${latin(treeDir)}/${rel}`), { encoding: "latin1" });
    return children.length === 0 || !children.every((n) => checkouts.has(`${rel}/${n}`));
  }).length;
}

/**
 * @throws {WorktreeUnreadableError} when the copy as a whole cannot be read, and any error of the file system outside a repository.
 * A repository that cannot be read is a unit with `state: "unreadable"` instead, so the others are still reported.
 */
export async function snapshotWorkspace(opts: SnapshotOptions): Promise<WorkspaceSnapshot> {
  const { treeDir, scratchDir, publish } = opts;
  const deadline = Date.now() + (opts.timeoutMs ?? WORKSPACE_TIMEOUT_MS);
  const walk = walkCopy(treeDir, deadline);
  const units: SnapshotUnit[] = [];
  let reflogOnlyCommits = 0;
  let ignoredEntries = 0;
  let edits = false;
  const { found, answered, outsideWorktrees } = findRepos(treeDir, walk);

  for (const r of found) {
    if ("unreadable" in r) {
      units.push({ kind: units.length === 0 ? "main" : "nested", state: "unreadable", reason: r.unreadable });
      continue;
    }
    let repo: SnapshotRepo | undefined;
    const done = units.length;
    try {
      repo = SnapshotRepo.create(scratchDir, r.gitDir, deadline);
      const refs = r.gitDir === null ? [] : readRefs(r.gitDir);
      const byName = new Map(refs.map((t) => [t.name, t.sha]));
      const stash = r.gitDir === null ? [] : readStashTips(r.gitDir);
      // The store holds the workspace's own repository only; nothing in it speaks for a nested one.
      const savedRaw = r.checkouts[0].kind === "main" ? opts.savedTips : [];
      const saved = [...(await repo.commitsOf(savedRaw)).values()].filter((s) => s !== null);

      const perCheckout = r.checkouts.map((c) => {
        if (c.adminDir === null) return { c, head: { sha: null, branch: null }, tips: [] as Tip[] };
        const own = c.kind === "linked" ? readRefs(c.adminDir, byName) : [...refs.filter((t) => !t.name.startsWith("refs/remotes/") && (t.name !== "refs/stash" || stash[0]?.sha !== t.sha)), ...stash];
        const head = readHead(c.adminDir, byName);
        // HEAD can also name a ref that is not a branch, such as refs/remotes/x, whose commits are no tip of their own.
        const detached = head.sha !== null && !head.branch?.startsWith("refs/heads/") ? [{ name: "HEAD", sha: head.sha }] : [];
        return { c, head, tips: [...own, ...detached, ...readOperationTips(c.adminDir)] };
      });
      const all = perCheckout.flatMap((p) => p.tips);
      const heads = perCheckout.flatMap((p) => (p.head.sha === null ? [] : [p.head.sha]));
      const commits = await repo.commitsOf([...all.map((t) => t.sha), ...heads]);
      const savedShas = new Set(savedRaw);
      const known = [...commits.values()].filter((s) => s !== null);
      const beyond = await repo.commitsBeyond(known, saved);
      const isUnsavedTag = (sha: string): boolean => (commits.get(sha) ?? sha) !== sha && !savedShas.has(sha);
      const origin = [...(await repo.commitsOf(refs.filter((t) => t.name.startsWith("refs/remotes/origin/")).map((t) => t.sha))).values()].filter((s) => s !== null);
      const own = beyond.size === 0 ? beyond : await repo.commitsBeyond(known, [...saved, ...origin]);
      const chains = await repo.tagChains(all.map((t) => t.sha).filter(isUnsavedTag));

      for (const { c, head, tips } of perCheckout) {
        const unsaved: Tip[] = [];
        for (const t of tips) {
          const commit = commits.get(t.sha) ?? null;
          if (commit !== null) {
            const tags = chains.get(t.sha);
            if (tags !== undefined || beyond.has(commit)) unsaved.push({ name: t.name, sha: commit, tags });
          } else if (!savedShas.has(t.sha)) fail(t.name.startsWith("refs/tags/") && (await objectExists(repo, t.sha)) ? "tag_not_a_commit" : "object_missing");
        }
        if (head.sha !== null && (commits.get(head.sha) ?? null) !== head.sha) fail("object_missing");
        const work = c.work === null ? null : c.work === "" ? treeDir : join(treeDir, utf8Of(c.work));
        const { changedFiles, ...unit } = await snapshotCheckout(repo, c, work, head, unsaved.sort(byNameAndSha), answered, publish);
        units.push(unit);
        edits ||= changedFiles === true || unsaved.some((t) => own.has(t.sha));
        if (work !== null) ignoredEntries += await countIgnored(repo, treeDir, work, c.work ?? "", answered);
      }
      if (r.gitDir !== null) reflogOnlyCommits += await countReflogOnly(repo, r.gitDir, [...known, ...saved], refs);
    } catch (err) {
      // One unreadable checkout makes its whole repository unreadable: its tips cannot be told apart from saved ones.
      const reason = err instanceof WorktreeUnreadableError ? err.reason : "git_failed";
      units.length = done;
      for (const c of r.checkouts) units.push({ kind: c.kind, state: "unreadable", reason });
    } finally {
      repo?.dispose();
    }
  }
  const { indexLocks, tmpPacks, bytes, mark } = walk;
  // Everything was read between the two walks, so an entry that is the same in both was the same for every read: a stash that was
  // popped again, a staged edit that was undone, or a file that went to a checkout read earlier, is noticed.
  const changedWhileRead = units.every((u) => u.state !== "unreadable") && walkCopy(treeDir, deadline).mark !== mark;
  return { units, reflogOnlyCommits, ignoredEntries, outsideWorktrees, indexLocks, tmpPacks, bytes, changedWhileRead, edits, mark };
}

async function objectExists(repo: SnapshotRepo, sha: string): Promise<boolean> {
  const out = (await repo.git(["cat-file", "--batch-check=%(objecttype)"], { input: `${sha}\n` })).toString("latin1").trim();
  return !out.endsWith(" missing");
}

async function countReflogOnly(repo: SnapshotRepo, gitDir: string, reachable: readonly string[], refs: readonly Tip[]): Promise<number> {
  const shas = new Set<string>();
  const collect = (dir: string): void =>
    walkFiles(
      join(dir, "logs"),
      (rel, path) => {
        if (rel !== "refs/stash") for (const s of reflogShas(path)) shas.add(s);
      },
      "refs_unreadable",
    );
  collect(gitDir);
  for (const w of entriesOf(join(gitDir, "worktrees"), "refs_unreadable")) collect(join(gitDir, "worktrees", w.name));
  shas.delete("0".repeat(40));
  const live = (m: Map<string, string | null>): string[] => [...m.values()].filter((s): s is string => s !== null);
  const remotes = live(await repo.commitsOf(refs.filter((r) => r.name.startsWith("refs/remotes/")).map((r) => r.sha)));
  return (await repo.commitsBeyond(live(await repo.commitsOf([...shas])), [...reachable, ...remotes])).size;
}
