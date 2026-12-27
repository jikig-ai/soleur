import { createHash } from "node:crypto";
import { spawn as nodeSpawn } from "node:child_process";
import { accessSync, chmodSync, constants, existsSync, lstatSync, mkdirSync, realpathSync, rmSync } from "fs";
import { dirname, isAbsolute, join, resolve, sep } from "path";
import {
  OPENCODE_BINARY_PATH,
  assertOpencodeEndpoint,
  assertOpencodeRouteVerdict,
  assertOpencodeTestEnvironment,
  opencodeError,
  opencodeProxyEndpoint,
} from "./opencode-route-config";
import type { OpencodeRoute, OpencodeRouteVerdict } from "./opencode-route-config";
import { warnSilentFallback } from "./observability";

/** Non-secret value placed in a proxy-shape route's credential env slot. */
export const OPENCODE_PROXY_PLACEHOLDER = "opencode-proxy-placeholder" as const;

export interface OpencodeTenantRoots {
  /** Resolved tenant base the tenant root must stay contained under. */
  readonly tenantBase: string;
  /** Resolved `<base>/<hashed-tenant-segment>` — the erase target. */
  readonly tenantRoot: string;
  readonly home: string;
  readonly configHome: string;
  readonly dataHome: string;
  readonly cacheHome: string;
  readonly stateHome: string;
  readonly configDir: string;
  readonly dataDir: string;
}

/**
 * Tenant segment is hashed (agent-session-tmp.ts precedent, #14178) so no
 * caller-supplied key can traverse, alias ".", or collide with another
 * tenant's predictable path. Traversal-shaped keys are refused outright
 * (typed) before any filesystem operation.
 */
export function opencodeTenantSegment(tenantKey: string): string {
  if (
    !tenantKey.trim() ||
    tenantKey === "." ||
    tenantKey === ".." ||
    tenantKey.includes("/") ||
    tenantKey.includes("\\") ||
    tenantKey.includes("\0")
  ) {
    throw opencodeError("opencode tenant key is invalid", "opencode_tenant_key_invalid");
  }
  return createHash("sha256").update(tenantKey).digest("hex").slice(0, 16);
}

// Branded sandbox config (#14220/#14228): brand registry + mint live in
// opencode-sandbox.ts (module-private mint, frozen products); this module
// only derives tenant roots.

/**
 * Per-tenant HOME + all four XDG roots (measured necessity: setting only
 * HOME lets XDG_CACHE_HOME etc. resolve back to a shared host dir).
 * Every root is created 0700 — the opencode data dir holds the session DB
 * and logs and must be deny-read from the tenant's own tools. Wiring
 * (#14220): the dispatch seam builds a branded sandbox config from these
 * roots and the transport refuses spawn unless denyRead exactly covers
 * them; OS-level bwrap enforcement on the second-order subprocess remains
 * the recorded #9773 residual.
 * A missing/relative base fails closed typed (#14178): no silent /tmp.
 */
export function createOpencodeTenantRoots(base: string, tenantKey: string): OpencodeTenantRoots {
  if (!base.trim() || !isAbsolute(base)) {
    throw opencodeError("opencode tenant base is not configured", "opencode_tenant_base_unconfigured");
  }
  const resolvedBase = resolve(base);
  const root = join(resolvedBase, opencodeTenantSegment(tenantKey));
  const roots: OpencodeTenantRoots = {
    tenantBase: resolvedBase,
    tenantRoot: root,
    home: join(root, "home"),
    configHome: join(root, "xdg-config"),
    dataHome: join(root, "xdg-data"),
    cacheHome: join(root, "xdg-cache"),
    stateHome: join(root, "xdg-state"),
    configDir: join(root, "xdg-config", "opencode"),
    dataDir: join(root, "xdg-data", "opencode"),
  };
  for (const dir of [root, roots.home, roots.configHome, roots.dataHome, roots.cacheHome, roots.stateHome, roots.configDir, roots.dataDir]) {
    mkdirSync(dir, { recursive: true, mode: 0o700 });
    try { chmodSync(dir, 0o700); } catch { /* pre-existing dir owned elsewhere: creation mode already applied where permitted */ }
  }
  // Realpath containment (#14182): a pre-planted symlink at the tenant root
  // must not silently redirect the roots outside the base.
  assertRealpathContained(roots);
  return roots;
}

