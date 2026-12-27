/**
 * The raw-request classifier of the credential broker's interceptor (#11637 PR-3b1; CTO F73, F84, F86, F90, F97; AC-A8, AC-B14,
 * AC-B15, AC-L7; CLO L-j). Pure functions over the exact bytes a carrier forwards, on top of `egress-policy.ts`. No I/O, no
 * environment, no transport type: `intercept.ts` calls them in its fixed order.
 *
 *   step 1-2  `bindHost`           passthrough, `host-spelling`, `host-mismatch`, or the one bound inject host
 *   step 3    `structuralRefusal`  `request-target`, `method-override` (headers and every `_method` query spelling), a comma
 *                                  in `Content-Type` (merged duplicates). Body cap, framing and the credential stand-in are
 *                                  `intercept.ts`'s
 *   step 5    `classifyRequest`    GraphQL, the allowlist, the per-host templates, AC-B14, the class-keyed encoding check
 *                                  (F97, F104), AC-L7 discovery, the receive-pack body through `receive-pack.ts` (F101) and the
 *                                  `fast_forward` push-option refusal (F100)
 *
 * A read is a request matching a read template: a `GET` or `HEAD` one, or the upload-pack `POST` of a fetch. A request matching
 * a write template (a REST write, or a receive-pack `POST` carrying ref updates) takes the write path; any other request is
 * refused (`unclassified`), never written. Every refusal's reason is a `VEND_REASONS` member and its subreason a
 * `VEND_INTERCEPT_SUBREASONS` one.
 */
import { createHash } from "node:crypto";
import { crc32, inflateRawSync } from "node:zlib";
import type { CarrierCapabilities, InterceptedRequest } from "./intercept-contract";
import { decodePercent, INVISIBLE_CHARS, matchPolicy, normalizeHost, parseRequestTarget, type PolicyRoute, type RequestTarget } from "./egress-policy";
import { VEND_PUSH_MAX_UPDATES, vendRestTemplate } from "@/server/approval/canonical";
import { decodeVendRestBody, parseVendRestBody, VEND_REST_BODY_CAP_BYTES } from "@/server/approval/vend-rest-body";
import { parseReceivePackRequest, type ReceivePackRequest } from "./receive-pack";
import type { GithubInjectHost } from "./inject-hosts";
import type { VEND_INTERCEPT_SUBREASONS, VendReason } from "./vend-audit-keys";
import { VEND_BODY_CAP_BYTES } from "./vend-limits";

type InterceptSubreason = (typeof VEND_INTERCEPT_SUBREASONS)[number];
type Headers = InterceptedRequest["headers"];

