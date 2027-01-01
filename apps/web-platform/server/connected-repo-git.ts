// ---------------------------------------------------------------------------
// Connected-repo git: the ONE host-side git wrapper for the user's workspace (`runConnectedRepoGit`, its argv-shape guard)
// and the workspace writers built on it (`kbWorkspaceWriter` for the push, `kbPullWriter` for the session-start pull and the
// self-heal), plus the shared merge-in-progress check.
//
// A leaf (#12718 review, Phase 0 of the D34-D47 rulings): moved verbatim out of server/session-sync.ts so the self-heal
// (server/workspace-sync.ts) reaches the guarded writer without importing session-sync (and through it the push). It
// imports the push module for a TYPE only (`KbWorkspaceWriter`, erased at runtime).
//
// Review fix round 1 (WP1): every child is async (`execFile`, D38(1)), so a large checkout never blocks the shared event
// loop; the pull writer's merge checks for a merge in progress first (D37(1)), runs the untracked/ignored collision check
// against the verified target (D35), and reads its outcome fail-closed (D36(a)(b)); an interrupted merge's autostash is
// pinned under `refs/soleur/autostash/` (D36(c)); `withWorkspaceGitLock` serializes one workspace's writers (D38(6)).
// ---------------------------------------------------------------------------

import type { ChildProcess } from "node:child_process";
import { closeSync, constants as fsConstants, fstatSync, lstatSync, openSync, readSync, realpathSync } from "fs";
import { lstat, readdir } from "fs/promises";
import { join } from "path";
import { mirrorWarnWithDebounce, reportSilentFallback } from "@/server/observability";
import { HEX40 } from "./approval/workspace-head";
import { validateBranchFormat } from "./branch-validation";
import { gitErrorFacts } from "./git-error-facts";
import { ALLOW_PROTOCOL_NONE, HostGitRefusedError, hostGitInvocation, outputWasCutOff } from "./host-git";
import type { KbWorkspaceWriter } from "./kb-sync-publish";
import { DIRECTORY_RENAMES_PIN } from "./kb-sync-objects";
import { AUTO_MERGE_MSG_PULL, AUTO_MERGE_MSG_SELF_HEAL, type KbMergeOutcome, type KbPullWriter } from "./kb-sync-pull";
import { KB_ROOT } from "./kb-root";
import { createChildLogger } from "./logger";
import { hasUntrackedCollision } from "./workspace-collision";

// The moved lines keep the log context they had in session-sync.ts (no behaviour change in the move).
const log = createChildLogger("session-sync");

// Allowlist of git subcommands the connected-repo writer may invoke.
// Anything destructive (rm, reset, clean, branch -D, checkout -- ...) is
// rejected at the wrapper. See #2905 for the failure-class this prevents.
const ALLOWED_GIT_SUBCOMMANDS = new Set([
  "status",
  // The auto-commit stages by exact name (`STAGE_ARGV`, `UNSTAGE_ARGV`). Never `add`: it takes a whole folder.
  "update-index",
  "commit",
  "remote",
  "rev-list",
  // #12600 (CTO rulings R12, R19, R20): the KB sync's only two workspace WRITE verbs, each behind the exact-argv guard
  // in `assertConnectedRepoArgv`. Decision verbs (hash checks, tree and commit builds) never run here: they run token-free
  // in the isolated GIT_DIR (server/git-isolated-local.ts).
  "update-ref",
  "unpack-objects",
  // #12718 (rulings X1, D26(2)): the session-start merge of the verified remote tip, ONE exact argv (`assertMergeArgv`).
  "merge",
  // Review WP1 (D35, D36(a)): the writer's read-only checks, each ONE exact argv (`assertReadArgv`).
  "diff",
  "ls-files",
  "rev-parse",
]);

/** The subcommands that only read: their output is the answer, so an output that was cut off is a failure (#15006). */
const READ_SUBCOMMANDS: ReadonlySet<string> = new Set(["status", "remote", "rev-list", "diff", "ls-files", "rev-parse"]);

/**
 * D26(2): the config pins of the session-start merge. Each closes a workspace-config route to a host-side program or a
 * silent content change: signature verification and its gpg programs, renormalization, directory-rename relocation onto an
 * ignored path (R2-B, `DIRECTORY_RENAMES_PIN`), a configured merge default, rerere (a replayed resolution), the diffstat,
 * auto-maintenance and gc, and hooks. `filter.*` and an attribute-selected merge
 * driver still run on the host (D26(3), same-uid residual; the closure is an isolated `merge-tree`, a follow-up).
 */
export const MERGE_CONFIG_PINS: readonly string[] = [
  "merge.verifySignatures=false",
  "gpg.program=/bin/false",
  "gpg.ssh.program=/bin/false",
  "gpg.x509.program=/bin/false",
  "merge.renormalize=false",
  DIRECTORY_RENAMES_PIN,
  "merge.default=text",
  "rerere.enabled=false",
  "rerere.autoUpdate=false",
  "merge.stat=false",
  "maintenance.auto=false",
  "gc.auto=0",
  "core.hooksPath=/dev/null",
].flatMap((pin) => ["-c", pin]);

/**
 * The pinned merge argv for `target` (a 40-hex id the caller verified, D26(5)). Two shapes (D37(2)): the session-start pull
 * (`--autostash`, `AUTO_MERGE_MSG_PULL`) and the self-heal (`autostash: false`: no `--autostash`, `AUTO_MERGE_MSG_SELF_HEAL`),
 * so a path dirtied after the self-heal's clean gate makes git refuse the merge; git never stashes and never resets.
 * `--no-overwrite-ignore` stays in both: it still guards a fast-forward (a non-ff merge ignores it; D35's check guards that).
 */
export function mergeArgv(target: string, opts: { readonly autostash?: boolean } = {}): string[] {
  return opts.autostash === false
    ? [...MERGE_CONFIG_PINS, "merge", "--no-edit", "--no-overwrite-ignore", "-m", AUTO_MERGE_MSG_SELF_HEAL, target]
    : [...MERGE_CONFIG_PINS, "merge", "--no-edit", "--autostash", "--no-overwrite-ignore", "-m", AUTO_MERGE_MSG_PULL, target];
}