/** Refuse when the (existing) tenant root resolves outside the resolved base. */
function assertRealpathContained(roots: OpencodeTenantRoots): void {
  let baseReal: string;
  let rootReal: string;
  try {
    baseReal = realpathSync(roots.tenantBase);
    rootReal = realpathSync(roots.tenantRoot);
  } catch {
    return; // target absent — lexical containment already proven by construction
  }
  if (rootReal === baseReal || !rootReal.startsWith(baseReal + sep)) {
    throw opencodeError("opencode tenant root escapes the tenant base via symlink", "opencode_erase_refused");
  }
}

/**
 * Recursive erase with containment proof (#14178): the resolved tenant
 * root must sit strictly inside the resolved base — never the base itself,
 * never outside it — before any delete.
 */
export function eraseOpencodeTenantRoots(roots: OpencodeTenantRoots): void {
  const target = resolve(roots.tenantRoot);
  const base = resolve(roots.tenantBase);
  if (target === base || !target.startsWith(base + sep)) {
    throw opencodeError("opencode erase target escapes the tenant base", "opencode_erase_refused");
  }
  // Realpath containment (#14182): resolve symlinks on the EXISTING root —
  // a pre-planted symlink at the tenant root pointing outside the base
  // refuses the erase before any delete can escape.
  if (existsSync(target)) assertRealpathContained(roots);
  rmSync(target, { recursive: true, force: true });
}

/**
 * Module-level live-run registry keyed by tenant root (#14182): erase must
 * kill+await EVERY live run on the root — including runs owned by sibling
 * transport instances — or a survivor can resurrect data (WAL rewrite)
 * after a "confirmed" erase.
 */
const liveRunsByTenantRoot = new Map<string, Set<OpencodeRunProcess>>();

export function registerLiveOpencodeRun(tenantRoot: string, proc: OpencodeRunProcess): void {
  const key = resolve(tenantRoot);
  let set = liveRunsByTenantRoot.get(key);
  if (!set) { set = new Set(); liveRunsByTenantRoot.set(key, set); }
  set.add(proc);
}

export function unregisterLiveOpencodeRun(tenantRoot: string, proc: OpencodeRunProcess): void {
  const key = resolve(tenantRoot);
  const set = liveRunsByTenantRoot.get(key);
  if (!set) return;
  set.delete(proc);
  if (set.size === 0) liveRunsByTenantRoot.delete(key);
}

/** Kill + await all live runs registered on this tenant root. */
export async function stopLiveOpencodeRunsOnTenantRoot(tenantRoot: string): Promise<void> {
  const set = liveRunsByTenantRoot.get(resolve(tenantRoot));
  if (!set || set.size === 0) return;
  const procs = [...set];
  for (const proc of procs) proc.kill();
  await Promise.allSettled(procs.map((p) => p.whenExit()));
}

/**
 * The `opencode run` argv, built in exactly one place. `--standalone` is
 * hard-coded (never the shared managed service — reproduced collision in
 * the plan's Research Insights) and `--auto` is never emitted: approvals
 * are never silently auto-granted (FR1).
 */
export function buildOpencodeRunArgs(input: {
  model: string;
  message: string;
  sessionId?: string;
}): string[] {
  const args = ["run", "--standalone", "--format", "json"];
  if (input.sessionId) args.push("--session", input.sessionId);
  args.push("-m", input.model, input.message);
  return args;
}

/**
 * Minimal lease environment — no ambient inheritance (codex launcher
 * precedent). `env` shape: the leased key under exactly the route's one
 * credential env name (synthetic census seam only — the factory refuses
 * env shape until a per-provider gauntlet record exists, #14177). `proxy`
 * shape: only the non-secret placeholder; the real key is stamped by the
 * loopback credential-injecting proxy.
 */
