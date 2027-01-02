// Shared invocation for host-side git: git that the SERVER runs (outside the agent sandbox, with its own
// process environment) in a workspace whose `.git` an agent session can author. Ref #9601; follow-on to the
// git-read hardening. See the ADR-050 2026-11-09 amendment and its 2026-12-31 addendum for what this does and does not close.
//
// A LEAF on purpose: it imports `node:os`, `node:fs`, `node:path` and the hardening constants only, so every consumer
// (session-sync, ensure-workspace-repo, git-data replication, git-auth, inflight-checkpoint, workspace provisioning,
// context queries) can take it without dragging observability, cron or agent-env modules into its graph.
//
// What it closes (measured, git 2.56): fsmonitor / the hooks directory / `config.worktree` / `core.attributesFile` / commit signing /
// a `core.worktree` redirect / a `.git` that is a gitfile, a symlink or carries `commondir` (refused) / the local-exec
// transports (`uploadpack` on a local-path or promisor remote, `ext::`, `core.alternateRefsCommand`) / the download of a
// `fetch.bundleURI` address / on a call without a transport, the fetch git starts for a missing object. The scrubbed
// environment hides secrets from a helper that reads ONLY ITS OWN environment; it gives no secrecy against a helper
// that reads the server's `/proc/<pid>/environ` (same uid), so any executing carrier is a full same-uid compromise.
// What it does NOT close: `filter.*` and `merge.*.driver` helpers, `.git/info/attributes`, repo-config remote / proxy /
// TLS rewriting, and a consumer's own auth variable. Those are pinned by RESIDUAL rows in
// test/host-git-consumers-real-git.test.ts. Also not closed, and pinned by no row: hooks that the config defines
// (`hook.<name>.command`), which git 2.56 runs and the image's 2.47 does not (#15057). It does not isolate host-side git
// from the workspace `.git`; the only structural closure is the isolated-GIT_DIR path, which this file does not touch.
//
// Only `-c key=value` pairs and environment are used, never a new global option: the built image's git version is
// not measured here and an unknown global option exits 129 on git 2.38/2.39.
import { accessSync, constants, lstatSync, readdirSync, statSync, type Stats } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { isAbsolute, join, resolve } from "node:path";
import { GIT_HARDENING_ARGS, GIT_HARDENING_ENV } from "./inngest/functions/_git-hardening";

/**
 * The image-owned, identity-only global gitconfig (created by the Dockerfile; the agent sandbox binds it read-only).
 * It rides `GIT_CONFIG_GLOBAL` instead of `/dev/null` so a workspace with no local identity can still commit; a
 * workspace's own local identity still beats it (local > global).
 */
export const AGENT_GIT_GLOBAL_CONFIG = "/usr/local/share/soleur/agent.gitconfig";

/**
 * #12757 — every cron child-process env (agent, script, server-side git) carries this, spread LAST, so HOME's
 * writable ~/.gitconfig (and ~/.config/git/config) and the system gitconfig are never read. The file holds the same
 * identity as today and nothing else: no command-scope config pairs (out of scope; command-scope config beats local
 * identity).
 *
 * Every cron env literal under server/inngest must end with ...CRON_GIT_CONFIG_PIN. Enforced by
 * test/server/inngest/cron-spawn-git-config-pin.test.ts.
 */
export const CRON_GIT_CONFIG_PIN: Readonly<{ GIT_CONFIG_GLOBAL: string; GIT_CONFIG_NOSYSTEM: "1" }> = Object.freeze({
  GIT_CONFIG_GLOBAL: AGENT_GIT_GLOBAL_CONFIG,
  GIT_CONFIG_NOSYSTEM: "1",
});

/**
 * #12757 (CTO G2/H1) — git treats a missing/unreadable global as empty, so a broken identity file is silent (cron
 * commits then fail "Author identity unknown"). Reads the filesystem; uncached on purpose: re-probed per call.
 */
export function agentGitConfigReadable(path: string = AGENT_GIT_GLOBAL_CONFIG): boolean {
  try {
    accessSync(path, constants.R_OK);
    return true;
  } catch {
    return false;
  }
}