/**
 * Shape only (D26(5), D37(2)): a `-c`-led argv must be exactly the pins then one of the two merges of `mergeArgv`, never a
 * mix (`--autostash` with the self-heal message, or the pull message without it). No `--ff-only`, no `--abort`, no second
 * target. That the target is the in-memory `T` (or the verified side tip) is checked in server/kb-sync-pull.ts, not here.
 */
function assertMergeArgv(argv: readonly string[]): void {
  const target = argv[argv.length - 1];
  const same = (expected: readonly string[]): boolean => expected.length === argv.length && expected.every((a, i) => argv[i] === a);
  if (!guardedSha(target) || !(same(mergeArgv(target)) || same(mergeArgv(target, { autostash: false })))) {
    throw new Error("connected-repo git: 'merge' argv is not the pinned session-start merge or the pinned self-heal merge");
  }
}

/** The collision listing against a verified target (D35): `HEAD` vs a 40-hex id, added and deleted paths, raw bytes. */
export const COLLISION_DIFF_ARGV = ["diff", "--name-status", "-z", "--no-renames", "--no-ext-diff", "--no-textconv", "--diff-filter=AD", "HEAD"] as const;
const LITERAL_PREFIX = ":(literal)";

/** Every new file in `knowledge-base/`, one by one. A working repository without a file of this one in it is one entry with a `/`. */
const NEW_FILES_ARGV = ["ls-files", "-z", "--others", "--exclude-standard", "--", `${LITERAL_PREFIX}${KB_ROOT}/`] as const;
/** Stage the exact files named on stdin, or take a file that is gone out of the index. A folder is never followed. */
const STAGE_ARGV = ["update-index", "--add", "--replace", "--remove", "-z", "--stdin"] as const;
/** Take the files named on stdin out of the index, whatever is at their place now. */
const UNSTAGE_ARGV = ["update-index", "--force-remove", "-z", "--stdin"] as const;
const STASH_REF_ARGV = ["rev-parse", "-q", "--verify", "refs/stash"] as const;

/**
 * The exact argv shapes of the writer's read-only verbs (D35, D36(a)); any other argv for these verbs throws:
 *   - `diff --name-status -z --no-renames --no-ext-diff --no-textconv --diff-filter=AD HEAD <40hex> --` (the collision listing);
 *   - `ls-files -z --others --directory -- :(literal)<p>/` (shape 3: entries HEAD does not track under one directory);
 *   - `ls-files -z --others --exclude-standard -- :(literal)knowledge-base/` (the new files for the auto-commit);
 *   - `rev-parse -q --verify refs/stash` (the stash tip before and after the merge, full refname).
 */
function assertReadArgv(argv: readonly string[]): void {
  const refuse = (): never => {
    throw new Error(`connected-repo git: '${argv[0]}' argv is not one of the pinned read shapes`);
  };
  if (argv[0] === "diff") {
    const n = COLLISION_DIFF_ARGV.length;
    if (argv.length !== n + 2 || !COLLISION_DIFF_ARGV.every((a, i) => argv[i] === a) || !guardedSha(argv[n]) || argv[n + 1] !== "--") refuse();
    return;
  }
  if (argv[0] === "ls-files") {
    if (argv.length === NEW_FILES_ARGV.length && NEW_FILES_ARGV.every((a, i) => argv[i] === a)) return;
    const p = argv[5] ?? "";
    const ok =
      argv.length === 6 &&
      ["ls-files", "-z", "--others", "--directory", "--"].every((a, i) => argv[i] === a) &&
      p.startsWith(LITERAL_PREFIX) &&
      p.endsWith("/") &&
      p.length > LITERAL_PREFIX.length + 1 &&
      !p.includes("\0");
    if (!ok) refuse();
    return;
  }
  if (argv[0] === "rev-parse") {
    if (argv.length !== STASH_REF_ARGV.length || !STASH_REF_ARGV.every((a, i) => argv[i] === a)) refuse();
  }
}

/** An object id the guarded `update-ref` shapes accept: 40 lowercase hex, never all-zero (git reads it as "delete" / "must not exist"). */
function guardedSha(sha: string | undefined): boolean {
  return typeof sha === "string" && HEX40.test(sha) && !/^0+$/.test(sha);
}

/** A branch name the guarded `update-ref` shapes accept (git's ref-format rules; throws a static error otherwise). */
function guardedBranch(name: string): boolean {
  try {
    validateBranchFormat(name);
    return true;
  } catch {
    return false;
  }
}

/**
 * The exact argv shapes of the two guarded write verbs (#12600):
 *   - `["update-ref", "--no-deref", "refs/heads/<b>", <40hex new>, <40hex old>]` (CAS mandatory, R1/R19), and
 *   - `["update-ref", "--no-deref", "refs/remotes/origin/<b>", <40hex>]` (the advisory tracking ref, R8/R17);
 *   - `["update-ref", "--no-deref", "refs/soleur/autostash/<40hex>", <the same 40hex>]` (the autostash pin, D36(c):
 *     idempotent, the ref is named by its own value);
 *   - `["unpack-objects", "-q"]` (the pack arrives on stdin);
 *   - `STAGE_ARGV` and `UNSTAGE_ARGV` (exact names on stdin).
 * Any other argv for these verbs throws.
 */