export function buildOpencodeEnvironment(
  lease: { readonly accessToken: string },
  route: OpencodeRoute,
  roots: OpencodeTenantRoots,
): Record<string, string> {
  const env: Record<string, string> = {
    HOME: roots.home,
    XDG_CONFIG_HOME: roots.configHome,
    XDG_DATA_HOME: roots.dataHome,
    XDG_CACHE_HOME: roots.cacheHome,
    XDG_STATE_HOME: roots.stateHome,
    PATH: "/usr/local/bin:/usr/bin:/bin",
    OPENCODE_DISABLE_AUTOUPDATE: "1",
    // W12 G4: keep OpenCode strictly offline against ModelsDev; OPENCODE_MODELS_URL is never exported.
    OPENCODE_DISABLE_MODELS_FETCH: "1",
  };
  env[route.credentialEnvVar] =
    route.credentialShape === "proxy" ? OPENCODE_PROXY_PLACEHOLDER : lease.accessToken;
  return env;
}

export interface OpencodeBwrapWrapOptions {
  readonly roots: OpencodeTenantRoots;
  readonly workspacePath: string;
  readonly brokerAttemptSocketPath?: string;
  readonly expectedBrokerSocketDir?: string;
  readonly requireSocketExists?: boolean;
  readonly pluginPath?: string;
  readonly pluginShaPath?: string;
  readonly opencodeBinaryPath?: string;
  readonly opencodeArgs: readonly string[];
}

/**
 * Single-level minimal-allowlist `bwrap` argv builder for hosted OpenCode
 * (W12 G1/G3/G4/G6/G7).
 *
 * Excludes `/app`, `/opt/soleur`, `/home/soleur`, and `roots.tenantBase` by
 * construction (never `--ro-bind / /`), enforces `--unshare-user --unshare-pid
 * --unshare-net --die-with-parent --cap-drop ALL`, binds Debian 13 merged-`/usr`
 * symlinks, mounts only the pinned broker plugin + `.sha256` and active
 * `opencode.json` read-only, and optionally binds ONLY the single per-attempt
 * broker UDS (never the control UDS directory).
 */
