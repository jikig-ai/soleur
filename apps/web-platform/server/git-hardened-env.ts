/**
 * The argv and environment of git children that run from a directory the server owns (#11636, #14597, ADR-309 flip item 9b).
 * Two forms: the isolated directory of the knowledge-base sync (described here) and the sealed store of an approved push (below,
 * "The sealed form"). A leaf module: it imports only `node:path` and two import-free constant modules, so
 * `git-auth.ts` and `push-branch.ts` can both take it without a cycle or a mock-export hazard. It must never import the creator (`git-isolated-push-dir.ts`), which uses `fs`.
 *
 * Why: these pushes run `git` in the server process, outside the sandbox, with an installation token in the child's
 * environment, for a workspace directory the agent can write. Everything git reads from `<workspace>/.git` (config, hooks,
 * refs, `commondir`, grafts, ...) is therefore agent-controlled. Layering `-c` resets on top of that directory can never close
 * it (git picks the MOST specific `http.<url>.*` key, so a URL-scoped key in the repo config such as `http.<url>.sslVerify`,
 * `http.<url>.sslCAInfo` or `http.<url>.proxy` beats any broader `-c` reset; an unscoped `-c http.sslVerify=true` DOES override
 * the repo's unscoped key, but no `-c` list can cover every URL-scoped spelling, and `http.curloptResolve` and `url.<base>.insteadOf`
 * are not reset by the shared list at all). The 9b closure is structural: the hardened child never runs against the workspace `.git`.
 *
 * The hardened child runs with
 *   - `GIT_DIR` = a bare directory the SERVER created and whose `config` it wrote (`createIsolatedPushDir`), so the only
 *     repository-level configuration git reads is a file the agent never wrote;
 *   - `GIT_ALTERNATE_OBJECT_DIRECTORIES` = `<workspace>/.git/objects`, the one workspace path it can read: object bytes only
 *     (the creator refuses an object store that redirects elsewhere);
 *   - `HOME` = the isolated directory (not the server's), so `~/.netrc`, `~/.gitconfig` and `$XDG_CONFIG_HOME/git/*` are
 *     never read and the askpass script written inside it is the only credential path;
 *   - an ALLOWLISTED environment (never `process.env`), so no server secret reaches the child;
 *   - `GIT_ALLOW_PROTOCOL=https` (the environment beats any repo `protocol.*.allow`), so a rewritten push URL cannot reach
 *     `ext::<command>` or `file` transports;
 *   - `GIT_HARDENING_ARGS` / `GIT_HARDENING_ENV` (the SAME constants the Inngest handler steps use, never a second copy) plus the
 *     proxy / extra-header resets and `push.followTags=false`. With the config no longer read from the workspace these are
 *     defence in depth: they still apply to anything the child could read from the server-written file or the command line.
 * Pins for `GIT_COMMON_DIR`, `GIT_OBJECT_DIRECTORY` and `GIT_CEILING_DIRECTORIES` are deliberately absent: a fresh bare
 * directory has no `commondir` file, its object directory defaults to `<GIT_DIR>/objects`, and discovery never runs once
 * `GIT_DIR` is set. (The earlier claim that pinning `GIT_COMMON_DIR` stops a planted `commondir` from redirecting ref
 * resolution was measured false on git 2.56: the control is never running git against the workspace `.git`.)
 *
 * The isolated form reads the workspace object store while it runs, so it relies on the creator's check of that store. The
 * sealed form does not: everything it sends is in its own directory before a token exists. The object store counts as writable
 * by the agent (ADR-309, addendum 2026-12-26). `remote.*.pushurl` does not matter in either form: the push names a literal URL
 * and the server-written config has no remotes.
 * Opt-in: callers that set neither `hardened` nor `sealed` keep their exact legacy argv and environment.
 */

import { basename, dirname, isAbsolute, join, normalize, sep } from "node:path";

import { GIT_HARDENING_ARGS, GIT_HARDENING_ENV } from "./inngest/functions/_git-hardening";
import { WORKTREE_ROOT_DEFAULT } from "./worktree-root-default";

