// ---------------------------------------------------------------------------
// GIT_ASKPASS-based authenticated git invocation.
//
// Replaces the legacy `credential.helper=!<path>` pattern that silently
// fell through to a terminal prompt when the helper could not be exec'd
// (e.g., /tmp mounted noexec), producing the user-facing "could not read
// Username for 'https://github.com': No such device or address" error.
//
// Key design choices:
//   * Askpass script body is FIXED (no interpolation). Token is passed via
//     the `GIT_INSTALLATION_TOKEN` env var and `printf`'d from the script.
//     Eliminates shell-injection regardless of token format drift.
//   * `-c credential.helper=` prefix on every invocation clears inherited
//     helpers so GIT_ASKPASS is the authoritative credential path.
//   * `GIT_TERMINAL_PROMPT=0` converts silent fall-through into a
//     deterministic "terminal prompts disabled" stderr — pattern-matchable.
//   * Script file lives in $HOME (writeable by the runtime user per our
//     Dockerfile's `useradd -m soleur`), falling back to /tmp only for
//     local-dev ergonomics.
// ---------------------------------------------------------------------------

import { accessSync, constants, unlinkSync, writeFileSync } from "fs";
import { gitDataKeyFileContents } from "./git-data-key";
import { writeSessionFileSafely } from "./session-file-write";
import { randomUUID } from "crypto";
import { join } from "path";
import { execFile, execFileSync, type ChildProcess } from "child_process";
import { promisify } from "util";
import { createChildLogger } from "./logger";
import { reportSilentFallback } from "./observability";
import { generateInstallationToken } from "./github-app";
import { tokenScopeOptions, type GitHubTokenScope } from "./github-token-scope";
import { GIT_DATA_HOST_KEY_PIN_RE } from "./git-data-host-key-pin-shape";
import { assertWorkspaceGitShape, hostGitInvocation, outputWasCutOff, subcommandOf } from "./host-git";
import {
  HARDENED_GIT_ARGS,
  assertIsolatedPushDir,
  assertSealedPushStore,
  buildIsolatedGitEnv,
  buildSealedPushEnv,
  type IsolatedPushDir,
  type SealedPushStore,
} from "./git-hardened-env";
import { APPROVED_PUSH_LIMITS } from "./approved-push-runs";

const execFileAsync = promisify(execFile);

/** `ls-remote` is the one verb here whose output is the answer: a list that was cut off would read as "no such branch" (#15006). */
function refuseCutOffListing(args: readonly string[], child: ChildProcess | undefined, sub = args[0]): void {
  if (sub === "ls-remote" && outputWasCutOff(child)) {
    throw Object.assign(new Error("git did not answer in time"), { killed: true, signal: "SIGTERM" });
  }
}

const log = createChildLogger("git-auth");

const ASKPASS_SCRIPT_BODY = `#!/bin/sh
case "$1" in
  Username*) printf '%s' "\${GIT_USERNAME:-x-access-token}" ;;
  Password*) printf '%s' "\${GIT_INSTALLATION_TOKEN}" ;;
esac
`;

// Permissive installation-token format check. GitHub does not document the
// exact charset/length, so `git-auth.ts › gitWithInstallationAuth()`
// log-warns (never throws) on mismatch — a strict validator is a latent
// outage class the day GitHub extends the format. The vendor-recommended
// shape is `ghs_[A-Za-z0-9.\-_]{36,}`; the canonical alphabet used below is
// a strict superset of it, and the `{36,}` floor deliberately carries NO
// ceiling — the vendor documents variable length, and issued tokens have
// run ~390-520 chars (`ghs_<APPID>_<JWT>`), so the retired `{30,128}` bound
// rejected every real token by LENGTH alone and the warn fired on every
// call, training readers to ignore a real malformation warn. With the
// ceiling gone, the warn doubles as a vendor-rotation tripwire: silence on
// every call means the issued shape still holds, a fresh warn storm means
// GitHub drifted again.
const TOKEN_FORMAT_RE = /^ghs_[A-Za-z0-9._~+/=-]{36,}$/;

// Prepended to every `git` invocation so inherited `credential.helper`
// configurations (system, global, or per-repo) can never win over
// `GIT_ASKPASS`. Per `man gitcredentials`, credential helpers are tried
// BEFORE GIT_ASKPASS — clearing the list here makes the askpass
// authoritative. Git ≥ 2.9 treats `credential.helper=` (empty) as the
// clear sentinel; the node:22-slim runtime ships git ≥ 2.39.
const HELPER_RESET: readonly string[] = ["-c", "credential.helper="];

// `GIT_ALLOW_PROTOCOL` for the two network arms of the shared host-git invocation (server/host-git.ts): the installation
// arm only ever talks https to GitHub, the key-auth arm only ssh to the git-data host. A repo-config-switched local-exec
// transport (`uploadpack` on a local-path remote, `ext::`) is refused. This does NOT stop an https rewrite toward an
// attacker host (a measured RESIDUAL pinned in test/host-git-consumers-real-git.test.ts).
export const LEGACY_ALLOW_PROTOCOL = "https";
export const KEY_AUTH_ALLOW_PROTOCOL = "ssh";