/** The request headers an adapter removes on `inject` (criterion 2): a replayed key could pair with a new approval. */
export const STRIPPED_HEADERS = Object.freeze(["idempotency-key"] as const);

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
 * A reading shows an override when it contains `_method` anywhere (bracketed, a key suffix or prefix, a value), has a key
 * that is `method` after one or more non-alphanumeric characters (canonical.ts's CTO F53 rule), or has a key named after an
 * override header (escalated review of #13848). A plain `method=` key passes. The readings run cheapest first, and the
 * request-target is capped at MAX_REQUEST_TARGET_CHARS, which bounds the floor's per-run decoding.
 */
export function isMethodOverrideQuery(query: string): boolean {
  const s = readQuery(query, decodePercent);
  return showsOverride(s) || showsOverride(s.replace(INVISIBLE_CHARS, "")) || showsOverride(readQuery(query, decodePercentRunsLegacy));
}

const OVERRIDE_QUERY_KEYS: ReadonlySet<string> = new Set(METHOD_OVERRIDE_HEADERS);

/** The override test over one reading of a query (see `isMethodOverrideQuery`). */
function showsOverride(form: string): boolean {
  if (form.includes("_method")) return true;
  return form.split(/[&;]/).some((part) => {
    const key = part.split("=")[0] ?? "";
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
export function structuralRefusal(req: Pick<InterceptedRequest, "requestTarget" | "headers">): StructuralRefusal | null {
  const target = parseRequestTarget(req.requestTarget);
  if (target === null) return { reason: "invalid-action", subreason: "request-target" };
  const overrides = new Set<string>(METHOD_OVERRIDE_HEADERS);
  if (req.headers.some(([n]) => overrides.has(normalizeHeaderName(n)))) return { reason: "invalid-action", subreason: "method-override" };
  if (target.query !== null && isMethodOverrideQuery(target.query)) return { reason: "invalid-action", subreason: "method-override" };
  if (headerValues(req.headers, "content-type").some((v) => v.includes(","))) return { reason: "invalid-action", subreason: "content-type" };
  return null;
}

// ---------------------------------------------------------------------------------------------------------------------------
// Bodies: gzip and the receive-pack push options (F97, F100, F101, rows 9, 20, 22, 44)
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

/**
 * Whether a push option names `fast_forward` (F100): the name is the text before the first `=` (the whole option when bare),
 * with every character but an ASCII letter or digit removed and lowercased; any name containing `fastforward` is refused
 * (`fast_forward:yes`, `fast.forward`, `server-fast-forward`, `fast_forward_verified`: review of #13848, security S2). Any
 * value, or none. `fast_forward` is computed by the server from the pack (`fast-forward.ts`, F86) and shown on the card; an
 * agent-supplied option spelled like it would put a second, agent-chosen fast-forward claim on the card, so the push is
 * refused rather than hashed or stripped.
 */
export function isFastForwardPushOption(option: string): boolean {
  const eq = option.indexOf("=");
  const name = (eq === -1 ? option : option.slice(0, eq)).replace(/[^A-Za-z0-9]/g, "").toLowerCase();
  return name.includes("fastforward");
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
   */
  | { outcome: "inject"; class: "read" | "push-discovery"; repository: string; decoded?: Uint8Array }
  /** A REST write for `decideVend` / `createVend`: kind `rest`, these fields, `bodyBytes` for the create's cap check. */
  | { outcome: "write"; class: "rest"; repository: string; fields: RestFields; bodyBytes: number }
  /**
   * A git push for `decideVend` / `createVend` (method POST, kind `git-push`), parsed by `receive-pack.ts`'s
   * `parseReceivePackRequest`, the one parser (F101), with at least one update and no `fast_forward` push option (F100). The
   * interceptor builds the fields from `push` and `fast-forward.ts` (F86): `{repository, updates (+ fast_forward),
   * capabilities, push_options}`. `decoded`: a gzip body's decoded bytes (CTO R6, as for an upload-pack read).
   */
  | { outcome: "write"; class: "git-push"; repository: string; push: ReceivePackRequest; decoded?: Uint8Array }
  | {
      outcome: "deny";
      class: AuditClass;
      reason: Extract<VendReason, "graphql-refused" | "not-allowlisted" | "unclassified" | "invalid-action" | "body-too-large">;
      subreason?: Extract<InterceptSubreason, "outside-allowlist" | "no-repository" | "content-type" | "encoding" | "request-target" | "too-many-updates" | "push-option" | "receive-pack" | "body-over-card-cap" | "body-not-showable">;
      /** A receive-pack body that parsed and is refused anyway: its ref names go in the git reply's `ng` lines (CTO R1). */
      push?: ReceivePackRequest;
    };

type Deny = Extract<Classification, { outcome: "deny" }>;
const deny = (cls: AuditClass, reason: Deny["reason"], subreason?: Deny["subreason"]): Deny =>
  subreason ? { outcome: "deny", class: cls, reason, subreason } : { outcome: "deny", class: cls, reason };

const ROUTE_CLASS: Readonly<Record<PolicyRoute, AuditClass>> = Object.freeze({
  "rest-read": "read",
  "archive-read": "read",
  "upload-pack-advert": "read",
  "upload-pack": "read",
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

const FLUSH = [0x30, 0x30, 0x30, 0x30]; // "0000"
const isFlushOnly = (b: Uint8Array): boolean => b.length === 4 && FLUSH.every((c, i) => b[i] === c);

function onAllowlist(repository: string, repositories: readonly string[]): boolean {
  return repositories.some((r) => r.toLowerCase() === repository);
}

/** A gzip body that did not decode within the cap (F104: one rule for the upload-pack POST and a push). */
const gzipFailure = (tooLarge: boolean, cls: AuditClass): Deny => (tooLarge ? deny(cls, "body-too-large") : deny(cls, "invalid-action", "encoding"));


/**
 * Classifies one request on a bound inject host against the session allowlist (`InterceptSession.repositories`). Order:
 * request-target; GraphQL (`graphql-refused`, B-6); the repository (`not-allowlisted` before any approval read, L-j:
 * `no-repository` when the bytes name none, #13871; `outside-allowlist` when it is off the allowlist); the route and its body and header checks.
 * Encoding is checked per class (F97, F104): identity only for every GET/HEAD read, REST writes and push discovery; for the
 * upload-pack POST and a push, identity or one single-member `gzip` decoded within `VEND_BODY_CAP_BYTES`, once, here. The
 * decoded bytes are returned (`decoded`) and the interceptor's stand-in check reads them after the gate and before any
 * approval read or inject (review of #13848, CTO R6), so no body is inflated twice and every gzip body that injects or is
 * written is one that check read. No other encoding reaches an inject or a write.
 */
export function classifyRequest(input: ClassifyInput, repositories: readonly string[]): Classification {
  const target: RequestTarget | null = parseRequestTarget(input.requestTarget);
  if (target === null) return deny("unknown", "invalid-action", "request-target");
  const match = matchPolicy(input.host, input.method, target);
  if (match.route === "graphql") return deny("graphql", "graphql-refused");
  // #13871 (CTO G1): no repository in the bytes is refused exactly as before; only the subreason (and so the text) says so.
  if (match.route === "unresolved") return deny("unknown", "not-allowlisted", "no-repository");
  // A compare naming another repository of the fork network reads outside the allowlist (review of #13848, security S3).
  if (match.route === "cross-repository") return deny("read", "not-allowlisted", "outside-allowlist");
  const { repository } = match;
  const cls: AuditClass = match.route === "unmatched" ? "unknown" : ROUTE_CLASS[match.route];
  if (!onAllowlist(repository, repositories)) return deny(cls, "not-allowlisted", "outside-allowlist");
  const encoding = contentEncoding(input.headers);
  switch (match.route) {
    case "rest-read":
    case "archive-read":
    case "upload-pack-advert":
      // F104: a GET/HEAD read is identity only.
      return encoding === "identity" ? { outcome: "inject", class: "read", repository } : deny(cls, "invalid-action", "encoding");
    case "upload-pack": {
      // F104: decoded as a push's body is (same decoder, same limit); the decoded bytes go to the stand-in check (CTO R6).
      if (encoding === "invalid") return deny(cls, "invalid-action", "encoding");
      // Escalated review of #13848 (structural map row 6): git's own request type, exactly once, so no form body (which a
      // Rack-style server reads for `_method` on a POST) reaches a credential. Only refuses more.
      if (!isUploadPackContentType(input.headers)) return deny(cls, "invalid-action", "content-type");
      if (encoding === "identity") return { outcome: "inject", class: "read", repository };
      const d = decodeGzipMember(input.body, VEND_BODY_CAP_BYTES);
      return d.ok ? { outcome: "inject", class: "read", repository, decoded: d.bytes } : gzipFailure(d.tooLarge, cls);
    }
    case "receive-pack-advert":
      if (encoding !== "identity") return deny(cls, "invalid-action", "encoding");
      return input.body.length === 0 ? { outcome: "inject", class: "push-discovery", repository } : deny(cls, "unclassified");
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
      // `receive-pack`; more ref updates than the canonical push action admits (review of #13848, perf P1: before any walk or
      // approval read) is `too-many-updates`, the one with its own agent text (CPO P6). Each cause its own subreason (obs N2).
      // A body that parsed carries its request on the refusal, for the git reply's ref lines (CTO R1).
      const parsed = parseReceivePackRequest(decoded ?? input.body);
      if (!parsed.ok) return deny(cls, "invalid-action", "receive-pack");
      const refused = (subreason: Deny["subreason"]): Deny => ({ ...deny(cls, "invalid-action", subreason), push: parsed.request });
      if (parsed.request.updates.length === 0) return refused("receive-pack");
      if (parsed.request.updates.length > VEND_PUSH_MAX_UPDATES) return refused("too-many-updates");
      // F100: an agent-supplied fast_forward push option is refused, never hashed as sent, dropped or stripped.
      if (parsed.request.pushOptions.some(isFastForwardPushOption)) return refused("push-option");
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
        // CTO R5: the path as matched, owner and repo segments lowercased; the forwarded request-target is untouched.
        fields: { method: input.method, repository, path: match.path, query: "", body_sha256, body },
        bodyBytes: input.body.length,
      };
    }
    case "unmatched":
      return deny(cls, "unclassified");
  }
}
