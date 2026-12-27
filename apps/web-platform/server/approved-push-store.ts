/**
 * The private store an approved push runs from (#14597, ADR-309 9b): a git directory the server owns, that holds everything the
 * approved commit refers to and reads objects from nowhere else.
 *
 * Two directories under `<WORKTREE_ROOT>/.soleur-push/run-<workspace>-<run>/`:
 *   - `stage.git` gets the bytes of the workspace's object store (`approved-push-copy.ts`). They are not trusted.
 *   - `push.git` gets what `pack-objects` reads from there for the approved commit, through `index-pack`, which names each object
 *     by the hash of its content. The last checks run here, on the bytes that will be pushed.
 * The handle is made after those checks and `stage.git` is gone before the handle is returned.
 *
 * Every git child here is token-free, runs under a memory limit, gets no `TMPDIR` and no workspace path, and is killed when the run
 * ends or its deadline passes. The caller removes the run directory (`removeApprovedPushRunDir`), whatever this module returns.
 *
 * Errors are `ApprovedPushRefusal` with a closed reason, or what ended the run; no message carries a path.
 */
import type { ChildProcess, SpawnOptions } from "node:child_process";
import { lstatSync, mkdirSync, rmSync, statfsSync, writeFileSync } from "node:fs";
import { basename, join } from "node:path";

import { HEX40 } from "./approval/workspace-head";
import { copyWorkspaceObjects, openWorkspaceStore, type BeforeOpen, type CopyUse } from "./approved-push-copy";
import {
  APPROVED_PUSH_LIMITS,
  ApprovedPushRefusal,
  promisedApprovedPushBytes,
  type ApprovedPushRun,
} from "./approved-push-runs";
import { removeTree } from "./approved-push-remove";
import { errnoCode } from "./errno-code";
import { agentWritableRoots, envPathsAreSafe } from "./git-env-paths";
import {
  HARDENED_GIT_ARGS,
  SEALED_PUSH_STORE_BRAND,
  approvedPushRoot,
  approvedPushRunName,
  buildPreparationGitEnv,
  isSafeGitPath,
  type SealedPushStore,
} from "./git-hardened-env";
import { CHOOM_BIN, PRLIMIT_BIN } from "./prlimit-bin";

type Spawn = (command: string, args: readonly string[], options: SpawnOptions) => ChildProcess;

/** Test seams; production callers pass nothing. */
export interface PrepareOverrides {
  readonly limits?: Partial<Record<"maxBytes" | "maxEntries" | "maxObjects" | "childDataBytes", number>>;
  /** Free bytes of the filesystem that holds the given directory. */
  readonly freeBytes?: (dir: string) => number;
  readonly spawn?: Spawn;
  readonly beforeOpen?: BeforeOpen;
}

/**
 * The server-written `config` of both directories: no remotes, no hooks, no acceleration files, one thread, and large files are
 * streamed instead of held in memory (`bigFileThreshold`).
 */
const STORE_CONFIG = [
  "[core]",
  "\trepositoryformatversion = 0",
  "\tbare = true",
  "\tcommitGraph = false",
  "\tmultiPackIndex = false",
  "\tbigFileThreshold = 32m",
  "[pack]",
  "\tuseBitmaps = false",
  "\treadReverseIndex = false",
  "\tthreads = 1",
  "[gc]",
  "\tauto = 0",
  "",
].join("\n");

/** A failure of the server's own files: out of space, or `setup_failed` with the errno. */
function setupRefusal(err: unknown): ApprovedPushRefusal {
  if (err instanceof ApprovedPushRefusal) return err;
  const code = errnoCode(err) ?? "unknown";
  return new ApprovedPushRefusal(code === "ENOSPC" || code === "EDQUOT" ? "disk_reserve" : "setup_failed", code);
}

/** Creates `.soleur-push` when it is missing (never its parent) and insists on a real, private directory of this process's user. */
function ensurePrivateRoot(root: string): void {
  try {
    mkdirSync(root, { mode: 0o700 });
  } catch (err) {
    if (errnoCode(err) !== "EEXIST") throw err;
  }
  const st = lstatSync(root);
  if (!st.isDirectory() || st.uid !== process.getuid?.() || (st.mode & 0o777) !== 0o700) {
    throw new ApprovedPushRefusal("setup_failed", "root_not_private");
  }
}

function createGitDir(dir: string, shallow: readonly string[] | undefined): void {
  mkdirSync(dir, { mode: 0o700 });
  for (const sub of ["objects", "objects/pack", "objects/info", "refs", "refs/heads", "refs/tags"]) {
    mkdirSync(join(dir, sub), { mode: 0o700 });
  }
  writeFileSync(join(dir, "HEAD"), "ref: refs/heads/main\n", { mode: 0o600 });
  writeFileSync(join(dir, "config"), STORE_CONFIG, { mode: 0o600 });
  writeShallow(dir, shallow);
}