function isWriteable(dir: string): boolean {
  try {
    accessSync(dir, constants.W_OK | constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

function getAskpassDir(): string {
  const home = process.env.HOME;
  if (home && isWriteable(home)) return home;
  return "/tmp";
}

/**
 * Write the fixed-body askpass script to a unique path UNDER `dir`,
 * mode `0o700`, returning the absolute path. The caller owns cleanup via
 * `cleanupAskpassScript`.
 *
 * The script body is byte-identical across invocations (single-sourced from
 * `ASKPASS_SCRIPT_BODY`) — the token is read from the child process's
 * `GIT_INSTALLATION_TOKEN` env var, NOT interpolated into the file, so no
 * shell escaping is required regardless of token contents and the token never
 * lands on disk.
 *
 * `filename` defaults to a dot-prefixed `.askpass-<uuid>.sh` (the server-side
 * `$HOME` path uses this — unique per invocation, never collides). The cc
 * in-sandbox path passes a FIXED name and writes into the repo's `.git/`
 * directory so the helper is reused per workspace (no per-dispatch
 * accumulation, concurrency-safe — the body is identical and token-free) and
 * can never be staged by `git add` (`.git/` is outside the working tree). The
 * server-side `gitWithInstallationAuth` path writes to `$HOME` via
 * `writeAskpassScript()` below, which delegates here so the body stays
 * single-sourced (drift-free).
 */
export function writeAskpassScriptTo(dir: string, filename?: string): string {
  // #11637 PR-3b2 review B2 (security F-2): through the one safe writer, never a path-following `writeFileSync`. The cc
  // directory is agent-writable, so a planted symlink at the fixed name is replaced, never written through.
  return writeSessionFileSafely(dir, filename ?? `.askpass-${randomUUID()}.sh`, ASKPASS_SCRIPT_BODY, 0o700);
}

/**
 * Write a fixed-body askpass script to a unique path in $HOME (server-side
 * `gitWithInstallationAuth` path). Delegates to `writeAskpassScriptTo` so the
 * body is single-sourced. Returns the absolute path; caller owns cleanup.
 */
export function writeAskpassScript(): string {
  return writeAskpassScriptTo(getAskpassDir());
}

/**
 * Best-effort unlink. Swallows ENOENT and permission errors so callers
 * can use this inside a `finally` without a nested try/catch.
 */
export function cleanupAskpassScript(scriptPath: string): void {
  try {
    unlinkSync(scriptPath);
  } catch {
    // Best-effort — a leaked 0o700 file is low-severity because the path
    // is unpredictable and the token TTL is 1h.
  }
}

export interface GitExecOptions {
  cwd?: string;
  timeout?: number;
  /** Aborts the child (passed straight to `execFile`). */
  signal?: AbortSignal;
  /**
   * Opt-in hardened form (#11636, the knowledge-base sync; the approved push uses `sealed`): run from a server-created isolated bare GIT_DIR (the branded
   * `IsolatedPushDir` from `createIsolatedPushDir`), never against the workspace `.git`. The child gets the shared git
   * hardening args, the unscoped proxy / extra-header resets, a `https`-only transport clamp, an ALLOWLISTED environment
   * (never `process.env`), `GIT_DIR` = the isolated directory, the workspace object store as the only alternate, and
   * `HOME` = the isolated directory (the askpass script is written inside it). The value is validated at runtime BEFORE any
   * token is minted (a stray `true`, an unbranded object or an unsafe path refuses), and a caller-supplied `cwd` is refused:
   * the child's cwd is the isolated directory. Unset uses the shared host-git invocation (hardening arguments, a
   * scrubbed environment, https-only transport); it still reads the workspace `.git` (ADR-050 2026-11-09 addendum).
   */
  hardened?: IsolatedPushDir;
  /**
   * The approved cc push (#14597): run from a store that is complete on its own, after a token request that an end event can stop.
   * Never together with `hardened`, a `cwd` or a `signal` (an end event must not reach a push that has started).
   */
  sealed?: SealedPushCall;
  /**
   * No fetch from a promisor remote of the workspace's config (`HostGitOpts.noLazyFetch`; #15006, R9, S15). Legacy form only: a call
   * with `hardened` or `sealed` runs in no workspace and ignores it.
   */
  noLazyFetch?: boolean;
  /**
   * The token names this repository and these permissions only (#14893). Absent: a push asks for the whole installation and every
   * other verb for `GIT_READ_TOKEN_PERMISSIONS`. A present key without a value refuses, so a lost scope never widens a token.
   */
  scope?: GitHubTokenScope;
}

/** What the approved push hands to `gitWithInstallationAuth`. */
export interface SealedPushCall {
  readonly store: SealedPushStore;
  /** Stops the token request. It never reaches the push child. */
  readonly signal: AbortSignal;
  /**
   * Called once, directly before the child is started, in the same synchronous step. It throws when the run was ended meanwhile;
   * once it has returned, the outcome of a failure is unknown ("may or may not have been pushed").
   */
  readonly onStart: () => void;
}

/**
 * What every verb except `push` asks for (#12668). Git runs in a directory the
 * agent can write, so a planted `url.<x>.insteadOf` or merge driver can receive
 * the token; it must not be able to change anything. It still covers every
 * repository of the installation.
 */
export const GIT_READ_TOKEN_PERMISSIONS: Readonly<Record<string, string>> = Object.freeze({ contents: "read" });

/** Why the token request of an approved push failed. Closed: it goes into an event and a log line. */
export type PushMintFailure = "http_401" | "http_403" | "http_404" | "http_422" | "http_5xx" | "network" | "timeout" | "other";

/** No token was minted, so nothing was pushed. The original error is dropped: its text is not ours. */
export class PushMintError extends Error {
  constructor(readonly reason: PushMintFailure) {
    super("The installation token for the push could not be requested");
    this.name = "PushMintError";
  }
}

function classifyMintFailure(err: unknown, scoped: boolean): PushMintFailure {
  const e = err as { name?: unknown; message?: unknown } | null | undefined;
  if (e?.name === "TimeoutError") return "timeout";
  if (e instanceof TypeError) return "network"; // what `fetch` rejects with when there is no response
  const status = /request failed: (\d{3})$/.exec(typeof e?.message === "string" ? e.message : "")?.[1];
  if (status === "401" || status === "403" || status === "404") return `http_${status}`;
  // The app is not on the one repository a scoped request names, or lacks a permission it asks for. Without a scope it says neither.
  if (status === "422" && scoped) return "http_422";
  return status?.startsWith("5") ? "http_5xx" : "other";
}

/** The token request of the sealed form: bounded, and over as soon as the run is ended even if the request does not listen. */
async function mintForSealedPush(installationId: number, runSignal: AbortSignal, scope?: GitHubTokenScope): Promise<string> {
  const limit = new AbortController();
  const timer = setTimeout(() => limit.abort(new DOMException("timeout", "TimeoutError")), APPROVED_PUSH_LIMITS.mintMs);
  const signal = AbortSignal.any([runSignal, limit.signal]);
  let onAbort: (() => void) | undefined;
  try {
    const aborted = new Promise<never>((_resolve, reject) => {
      onAbort = () => reject(signal.reason);
      if (signal.aborted) onAbort();
      else signal.addEventListener("abort", onAbort, { once: true });
    });
    const limits = scope ? tokenScopeOptions(scope) : {};
    return await Promise.race([generateInstallationToken("customer", installationId, { ...limits, signal }), aborted]);
  } catch (err) {
    if (runSignal.aborted) throw runSignal.reason;
    throw new PushMintError(classifyMintFailure(limit.signal.aborted ? limit.signal.reason : err, scope !== undefined));
  } finally {
    clearTimeout(timer);
    if (onAbort) signal.removeEventListener("abort", onAbort);
  }
}

/**
 * Classify git stderr into a stable error code so UI and API layers can
 * render actionable copy instead of raw stderr. Codes are preserved verbatim
 * between the error-wrapping site and the UX map in FailedState.
 */
export type GitErrorCode =
  | "AUTH_FAILED"
  | "REPO_NOT_FOUND"
  | "REPO_ACCESS_REVOKED"
  | "CLONE_NETWORK_ERROR"
  | "CLONE_TIMEOUT"
  | "CLONE_UNKNOWN";

/**
 * Runtime allowlist of known error codes. Used by the read path
 * (`/api/repo/status/route.ts#parseErrorPayload`) to coerce unknown
 * codes to `undefined` so the UI falls back to generic copy rather
 * than a blank headline.
 */
export const GIT_ERROR_CODES: readonly GitErrorCode[] = [
  "AUTH_FAILED",
  "REPO_NOT_FOUND",
  "REPO_ACCESS_REVOKED",
  "CLONE_NETWORK_ERROR",
  "CLONE_TIMEOUT",
  "CLONE_UNKNOWN",
] as const;

export function isGitErrorCode(value: unknown): value is GitErrorCode {
  return (
    typeof value === "string" &&
    (GIT_ERROR_CODES as readonly string[]).includes(value)
  );
}

/**
 * Thrown by authenticated git operations on failure. Carries both a
 * machine-readable `errorCode` for UX routing and the sanitized `rawStderr`
 * for support-use collapsibles.
 */
export class GitOperationError extends Error {
  public readonly errorCode: GitErrorCode;
  public readonly rawStderr: string;

  constructor(errorCode: GitErrorCode, rawStderr: string, userMessage?: string) {
    super(userMessage ?? `Git ${errorCode.toLowerCase().replace(/_/g, " ")}`);
    this.name = "GitOperationError";
    this.errorCode = errorCode;
    this.rawStderr = rawStderr;
  }
}

/**
 * Classify a git stderr buffer into a GitErrorCode. Returns CLONE_UNKNOWN
 * when no pattern matches — callers preserve the raw stderr for support.
 * Uses case-insensitive substring matching; git emits stable English
 * stderr strings even with the user's locale set.
 */
export function classifyGitError(stderr: string): GitErrorCode {
  const s = stderr;
  if (
    /terminal prompts disabled|could not read Username|could not read Password|Authentication failed|HTTP 401|HTTP 403/i.test(
      s,
    )
  ) {
    return "AUTH_FAILED";
  }
  if (/repository .* not found|HTTP 404/i.test(s)) {
    return "REPO_NOT_FOUND";
  }
  if (
    /Could not resolve host|Connection timed out|Network is unreachable|Connection refused|Operation timed out/i.test(
      s,
    )
  ) {
    return "CLONE_NETWORK_ERROR";
  }
  if (/timeout exceeded|signal SIGTERM/i.test(s)) {
    return "CLONE_TIMEOUT";
  }
  return "CLONE_UNKNOWN";
}

/**
 * Strip absolute filesystem paths from git stderr before it is returned
 * to the client, so server-side layout (workspace root, helper path) is
 * not leaked through `repo_error`.
 */
export function sanitizeGitStderr(raw: string): string {
  return raw.replace(/\/[^\s:]+/g, "<path>");
}

/**
 * Unwrap a `users.repo_error` cell into a `{ errorMessage, errorCode }` pair.
 *
 * New writes (`/api/repo/setup`) store a JSON string of
 * `{ code, message, timestamp }` where `message` is already sanitized
 * (`sanitizeGitStderr` is applied at the write boundary). Legacy rows
 * (pre-errorCode migration) hold plain stderr — those return
 * `{ errorMessage: <raw>, errorCode: undefined }` so the UI falls back to its
 * generic copy. The `code` is allowlist-validated via `isGitErrorCode` so an
 * unknown/typo'd value coerces to `undefined` rather than rendering a blank
 * headline from a missing ERROR_COPY key.
 *
 * Shared by the `/api/repo/status` read route AND the Concierge dispatch
 * readiness gate (`server/repo-readiness.ts`) so both consume ONE sanitizer —
 * no inline re-derivation, no drift in the allowlist (#5394).
 */
export function parseErrorPayload(raw: string | null | undefined): {
  errorMessage: string | null;
  errorCode: GitErrorCode | undefined;
} {
  if (!raw) return { errorMessage: null, errorCode: undefined };
  try {
    const parsed = JSON.parse(raw) as {
      code?: unknown;
      message?: unknown;
    };
    const code = isGitErrorCode(parsed.code) ? parsed.code : undefined;
    const message =
      typeof parsed.message === "string" ? parsed.message : raw;
    return { errorMessage: message, errorCode: code };
  } catch {
    // Legacy row: plain stderr string.
    return { errorMessage: raw, errorCode: undefined };
  }
}

/**
 * Run `git` with installation-scoped credentials via GIT_ASKPASS.
 *
 * The token never appears in argv. It is delivered through the
 * child process's environment and consumed by the fixed askpass script.
 * Inherited `credential.helper` values are reset so they cannot shadow
 * the askpass. Interactive prompts are disabled, so auth failures
 * produce deterministic stderr instead of `could not read Username …
 * No such device or address`.
 *
 * @param args    git subcommand + flags (helper resets are prepended automatically)
 * @param installationId  GitHub App installation ID for token generation
 * @param opts    cwd + timeout passthrough to `execFileSync`
 * @returns the stdout Buffer from the git invocation
 */
export async function gitWithInstallationAuth(
  args: string[],
  installationId: number,
  opts: GitExecOptions = {},
): Promise<Buffer> {
  const { hardened, sealed, noLazyFetch, scope, ...execOpts } = opts;
  // #12600 (CTO ruling D19(1)): a PRESENT `hardened` key with the value undefined is a caller's falsy handle, never the legacy
  // arm (the census classifies `hardened:` by value; this is the runtime half). Only an absent key is the legacy form.
  if ("hardened" in opts && hardened === undefined) throw new Error("hardened git invocation: the isolated directory is undefined");
  if ("sealed" in opts && sealed === undefined) throw new Error("hardened git invocation: the sealed store is undefined");
  if ("scope" in opts && scope === undefined) throw new Error("git invocation: the token scope is undefined");
  if (sealed !== undefined && hardened !== undefined) throw new Error("hardened git invocation: both forms were given");
  // The legacy arm refuses a redirecting `.git` shape BEFORE the mint, so a refused workspace costs no GitHub App token
  // on every pull, push and fallback call (the shared host-git invocation below repeats the same check).
  if (hardened === undefined && sealed === undefined && execOpts.cwd !== undefined) assertWorkspaceGitShape(execOpts.cwd);
  // Checked BEFORE the mint: a malformed isolated directory (a stray `true`, an unbranded object, an unsafe path) or a caller
  // cwd refuses without minting a token or running git. `undefined` is the only legacy value.
  if (hardened !== undefined) {
    assertIsolatedPushDir(hardened);
    if (execOpts.cwd !== undefined) throw new Error("hardened git invocation takes no cwd of its own");
  }
  if (sealed !== undefined) {
    assertSealedPushStore(sealed.store);
    // It asks for a token that can write, whatever the verb.
    if (args[0] !== "push") throw new Error("hardened git invocation: the sealed form only pushes");
    if (execOpts.cwd !== undefined) throw new Error("hardened git invocation takes no cwd of its own");
    if (execOpts.signal !== undefined) throw new Error("hardened git invocation: a sealed push takes no signal for its child");
  }
  // The server-owned directory of this call and its environment, decided once: everything below uses only this value.
  const owned = sealed
    ? { gitDir: sealed.store.gitDir, env: (extra: Record<string, string>) => buildSealedPushEnv(sealed.store, extra) }
    : hardened
      ? { gitDir: hardened.gitDir, env: (extra: Record<string, string>) => buildIsolatedGitEnv(hardened, extra) }
      : undefined;

  // Sealed: written before the token exists (it holds none), so a directory that cannot be written costs no token.
  const sealedScriptPath = sealed ? writeAskpassScriptTo(sealed.store.gitDir) : undefined;
  let token: string;
  try {
    token = sealed
      ? await mintForSealedPush(installationId, sealed.signal, scope)
      : scope
        ? await generateInstallationToken("customer", installationId, { ...tokenScopeOptions(scope), signal: execOpts.signal })
        : args[0] === "push"
          ? await generateInstallationToken("customer", installationId)
          : await generateInstallationToken("customer", installationId, {
              permissions: { ...GIT_READ_TOKEN_PERMISSIONS },
            });
  } catch (err) {
    if (sealedScriptPath !== undefined) cleanupAskpassScript(sealedScriptPath);
    throw err;
  }

  if (!TOKEN_FORMAT_RE.test(token)) {
    // Log-warn only — NEVER throw. Token format has no documented spec.
    log.warn(
      { installationId, lengthBucket: Math.round(token.length / 10) * 10 },
      "Installation token does not match expected format — proceeding",
    );
  }

  const scriptPath = sealedScriptPath ?? (owned ? writeAskpassScriptTo(owned.gitDir) : writeAskpassScript());

  try {
    const authEnv = {
      GIT_ASKPASS: scriptPath,
      GIT_INSTALLATION_TOKEN: token,
      GIT_USERNAME: "x-access-token",
      GIT_TERMINAL_PROMPT: "0",
      GIT_TERMINAL_PROGRESS: "0",
      GIT_CONFIG_NOSYSTEM: "1",
      // Hardened (isolated) arm only: ignore any attacker-controlled user gitconfig that could slip a
      // `credential.helper` past HELPER_RESET if an unexpected `$HOME` sibling ever becomes writeable. The legacy arm
      // does not forward this (see below): the shared host-git invocation pins the image identity file instead.
      GIT_CONFIG_GLOBAL: "/dev/null",
    };
    // Legacy: the shared host-git invocation (hardening arguments before the credential-helper reset, a scrubbed
    // environment plus this arm's own auth variables). `GIT_CONFIG_GLOBAL` / `GIT_CONFIG_NOSYSTEM` are NOT forwarded from
    // `authEnv` on this arm: the helper owns them (the image identity file), and `/dev/null` there would drop the fallback
    // identity. The hardened arm below keeps its own argv and env exactly as before.
    const { GIT_CONFIG_GLOBAL: _global, GIT_CONFIG_NOSYSTEM: _nosystem, ...legacyAuthEnv } = authEnv;
    const legacy = owned
      ? undefined
      : hostGitInvocation([...HELPER_RESET, ...args], {
          cwd: execOpts.cwd,
          extraEnv: legacyAuthEnv,
          allowProtocol: LEGACY_ALLOW_PROTOCOL,
          noLazyFetch,
        });
    const fullArgs = legacy ? legacy.args : [...HELPER_RESET, ...(owned ? HARDENED_GIT_ARGS : []), ...args];
    // Hardened: an allowlisted environment, never the server's.
    const env: NodeJS.ProcessEnv = owned
      ? owned.env(authEnv)
      : (legacy as { env: NodeJS.ProcessEnv }).env;

    // Async exec (non-blocking) — critical for Next.js route handlers
    // that invoke this helper on the request path (kb/upload pull,
    // session-sync pull, workspace clone all share this entry point).
    // A sync exec here would stall the Node event loop for the full
    // git RTT, queueing all other requests on the instance.
    // Sealed: the last check, the mark and the start of the child are one synchronous step. Nothing may be awaited in between.
    sealed?.onStart();
    const run = execFileAsync("git", fullArgs, {
      ...execOpts,
      // Hardened: the isolated directory, AFTER the spread so nothing the caller passed can place the child elsewhere.
      ...(owned ? { cwd: owned.gitDir } : {}),
      env,
      // Cap stdout to prevent memory spikes on verbose git output.
      maxBuffer: 10 * 1024 * 1024,
    });
    const { stdout } = await run;
    refuseCutOffListing(args, run.child);
    return Buffer.isBuffer(stdout) ? stdout : Buffer.from(stdout);
  } finally {
    cleanupAskpassScript(scriptPath);
  }
}

// ---------------------------------------------------------------------------
// git-data host-key trust (#7226 / #5914, ADR-237).
//
// Both git-data helpers below take a REQUIRED positional `hostKeyPin`. The pin is
// Terraform-minted (`tls_private_key.git_data_host_ssh`), published to Doppler prd
// as GIT_DATA_SSH_HOST_KEY by the birth/replace job, and shape-validated by
// `resolveGitDataHostKeyPin()` (git-data-replication.ts) before it gets here.
//
// The pin is always required. The per-call 0600 known_hosts holds exactly
// `git-data <pin>`, ssh looks the host up under the alias `git-data` (never the
// address), and every other trust source is cut: `-F /dev/null` (no user/system
// ssh_config) and GlobalKnownHostsFile=/dev/null. A changed key fails closed; an
// absent or malformed pin refuses before any temp file or dial. There is no unpinned
// arm: #5914 deleted the transitional fallback (ADR-237 Addendum, PR #9096), and
// Guard 1 (tests/scripts/test-no-tofu-ssh.sh) no longer allow-lists this file.
// ---------------------------------------------------------------------------

const GIT_DATA_HOST_KEY_ALIAS = "git-data";

const PINNED_HOST_KEY_OPTS: readonly string[] = [
  "-F",
  "/dev/null",
  "-o",
  "StrictHostKeyChecking=yes",
  "-o",
  `HostKeyAlias=${GIT_DATA_HOST_KEY_ALIAS}`,
  "-o",
  "HostKeyAlgorithms=ssh-ed25519",
  "-o",
  "UpdateHostKeys=no",
  "-o",
  "GlobalKnownHostsFile=/dev/null",
  // No `LogLevel=ERROR`: OpenSSH 9.6 then suppresses "no matching host key type found",
  // which makes the host_key_mismatch reason=alg classification unobservable.
];

// Ordered hybrid-PQ-first KEX preference (#13771, ADR-343). Filtered lazily against the
// local `ssh -Q kex` capability set so Debian 13 Trixie (OpenSSH 10.0p2) advertises
// mlkem768x25519-sha256 first while Ubuntu 24.04 CI runners (OpenSSH 9.6p1) omit it
// instead of failing `ssh -G` with `Bad SSH2 KexAlgorithms`.
const HYBRID_PQ_SSH_KEX = [
  "mlkem768x25519-sha256",
  "sntrup761x25519-sha512",
  "sntrup761x25519-sha512@openssh.com",
] as const;

const CLASSICAL_SSH_KEX = [
  "curve25519-sha256",
  "curve25519-sha256@libssh.org",
] as const;

const PREFERRED_SSH_KEX_ALGORITHMS = [
  ...HYBRID_PQ_SSH_KEX,
  ...CLASSICAL_SSH_KEX,
] as const;

const HYBRID_PQ_SSH_KEX_ALGORITHMS: ReadonlySet<string> = new Set(
  HYBRID_PQ_SSH_KEX,
);

const FALLBACK_SSH_KEX_ALGORITHMS = [
  "sntrup761x25519-sha512@openssh.com",
  ...CLASSICAL_SSH_KEX,
].join(",");

let cachedSshKexAlgorithms: string | null = null;

function serializeProbeError(err: unknown): unknown {
  if (!(err instanceof Error)) return err;
  const serialized: { name: string; message: string; code?: string } = {
    name: err.name,
    message: err.message,
  };
  if ("code" in err && typeof err.code === "string") {
    serialized.code = err.code;
  }
  return serialized;
}

function fallbackSshKexAlgorithms(
  err: unknown,
  reason: "probe_threw" | "empty_output" | "no_hybrid_pq",
  message: string,
  kexAlgorithms: string = FALLBACK_SSH_KEX_ALGORITHMS,
): string {
  // Convert Error instances to plain objects so reportSilentFallback takes the
  // captureMessage path without pino-mirror Sentry duplication (#8629).
  reportSilentFallback(serializeProbeError(err), {
    feature: "git-auth",
    op: "ssh_kex_capability_probe",
    message,
    tags: { reason },
    extra: { reason },
  });
  cachedSshKexAlgorithms = kexAlgorithms;
  return cachedSshKexAlgorithms;
}

function resolveSshKexAlgorithms(): string {
  if (cachedSshKexAlgorithms !== null) return cachedSshKexAlgorithms;

  let raw: unknown;
  try {
    raw = execFileSync("ssh", ["-Q", "kex"], {
      encoding: "utf8",
      timeout: 1_500,
      stdio: ["ignore", "pipe", "ignore"],
    });
  } catch (err) {
    return fallbackSshKexAlgorithms(
      err,
      "probe_threw",
      "ssh -Q kex capability probe failed; falling back to static hybrid-PQ KexAlgorithms list",
    );
  }

  if (typeof raw !== "string" || raw.trim().length === 0) {
    return fallbackSshKexAlgorithms(
      null,
      "empty_output",
      "ssh -Q kex returned empty output; falling back to static hybrid-PQ KexAlgorithms list",
    );
  }

  const supported = new Set<string>(
    raw
      .split(/\r?\n/)
      .map((line) => line.trim())
      .filter((line) => line.length > 0),
  );
  const filtered = PREFERRED_SSH_KEX_ALGORITHMS.filter((alg) =>
    supported.has(alg),
  );
  const head = filtered[0];
  if (head === undefined) {
    return fallbackSshKexAlgorithms(
      null,
      "no_hybrid_pq",
      "ssh -Q kex advertised no preferred KEX algorithm; falling back to static hybrid-PQ list",
      FALLBACK_SSH_KEX_ALGORITHMS,
    );
  }
  if (!HYBRID_PQ_SSH_KEX_ALGORITHMS.has(head)) {
    return fallbackSshKexAlgorithms(
      null,
      "no_hybrid_pq",
      "ssh -Q kex advertised no hybrid-PQ KEX algorithm; degrading to classical Curve25519 KEX list",
      filtered.join(","),
    );
  }

  cachedSshKexAlgorithms = filtered.join(",");
  // Log @-stripped KEX head + count so pino's email-address PII redactor does not
  // mask vendor-suffixed OpenSSH tokens (e.g. sntrup761x25519-sha512@openssh.com).
  log.info(
    { kexHead: head.split("@")[0], kexCount: filtered.length },
    "Resolved git-data SSH KexAlgorithms",
  );
  return cachedSshKexAlgorithms;
}

/**
 * Connect/keepalive bound for every git-data ssh dial (#8211). Without it a SYN that the container
 * egress firewall (or any blackhole) drops is retried by the kernel for minutes: the caller's
 * execFile timeout SIGTERMs ssh first and the failure surfaces as `killed: true, stderr: ""`, which
 * names nothing. `ConnectTimeout` makes the dead dial fail in 8 s with ssh's own
 * `Connection timed out` line; `ServerAliveInterval x ServerAliveCountMax` (6 s x 2 = 12 s) bounds a
 * session that connects and then goes quiet. The worst case a dead peer can hold ssh is the sum,
 * 8 + 12 = 20 s, which is STRICTLY under the shortest caller timeout (25 s: the fetch into an existing copy in
 * git-data-client.ts; the provision and remove dials allow 30 s, the other git transport calls 60 s). The test reads those caller
 * timeouts from source and enforces the strict inequality.
 * Spread into EVERY ssh option array in this file (test/git-data-ssh-connect-bound.test.ts pins it).
 */
const GIT_DATA_SSH_BOUND_OPTS: readonly string[] = [
  "-o",
  "ConnectTimeout=8",
  "-o",
  "ServerAliveInterval=6",
  "-o",
  "ServerAliveCountMax=2",
];

/**
 * The known_hosts body and the pinned host-key + hybrid-PQ KEX ssh options for one git-data
 * invocation (#7226 / #13771).
 *
 * Throws unless the pin is a primitive string of exactly the resolver's shape
 * ({@link GIT_DATA_HOST_KEY_PIN_RE}). Types stop a TypeScript caller passing `null`; this
 * stops a JS or `as any` caller, and it is the byte that becomes a known_hosts line, so a
 * second line (e.g. a `@cert-authority *` entry) or a trailing comment must be impossible
 * here too, whatever the caller. The `typeof` clause is what closes the non-string case:
 * `RegExp.test` stringifies its argument, so an object whose `toString()` returns a valid
 * pin on the first call and an injected second line on the next would pass the regex and
 * then write that second line through the template below.
 *
 * `resolveSshKexAlgorithms()` runs lazily AFTER pin validation so invalid pins refuse before
 * spawning any subprocess, and caches the filtered `KexAlgorithms` value for the process.
 */
function gitDataHostKeyTrust(hostKeyPin: string): {
  knownHosts: string;
  sshOpts: readonly string[];
} {
  if (typeof hostKeyPin !== "string" || !GIT_DATA_HOST_KEY_PIN_RE.test(hostKeyPin)) {
    throw new Error(
      "git-data: refusing to dial without a valid host-key pin (must be one " +
        "`ssh-ed25519 <base64>` line; GIT_DATA_SSH_HOST_KEY via resolveGitDataHostKeyPin)",
    );
  }
  return {
    knownHosts: `${GIT_DATA_HOST_KEY_ALIAS} ${hostKeyPin}\n`,
    sshOpts: [
      ...PINNED_HOST_KEY_OPTS,
      "-o",
      `KexAlgorithms=${resolveSshKexAlgorithms()}`,
    ],
  };
}

const STORE_PROGRAM: Readonly<Record<string, string>> = {
  fetch: "git-upload-pack",
  "ls-remote": "git-upload-pack",
  push: "git-receive-pack",
};
// No character with a meaning to the shell or to ssh. The host and the path land unescaped in a command line.
const STORE_URL_RE = /^ssh:\/\/git@([A-Za-z0-9][A-Za-z0-9.-]*)(\/[A-Za-z0-9._/-]+)$/;

/**
 * The end of `GIT_SSH_COMMAND` for one store call (#15006, S2): the host and the remote command, taken from the one store
 * address in the caller's own arguments, and a `#` that drops the host and command git appends.
 *
 * Git appends what it resolved from the address, and a `url.<x>.insteadOf` in the workspace's config changes that. The key
 * opens every repository of the store, and the ids are not secret, so without this a copy's config could pull another
 * workspace's saved work into the copy, or push into it (measured, git 2.56.1). `assertNoUrlRewrite` checks the same config, but only
 * before the call.
 *
 * Throws unless the arguments name exactly one address, so a caller that reaches the store by a remote's name is refused.
 */
function storeDestination(args: readonly string[], sub = args[0]): string {
  const program = sub !== undefined && Object.hasOwn(STORE_PROGRAM, sub) ? STORE_PROGRAM[sub] : undefined;
  if (program === undefined) throw new Error("git-data: refused, the first argument is not a store verb (fetch, ls-remote, push)");
  const found = args.filter((a) => a.includes("://"));
  const parsed = found.length === 1 ? STORE_URL_RE.exec(found[0]) : null;
  if (parsed === null) throw new Error("git-data: refused, the arguments do not name exactly one store address");
  return `git@${parsed[1]} "${program} '${parsed[2]}'" #`;
}

/**
 * Settings of the workspace that would change what a store push sends (#15060, measured): `push.recurseSubmodules=only`
 * sends nothing and exits 0, `push.followTags` adds refs the store's hook refuses, `push.gpgSign` fails.
 */
const STORE_PUSH_SETTINGS: readonly string[] = [
  "-c",
  "push.recurseSubmodules=no",
  "-c",
  "push.followTags=false",
  "-c",
  "push.gpgSign=false",
];

export interface PrivateKeyGitOptions extends Pick<GitExecOptions, "cwd" | "timeout" | "signal" | "noLazyFetch"> {
  /**
   * `push` from a workspace only (#15060): the commits where git must take the history to end, in place of the workspace's
   * own `.git/shallow`. They are written to a 0600 file that lives as long as this call. An empty list hides the
   * workspace's own boundaries too, so it is refused unless every refspec is a delete.
   */
  shallowBoundaries?: readonly string[];
}

const COMMIT_ID_RE = /^[0-9a-f]{40}$/;
// Flags permitted on a store push carrying `shallowBoundaries`. Rejects ref-widening flags (`--tags`,
// `--all`, `--mirror`, `--follow-tags`, `--branches`), `--repo=`/`--receive-pack=`, and separate-value flags (`-o <v>`).
const SAFE_SHALLOW_PUSH_FLAG_RE =
  /^(?:--force|--force-with-lease=[^\s]+|--push-option=[^\s]+|--quiet|-q|--atomic|--no-tags|--no-verify)$/;
const DELETE_REFSPEC_RE = /^:[^\s]+$/;

function shallowFileBody(
  ids: readonly string[],
  args: readonly string[],
  sub: string | undefined,
  subAt: number,
): string {
  if (!Array.isArray(ids)) {
    throw new Error("git-data: a shallow boundary is not a full commit id");
  }
  const seen = new Set<string>();
  for (let i = 0; i < ids.length; i++) {
    const id = ids[i];
    if (typeof id !== "string" || !COMMIT_ID_RE.test(id)) {
      throw new Error("git-data: a shallow boundary is not a full commit id");
    }
    seen.add(id);
  }
  if (sub === "push") {
    const positionals: string[] = [];
    let afterDashDash = false;
    for (const tok of args.slice(subAt + 1)) {
      if (!afterDashDash && tok === "--") {
        afterDashDash = true;
        continue;
      }
      if (!afterDashDash && tok.startsWith("-")) {
        if (tok.includes("\0") || !SAFE_SHALLOW_PUSH_FLAG_RE.test(tok)) {
          throw new Error(
            ids.length === 0
              ? "git-data: an empty list of shallow boundaries is for a push of deletes only"
              : "git-data: shallowBoundaries is permitted with safe store push flags only",
          );
        }
        continue;
      }
      positionals.push(tok);
    }
    if (ids.length === 0) {
      const [, ...refspecs] = positionals;
      if (refspecs.length === 0 || !refspecs.every((r) => !r.includes("\0") && DELETE_REFSPEC_RE.test(r))) {
        throw new Error("git-data: an empty list of shallow boundaries is for a push of deletes only");
      }
    }
  } else if (ids.length === 0) {
    throw new Error("git-data: an empty list of shallow boundaries is for a push of deletes only");
  }
  return [...seen].map((id) => `${id}\n`).join("");
}

/**
 * Run `git` with a private SSH key — the transport for the git-data bare store
 * over the private net (epic #5274 Phase 2, ADR-068 §1 amendment 2026-07-01).
 *
 * The SSH transport sibling of {@link gitWithInstallationAuth} (which is HTTPS +
 * GitHub-App token). Used for the `git push git-data` replication push (carrying
 * the `--push-option=lease-gen` fence options) and the git-data clone, both gated
 * behind `isGitDataStoreEnabled()`. The web host reads the key from Doppler `prd`
 * (`GIT_TRANSPORT_SSH_PRIVATE_KEY`) and passes the material in; the git-data host
 * accepts it under a `git-shell`-restricted forced-command.
 *
 * Key handling mirrors the askpass discipline:
 *   - the key NEVER appears in argv — it is delivered via `GIT_SSH_COMMAND -i`
 *     pointing at a 0600 temp file, removed in `finally`;
 *   - the git-data host key is ALWAYS PINNED (#7226, ADR-237): the per-invocation
 *     0600 known_hosts holds exactly `git-data <pin>` and ssh verifies strictly under
 *     that alias. A host replace no longer defeats pinning, because the replace job
 *     rotates the Terraform-minted key, republishes the pin and redeploys this app. An
 *     absent or malformed pin refuses before any dial (#5914 deleted the unpinned arm).
 *     `BatchMode=yes` so a host-key/auth problem fails deterministically instead of
 *     hanging on a prompt.
 *
 * @param args  git subcommand first, then its flags and exactly one `ssh://git@<host>/<path>` address, which the ssh
 *   command is bound to ({@link storeDestination})
 * @param privateKey  the OpenSSH-format private key material (from Doppler)
 * @param hostKeyPin  the git-data `ssh-ed25519 <base64>` pin from
 *   `resolveGitDataHostKeyPin()` (required; anything else refuses before any dial)
 * @param opts  cwd + timeout + signal passthrough, and `shallowBoundaries` for a push
 * @returns the stdout Buffer from the git invocation
 */
export async function gitWithPrivateKeyAuth(
  args: string[],
  privateKey: string,
  hostKeyPin: string,
  opts: PrivateKeyGitOptions = {},
): Promise<Buffer> {
  const { shallowBoundaries, cwd, timeout, signal, noLazyFetch } = opts;
  const trust = gitDataHostKeyTrust(hostKeyPin);
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (typeof a !== "string" || a.includes("\u0000")) {
      throw new Error("git-data: invalid git argument");
    }
  }
  const { sub, at } = subcommandOf(args);
  const shallowBody = shallowBoundaries === undefined ? undefined : shallowFileBody(shallowBoundaries, args, sub, at);
  const destination = storeDestination(args, sub);
  const dir = getAskpassDir();
  const keyPath = join(dir, `.git-transport-${randomUUID()}.key`);
  const knownHostsPath = join(dir, `.git-transport-${randomUUID()}.known_hosts`);
  const shallowPath = join(dir, `.git-transport-${randomUUID()}.shallow`);

  const sshCommand = [
    "ssh",
    "-i",
    keyPath,
    "-o",
    "IdentitiesOnly=yes",
    ...trust.sshOpts,
    ...GIT_DATA_SSH_BOUND_OPTS,
    "-o",
    `UserKnownHostsFile=${knownHostsPath}`,
    "-o",
    "BatchMode=yes",
    destination,
  ].join(" ");

  // Validate argv, workspace shape and pushShallowFile BEFORE writing the private key to disk.
  // The shared host-git invocation: hardening arguments, a scrubbed environment (a helper that reads only its own
  // environment sees none of the server's variables; a same-uid helper can still read the server's /proc environ), the
  // image identity file as the global config, and ssh as the only transport.
  // Only this arm's own variables ride `extraEnv`; it sets no `GIT_CONFIG_*` of its own.
  const gitArgs =
    sub === "push"
      ? [...HELPER_RESET, ...args.slice(0, at), ...STORE_PUSH_SETTINGS, ...args.slice(at)]
      : [...HELPER_RESET, ...args];
  const h = hostGitInvocation(gitArgs, {
    cwd,
    ...(shallowBody === undefined ? {} : { pushShallowFile: shallowPath }),
    extraEnv: {
      GIT_SSH_COMMAND: sshCommand,
      GIT_TERMINAL_PROMPT: "0",
      GIT_TERMINAL_PROGRESS: "0",
    },
    allowProtocol: KEY_AUTH_ALLOW_PROTOCOL,
    noLazyFetch,
  });

  try {
    // 0600 + a trailing newline (OpenSSH rejects a key file missing the final LF); the docker-env
    // one-line form of the key is repaired here too (#8211 PR-G), whatever the caller passed.
    // All writes live inside the try so a throw on a later write still reaches
    // the finally cleanup for the first (0600 key) file (#5817 security review P3).
    writeFileSync(keyPath, gitDataKeyFileContents(privateKey), {
      mode: 0o600,
    });
    writeFileSync(knownHostsPath, trust.knownHosts, { mode: 0o600 });
    if (shallowBody !== undefined) {
      writeFileSync(shallowPath, shallowBody, { mode: 0o600 });
    }

    const run = execFileAsync("git", h.args, {
      ...(cwd === undefined ? {} : { cwd }),
      ...(timeout === undefined ? {} : { timeout }),
      ...(signal === undefined ? {} : { signal }),
      env: h.env,
      maxBuffer: 10 * 1024 * 1024,
    });
    const { stdout } = await run;
    refuseCutOffListing(args, run.child, sub);
    return Buffer.isBuffer(stdout) ? stdout : Buffer.from(stdout);
  } finally {
    for (const p of [keyPath, knownHostsPath, shallowPath]) {
      try {
        unlinkSync(p);
      } catch {
        // best-effort cleanup; a leaked 0600 temp key is bounded by the
        // throwaway filename and the runtime user's $HOME. (`shallowPath` is absent on most calls.)
      }
    }
  }
}

/**
 * Run a raw `ssh` command against the git-data host with a private SSH key — the
 * transport for the **bare-repo provisioning** path (epic #5274 Phase 2, ADR-068
 * amendment 2026-07-01 "PR B bare-repo provisioning").
 *
 * Distinct from {@link gitWithPrivateKeyAuth} in two ways: (1) it invokes `ssh`
 * directly (not `git`), because the git-data host's PROVISION key is bound to a
 * FIXED forced command (`/usr/local/bin/git-data-provision.sh`) that ignores the
 * requested command and reads its single argument from `SSH_ORIGINAL_COMMAND`;
 * (2) it uses the SEPARATE provision key (`GIT_PROVISION_SSH_PRIVATE_KEY`), never
 * the git-shell transport key — provisioning authority and ref-write authority are
 * separate credentials with separate blast radii (ADR-068 §6: never a cluster-wide
 * cred). The forced command validates the arg server-side (never `eval`'d), so
 * `remoteCommand` is passed as ONE opaque argv element.
 *
 * Key handling mirrors {@link gitWithPrivateKeyAuth}: the key NEVER appears in
 * argv (delivered via `-i` at a 0600 temp file, removed in `finally`); the host key
 * is always pinned under the `git-data` alias (#7226 — the same trust function as the
 * git helper, so the two can never diverge);
 * `BatchMode=yes` so an auth/host-key problem fails deterministically instead of
 * hanging. Used by provisioning AND the Art. 17 erasure path (REMOVE key).
 *
 * @param host  the git-data host (private-net address, e.g. `10.0.1.20`)
 * @param remoteCommand  the single opaque argument delivered as `SSH_ORIGINAL_COMMAND`
 *   (the validated `workspace_id` — the forced command ignores the command word)
 * @param privateKey  the OpenSSH-format provision private key (from Doppler)
 * @param hostKeyPin  the git-data `ssh-ed25519 <base64>` pin from
 *   `resolveGitDataHostKeyPin()` (required; anything else refuses before any dial)
 * @param opts  cwd + timeout passthrough
 * @returns the stdout Buffer from the ssh invocation
 */
export async function sshWithPrivateKeyAuth(
  host: string,
  remoteCommand: string,
  privateKey: string,
  hostKeyPin: string,
  opts: GitExecOptions = {},
): Promise<Buffer> {
  const trust = gitDataHostKeyTrust(hostKeyPin);
  const dir = getAskpassDir();
  const keyPath = join(dir, `.git-provision-${randomUUID()}.key`);
  const knownHostsPath = join(dir, `.git-provision-${randomUUID()}.known_hosts`);

  try {
    // 0600 + a trailing newline (OpenSSH rejects a key file missing the final LF); the docker-env
    // one-line form of the key is repaired here too (#8211 PR-G), whatever the caller passed.
    // BOTH writes live inside the try so a throw on the SECOND write still reaches
    // the finally cleanup for the first (0600 key) file (#5817 security review P3).
    writeFileSync(keyPath, gitDataKeyFileContents(privateKey), {
      mode: 0o600,
    });
    writeFileSync(knownHostsPath, trust.knownHosts, { mode: 0o600 });

    const sshArgs = [
      "-i",
      keyPath,
      "-o",
      "IdentitiesOnly=yes",
      ...trust.sshOpts,
      ...GIT_DATA_SSH_BOUND_OPTS,
      "-o",
      `UserKnownHostsFile=${knownHostsPath}`,
      "-o",
      "BatchMode=yes",
      `git@${host}`,
      // ONE opaque argv element → SSH_ORIGINAL_COMMAND. The forced command
      // validates it server-side and never eval's it (no shell-injection surface).
      remoteCommand,
    ];

    const { stdout } = await execFileAsync("ssh", sshArgs, {
      ...opts,
      env: { ...process.env, GIT_TERMINAL_PROMPT: "0" },
      maxBuffer: 10 * 1024 * 1024,
    });
    return Buffer.isBuffer(stdout) ? stdout : Buffer.from(stdout);
  } finally {
    for (const p of [keyPath, knownHostsPath]) {
      try {
        unlinkSync(p);
      } catch {
        // best-effort cleanup; a leaked 0600 temp key is bounded by the
        // throwaway filename and the runtime user's $HOME.
      }
    }
  }
}
