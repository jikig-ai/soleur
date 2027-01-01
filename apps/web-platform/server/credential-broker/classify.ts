/**
 * The raw-request classifier of the credential broker's interceptor (#11637 PR-3b1; CTO F73, F84, F86, F90, F97; AC-A8, AC-B14,
 * AC-B15, AC-L7; CLO L-j). Pure functions over the exact bytes a carrier forwards, on top of `egress-policy.ts`. No I/O, no
 * environment, no transport type: `intercept.ts` calls them in its fixed order.
 *
 *   step 1-2  `bindHost`           passthrough, `host-spelling`, `host-mismatch`, or the one bound inject host
 *   step 3    `structuralRefusal`  `request-target`, `method-override` (headers and every spelling of a `_method` query), a comma
 *                                  in `Content-Type` (merged duplicates). Body cap, framing and the credential stand-in are
 *                                  `intercept.ts`'s
 *   step 5    `classifyRequest`    GraphQL, the allowlist, the per-host templates, AC-B14, the class-keyed encoding check
 *                                  (F97, F104), AC-L7 discovery, the receive-pack body through `receive-pack.ts` (F101) and the
 *                                  refs a push may never write (`pushRefusal`, #14893)
 *
 * A read is a request matching a read template: a `GET` or `HEAD` one, the upload-pack `POST` of a fetch, or the Git LFS batch
 * `POST` of a download. A request matching
 * a write template (a REST write, or a receive-pack `POST` carrying ref updates) takes the write path. A read outside the
 * session's repositories, or an own github.com one with no template, goes on without the credential (`forward`; PR-3e, CTO E1
 * to E3) unless `forwardOr` refuses it; any other request is refused, never written. Every refusal's reason is a `VEND_REASONS` member and its subreason a
 * `VEND_INTERCEPT_SUBREASONS` one.
 */
import { createHash } from "node:crypto";
import { crc32, inflateRawSync } from "node:zlib";
import type { CarrierCapabilities, InterceptedRequest } from "./intercept-contract";
import {
  API_HOST,
  ARCHIVE_HOST,
  decodePercent,
  GITHUB_HOST,
  GRAPHQL_TARGET,
  INVISIBLE_CHARS,
  matchPolicy,
  normalizeHost,
  parseRequestTarget,
  type PolicyRoute,
  type RequestTarget,
} from "./egress-policy";
import { isZeroCommitSha, vendRestTemplate } from "@/server/approval/canonical";
import { decodeVendRestBody, parseVendRestBody, VEND_REST_BODY_CAP_BYTES } from "@/server/approval/vend-rest-body";
import { rewriteGraphqlRead } from "./graphql-read";
import { parseReceivePackRequest, type ReceivePackRequest } from "./receive-pack";
import { isPlainObject, onAllowlist } from "./request-checks";
import type { GithubInjectHost } from "./inject-hosts";
import type { GraphqlSubreason, PushRefusal, VEND_INTERCEPT_SUBREASONS, VendReason } from "./vend-audit-keys";
import { VEND_BODY_CAP_BYTES } from "./vend-limits";

type InterceptSubreason = (typeof VEND_INTERCEPT_SUBREASONS)[number];
type Headers = InterceptedRequest["headers"];

/**
 * The request headers an adapter removes on `inject`: the two replay keys, which could pair with a new approval (criterion 2) and
 * which let the injector's HTTP client (Go) send a write a second time on a broken connection (#14436), and
 * every header but `Authorization` by which GitHub accepts an identity, so none travels beside the token (CTO, review of
 * PR #14745). `Authorization` itself is the adapter's to replace.
 */
export const STRIPPED_HEADERS = Object.freeze(["proxy-authorization", "cookie", "x-github-otp", "idempotency-key", "x-idempotency-key"] as const);

/** The request headers an adapter removes on `forward` (PR-3e, CTO E4): the same, and a token the agent typed itself. */
export const FORWARD_STRIPPED_HEADERS = Object.freeze(["authorization", ...STRIPPED_HEADERS] as const);

/** The hosts a read may be forwarded to without a credential (PR-3e, CTO E1). `uploads.github.com` has no read. */
const FORWARD_HOSTS: readonly GithubInjectHost[] = Object.freeze([GITHUB_HOST, API_HOST, ARCHIVE_HOST]);

/** Headers some servers honour to run another method than the request line's (AC-A8, AC-B14). Normalized names. */
export const METHOD_OVERRIDE_HEADERS = Object.freeze(["x-http-method-override", "x-http-method", "x-method-override"] as const);

/** A header name as every check here compares it: trimmed, lowercased, `_` read as `-` (a CGI-style server folds them). */
export function normalizeHeaderName(name: string): string {
  return name.trim().toLowerCase().replace(/_/g, "-");
}