function writeShallow(dir: string, lines: readonly string[] | undefined): void {
  const path = join(dir, "shallow");
  if (lines === undefined || lines.length === 0) rmSync(path, { force: true });
  else writeFileSync(path, `${lines.join("\n")}\n`, { mode: 0o600 });
}

/** How a child ended: its exit code, its signal, or that it could not be started. Closed words for the event. */
type Ending = { readonly ok: true } | { readonly ok: false; readonly code?: number; readonly word: string };

interface GitChild {
  readonly process: ChildProcess;
  /** Never rejects. Settles on `close` (or when the child cannot start), so all of its output has been read by then. */
  readonly ended: Promise<Ending>;
}

/** Runs token-free git commands in the two directories of one run. Every command gets the memory limit, and goes before the server when memory runs out. */
class PreparationGit {
  constructor(
    private readonly run: ApprovedPushRun,
    private readonly spawn: Spawn,
    private readonly dataBytes: number,
  ) {}

  start(gitDir: string, args: readonly string[]): GitChild {
    this.run.signal.throwIfAborted();
    const child = this.spawn(CHOOM_BIN, ["-n", "1000", "--", PRLIMIT_BIN, `--data=${this.dataBytes}`, "git", ...HARDENED_GIT_ARGS, ...args], {
      cwd: gitDir,
      env: buildPreparationGitEnv(gitDir),
      stdio: ["pipe", "pipe", "ignore"],
    });
    // A child that dies early breaks the pipes on this side; its own ending says what happened.
    child.stdin?.on("error", () => {});
    child.stdout?.on("error", () => {});
    const ended = new Promise<Ending>((resolve) => {
      child.on("error", () => resolve({ ok: false, word: "spawn" }));
      child.on("close", (code, signal) => {
        if (code === 0) resolve({ ok: true });
        else if (code !== null) resolve({ ok: false, code, word: String(code) });
        else resolve({ ok: false, word: signal ?? "unknown" });
      });
    });
    return { process: child, ended };
  }

  /**
   * Waits for all children. When the first one fails, or the run ends or runs out of time, the others get SIGKILL and at most two
   * more seconds. Returns the index and ending of the first failure; throws what ended the run.
   */
  async settle(children: readonly GitChild[]): Promise<{ readonly index: number; readonly ending: Ending } | undefined> {
    const { signal } = this.run;
    let onAbort: (() => void) | undefined;
    const aborted = new Promise<"aborted">((resolve) => {
      onAbort = () => {
        for (const c of children) c.process.kill("SIGKILL");
        resolve("aborted");
      };
      if (signal.aborted) onAbort();
      else signal.addEventListener("abort", onAbort, { once: true });
    });
    const allEnded = Promise.all(children.map((c) => c.ended));
    // Settles on the first failure, or when all have ended well: a failure is always resolved before "all have ended".
    const outcome = new Promise<{ readonly index: number; readonly ending: Ending } | undefined>((resolve) => {
      const seen = children.map(async (c, index) => {
        const ending = await c.ended;
        if (!ending.ok) resolve({ index, ending });
      });
      void Promise.all(seen).then(() => resolve(undefined));
    });
    try {
      const first = await Promise.race([outcome, aborted]);
      if (first === undefined) return undefined;
      if (first !== "aborted") for (const c of children) c.process.kill("SIGKILL");
      await this.atMost(allEnded);
      if (first === "aborted" || signal.aborted) throw this.run.failure(undefined);
      return first;
    } finally {
      if (onAbort) signal.removeEventListener("abort", onAbort);
    }
  }

  private async atMost(p: Promise<unknown>): Promise<void> {
    let timer: ReturnType<typeof setTimeout> | undefined;
    await Promise.race([p, new Promise<void>((r) => (timer = setTimeout(r, APPROVED_PUSH_LIMITS.killWaitMs)))]);
    clearTimeout(timer);
  }

  /** One command with a small, bounded stdout. */
  async read(gitDir: string, args: readonly string[], input = ""): Promise<{ readonly ending: Ending; readonly stdout: string }> {
    const child = this.start(gitDir, args);
    const chunks: Buffer[] = [];
    let size = 0;
    child.process.stdout?.on("data", (d: Buffer) => {
      size += d.length;
      if (size <= READ_MAX_BYTES) chunks.push(d);
      else child.process.kill("SIGKILL");
    });
    child.process.stdin?.end(input);
    const failed = await this.settle([child]);
    return { ending: failed?.ending ?? { ok: true }, stdout: Buffer.concat(chunks).toString("utf8") };
  }
}
/** `cat-file --batch-check` answers each of at most 1600 `shallow` lines with about 60 bytes. */
const READ_MAX_BYTES = 1024 * 1024;

