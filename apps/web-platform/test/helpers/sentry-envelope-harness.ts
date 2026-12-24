// #14616: records what the browser Sentry SDK really sends.
//
// The suites replace the TRANSPORT and read whole serialized envelopes. Testing the hooks one by one
// would miss what does not pass through a hook: session pings, client reports, internal SDK events.
//
// It loads the real BROWSER build. Under Node the package resolves to its server build, which has no
// tracing, breadcrumb or session integrations, so every "nothing leaves" assertion would pass for the
// wrong reason. The SDK keeps state on a global that `vi.resetModules()` does not clear, which is why
// the visitor and the probe run live in two files.
import { createRequire } from "node:module";
import { vi } from "vitest";

type BrowserSdk = typeof import("@sentry/nextjs");

export interface SentItem {
  type: string;
  // Untyped on purpose: the suites assert on fields that must NOT be there.
  payload: Record<string, any>;
  /** The whole envelope, as it would go over the wire. */
  raw: string;
}

interface Recorder {
  sent: SentItem[];
  initError: Error | null;
  fetches?: FetchCall[];
}

// On the global, because `loadPage` resets the module registry and this file with it.
const store = globalThis as unknown as { __sentryRecorder?: Recorder };
export const recorder: Recorder = (store.__sentryRecorder ??= { sent: [], initError: null });

export const PLACEHOLDER_DSN = "https://00000000000000000000000000000000@o0.ingest.de.sentry.io/0";
export const VERSION = "9.8.7";
export const SHA = "feedface";

export function loadBrowserSdk(): BrowserSdk {
  const require = createRequire(import.meta.url);
  const manifest = require.resolve("@sentry/nextjs/package.json");
  return require(manifest.replace(/package\.json$/, "build/cjs/index.client.js"));
}

function record(body: string | Uint8Array): void {
  const raw = typeof body === "string" ? body : new TextDecoder().decode(body);
  const lines = raw.split("\n");
  for (let i = 1; i < lines.length && lines[i] !== ""; i += 2) {
    // An attachment is not JSON. A throw here would vanish inside the transport, and the suite would
    // read "nothing else was sent". So whatever cannot be read is recorded as such.
    try {
      recorder.sent.push({ type: JSON.parse(lines[i]).type, payload: JSON.parse(lines[i + 1]), raw });
    } catch {
      recorder.sent.push({ type: "unreadable", payload: {}, raw });
    }
  }
}

/** The factory for `vi.mock("@sentry/nextjs")`: the real SDK, with `init` given a recording transport. */
export function recordingSdk() {
  const sdk = loadBrowserSdk();
  return {
    ...sdk,
    init(options: NonNullable<Parameters<BrowserSdk["init"]>[0]>) {
      if (recorder.initError) throw recorder.initError;
      return sdk.init({
        ...options,
        transport: (transportOptions: Parameters<BrowserSdk["createTransport"]>[0]) =>
          sdk.createTransport(transportOptions, async (request) => {
            record(request.body);
            return { statusCode: 200 };
          }),
      });
    },
  };
}

/** Loads the start module as a fresh page would, and returns the SDK it started. */
export async function loadPage(url: string, env: Record<string, string> = {}) {
  vi.resetModules();
  vi.stubEnv("NODE_ENV", "production");
  vi.stubEnv("NEXT_PUBLIC_SENTRY_DSN", PLACEHOLDER_DSN);
  vi.stubEnv("BUILD_VERSION", VERSION);
  vi.stubEnv("BUILD_SHA", SHA);
  for (const [name, value] of Object.entries(env)) vi.stubEnv(name, value);
  (window as unknown as { happyDOM: { setURL(url: string): void } }).happyDOM.setURL(url);
  recorder.sent.length = 0;
  const sdk = (await import("@sentry/nextjs")) as BrowserSdk;
  sdk.getCurrentScope().clear();
  sdk.getIsolationScope().clear();
  sdk.getGlobalScope().clear();
  await import("@/instrumentation-client");
  return sdk;
}

export async function flushed(sdk: BrowserSdk): Promise<SentItem[]> {
  await sdk.flush(2000);
  return recorder.sent;
}

export const eventsOf = (items: SentItem[]) => items.filter((i) => i.type === "event");

export interface FetchCall {
  url: string;
  headers: Headers;
}

/**
 * Installs a stub `fetch` once per file and returns its emptied call list. Once, because the SDK wraps
 * the function that it finds at its first start and never again. It wraps only what looks native.
 */
export function stubFetch(): FetchCall[] {
  if (recorder.fetches) {
    recorder.fetches.length = 0;
    return recorder.fetches;
  }
  const calls: FetchCall[] = (recorder.fetches = []);
  const stub = async (input: RequestInfo | URL, init?: RequestInit) => {
    calls.push({ url: String(input), headers: new Headers(init?.headers) });
    return new Response("{}", { status: 200 });
  };
  stub.toString = () => "function fetch() { [native code] }";
  globalThis.fetch = stub as typeof fetch;
  return calls;
}

export function setProperty(target: object, name: string, value: unknown): void {
  Object.defineProperty(target, name, { configurable: true, get: () => value });
}

export async function hidePage(): Promise<void> {
  setProperty(document, "visibilityState", "hidden");
  document.dispatchEvent(new Event("visibilitychange"));
  window.dispatchEvent(new Event("pagehide"));
  await new Promise((resolve) => setTimeout(resolve, 50));
  setProperty(document, "visibilityState", "visible");
}