function assertGuardedWriteArgv(argv: readonly string[]): void {
  const refuse = (): never => {
    throw new Error(`connected-repo git: '${argv[0]}' argv is not one of the guarded shapes`);
  };
  if (argv[0] === "unpack-objects") {
    if (argv.length !== 2 || argv[1] !== "-q") refuse();
    return;
  }
  if (argv[0] === "update-index") {
    if (![STAGE_ARGV, UNSTAGE_ARGV].some((shape) => shape.length === argv.length && shape.every((a, i) => argv[i] === a))) refuse();
    return;
  }
  if (argv[0] !== "update-ref") return;
  // R19: a symref planted at the ref must be replaced, never followed to the branch it names.
  if (argv[1] !== "--no-deref") throw new Error("connected-repo git: 'update-ref' requires --no-deref");
  const ref = argv[2] ?? "";
  if (ref.startsWith("refs/heads/")) {
    if (argv.length !== 5 || !guardedBranch(ref.slice("refs/heads/".length))) refuse();
    if (!guardedSha(argv[3]) || !guardedSha(argv[4])) refuse();
    return;
  }
  if (ref.startsWith("refs/remotes/origin/")) {
    if (argv.length !== 4 || !guardedBranch(ref.slice("refs/remotes/origin/".length))) refuse();
    if (!guardedSha(argv[3])) refuse();
    return;
  }
  if (ref.startsWith(AUTOSTASH_PIN_PREFIX)) {
    if (argv.length !== 4 || !guardedSha(argv[3]) || ref !== `${AUTOSTASH_PIN_PREFIX}${argv[3]}`) refuse();
    return;
  }
  refuse();
}

// Forbidden flags — applied across ANY allowed subcommand. Reject in argv,
// not just at the start, so `commit --amend` or `push --force` (if either
// ever reaches this wrapper) gets blocked regardless of position.
const FORBIDDEN_GIT_FLAGS = new Set([
  "--force",
  "-f",
  "--hard",
  "--amend",
  "--no-verify",
]);

/**
 * The argv-shape guard of `runConnectedRepoGit`, exported for its unit rows: the subcommand allowlist, the forbidden
 * flags on every allowed subcommand, and the exact shapes of the guarded write verbs. Throws before any git runs.
 */
export function assertConnectedRepoArgv(argv: readonly string[]): void {
  if (argv.length === 0) {
    throw new Error("connected-repo git: argv must include a subcommand");
  }
  // Only the session-start merge may carry `-c` pins, and only exactly them (D26(2)).
  if (argv[0] === "-c" || argv[0] === "merge") {
    assertMergeArgv(argv);
    return;
  }
  const subcmd = argv[0];
  if (!ALLOWED_GIT_SUBCOMMANDS.has(subcmd)) {
    throw new Error(
      `connected-repo git: subcommand '${subcmd}' is not allowed (allowed: ${[...ALLOWED_GIT_SUBCOMMANDS].join(", ")})`,
    );
  }
  for (const arg of argv) {
    if (FORBIDDEN_GIT_FLAGS.has(arg)) {
      throw new Error(
        `connected-repo git: flag '${arg}' is forbidden (subcommand: ${subcmd})`,
      );
    }
  }
  assertGuardedWriteArgv(argv);
  assertReadArgv(argv);
}

/**
 * Upper bound of one connected-repo git child (D13; lowered to 30 s by D21): a stalled `.lock` or a wedged filesystem costs at
 * most this long. The child is async (D38(1)) and killed with SIGKILL at the bound, so a planted filter that traps SIGTERM
 * cannot outlive it; it never blocks the event loop.
 */
export const CONNECTED_REPO_GIT_TIMEOUT_MS = 30_000;

/** Options of one connected-repo git child. No `env`: the environment is the helper's (scrubbed, hardened), never a caller's. */
export interface ConnectedRepoGitOptions {
  readonly cwd: string;
  /** Bytes written to the child's stdin (then closed). */
  readonly input?: Buffer;
  readonly timeoutMs?: number;
  readonly maxBuffer?: number;
}

/** A failed child: git's exit status (null when killed), its signal, and stderr; the message is static (no argv). */
export class ConnectedRepoGitError extends Error {
  constructor(
    readonly status: number | null,
    readonly signal: string | null,
    readonly stdout: Buffer,
    readonly stderr: Buffer,
    /** Node's own code when git did not start or its output was too long. */
    readonly code?: string,
  ) {
    super(`connected-repo git failed (${status === null ? `signal ${signal ?? "unknown"}` : `exit ${status}`})`);
    this.name = "ConnectedRepoGitError";
  }
}

/**
 * Connected-repo git wrapper (D38(1): the ONE runner; the synchronous one is gone). Runs one `execFile("git", ...)` through
 * the shared host-git invocation (hardening arguments, scrubbed environment, `GIT_WORK_TREE=<cwd>`) behind the argv-shape
 * guard, which rejects (before any child runs):
 *   - subcommands outside the allowlist (`rm`, `reset`, `clean`, `checkout`, `branch`, `tag`, `cherry-pick`, ...) —
 *     categorically destructive or branch-switching surfaces the auto-commit sweep has no business in;
 *   - forbidden flags (`--force`, `--hard`, `--amend`, `--no-verify`) on any allowed subcommand;
 *   - any argv of a guarded verb that is not one of its exact shapes.
 * Resolves with stdout; rejects with a `ConnectedRepoGitError` (exit status, signal, stdout, stderr), a `HostGitRefusedError`
 * (a refused `.git` shape), or the guard's descriptive Error, so the caller's try/catch logs a meaningful warning.
 * `child_process` is imported lazily (sibling suites mock it with factories that lack `execFile`).
 */
export async function runConnectedRepoGitAsync(argv: string[], opts: ConnectedRepoGitOptions): Promise<Buffer> {
  assertConnectedRepoArgv(argv);
  // Host-side git in a workspace an agent session may have authored: shared hardening arguments + a scrubbed env
  // (ADR-050 amendment; see server/host-git.ts for what that does and does not close).
  const h = hostGitInvocation(argv, { cwd: opts.cwd, allowProtocol: ALLOW_PROTOCOL_NONE });
  const { execFile } = await import("child_process");
  return new Promise<Buffer>((resolve, reject) => {
    const asBuffer = (v: unknown): Buffer => (Buffer.isBuffer(v) ? v : Buffer.from(String(v ?? "")));
    // Declared first: a mocked `execFile` can call back before it returns.
    let child: ChildProcess | undefined = undefined;
    child = execFile(
      "git",
      h.args,
      {
        cwd: opts.cwd,
        env: h.env,
        timeout: opts.timeoutMs ?? CONNECTED_REPO_GIT_TIMEOUT_MS,
        killSignal: "SIGKILL",
        encoding: "buffer",
        ...(opts.maxBuffer === undefined ? {} : { maxBuffer: opts.maxBuffer }),
      },
      (err, stdout, stderr) => {
        if (!err) {
          if (!READ_SUBCOMMANDS.has(argv[0]) || !outputWasCutOff(child)) return resolve(asBuffer(stdout));
          return reject(new ConnectedRepoGitError(null, "SIGKILL", asBuffer(stdout), asBuffer(stderr)));
        }
        const e = err as { code?: unknown; signal?: unknown };
        reject(
          new ConnectedRepoGitError(
            typeof e.code === "number" ? e.code : null,
            typeof e.signal === "string" ? e.signal : null,
            asBuffer(stdout),
            asBuffer(stderr),
            typeof e.code === "string" ? e.code : undefined,
          ),
        );
      },
    );
    const stdin = child?.stdin;
    if (stdin) {
      // A child that exits before reading its input (a refused argv) must not crash the process with EPIPE.
      stdin.on("error", () => {});
      if (opts.input !== undefined) stdin.end(opts.input);
      else stdin.end();
    }
  });
}

