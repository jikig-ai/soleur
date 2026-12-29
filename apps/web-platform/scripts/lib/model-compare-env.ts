/**
 * #14551: the first import of scripts/model-compare.ts, so it runs before any server module reads the environment.
 *
 * It keeps a short list of variables and drops the rest: a developer's shell (or the Claude Code session that starts this)
 * can carry an effort level, a proxy or a second credential, and the chapter router hands its whole environment to the CLI.
 */
const KEEP = new Set([
  "PATH", "HOME", "LANG", "LC_ALL", "TERM", "USER", "SHELL", "TMPDIR", "NODE_ENV",
  "ANTHROPIC_API_KEY", "ANTHROPIC_BASE_URL", "DOPPLER_CONFIG",
]);
/** Variables that send model calls somewhere else than the vendor's API, or bill another account. */
const REDIRECTS = /^(ANTHROPIC_(BASE_URL|UNIX_SOCKET|AUTH_TOKEN|CUSTOM_HEADERS)|CLAUDE_CODE_(USE_.*|OAUTH_TOKEN)|_CLAUDE_CODE_ASSUME_.*|https?_proxy|all_proxy)$/i;

/** Names only, never values. A paid run refuses when this is not empty. */
export const redirectsSet: readonly string[] = Object.keys(process.env).filter((name) => process.env[name] && REDIRECTS.test(name));

for (const name of Object.keys(process.env)) if (!KEEP.has(name)) delete process.env[name];
// The server modules log to stdout, where this script prints one line per cell.
process.env.LOG_LEVEL = "silent";
// The chapter router passes this environment on. The CLI names each session with a call of its own, and a slow one is billed
// after the result, where nobody books it. The chat options switch it off already.
process.env.CLAUDE_CODE_DISABLE_TERMINAL_TITLE = "1";