/** #12757 (CTO H4) — the XDG ignore/attributes defaults are read whatever GIT_CONFIG_GLOBAL says (residual G3). */
export function xdgGitResidualPresent(home: string = homedir()): boolean {
  return ["ignore", "attributes"].some((f) => {
    try {
      return statSync(join(home, ".config/git", f)).isFile();
    } catch {
      return false;
    }
  });
}

/** #12757 (CTO H5) — pin an env, but keep a caller's stricter /dev/null global (F-A). */
export function withCronGitConfigPin(env: NodeJS.ProcessEnv): NodeJS.ProcessEnv {
  return env.GIT_CONFIG_GLOBAL === "/dev/null" ? { ...env, GIT_CONFIG_NOSYSTEM: "1" } : { ...env, ...CRON_GIT_CONFIG_PIN };
}

export type BaseEnv = Readonly<Record<string, string | undefined>>;

/** `GIT_ALLOW_PROTOCOL` for a call that must never open a network or local-exec transport (local-only consumers). */
export const ALLOW_PROTOCOL_NONE = "none";

/** Closed, path-free sub-reason for a `git-dir-shape` refusal (diagnosable in telemetry without SSH, #13347). */
export type HostGitDirShapeDetail =
  | "not-dir"
  | "stat-error"
  | "readdir-error"
  | "symlink"
  | "walk-depth"
  | "walk-entries"
  | "redirect-commondir"
  | "redirect-alternates"
  | "redirect-http-alternates"
  | "redirect-grafts";

/** Thrown when a call is refused before git runs. The message never carries a path (it is mirrored to Sentry). */
export class HostGitRefusedError extends Error {
  constructor(
    readonly reason: "git-dir-shape" | "cwd" | "extra-env" | "args",
    readonly detail?: HostGitDirShapeDetail,
  ) {
    super(detail ? `host git refused: ${reason} (${detail})` : `host git refused: ${reason}`);
    this.name = "HostGitRefusedError";
  }
}

/**
 * Whether the timeout of `execFile` cut off the output of a git that ended well (#15006). When the timeout finds a child that has
 * just ended, Node drops its unread output and still reports exit 0, so a read looks answered: no branch, no deleted files.
 * Exit 1 (a "no") rejects already. What a write did is done, so the GitHub and store runners ask this for reads only.
 * `runWorkspaceLocalGit` (without `killAfterTermMs`) and `runIsolatedGitLocal` ask for every verb: there a write that was done can
 * read as a timeout, and the caller reports a failure.
 * (A mocked `execFile` may return no child.)
 */
export function outputWasCutOff(child: { readonly stdout: { readonly readableEnded: boolean } | null } | undefined): boolean {
  return child?.stdout?.readableEnded === false;
}

/**
 * True iff `st` (MUST come from `lstatSync`, never `statSync`) is a 0-byte plain regular single-link file:
 * the exact inert anchor vendored Claude CLI (`@anthropic-ai/claude-agent-sdk` 0.3.321, still so on 0.3.354) pre-creates at
 * `.git/objects/info/alternates` for Linux bwrap `--ro-bind`. Rejects symlinks, directories, FIFOs/sockets/devices,
 * non-empty files (even 1 byte), and hardlinks (`nlink !== 1`, which could mutate the same inode from another link).
 */
export function isInertSandboxAlternatesAnchor(st: Pick<Stats, "isSymbolicLink" | "isFile" | "size" | "nlink">): boolean {
  return !st.isSymbolicLink() && st.isFile() && st.size === 0 && st.nlink === 1;
}

// The only variables a call-site may add. Anything else (a protected helper-owned name, an unknown GIT_ name, a
// secret-shaped name) is refused, so a caller cannot undo `GIT_CONFIG_GLOBAL`, `GIT_DIR`, `GIT_ALLOW_PROTOCOL` etc.
const ALLOWED_EXTRA_ENV: ReadonlySet<string> = new Set([
  "GIT_ASKPASS",
  "GIT_INSTALLATION_TOKEN",
  "GIT_USERNAME",
  "GIT_SSH_COMMAND",
  "GIT_TERMINAL_PROMPT",
  "GIT_TERMINAL_PROGRESS",
  "GIT_INDEX_FILE",
  "GIT_AUTHOR_NAME",
  "GIT_AUTHOR_EMAIL",
  "GIT_AUTHOR_DATE",
  "GIT_COMMITTER_NAME",
  "GIT_COMMITTER_EMAIL",
  "GIT_COMMITTER_DATE",
]);

