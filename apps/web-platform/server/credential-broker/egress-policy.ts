/**
 * The credential broker's egress policy (#11637 PR-3b1; CTO F73, F90, F92; AC-B17; CLO L-j): the one copy of which requests
 * on an inject host are reads, push discovery or writes, the one host normalizer, and the one request-target split.
 * `classify.ts` adds the header and body checks on top; `intercept.ts` and every adapter's router import `normalizeHost` from
 * here (through `intercept.ts`), so the core and the router can never disagree on whether a name is an inject host.
 *
 * Pure: no I/O, no environment, no transport type. Host names come from `inject-hosts.ts` only; the REST write rules are
 * generated from `VEND_REST_ENDPOINTS` and matched with `isVendRestEndpoint` (`server/approval/canonical.ts`), never copied.
 * GraphQL has no rule: its address names no repository, so `graphql-read.ts` reads the query instead (B-6, F73; #14892).
 */
import { isVendRestEndpoint, VEND_REST_ENDPOINTS } from "@/server/approval/canonical";
import { GITHUB_INJECT_HOSTS, isGithubInjectHost, type GithubInjectHost } from "./inject-hosts";

// By position in the tuple, whose order test/credential-broker/inject-hosts-consistency.test.ts pins; the literal types follow.
export const [GITHUB_HOST, API_HOST, UPLOADS_HOST, ARCHIVE_HOST] = GITHUB_INJECT_HOSTS;

/** The one spelling of GraphQL's address, on the API host, that a request may go on with (#14892). */
export const GRAPHQL_TARGET = "/graphql";

// ---------------------------------------------------------------------------------------------------------------------------
// Host names (F90, conformance row 38)
// ---------------------------------------------------------------------------------------------------------------------------

/**
 * `inject`: the canonical spelling of an inject host. `host-spelling`: an inject host in a spelling the broker does not accept
 * (deny `not-allowlisted` / `host-spelling`, never passthrough). `other`: not an inject host in any spelling (passthrough).
 */
export type NormalizedHost = { kind: "inject"; host: GithubInjectHost } | { kind: "host-spelling" } | { kind: "other" };

const DNS_NAME = /^[a-z0-9](?:[a-z0-9-]{0,62})(?:\.[a-z0-9](?:[a-z0-9-]{0,62}))*$/;

/** The strict reading: lowercase, then at most ONE of a trailing dot or a `:443` suffix. Anything else is not canonical. */
function strictName(raw: string): string | null {
  if (!/^[\x21-\x7e]+$/.test(raw)) return null;
  let h = raw.toLowerCase();
  if (h.endsWith(":443")) h = h.slice(0, -4);
  else if (h.endsWith(".")) h = h.slice(0, -1);
  return DNS_NAME.test(h) ? h : null;
}

const UTF8 = new TextDecoder("utf-8", { ignoreBOM: true });

/** The value of one ASCII hex digit byte, or -1. The one hex helper (intercept.ts's byte-level stand-in decode uses it too). */
export function hexValue(b: number): number {
  if (b >= 0x30 && b <= 0x39) return b - 0x30;
  if (b >= 0x41 && b <= 0x46) return b - 0x37;
  if (b >= 0x61 && b <= 0x66) return b - 0x57;
  return -1;
}

/**
 * Percent-decode every valid `%XX` escape and read the bytes as UTF-8, leaving an invalid escape as it is, so decoding never
 * stops early. Never throws. One byte-level pass with no per-run allocation (review of #13848, perf P2, security S1): the
 * text's UTF-8 bytes, each escape replaced by its byte, decoded once. The bytes around an escape run are whole characters, so
 * a sequence a run leaves incomplete reads as U+FFFD exactly as when each run was decoded on its own. A decoded byte-order mark
 * is kept as U+FEFF, and a lone surrogate (never in a request's bytes) reads as U+FFFD. A text with no `%` is returned as is.
 */
export function decodePercent(s: string): string {
  if (!s.includes("%")) return s;
  const src = Buffer.from(s, "utf8");
  const out = new Uint8Array(src.length);
  let n = 0;
  for (let i = 0; i < src.length; i++) {
    if (src[i] === 0x25 && i + 2 < src.length) {
      const hi = hexValue(src[i + 1]);
      const lo = hexValue(src[i + 2]);
      if (hi !== -1 && lo !== -1) {
        out[n++] = hi * 16 + lo;
        i += 2;
        continue;
      }
    }
    out[n++] = src[i];
  }
  return UTF8.decode(out.subarray(0, n));
}