/**
 * Refuses when the launcher could not start git: `choom` and `prlimit` exit 126 or 127 when they cannot run the next program. Git itself
 * never ends so here, so this is a problem of the server and says nothing about the content.
 */
function assertLauncherRan({ code, word }: Extract<Ending, { ok: false }>): void {
  if (word === "spawn" || code === 126 || code === 127) throw new ApprovedPushRefusal("setup_failed", `launcher:${word}`);
}

/**
 * `rev-parse --verify --quiet <sha>^{commit}`. Exit 1 is git's answer for "no such commit"; `^{commit}` also accepts a tag object, so the
 * printed sha must be the approved one. Any other ending says nothing about the commit. This is the first child of a run, so a launcher
 * that fails shows here. `choom` and `prlimit` exit 1 when they fail themselves; a command that needs no object then tells them apart
 * from git.
 */
async function assertCommit(git: PreparationGit, gitDir: string, sha: string): Promise<void> {
  const r = await git.read(gitDir, ["rev-parse", "--verify", "--quiet", `${sha}^{commit}`]);
  if (r.ending.ok && r.stdout.trim() === sha) return;
  if (!r.ending.ok) {
    assertLauncherRan(r.ending);
    if (r.ending.code === 1) {
      const { ending } = await git.read(gitDir, ["cat-file", "--batch-check"]);
      if (!ending.ok) throw new ApprovedPushRefusal("setup_failed", `launcher:${ending.word}`);
    }
  }
  if (r.ending.ok || r.ending.code === 1) throw new ApprovedPushRefusal("commit_absent");
  throw new ApprovedPushRefusal("object_import_failed", `commit:${r.ending.word}`);
}

/** Refuses unless everything `sha` refers to is in `gitDir`. Only the exit code is used; the detail names the directory (`stage` or `push`). */
async function assertComplete(git: PreparationGit, gitDir: string, sha: string): Promise<void> {
  const { ending } = await git.read(gitDir, ["rev-list", "--objects", "--quiet", sha]);
  if (ending.ok) return;
  assertLauncherRan(ending);
  if (ending.code === undefined) throw new ApprovedPushRefusal("object_import_failed", `closure:${ending.word}`);
  throw new ApprovedPushRefusal("object_closure_incomplete", `${basename(gitDir, ".git")}:${ending.word}`);
}

interface ImportOptions {
  readonly maxInput: number;
  /** Refuses when the disk is short. */
  readonly checkSpace: () => void;
}

/** `pack-objects` in `stage` feeds `index-pack` in `push`. */
async function importCommit(git: PreparationGit, dirs: { stage: string; push: string }, sha: string, opts: ImportOptions): Promise<void> {
  const index = git.start(dirs.push, ["index-pack", "--stdin", "--threads=1", `--max-input-size=${opts.maxInput}`]);
  let pack: GitChild;
  try {
    pack = git.start(dirs.stage, ["pack-objects", "--revs", "--stdout", "--threads=1", "--window=0", "-q"]);
  } catch (err) {
    index.process.kill("SIGKILL"); // nobody else would: it waits for input that never comes
    throw err;
  }
  index.process.stdout?.resume();
  if (pack.process.stdout && index.process.stdin) pack.process.stdout.pipe(index.process.stdin);
  pack.process.stdin?.end(`${sha}\n`);
  const failed = await git.settle([pack, index]);
  if (failed === undefined) return;
  // A full disk and "something is missing" each have a remedy for the Owner; "the import did not work" has not.
  opts.checkSpace();
  await assertComplete(git, dirs.stage, sha);
  const word = failed.ending.ok ? "unknown" : failed.ending.word;
  throw new ApprovedPushRefusal("object_import_failed", `${failed.index === 0 ? "pack" : "index"}:${word}`);
}

/** Keeps the `shallow` lines whose commit is in `push`: any other line would hide that a parent is missing. */
async function reduceShallow(git: PreparationGit, push: string, shallow: readonly string[]): Promise<void> {
  const r = await git.read(push, ["cat-file", "--batch-check"], `${shallow.join("\n")}\n`);
  if (!r.ending.ok) throw new ApprovedPushRefusal("object_import_failed", `shallow:${r.ending.word}`);
  const commits = new Set<string>();
  for (const line of r.stdout.split("\n")) {
    const [sha, type] = line.split(" ");
    if (sha !== undefined && type === "commit") commits.add(sha);
  }
  writeShallow(push, shallow.filter((s) => commits.has(s)));
}

const readFreeBytes = (dir: string): number => {
  const st = statfsSync(dir);
  return st.bavail * st.bsize;
};