// Names an extra may never carry: anything secret-shaped, a GitHub/Anthropic/Doppler credential namespace, or a git
// location variable (a git child honours GIT_DIR over cwd and -C).
const FORBIDDEN_EXTRA_RE = /TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|API_?KEY|PRIVATE|^GH_|^GITHUB_|^ANTHROPIC|^DOPPLER|^GIT_/i;
const EXTRA_NAME_RE = /^[A-Z][A-Z0-9_]*$/;

/**
 * The environment of a scrubbed child. An ALLOWLIST from the base environment (PATH, LANG, LC_ALL, TMPDIR, HOME)
 * plus explicit extras; nothing else is inherited, so a helper that reads only its own environment sees no installation
 * token, API key or Doppler credential (a same-uid helper can still read the server's /proc environ). HOME is NOT the real home (no `~/.config/gh`, no git config): it is the
 * temp dir.
 */
export function buildScrubbedEnv(extra: Readonly<Record<string, string>>, base: BaseEnv = process.env): Record<string, string> {
  const env: Record<string, string> = {
    PATH: base.PATH ?? "/usr/bin:/bin",
    LANG: base.LANG ?? "C.UTF-8",
    LC_ALL: "C.UTF-8",
    TMPDIR: tmpdir(),
    HOME: tmpdir(),
  };
  for (const [name, value] of Object.entries(extra)) {
    if (!EXTRA_NAME_RE.test(name) || FORBIDDEN_EXTRA_RE.test(name) || typeof value !== "string" || value.includes("\u0000")) {
      throw new Error("scrubbed env: refused an extra variable");
    }
    env[name] = value;
  }
  return env;
}

// Passed through only on the https arm and only when SET in the server's environment (it is not agent-writable).
// Production sets none of them today, so this is a no-op there; it keeps TLS / proxy behaviour unchanged if one is ever set.
const PASSTHROUGH_KEYS = [
  "SSL_CERT_FILE",
  "SSL_CERT_DIR",
  "GIT_SSL_CAINFO",
  "HTTPS_PROXY",
  "https_proxy",
  "NO_PROXY",
  "no_proxy",
] as const;

/** Drop empty and non-absolute PATH entries: an empty entry means the current directory, which is the workspace. */
function absolutePath(path: string): string {
  const kept = path.split(":").filter((entry) => entry.startsWith("/"));
  return kept.length > 0 ? kept.join(":") : "/usr/bin:/bin";
}

// Helper-only arguments (the shared `GIT_HARDENING_ARGS` is not edited):
//  - `safe.bareRepository=explicit`: a bare repository committed into a workspace is a working config carrier;
//  - `protocol.ext.allow=never`: repo config can switch the `ext::` transport on, which runs a shell on fetch;
//  - signing off: a planted `gpg.program` runs on `commit` under the shared arguments (measured);
//  - `core.alternateRefsCommand=` (empty): with `objects/info/alternates`, a planted command runs on fetch (measured);
//  - `fetch.bundleURI=` (empty): git downloads a planted address on fetch, before it checks the transport, and answers that
//    host's login request with the call's credentials (measured).
const HOST_GIT_EXTRA_ARGS: readonly string[] = [
  "-c",
  "safe.bareRepository=explicit",
  "-c",
  "protocol.ext.allow=never",
  "-c",
  "commit.gpgsign=false",
  "-c",
  "tag.gpgsign=false",
  "-c",
  "core.alternateRefsCommand=",
  "-c",
  "fetch.bundleURI=",
];