/**
 * The invisible characters a resolver, a URL parser or a server may drop from a name (the soft hyphen, the zero-width and
 * directional marks, the word joiner, the byte-order mark). Written with escapes (cq-regex-unicode-separators-escape-only).
 * The one list: the host fold and the `_method` query check (classify.ts, CLO C2) both remove it.
 */
export const INVISIBLE_CHARS = /[\u00ad\u200b-\u200f\u2060\ufeff]/g;

/** Over this many characters a name is no host a client sends (a DNS name is at most 253, a port 5): `host-spelling`, unread. */
export const MAX_HOST_CHARS = 1024;

/** Cut a port suffix: the trailing run of `[0-9:]`, from its first `:` (a linear scan; the regex it replaces was quadratic). */
function stripPortSuffix(h: string): string {
  let i = h.length;
  while (i > 0) {
    const c = h.charCodeAt(i - 1);
    if (c !== 0x3a && (c < 0x30 || c > 0x39)) break;
    i--;
  }
  const colon = h.indexOf(":", i);
  return colon === -1 ? h : h.slice(0, colon);
}

/**
 * The loose reading, used only to tell `host-spelling` from `other`: everything a resolver, an IDNA mapping or a URL parser
 * might fold. NFKC, the IDNA full stops, invisible characters, percent escapes, whitespace, userinfo, brackets, any port
 * suffix and stray dots.
 */
function looseName(raw: string): string {
  let h = raw;
  // 3 rounds: a name is short and a client or proxy encodes it at most twice. Past 3 rounds a name stays encoded and reads
  // as `other`: a passthrough that attaches no credential (verify seat N4).
  for (let i = 0; i < 3; i++) h = decodePercent(h);
  h = h
    .normalize("NFKC")
    .toLowerCase()
    .replace(/[\u3002\uff0e\uff61]/g, ".")
    // eslint-disable-next-line no-control-regex -- intentional: the loose reading drops controls, space and DEL
    .replace(/[\x00-\x20\x7f]/g, "")
    .replace(INVISIBLE_CHARS, "");
  const at = h.lastIndexOf("@");
  if (at !== -1) h = h.slice(at + 1);
  h = stripPortSuffix(h).replace(/^\[|\]$/g, "");
  return h.replace(/\.{2,}/g, ".").replace(/^\.+|\.+$/g, "");
}

/**
 * The one host normalizer (F90): lowercase, strip one trailing dot, strip `:443`. An inject host reached through any other
 * spelling (`:8443`, `:0443`, `.:443`, `..`, userinfo, fullwidth or NFKC forms, percent escapes) is `host-spelling`.
 * `null` and `undefined` (a name the carrier did not supply) are `other`. A name over 1,024 characters is `host-spelling`
 * without being read (review of #13848, perf P1): it fails closed, and no long spelling of an inject host passes through.
 */
export function normalizeHost(raw: string | null | undefined): NormalizedHost {
  if (typeof raw !== "string" || raw === "") return { kind: "other" };
  if (raw.length > MAX_HOST_CHARS) return { kind: "host-spelling" };
  const strict = strictName(raw);
  if (strict !== null && isGithubInjectHost(strict)) return { kind: "inject", host: strict };
  return isGithubInjectHost(looseName(raw)) ? { kind: "host-spelling" } : { kind: "other" };
}

// ---------------------------------------------------------------------------------------------------------------------------
// The request-target (conformance row 42)
// ---------------------------------------------------------------------------------------------------------------------------

/** An origin-form request-target, split on the exact bytes: no decoding, no folding. `query` is null when there is no `?`. */
export interface RequestTarget {
  path: string;
  segments: readonly string[];
  query: string | null;
}

/**
 * The longest request-target the core reads (escalated review of #13848, perf P2). It bounds the per-run decoding that the
 * `_method` floor in classify.ts does on agent bytes; a GitHub request-target is far shorter. Over it the target is refused,
 * which only refuses more.
 */
export const MAX_REQUEST_TARGET_CHARS = 16 * 1024;

