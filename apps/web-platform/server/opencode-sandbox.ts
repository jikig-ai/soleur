import { buildAgentSandboxConfig, type AgentSandboxConfig } from "./agent-runner-sandbox-config";
import { createOpencodeTenantRoots, type OpencodeTenantRoots } from "./opencode-launcher";

/**
 * Branded OpenCode sandbox config (#14220, #14228): the ONLY mint is
 * `buildOpencodeSandboxConfig` below, in this module — the brand helper is
 * module-private, so no importer can brand an arbitrary look-alike. The
 * minted config is frozen (config, filesystem, denyRead) so post-brand
 * mutation cannot weaken the deny-read gate the brand attests to.
 * Consumers export only the `isBrandedOpencodeSandboxConfig` predicate.
 */
const brandedSandboxConfigs = new WeakSet<object>();

function brandOpencodeSandboxConfig(config: AgentSandboxConfig): AgentSandboxConfig {
  Object.freeze(config.filesystem.denyRead);
  Object.freeze(config.filesystem);
  Object.freeze(config);
  brandedSandboxConfigs.add(config);
  return config;
}

export function isBrandedOpencodeSandboxConfig(value: unknown): boolean {
  return typeof value === "object" && value !== null && brandedSandboxConfigs.has(value);
}

/** Every derived tenant root a branded config must deny-read (#14220). */
export function denyReadRootsForTenantRoots(roots: OpencodeTenantRoots): string[] {
  return [
    roots.tenantRoot, roots.home, roots.configHome, roots.dataHome,
    roots.cacheHome, roots.stateHome, roots.configDir, roots.dataDir,
  ];
}

/**
 * Sandbox config for an OpenCode run: every derived tenant root deny-read.
 * Derives the tenant roots itself unless the caller (dispatch prepare)
 * already derived them once for this dispatch (#14228 PERF-04) — pass
 * `tenantRoots` to reuse that single derivation instead of paying a second
 * create+mkdir/chmod/realpath cycle at spawn. `buildAgentSandboxConfig`
 * does bounded synchronous FS (staging/peer/transcript dirs) once per
 * build; keep it once-only per dispatch.
 */
export function buildOpencodeSandboxConfig(
  workspacePath: string,
  opts: {
    tenantBase: string;
    tenantKey: string;
    tenantRoots?: OpencodeTenantRoots;
    allowGithubEgress?: boolean;
    allowWebEgress?: boolean;
  },
): AgentSandboxConfig {
  const roots = opts.tenantRoots ?? createOpencodeTenantRoots(opts.tenantBase, opts.tenantKey);
  return brandOpencodeSandboxConfig(buildAgentSandboxConfig(workspacePath, {
    allowGithubEgress: opts.allowGithubEgress,
    allowWebEgress: opts.allowWebEgress,
    denyReadExtra: denyReadRootsForTenantRoots(roots),
  }));
}