/**
 * Copies, imports, checks and seals the store of one run. The run must have its place; its preparation deadline is the caller's
 * (it also covers the repository check that follows). On success the process-wide place and the promised bytes are given back.
 * On any failure the caller still has to call `removeApprovedPushRunDir`.
 */
export async function prepareApprovedPushStore(
  run: ApprovedPushRun,
  approved: { readonly workspacePath: string; readonly commitSha: string },
  overrides: PrepareOverrides = {},
): Promise<SealedPushStore> {
  try {
    return await prepare(run, approved, overrides);
  } catch (err) {
    throw run.failure(setupRefusal(err));
  }
}

async function prepare(
  run: ApprovedPushRun,
  { workspacePath, commitSha }: { readonly workspacePath: string; readonly commitSha: string },
  overrides: PrepareOverrides,
): Promise<SealedPushStore> {
  if (!HEX40.test(commitSha)) throw new ApprovedPushRefusal("sha_invalid");
  const limits = { ...APPROVED_PUSH_LIMITS, ...overrides.limits };
  const freeBytes = overrides.freeBytes ?? readFreeBytes;
  run.phase = "copy";
  run.signal.throwIfAborted();
  if (!envPathsAreSafe(agentWritableRoots(workspacePath))) throw new ApprovedPushRefusal("env_path_unsafe");
  const runDir = runDirectory(run);
  if (runDir === undefined || basename(workspacePath).toLowerCase() !== run.workspaceId) {
    throw new ApprovedPushRefusal("setup_failed", "workspace_id");
  }
  if (!isSafeGitPath(runDir)) throw new ApprovedPushRefusal("setup_failed", "root_path");
  const [stage, push] = [join(runDir, "stage.git"), join(runDir, "push.git")];
  const root = approvedPushRoot();
  /** The totals go to the log line. A copy that ran out of time this far in will not fit next time either. */
  const onUse = ({ bytes, entries, objects }: CopyUse): void => {
    run.copiedBytes = bytes;
    run.copiedObjects = objects;
    run.overHalf = bytes > limits.maxBytes / 2 || entries > limits.maxEntries / 2 || objects > limits.maxObjects / 2;
  };

  const store = openWorkspaceStore(workspacePath, overrides.beforeOpen);
  let copied: CopyUse;
  try {
    ensurePrivateRoot(root);
    mkdirSync(runDir, { mode: 0o700 });
    createGitDir(stage, store.shallow);
    createGitDir(push, store.shallow);
    copied = await copyWorkspaceObjects(store, join(stage, "objects"), {
      signal: run.signal,
      maxBytes: limits.maxBytes,
      maxEntries: limits.maxEntries,
      beforeOpen: overrides.beforeOpen,
      onUse,
      checkSpace: () => {
        // What every running copy, this one included, may still write in its import must fit above the reserve.
        run.promise(run.copiedBytes + limits.importSlackBytes);
        if (freeBytes(root) - promisedApprovedPushBytes() < limits.freeReserveBytes) throw new ApprovedPushRefusal("disk_reserve");
      },
    });
  } finally {
    store.close();
  }
  if (copied.objects > limits.maxObjects) throw new ApprovedPushRefusal("object_store_too_large", "objects");

  const spawn = overrides.spawn ?? (await import("node:child_process")).spawn;
  const git = new PreparationGit(run, spawn, limits.childDataBytes);
  run.phase = "commit";
  await assertCommit(git, stage, commitSha);
  run.phase = "import";
  await importCommit(git, { stage, push }, commitSha, {
    maxInput: copied.bytes + limits.importSlackBytes,
    checkSpace: () => {
      if (freeBytes(root) < limits.freeReserveBytes) throw new ApprovedPushRefusal("disk_reserve", "import");
    },
  });
  run.phase = "closure";
  if (store.shallow) await reduceShallow(git, push, store.shallow);
  await assertCommit(git, push, commitSha);
  await assertComplete(git, push, commitSha);
  await removeTree(stage, run.signal);
  run.releaseProcessPlace();
  return {
    gitDir: push,
    commitSha,
    [SEALED_PUSH_STORE_BRAND]: true,
  };
}

/** The directory of a run, or `undefined` when its workspace id cannot name one (then nothing was created either). */
function runDirectory(run: ApprovedPushRun): string | undefined {
  try {
    return join(approvedPushRoot(), approvedPushRunName(run.workspaceId, run.id));
  } catch {
    return undefined;
  }
}

/** Removes the directory of a run. Idempotent; a directory that was never made is fine; any other failure rejects. */
export async function removeApprovedPushRunDir(run: ApprovedPushRun): Promise<void> {
  const dir = runDirectory(run);
  if (dir !== undefined) await removeTree(dir);
}
