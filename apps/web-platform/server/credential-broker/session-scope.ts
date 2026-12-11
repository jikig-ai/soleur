/**
 * The session's repository scope (#11637 PR-3b1; CTO F72, F89, F94; AC-B20): the one source the classifier's allowlist
 * (`InterceptSession.repositories`) reads now, and that PR-3b2's token mint extends in this same function
 * (`tokenRepositoryNames`, `BROKER_TOKEN_PERMISSIONS`). Import-free and pure (Guard 8).
 *
 * Input: the connected repository URL(s) the server resolved for the session (`workspaces.repo_url`, ADR-044, stored by
 * `normalizeRepoUrl` as `https://github.com/<Owner>/<Repo>`), never a request field (CLO B-7). `null` means no session.
 *
 * Only exactly `https://github.com/<owner>/<repo>` is accepted, with at most one `.git` suffix and one trailing slash
 * (scheme and host in any case). Every other spelling is dropped, not repaired: another host, `http:`, the ssh forms
 * (`git@github.com:o/r.git`, `ssh://`), a port, userinfo, a trailing dot, extra path segments, a query, a fragment, a
 * percent-encoding, a backslash or whitespace. The stored form never has them, and a WHATWG URL parse would quietly
 * repair several (backslashes, tabs, dot-segments), which is why this is a whole-string match and not `new URL`.
 * Owner and repo are lowercased here (F94: `parseConnectedRepo` keeps case and ignores the host) and must then fit the vend
 * repository shape of `canonical.ts`, so every entry can be hashed. When no repository survives, the answer is `null`:
 * no scope, and in PR-3b2 no chain (F94).
 */

export interface SessionRepoScope {
  /** Lowercase `owner/repo`, deduplicated, first-seen order. Frozen. */
  readonly repositories: readonly string[];
}

// Scheme and host are matched case-insensitively; the owner and repo groups are lowercased below. Neither group admits `/`,
// so the lazy repo group and the optional suffixes cannot backtrack beyond one segment.
const CONNECTED_REPO_URL_RE = /^https:\/\/github\.com\/([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+?)(?:\.git)?\/?$/i;

// The vend repository shape (`vendRepository` in server/approval/canonical.ts): a GitHub login, then a repo name that is
// never `.` or `..`.
const REPOSITORY_RE = /^[a-z0-9](?:[a-z0-9-]{0,38})\/(?!\.{1,2}$)[a-z0-9._-]{1,100}$/;

function repositoryOf(url: string | null): string | null {
  if (typeof url !== "string") return null;
  const m = CONNECTED_REPO_URL_RE.exec(url);
  // `/<owner>/.git` is the suffix alone: no repository name is left.
  if (!m || m[2].toLowerCase() === ".git") return null;
  const repository = `${m[1]}/${m[2]}`.toLowerCase();
  return REPOSITORY_RE.test(repository) ? repository : null;
}

/** `{ repositories }` for the session's connected repo URL(s); `null` when there is no session or no github.com repository. */
export function sessionRepoScope(connected: string | null | ReadonlyArray<string | null>): SessionRepoScope | null {
  if (connected === null) return null;
  const urls = typeof connected === "string" ? [connected] : connected;
  const repositories: string[] = [];
  for (const url of urls) {
    const repository = repositoryOf(url);
    if (repository !== null && !repositories.includes(repository)) repositories.push(repository);
  }
  if (repositories.length === 0) return null;
  return Object.freeze({ repositories: Object.freeze(repositories) });
}
