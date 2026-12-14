import { accessSync, constants, mkdirSync, rmSync, writeFileSync } from "fs";
import { join } from "path";
import { OPENCODE_BINARY_PATH } from "./opencode-route-config";
import type { OpencodeRoute } from "./opencode-route-config";

export { OPENCODE_BINARY_PATH };

/** Non-secret value placed in a proxy-shape route's credential env slot. */
export const OPENCODE_PROXY_PLACEHOLDER = "opencode-proxy-placeholder" as const;

export interface OpencodeLeaseLike {
  readonly accessToken: string;
  readonly expiresAt: number;
}

export interface OpencodeTenantRoots {
  readonly home: string;
  readonly configHome: string;
  readonly dataHome: string;
  readonly cacheHome: string;
  readonly stateHome: string;
  readonly configDir: string;
  readonly dataDir: string;
}

/**
 * Per-tenant HOME + all four XDG roots (measured necessity: setting only
 * HOME lets XDG_CACHE_HOME etc. resolve back to a shared host dir).
 * Every root is created 0700 — the opencode data dir holds the session DB
 * and logs and is itself deny-read from the tenant's own tools (Phase 4).
 */
export function createOpencodeTenantRoots(base: string, tenantKey: string): OpencodeTenantRoots {
  const root = join(base, tenantKey);
  const roots: OpencodeTenantRoots = {
    home: join(root, "home"),
    configHome: join(root, "xdg-config"),
    dataHome: join(root, "xdg-data"),
    cacheHome: join(root, "xdg-cache"),
    stateHome: join(root, "xdg-state"),
    configDir: join(root, "xdg-config", "opencode"),
    dataDir: join(root, "xdg-data", "opencode"),
  };
  for (const dir of [roots.home, roots.configHome, roots.dataHome, roots.cacheHome, roots.stateHome, roots.configDir, roots.dataDir]) {
    mkdirSync(dir, { recursive: true, mode: 0o700 });
  }
  return roots;
}

export function eraseOpencodeTenantRoots(roots: OpencodeTenantRoots): void {
  rmSync(join(roots.home, ".."), { recursive: true, force: true });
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
 * credential env name. `proxy` shape: only the non-secret placeholder;
 * the real key is stamped by the loopback credential-injecting proxy.
 */
export function buildOpencodeEnvironment(
  lease: OpencodeLeaseLike,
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

/**
 * Server-generated tenant config for a proxy-shape route (DC-7 probe
 * shape, verified against opencode v2.5.1): an OpenAI-compatible custom
 * provider whose baseURL is the loopback proxy and whose apiKey is an
 * `{env:NAME}` reference — the file names the env slot, never the secret.
 */
export function writeOpencodeProxyTenantConfig(roots: OpencodeTenantRoots, route: OpencodeRoute): void {
  if (route.credentialShape !== "proxy" || !route.proxyBaseUrl) {
    throw Object.assign(new Error("opencode proxy tenant config requires a proxy route with a proxyBaseUrl"), {
      code: "opencode_proxy_unconfigured",
    });
  }
  const config = {
    $schema: "https://opencode.ai/config.json",
    provider: {
      [route.providerId]: {
        npm: "@ai-sdk/openai-compatible",
        name: route.providerId,
        options: {
          baseURL: route.proxyBaseUrl,
          apiKey: `{env:${route.credentialEnvVar}}`,
        },
        models: {
          [route.modelId.slice(route.providerId.length + 1)]: { name: route.modelId },
        },
      },
    },
  };
  writeFileSync(join(roots.configDir, "opencode.json"), JSON.stringify(config, null, 2), { mode: 0o600 });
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
  throw Object.assign(new Error("opencode binary unavailable"), {
    code: "opencode_binary_unavailable",
    resolvedCandidates: [...candidates],
  });
}

interface ChildProcessLike {
  stdin: { write(chunk: string, callback: (error?: Error | null) => void): void };
  stdout: AsyncIterable<Buffer | string>;
  stderr: AsyncIterable<Buffer | string>;
  kill(signal?: string): boolean;
  once(event: "error" | "exit", listener: (...args: unknown[]) => void): void;
  on(event: "error" | "exit", listener: (...args: unknown[]) => void): void;
}

export interface OpencodeRunProcess {
  stdout: AsyncIterable<string>;
  kill(): void;
  onExit(handler: (code?: number | null, signal?: string | null) => void): () => void;
}

export interface OpencodeLauncher {
  spawnRun(): OpencodeRunProcess;
}

/**
 * Server-owned subprocess launcher (codex-app-server-launcher mirror):
 * the caller supplies the approved binary, cwd, argv builder, and minimal
 * lease env; stderr is drained and discarded (provider diagnostics never
 * reach logs); abort escalates SIGTERM → SIGKILL.
 */
export function createOpencodeLauncher(options: {
  command: string;
  cwd: string;
  environment: () => Record<string, string>;
  buildArgs: () => readonly string[];
  spawn: (command: string, args: readonly string[], opts: { cwd: string; env: Record<string, string>; stdio: ["pipe", "pipe", "pipe"] }) => ChildProcessLike;
  killEscalationMs?: number;
}): OpencodeLauncher {
  return {
    spawnRun: () => {
      const child = options.spawn(options.command, options.buildArgs(), {
        cwd: options.cwd,
        env: options.environment(),
        stdio: ["pipe", "pipe", "pipe"],
      });
      let exited = false;
      const exitListeners = new Set<(code?: number | null, signal?: string | null) => void>();
      const notifyExit = (...args: unknown[]) => {
        if (exited) return;
        exited = true;
        for (const listener of exitListeners) listener(args[0] as number | null, args[1] as string | null);
      };
      child.on("exit", notifyExit);
      child.on("error", notifyExit);
      void (async () => {
        for await (const _chunk of child.stderr) { /* intentionally discarded */ }
      })();
      const escalationMs = options.killEscalationMs ?? 2_000;
      return {
        stdout: (async function* () {
          for await (const chunk of child.stdout) yield typeof chunk === "string" ? chunk : chunk.toString("utf8");
        })(),
        kill: () => {
          child.kill("SIGTERM");
          const timer = setTimeout(() => { if (!exited) child.kill("SIGKILL"); }, escalationMs);
          timer.unref?.();
        },
        onExit: (handler) => {
          exitListeners.add(handler);
          return () => exitListeners.delete(handler);
        },
      };
    },
  };
}
