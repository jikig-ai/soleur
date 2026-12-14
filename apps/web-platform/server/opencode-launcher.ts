import { createHash } from "node:crypto";
import { accessSync, chmodSync, constants, mkdirSync, rmSync } from "fs";
import { isAbsolute, join, resolve, sep } from "path";
import {
  OPENCODE_BINARY_PATH,
  assertOpencodeEndpoint,
  opencodeError,
} from "./opencode-route-config";
import type { OpencodeRoute } from "./opencode-route-config";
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

/**
 * Per-tenant HOME + all four XDG roots (measured necessity: setting only
 * HOME lets XDG_CACHE_HOME etc. resolve back to a shared host dir).
 * Every root is created 0700 — the opencode data dir holds the session DB
 * and logs and is itself deny-read from the tenant's own tools (Phase 4).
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
  return roots;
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
  rmSync(target, { recursive: true, force: true });
}

/** Roots the tenant's own Bash tools must not read (sandbox denyRead seam). */
export function opencodeDenyReadRoots(roots: OpencodeTenantRoots): string[] {
  return [roots.configHome, roots.dataHome, roots.cacheHome, roots.stateHome];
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
  };
  env[route.credentialEnvVar] =
    route.credentialShape === "proxy" ? OPENCODE_PROXY_PLACEHOLDER : lease.accessToken;
  return env;
}

const BINARY_CANDIDATES = [OPENCODE_BINARY_PATH, "/usr/bin/opencode"] as const;

/**
 * Binary resolution: the Dockerfile-pinned image path first, then the host
 * path. Absent everywhere → typed failure carrying the candidate list
 * (never a silent PATH-discovered different binary).
 */
export function resolveOpencodeBinary(options: {
  exists?: (path: string) => boolean;
  env?: Record<string, string | undefined>;
} = {}): string {
  const exists = options.exists ?? ((p: string) => {
    try { accessSync(p, constants.X_OK); return true; } catch { return false; }
  });
  const candidates = [
    ...(options.env?.OPENCODE_BIN ? [options.env.OPENCODE_BIN] : []),
    ...BINARY_CANDIDATES,
  ];
  for (const candidate of candidates) {
    if (exists(candidate)) return candidate;
  }
  throw opencodeError("opencode binary unavailable", "opencode_binary_unavailable", {
    resolvedCandidates: [...candidates],
  });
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
export function createOpencodeLauncher(options: {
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
      const killChild = () => {
        if (settled) return;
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