/**
 * Splits a canonical origin-form request-target, or returns null (deny `invalid-action` / `request-target`). Refused: longer
 * than MAX_REQUEST_TARGET_CHARS, not starting with `/` (absolute-form, authority-form, `*`), any byte outside printable ASCII, `#`, `\`, `;`, a malformed `%`
 * escape anywhere; and in the path `//`, a `.` or `..` segment, `%2e`, `%2f`, `%5c`, `%25` or `%00` in any case. A single
 * trailing slash is kept as an empty last segment (so it matches no exact template).
 */
export function parseRequestTarget(raw: string): RequestTarget | null {
  if (typeof raw !== "string" || raw.length > MAX_REQUEST_TARGET_CHARS || !raw.startsWith("/")) return null;
  if (!/^[\x21-\x7e]+$/.test(raw) || /[#\\;]/.test(raw) || /%(?![0-9a-fA-F]{2})/.test(raw)) return null;
  const q = raw.indexOf("?");
  const path = q === -1 ? raw : raw.slice(0, q);
  const query = q === -1 ? null : raw.slice(q + 1);
  if (path.includes("//") || /%(?:2e|2f|5c|25|00)/i.test(path)) return null;
  const segments = path.slice(1).split("/");
  if (segments.some((s) => s === "." || s === "..")) return null;
  return { path, segments, query };
}

// ---------------------------------------------------------------------------------------------------------------------------
// Repository resolution (CLO L-j)
// ---------------------------------------------------------------------------------------------------------------------------

/** The shapes of `vendRepository` in canonical.ts, in either case: a GitHub owner, and a repository name that is never `.` or `..`. ASCII only. */
export const OWNER_NAME = "[A-Za-z0-9][A-Za-z0-9-]{0,38}";
export const REPO_NAME = "(?!\\.{1,2}(?:/|$))[A-Za-z0-9._-]{1,100}";
const OWNER = new RegExp(`^${OWNER_NAME}$`);
const REPO = new RegExp(`^${REPO_NAME}$`);

/** Where `{owner}/{repo}` sits in each host's paths: after `/repos` on the API hosts, first on the git and archive hosts. */
const REPO_PREFIX: Readonly<Record<GithubInjectHost, readonly string[]>> = Object.freeze({
  [GITHUB_HOST]: [],
  [API_HOST]: ["repos"],
  [UPLOADS_HOST]: ["repos"],
  [ARCHIVE_HOST]: [],
});

/**
 * Lowercase `owner/repo` from the exact path segments, or null when the bytes name none. On github.com one `.git` suffix is
 * dropped, so `/{o}/{r}.wiki.git/…` is `o/r.wiki`: the wiki is its own repository on the allowlist.
 */
export function resolveRepository(host: GithubInjectHost, segments: readonly string[]): string | null {
  const prefix = REPO_PREFIX[host];
  if (!prefix.every((p, i) => segments[i] === p)) return null;
  const owner = segments[prefix.length]?.toLowerCase();
  let repo = segments[prefix.length + 1]?.toLowerCase();
  if (owner === undefined || repo === undefined) return null;
  if (host === GITHUB_HOST && repo.endsWith(".git")) repo = repo.slice(0, -4);
  return OWNER.test(owner) && REPO.test(repo) ? `${owner}/${repo}` : null;
}

// ---------------------------------------------------------------------------------------------------------------------------
// The rules
// ---------------------------------------------------------------------------------------------------------------------------

/** A route the policy knows. `graphql` is read by `graphql-read.ts`; the others are classified by `classify.ts`. */
export type PolicyRoute =
  | "rest-read"
  | "archive-read"
  | "upload-pack-advert"
  | "upload-pack"
  | "lfs-batch"
  | "receive-pack-advert"
  | "receive-pack"
  | "rest-write";

/**
 * A positive template on one host. `tail` is what follows `{owner}/{repo}`: `any` (zero or more segments), `nonempty` (at
 * least one, the first non-empty) or the exact segments. `query`: `none` (no `?` at all), `any`, or the exact query bytes.
 * The method is compared byte for byte.
 */
export interface PolicyRule {
  /** Never `rest-write`: REST writes are `REST_WRITE_RULES`, matched on the repository-case path (CTO R5). */
  readonly route: Exclude<PolicyRoute, "rest-write">;
  readonly host: GithubInjectHost;
  readonly methods: readonly string[];
  readonly tail: "any" | "nonempty" | readonly string[];
  readonly query: "none" | "any" | { readonly exact: string };
}

const rule = (r: PolicyRule): PolicyRule => Object.freeze({ ...r, methods: Object.freeze([...r.methods]) });

/**
 * Reads: inject with no approval when the repository is on the session allowlist. github.com is smart-HTTP upload-pack, and the
 * Git LFS batch (PR-3e, CTO E9), whose body `classify.ts` reads: only a download injects.
 * A `rest-read` compare whose head names another repository of the fork network is `cross-repository` instead (`matchPolicy`).
 */
export const READ_RULES: readonly PolicyRule[] = Object.freeze([
  rule({ route: "rest-read", host: API_HOST, methods: ["GET", "HEAD"], tail: "any", query: "any" }),
  rule({ route: "archive-read", host: ARCHIVE_HOST, methods: ["GET", "HEAD"], tail: "nonempty", query: "any" }),
  rule({ route: "upload-pack-advert", host: GITHUB_HOST, methods: ["GET"], tail: ["info", "refs"], query: { exact: "service=git-upload-pack" } }),
  rule({ route: "upload-pack", host: GITHUB_HOST, methods: ["POST"], tail: ["git-upload-pack"], query: "none" }),
  rule({ route: "lfs-batch", host: GITHUB_HOST, methods: ["POST"], tail: ["info", "lfs", "objects", "batch"], query: "none" }),
]);

/**
 * The receive-pack routes (AC-L7). The advertisement GET is push discovery; the POST is push discovery only when its whole
 * identity body is `0000`, else a git-push write (the body checks are classify.ts's).
 */
export const RECEIVE_PACK_RULES: readonly PolicyRule[] = Object.freeze([
  rule({ route: "receive-pack-advert", host: GITHUB_HOST, methods: ["GET"], tail: ["info", "refs"], query: { exact: "service=git-receive-pack" } }),
  rule({ route: "receive-pack", host: GITHUB_HOST, methods: ["POST"], tail: ["git-receive-pack"], query: "none" }),
]);

/** The REST write rules, generated from `VEND_REST_ENDPOINTS` (AC-B17): the API host, no query, the endpoint's template. */
export const REST_WRITE_RULES: ReadonlyArray<{ readonly host: GithubInjectHost; readonly method: string; readonly path: string }> = Object.freeze(
  VEND_REST_ENDPOINTS.map((e) => Object.freeze({ host: API_HOST, method: e.method, path: e.path })),
);

function tailMatches(tail: PolicyRule["tail"], rest: readonly string[]): boolean {
  if (tail === "any") return true;
  if (tail === "nonempty") return rest.length > 0 && rest[0] !== "";
  return rest.length === tail.length && tail.every((t, i) => rest[i] === t);
}

function queryMatches(want: PolicyRule["query"], query: string | null): boolean {
  if (want === "none") return query === null;
  if (want === "any") return true;
  return query === want.exact;
}

/**
 * The policy's answer for one request on an inject host (method byte-exact, target from `parseRequestTarget`):
 * - `graphql`: an address of the API host whose first segment starts with `graphql`, in any case or escape; any method and query.
 *   Checked first: no repository needed.
 * - `unresolved`: no `{owner}/{repo}` in the exact bytes (`not-allowlisted` / `no-repository`, L-j, #13871).
 * - a `PolicyRoute`, `unmatched` (`unclassified`) or `cross-repository` (a compare naming another repository:
 *   `not-allowlisted` / `outside-allowlist`), with the resolved lowercase repository. The caller checks the session
 *   allowlist; this function never sees it.
 *
 * The reasons are those of a refusal. The caller sends a GET or HEAD on without a credential instead where it may (`forwardOr`
 * in `classify.ts`; PR-3e).
 */
export type PolicyMatch =
  | { route: "graphql" }
  | { route: "unresolved" }
  /**
   * `/repositories/<id>/...` on the API host (PR-3e, CTO E8): the address GitHub gives for page 2 of every list. `id` is the
   * segment as sent, a decimal without a leading zero; `crossRepository`: a compare that names another repository.
   */
  | { route: "repository-id"; id: string; crossRepository: boolean }
  | { route: Exclude<PolicyRoute, "rest-write"> | "unmatched" | "cross-repository"; repository: string }
  /**
   * `path`: the request path with ONLY its owner and repo segments lowercased (review of #13848, quality P2-b, CTO R5). It is
   * what the write is matched against and what its action hashes, so a mixed-case `gh` path hashes as the lowercase one. On
   * `inject` a carrier may forward this spelling (`repositoryCaseTarget`).
   */
  | { route: "rest-write"; repository: string; path: string };

/**
 * A compare (`/repos/{o}/{r}/compare/{basehead}`) whose head or base names another repository with `owner:` (in any percent
 * spelling or case of `compare`): GitHub resolves it across the fork network, so it reads a repository the allowlist never
 * named (review of #13848, security S3). Only the compare route: a `:` elsewhere in a read path is a ref or a file name.
 */
function isCrossRepositoryCompare(rest: readonly string[]): boolean {
  return decodePercent(rest[0] ?? "").toLowerCase() === "compare" && rest.slice(1).some((seg) => decodePercent(seg).includes(":"));
}

/** The path with only the owner and repo segments lowercased; every other segment byte for byte. */
function repositoryCasePath(host: GithubInjectHost, segments: readonly string[]): string {
  const at = REPO_PREFIX[host].length;
  return `/${segments.map((seg, i) => (i === at || i === at + 1 ? seg.toLowerCase() : seg)).join("/")}`;
}

/**
 * The request-target a carrier may forward on `inject` in place of the sent one (PR-3e, CTO E6): the owner and repo segments
 * lowercased, every other byte as sent. GitHub answers both spellings alike, and one spelling lets a carrier's path rules,
 * which compare case-sensitively, match every own-repository request. A target that names no repository is returned as sent.
 *
 * @param host - the bound inject host, which decides where the owner and repo segments sit
 * @param requestTarget - the origin-form request-target, as sent
 */
export function repositoryCaseTarget(host: GithubInjectHost, requestTarget: string): string {
  const target = parseRequestTarget(requestTarget);
  if (target === null || resolveRepository(host, target.segments) === null) return requestTarget;
  return repositoryCasePath(host, target.segments) + requestTarget.slice(target.path.length);
}

/** No other address of the API starts so. What follows the word is no way out: a blank, `;` or a control character, escaped. */
const isGraphqlPath = (target: RequestTarget): boolean => decodePercent(target.segments[0] ?? "").toLowerCase().startsWith("graphql");

/**
 * Whether a request can reach GraphQL, whatever the core said of it: the adapters ask before they send a client's own body with the
 * credential (#14892). Another spelling of a GitHub host counts as one, and on the API host an address that cannot be read.
 */
export function mayBeGraphql(rawHost: string, requestTarget: string): boolean {
  const host = normalizeHost(rawHost);
  if (host.kind !== "inject") return host.kind === "host-spelling";
  if (host.host !== API_HOST) return false;
  const target = parseRequestTarget(requestTarget);
  return target === null || isGraphqlPath(target);
}

/** A repository id as GitHub writes it: at most 16 digits, so every id the session can hold (a safe integer) fits. */
const REPOSITORY_ID = /^[1-9][0-9]{0,15}$/;

export function matchPolicy(host: GithubInjectHost, method: string, target: RequestTarget): PolicyMatch {
  if (host === API_HOST && isGraphqlPath(target)) return { route: "graphql" };
  const [collection, id, ...idTail] = target.segments;
  if (host === API_HOST && collection === "repositories" && id !== undefined && REPOSITORY_ID.test(id)) {
    return { route: "repository-id", id, crossRepository: isCrossRepositoryCompare(idTail) };
  }
  const repository = resolveRepository(host, target.segments);
  if (repository === null) return { route: "unresolved" };
  const rest = target.segments.slice(REPO_PREFIX[host].length + 2);
  for (const r of [...READ_RULES, ...RECEIVE_PACK_RULES]) {
    if (r.host === host && r.methods.includes(method) && tailMatches(r.tail, rest) && queryMatches(r.query, target.query)) {
      if (r.route === "rest-read" && isCrossRepositoryCompare(rest)) return { route: "cross-repository", repository };
      return { route: r.route, repository };
    }
  }
  if (REST_WRITE_RULES.some((r) => r.host === host) && target.query === null) {
    const path = repositoryCasePath(host, target.segments);
    if (isVendRestEndpoint(method, path, repository)) return { route: "rest-write", repository, path };
  }
  return { route: "unmatched", repository };
}
