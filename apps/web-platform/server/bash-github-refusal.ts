/**
 * #12668: did GitHub refuse what a shell command asked for? The web conversation's shell holds a read-only GitHub token, so a
 * push or a write with `gh` comes back as a refusal in the command's own output. Pure: the output in, a closed code out.
 *
 * The code is a usage signal, not a control. Shell output can be forged, and GitHub sends the same text when a READ permission
 * is missing. A new issue on a public repository is accepted by GitHub, so nothing here sees it.
 *
 * The patterns come from texts measured on 2026-12-30 (phase0-probe.md in the spec directory of #12668). Each one needs a
 * line that only GitHub's answer carries. A bare 403 or `Forbidden` is no proof: the sandbox proxy refuses with those too.
 */

export type BashGithubRefusalCode = "gh_permission_refused" | "git_push_refused";

/** Only the last 16 KB of the output is read: a refused command ends with its refusal, and the scan stays cheap. */
export const BASH_GITHUB_REFUSAL_SCAN_CHARS = 16 * 1024;

/** git prints GitHub's answer behind `remote: `. */
const GIT_PUSH_REFUSED = /^remote: (?:Write access to repository not granted\.|Permission to \S+ denied to )/m;

/** `gh` puts one of these in front of GitHub's message; the JSON form is the answer itself, as `gh api` and curl print it. */
const GH_PERMISSION_REFUSED = /(?:\bgh: |\bGraphQL: |\bHTTP 403: |"message":\s?")Resource not accessible by integration\b/;

/** The refusal in a shell command's output, or null. A push wins over `gh`: when both are refused, the push came first. */
export function classifyBashGithubRefusal(output: string): BashGithubRefusalCode | null {
  const tail = output.slice(-BASH_GITHUB_REFUSAL_SCAN_CHARS);
  if (GIT_PUSH_REFUSED.test(tail)) return "git_push_refused";
  if (GH_PERMISSION_REFUSED.test(tail)) return "gh_permission_refused";
  return null;
}