export function buildOpencodeBwrapArgs(
  opts: OpencodeBwrapWrapOptions,
): string[] {
  const pluginPath =
    opts.pluginPath ?? "/usr/local/share/soleur/opencode-broker-plugin.mjs";
  const pluginShaPath =
    opts.pluginShaPath ?? "/usr/local/share/soleur/opencode-broker-plugin.sha256";
  const binaryPath = opts.opencodeBinaryPath ?? OPENCODE_BINARY_PATH;
  const configJsonPath = join(opts.roots.configDir, "opencode.json");

  const args: string[] = [
    "--unshare-user",
    "--unshare-pid",
    "--unshare-net",
    "--die-with-parent",
    "--new-session",
    "--cap-drop",
    "ALL",
    "--ro-bind",
    "/usr",
    "/usr",
    "--symlink",
    "usr/lib",
    "/lib",
    "--symlink",
    "usr/lib64",
    "/lib64",
    "--symlink",
    "usr/bin",
    "/bin",
    "--symlink",
    "usr/sbin",
    "/sbin",
    "--dev",
    "/dev",
    "--tmpfs",
    "/tmp",
    "--tmpfs",
    "/proc",
    "--ro-bind",
    "/etc/ssl",
    "/etc/ssl",
    "--ro-bind",
    "/etc/ld.so.cache",
    "/etc/ld.so.cache",
    "--ro-bind",
    "/etc/passwd",
    "/etc/passwd",
    "--ro-bind",
    "/etc/nsswitch.conf",
    "/etc/nsswitch.conf",
    "--ro-bind",
    pluginPath,
    pluginPath,
    "--ro-bind",
    pluginShaPath,
    pluginShaPath,
    "--ro-bind",
    configJsonPath,
    configJsonPath,
    "--bind",
    opts.roots.home,
    opts.roots.home,
    "--bind",
    opts.roots.dataDir,
    opts.roots.dataDir,
    "--bind",
    opts.roots.cacheHome,
    opts.roots.cacheHome,
    "--bind",
    opts.roots.stateHome,
    opts.roots.stateHome,
    "--bind",
    opts.workspacePath,
    opts.workspacePath,
  ];

  if (opts.brokerAttemptSocketPath) {
    const sock = opts.brokerAttemptSocketPath;
    if (
      !isAbsolute(sock) ||
      sock.includes("\0") ||
      sock.split("/").includes("..")
    ) {
      throw opencodeError(
        "Broker attempt socket path must be a normalized absolute path",
        "opencode_broker_socket_invalid",
      );
    }

    const sockDir = dirname(sock);
    const normalizedSockDir = resolve(sockDir);
    if (opts.expectedBrokerSocketDir) {
      const expectedDir = resolve(opts.expectedBrokerSocketDir);
      if (normalizedSockDir !== expectedDir) {
        throw opencodeError(
          "Broker attempt socket path must reside inside expected broker socket directory",
          "opencode_broker_socket_invalid",
        );
      }
    }

    try {
      const dirStat = lstatSync(sockDir);
      if (dirStat.isSymbolicLink() || !dirStat.isDirectory()) {
        throw opencodeError(
          "Broker attempt socket directory must be a real directory (not a symlink)",
          "opencode_broker_socket_invalid",
        );
      }
      const realSockDir = realpathSync(sockDir);
      const expectedRealDir = opts.expectedBrokerSocketDir
        ? realpathSync(opts.expectedBrokerSocketDir)
        : normalizedSockDir;
      if (realSockDir !== expectedRealDir) {
        throw opencodeError(
          "Broker attempt socket directory must not traverse symlinks",
          "opencode_broker_socket_invalid",
        );
      }
    } catch (err) {
      const code = (err as { code?: string } | null)?.code;
      if (code === "ENOENT") {
        if (opts.requireSocketExists) {
          throw opencodeError(
            "Broker attempt socket directory does not exist",
            "opencode_broker_socket_invalid",
          );
        }
      } else {
        throw err;
      }
    }

    try {
      const st = lstatSync(sock);
      if (st.isSymbolicLink() || !st.isSocket()) {
        throw opencodeError(
          "Broker attempt socket path must be a Unix domain socket (not a symlink, regular file, or directory)",
          "opencode_broker_socket_invalid",
        );
      }
    } catch (err) {
      const code = (err as { code?: string } | null)?.code;
      if (code === "ENOENT") {
        if (opts.requireSocketExists) {
          throw opencodeError(
            "Broker attempt socket does not exist",
            "opencode_broker_socket_invalid",
          );
        }
      } else {
        throw err;
      }
    }
    args.push("--bind", sock, sock);
  }

  args.push("--", binaryPath, ...opts.opencodeArgs);
  return args;
}

/**
 * Binary resolution — PIN-ONLY (#14182, ADR-349 §5): production resolves
 * the Dockerfile-pinned path ONLY. No `OPENCODE_BIN` env-first override, no
 * `/usr/bin/opencode` fallback, no PATH discovery. Tests inject an explicit
 * `binaryPath` via this opts seam. Absent → typed unavailable.
 */
function resolveOpencodeBinary(options: {
  exists?: (path: string) => boolean;
  /** Explicit injected path (tests only); replaces the pinned default. */
  binaryPath?: string;
} = {}): string {
  const exists = options.exists ?? ((p: string) => {
    try { accessSync(p, constants.X_OK); return true; } catch { return false; }
  });
  const candidate = options.binaryPath ?? OPENCODE_BINARY_PATH;
  if (exists(candidate)) return candidate;
  throw opencodeError("opencode binary unavailable", "opencode_binary_unavailable", {
    resolvedCandidates: [candidate],
  });
}

/** TEST-ONLY binary resolution seam (#14225): gated and census-confined. */
export function resolveOpencodeBinaryForTest(options: {
  exists?: (path: string) => boolean;
  binaryPath?: string;
} = {}): string {
  assertOpencodeTestEnvironment();
  return resolveOpencodeBinary(options);
}