/** One `git status --porcelain=v1 -z` entry: the two XY status columns and the (destination) path, as latin1 in `readStatus`. */
export interface PorcelainEntry {
  readonly xy: string;
  readonly path: string;
}

/**
 * Parse `git status --porcelain=v1 -z` output (D21: the ONE parser, shared by the unmerged scan and the allowlist).
 *
 * The `-z` flag emits NUL-separated entries with no C-quoting, so paths
 * containing tabs, newlines, quotes, or non-ASCII characters round-trip
 * cleanly to git. For renames (R) and copies (C), git emits the
 * destination path first, then the source path as a separate NUL entry —
 * this parser skips the source.
 */
export function parsePorcelainZ(output: string): PorcelainEntry[] {
  const entries: PorcelainEntry[] = [];
  const tokens = output.split("\0");
  for (let i = 0; i < tokens.length; i++) {
    const entry = tokens[i];
    if (entry.length < 4) continue; // status (2 chars) + space + path
    entries.push({ xy: entry.slice(0, 2), path: entry.slice(3) });
    if (entry[0] === "R" || entry[0] === "C") i++; // the SOURCE path of a rename / copy
  }
  return entries;
}

/**
 * The working tree's status, ONE run in the mode the auto-commit needs (untracked files included); null when it could not run.
 * The paths are latin1, one character per byte: a name does not have to be UTF-8.
 */
export async function readStatus(workspacePath: string, gate: string, userId?: string): Promise<PorcelainEntry[] | null> {
  try {
    return parsePorcelainZ((await runConnectedRepoGitAsync(["status", "--porcelain=v1", "-z"], { cwd: workspacePath })).toString("latin1"));
  } catch (err) {
    // The caller goes on as if nothing had changed, so the auto-commit leaves the user's files out (OB17).
    if (!mirrorGitRefusal(err, gate)) {
      mirrorWarnWithDebounce(
        null,
        {
          feature: "session-sync",
          op: "kb-sync.status-failed",
          extra: { gate, userId, ...gitErrorFacts(err) },
          message: "git status failed in the workspace; unsaved knowledge-base files are not committed",
        },
        workspacePath,
        "kb-sync-status-failed",
      );
    }
    return null;
  }
}

/** The folder that holds `path`; "" for the copy itself. */
const folderOf = (path: string): string => path.slice(0, Math.max(0, path.lastIndexOf("/")));

/**
 * Asks `test` about the folders above a path, each folder once; "yes" counts for everything below it. Lets other work of the
 * process run at least every 10 ms: a user's agent decides how many folders there are and how deep they lie.
 */
function anyFolderAbove(test: (folder: string) => boolean | Promise<boolean>): (path: string) => Promise<boolean> {
  const known = new Map<string, boolean>([["", false]]);
  let lastPause = performance.now();
  return async (path) => {
    if (performance.now() - lastPause > 10) {
      await new Promise((resolve) => setImmediate(resolve));
      lastPause = performance.now();
    }
    const unknown: string[] = [];
    let folder = folderOf(path);
    for (; !known.has(folder); folder = folderOf(folder)) unknown.push(folder);
    let yes = known.get(folder) === true;
    for (const below of unknown.reverse()) {
      yes = yes || (await test(below));
      known.set(below, yes);
    }
    return yes;
  };
}

/** Most paths, and most characters of paths, per `update-index` run. None may get near its time limit: a killed one leaves `.git/index.lock`. */
const STAGE_AT_ONCE = { paths: 5_000, characters: 1_000_000 } as const;

/** What `stageKnowledgeBase` did. `leftOut`: new files, or folders that git names as one. `held`: deletions that were not staged. */
export interface StagedKnowledgeBase {
  readonly toCommit: boolean;
  readonly leftOut: number;
  readonly held: number;
}

/**
 * Stages `entries` (of `readStatus`) for the auto-commit, without the new files of another git repository of the user's (Z1).
 *
 * git gets each file by its exact name, and only a name that was looked at here. It never gets a folder or a pattern: those take
 * everything below them, also what nobody looked at. So a file that is missing in git's list is not saved, and never published.
 *   - New files come from ONE `ls-files` of `knowledge-base/`. One below another repository is left out. Another repository is a
 *     folder with a `.git` that is not empty, or a bare one. One that git itself names as one entry is recorded by its commit.
 *   - Changes of files that this repository has are staged. What is staged already is the user's or the agent's own act.
 *   - While something is left out, no deletion is staged: the file can have moved to there (Z2).
 * Call it directly before `git commit`.
 */
