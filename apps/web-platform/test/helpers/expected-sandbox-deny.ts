import { AGENT_AUTH_ENV_VARS, deriveOpencodeCredentialEnvVars } from "@/server/agent-auth-env-vars";
import { OPENCODE_PRODUCTION_ROUTES } from "@/server/opencode-route-config";

/**
 * Denied in every session although nothing injects it: a stored GitHub token can write, the shell's own token can only read
 * (#12668; the one known exception, opening an issue on a public repository, is #15000).
 * A literal, never read from `LEGACY_EXCLUDED_SERVICE_ENV_VARS`, so dropping the name from the product fails the tests.
 */
export const DENIED_NEVER_INJECTED = "GITHUB_TOKEN";

/**
 * The names a session without Agent web access must hide from its sandboxed commands, sorted: the Anthropic names, the
 * OpenCode credentials of the production routes (#14177) and the stored GitHub token. One list for every test that pins it.
 */
export function expectedBaselineDeny(authVars: readonly string[] = AGENT_AUTH_ENV_VARS): string[] {
  return [
    ...new Set([...authVars, ...deriveOpencodeCredentialEnvVars(OPENCODE_PRODUCTION_ROUTES), DENIED_NEVER_INJECTED]),
  ].sort();
}