/** Every value of the header `name` (compared normalized), in order. Values are returned exactly as sent. */
export function headerValues(headers: Headers, name: string): string[] {
  const want = normalizeHeaderName(name);
  return headers.filter(([n]) => normalizeHeaderName(n) === want).map(([, v]) => v);
}

// ---------------------------------------------------------------------------------------------------------------------------
// Steps 1-2: host binding (AC-B15, F84, F90)
// ---------------------------------------------------------------------------------------------------------------------------

export type HostBinding =
  | { kind: "passthrough" }
  | { kind: "deny"; reason: "not-allowlisted"; subreason: "host-spelling" }
  | { kind: "deny"; reason: "invalid-action"; subreason: "host-mismatch" }
  | { kind: "bound"; host: GithubInjectHost };

/**
 * Passthrough when none of `host`, `connectTarget`, `sni` is an inject host in any spelling (the `Host` header alone never
 * makes a request governed). Otherwise: any carrier name or `Host` header in a non-canonical inject spelling is
 * `host-spelling`; a declared name that is missing, names that differ after normalization, a non-inject name, two `Host`
 * headers, no `Host` header when the carrier keeps duplicates, or a `Host` header naming another host is `host-mismatch`.
 */
export function bindHost(req: Pick<InterceptedRequest, "host" | "connectTarget" | "sni" | "headers">, carrier: CarrierCapabilities): HostBinding {
  const names = [req.host, req.connectTarget, req.sni].filter((n): n is string => typeof n === "string").map(normalizeHost);
  if (names.every((n) => n.kind === "other")) return { kind: "passthrough" };
  const hostHeaders = headerValues(req.headers, "host").map(normalizeHost);
  if ([...names, ...hostHeaders].some((n) => n.kind === "host-spelling")) {
    return { kind: "deny", reason: "not-allowlisted", subreason: "host-spelling" };
  }
  const mismatch: HostBinding = { kind: "deny", reason: "invalid-action", subreason: "host-mismatch" };
  if (typeof req.host !== "string" || (carrier.connect && req.connectTarget === null) || (carrier.sni && req.sni === null)) return mismatch;
  if (hostHeaders.length > 1 || (carrier.duplicateHeaders && hostHeaders.length !== 1)) return mismatch;
  const first = names[0];
  if (first?.kind !== "inject") return mismatch;
  const same = (n: (typeof names)[number]) => n.kind === "inject" && n.host === first.host;
  return names.every(same) && hostHeaders.every(same) ? { kind: "bound", host: first.host } : mismatch;
}

// ---------------------------------------------------------------------------------------------------------------------------
// Step 3: structural refusals (AC-A8, AC-B14, F84, row 42)
// ---------------------------------------------------------------------------------------------------------------------------

/**
 * Whether a raw query carries a method override in any spelling (AC-A8). The query is read three ways, and it is an override
 * when any reading shows one; adding a reading only ever refuses more:
 * 1. percent-decoded until stable (at most 8 rounds), NFKC-normalized and lowercased;
 * 2. that text with the invisible characters the host fold removes taken out (CLO C2: a decoded byte-order mark or zero-width
 *    space splitting the name must not hide it);
 * 3. the same pipeline over `decodePercentRunsLegacy`, the floor (CLO counsel condition C1): whatever the pre-review decoder
 *    refused stays refused (`%E2%80%8Bme%EF%BB%BFthod` is a prefixed `method` only once a run's opening mark is dropped).
 * A reading shows an override when it contains `_method` anywhere (bracketed, a key suffix or prefix, a value; on a GET or
 * HEAD in a key only, see `keyHoldsMethod`), has a key that is `method` after one or more non-alphanumeric characters (canonical.ts's CTO F53 rule), or has a key named after an
 * override header (escalated review of #13848). A plain `method=` key passes. The readings run cheapest first, and the
 * request-target is capped at MAX_REQUEST_TARGET_CHARS, which bounds the floor's per-run decoding.
 */
export function isMethodOverrideQuery(query: string, method: string): boolean {
  const keysOnly = method === "GET" || method === "HEAD";
  return QUERY_READINGS.some((read) => showsOverride(query, read, keysOnly));
}

const QUERY_READINGS: ReadonlyArray<(text: string) => string> = [
  (text) => readQuery(text, decodePercent),
  (text) => readQuery(text, decodePercent).replace(INVISIBLE_CHARS, ""),
  (text) => readQuery(text, decodePercentRunsLegacy),
];

/** A query part's key: what stands before its first `=`. */
const queryKey = (part: string): string => part.split("=")[0] ?? "";

/**
 * Whether a key holds `_method` (PR-3e; CTO E13, CLO L2: a server takes an override from a parameter's name, not its value).
 * Keys are found both ways: in the decoded text, and in the raw query, each key then decoded. So an encoded `&`, `;` or `=`
 * hides the word under neither order of splitting and decoding.
 */