export async function stageKnowledgeBase(workspacePath: string, entries: readonly PorcelainEntry[]): Promise<StagedKnowledgeBase> {
  const look = async (path: string) => {
    try {
      return await lstat(Buffer.from(Buffer.from(`${workspacePath}/`).toString("latin1") + path, "latin1"));
    } catch (err) {
      const code = (err as NodeJS.ErrnoException).code;
      if (code === "ENOENT" || code === "ENOTDIR") return null;
      throw err;
    }
  };
  const isOtherRepository = async (folder: string): Promise<boolean> => {
    try {
      const own = await look(`${folder}/.git`);
      // An empty one is a leftover, and git treats the folder as an ordinary one (as worktree-snapshot.ts).
      if (own?.isFile() && own.size === 0) return false;
      if (own?.isDirectory()) {
        const inside = await readdir(Buffer.from(Buffer.from(`${workspacePath}/`).toString("latin1") + `${folder}/.git`, "latin1"));
        return inside.length > 0;
      }
      if (own !== null) return true;
      return (await look(`${folder}/HEAD`)) !== null && (await look(`${folder}/objects`)) !== null && (await look(`${folder}/refs`)) !== null;
    } catch {
      return true; // we cannot look: leave it out
    }
  };
  const inOtherRepository = anyFolderAbove(isOtherRepository);
  const updateIndex = async (argv: readonly string[], paths: readonly string[]): Promise<void> => {
    for (let at = 0; at < paths.length; ) {
      const from = at;
      for (let size = 0; at < paths.length && at - from < STAGE_AT_ONCE.paths && size < STAGE_AT_ONCE.characters; at++) size += paths[at].length;
      const input = Buffer.from(paths.slice(from, at).join("\0"), "latin1");
      await runConnectedRepoGitAsync([...argv], { cwd: workspacePath, input });
    }
  };

  let leftOut = 0;
  const isNew = entries.filter((e) => e.xy === "??").length;
  const files: string[] = [];
  const deleted: string[] = [];
  const unstaged: string[] = [];
  const replacedDirs: string[] = [];
  let toCommit = entries.some((e) => e.xy !== "??" && e.xy[0] !== " ");
  for (const { xy, path } of entries) {
    if (xy === "??" || xy[1] === " ") continue;
    // A saved file whose place is a repository now: git would record that repository, and the file would be gone.
    const isDir = (xy[1] === "T" || (xy !== "AD" && xy[1] === "D")) && (await look(path))?.isDirectory() === true;
    const replaced = xy[1] === "T" && isDir;
    if (replaced) leftOut++;
    else if (isDir && ((await isOtherRepository(path)) || (await inOtherRepository(path)))) replacedDirs.push(path);
    // "AD" was staged here and then removed: it is in no commit, so that is no deletion of saved work.
    (xy === "AD" ? unstaged : replaced || xy[1] === "D" ? deleted : files).push(path);
  }

  const repos: string[] = [];
  if (isNew > 0 || deleted.length > 0) {
    const listed = await listNewFiles(workspacePath);
    if (listed === null) leftOut += Math.max(1, isNew);
    for (const name of listed ?? []) {
      const path = name.replace(/\/$/, "");
      if (await inOtherRepository(path)) leftOut++;
      else if (path === name) files.push(path);
      else repos.push(path);
    }
    if (listed !== null) {
      for (const dir of replacedDirs) {
        if (!listed.some((n) => n.startsWith(`${dir}/`))) leftOut++;
      }
    }
  }

  const names = new Set(deleted);
  const folders = new Set<string>();
  if (deleted.length > 0) {
    for (const path of deleted) for (let f = folderOf(path); f !== "" && !folders.has(f); f = folderOf(f)) folders.add(f);
  }
  const belowHeld = anyFolderAbove((folder) => names.has(folder));
  const collidesWithDeleted = async (path: string): Promise<boolean> =>
    deleted.length > 0 && (names.has(path) || folders.has(path) || (await belowHeld(path)));

  const independentRepos: string[] = [];
  const collidingRepos: string[] = [];
  for (const path of repos) {
    if (await collidesWithDeleted(path)) collidingRepos.push(path);
    else independentRepos.push(path);
  }
  for (const path of independentRepos) {
    try {
      await updateIndex(STAGE_ARGV, [path]);
      toCommit = true;
    } catch (err) {
      if (!(err instanceof ConnectedRepoGitError) || err.status === null) throw err;
      leftOut++; // it has no commit yet
    }
  }
  if (collidingRepos.length > 0) {
    let chars = 0;
    for (const path of collidingRepos) chars += path.length;
    if (leftOut > 0 || collidingRepos.length > STAGE_AT_ONCE.paths || chars > STAGE_AT_ONCE.characters) {
      leftOut += collidingRepos.length;
    } else {
      try {
        // Stage colliding repos in ONE atomic update-index run: if any is unborn, git rolls back index.lock and leaves deleted entries intact.
        await runConnectedRepoGitAsync([...STAGE_ARGV], {
          cwd: workspacePath,
          input: Buffer.from(collidingRepos.join("\0"), "latin1"),
        });
        toCommit = true;
      } catch (err) {
        if (!(err instanceof ConnectedRepoGitError) || err.status === null) throw err;
        leftOut += collidingRepos.length;
      }
    }
  }

  const held = leftOut > 0 ? deleted.length : 0;
  let staged = files;
  if (held > 0) {
    // A file where a held one has its folder, or below its name, would take the held one out of the index.
    staged = [];
    for (const path of files) {
      if (await collidesWithDeleted(path)) leftOut++;
      else staged.push(path);
    }
  }
  await updateIndex(STAGE_ARGV, staged);
  await updateIndex(UNSTAGE_ARGV, held > 0 ? unstaged : [...unstaged, ...deleted]);
  return { toCommit: toCommit || staged.length > 0 || (held === 0 && deleted.length > 0), leftOut, held };
}

/** Every new file in `knowledge-base/`, one by one (latin1, as in `readStatus`); null when the list is too long to read. */
async function listNewFiles(workspacePath: string): Promise<string[] | null> {
  let out: Buffer;
  try {
    out = await runConnectedRepoGitAsync([...NEW_FILES_ARGV], { cwd: workspacePath, maxBuffer: 64 * 1024 * 1024 });
  } catch (err) {
    if (err instanceof ConnectedRepoGitError && err.code === "ERR_CHILD_PROCESS_STDIO_MAXBUFFER") return null;
    throw err;
  }
  const paths: string[] = [];
  for (let at = 0, end = out.indexOf(0); end !== -1; at = end + 1, end = out.indexOf(0, at)) {
    paths.push(out.toString("latin1", at, end));
    if (paths.length % 5_000 === 0) await new Promise((resolve) => setImmediate(resolve));
  }
  return paths;
}

