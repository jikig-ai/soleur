// Cast-free, idempotent egress network guard for offline Gate 1 tests.
// Imported on line 1 of helpers.ts and every *.test.ts so repo-root `bun test`
// stays guarded even without a nested bunfig.toml.

interface FetchWithPreconnect {
  (input: string | URL | Request, init?: RequestInit): Promise<Response>;
  preconnect?: (url: string | URL) => void;
}

let installedGuard: FetchWithPreconnect | null = null;

function buildGuard(): FetchWithPreconnect {
  const guard: FetchWithPreconnect = async (input: string | URL | Request): Promise<Response> => {
    const target =
      typeof input === "string"
        ? input
        : input instanceof URL
          ? input.toString()
          : input.url;
    throw new Error(
      `factory-orchestrator tests: outbound network access refused (${target}); inject a Fetcher fake instead.`,
    );
  };
  guard.preconnect = (_url: string | URL): void => {
    throw new Error("factory-orchestrator tests: outbound preconnect refused.");
  };
  return guard;
}

/**
 * Installs the offline network guard onto `globalThis.fetch` idempotently.
 */
export function installNetworkGuard(): void {
  if (installedGuard !== null && globalThis.fetch === installedGuard) {
    return;
  }
  installedGuard = buildGuard();
  globalThis.fetch = installedGuard;
}

/**
 * Returns true when `globalThis.fetch` is currently protected by the guard.
 */
export function isNetworkGuardInstalled(): boolean {
  return installedGuard !== null && globalThis.fetch === installedGuard;
}

installNetworkGuard();
