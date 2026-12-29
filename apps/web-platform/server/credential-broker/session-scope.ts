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
 *
 * PR-3b2 (CTO F4, G7; CLO L11; AC-B20b, AC-L15): the same call carries the token half. `tokenRepositoryNames` is what
 * the scoped mint posts (GitHub's access-tokens body takes repository NAMES inside the installation's account), and
 * `permissions` is the frozen `BROKER_TOKEN_PERMISSIONS`; the mint reads `repositories` back as its allowlist, so the
 * classifier and the token are bounded by one value.
 */

/** A permission the broker's scoped token may carry (F4). */
export type BrokerPermission = "contents" | "pull_requests" | "issues" | "metadata" | "actions" | "checks";

/**
 * The broker token's permission map (CTO F4, CLO L11): six entries, each at or below the App manifest's
 * `default_permissions` (test-pinned). `actions` and `checks` are reads so `gh run view` and check-run REST reads keep
 * working; none of the F94 grants (`secrets`, `administration`, `workflows`, ...) is here. Pinned exactly by the
 * session-scope test; widening it is a CLO re-screen.
 */
export const BROKER_TOKEN_PERMISSIONS = Object.freeze({
  contents: "write",
  pull_requests: "write",
  issues: "write",
  metadata: "read",
  actions: "read",
  checks: "read",
} as const satisfies Readonly<Record<BrokerPermission, "read" | "write">>);

export interface SessionRepoScope {
  /** Lowercase `owner/repo`, deduplicated, first-seen order. Frozen. The classifier allowlist and the mint's readback. */
  readonly repositories: readonly string[];
  /** The repo half of each entry (lowercase), deduplicated, first-seen order. Frozen. The scoped mint's `repositories`. */
  readonly tokenRepositoryNames: readonly string[];
  /** Always `BROKER_TOKEN_PERMISSIONS` itself (the same frozen object). */
  readonly permissions: typeof BROKER_TOKEN_PERMISSIONS;
  /**
   * The repository's default branch, exactly as GitHub spells it (#14893): the classifier refuses a push to it. Null: unknown,
   * which refuses every push. `sessionRepoScope` answers null; `withDefaultBranch` adds the name read once at admission.
   */
  readonly defaultBranch: string | null;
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
  const tokenRepositoryNames: string[] = [];
  for (const repository of repositories) {
    const name = repository.slice(repository.indexOf("/") + 1);
    if (!tokenRepositoryNames.includes(name)) tokenRepositoryNames.push(name);
  }
  return Object.freeze({
    repositories: Object.freeze(repositories),
    tokenRepositoryNames: Object.freeze(tokenRepositoryNames),
    permissions: BROKER_TOKEN_PERMISSIONS,
    defaultBranch: null,
  });
}

// 1 to 255 characters with no space or control character: the limit the handshake checks (`ChannelSessionSchema`). Letter case
// and every other character are kept, because git compares ref names byte for byte.
const DEFAULT_BRANCH_RE = /^[!-~\u0080-\uffff]{1,255}$/;

/**
 * Whether GitHub's answer is a default-branch name the broker can compare a push with (#14893). A name that starts with `refs/`
 * is not: read as a full ref name, it would protect a branch nobody has and leave the real one open.
 */
export const isUsableDefaultBranch = (name: unknown): name is string =>
  typeof name === "string" && DEFAULT_BRANCH_RE.test(name) && !name.startsWith("refs/");

/**
 * The scope with its repository's default branch (#14893). A `name` that is no usable branch name is unknown, never a guess such
 * as `main`; so is any name for a scope of more than one repository, because one name can't stand for both.
 */
export function withDefaultBranch(scope: SessionRepoScope, name: unknown): SessionRepoScope {
  return Object.freeze({ ...scope, defaultBranch: scope.repositories.length === 1 && isUsableDefaultBranch(name) ? name : null });
}