/**
 * The writer's own status run (verify-coverage P3-1): tracked entries only (`--untracked-files=no`), so a workspace with
 * many untracked paths never overflows the runner's buffer into a refused or unverified merge. Enough for what the writer
 * reads from it: unmerged entries are tracked by definition. Untracked and ignored entries in the merge's way are the
 * collision check's (`hasUntrackedCollision`: lstat and its own `ls-files` reads), never this run's. Null when it could not run.
 */
async function readTrackedStatus(workspacePath: string): Promise<PorcelainEntry[] | null> {
  try {
    const out = await runConnectedRepoGitAsync(["status", "--porcelain=v1", "-z", "--untracked-files=no"], { cwd: workspacePath });
    return parsePorcelainZ(out.toString());
  } catch (err) {
    mirrorGitRefusal(err, "kbPullWriter-merge");
    return null;
  }
}

/**
 * A refused `.git` (a gitfile, a symlink, `commondir`, a redirecting entry) stops EVERY sync for that workspace at the
 * first gate below, so it must not look like "no remote" or "nothing changed": mirror it once, with the reason only (no
 * path, no user id in the message). Returns true when `err` was a refusal.
 */
export function mirrorGitRefusal(err: unknown, gate: string): boolean {
  if (!(err instanceof HostGitRefusedError)) return false;
  log.warn({ reason: err.reason, ...(err.detail ? { detail: err.detail } : {}), gate }, "Host git refused the workspace .git; sync skipped");
  reportSilentFallback(new Error(`session-sync refused: ${err.reason}`), {
    feature: "session-sync",
    op: "git-refused",
    extra: { gate, ...(err.detail ? { detail: err.detail } : {}) },
    message: "Host git refused the workspace .git shape",
  });
  return true;
}

/** The KB sync's workspace writes (#12600): only the guarded verbs of `runConnectedRepoGitAsync`, each awaited (D38(1)). */
export function kbWorkspaceWriter(workspacePath: string): KbWorkspaceWriter {
  return {
    unpack: async (pack) => {
      await runConnectedRepoGitAsync(["unpack-objects", "-q"], { cwd: workspacePath, input: pack });
    },
    casBranch: async (branch, next, prev) => {
      await runConnectedRepoGitAsync(["update-ref", "--no-deref", `refs/heads/${branch}`, next, prev], { cwd: workspacePath });
    },
    setTracking: async (branch, sha) => {
      await runConnectedRepoGitAsync(["update-ref", "--no-deref", `refs/remotes/origin/${branch}`, sha], { cwd: workspacePath });
    },
  };
}

/**
 * Upper bound of the merge child (a large checkout is slower than the other guarded writes). A started merge keeps this
 * bound whatever the caller's budget (D38(3)): killing it mid-checkout is the stranded D36(c) state by design.
 */
export const MERGE_TIMEOUT_MS = 60_000;

/** `refs/stash` now: its id, `null` when there is none, `undefined` when it could not be read (fail closed). */
async function readStashTip(workspacePath: string): Promise<string | null | undefined> {
  try {
    const out = (await runConnectedRepoGitAsync([...STASH_REF_ARGV], { cwd: workspacePath })).toString("utf8").trim();
    return HEX40.test(out) ? out : undefined;
  } catch (err) {
    return (err as { status?: unknown } | null)?.status === 1 ? null : undefined;
  }
}

/**
 * The pull's workspace writes (#12718, D25(2)): the push writer's three guarded verbs plus the pinned merge. Exported for the
 * self-heal (server/workspace-sync.ts imports it lazily), which passes `{ autostash: false }` (D37(2)). `merge(target)`:
 *   1. D37(1): a merge in progress (`MERGE_HEAD` / `MERGE_AUTOSTASH` by lstat, fail closed, or an unmerged entry in ONE fresh
 *      tracked-only status run, R2-B) is `in_progress` before any write, and the interrupted autostash is pinned (D36(c));
 *   2. D35: the untracked/ignored collision check (`hasUntrackedCollision`, shapes 1-3) against the in-memory, verified
 *      target is `collision`; a non-ff merge ignores `--no-overwrite-ignore` (measured), so this check, not the flag, guards;
 *   3. the merge child; exit 1 with `MERGE_HEAD` is a content `conflict`; anything else that fails (an unrelated history, a
 *      refusal, a timeout, a signal) is `refused`; both pin a `MERGE_AUTOSTASH` the merge left (D36(c), R2-B);
 *   4. D36(a)(b): after exit 0, a status run that cannot be read is `unverified`; an unmerged entry, or a `refs/stash` that
 *      moved (git parked an autostash it could not re-apply), is `autostash_conflict` (D26(4)); else `clean`.
 * A status or stash read that cannot run before the merge refuses it (`refused`): nothing was written.
 */
export function kbPullWriter(workspacePath: string, opts: { readonly autostash?: boolean } = {}): KbPullWriter {
  const autostash = opts.autostash !== false;
  const base = kbWorkspaceWriter(workspacePath);
  const run = (argv: string[]): Promise<Buffer> => runConnectedRepoGitAsync(argv, { cwd: workspacePath });
  return {
    unpack: base.unpack,
    setTracking: base.setTracking,
    casBranch: base.casBranch,
    merge: async (target): Promise<KbMergeOutcome> => {
      const before = await readTrackedStatus(workspacePath);
      if (before === null) return "refused";
      if (mergeInProgress(workspacePath, before)) {
        await pinInterruptedAutostash(workspacePath);
        return "in_progress";
      }
      try {
        if (await hasUntrackedCollision(run, workspacePath, target)) return "collision";
      } catch {
        return "refused"; // a listing or lstat that could not run: fail closed, nothing written
      }
      const stashBefore = await readStashTip(workspacePath);
      if (stashBefore === undefined) return "refused";
      try {
        await runConnectedRepoGitAsync(mergeArgv(target, { autostash }), {
          cwd: workspacePath,
          timeoutMs: MERGE_TIMEOUT_MS,
          maxBuffer: 16 * 1024 * 1024,
        });
      } catch (err) {
        const code = (err as { status?: unknown } | null)?.status;
        // R2-B (data P2-1): a content conflict on the `--autostash` merge leaves MERGE_HEAD + MERGE_AUTOSTASH; the
        // autostash commit is then reachable from no ref until the user resolves, so it is pinned on this return too.
        await pinInterruptedAutostash(workspacePath);
        return code === 1 && mergeHeadPresent(workspacePath) ? "conflict" : "refused";
      }
      const after = await readTrackedStatus(workspacePath);
      if (after === null) return "unverified";
      const stashAfter = await readStashTip(workspacePath);
      if (stashAfter === undefined) return "unverified";
      if (stashAfter !== stashBefore || after.some((e) => UNMERGED_XY.has(e.xy))) return "autostash_conflict";
      return "clean";
    },
  };
}

