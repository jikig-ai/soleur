import { buildAgentSandboxConfig, type AgentSandboxConfig } from "./agent-runner-sandbox-config";
import { createOpencodeTenantRoots, type OpencodeTenantRoots } from "./opencode-launcher";
import { opencodeError } from "./opencode-route-config";

/**
 * Branded OpenCode sandbox config (#14220, #14228): the ONLY mint is
 * `buildOpencodeSandboxConfig` below, in this module — the brand helper is
 * module-private, so no importer can brand an arbitrary look-alike. The
 * minted config is deep-frozen (every field family) so post-brand
 * mutation cannot weaken the deny-read gate the brand attests to.
 * Consumers export only the `isBrandedOpencodeSandboxConfig` predicate.
 */
const brandedSandboxConfigs = new WeakSet<object>();

function deepFreeze(value: unknown): void {
  if (typeof value !== "object" || value === null || Object.isFrozen(value)) return;
  for (const child of Object.values(value)) deepFreeze(child);
  Object.freeze(value);
}

function brandOpencodeSandboxConfig(config: AgentSandboxConfig): AgentSandboxConfig {
  // SEC-F2 (#14228): deep-freeze every field family (filesystem incl.
  // allowWrite/allowRead, network incl. allowedDomains, credentials incl.
  // envVars entries, index-signature extras) so post-brand mutation of any
  // gate-consumed surface refuses.
  deepFreeze(config);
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
 * SEC-F1 (#14228): roots are ALWAYS derived here from (tenantBase,
 * tenantKey) via `createOpencodeTenantRoots` — a supplied-roots override
 * seam would break the tenantKey↔roots↔sandbox binding (a fabricated
 * self-consistent pair would mint under another workspace's attribution
 * and skip mkdir/chmod/realpath containment). A smuggled `tenantRoots`
 * key that differs from the derivation refuses typed; an equal supply is
 * ignored in favour of the fresh derivation.
 */
export function buildOpencodeSandboxConfig(
  workspacePath: string,
  opts: {
    tenantBase: string;
    tenantKey: string;
    allowGithubEgress?: boolean;
    allowWebEgress?: boolean;
  },
): AgentSandboxConfig {
  const roots = createOpencodeTenantRoots(opts.tenantBase, opts.tenantKey);
  const supplied = (opts as unknown as Record<string, unknown>).tenantRoots;
  if (supplied !== undefined) {
    const fields: (keyof OpencodeTenantRoots)[] = [
      "tenantBase", "tenantRoot", "home", "configHome", "dataHome",
      "cacheHome", "stateHome", "configDir", "dataDir",
    ];
    const mismatch = !supplied || typeof supplied !== "object" ||
      fields.some((f) => (supplied as Record<string, unknown>)[f] !== roots[f]);
    if (mismatch) {
      throw opencodeError(
        "OpenCode sandbox tenant roots do not match the derived roots for this tenant",
        "opencode_sandbox_config_invalid",
      );
    }
  }
  return brandOpencodeSandboxConfig(buildAgentSandboxConfig(workspacePath, {
    allowGithubEgress: opts.allowGithubEgress,
    allowWebEgress: opts.allowWebEgress,
    denyReadExtra: denyReadRootsForTenantRoots(roots),
  }));
}