export interface HostGitOpts {
  /**
   * The workspace root, for every working-tree command (omit for `clone` and `init`; a `cwd` with those is refused).
   * Must be absolute. Sets `GIT_WORK_TREE`, `GIT_DIR` and `GIT_COMMON_DIR` to the workspace itself: a `core.worktree`
   * in the repo config otherwise points git at ANOTHER directory (measured: `-c core.worktree=` does not undo it, the
   * environment variable does), and a `.git` gitfile, symlink or `commondir` points it at another repository's store.
   * Those three shapes are refused (see {@link HostGitRefusedError}); an absent `.git` is not refused here, git fails
   * closed on the missing `GIT_DIR`.
   */
  cwd?: string;
  /**
   * Merged AFTER the scrub: the call-site's own auth variables (`GIT_ASKPASS`, `GIT_INSTALLATION_TOKEN`,
   * `GIT_SSH_COMMAND`, author identity, a temp `GIT_INDEX_FILE`). Code-authored, never agent-authored. Only the names in
   * the allowlist above are accepted; any other name throws.
   */
  extraEnv?: Readonly<Record<string, string>>;
  /**
   * `GIT_ALLOW_PROTOCOL`, REQUIRED on every call: `https` for the installation-auth arm, `ssh` for the key-auth arm,
   * {@link ALLOW_PROTOCOL_NONE} for every local-only consumer. Blocks a repo-config-switched local-exec transport,
   * including a promisor remote or a `file` remote reached from a local verb. It does not stop an https rewrite toward
   * an attacker host (a RESIDUAL). Exactly {@link ALLOW_PROTOCOL_NONE} also sets `GIT_NO_LAZY_FETCH=1`: a missing object is
   * reported as missing, with no attempt to fetch it.
   */
  allowProtocol: string;
  /**
   * `GIT_NO_LAZY_FETCH=1` for a call that has a transport (#15006, R9): it may fetch what its own arguments name, and nothing
   * from a promisor remote in the workspace's config. A fetch into a copy that an agent works in sets it.
   */
  noLazyFetch?: boolean;
  /** The global gitconfig (identity). Tests only; defaults to {@link AGENT_GIT_GLOBAL_CONFIG}. */
  globalConfig?: string;
  /**
   * `GIT_SHALLOW_FILE` for a `push` from a workspace (#15060): an absolute path to a file that replaces `.git/shallow` for
   * this one process. Refused for every other subcommand, without `cwd` and with a relative path: a fetch that runs with a
   * false view of history writes it down. Its only caller is `gitWithPrivateKeyAuth`, which writes and removes the file.
   * Deliberately not in the `extraEnv` allowlist, which has no idea of the subcommand (ADR-050, 2027-01-01 addendum).
   */
  pushShallowFile?: string;
}

export interface HostGitInvocation {
  args: string[];
  env: NodeJS.ProcessEnv;
}

/** Global (pre-subcommand) options a call may carry: git's own `-C <path>` / `-c <k=v>` and the two argument-less ones the shared block uses. */
const ALLOWED_GLOBAL_FLAGS: ReadonlySet<string> = new Set(["--no-replace-objects", "--no-optional-locks", "--no-pager"]);

/**
 * The subcommand and the index it sits at. Everything BEFORE it must be `-C <v>`, `-c <v>` or an allowed argument-less flag;
 * any other dash token (`--git-dir`, `--work-tree`, `--namespace`, `--attr-source <v>`, `--config-env <v>` ...) is refused, because
 * a global `--git-dir` / `--work-tree` outranks the pinned GIT_DIR / GIT_WORK_TREE (measured) and an unknown global that takes a
 * separate value would hide one from a scan (`--attr-source HEAD --git-dir=X rev-parse` reads HEAD as the subcommand).
 * (`rev-parse --git-dir` is a subcommand option, after the subcommand, and is fine.)
 */
export function subcommandOf(args: readonly string[]): { sub: string | undefined; at: number } {
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === "-C" || a === "-c") {
      i++;
      continue;
    }
    if (a.startsWith("-")) {
      if (ALLOWED_GLOBAL_FLAGS.has(a)) continue;
      throw new HostGitRefusedError("args");
    }
    return { sub: a, at: i };
  }
  return { sub: undefined, at: args.length };
}

function enoent(err: unknown): boolean {
  return typeof err === "object" && err !== null && (err as { code?: string }).code === "ENOENT";
}