/** `git status --porcelain=v1` XY codes of an unmerged (conflicted) index entry. */
const UNMERGED_XY = new Set(["DD", "AU", "UD", "UA", "DU", "AA", "UU"]);

/** The `.git/<name>` files whose presence means a merge is in progress (the one spelling of the list, simplicity F4). */
export const MERGE_STATE_FILES = ["MERGE_HEAD", "MERGE_AUTOSTASH"] as const;
export type MergeStateFile = (typeof MERGE_STATE_FILES)[number];

/**
 * The ref namespace that pins an interrupted merge's autostash commit (D36(c)): host-local, outside the git-data
 * namespaces (`refs/soleur/worktrees/<id>/`, `soleur-store-tip-*`), and kept by `gc`.
 */
export const AUTOSTASH_PIN_PREFIX = "refs/soleur/autostash/";

/** The largest `MERGE_AUTOSTASH` the pin reads: a 40-hex id and a newline, with room to spare. */
const AUTOSTASH_FILE_MAX_BYTES = 64;

type AutostashRead = { readonly sha: string } | { readonly cause: "unreadable" | "not_regular" | "too_large" | "malformed" } | null;

/** `.git/MERGE_AUTOSTASH`: opened O_NOFOLLOW|O_NONBLOCK, fstat-checked regular file of at most 64 B, first line HEX40; null when absent. */
function readMergeAutostash(workspacePath: string): AutostashRead {
  const path = join(workspacePath, ".git", "MERGE_AUTOSTASH");
  let fd: number | undefined;
  try {
    // No pre-open lstat (no check-then-open window): O_NOFOLLOW refuses a symlink in the kernel (ELOOP -> not_regular);
    // O_NONBLOCK makes a FIFO the agent planted return at once instead of stalling the event loop (every tenant on the
    // host); the fstat on the open descriptor then refuses a FIFO or directory and anything over 64 B.
    fd = openSync(path, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW | fsConstants.O_NONBLOCK);
    const opened = fstatSync(fd);
    if (!opened.isFile()) return { cause: "not_regular" };
    if (opened.size > AUTOSTASH_FILE_MAX_BYTES) return { cause: "too_large" };
    const buf = Buffer.alloc(AUTOSTASH_FILE_MAX_BYTES + 1);
    const n = readSync(fd, buf, 0, buf.length, 0);
    if (n > AUTOSTASH_FILE_MAX_BYTES) return { cause: "too_large" };
    const first = buf.toString("latin1", 0, n).split("\n")[0] ?? "";
    return guardedSha(first) ? { sha: first } : { cause: "malformed" };
  } catch (err) {
    const code = (err as { code?: unknown } | null)?.code;
    if (code === "ENOENT" || code === "ENOTDIR") return null;
    return { cause: code === "ELOOP" ? "not_regular" : "unreadable" };
  } finally {
    if (fd !== undefined) {
      try {
        closeSync(fd);
      } catch {
        /* nothing to do */
      }
    }
  }
}

/**
 * D36(c): whenever `.git/MERGE_AUTOSTASH` exists, pin the autostash commit as `refs/soleur/autostash/<sha>` so `gc` cannot
 * prune the only copy of the user's uncommitted edits: a merge child killed or refused after it stashed (no `MERGE_HEAD`),
 * AND a content-conflicted `--autostash` merge (`MERGE_HEAD` too, R2-B / data P2-1: the stash stays unreferenced until the
 * user resolves, which can outlast `gc.pruneExpire`). Additive and idempotent (the ref is named by its own value), so `git
 * commit` / `merge --abort` still apply the autostash as usual. `MERGE_AUTOSTASH` itself is never moved or deleted (recovery
 * is #12719). Anything but a small regular file whose first line is 40 hex, or a failed `update-ref`, is no pin and one
 * warning (debounced per workspace and cause). Never throws. Run by the writer (its conflict and refused returns, its entry
 * check), at every `mergeInProgress` refusal of syncPull and syncPush, and at the top of the self-heal's checks.
 */
export async function pinInterruptedAutostash(workspacePath: string): Promise<void> {
  const read = readMergeAutostash(workspacePath);
  if (read === null) return;
  let cause: string;
  if ("sha" in read) {
    try {
      await runConnectedRepoGitAsync(["update-ref", "--no-deref", `${AUTOSTASH_PIN_PREFIX}${read.sha}`, read.sha], { cwd: workspacePath });
      return;
    } catch {
      cause = "pin_failed";
    }
  } else {
    cause = read.cause;
  }
  log.warn({ op: "kb-sync.autostash-pin", cause }, "KB sync: an interrupted merge's autostash could not be pinned");
  mirrorWarnWithDebounce(
    null,
    {
      feature: "session-sync",
      op: "kb-sync.autostash-pin",
      message: "KB sync: an interrupted merge's autostash could not be pinned",
      tags: { cause },
    },
    workspacePath,
    `kb-sync-autostash-pin:${cause}`,
  );
}