/**
 * The only variables copied from the server environment into a hardened child. `HOME` is listed for the explicit contract but
 * is always OVERRIDDEN with the isolated directory (see `buildIsolatedGitEnv`). `HTTPS_PROXY` and friends are deliberately
 * absent: a future proxied egress would fail a hardened push closed.
 */
export const HARDENED_ENV_ALLOWLIST: readonly string[] = [
  "PATH",
  "HOME",
  "TMPDIR",
  "LANG",
  "LC_ALL",
  "SSL_CERT_FILE",
  "SSL_CERT_DIR",
];

/**
 * Global git options for a hardened invocation: the shared hardening, the proxy / extra-header resets (unscoped and
 * `https://github.com/` only), `push.followTags=false` (no unapproved tag refs ride along) and
 * `core.alternateRefsCommand=true`.
 *
 * `core.alternateRefsCommand=true` (#12600, CTO ruling X2; measured F1): during a `fetch`, git advertises the alternate's
 * refs by spawning `git --git-dir=<workspace>/.git for-each-ref --format=%(objectname)` with the caller's environment (the
 * token and the askpass included), so a fetch from the isolated directory would read the agent-writable workspace config
 * and refs in a token-bearing child, and agent-planted refs would become `have` lines. `true` replaces that child with one
 * that prints nothing. An EMPTY value is not the same: git runs the empty command `''`, which fails (`error: cannot run`),
 * so it spawns no default child but logs an error on every fetch (measured, D21). `push` spawns no such child, so the shared
 * constant changes nothing there.
 *
 * `maintenance.auto=false` (#12600, CTO ruling D13): a `commit-tree`, `fetch` or `push` may otherwise start `git maintenance
 * run --auto` (gc, repack) as a detached child after the turn's work, in a directory the server disposes in `finally`, and
 * for a token-bearing call with the askpass environment still set.
 */
export const HARDENED_GIT_ARGS: readonly string[] = [
  ...GIT_HARDENING_ARGS,
  "-c",
  "http.proxy=",
  "-c",
  "http.https://github.com/.proxy=",
  "-c",
  "http.extraHeader=",
  "-c",
  "push.followTags=false",
  "-c",
  "core.alternateRefsCommand=true",
  "-c",
  "maintenance.auto=false",
];

/** The only transport a hardened push may use. An environment variable beats every repo-level `protocol.*.allow`. */
export const HARDENED_ALLOW_PROTOCOL = "https";

/**
 * Brand carried by a handle that `createIsolatedPushDir` returned. It is a symbol exported from this leaf (the creator cannot be
 * imported here), so it guards against a stray value, NOT against forgery: any module can attach it. The control that holds is
 * the SHAPE check in `assertIsolatedPushDir` (below) on top of it; a module-private registry was rejected because registering
 * would need a function this leaf exports, and an exported function is callable by anyone.
 */
export const ISOLATED_PUSH_DIR_BRAND: unique symbol = Symbol("soleur.isolatedPushDir");

/** A server-created isolated bare GIT_DIR plus the one workspace object directory it may read as an alternate. */
export interface IsolatedPushDir {
  readonly gitDir: string;
  readonly alternateObjectDirectory: string;
  readonly [ISOLATED_PUSH_DIR_BRAND]: true;
}

/**
 * A path that is safe to hand to git as `GIT_DIR` or inside `GIT_ALTERNATE_OBJECT_DIRECTORIES`: absolute, and free of the
 * characters that split or quote the variable (`:` is the list separator; `"` and `\` start git's quoted form; newline and
 * NUL end the entry). The creator and the builder enforce this one rule.
 */