// Files whose presence redirects or rewrites what git reads from ANOTHER repository's store. No server code writes
// them in a workspace (the isolated push creator refuses the alternates pair, with the same strict 0-byte anchor
// exception for `objects/info/alternates` — see ADR-050 2026-12-13 addendum).
const REDIRECTING_GIT_FILES: ReadonlyArray<readonly [string, HostGitDirShapeDetail]> = [
  ["commondir", "redirect-commondir"],
  ["objects/info/alternates", "redirect-alternates"],
  ["objects/info/http-alternates", "redirect-http-alternates"],
  ["info/grafts", "redirect-grafts"],
];

const MAX_WALK_DEPTH = 8;
const MAX_WALK_ENTRIES = 20_000; // a workspace with more loose refs/reflog files than this is refused, not walked unbounded

/** Optional test seam for {@link assertWorkspaceGitShape}; production callers pass nothing. */
export interface WorkspaceGitShapeLimits {
  readonly maxWalkEntries?: number;
}

/**
 * Refuse a workspace whose `.git` is not a plain directory (a gitfile or a symlink points at another repository), whose
 * first-level entries, ANY entry under `refs/` or `logs/` (walked recursively), or the children of `objects/`, are symlinks
 * (measured: a symlinked `refs`, `refs/heads/<x>`, `logs/HEAD` or `objects` wrote a ref, a reflog line or a blob into another
 * repository under the pinned GIT_DIR), or that carries `commondir`, `objects/info/http-alternates`, `info/grafts`, or any
 * `objects/info/alternates` that is not a 0-byte plain single-link regular file ({@link isInertSandboxAlternatesAnchor}).
 * An absent `.git` passes: the pinned `GIT_DIR` then names a path that does not exist and git fails closed.
 * A PREFLIGHT, not a structural control, and a live agent defeats it quickly: a second process swapping a `refs/heads`
 * symlink in after the check hit within 87 ms (measured), because git follows the path for the whole run. Pinning
 * GIT_DIR/GIT_COMMON_DIR does not stop `commondir` or a swapped symlink. Not examined: symlinks below `objects/<xx>/`, and
 * `modules/`. Same family as
 * `probeGitWorktreeShape` (git-worktree-validity.ts), whose semantics differ (an absent `.git` is invalid there).
 */
export function assertWorkspaceGitShape(cwd: string, limits?: WorkspaceGitShapeLimits): void {
  const gitDir = join(cwd, ".git");
  const requested = limits?.maxWalkEntries;
  const maxEntries =
    typeof requested === "number" && Number.isFinite(requested) && requested > 0
      ? Math.min(Math.floor(requested), MAX_WALK_ENTRIES)
      : MAX_WALK_ENTRIES;
  function refuse(detail: HostGitDirShapeDetail): never {
    throw new HostGitRefusedError("git-dir-shape", detail);
  }
  try {
    const st = lstatSync(gitDir);
    if (st.isSymbolicLink()) refuse("symlink");
    if (!st.isDirectory()) refuse("not-dir");
  } catch (err) {
    if (err instanceof HostGitRefusedError) throw err;
    if (enoent(err)) return;
    refuse("stat-error");
  }
  let entries;
  try {
    entries = readdirSync(gitDir, { withFileTypes: true });
  } catch {
    refuse("readdir-error");
  }
  for (const e of entries) if (e.isSymbolicLink()) refuse("symlink");
  // refs/ and logs/ hold only small ref and reflog files: walk them fully. objects/ is fan-out directories: one level.
  let visited = 0;
  const walk = (dir: string, depth: number): void => {
    if (depth > MAX_WALK_DEPTH) refuse("walk-depth");
    let children;
    try {
      children = readdirSync(dir, { withFileTypes: true });
    } catch (err) {
      if (enoent(err)) return;
      refuse("readdir-error");
    }
    for (const c of children) {
      if (++visited > maxEntries) refuse("walk-entries");
      if (c.isSymbolicLink()) refuse("symlink");
      if (c.isDirectory()) walk(join(dir, c.name), depth + 1);
    }
  };
  for (const sub of ["refs", "logs"]) if (entries.some((e) => e.name === sub && e.isDirectory())) walk(join(gitDir, sub), 0);
  if (entries.some((e) => e.name === "objects" && e.isDirectory())) {
    let children;
    try {
      children = readdirSync(join(gitDir, "objects"), { withFileTypes: true });
    } catch {
      refuse("readdir-error");
    }
    for (const c of children) if (c.isSymbolicLink()) refuse("symlink");
  }
  for (const [rel, detail] of REDIRECTING_GIT_FILES) {
    let st: Stats;
    try {
      st = lstatSync(join(gitDir, rel));
    } catch (err) {
      if (enoent(err)) continue;
      refuse("stat-error");
    }
    if (rel === "objects/info/alternates" && isInertSandboxAlternatesAnchor(st)) continue;
    refuse(detail);
  }
}