/** `.git/<name>` is present (lstat: a symlink counts and is never followed), or could not be checked (fail closed). */
function gitFilePresent(workspacePath: string, name: MergeStateFile): boolean {
  try {
    lstatSync(join(workspacePath, ".git", name));
    return true;
  } catch (err) {
    const code = (err as { code?: unknown } | null)?.code;
    return code !== "ENOENT" && code !== "ENOTDIR";
  }
}

const mergeHeadPresent = (workspacePath: string): boolean => gitFilePresent(workspacePath, "MERGE_HEAD");

/**
 * A merge is in progress, so no auto-commit, no pull and no push (R11, X4, D26(1)): `.git/MERGE_HEAD` or
 * `.git/MERGE_AUTOSTASH` present (any type, or unreadable), OR the index holds an unmerged entry without either (a
 * conflicted `stash pop`, `cherry-pick` or `rebase`; D13), which an auto-commit `add` would resolve by committing the
 * conflict markers. `entries` is the turn's one status run (D21); a status that could not run (`null`) is not a merge (the
 * auto-commit then has nothing to stage). The ONE check both `syncPull` and `syncPush` run before their auto-commit.
 */
export function mergeInProgress(workspacePath: string, entries: readonly PorcelainEntry[] | null): boolean {
  // MERGE_HEAD first, then MERGE_AUTOSTASH (the list's order), short-circuiting as before.
  if (MERGE_STATE_FILES.some((name) => gitFilePresent(workspacePath, name))) return true;
  return (entries ?? []).some((e) => UNMERGED_XY.has(e.xy));
}

/**
 * The tail of each workspace's lock queue, keyed on its real path (in-process; the cross-host lease is separate). On
 * `globalThis` (#15006, R4), as in workspace-permission-lock.ts: the server bundle and the Next bundle each load this module,
 * and a sync that a push webhook starts must exclude a session start in the same copy.
 */
const GIT_LOCKS_KEY = Symbol.for("soleur.workspaceGitLocks");
const lockGlobal = globalThis as typeof globalThis & { [GIT_LOCKS_KEY]?: Map<string, Promise<void>> };
const workspaceGitLocks: Map<string, Promise<void>> = (lockGlobal[GIT_LOCKS_KEY] ??= new Map<string, Promise<void>>());

/** What `withWorkspaceGitLock` resolves to when its bounded wait expired before the lock was free (`fn` never ran). */
export const WORKSPACE_GIT_LOCK_TIMEOUT = "lock_timeout" as const;
export type WorkspaceGitLockTimeout = typeof WORKSPACE_GIT_LOCK_TIMEOUT;

/** Resolves true when `prev` settles within `waitMs`, false when the wait expires first (a non-finite wait never expires). */
function waitFor(prev: Promise<void>, waitMs: number | undefined): Promise<boolean> {
  if (waitMs === undefined || !Number.isFinite(waitMs)) return prev.then(() => true);
  let timer: ReturnType<typeof setTimeout> | undefined;
  const expired = new Promise<boolean>((resolve) => {
    timer = setTimeout(() => resolve(false), Math.max(0, Math.min(waitMs, 2_147_483_647)));
    (timer as { unref?: () => void }).unref?.();
  });
  return Promise.race([prev.then(() => true), expired]).finally(() => clearTimeout(timer));
}

/**
 * Same-host serialization of the workspace git writers (D38(6)): syncPull, the syncPush publish and the self-heal (its
 * `pull --ff-only`, merge, branch-aside and reset, R2-B) run `fn` under one in-process lock keyed on the workspace's real
 * path (the path itself when it cannot be resolved), so a sibling never reads another's in-flight `MERGE_AUTOSTASH` as an
 * unfinished merge (arch F12). FIFO; a throwing `fn` releases the lock.
 *
 * `waitMs` (verify-coverage P2-1) bounds the wait by what is left of the caller's budget: when the lock is not free in time
 * the call resolves `WORKSPACE_GIT_LOCK_TIMEOUT` and `fn` never runs (syncPull answers `pull_deadline`, the self-heal its
 * route's `pending`). The timed-out caller gives up its place without letting anyone past the holder: the queue tail it
 * appended still waits for the holder, so FIFO holds. A running holder is never interrupted (its git children keep their
 * own bounds; the holders bound their own starts). Without `waitMs` the wait is unbounded, as before.
 */
export function withWorkspaceGitLock<T>(workspacePath: string, fn: () => Promise<T>): Promise<T>;
// eslint-disable-next-line no-redeclare -- TypeScript overloads; the base rule does not model them
export function withWorkspaceGitLock<T>(
  workspacePath: string,
  fn: () => Promise<T>,
  opts: { readonly waitMs?: number },
): Promise<T | WorkspaceGitLockTimeout>;
// eslint-disable-next-line no-redeclare -- TypeScript overloads; the base rule does not model them
export async function withWorkspaceGitLock<T>(
  workspacePath: string,
  fn: () => Promise<T>,
  opts: { readonly waitMs?: number } = {},
): Promise<T | WorkspaceGitLockTimeout> {
  return runQueued(workspaceGitLocks, workspacePath, fn, opts.waitMs);
}

/** The queue behind {@link withWorkspaceGitLock}, for another set of `queues`: one holder per workspace, in order of arrival. */
export async function runQueued<T>(
  queues: Map<string, Promise<void>>,
  workspacePath: string,
  fn: () => Promise<T>,
  waitMs: number | undefined,
): Promise<T | WorkspaceGitLockTimeout> {
  let key = workspacePath;
  try {
    key = realpathSync(workspacePath);
  } catch {
    /* an unresolvable path keys on itself */
  }
  const prev = queues.get(key) ?? Promise.resolve();
  let release!: () => void;
  const mine = new Promise<void>((resolve) => {
    release = resolve;
  });
  const tail = prev.then(() => mine);
  queues.set(key, tail);
  // The entry is dropped only once the tail itself settles (after the holder AND this caller), never on a timeout while
  // the holder still runs: a later caller must still queue behind the holder.
  void tail.then(() => {
    if (queues.get(key) === tail) queues.delete(key);
  });
  try {
    if (!(await waitFor(prev, waitMs))) return WORKSPACE_GIT_LOCK_TIMEOUT;
    return await fn();
  } finally {
    release();
  }
}