const keyHoldsMethod = (query: string, form: string, read: (text: string) => string): boolean =>
  form.split(/[&;]/).some((part) => queryKey(part).includes("_method")) || query.split(/[&;]/).some((part) => read(queryKey(part)).includes("_method"));

const OVERRIDE_QUERY_KEYS: ReadonlySet<string> = new Set(METHOD_OVERRIDE_HEADERS);

/** The override test over one reading of a query (see `isMethodOverrideQuery`). `keysOnly`: a value may hold `_method`. */
function showsOverride(query: string, read: (text: string) => string, keysOnly: boolean): boolean {
  const form = read(query);
  if (form.includes("_method") && (!keysOnly || keyHoldsMethod(query, form, read))) return true;
  return form.split(/[&;]/).some((part) => {
    const key = queryKey(part);
    return /^[^a-z0-9]+method(?![a-z0-9_])/.test(key) || OVERRIDE_QUERY_KEYS.has(normalizeHeaderName(key));
  });
}

/** `+` as a space, percent-decoded until stable (at most 8 rounds), NFKC-normalized and lowercased. */
function readQuery(query: string, decode: (s: string) => string): string {
  let s = query.replace(/\+/g, " ");
  // 8 rounds: a nested encoding deeper than any client or proxy produces still decodes; past it the query is read as it is.
  for (let i = 0; i < 8; i++) {
    const d = decode(s);
    if (d === s) break;
    s = d;
  }
  return s.normalize("NFKC").toLowerCase();
}

/**
 * The pre-review `decodePercent`, kept word for word as the floor of the override refusal (CLO counsel condition C1, recorded in
 * knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b1.md; commit e3e5bfe310 on the PR #13848 branch): one
 * `TextDecoder` per escape run, so a byte-order mark at the start of a run is dropped. Do not optimize or merge it: it is the
 * floor because it is unchanged. Used only by `isMethodOverrideQuery`.
 */
function decodePercentRunsLegacy(s: string): string {
  return s.replace(/(?:%[0-9a-fA-F]{2})+/g, (run) => {
    const bytes = new Uint8Array(run.length / 3);
    for (let i = 0; i < bytes.length; i++) bytes[i] = parseInt(run.slice(i * 3 + 1, i * 3 + 3), 16);
    return new TextDecoder("utf-8").decode(bytes);
  });
}

export type StructuralRefusal = { reason: "invalid-action"; subreason: Extract<InterceptSubreason, "request-target" | "method-override" | "content-type"> };

/**
 * The step-3 checks this module owns, in order: a non-canonical request-target (`parseRequestTarget`), an override header
 * (names normalized), a `_method` query, a `Content-Type` value containing a comma. Null when none applies. The interceptor
 * runs its own body-cap, framing and stand-in checks alongside, all before any RPC.
 */
export function structuralRefusal(req: Pick<InterceptedRequest, "method" | "requestTarget" | "headers">): StructuralRefusal | null {
  const target = parseRequestTarget(req.requestTarget);
  if (target === null) return { reason: "invalid-action", subreason: "request-target" };
  const overrides = new Set<string>(METHOD_OVERRIDE_HEADERS);
  if (req.headers.some(([n]) => overrides.has(normalizeHeaderName(n)))) return { reason: "invalid-action", subreason: "method-override" };
  if (target.query !== null && isMethodOverrideQuery(target.query, req.method)) return { reason: "invalid-action", subreason: "method-override" };
  if (headerValues(req.headers, "content-type").some((v) => v.includes(","))) return { reason: "invalid-action", subreason: "content-type" };
  return null;
}

// ---------------------------------------------------------------------------------------------------------------------------
// Bodies: gzip (F97, rows 9, 20, 44)
// ---------------------------------------------------------------------------------------------------------------------------

/** A view (never a copy-typed Buffer), so a decoded and an identity body compare equal. */
const view = (b: Uint8Array, start = 0, end = b.length): Uint8Array => new Uint8Array(b.buffer, b.byteOffset + start, end - start);

/**
 * Decodes exactly one gzip member (RFC 1952) with nothing after it, to at most `limit` bytes. Refused (`tooLarge: false`): a
 * bad magic, method or reserved flag, a truncated header or stream, a second member, any trailing byte, a CRC-32 or ISIZE
 * that does not match. Past `limit`: `tooLarge: true`.
 */