interface ChildProcessLike {
  stdin: { write(chunk: string, callback?: (error?: Error | null) => void): unknown };
  stdout: AsyncIterable<Buffer | string>;
  stderr: AsyncIterable<Buffer | string>;
  kill(signal?: string): boolean;
  once(event: "error" | "exit", listener: (...args: unknown[]) => void): void;
  on(event: "error" | "exit", listener: (...args: unknown[]) => void): void;
}

/** Discriminated spawn outcome (#14179) — a spawn `Error` is never cast
 *  into an exit code. */
export type OpencodeExitResult =
  | { kind: "exit"; code: number | null; signal: string | null }
  | { kind: "spawn_error"; error: unknown };

export interface OpencodeRunProcess {
  stdout: AsyncIterable<string>;
  kill(): void;
  onExit(handler: (result: OpencodeExitResult) => void): () => void;
  whenExit(): Promise<OpencodeExitResult>;
}

export interface OpencodeLauncher {
  spawnRun(): OpencodeRunProcess;
}

export type OpencodeSpawnFn = (
  command: string,
  args: readonly string[],
  opts: { cwd: string; env: Record<string, string>; stdio: ["pipe", "pipe", "pipe"] },
) => ChildProcessLike;

/**
 * Server-owned subprocess launcher (codex-app-server-launcher mirror):
 * the caller supplies the approved binary, cwd, argv builder, and minimal
 * lease env; stderr is drained and discarded (provider diagnostics never
 * reach logs) with its rejection reported, never unhandled; abort
 * escalates SIGTERM → SIGKILL; abandoning stdout iteration kills the
 * child. When `endpoint` is supplied it is asserted against the route's
 * exact-host allowlist before every spawn (#14177).
 */
function nodeSpawnFn(impl: typeof nodeSpawn = nodeSpawn): OpencodeSpawnFn {
  return (command, args, opts) => {
    const child = impl(command, [...args], {
      cwd: opts.cwd,
      // Node's ProcessEnv typing requires NODE_ENV; the launcher's minimal
      // env deliberately omits it — cast once at this boundary only.
      env: opts.env as unknown as NodeJS.ProcessEnv,
      stdio: ["pipe", "pipe", "pipe"],
    });
    // Structural adaptation at the node boundary (no wholesale cast): the
    // real child's streams satisfy ChildProcessLike; only kill's signal
    // typing needs narrowing to NodeJS.Signals.
    return {
      stdin: child.stdin,
      stdout: child.stdout,
      stderr: child.stderr,
      kill: (signal) => child.kill(signal as NodeJS.Signals | undefined),
      once: child.once.bind(child),
      on: child.on.bind(child),
    };
  };
}