/**
 * The argv and environment for one host-side git invocation. `args` is the hardening block followed by the
 * caller's own `args` (a caller that needs `-c credential.helper=` passes it inside `args`, after the block).
 */
export function hostGitInvocation(args: readonly string[], opts: HostGitOpts): HostGitInvocation {
  const scrubbed = buildScrubbedEnv({}, process.env);
  const env: Record<string, string> = {
    ...scrubbed,
    PATH: absolutePath(scrubbed.PATH),
    ...GIT_HARDENING_ENV,
    GIT_CONFIG_GLOBAL: opts.globalConfig ?? AGENT_GIT_GLOBAL_CONFIG,
    GIT_CONFIG_NOSYSTEM: "1",
    GIT_TERMINAL_PROMPT: "0",
    GIT_ALLOW_PROTOCOL: opts.allowProtocol,
  };
  // For a missing object git starts a fetch child when the repo config names a promisor remote. The variable stops that child.
  // The empty bundle address (HOST_GIT_EXTRA_ARGS) stops a download that git makes before it checks the transport. The
  // transport ban alone is not enough. Whether it stops that download depends on the curl library: 8.23 ignores git's empty
  // protocol list, 8.5 and 8.14 obey it (measured). And a child that refuses the transport can end git with SIGPIPE, which
  // callers read as "git never answered". An older git may not know the variable, so the ban and the argument stay.
  if (opts.allowProtocol === ALLOW_PROTOCOL_NONE || opts.noLazyFetch === true) env.GIT_NO_LAZY_FETCH = "1";
  let sub: string | undefined;
  if (opts.cwd !== undefined) {
    if (opts.cwd === "" || !isAbsolute(opts.cwd)) throw new HostGitRefusedError("cwd");
    sub = subcommandOf(args).sub; // throws HostGitRefusedError("args") on an unexpected global option
    if (sub === "clone" || sub === "init") throw new HostGitRefusedError("cwd");
  }
  if (opts.pushShallowFile !== undefined) {
    if (
      typeof opts.pushShallowFile !== "string" ||
      opts.pushShallowFile.includes("\u0000") ||
      opts.cwd === undefined ||
      !isAbsolute(opts.pushShallowFile) ||
      sub !== "push"
    ) {
      throw new HostGitRefusedError("extra-env");
    }
    env.GIT_SHALLOW_FILE = opts.pushShallowFile;
  }
  if (opts.cwd !== undefined) {
    const cwd = resolve(opts.cwd);
    assertWorkspaceGitShape(cwd);
    env.GIT_WORK_TREE = cwd;
    env.GIT_DIR = join(cwd, ".git");
    env.GIT_COMMON_DIR = join(cwd, ".git");
  }
  // TLS / proxy keys only on the https arm: nothing else dials a proxy or reads a CA bundle.
  if (opts.allowProtocol === "https") {
    for (const key of PASSTHROUGH_KEYS) {
      const value = process.env[key];
      if (value !== undefined && value !== "") env[key] = value;
    }
  }
  for (const [name, value] of Object.entries(opts.extraEnv ?? {})) {
    if (!ALLOWED_EXTRA_ENV.has(name) || typeof value !== "string" || value.includes("\u0000")) {
      throw new HostGitRefusedError("extra-env");
    }
    env[name] = value;
  }
  return { args: [...GIT_HARDENING_ARGS, ...HOST_GIT_EXTRA_ARGS, ...args], env: env as NodeJS.ProcessEnv };
}