export function decodeGzipMember(body: Uint8Array, limit: number): { ok: true; bytes: Uint8Array } | { ok: false; tooLarge: boolean } {
  const bad = { ok: false, tooLarge: false } as const;
  const b = Buffer.from(body.buffer, body.byteOffset, body.byteLength);
  if (b.length < 18 || b[0] !== 0x1f || b[1] !== 0x8b || b[2] !== 8 || (b[3] & 0xe0) !== 0) return bad;
  const flags = b[3];
  let off = 10;
  if (flags & 0x04) {
    if (off + 2 > b.length) return bad;
    off += 2 + b.readUInt16LE(off);
  }
  for (const bit of [0x08, 0x10]) {
    if (!(flags & bit)) continue;
    const end = b.indexOf(0, off);
    if (end === -1) return bad;
    off = end + 1;
  }
  if (flags & 0x02) off += 2;
  if (off + 8 > b.length) return bad;
  let out: { buffer: Buffer; engine: { bytesWritten: number } };
  try {
    out = inflateRawSync(b.subarray(off), { info: true, maxOutputLength: limit } as Parameters<typeof inflateRawSync>[1]) as unknown as typeof out;
  } catch (e) {
    return { ok: false, tooLarge: (e as { code?: unknown })?.code === "ERR_BUFFER_TOO_LARGE" };
  }
  // The deflate stream ends where the engine stopped consuming: exactly the 8-byte trailer may follow, nothing else.
  const trailer = off + out.engine.bytesWritten;
  if (trailer + 8 !== b.length) return bad;
  if (b.readUInt32LE(trailer) !== crc32(out.buffer) || b.readUInt32LE(trailer + 4) !== out.buffer.length % 2 ** 32) return bad;
  return { ok: true, bytes: view(out.buffer) };
}

// ---------------------------------------------------------------------------------------------------------------------------
// Step 5: classification
// ---------------------------------------------------------------------------------------------------------------------------

/** The input of `classifyRequest`: the bound host and exactly the bytes `body()` returned (complete, within the cap). */
export interface ClassifyInput {
  method: string;
  host: GithubInjectHost;
  requestTarget: string;
  headers: Headers;
  body: Uint8Array;
}

/** The audit `class` of a refusal (vend-audit-keys.ts's CLASSES). */
export type AuditClass = "read" | "push-discovery" | "git-push" | "rest" | "graphql" | "unknown";

/** A REST write's canonical fields, exactly what `canonicalizeVendAction("rest", host, fields)` takes. */
export interface RestFields {
  method: string;
  repository: string;
  path: string;
  query: "";
  body_sha256: string;
  /** The exact text of the request body (#13872): what the Owner's card shows and `body_sha256` names. */
  body: string;
}

export type Classification =
  /**
   * Inject with no approval row: an allowlisted read, or the AC-L7 push discovery shapes. `decoded`: the bytes of a gzip
   * upload-pack body, decoded once here; the interceptor's stand-in check reads them before it injects (CTO R6).
   * `repository` is absent on a read by the repository's id (PR-3e, CTO N7): the session holds ids without names.
   */
  | { outcome: "inject"; class: "read" | "push-discovery"; repository?: string; decoded?: Uint8Array }
  /** A GraphQL read (#14892): `body` is the query that `graphql-read.ts` wrote, and the only one that may go on. */
  | { outcome: "inject"; class: "graphql"; body: Uint8Array }
  /** Send on without a credential (PR-3e, CTO E1): a read the session's token must not go with. `decoded` as for `inject`. */
  | { outcome: "forward"; class: "read"; decoded?: Uint8Array }
  /** A REST write for `decideVend` / `createVend`: kind `rest`, these fields, `bodyBytes` for the create's cap check. */
  | { outcome: "write"; class: "rest"; repository: string; fields: RestFields; bodyBytes: number }
  /**
   * A git push for `decideVend` / `createVend` (method POST, kind `git-push`), parsed by `receive-pack.ts`'s
   * `parseReceivePackRequest`, the one parser (F101), with exactly one update that `pushRefusal` lets through (#14893). The
   * interceptor builds the fields from `push` and `fast-forward.ts` (F86): `{repository, updates (+ fast_forward),
   * capabilities, push_options}`. `decoded`: a gzip body's decoded bytes (CTO R6, as for an upload-pack read).
   */
  | { outcome: "write"; class: "git-push"; repository: string; push: ReceivePackRequest; decoded?: Uint8Array }
  | {
      outcome: "deny";
      class: AuditClass;
      reason: Extract<VendReason, "graphql-refused" | "not-allowlisted" | "unclassified" | "invalid-action" | "body-too-large">;
      subreason?: Extract<InterceptSubreason, "outside-allowlist" | "no-repository" | "content-type" | "encoding" | "request-target" | "too-many-updates" | "push-option" | "receive-pack" | "body-over-card-cap" | "body-not-showable" | "default-branch" | "ref-outside-heads" | "delete" | "default-branch-unknown" | GraphqlSubreason>;
      /** A receive-pack body that parsed and is refused anyway: its ref names go in the git reply's `ng` lines (CTO R1). */
      push?: ReceivePackRequest;
    };

type Deny = Extract<Classification, { outcome: "deny" }>;