export function isSafeGitPath(p: string): boolean {
  return typeof p === "string" && p.length > 0 && isAbsolute(p) && !/[:"\\\n\0]/.test(p);
}

/** True when `path` is `root` or lies under it (pure path arithmetic; the one definition, also used by the creator). */
export function isUnder(path: string, root: string): boolean {
  return path === root || path.startsWith(root.endsWith(sep) ? root : root + sep);
}

/** A normalized absolute path with no trailing separator (`..` segments and `//` are what `normalize` would rewrite). */
function isCanonicalPath(p: string): boolean {
  return normalize(p) === p && (p === sep || !p.endsWith(sep));
}

/**
 * The shape a creator-made handle always has: `gitDir` is `<...>/.soleur-push/run-<x>` and the alternate is `<ws>/.git/objects`
 * with `gitDir` outside `<ws>`. Pure path arithmetic (this leaf has no fs). A forged handle that names `<ws>/.git`, the
 * workspace, or any directory that is not a `run-*` child of a `.soleur-push` directory is refused; a forged handle that DOES have
 * this shape and points at an agent-writable directory is not caught here (the creator's placement check covers the real ones).
 */
function hasIsolatedShape(gitDir: string, alt: string): boolean {
  if (!isCanonicalPath(gitDir) || !isCanonicalPath(alt)) return false;
  const run = basename(gitDir);
  if (!run.startsWith("run-") || run.length <= "run-".length) return false;
  if (basename(dirname(gitDir)) !== ".soleur-push") return false;
  if (basename(alt) !== "objects" || basename(dirname(alt)) !== ".git") return false;
  const workspace = dirname(dirname(alt));
  return !isUnder(gitDir, workspace) && !isUnder(workspace, gitDir);
}

/**
 * Throws unless `value` is a branded handle whose two paths are safe AND have the isolated shape. A stray `true`, an `as any`
 * object, a relative path or a handle pointing at `<workspace>/.git` refuses.
 */
export function assertIsolatedPushDir(value: unknown): asserts value is IsolatedPushDir {
  const v = value as Partial<IsolatedPushDir> | null | undefined;
  if (
    typeof v !== "object" ||
    v === null ||
    (v as Record<symbol, unknown>)[ISOLATED_PUSH_DIR_BRAND] !== true ||
    typeof v.gitDir !== "string" ||
    typeof v.alternateObjectDirectory !== "string" ||
    !isSafeGitPath(v.gitDir) ||
    !isSafeGitPath(v.alternateObjectDirectory) ||
    !hasIsolatedShape(v.gitDir, v.alternateObjectDirectory)
  ) {
    throw new Error("hardened git invocation requires an isolated push directory");
  }
}

/**
 * The only keys `buildIsolatedGitEnv`'s `extra` may carry: the askpass wiring `gitWithInstallationAuth` builds (`authEnv` in
 * git-auth.ts) and `GIT_SSL_CAINFO`, the one test-only seam (a CA bundle for the suite's local TLS server). An explicit set, not a
 * denylist: any other key (`PATH`, `TMPDIR`, `SSL_CERT_*`, `LANG`, `LC_ALL`, an unpinned `GIT_*` such as `GIT_EXEC_PATH`,
 * `GIT_OBJECT_DIRECTORY` or `GIT_CONFIG_COUNT`, a loader variable) is refused, so the environment the creator's `PATH` /
 * `SSL_CERT_*` check validated is the environment the child gets.
 */
const EXTRA_ENV_KEYS: ReadonlySet<string> = new Set([
  "GIT_ASKPASS",
  "GIT_INSTALLATION_TOKEN",
  "GIT_USERNAME",
  "GIT_TERMINAL_PROMPT",
  "GIT_TERMINAL_PROGRESS",
  "GIT_CONFIG_NOSYSTEM",
  "GIT_CONFIG_GLOBAL",
  "GIT_SSL_CAINFO",
]);

/** What the two kinds of server-owned git directory differ in. */
interface GitDirEnv {
  readonly gitDir: string;
  /** Only the isolated form reads objects from somewhere else. */
  readonly alternate?: string;
  readonly passthrough: readonly string[];
}

/**
 * The one body behind the three builders below. `extra` may hold ONLY the keys in `EXTRA_ENV_KEYS` (anything else throws, with a
 * static message that names no value). The allowlisted server variables are copied after `extra`, then the shared hardening
 * environment and the pinned keys, so nothing in `extra` can overwrite them. Never reads or spreads `process.env` wholesale.
 */
function gitDirEnv(dir: GitDirEnv, extra: Readonly<Record<string, string>>): NodeJS.ProcessEnv {
  const env: Record<string, string> = {};
  for (const key of Object.keys(extra)) {
    if (!EXTRA_ENV_KEYS.has(key)) throw new Error("hardened git invocation: environment key is not allowed");
    env[key] = extra[key];
  }
  for (const key of dir.passthrough) {
    const value = process.env[key];
    if (value !== undefined) env[key] = value;
  }
  Object.assign(env, GIT_HARDENING_ENV);
  env.GIT_DIR = dir.gitDir;
  if (dir.alternate !== undefined) env.GIT_ALTERNATE_OBJECT_DIRECTORIES = dir.alternate;
  env.GIT_ALLOW_PROTOCOL = HARDENED_ALLOW_PROTOCOL;
  env.HOME = dir.gitDir;
  return env as NodeJS.ProcessEnv;
}

/**
 * The hardened child environment for a git run from an isolated directory (knowledge-base sync). `extra` carries the per-call
 * variables (the askpass wiring).
 */
export function buildIsolatedGitEnv(
  dir: IsolatedPushDir,
  extra: Readonly<Record<string, string>> = {},
): NodeJS.ProcessEnv {
  assertIsolatedPushDir(dir);
  return gitDirEnv(
    { gitDir: dir.gitDir, alternate: dir.alternateObjectDirectory, passthrough: HARDENED_ENV_ALLOWLIST },
    extra,
  );
}

// ---------------------------------------------------------------------------
// The sealed form: the approved push (#14597)
// ---------------------------------------------------------------------------

/** Like `ISOLATED_PUSH_DIR_BRAND`: a guard against a stray value, not against forgery. The shape check on top of it is what holds. */
export const SEALED_PUSH_STORE_BRAND: unique symbol = Symbol("soleur.sealedPushStore");

/**
 * A server-owned git directory that holds everything the approved commit refers to. It was checked after the copy, and it names no
 * other object store: nothing the workspace does afterwards changes what is pushed. Created only by `prepareApprovedPushStore`.
 */
export interface SealedPushStore {
  readonly gitDir: string;
  readonly commitSha: string;
  /** Never present: a store that reads objects from elsewhere is not sealed. */
  readonly alternateObjectDirectory?: never;
  readonly [SEALED_PUSH_STORE_BRAND]: true;
}

const UUID = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
const UUID_ONLY = new RegExp(`^${UUID}$`);
const RUN_NAME = new RegExp(`^run-${UUID}-${UUID}$`);
const FULL_SHA = /^[0-9a-f]{40}$/;
/** `TMPDIR` is forwarded to the sandbox, so no child of an approved push gets it. */
const SEALED_ENV_ALLOWLIST: readonly string[] = HARDENED_ENV_ALLOWLIST.filter((k) => k !== "TMPDIR");

/**
 * `<WORKTREE_ROOT>/.soleur-push`, the one parent of every approved-push directory. It lies under a root the sandbox denies
 * (`workspaceTenantDenyRoots()`). The raw variable is used, as that function does; a relative root and `/` throw.
 */
export function approvedPushRoot(): string {
  const root = process.env.WORKTREE_ROOT || WORKTREE_ROOT_DEFAULT;
  if (!isSafeGitPath(root) || normalize(root) === sep) throw new Error("approved push: the worktree root is not usable");
  return join(root, ".soleur-push");
}

/** `run-<workspace uuid>-<run uuid>` in lower case: the one builder of the name that erasure and the reaper match on. */
export function approvedPushRunName(workspaceId: string, runId: string): string {
  const [ws, run] = [workspaceId.toLowerCase(), runId.toLowerCase()];
  if (!UUID_ONLY.test(ws) || !UUID_ONLY.test(run)) throw new Error("approved push: a run is named by two uuids");
  return `run-${ws}-${run}`;
}

const RUN_ENTRY = new RegExp(`^run-(${UUID})-(${UUID})(?:\\.orphaned-\\d{10,16})*$`);

/** The inverse of {@link approvedPushRunName}, also for a directory that failed removals set aside (`.orphaned-<ms>`, once for each). */
export function parseApprovedPushRunName(name: string): { readonly workspaceId: string; readonly runId: string } | undefined {
  const m = RUN_ENTRY.exec(name);
  return m?.[1] && m[2] ? { workspaceId: m[1], runId: m[2] } : undefined;
}

/** True for `<approvedPushRoot()>/run-<uuid>-<uuid>/<one of leaves>`, spelled exactly like that. */
function isRunSubdirectory(p: unknown, leaves: readonly string[]): p is string {
  if (typeof p !== "string" || !isSafeGitPath(p) || !isCanonicalPath(p)) return false;
  const run = dirname(p);
  return leaves.includes(basename(p)) && RUN_NAME.test(basename(run)) && dirname(run) === approvedPushRoot();
}

/** Throws unless `value` is a branded handle of the exact shape, with a full sha and no trace of another object store. */
export function assertSealedPushStore(value: unknown): asserts value is SealedPushStore {
  const v = value as Partial<SealedPushStore> | null | undefined;
  if (
    typeof v !== "object" ||
    v === null ||
    (v as Record<symbol, unknown>)[SEALED_PUSH_STORE_BRAND] !== true ||
    "alternateObjectDirectory" in v ||
    typeof v.commitSha !== "string" ||
    !FULL_SHA.test(v.commitSha) ||
    !isRunSubdirectory(v.gitDir, ["push.git"])
  ) {
    throw new Error("hardened git invocation requires a sealed push store");
  }
}

/** The environment of the push child of an approved push. There is no way to name another object store. */
export function buildSealedPushEnv(
  store: SealedPushStore,
  extra: Readonly<Record<string, string>> = {},
): NodeJS.ProcessEnv {
  assertSealedPushStore(store);
  return gitDirEnv({ gitDir: store.gitDir, passthrough: SEALED_ENV_ALLOWLIST }, extra);
}

/** The environment of the token-free children that build the store, in either directory of a run. It takes nothing from the caller. */
export function buildPreparationGitEnv(gitDir: string): NodeJS.ProcessEnv {
  if (!isRunSubdirectory(gitDir, ["stage.git", "push.git"])) throw new Error("approved push: not a run directory");
  return gitDirEnv({ gitDir, passthrough: SEALED_ENV_ALLOWLIST }, {});
}

/** What one git child of a worktree snapshot works on (server/worktree-snapshot.ts). */
export interface SnapshotGitTarget {
  /** The server-owned git directory; its config, attributes and alternates file are the server's. */
  readonly gitDir: string;
  /** The user's working tree. Absent for a repository whose folder is gone. */
  readonly workTree?: string;
  /** A private index file inside `gitDir`. */
  readonly indexFile?: string;
}

/**
 * The environment of a git child that reads a user's working tree for a snapshot (ADR-358). Same rule as the isolated push
 * above: git never runs against the user's own `.git`, so their config, hooks, filters and index flags are not read. It has no
 * transport at all, takes no lock in the tree, never fetches a missing object, and treats every path as a literal.
 */
export function buildSnapshotGitEnv(target: SnapshotGitTarget): NodeJS.ProcessEnv {
  const { gitDir, workTree, indexFile } = target;
  if (!isSafeGitPath(gitDir) || !isCanonicalPath(gitDir)) throw new Error("snapshot git: unsafe git directory");
  if (workTree !== undefined && (!isAbsolute(workTree) || isUnder(gitDir, workTree) || isUnder(workTree, gitDir))) {
    throw new Error("snapshot git: unsafe work tree");
  }
  if (indexFile !== undefined && dirname(indexFile) !== gitDir) throw new Error("snapshot git: the index is not private");
  const env: Record<string, string> = {};
  if (process.env.PATH !== undefined) env.PATH = process.env.PATH;
  Object.assign(env, GIT_HARDENING_ENV);
  env.GIT_ATTR_NOSYSTEM = "1";
  env.GIT_OPTIONAL_LOCKS = "0";
  env.GIT_NO_LAZY_FETCH = "1";
  env.GIT_LITERAL_PATHSPECS = "1";
  env.GIT_TERMINAL_PROMPT = "0";
  env.GIT_ALLOW_PROTOCOL = "none";
  env.LC_ALL = "C";
  env.HOME = gitDir;
  env.TMPDIR = gitDir;
  env.GIT_DIR = gitDir;
  if (workTree !== undefined) env.GIT_WORK_TREE = workTree;
  if (indexFile !== undefined) env.GIT_INDEX_FILE = indexFile;
  return env as NodeJS.ProcessEnv;
}
