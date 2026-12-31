// The environment variables that carry the owner's Anthropic credential into an
// agent session (#9601, ADR-272). `buildAgentEnv` injects exactly one of these
// per scheme, and `buildAgentSandboxConfig` denies this set to sandboxed Bash,
// with the OpenCode route keys and the excluded names below on top.
// Both read the names from here, and
// `test/agent-sandbox-credential-deny.test.ts` derives the injected set from
// `buildAgentEnv`'s output and requires it to equal this one, so a third auth
// variable added on the injection side fails that test rather than going unseen.
//
// Dependency-free on purpose. The canary capture path imports the sandbox config
// lazily, and importing it must not pull `agent-env`'s graph (providers,
// plugin-path) behind it, so the names live in a module with no runtime
// imports. The credential-shape union type lives in opencode-route-config;
// this module stays literal-only names plus the structural derivation below.

/** Raw Anthropic API key (per-token billing). */
export const API_KEY_ENV_VAR = "ANTHROPIC_API_KEY" as const;

/** Claude Code subscription OAuth token. */
export const OAUTH_ENV_VAR = "CLAUDE_CODE_OAUTH_TOKEN" as const;

export const AGENT_AUTH_ENV_VARS = Object.freeze([
  API_KEY_ENV_VAR,
  OAUTH_ENV_VAR,
] as const);

/**
 * CTO T1 / W02 (#14404): dedicated legacy-consumer exclusion (distinct from
 * `EXCLUDED_FROM_SERVICES_UI`) for stored credentials a Claude session must not
 * receive. OpenRouter is scoped strictly to hosted OpenCode. GitHub: a stored
 * token can write, so in the shell it would undo the read-only installation
 * token (#12668); the row is not even decrypted.
 * Excluded from legacy Claude session injection (`ALLOWED_SERVICE_ENV_VARS` and
 * `getUserServiceTokens`) while explicitly retained in the legacy sandbox tool
 * deny census (`agent-runner-sandbox-config.ts`). Dependency-free so tests
 * mocking `server/providers` or `server/agent-env` are unaffected.
 */
export const LEGACY_EXCLUDED_SERVICE_PROVIDERS: ReadonlySet<string> = new Set([
  "openrouter",
  "github",
]);

export const LEGACY_EXCLUDED_SERVICE_ENV_VARS: ReadonlySet<string> = new Set([
  "OPENROUTER_API_KEY",
  "GITHUB_TOKEN",
]);

/**
 * feat-cloud-harness-sandbox-eligibility (ADR-349) — the ONE derivation point
 * for the OpenCode credential deny census. A route in `env` credential shape
 * puts its provider key in the OpenCode process env, so that env-var NAME
 * enters the sandbox deny set; a `proxy`-shape route stamps the real key
 * server-side at the loopback proxy and its process env carries only a
 * non-secret placeholder, so it contributes NO name. Structural input (no
 * import of the route-config module) keeps this file dependency-free; the
 * census test derives the injected set from the launcher's env builder and
 * requires equality with this derivation (Guard 2).
 */
export interface OpencodeCredentialRouteShape {
  readonly credentialEnvVar: string;
  // Structural: the union type itself lives in opencode-route-config (the
  // `"env"` literal here would trip this module's no-env-access census).
  readonly credentialShape: string;
}

export function deriveOpencodeCredentialEnvVars(
  routes: readonly OpencodeCredentialRouteShape[],
): string[] {
  return Array.from(
    new Set(routes.filter((r) => r.credentialShape !== "proxy").map((r) => r.credentialEnvVar)),
  ).sort();
}