const BRANCH_PREFIX = "refs/heads/";
/** Refused whatever the default branch is: a repository that renamed its default branch often still deploys from the old one. */
const PROTECTED_BRANCHES: readonly string[] = Object.freeze(["main", "master"]);

/**
 * Why a push with at least one ref update is refused whatever is approved, or null (#14893, Guard 4). The broker updates one
 * branch per push: never the default branch, `main` or `master`, never a ref outside `refs/heads/`, never a delete, never two
 * refs, never with a push option (an option can skip a check or start something on the server). Names are compared byte for byte, as git does. An unknown default branch (`null`) refuses every push, because
 * any branch could be the one. The count comes before the checks that read one update, so none of them can miss a second one.
 */
function pushRefusal(push: ReceivePackRequest, defaultBranch: string | null): PushRefusal | null {
  if (!defaultBranch) return "default-branch-unknown";
  if (push.updates.length !== 1) return "too-many-updates";
  const [{ ref, new: target }] = push.updates;
  if (isZeroCommitSha(target)) return "delete";
  if (!ref.startsWith(BRANCH_PREFIX)) return "ref-outside-heads";
  const branch = ref.slice(BRANCH_PREFIX.length);
  if (branch === defaultBranch || PROTECTED_BRANCHES.includes(branch)) return "default-branch";
  return push.pushOptions.length > 0 ? "push-option" : null;
}

const deny = (cls: AuditClass, reason: Deny["reason"], subreason?: Deny["subreason"]): Deny =>
  subreason ? { outcome: "deny", class: cls, reason, subreason } : { outcome: "deny", class: cls, reason };

const ROUTE_CLASS: Readonly<Record<PolicyRoute, AuditClass>> = Object.freeze({
  "rest-read": "read",
  "archive-read": "read",
  "upload-pack-advert": "read",
  "upload-pack": "read",
  // What a refused batch would have done is not known: its body may ask for an upload.
  "lfs-batch": "unknown",
  "receive-pack-advert": "push-discovery",
  "receive-pack": "git-push",
  "rest-write": "rest",
});

/** `identity` (no header, or exactly one `identity`), `gzip` (exactly one, byte-exact lowercase `gzip`), else `invalid`. */
function contentEncoding(headers: Headers): "identity" | "gzip" | "invalid" {
  const values = headerValues(headers, "content-encoding");
  if (values.length === 0) return "identity";
  if (values.length !== 1) return "invalid";
  return values[0] === "identity" ? "identity" : values[0] === "gzip" ? "gzip" : "invalid";
}

/**
 * AC-B14: exactly one `Content-Type`, `application/json` with at most `charset=utf-8` (what `gh` sends). CTO T27 (#13872): the
 * card shows the body as UTF-8 JSON, so the header must say so to every reader. It is counted by folded name and then
 * accepted only under its own name (`content_type` is refused), and only spaces and tabs may surround the parameter.
 */
function isJsonContentType(headers: Headers): boolean {
  const sent = headers.filter(([n]) => normalizeHeaderName(n) === "content-type");
  return sent.length === 1 && sent[0][0].toLowerCase() === "content-type" && /^application\/json(?:[ \t]*;[ \t]*charset=(?:utf-8|"utf-8"))?$/i.test(sent[0][1]);
}

function isUploadPackContentType(headers: Headers): boolean {
  const values = headerValues(headers, "content-type");
  return values.length === 1 && values[0].trim().toLowerCase() === "application/x-git-upload-pack-request";
}

/** What git-lfs sends on every API request: exactly one LFS type, with at most `charset=utf-8`. */
function isLfsContentType(headers: Headers): boolean {
  const values = headerValues(headers, "content-type");
  return values.length === 1 && /^application\/vnd\.git-lfs\+json(?:\s*;\s*charset=utf-8)?$/.test(values[0].trim().toLowerCase());
}

const LFS_BATCH_KEYS: readonly string[] = ["operation", "transfers", "ref", "objects", "hash_algo"];
const LFS_BATCH_MAX_OBJECTS = 1000;

const hasOnly = (o: Record<string, unknown>, keys: readonly string[]): boolean => Object.keys(o).every((k) => keys.includes(k));

/** One object of a batch: a lowercase sha256 and a size, nothing else. */
const isLfsObject = (v: unknown): boolean =>
  isPlainObject(v) && hasOnly(v, ["oid", "size"]) && typeof v.oid === "string" && /^[0-9a-f]{64}$/.test(v.oid) && Number.isSafeInteger(v.size) && Number(v.size) >= 0;

/**
 * Whether a Git LFS batch body can only be a download (PR-3e; CTO E9, O3). Servers differ in how they read a repeated or
 * escaped member name, so the text itself must hold `"operation"` once and no backslash but five escapes the client's JSON
 * writer puts in a branch name, none of which can spell a letter or a quote. A branch name that holds a quote is refused.
 */
