/**
 * The one source of truth for the four GitHub hosts the credential broker may inject a credential for (#11637,
 * ADR-311, ADR-325). Every other list that names them (the spike harness router, policy, egress-proxy config and the
 * session-CA name constraints) is checked against this tuple by
 * test/credential-broker/inject-hosts-consistency.test.ts.
 *
 * Import-free on purpose: `server/approval/canonical.ts` reads it to refuse a vend action on another host.
 */

export const GITHUB_INJECT_HOSTS = Object.freeze([
  "github.com",
  "api.github.com",
  "uploads.github.com",
  "codeload.github.com",
] as const);

export type GithubInjectHost = (typeof GITHUB_INJECT_HOSTS)[number];

const HOSTS = new Set<string>(GITHUB_INJECT_HOSTS);

/** Exact, case-sensitive membership. No wildcard, no case-folding, no trailing-dot stripping. */
export function isGithubInjectHost(host: string): host is GithubInjectHost {
  return HOSTS.has(host);
}