function createOpencodeLauncher(options: {
  command: string;
  cwd: string;
  environment: () => Record<string, string>;
  buildArgs: () => readonly string[];
  spawn: OpencodeSpawnFn;
  killEscalationMs?: number;
  endpoint?: { url: string; allowedHosts: readonly string[] };
  onDiagnostic?: (error: unknown) => void;
}): OpencodeLauncher {
  const report = options.onDiagnostic ?? ((error: unknown) => {
    warnSilentFallback(error, { feature: "opencode-launcher", op: "diagnostic" });
  });
  return {
    spawnRun: () => {
      let child: ChildProcessLike;
      try {
        if (options.endpoint) {
          assertOpencodeEndpoint(options.endpoint.url, options.endpoint.allowedHosts);
        }
        child = options.spawn(options.command, options.buildArgs(), {
          cwd: options.cwd,
          env: options.environment(),
          stdio: ["pipe", "pipe", "pipe"],
        });
      } catch (error) {
        report(error);
        const failed: OpencodeExitResult = { kind: "spawn_error", error };
        return {
          stdout: (async function* () { /* spawn failed: no stream */ })(),
          kill: () => undefined,
          onExit: (handler) => { handler(failed); return () => undefined; },
          whenExit: async () => failed,
        };
      }
      let settled: OpencodeExitResult | null = null;
      const exitListeners = new Set<(result: OpencodeExitResult) => void>();
      let settleExit!: (result: OpencodeExitResult) => void;
      const exitPromise = new Promise<OpencodeExitResult>((res) => { settleExit = res; });
      const notifyExit = (result: OpencodeExitResult) => {
        if (settled) return;
        settled = result;
        settleExit(result);
        for (const listener of exitListeners) listener(result);
      };
      const spawned = child;
      spawned.on("exit", (code: unknown, signal: unknown) => {
        notifyExit({
          kind: "exit",
          code: typeof code === "number" ? code : null,
          signal: typeof signal === "string" ? signal : null,
        });
      });
      spawned.on("error", (error: unknown) => {
        report(error);
        notifyExit({ kind: "spawn_error", error });
      });
      const escalationMs = options.killEscalationMs ?? 2_000;
      // Latched kill escalation (#14182, perf F3): repeated kill() calls do
      // not re-SIGTERM or stack escalation timers — first kill wins.
      let killRequested = false;
      const killChild = () => {
        if (settled || killRequested) return;
        killRequested = true;
        spawned.kill("SIGTERM");
        const timer = setTimeout(() => { if (!settled) spawned.kill("SIGKILL"); }, escalationMs);
        timer.unref?.();
      };
      void (async () => {
        for await (const _chunk of spawned.stderr) { /* intentionally discarded */ }
      })().catch((error: unknown) => {
        report(error);
      });
      return {
        stdout: (async function* () {
          try {
            for await (const chunk of spawned.stdout) {
              yield typeof chunk === "string" ? chunk : chunk.toString("utf8");
            }
          } finally {
            // Consumer abandoned iteration (or stream ended): never leave
            // the subprocess running behind a dropped iterator (#14179).
            killChild();
          }
        })(),
        kill: killChild,
        onExit: (handler) => {
          if (settled) { handler(settled); return () => undefined; }
          exitListeners.add(handler);
          return () => exitListeners.delete(handler);
        },
        whenExit: () => exitPromise,
      };
    },
  };
}

/**
 * Production launcher entry (#14225 PATH-13): requires a resolver-minted
 * branded verdict, resolves the pinned Dockerfile binary with no override,
 * and spawns through the real node child_process boundary with no injected
 * command/path/spawn. Raw primitives stay module-private.
 */
export function createOpencodeRuntimeLauncher(options: {
  verdict: OpencodeRouteVerdict;
  cwd: string;
  environment: () => Record<string, string>;
  buildArgs: () => readonly string[];
  onDiagnostic?: (error: unknown) => void;
}): OpencodeLauncher {
  assertOpencodeRouteVerdict(options.verdict);
  const route = options.verdict.route;
  return createOpencodeLauncher({
    command: resolveOpencodeBinary(),
    cwd: options.cwd,
    environment: options.environment,
    buildArgs: options.buildArgs,
    spawn: nodeSpawnFn(),
    endpoint: opencodeProxyEndpoint(route),
    onDiagnostic: options.onDiagnostic,
  });
}

/** TEST-ONLY launcher seam (#14225): retains the injected spawn/command
 *  surface for unit fixtures, gated to VITEST / NODE_ENV=test. */
export function createOpencodeLauncherForTest(options: {
  command: string;
  cwd: string;
  environment: () => Record<string, string>;
  buildArgs: () => readonly string[];
  spawn?: OpencodeSpawnFn;
  spawnImpl?: typeof nodeSpawn;
  killEscalationMs?: number;
  endpoint?: { url: string; allowedHosts: readonly string[] };
  onDiagnostic?: (error: unknown) => void;
}): OpencodeLauncher {
  assertOpencodeTestEnvironment();
  const { spawnImpl, spawn: injectedSpawn, ...rest } = options;
  return createOpencodeLauncher({
    ...rest,
    spawn: injectedSpawn ?? nodeSpawnFn(spawnImpl),
  });
}