function isLfsDownloadBatch(body: Uint8Array): boolean {
  let parsed: unknown;
  try {
    const text = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(body);
    if (text.replace(/\\u(?:0026|003[ce]|202[89])/g, "").includes("\\") || text.split('"operation"').length !== 2) return false;
    parsed = JSON.parse(text);
  } catch {
    return false;
  }
  if (!isPlainObject(parsed) || !hasOnly(parsed, LFS_BATCH_KEYS) || parsed.operation !== "download") return false;
  const { objects, ref } = parsed;
  if (!Array.isArray(objects) || objects.length === 0 || objects.length > LFS_BATCH_MAX_OBJECTS || !objects.every(isLfsObject)) return false;
  return ref === undefined || ref === null || (isPlainObject(ref) && hasOnly(ref, ["name"]) && typeof ref.name === "string");
}

const FLUSH = [0x30, 0x30, 0x30, 0x30]; // "0000"
const isFlushOnly = (b: Uint8Array): boolean => b.length === 4 && FLUSH.every((c, i) => b[i] === c);

/** A gzip body that did not decode within the cap (F104: one rule for the upload-pack POST and a push). */
const gzipFailure = (tooLarge: boolean, cls: AuditClass): Deny => (tooLarge ? deny(cls, "body-too-large") : deny(cls, "invalid-action", "encoding"));

/**
 * A path in the two ways a server could read it, both decoded and in one case (CTO, 2026-12-27). Plain: as it is,
 * without one slash at the end. Lenient: each segment also without what a server can drop, which is an escaped `;`, `?`, `#` or
 * control character with all that follows, then blanks at the end; an empty segment goes. Both count, because the cut can also
 * take away the `.git` that makes the plain one a git address.
 */
