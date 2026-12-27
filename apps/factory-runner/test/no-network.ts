// Cast-free, idempotent egress guard for the offline runner suite. Imported on line 1 of
// helpers.ts and of every *.test.ts (a source-scan case pins it), so a repo-root `bun test`
// that ignores the package's --preload stays guarded too.
//
// Two layers: `globalThis.fetch` is replaced, and `net.Socket.prototype.connect` refuses any
// TCP destination that is not loopback (node:http and node:https, the runner's only outbound
// path, connect through it under both Bun and Node). Loopback stays open for the in-process
// servers the tests start on 127.0.0.1.

import * as net from "node:net";

interface FetchWithPreconnect {
  (input: string | URL | Request, init?: RequestInit): Promise<Response>;
  preconnect: (url: string | URL) => void;
}

/** Message prefix every refusal carries (tests assert on it). */
export const NETWORK_REFUSED = "factory-runner tests: outbound network access refused";

let installedFetch: FetchWithPreconnect | null = null;
let socketGuardInstalled = false;

function buildFetchGuard(): FetchWithPreconnect {
  const fn = async (input: string | URL | Request): Promise<Response> => {
    const target = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
    throw new Error(`${NETWORK_REFUSED} (${target}); inject a CallbackTransport fake instead.`);
  };
  return Object.assign(fn, {
    preconnect: (_url: string | URL): void => {
      throw new Error(`${NETWORK_REFUSED} (preconnect).`);
    },
  });
}

const LOOPBACK_HOSTS = new Set(["localhost", "127.0.0.1", "::1", "[::1]"]);

/** Whether a connect target is loopback (or a unix socket path). */
export function isLoopbackTarget(host: unknown, path: unknown): boolean {
  if (typeof path === "string" && path.length > 0) return true;
  if (host === undefined || host === null) return true; // Node's default host is localhost
  if (typeof host !== "string") return false;
  return LOOPBACK_HOSTS.has(host) || /^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(host);
}

function connectTarget(args: ReadonlyArray<unknown>): { readonly host: unknown; readonly path: unknown } {
  const first = args[0];
  const opts: unknown = Array.isArray(first) ? first[0] : first;
  if (opts !== null && typeof opts === "object") {
    return { host: Reflect.get(opts, "host"), path: Reflect.get(opts, "path") };
  }
  if (typeof opts === "string") return { host: undefined, path: opts };
  return { host: typeof args[1] === "string" ? args[1] : undefined, path: undefined };
}

function installSocketGuard(): void {
  if (socketGuardInstalled) return;
  socketGuardInstalled = true;
  const proto = net.Socket.prototype;
  const original: unknown = Reflect.get(proto, "connect");
  if (typeof original !== "function") return;
  const guarded = function (this: net.Socket, ...args: unknown[]): unknown {
    const target = connectTarget(args);
    if (!isLoopbackTarget(target.host, target.path)) {
      const err = new Error(`${NETWORK_REFUSED} (${String(target.host)}).`);
      process.nextTick(() => this.destroy(err));
      return this;
    }
    return Reflect.apply(original, this, args);
  };
  Reflect.set(proto, "connect", guarded);
}

/** Installs both guards idempotently. */
export function installNetworkGuard(): void {
  installSocketGuard();
  if (installedFetch !== null && globalThis.fetch === installedFetch) return;
  installedFetch = buildFetchGuard();
  globalThis.fetch = installedFetch;
}

/** Whether the fetch guard is installed. */
export function isNetworkGuardInstalled(): boolean {
  return installedFetch !== null && globalThis.fetch === installedFetch && socketGuardInstalled;
}

installNetworkGuard();