function readPaths(target: RequestTarget): readonly string[] {
  const plain = decodePercent(`/${target.segments.join("/")}`).toLowerCase().replace(/\/$/, "");
  const lenient = plain
    .split("/")
    .map((segment) => (segment.split(/[;?#\p{Cc}]/u, 1)[0] ?? "").trimEnd())
    .filter((segment) => segment !== "");
  return [plain, `/${lenient.join("/")}`];
}
/** Git's pack endpoints and the Git LFS API (group 1): behind at most two segments, or three when the last one ends in `.git`. */
const GIT_ENDPOINT = /^(?:\/[^/]+){0,2}(?:\/[^/]+\.git)?\/(?:git-(?:receive|upload)-pack|(info\/lfs(?:\/.*)?))$/s;
const GIT_DISCOVERY = "/info/refs";
/** gh asks this API address by itself, to choose a hint, and asks again after a 401 but not soon after our 403 (#14892). Only
 *  `gh event` needs the answer, and it cannot get one without a credential. */
const GH_BACKGROUND_PATH = "/event-subscriptions";

/**
 * Whether a request is on a repository's Git LFS API, so its refusal is written for the LFS client (CTO N2). A request-target
 * that does not parse is read as sent.
 */
export function isGitLfsTarget(host: GithubInjectHost | null, requestTarget: unknown): boolean {
  if (host !== GITHUB_HOST || typeof requestTarget !== "string") return false;
  const target = parseRequestTarget(requestTarget);
  return target === null ? (requestTarget.split("?")[0] ?? "").includes("/info/lfs/") : readPaths(target).some((path) => GIT_ENDPOINT.exec(path)?.[1] !== undefined);
}

/**
 * Whether an address keeps its refusal instead of being forwarded. On the API host: the one gh asks in the background
 * (`GH_BACKGROUND_PATH`). On github.com, whatever repository it names or fails to name
 * (CTO, review of PR #14745, row 6 as amended). Discovery (`info/refs`, at any depth) without exactly the query of a fetch: it
 * could be a push in another spelling, and receive-pack never forwards (PR-3e, CLO L1 condition 4). Git's pack endpoints, which
 * no GET reads. And the Git LFS API: GitHub answers a request without a credential 401 there (listing locks is a GET), and
 * git-lfs asks again without end. Deeper in a repository's pages, a file or folder that only has the name of a pack or Git LFS
 * endpoint is a page and still forwards.
 */
function neverForwards(host: GithubInjectHost, target: RequestTarget): boolean {
  if (host === API_HOST) return readPaths(target).includes(GH_BACKGROUND_PATH);
  if (host !== GITHUB_HOST) return false;
  return readPaths(target).some((path) => GIT_ENDPOINT.test(path) || (path.endsWith(GIT_DISCOVERY) && target.query !== "service=git-upload-pack"));
}

/**
 * The one place a GET or HEAD is sent on without the credential: when it is byte-exact, on a forward host, has no body and is
 * not an address that never forwards. Otherwise it gets `refusal`, the one it had before PR-3e (CTO E1, O4). Its encoding must
 * be identity.
 */
function forwardOr(refusal: Deny, input: ClassifyInput, target: RequestTarget): Classification {
  const eligible = (input.method === "GET" || input.method === "HEAD") && FORWARD_HOSTS.includes(input.host) && input.body.length === 0;
  if (!eligible || neverForwards(input.host, target)) return refusal;
  return contentEncoding(input.headers) === "identity" ? { outcome: "forward", class: "read" } : deny("read", "invalid-action", "encoding");
}

/**
 * A GET or HEAD that gets the token: identity only (F104), and no body: a server could read one as a method override (CTO,
 * review of PR #14745). `gh api -X GET --input` does send one, and the refusal's text names the retry without it.
 */
function injectRead(input: ClassifyInput, cls: "read" | "push-discovery", repository?: string): Classification {
  if (contentEncoding(input.headers) !== "identity") return deny(cls, "invalid-action", "encoding");
  return input.body.length === 0 ? { outcome: "inject", class: cls, repository } : deny(cls, "unclassified");
}

/** The checks of the upload-pack POST, the same for an own repository's and any other's: its refusal, or its decoded bytes. */
function readUploadPack(input: ClassifyInput): Deny | { outcome: "ok"; decoded?: Uint8Array } {
  // F104: decoded as a push's body is (same decoder, same limit); the decoded bytes go to the stand-in check (CTO R6).
  const encoding = contentEncoding(input.headers);
  if (encoding === "invalid") return deny("read", "invalid-action", "encoding");
  // Escalated review of #13848 (structural map row 6): git's own request type, exactly once, so no form body (which a
  // Rack-style server reads for `_method` on a POST) goes upstream. Only refuses more.
  if (!isUploadPackContentType(input.headers)) return deny("read", "invalid-action", "content-type");
  if (encoding === "identity") return { outcome: "ok" };
  const d = decodeGzipMember(input.body, VEND_BODY_CAP_BYTES);
  return d.ok ? { outcome: "ok", decoded: d.bytes } : gzipFailure(d.tooLarge, "read");
}

/**
 * GraphQL (#14892). The rewriter reads the bytes as they came, so only the one form of request it knows gets that far: gh's own,
 * with no other schema feature switched on than the one gh asks for.
 */
function readGraphql(input: ClassifyInput, repositories: readonly string[]): Classification {
  const { headers } = input;
  const known =
    input.method === "POST" &&
    input.requestTarget === GRAPHQL_TARGET &&
    isJsonContentType(headers) &&
    headerValues(headers, "content-encoding").length === 0 &&
    headerValues(headers, "graphql-features").every((v) => v === "merge_queue");
  const read = known ? rewriteGraphqlRead(input.body, repositories) : ({ ok: false, subreason: "graphql-form" } as const);
  return read.ok ? { outcome: "inject", class: "graphql", body: read.body } : deny("graphql", "graphql-refused", read.subreason);
}

/**
 * Classifies one request on a bound inject host against the session's repositories, by name (`InterceptSession.repositories`)
 * or by id (`repositoryIds`). Order: request-target; GraphQL (`readGraphql`, B-6); the repository, before any approval read
 * (L-j); the route and its body and header checks. A read outside the session's repositories, an own compare that names another
 * one and an own github.com read with no rule go on without the credential (PR-3e, CTO E1 to E3). What does not is refused:
 * `no-repository` when the bytes name none (#13871), `outside-allowlist` when it is off the allowlist, else `unclassified`.
 * Encoding is checked per class (F97, F104): identity only for every GET/HEAD read, the Git LFS batch, REST writes and push discovery; for the
 * upload-pack POST and a push, identity or one single-member `gzip` decoded within `VEND_BODY_CAP_BYTES`, once, here. The
 * decoded bytes are returned (`decoded`) and the interceptor's stand-in check reads them after the gate and before any
 * approval read or inject (review of #13848, CTO R6), so no body is inflated twice and every gzip body that injects or is
 * written is one that check read. No other encoding reaches an inject or a write. `defaultBranch` is the repository's, or null
 * when unknown (`pushRefusal`, #14893); only a push reads it.
 */
export function classifyRequest(input: ClassifyInput, repositories: readonly string[], repositoryIds: readonly number[], defaultBranch: string | null): Classification {
  const target: RequestTarget | null = parseRequestTarget(input.requestTarget);
  if (target === null) return deny("unknown", "invalid-action", "request-target");
  const match = matchPolicy(input.host, input.method, target);
  if (match.route === "graphql") return readGraphql(input, repositories);
  const noRepository = deny("unknown", "not-allowlisted", "no-repository");
  // PR-3e (CTO E2): a path on the archive host without a repository is no address GitHub serves.
  if (match.route === "unresolved") return input.host === ARCHIVE_HOST ? noRepository : forwardOr(noRepository, input, target);
  if (match.route === "repository-id") {
    if (input.method !== "GET" && input.method !== "HEAD") return noRepository;
    // Compared as text, so no spelling but GitHub's own reaches the credential (CTO E8).
    if (match.crossRepository || !repositoryIds.some((id) => String(id) === match.id)) return forwardOr(noRepository, input, target);
    return injectRead(input, "read");
  }
  // A compare naming another repository of the fork network reads outside the allowlist (review of #13848, security S3).
  if (match.route === "cross-repository") return forwardOr(deny("read", "not-allowlisted", "outside-allowlist"), input, target);
  const { repository } = match;
  const cls: AuditClass = match.route === "unmatched" ? "unknown" : ROUTE_CLASS[match.route];
  if (!onAllowlist(repository, repositories)) {
    if (match.route === "upload-pack") {
      const read = readUploadPack(input);
      return read.outcome === "deny" ? read : { ...read, outcome: "forward", class: "read" };
    }
    return forwardOr(deny(cls, "not-allowlisted", "outside-allowlist"), input, target);
  }
  const encoding = contentEncoding(input.headers);
  switch (match.route) {
    case "rest-read":
    case "archive-read":
    case "upload-pack-advert":
      return injectRead(input, "read", repository);
    case "upload-pack": {
      const read = readUploadPack(input);
      return read.outcome === "deny" ? read : { ...read, outcome: "inject", class: "read", repository };
    }
    case "lfs-batch":
      if (!isLfsContentType(input.headers)) return deny(cls, "invalid-action", "content-type");
      if (encoding !== "identity") return deny(cls, "invalid-action", "encoding");
      return isLfsDownloadBatch(input.body) ? { outcome: "inject", class: "read", repository } : deny(cls, "unclassified");
    case "receive-pack-advert":
      return injectRead(input, "push-discovery", repository);
    case "receive-pack": {
      if (encoding === "invalid") return deny(cls, "invalid-action", "encoding");
      // Discovery is the identity body `0000` only: a gzipped `0000` is no discovery, and with no ref update it is refused as
      // invalid-action below (row 45), never a write.
      if (encoding === "identity" && isFlushOnly(input.body)) return { outcome: "inject", class: "push-discovery", repository };
      let decoded: Uint8Array | undefined;
      if (encoding === "gzip") {
        const d = decodeGzipMember(input.body, VEND_BODY_CAP_BYTES);
        if (!d.ok) return gzipFailure(d.tooLarge, cls);
        decoded = d.bytes;
      }
      // The one parser (F101): any parse failure or a body with no ref update (a gzipped `0000`) is invalid-action /
      // `receive-pack`; what `pushRefusal` names is refused here, before any walk or approval read (review of #13848, perf P1), so
      // no approval releases it. Each cause its own subreason (obs N2).
      // A body that parsed carries its request on the refusal, for the git reply's ref lines (CTO R1).
      const parsed = parseReceivePackRequest(decoded ?? input.body);
      if (!parsed.ok) return deny(cls, "invalid-action", "receive-pack");
      const refused = (subreason: Deny["subreason"]): Deny => ({ ...deny(cls, "invalid-action", subreason), push: parsed.request });
      if (parsed.request.updates.length === 0) return refused("receive-pack");
      const refusal = pushRefusal(parsed.request, defaultBranch);
      if (refusal !== null) return refused(refusal);
      return { outcome: "write", class: "git-push", repository, push: parsed.request, ...(decoded ? { decoded } : {}) };
    }
    case "rest-write": {
      if (!isJsonContentType(input.headers)) return deny(cls, "invalid-action", "content-type");
      if (encoding !== "identity") return deny(cls, "invalid-action", "encoding");
      // #13872: one approval covers only a body the Owner's card shows whole, so anything else is refused before any approval
      // read. The cap is checked first: nothing over it is decoded or parsed.
      if (input.body.length > VEND_REST_BODY_CAP_BYTES) return deny(cls, "body-too-large", "body-over-card-cap");
      const template = vendRestTemplate(input.method, match.path, repository);
      const body = decodeVendRestBody(input.body);
      if (template === null || body === null || parseVendRestBody(template, body) === null) return deny(cls, "invalid-action", "body-not-showable");
      const body_sha256 = createHash("sha256").update(input.body).digest("hex");
      return {
        outcome: "write",
        class: "rest",
        repository,
        // CTO R5: the path as matched, owner and repo segments lowercased.
        fields: { method: input.method, repository, path: match.path, query: "", body_sha256, body },
        bodyBytes: input.body.length,
      };
    }
    case "unmatched": {
      // PR-3e (CTO E3): an own page, source archive or release file on github.com, none of which takes the session's token.
      const refusal = deny(cls, "unclassified");
      return input.host === GITHUB_HOST ? forwardOr(refusal, input, target) : refusal;
    }
  }
}
